/// Сетевая часть игры: выставляет сессии в Session, разбирает сообщения игры на сервере и у игрока,
/// консольные команды для проверки двумя процессами: в одном "host", в другом "connect 127.0.0.1", затем "say текст".
/// Вывод - в DevConsole на этом же объекте.
///
/// Две сессии: сервер этого процесса и соединение игрока. Хост играет как обычный клиент своего сервера
/// (подключен через ConnectLocal), поэтому код игрока одинаковый у хоста и у подключившихся.

class NetworkConsole : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<NetworkSession> server;
    EntityRef<NetworkSession> client;

    private DevConsole@ m_console;

    private bool m_wasConnected = false;
    private uint m_lastPlayersCount = 0;

    void Awake()
    {
        ConsoleCommands::Register("host", "host [port]", "start a server and join it", this);
        ConsoleCommands::Register("connect", "connect <address> [port]", "connect to a server", this);
        ConsoleCommands::Register("disconnect", "disconnect", "leave the game, stop the server", this);
        ConsoleCommands::Register("say", "say <text>", "send a message to other players", this);
        ConsoleCommands::Register("net", "net", "network status", this);

        /// хендлы на нативные объекты после перезагрузки скриптов null - берем заново здесь
        gameObject.GetComponent(@m_console);
        UpdateSessions();
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
        @Session::server = null;
        @Session::client = null;
    }

    void Update(float dt)
    {
        UpdateSessions();

        if (Session::server !is null)
            UpdateServer(Session::server);

        if (Session::client !is null)
            UpdateClient(Session::client);
    }

    private void UpdateSessions()
    {
        @Session::server = server.get();
        @Session::client = client.get();
    }

    /// Сервер не показывает чат сам: его игрок получает сообщения как клиент
    private void UpdateServer(NetworkSession@ session)
    {
        SerializedValue data;
        while (session.Receive(data)) {
            NetworkMessage@ message;
            if (!data.Restore(@message))
                continue;

            if (cast<ChatMessage>(message) !is null) {
                session.SendToOthers(session.GetMessageSender(), data);
                continue;
            }

            TimeScaleCommand@ timeScale = cast<TimeScaleCommand>(message);
            if (timeScale !is null)
                GameClock::Instance().SetTimeScale(Math::Max(timeScale.scale, 0.0f));
        }

        const uint playersCount = session.IsServer() ? session.GetPeersCount() : 0;
        if (playersCount != m_lastPlayersCount) {
            m_lastPlayersCount = playersCount;
            Print("players on the server: " + playersCount);
        }
    }

    private void UpdateClient(NetworkSession@ session)
    {
        SerializedValue data;
        while (session.Receive(data)) {
            NetworkMessage@ message;
            if (!data.Restore(@message))
                continue;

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

    /// ------------------------------------------ команды ------------------------------------------

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out result)
    {
        if (command == "host") {
            result = ExecuteHost(arguments);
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

        return false;
    }

    private String ExecuteHost(const String&in arguments)
    {
        int port = int(Session::DEFAULT_PORT);
        if (!arguments.empty()) {
            port = Session::ParsePort(arguments);
            if (port < 0)
                return "usage: host [port]";
        }

        const String error = Session::Host(uint(port));
        if (!error.empty())
            return error;

        return "hosting on port " + port;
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
