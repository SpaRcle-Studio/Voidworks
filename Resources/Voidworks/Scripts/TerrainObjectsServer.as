/// Объекты поверхности на сервере: наборы измененных областей. Геометрия серверу не нужна: первый набор области
/// присылает изменивший ее игрок, дальше сервер меняет его сам. Сообщения разбирает NetworkConsole и передает сюда.
/// Добытый объект с regrowth (Harvest.as) сервер возвращает в набор по таймеру и убирает поставленную на его место замену.

/// Добытый объект instance области (x, y, z) тела body, который вернется через timeLeft секунд вместо replacements
class TerrainObjectsRegrowth
{
    String body;
    int x = 0;
    int y = 0;
    int z = 0;
    TerrainScatterInstance instance;
    Vector<uint64> replacements;
    float timeLeft = 0.0f;
}

class TerrainObjectsServer
{
    private Vector<TerrainObjectsArea> m_areas;
    private Vector<TerrainObjectsRegrowth> m_regrowths;

    /// Подписки: игрок m_subscribers[i] получает области тела m_subscribedBodies[i]
    private Vector<uint> m_subscribers;
    private Vector<String> m_subscribedBodies;

    bool IsEmpty() const
    {
        return m_areas.size() == 0 && m_subscribers.size() == 0;
    }

    void Clear()
    {
        m_areas.clear();
        m_regrowths.clear();
        m_subscribers.clear();
        m_subscribedBodies.clear();
    }

    void Store(WorldSaveData&inout data) const
    {
        data.objectAreas = m_areas;
        data.objectRegrowths = m_regrowths;
    }

    void Restore(const WorldSaveData&in data)
    {
        Clear();
        m_areas = data.objectAreas;
        m_regrowths = data.objectRegrowths;
    }

    /// false - сообщение не об объектах поверхности
    bool Handle(NetworkSession@ session, PlayersServer@ players, uint player, NetworkMessage@ message, ItemsServer@ items)
    {
        TerrainObjectsChange@ change = cast<TerrainObjectsChange>(message);
        if (change !is null) {
            Change(session, players, player, change, items);
            return true;
        }

        TerrainObjectsRequest@ request = cast<TerrainObjectsRequest>(message);
        if (request !is null) {
            Subscribe(session, player, request.body);
            return true;
        }

        return false;
    }

    void Update(NetworkSession@ session, float dt)
    {
        for (uint i = 0; i < m_regrowths.size(); ) {
            m_regrowths[i].timeLeft -= dt;
            if (m_regrowths[i].timeLeft > 0.0f) {
                ++i;
                continue;
            }

            Regrow(session, m_regrowths[i]);
            m_regrowths.erase(i);
        }
    }

    /// Число возвращенных объектов
    uint RegrowAll(NetworkSession@ session)
    {
        const uint count = m_regrowths.size();
        for (uint i = 0; i < m_regrowths.size(); ++i)
            m_regrowths[i].timeLeft = 0.0f;

        Update(session, 0.0f);
        return count;
    }

    private void Regrow(NetworkSession@ session, const TerrainObjectsRegrowth&in regrowth)
    {
        const int found = FindArea(regrowth.body, regrowth.x, regrowth.y, regrowth.z);
        if (found < 0)
            return;

        const uint index = uint(found);
        for (uint i = 0; i < regrowth.replacements.size(); ++i) {
            const int replacement = FindInstance(index, regrowth.replacements[i]);
            if (replacement >= 0)
                m_areas[index].instances.erase(uint(replacement));
        }

        if (FindInstance(index, regrowth.instance.id) < 0)
            m_areas[index].instances.pushBack(regrowth.instance);

        SendArea(session, m_areas[index]);
    }

    private int FindArea(const String&in body, int x, int y, int z)
    {
        for (uint i = 0; i < m_areas.size(); ++i) {
            if (m_areas[i].x == x && m_areas[i].y == y && m_areas[i].z == z && m_areas[i].body == body)
                return int(i);
        }
        return -1;
    }

    private void Change(NetworkSession@ session, PlayersServer@ players, uint player, TerrainObjectsChange@ change, ItemsServer@ items)
    {
        int found = FindArea(change.body, change.x, change.y, change.z);
        if (found < 0) {
            TerrainObjectsArea area;
            area.body = change.body;
            area.x = change.x;
            area.y = change.y;
            area.z = change.z;
            area.instances = change.instances;
            m_areas.pushBack(area);
            found = int(m_areas.size() - 1);
        }

        const int definition = change.harvestLayer.empty() ? -1 : Harvest::Find(change.harvestLayer, change.harvestPrototype);
        const float regrowth = definition >= 0 ? Harvest::definitions[uint(definition)].regrowth : 0.0f;

        const uint index = uint(found);
        uint removedCount = 0;
        float scale = 1.0f;
        for (uint i = 0; i < change.removed.size(); ++i) {
            const int instance = FindInstance(index, change.removed[i]);
            if (instance >= 0) {
                scale = m_areas[index].instances[uint(instance)].axisY.Length();
                if (regrowth > 0.0f && !ContinueRegrowth(change, change.removed[i], regrowth))
                    AddRegrowth(change, m_areas[index].instances[uint(instance)], regrowth);

                m_areas[index].instances.erase(uint(instance));
                ++removedCount;
            }
        }

        /// и при отказе: у автора изменение уже применено, набор сервера его отменит
        if (change.removed.size() > 0 && removedCount == 0) {
            SendArea(session, m_areas[index]);
            return;
        }

        for (uint i = 0; i < change.added.size(); ++i) {
            if (FindInstance(index, change.added[i].id) < 0)
                m_areas[index].instances.pushBack(change.added[i]);
        }

        if (!change.harvestLayer.empty())
            items.GiveHarvest(session, players, player, change.body, change.harvestLayer, change.harvestPrototype, scale, change.dropPositions,
                change.dropUps);

        SendArea(session, m_areas[index]);
    }

    /// Добыта часть расколотого объекта: вернётся он целиком, и отсчёт начинается заново. false - id не часть
    private bool ContinueRegrowth(TerrainObjectsChange@ change, uint64 id, float time)
    {
        for (uint i = 0; i < m_regrowths.size(); ++i) {
            if (m_regrowths[i].x != change.x || m_regrowths[i].y != change.y || m_regrowths[i].z != change.z || !(m_regrowths[i].body == change.body))
                continue;

            for (uint j = 0; j < m_regrowths[i].replacements.size(); ++j) {
                if (m_regrowths[i].replacements[j] != id)
                    continue;

                m_regrowths[i].replacements.erase(j);
                for (uint k = 0; k < change.added.size(); ++k)
                    m_regrowths[i].replacements.pushBack(change.added[k].id);
                m_regrowths[i].timeLeft = time;
                return true;
            }
        }
        return false;
    }

    private void AddRegrowth(TerrainObjectsChange@ change, const TerrainScatterInstance&in instance, float time)
    {
        TerrainObjectsRegrowth regrowth;
        regrowth.body = change.body;
        regrowth.x = change.x;
        regrowth.y = change.y;
        regrowth.z = change.z;
        regrowth.instance = instance;
        regrowth.timeLeft = time;
        for (uint i = 0; i < change.added.size(); ++i)
            regrowth.replacements.pushBack(change.added[i].id);

        m_regrowths.pushBack(regrowth);
    }

    private int FindInstance(uint area, uint64 id)
    {
        for (uint i = 0; i < m_areas[area].instances.size(); ++i) {
            if (m_areas[area].instances[i].id == id)
                return int(i);
        }
        return -1;
    }

    /// Подписка заменяет прежнюю; области, разосланные до нее, приходят набором - его отправка и есть начало подписки
    private void Subscribe(NetworkSession@ session, uint player, const String&in body)
    {
        bool isSubscribed = false;
        for (uint i = 0; i < m_subscribers.size(); ++i) {
            if (m_subscribers[i] == player) {
                m_subscribedBodies[i] = body;
                isSubscribed = true;
                break;
            }
        }

        if (!isSubscribed) {
            m_subscribers.pushBack(player);
            m_subscribedBodies.pushBack(body);
        }

        TerrainObjectsSnapshot snapshot;
        snapshot.body = body;
        for (uint i = 0; i < m_areas.size(); ++i) {
            if (m_areas[i].body == body)
                snapshot.areas.pushBack(m_areas[i]);
        }

        SerializedValue data;
        if (data.Store(snapshot))
            session.SendTo(player, data);
    }

    /// Всем подписанным на тело, включая автора изменения: у него набор мог отличаться от первого присланного.
    /// Игрок, которому отправить не удалось, отключился - его подписка больше не нужна
    private void SendArea(NetworkSession@ session, const TerrainObjectsArea&in area)
    {
        SerializedValue data;
        if (!data.Store(area))
            return;

        for (uint i = 0; i < m_subscribers.size(); ) {
            if (!(m_subscribedBodies[i] == area.body)) {
                ++i;
                continue;
            }

            if (session.SendTo(m_subscribers[i], data)) {
                ++i;
                continue;
            }

            m_subscribers.erase(i);
            m_subscribedBodies.erase(i);
        }
    }
}
