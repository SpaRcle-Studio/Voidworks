/// Отладка сети: пинг, путь ненадежных сообщений, трафик и имитация плохой сети (net_lag, net_loss), затем
/// кто симулирует общие объекты сцены (владелец NetworkObject) - число объектов у каждого.
/// Пишет в TextMesh своего объекта, вне игры текст пустой.

class NetworkHud : ScriptBehaviour
{
    float updateInterval = 0.25f;

    private TextMesh@ m_text;
    private float m_timer = 0.0f;
    private String m_shownText;

    /// Владельцы объектов сцены и число объектов у каждого, без объектов, которые никто не симулирует
    private Vector<uint> m_owners;
    private Vector<uint> m_counts;
    private uint m_ownerlessCount = 0;
    private String m_probes;

    /// числа текста с точностью показа: склейка строк дорогая, текст собирается заново, только когда они меняются
    private Vector<int> m_signature;
    private Vector<int> m_shownSignature;
    private String m_shownProbes;
    private bool m_hasShownSignature = false;

    void Awake()
    {
        /// хендлы на нативные объекты после перезагрузки скриптов null - берем заново здесь
        gameObject.GetComponent(@m_text);
    }

    void Update(float dt)
    {
        m_timer -= dt;
        if (m_timer > 0.0f)
            return;

        m_timer = updateInterval;

        if (!UpdateSignature())
            return;

        const String text = BuildText();
        if (text == m_shownText || m_text is null)
            return;

        m_shownText = text;
        m_text.text = text;
    }

    /// true - изменилось что-то из показанного
    private bool UpdateSignature()
    {
        m_signature.resize(0);
        if (Session::IsInGame()) {
            NetworkSession@ session = Session::client;
            CollectObjects(session);

            const bool isHost = Session::server !is null && Session::server.IsServer();
            m_signature.pushBack(isHost ? 2 : (session.IsUnreliableOverDatagrams() ? 1 : 0));
            m_signature.pushBack(int(session.GetRoundTripTime() * 1000.0f + 0.5f));
            AddTraffic(session.GetSentBytesPerSecond(), session.GetSentMessagesPerSecond());
            AddTraffic(session.GetReceivedBytesPerSecond(), session.GetReceivedMessagesPerSecond());
            m_signature.pushBack(int(session.GetSimulatedLatency() * 2000.0f + 0.5f));
            m_signature.pushBack(int(session.GetSimulatedJitter() * 1000.0f + 0.5f));
            m_signature.pushBack(int(session.GetSimulatedLossRate() * 1000.0f + 0.5f));
            if (isHost) {
                AddTraffic(Session::server.GetSentBytesPerSecond(), Session::server.GetSentMessagesPerSecond());
                AddTraffic(Session::server.GetReceivedBytesPerSecond(), Session::server.GetReceivedMessagesPerSecond());
            }

            m_signature.pushBack(int(session.GetLocalPlayer()));
            m_signature.pushBack(int(m_ownerlessCount));
            for (uint i = 0; i < m_owners.size(); ++i) {
                m_signature.pushBack(int(m_owners[i]));
                m_signature.pushBack(int(m_counts[i]));
            }
        }
        else
            m_probes = "";

        bool isChanged = !m_hasShownSignature || !(m_probes == m_shownProbes) || m_signature.size() != m_shownSignature.size();
        for (uint i = 0; !isChanged && i < m_signature.size(); ++i)
            isChanged = m_signature[i] != m_shownSignature[i];

        if (!isChanged)
            return false;

        m_shownSignature = m_signature;
        m_shownProbes = m_probes;
        m_hasShownSignature = true;
        return true;
    }

    private void AddTraffic(uint bytes, uint messages)
    {
        m_signature.pushBack(int(float(bytes) / 102.4f + 0.5f));
        m_signature.pushBack(int(messages));
    }

    /// Объекты уже собраны в UpdateSignature
    private String BuildText()
    {
        if (!Session::IsInGame())
            return "";

        NetworkSession@ session = Session::client;

        const uint localPlayer = session.GetLocalPlayer();
        String text = GetNetworkText(session);
        text += "\nphysics authority (you are player " + localPlayer + ")";

        if (m_owners.size() == 0 && m_ownerlessCount == 0)
            text += "\nno shared objects";

        for (uint i = 0; i < m_owners.size(); ++i)
            text += "\n" + GetOwnerName(m_owners[i], localPlayer) + ": " + m_counts[i];

        if (m_ownerlessCount > 0)
            text += "\nnobody (frozen): " + m_ownerlessCount;

        /// Значения ReplicationProbe: у всех игроков должны совпадать
        if (!m_probes.empty())
            text += "\nreplicated probes: " + m_probes;

        return text;
    }

    private String GetNetworkText(NetworkSession@ session)
    {
        /// Хост подключен к своему серверу внутри процесса
        const bool isHost = Session::server !is null && Session::server.IsServer();

        String path = "TCP";
        if (isHost)
            path = "local";
        else if (session.IsUnreliableOverDatagrams())
            path = "UDP";

        String text = "ping " + String::FromFloat(session.GetRoundTripTime() * 1000.0f, 0) + " ms, states over " + path;
        text += "\nup " + FormatTraffic(session.GetSentBytesPerSecond(), session.GetSentMessagesPerSecond());
        text += ", down " + FormatTraffic(session.GetReceivedBytesPerSecond(), session.GetReceivedMessagesPerSecond());

        if (session.GetSimulatedLatency() > 0.0f || session.GetSimulatedJitter() > 0.0f || session.GetSimulatedLossRate() > 0.0f) {
            text += "\nsimulated: +" + String::FromFloat(session.GetSimulatedLatency() * 2000.0f, 0) + " ms, jitter "
                + String::FromFloat(session.GetSimulatedJitter() * 1000.0f, 0) + " ms, loss "
                + String::FromFloat(session.GetSimulatedLossRate() * 100.0f, 1) + "%";
        }

        if (isHost) {
            NetworkSession@ server = Session::server;
            text += "\nserver: up " + FormatTraffic(server.GetSentBytesPerSecond(), server.GetSentMessagesPerSecond());
            text += ", down " + FormatTraffic(server.GetReceivedBytesPerSecond(), server.GetReceivedMessagesPerSecond());
        }

        return text;
    }

    private String FormatTraffic(uint bytes, uint messages)
    {
        return String::FromFloat(float(bytes) / 1024.0f, 1) + " KB/s (" + messages + " msg/s)";
    }

    private void CollectObjects(NetworkSession@ session)
    {
        m_owners.resize(0);
        m_counts.resize(0);
        m_ownerlessCount = 0;
        m_probes = "";

        const uint count = session.GetNetworkObjectsCount();
        for (uint i = 0; i < count; ++i) {
            NetworkObject@ object = session.GetNetworkObject(i);
            if (object is null || !object.IsNetworked())
                continue;

            CollectProbe(object);

            if (!object.IsSceneObject())
                continue;

            if (!object.HasOwner()) {
                ++m_ownerlessCount;
                continue;
            }

            const uint owner = object.GetOwner();

            bool isFound = false;
            for (uint j = 0; j < m_owners.size(); ++j) {
                if (m_owners[j] == owner) {
                    m_counts[j] = m_counts[j] + 1;
                    isFound = true;
                    break;
                }
            }

            if (!isFound) {
                m_owners.pushBack(owner);
                m_counts.pushBack(1);
            }
        }
    }

    private void CollectProbe(NetworkObject@ object)
    {
        GameObject@ probeObject = object.GetGameObject();
        ReplicationProbe@ probe;
        if (probeObject is null || !probeObject.GetComponent(@probe))
            return;

        if (!m_probes.empty())
            m_probes += ", ";

        m_probes += "" + probe.value;
    }

    /// Владелец 0 - сервер: объекты сцены до первого распределения зон
    private String GetOwnerName(uint owner, uint localPlayer)
    {
        if (owner == localPlayer)
            return "you";

        if (owner == 0)
            return "server";

        return "player " + owner;
    }
}
