/// Игроки мира на сервере: инвентарь и состояние каждого, кто когда-либо заходил. Игрок узнаётся по постоянному номеру
/// из GameSettings, номер соединения у него каждый раз новый.
/// Состояние персонажа считает сам игрок и присылает его раз в несколько секунд и перед сохранением.
/// Каждый персонаж - новая итерация: номера выдаются подряд на весь мир, с World.json: start.iteration.

class PlayerRecord
{
    String id;
    String name;
    Inventory inventory;
    PlayerState state;
    /// 0 - номер ещё не выдан
    uint iteration = 0;
    /// номер выдан, а персонаж ещё не приземлился: повторная просьба номер не тратит
    bool isInFlight = false;
    /// Knowledge.as; остаются и у следующих персонажей игрока
    Vector<KnowledgeEntry> knowledge;
}

class PlayersServer
{
    Vector<PlayerRecord> records;
    /// 0 - номеров ещё не выдавали
    uint nextIteration = 0;

    /// соединение m_connections[i] - игрок records[m_indices[i]]
    private Vector<uint> m_connections;
    private Vector<uint> m_indices;

    /// соединения, чьё состояние ждёт сохранение
    private Vector<uint> m_awaited;

    bool IsEmpty() const
    {
        return records.size() == 0 && m_connections.size() == 0;
    }

    void Clear()
    {
        records.clear();
        nextIteration = 0;
        m_connections.clear();
        m_indices.clear();
        m_awaited.clear();
    }

    /// -1 - соединение ещё не представилось
    int FindRecord(uint connection) const
    {
        for (uint i = 0; i < m_connections.size(); ++i) {
            if (m_connections[i] == connection)
                return int(m_indices[i]);
        }
        return -1;
    }

    /// false - сообщение не об игроках
    bool Handle(NetworkSession@ session, uint connection, NetworkMessage@ message)
    {
        PlayerJoinRequest@ join = cast<PlayerJoinRequest>(message);
        if (join !is null) {
            Join(session, connection, join);
            return true;
        }

        PlayerStateReport@ report = cast<PlayerStateReport>(message);
        if (report !is null) {
            const int index = FindRecord(connection);
            if (index >= 0 && report.state.isValid)
                records[uint(index)].state = report.state;
            StopAwaiting(connection);
            return true;
        }

        if (cast<IterationRequest>(message) !is null) {
            const int index = FindRecord(connection);
            if (index < 0)
                return true;

            if (!records[uint(index)].isInFlight)
                AssignIteration(uint(index));

            IterationReply reply;
            reply.iteration = records[uint(index)].iteration;

            Session::SendTo(session, connection, reply);
            return true;
        }

        return false;
    }

    /// ------------------------------------------ знания ------------------------------------------

    /// Всё, что игрок уже знает: вместе с первым снимком инвентаря
    void SendKnowledge(NetworkSession@ session, uint connection)
    {
        KnowledgeUpdate update;
        update.entries = records[uint(FindRecord(connection))].knowledge;
        update.isAll = true;

        Session::SendTo(session, connection, update);
    }

    /// Новые для игрока предметы его инвентаря и то, что в посуде
    void LearnInventory(NetworkSession@ session, uint connection)
    {
        const PlayerRecord@ record = records[uint(FindRecord(connection))];
        Vector<String> items;
        Vector<String> contents;
        for (uint i = 0; i < record.inventory.slots.size(); ++i) {
            const ItemStack@ stack = record.inventory.slots[i];
            if (Items::Exists(stack.item))
                items.pushBack(stack.item);
            const ContentDefinition@ content = Contents::Of(stack.data);
            if (content !is null)
                contents.pushBack(content.id);
        }
        Learn(session, connection, Knowledge::ITEM, items);
        Learn(session, connection, Knowledge::CONTENT, contents);
    }

    void Learn(NetworkSession@ session, uint connection, const String&in kind, const String&in id)
    {
        Vector<String> ids;
        ids.pushBack(id);
        Learn(session, connection, kind, ids);
    }

    /// Уже известное пропускается
    void Learn(NetworkSession@ session, uint connection, const String&in kind, const Vector<String>&in ids)
    {
        PlayerRecord@ record = records[uint(FindRecord(connection))];
        KnowledgeUpdate update;
        for (uint i = 0; i < ids.size(); ++i) {
            if (Knowledge::Has(record.knowledge, kind, ids[i]))
                continue;

            KnowledgeEntry entry;
            entry.kind = kind;
            entry.id = ids[i];
            entry.time = GameClock::Instance().GetTime();
            entry.iteration = record.iteration;
            record.knowledge.pushBack(entry);
            update.entries.pushBack(entry);
        }
        if (update.entries.size() == 0)
            return;

        Session::SendTo(session, connection, update);
    }

    private void AssignIteration(uint index)
    {
        if (nextIteration == 0)
            nextIteration = WorldContent::GetStart().iteration;
        records[index].iteration = nextIteration++;
        records[index].isInFlight = true;
    }

    /// ------------------------------------------ состояние перед сохранением ------------------------------------------

    void RequestStates(NetworkSession@ session)
    {
        m_awaited.clear();

        PlayerStateRequest request;
        SerializedValue data;
        if (!data.Store(request))
            return;

        for (uint i = m_connections.size(); i > 0; --i) {
            if (session.SendTo(m_connections[i - 1], data))
                m_awaited.pushBack(m_connections[i - 1]);
            else
                RemoveConnection(i - 1);
        }
    }

    bool IsAwaitingStates() const
    {
        return m_awaited.size() > 0;
    }

    private void StopAwaiting(uint connection)
    {
        for (uint i = 0; i < m_awaited.size(); ++i) {
            if (m_awaited[i] == connection) {
                m_awaited.erase(i);
                return;
            }
        }
    }

    /// ------------------------------------------ вход ------------------------------------------

    private void Join(NetworkSession@ session, uint connection, PlayerJoinRequest@ request)
    {
        if (FindRecord(connection) >= 0)
            return;

        RemoveDisconnected(session);

        /// с одного компьютера могут зайти несколько игроков с общими настройками
        String id = request.id;
        for (uint number = 2; IsOnline(id); ++number)
            id = request.id + "-" + number;

        int index = FindById(id);
        if (index < 0) {
            PlayerRecord record;
            record.id = id;
            record.inventory.Reset();
            records.pushBack(record);
            index = int(records.size() - 1);
        }

        records[uint(index)].name = request.name;
        m_connections.pushBack(connection);
        m_indices.pushBack(uint(index));

        PlayerJoinReply reply;
        reply.state = records[uint(index)].state;
        reply.isFirstArrival = !reply.state.isValid && World::server !is null && !World::server.IsTemporary();

        if (records[uint(index)].iteration == 0) {
            AssignIteration(uint(index));
            records[uint(index)].isInFlight = reply.isFirstArrival;
        }
        reply.iteration = records[uint(index)].iteration;

        Session::SendTo(session, connection, reply);
    }

    private int FindById(const String&in id) const
    {
        for (uint i = 0; i < records.size(); ++i) {
            if (records[i].id == id)
                return int(i);
        }
        return -1;
    }

    private bool IsOnline(const String&in id) const
    {
        for (uint i = 0; i < m_indices.size(); ++i) {
            if (records[m_indices[i]].id == id)
                return true;
        }
        return false;
    }

    /// О закрытом соединении сервер узнаёт только по неудачной отправке
    private void RemoveDisconnected(NetworkSession@ session)
    {
        PlayerStateRequest request;
        SerializedValue data;
        if (!data.Store(request))
            return;

        for (uint i = m_connections.size(); i > 0; --i) {
            if (!session.SendTo(m_connections[i - 1], data))
                RemoveConnection(i - 1);
        }
    }

    private void RemoveConnection(uint index)
    {
        StopAwaiting(m_connections[index]);
        m_connections.erase(index);
        m_indices.erase(index);
    }
}
