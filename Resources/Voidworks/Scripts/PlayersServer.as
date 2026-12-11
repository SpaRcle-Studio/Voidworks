/// Игроки мира на сервере: инвентарь и состояние каждого, кто когда-либо заходил. Игрок узнаётся по постоянному номеру
/// из GameSettings, номер соединения у него каждый раз новый.
/// Состояние персонажа считает сам игрок и присылает его раз в несколько секунд и перед сохранением.

class PlayerRecord
{
    String id;
    String name;
    Inventory inventory;
    PlayerState state;
}

class PlayersServer
{
    Vector<PlayerRecord> records;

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

        return false;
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

        SerializedValue data;
        if (data.Store(reply))
            session.SendTo(connection, data);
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
