/// Объекты поверхности на сервере: наборы измененных областей. Геометрия серверу не нужна: первый набор области
/// присылает изменивший ее игрок, дальше сервер меняет его сам. Сообщения разбирает NetworkConsole и передает сюда.
/// Наборы не сохраняются, как и предметы мира.

class TerrainObjectsServer
{
    private Vector<TerrainObjectsArea> m_areas;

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
        m_subscribers.clear();
        m_subscribedBodies.clear();
    }

    /// false - сообщение не об объектах поверхности
    bool Handle(NetworkSession@ session, uint player, NetworkMessage@ message, ItemsServer@ items)
    {
        TerrainObjectsChange@ change = cast<TerrainObjectsChange>(message);
        if (change !is null) {
            Change(session, change, items);
            return true;
        }

        TerrainObjectsRequest@ request = cast<TerrainObjectsRequest>(message);
        if (request !is null) {
            Subscribe(session, player, request.body);
            return true;
        }

        return false;
    }

    private int FindArea(const String&in body, int x, int y, int z)
    {
        for (uint i = 0; i < m_areas.size(); ++i) {
            if (m_areas[i].x == x && m_areas[i].y == y && m_areas[i].z == z && m_areas[i].body == body)
                return int(i);
        }
        return -1;
    }

    private void Change(NetworkSession@ session, TerrainObjectsChange@ change, ItemsServer@ items)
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

        const uint index = uint(found);
        uint removedCount = 0;
        for (uint i = 0; i < change.removed.size(); ++i) {
            const int instance = FindInstance(index, change.removed[i]);
            if (instance >= 0) {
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
            items.SpawnHarvest(session, change.body, change.harvestLayer, change.dropPositions, change.dropUps);

        SendArea(session, m_areas[index]);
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
