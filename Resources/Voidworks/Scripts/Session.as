/// Сетевая игра для всех скриптов: сессии сервера и игрока этого процесса и действия над ними.
/// Сессии выставляет NetworkConsole каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов.
/// Хост играет как обычный клиент своего сервера (ConnectLocal), поэтому код игрока одинаковый у всех.

namespace Session
{
    const uint DEFAULT_PORT = 27015;

    NetworkSession@ server;
    NetworkSession@ client;

    /// Сервер узнал игрока и прислал состояние его персонажа (PlayerJoinReply)
    bool isJoined = false;
    PlayerState playerState;
    /// номер персонажа (PlayersServer)
    uint iteration = 0;
    /// номер прошлого, погибшего персонажа
    uint lostIteration = 0;
    /// персонаж ещё не прибывал в мир (Arrival.as)
    bool isFirstArrival = false;

    /// Игрок в игре. Без Host или Connect играть нельзя
    bool IsInGame()
    {
        return isJoined && client !is null && client.IsConnected();
    }

    /// Сервер мира - этот процесс
    bool IsHost()
    {
        return server !is null && server.IsServer();
    }

    /// Сессия запущена: в игре или еще подключается
    bool IsStarted()
    {
        if (client !is null && client.GetRole() != NetworkRole::None)
            return true;
        return server !is null && server.GetRole() != NetworkRole::None;
    }

    /// Почему закончилась последняя игра, пусто - не заканчивалась
    String GetLeaveReason()
    {
        if (client is null)
            return "";
        return client.GetDisconnectReason();
    }

    /// isPublic false - порт не открывается, другие игроки подключиться не смогут.
    /// Пустая строка - запущено, иначе причина ошибки
    String Host(uint port, bool isPublic)
    {
        if (server is null || client is null)
            return Localization::Get("error.no_sessions");

        if (IsStarted())
            return Localization::Get("error.in_game");

        const bool isHosted = isPublic ? server.Host(uint16(port)) : server.HostLocal(uint16(port));
        if (!isHosted)
            return Localization::Get(isPublic ? "error.open_port" : "error.host", "port", "" + port);

        if (!client.ConnectLocal(uint16(port))) {
            server.Stop();
            return Localization::Get("error.join_own");
        }

        return "";
    }

    /// Пустая строка - подключение началось, результат виден по IsInGame и GetLeaveReason
    String Connect(const String&in address, uint port)
    {
        if (client is null)
            return Localization::Get("error.no_sessions");

        if (IsStarted())
            return Localization::Get("error.in_game");

        if (!client.Connect(address, uint16(port)))
            return Localization::Get("error.connect");

        return "";
    }

    void Leave()
    {
        isJoined = false;
        if (client !is null)
            client.Stop();
        if (server !is null)
            server.Stop();
    }

    /// -1 - не номер порта
    int ParsePort(const String&in text)
    {
        if (!text.IsInteger())
            return -1;

        const int port = text.ToInt(-1);
        if (port < 0 || port > 65535)
            return -1;

        return port;
    }

    /// Скорость игрового времени общая: клиент просит сервер, сервер меняет свои часы и рассылает всем.
    /// Вне игры часы только свои
    void RequestTimeScale(float scale)
    {
        if (!IsInGame()) {
            GameClock::Instance().SetTimeScale(scale);
            return;
        }

        TimeScaleCommand command;
        command.scale = scale;
        Send(command);
    }

    /// Сообщение игрока серверу. false - не отправлено
    bool Send(NetworkMessage@ message)
    {
        SerializedValue data;
        return client !is null && data.Store(message) && client.Send(data);
    }

    /// Сообщение сервера игроку. false - не отправлено: игрок отключился
    bool SendTo(NetworkSession@ session, uint player, NetworkMessage@ message)
    {
        SerializedValue data;
        return data.Store(message) && session.SendTo(player, data);
    }
}
