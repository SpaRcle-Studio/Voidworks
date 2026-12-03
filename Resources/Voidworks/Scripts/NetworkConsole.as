/// Сетевые команды консоли для проверки мультиплеера двумя процессами: в одном "host", в другом
/// "connect 127.0.0.1", затем "say текст". Вывод - в DevConsole на этом же объекте.
///
/// Две сессии: сервер этого процесса и соединение игрока. Хост играет как обычный клиент своего сервера
/// (подключен через ConnectLocal), поэтому код игрока одинаковый у хоста и у подключившихся.

class NetworkConsole : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<NetworkSession> server;
    EntityRef<NetworkSession> client;
    uint defaultPort = 27015;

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
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
    }

    void Update(float dt)
    {
        NetworkSession@ serverSession = server.get();
        if (serverSession !is null)
            UpdateServer(serverSession);

        NetworkSession@ clientSession = client.get();
        if (clientSession !is null)
            UpdateClient(clientSession);
    }

    /// Сервер не показывает чат сам: его игрок получает сообщения как клиент
    private void UpdateServer(NetworkSession@ session)
    {
        SerializedValue data;
        while (session.Receive(data)) {
            NetworkMessage@ message;
            if (!data.Restore(@message))
                continue;

            if (cast<ChatMessage>(message) !is null)
                session.SendToOthers(session.GetMessageSender(), data);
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
        NetworkSession@ serverSession = server.get();
        NetworkSession@ clientSession = client.get();

        if (serverSession is null || clientSession is null) {
            result = "network sessions are not set on NetworkConsole";
            return true;
        }

        if (command == "host") {
            result = ExecuteHost(serverSession, clientSession, arguments);
            return true;
        }

        if (command == "connect") {
            result = ExecuteConnect(serverSession, clientSession, arguments);
            return true;
        }

        if (command == "disconnect") {
            if (clientSession.GetRole() == NetworkRole::None && serverSession.GetRole() == NetworkRole::None) {
                result = "not in a game";
                return true;
            }

            clientSession.Stop();
            serverSession.Stop();
            result = "";
            return true;
        }

        if (command == "say") {
            result = ExecuteSay(clientSession, arguments);
            return true;
        }

        if (command == "net") {
            result = GetStatus(serverSession, clientSession);
            return true;
        }

        return false;
    }

    private String ExecuteHost(NetworkSession@ serverSession, NetworkSession@ clientSession, const String&in arguments)
    {
        if (serverSession.GetRole() != NetworkRole::None || clientSession.GetRole() != NetworkRole::None)
            return "already in a game, type 'disconnect' first";

        int port = int(defaultPort);
        if (!arguments.empty()) {
            port = ParsePort(arguments);
            if (port < 0)
                return "usage: host [port]";
        }

        if (!serverSession.Host(uint16(port)))
            return "failed to host, see the log";

        if (!clientSession.ConnectLocal(uint16(port))) {
            serverSession.Stop();
            return "failed to join the own server, see the log";
        }

        return "hosting on port " + port;
    }

    private String ExecuteConnect(NetworkSession@ serverSession, NetworkSession@ clientSession, const String&in arguments)
    {
        if (serverSession.GetRole() != NetworkRole::None || clientSession.GetRole() != NetworkRole::None)
            return "already in a game, type 'disconnect' first";

        const String usage = "usage: connect <address> [port]";

        Vector<String> words = arguments.SplitWords();
        if (words.size() == 0 || words.size() > 2)
            return usage;

        int port = int(defaultPort);
        if (words.size() == 2) {
            port = ParsePort(words[1]);
            if (port < 0)
                return usage;
        }

        if (!clientSession.Connect(words[0], uint16(port)))
            return "failed to connect, see the log";

        return "connecting to " + words[0] + ":" + port;
    }

    private String ExecuteSay(NetworkSession@ clientSession, const String&in arguments)
    {
        if (arguments.empty())
            return "usage: say <text>";

        ChatMessage message;
        message.text = arguments;

        SerializedValue data;
        if (!data.Store(message) || !clientSession.Send(data))
            return "not connected";

        return "[chat] (you) " + arguments;
    }

    /// -1 - не номер порта
    private int ParsePort(const String&in text)
    {
        if (!text.IsInteger())
            return -1;

        const int port = text.ToInt(-1);
        if (port < 0 || port > 65535)
            return -1;

        return port;
    }

    private String GetStatus(NetworkSession@ serverSession, NetworkSession@ clientSession)
    {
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
