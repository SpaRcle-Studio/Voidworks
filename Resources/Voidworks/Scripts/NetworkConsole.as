/// Сетевая часть игры: выставляет сессии в Session, разбирает сообщения игры на сервере и у игрока,
/// консольные команды для проверки двумя процессами: в одном "host", в другом "connect 127.0.0.1", затем "say текст".
/// Вывод - в DevConsole на этом же объекте.
///
/// Две сессии: сервер этого процесса и соединение игрока. Хост играет как обычный клиент своего сервера
/// (подключен через ConnectLocal), поэтому код игрока одинаковый у хоста и у подключившихся.
/// Подключившийся игрок сначала представляется (PlayerJoinRequest): до ответа сервера он не в игре, а остальные его
/// сообщения сервер не принимает.

class NetworkConsole : ScriptBehaviour, IConsoleCommandHandler, IWorldStorage
{
    EntityRef<NetworkSession> server;
    EntityRef<NetworkSession> client;

    private DevConsole@ m_console;

    private bool m_wasConnected = false;
    private uint m_lastPlayersCount = 0;

    /// Все изменения ландшафта с начала игры сервера
    private Vector<TerrainEditCommand> m_terrainEdits;
    /// Подписки на изменения ландшафта: игрок m_terrainPlayers[i] получает правки тела m_terrainBodies[i]
    private Vector<uint> m_terrainPlayers;
    private Vector<String> m_terrainBodies;

    private WorldServer m_world;
    private PlayersServer m_players;
    private ItemsServer m_items;
    private TerrainObjectsServer m_terrainObjects;
    private BuildServer m_building;
    private SleepServer m_sleep;
    private DryingServer m_drying;
    private SitesServer m_sites;

    /// Session::isJoined и iteration, пережившие перезагрузку скриптов
    private bool m_isJoined = false;
    private uint m_iteration = 0;
    private bool m_isJoinSent = false;
    /// реальные секунды до следующей отправки состояния персонажа
    private float m_stateTimer = 0.0f;

    /// нативный объект: локальная переменная создавалась бы в куче каждый кадр
    private SerializedValue m_received;

    void Awake()
    {
        ConsoleCommands::Register("host", "host [port]", "start a new world open to other players, it is not saved by itself", this);
        ConsoleCommands::Register("world_new", "world_new <name>", "start a new single player world", this);
        ConsoleCommands::Register("world_save", "world_save", "host: save the world", this);
        ConsoleCommands::Register("world_load", "world_load <slot> [port]", "load a saved world, with a port - open to other players", this);
        ConsoleCommands::Register("world_list", "world_list", "saved worlds", this);
        ConsoleCommands::Register("world_delete", "world_delete <slot>", "delete a saved world", this);
        ConsoleCommands::Register("connect", "connect <address> [port]", "connect to a server", this);
        ConsoleCommands::Register("disconnect", "disconnect", "leave the game, stop the server", this);
        ConsoleCommands::Register("say", "say <text>", "send a message to other players", this);
        ConsoleCommands::Register("net", "net", "network status", this);
        ConsoleCommands::Register("net_lag", "net_lag <ms> [jitter ms]", "add ping to the connection of this player (0 - off)", this);
        ConsoleCommands::Register("net_loss", "net_loss <percent>", "lose unreliable messages (object states) in each direction", this);
        ConsoleCommands::Register("net_zones", "net_zones", "show zone cells by owner and the interest area", this);
        ConsoleCommands::Register("objects_regrow", "objects_regrow", "server: return all harvested terrain objects now", this);

        /// хендлы на нативные объекты после перезагрузки скриптов null - берем заново здесь
        gameObject.GetComponent(@m_console);
        @World::server = m_world;
        Session::isJoined = m_isJoined;
        Session::iteration = m_iteration;
        UpdateSessions();
        GameSettings::Apply();
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
        @Session::server = null;
        @Session::client = null;
        @World::server = null;
    }

    void Update(float dt)
    {
        UpdateSessions();
        m_world.Update(Session::server, m_players, this, dt);

        if (Session::server !is null) {
            UpdateServer(Session::server);
            if (Session::server.IsServer()) {
                m_terrainObjects.Update(Session::server, dt);
                m_sleep.Update(Session::server, dt);
                m_drying.Update(Session::server, m_items, m_building, dt);
            }
            else {
                m_sleep.Clear();
                m_drying.Clear();
            }
        }

        if (Session::client !is null) {
            UpdateClient(Session::client);
            UpdateJoin(Session::client, dt);
        }
    }

    /// ------------------------------------------ мир для сохранения ------------------------------------------

    void StoreWorld(WorldSaveData&inout data)
    {
        data.players = m_players.records;
        data.nextIteration = m_players.nextIteration;
        data.terrainEdits = m_terrainEdits;
        m_items.Store(data);
        m_terrainObjects.Store(data);
        m_building.Store(data);
        m_sites.Store(data);
    }

    void RestoreWorld(const WorldSaveData&in data)
    {
        m_players.Clear();
        m_players.records = data.players;
        m_players.nextIteration = data.nextIteration;

        m_terrainEdits = data.terrainEdits;
        m_terrainPlayers.clear();
        m_terrainBodies.clear();

        m_drying.Clear();
        m_items.Restore(data);
        m_terrainObjects.Restore(data);
        m_building.Restore(data);
        m_sites.Restore(data);
    }

    /// ------------------------------------------ вход игрока ------------------------------------------

    private void UpdateJoin(NetworkSession@ session, float dt)
    {
        m_isJoined = m_isJoined && Session::isJoined;

        if (!session.IsConnected()) {
            m_isJoined = false;
            m_isJoinSent = false;
            Session::isJoined = false;
            return;
        }

        if (!m_isJoined) {
            if (m_isJoinSent)
                return;

            PlayerJoinRequest request;
            request.id = GameSettings::Get().playerId;
            request.name = GameSettings::Get().playerName;

            SerializedValue data;
            m_isJoinSent = data.Store(request) && session.Send(data);
            return;
        }

        m_stateTimer -= dt;
        if (m_stateTimer <= 0.0f)
            SendPlayerState(session);
    }

    private void SendPlayerState(NetworkSession@ session)
    {
        m_stateTimer = 3.0f;

        PlayerStateReport report;
        if (LocalPlayer::local !is null && LocalPlayer::local.IsSpawned()) {
            LocalPlayer::local.StoreState(report.state);
            if (Vitals::local !is null)
                Vitals::local.StoreState(report.state);
        }

        SerializedValue data;
        if (data.Store(report))
            session.Send(data);
    }

    private void UpdateSessions()
    {
        @Session::server = server.get();
        @Session::client = client.get();
    }

    /// Сервер не показывает чат сам: его игрок получает сообщения как клиент
    private void UpdateServer(NetworkSession@ session)
    {
        SerializedValue@ data = m_received;
        while (session.Receive(data)) {
            NetworkMessage@ message;
            if (!data.Restore(@message))
                continue;

            if (m_players.Handle(session, session.GetMessageSender(), message))
                continue;

            if (m_players.FindRecord(session.GetMessageSender()) < 0)
                continue;

            if (cast<ChatMessage>(message) !is null) {
                session.SendToOthers(session.GetMessageSender(), data);
                continue;
            }

            if (m_items.Handle(session, m_players, session.GetMessageSender(), message))
                continue;

            if (m_terrainObjects.Handle(session, m_players, session.GetMessageSender(), message, m_items))
                continue;

            if (m_building.Handle(session, m_players, session.GetMessageSender(), message, m_items))
                continue;

            if (m_sleep.Handle(session.GetMessageSender(), message))
                continue;

            if (m_sites.Handle(session, session.GetMessageSender(), message, m_items))
                continue;

            TerrainEditCommand@ terrainEdit = cast<TerrainEditCommand>(message);
            if (terrainEdit !is null) {
                m_terrainEdits.pushBack(terrainEdit);
                SendTerrainEdit(session, session.GetMessageSender(), terrainEdit.body, data);
                continue;
            }

            TerrainEditsRequest@ terrainRequest = cast<TerrainEditsRequest>(message);
            if (terrainRequest !is null) {
                SubscribeToTerrainEdits(session, session.GetMessageSender(), terrainRequest.body);
                continue;
            }

            TimeScaleCommand@ timeScale = cast<TimeScaleCommand>(message);
            if (timeScale !is null)
                GameClock::Instance().SetTimeScale(Math::Max(timeScale.scale, 0.0f));
        }

        if (!session.IsServer() && (m_terrainEdits.size() > 0 || m_terrainPlayers.size() > 0)) {
            m_terrainEdits.clear();
            m_terrainPlayers.clear();
            m_terrainBodies.clear();
        }

        if (!session.IsServer() && !m_players.IsEmpty())
            m_players.Clear();

        if (!session.IsServer() && !m_items.IsEmpty())
            m_items.Clear();

        if (!session.IsServer() && !m_terrainObjects.IsEmpty())
            m_terrainObjects.Clear();

        if (!session.IsServer() && !m_building.IsEmpty())
            m_building.Clear();

        if (!session.IsServer())
            m_sites.Clear();

        const uint playersCount = session.IsServer() ? session.GetPeersCount() : 0;
        if (playersCount != m_lastPlayersCount) {
            m_lastPlayersCount = playersCount;
            Print("players on the server: " + playersCount);
        }
    }

    private void UpdateClient(NetworkSession@ session)
    {
        SerializedValue@ data = m_received;
        while (session.Receive(data)) {
            NetworkMessage@ message;
            if (!data.Restore(@message))
                continue;

            PlayerJoinReply@ joinReply = cast<PlayerJoinReply>(message);
            if (joinReply !is null) {
                Session::playerState = joinReply.state;
                m_iteration = joinReply.iteration;
                Session::iteration = m_iteration;
                Session::isFirstArrival = joinReply.isFirstArrival;
                Session::isJoined = true;
                m_isJoined = true;
                m_stateTimer = 3.0f;
                continue;
            }

            IterationReply@ iterationReply = cast<IterationReply>(message);
            if (iterationReply !is null) {
                Session::lostIteration = iterationReply.iteration == m_iteration ? m_iteration - 1 : m_iteration;
                m_iteration = iterationReply.iteration;
                Session::iteration = m_iteration;
                continue;
            }

            if (cast<PlayerStateRequest>(message) !is null) {
                SendPlayerState(session);
                continue;
            }

            WorldNotice@ notice = cast<WorldNotice>(message);
            if (notice !is null) {
                const String text = Localization::Get(notice.textId);
                Print(text);
                if (Vitals::local !is null)
                    Vitals::local.Notify(text);
                if (notice.textId == "notice.tool_broken")
                    Sounds::Play("break", 0.8f);
                continue;
            }

            if (Knowledge::Handle(message))
                continue;

            if (PlayerItems::Handle(message))
                continue;

            if (Vitals::Handle(message))
                continue;

            if (TerrainObjectsNetwork::Handle(message))
                continue;

            if (Structures::Handle(message))
                continue;

            if (Sites::Handle(message))
                continue;

            TerrainEditCommand@ terrainEdit = cast<TerrainEditCommand>(message);
            if (terrainEdit !is null) {
                TerrainEdits::Apply(terrainEdit);
                continue;
            }

            TerrainEditsSnapshot@ terrainEdits = cast<TerrainEditsSnapshot>(message);
            if (terrainEdits !is null) {
                TerrainEdits::ApplySnapshot(terrainEdits);
                m_world.RestoreWater(terrainEdits.body);
                Print("terrain edits received: " + terrainEdits.edits.size());
                continue;
            }

            ChatMessage@ chat = cast<ChatMessage>(message);
            if (chat !is null)
                Print("[chat] " + chat.text);
        }

        const bool isConnected = session.IsConnected();
        if (isConnected == m_wasConnected)
            return;

        m_wasConnected = isConnected;

        if (isConnected) {
            Print("connected");
            return;
        }

        const String reason = session.GetDisconnectReason();
        if (reason.empty())
            Print("disconnected");
        else
            Print("disconnected: " + reason);
    }

    private void Print(const String&in text)
    {
        if (m_console !is null)
            m_console.Print(text);
    }

    /// ------------------------------------------ изменения ландшафта (сервер) ------------------------------------------

    /// Правка уходит игрокам, подписанным на ее тело, кроме автора: он применил ее сам.
    /// Игрок, которому отправить не удалось, отключился - его подписка больше не нужна
    private void SendTerrainEdit(NetworkSession@ session, uint sender, const String&in body, const SerializedValue&in data)
    {
        for (uint i = 0; i < m_terrainPlayers.size(); ) {
            const uint player = m_terrainPlayers[i];
            if (player == sender || !(m_terrainBodies[i] == body)) {
                ++i;
                continue;
            }

            if (session.SendTo(player, data)) {
                ++i;
                continue;
            }

            m_terrainPlayers.erase(i);
            m_terrainBodies.erase(i);
        }
    }

    /// Подписка заменяет прежнюю; правки, разосланные до нее, приходят набором - его отправка и есть начало подписки
    private void SubscribeToTerrainEdits(NetworkSession@ session, uint player, const String&in body)
    {
        bool isSubscribed = false;
        for (uint i = 0; i < m_terrainPlayers.size(); ++i) {
            if (m_terrainPlayers[i] == player) {
                m_terrainBodies[i] = body;
                isSubscribed = true;
                break;
            }
        }

        if (!isSubscribed) {
            m_terrainPlayers.pushBack(player);
            m_terrainBodies.pushBack(body);
        }

        TerrainEditsSnapshot snapshot;
        snapshot.body = body;
        for (uint i = 0; i < m_terrainEdits.size(); ++i) {
            if (m_terrainEdits[i].body == body)
                snapshot.edits.pushBack(m_terrainEdits[i]);
        }

        SerializedValue data;
        if (data.Store(snapshot))
            session.SendTo(player, data);
    }

    /// ------------------------------------------ команды ------------------------------------------

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out result)
    {
        if (command == "host") {
            result = ExecuteHost(arguments);
            return true;
        }

        if (command == "world_new") {
            result = ExecuteNewWorld(arguments);
            return true;
        }

        if (command == "world_save") {
            result = ExecuteSaveWorld();
            return true;
        }

        if (command == "world_load") {
            result = ExecuteLoadWorld(arguments);
            return true;
        }

        if (command == "world_list") {
            result = GetWorldList();
            return true;
        }

        if (command == "world_delete") {
            result = WorldSaves::Delete(arguments) ? "deleted" : "can't delete '" + arguments + "'";
            return true;
        }

        if (command == "connect") {
            result = ExecuteConnect(arguments);
            return true;
        }

        if (command == "disconnect") {
            if (!Session::IsStarted()) {
                result = "not in a game";
                return true;
            }

            Session::Leave();
            result = "";
            return true;
        }

        if (command == "say") {
            result = ExecuteSay(arguments);
            return true;
        }

        if (command == "net") {
            result = GetStatus();
            return true;
        }

        if (command == "net_lag") {
            result = ExecuteLag(arguments);
            return true;
        }

        if (command == "net_loss") {
            result = ExecuteLoss(arguments);
            return true;
        }

        if (command == "net_zones") {
            result = ExecuteZones();
            return true;
        }

        if (command == "objects_regrow") {
            NetworkSession@ server = Session::server;
            if (server is null || !server.IsServer()) {
                result = "only the server regrows objects";
                return true;
            }

            result = "regrown " + m_terrainObjects.RegrowAll(server) + " objects";
            return true;
        }

        return false;
    }

    /// Задержка сессии - в каждую сторону, поэтому половина добавленного пинга
    private String ExecuteLag(const String&in arguments)
    {
        const String usage = "usage: net_lag <ms> [jitter ms]";

        NetworkSession@ session = Session::client;
        if (session is null)
            return "network sessions are not set on NetworkConsole";

        Vector<String> words = arguments.SplitWords();
        if (words.size() == 0)
            return GetSimulationStatus(session);

        if (words.size() > 2 || !words[0].IsNumber() || (words.size() == 2 && !words[1].IsNumber()))
            return usage;

        const float ping = Math::Max(words[0].ToFloat(0.0f), 0.0f) / 1000.0f;
        const float jitter = words.size() == 2 ? Math::Max(words[1].ToFloat(0.0f), 0.0f) / 1000.0f : session.GetSimulatedJitter();

        session.SetSimulatedNetwork(ping * 0.5f, jitter, session.GetSimulatedLossRate());
        return GetSimulationStatus(session);
    }

    private String ExecuteLoss(const String&in arguments)
    {
        NetworkSession@ session = Session::client;
        if (session is null)
            return "network sessions are not set on NetworkConsole";

        if (arguments.empty())
            return GetSimulationStatus(session);

        if (!arguments.IsNumber())
            return "usage: net_loss <percent>";

        const float loss = Math::Clamp(arguments.ToFloat(0.0f), 0.0f, 100.0f) / 100.0f;
        session.SetSimulatedNetwork(session.GetSimulatedLatency(), session.GetSimulatedJitter(), loss);
        return GetSimulationStatus(session);
    }

    private String ExecuteZones()
    {
        NetworkSession@ session = Session::client;
        if (session is null)
            return "network sessions are not set on NetworkConsole";

        session.SetDrawZones(!session.IsDrawZones());
        if (!session.IsDrawZones())
            return "zones are hidden";

        return "zones: green - you simulate, orange - another player, white - server, gray - nobody, magenta - several owners; yellow - your interest area";
    }

    private String GetSimulationStatus(NetworkSession@ session)
    {
        return "simulated network: +" + String::FromFloat(session.GetSimulatedLatency() * 2000.0f, 0) + " ms ping, jitter "
            + String::FromFloat(session.GetSimulatedJitter() * 1000.0f, 0) + " ms, loss "
            + String::FromFloat(session.GetSimulatedLossRate() * 100.0f, 1) + "%";
    }

    private String ExecuteHost(const String&in arguments)
    {
        int port = int(Session::DEFAULT_PORT);
        if (!arguments.empty()) {
            port = Session::ParsePort(arguments);
            if (port < 0)
                return "usage: host [port]";
        }

        if (Session::IsStarted())
            return "already in a game, leave it first";

        WorldStart start;
        start.name = "Test world";
        start.isPublic = true;
        start.port = uint(port);
        start.isTemporary = true;
        m_world.StartNew(start);
        return "hosting on port " + port;
    }

    private String ExecuteNewWorld(const String&in arguments)
    {
        if (arguments.empty())
            return "usage: world_new <name>";

        WorldStart start;
        start.name = arguments;
        start.port = Session::DEFAULT_PORT;
        m_world.StartNew(start);
        return "starting '" + arguments + "'";
    }

    /// Результат записи - флаг Automation "world.saved" и сообщение на экране
    private String ExecuteSaveWorld()
    {
        if (!Session::IsHost())
            return "only the host can save the world";

        m_world.Save();
        return "saving '" + m_world.GetName() + "'";
    }

    private String ExecuteLoadWorld(const String&in arguments)
    {
        const String usage = "usage: world_load <slot> [port], see world_list";

        Vector<String> words = arguments.SplitWords();
        if (words.size() == 0 || words.size() > 2)
            return usage;

        const int port = words.size() == 2 ? Session::ParsePort(words[1]) : int(Session::DEFAULT_PORT);
        if (port < 0)
            return usage;

        const String error = m_world.Load(words[0], words.size() == 2, uint(port));
        return error.empty() ? "loading '" + words[0] + "'" : error;
    }

    private String GetWorldList()
    {
        const Vector<WorldSaveEntry> entries = WorldSaves::Enumerate();
        if (entries.size() == 0)
            return "no saved worlds";

        String list;
        for (uint i = 0; i < entries.size(); ++i) {
            if (i > 0)
                list += "\n";
            list += entries[i].slot + "  -  " + entries[i].name + (entries[i].isAuto ? " (autosave), " : ", ") + entries[i].date + ", "
                + WorldSaves::FormatPlayTime(entries[i].playTime);
        }
        return list;
    }

    private String ExecuteConnect(const String&in arguments)
    {
        const String usage = "usage: connect <address> [port]";

        Vector<String> words = arguments.SplitWords();
        if (words.size() == 0 || words.size() > 2)
            return usage;

        int port = int(Session::DEFAULT_PORT);
        if (words.size() == 2) {
            port = Session::ParsePort(words[1]);
            if (port < 0)
                return usage;
        }

        const String error = Session::Connect(words[0], uint(port));
        if (!error.empty())
            return error;

        return "connecting to " + words[0] + ":" + port;
    }

    private String ExecuteSay(const String&in arguments)
    {
        if (arguments.empty())
            return "usage: say <text>";

        ChatMessage message;
        message.text = arguments;

        SerializedValue data;
        if (!Session::IsInGame() || !data.Store(message) || !Session::client.Send(data))
            return "not connected";

        return "[chat] (you) " + arguments;
    }

    private String GetStatus()
    {
        NetworkSession@ serverSession = Session::server;
        NetworkSession@ clientSession = Session::client;

        if (serverSession is null || clientSession is null)
            return "network sessions are not set on NetworkConsole";

        String status;

        if (serverSession.IsServer())
            status = "server, players: " + serverSession.GetPeersCount() + "\n";

        if (!clientSession.IsClient())
            return status + "player: offline";

        if (!clientSession.IsConnected())
            return status + "player: connecting...";

        return status + "player " + clientSession.GetLocalPlayer() + ": connected, ping " + String::FromFloat(clientSession.GetRoundTripTime() * 1000.0f, 1) + " ms";
    }
}
