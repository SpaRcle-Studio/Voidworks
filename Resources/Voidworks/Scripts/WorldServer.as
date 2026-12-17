/// Запуск, загрузка и сохранение мира у хоста. Мир целиком хранит сервер (NetworkConsole), поэтому сохраняет
/// и загружает только хост; подключившиеся игроки присылают перед записью своё состояние.
/// Новый мир запускается не сразу: между играми все скрипты должны увидеть кадр, когда игры нет, и сбросить своё.
/// Вода считается только у хоста: её состояние берётся у его WaterSystem и грузится поверх правок грунта.
/// Отладочный мир (isTemporary) сам не сохраняется; ручное сохранение делает его обычным.

/// Хранилище состояния мира на сервере
interface IWorldStorage
{
    void StoreWorld(WorldSaveData&inout data);
    void RestoreWorld(const WorldSaveData&in data);
}

enum WorldSaveStatus
{
    None,
    Saving,
    Done,
    Failed
}

namespace World
{
    /// Выставляет NetworkConsole: глобальные переменные сбрасываются при перезагрузке скриптов
    WorldServer@ server;
}

class WorldStart
{
    String name;
    /// пусто - мир ещё не сохранялся
    String slot;
    bool isPublic = false;
    uint port = 0;
    bool isTemporary = false;
}

class WorldServer
{
    /// сколько обновлений подряд игры не должно быть перед запуском следующей
    private uint m_idleUpdates = 0;
    private bool m_hasStart = false;
    private WorldStart m_start;
    private WorldSaveData m_loaded;

    private WorldStart m_world;
    private double m_playTime = 0.0;
    private float m_autosaveTimer = 0.0f;
    private Vector<WaterSave> m_water;
    /// тела, чья вода из сохранения ещё не загружена. Загружается один раз: выключенная вместе с телом вода
    /// при возвращении считается заново, а к старому состоянию правки грунта уже не подходят
    private Vector<String> m_pendingWater;

    private WorldSaveStatus m_saveStatus = WorldSaveStatus::None;
    private bool m_isAutosave = false;
    private float m_saveTimer = 0.0f;
    private String m_saveError;
    private String m_startError;

    /// ------------------------------------------ запуск ------------------------------------------

    void StartNew(const WorldStart&in start)
    {
        WorldSaveData empty;
        RequestStart(start, empty);
    }

    /// Пустая строка - мир прочитан и запускается, иначе причина ошибки; текущая игра при ошибке продолжается
    String Load(const String&in slot, bool isPublic, uint port)
    {
        WorldSaveData data;
        const String error = WorldSaves::Read(slot, data);
        if (!error.empty())
            return error;

        WorldStart start;
        start.name = data.name;
        start.slot = WorldSaves::GetWorldSlot(slot);
        start.isPublic = isPublic;
        start.port = port;
        RequestStart(start, data);
        return "";
    }

    bool IsStarting() const
    {
        return m_hasStart;
    }

    /// Почему не запустился последний мир, пусто - запустился
    String GetStartError() const
    {
        return m_startError;
    }

    String GetName() const
    {
        return m_world.name;
    }

    bool IsPublic() const
    {
        return m_world.isPublic;
    }

    bool IsTemporary() const
    {
        return m_world.isTemporary;
    }

    uint GetPort() const
    {
        return m_world.port;
    }

    private void RequestStart(const WorldStart&in start, const WorldSaveData&in data)
    {
        Session::Leave();

        m_start = start;
        m_loaded = data;
        m_hasStart = true;
        m_idleUpdates = 0;
        m_startError = "";
        m_saveStatus = WorldSaveStatus::None;
    }

    private void Start(IWorldStorage@ storage)
    {
        m_hasStart = false;
        m_world = m_start;

        if (WorldContent::view !is null && WorldContent::GetStart().body.empty()) {
            m_startError = Localization::Get("error.no_world");
            Debug::Instance().Warn("WorldServer::Start() : " + m_startError);
            return;
        }

        const String mods = ModManager::Instance().GetSignature();
        if (!m_loaded.mods.empty() && !(m_loaded.mods == mods))
            Debug::Instance().Warn("WorldServer::Start() : the world is saved with other mods: " + m_loaded.mods + "; now: " + mods);

        m_playTime = m_loaded.playTime;
        m_water = m_loaded.water;
        m_pendingWater.clear();
        for (uint i = 0; i < m_water.size(); ++i)
            m_pendingWater.pushBack(m_water[i].body);
        m_autosaveTimer = 0.0f;
        m_saveStatus = WorldSaveStatus::None;

        GameClock@ clock = GameClock::Instance();
        clock.SetPaused(false);
        clock.SetTimeScale(1.0f);
        clock.SetTime(m_loaded.gameTime);

        storage.RestoreWorld(m_loaded);
        WorldSaveData empty;
        m_loaded = empty;

        m_startError = Session::Host(m_world.port, m_world.isPublic);
        if (!m_startError.empty())
            Debug::Instance().Warn("WorldServer::Start() : " + m_startError);
    }

    /// ------------------------------------------ сохранение ------------------------------------------

    /// Запись готова не сразу: результат - в GetSaveStatus
    void Save()
    {
        RequestSave(false);
    }

    WorldSaveStatus GetSaveStatus() const
    {
        return m_saveStatus;
    }

    String GetSaveError() const
    {
        return m_saveError;
    }

    private void RequestSave(bool isAutosave)
    {
        if (m_saveStatus == WorldSaveStatus::Saving) {
            m_isAutosave = m_isAutosave && isAutosave;
            return;
        }

        if (!Session::IsHost()) {
            m_saveError = Localization::Get("error.host_only");
            m_saveStatus = WorldSaveStatus::Failed;
            return;
        }

        Automation::Instance().ClearFlag("world.saved");
        m_saveError = "";
        m_isAutosave = isAutosave;
        m_saveStatus = WorldSaveStatus::Saving;
        /// дольше не ждём: у не ответивших игроков остаётся последнее присланное состояние
        m_saveTimer = 1.5f;
    }

    void Update(NetworkSession@ session, PlayersServer@ players, IWorldStorage@ storage, float dt)
    {
        if (m_hasStart) {
            m_idleUpdates = Session::IsStarted() ? 0 : m_idleUpdates + 1;
            if (m_idleUpdates > 4)
                Start(storage);
            return;
        }

        if (session is null || !session.IsServer()) {
            if (m_saveStatus == WorldSaveStatus::Saving)
                m_saveStatus = WorldSaveStatus::None;
            return;
        }

        m_playTime += double(dt);
        UpdateAutosave(dt);

        if (m_saveStatus != WorldSaveStatus::Saving)
            return;

        if (m_saveTimer >= 1.5f)
            players.RequestStates(session);

        m_saveTimer -= dt;
        if (!players.IsAwaitingStates() || m_saveTimer <= 0.0f)
            Write(session, storage);
    }

    private void UpdateAutosave(float dt)
    {
        const float interval = GameSettings::Get().autosaveInterval * 60.0f;
        if (m_world.isTemporary || interval <= 0.0f || m_saveStatus == WorldSaveStatus::Saving)
            return;

        m_autosaveTimer += dt;
        if (m_autosaveTimer >= interval)
            RequestSave(true);
    }

    private void Write(NetworkSession@ session, IWorldStorage@ storage)
    {
        StoreWater();

        WorldSaveData data;
        data.version = WorldSaves::VERSION;
        data.name = m_world.name;
        data.mods = ModManager::Instance().GetSignature();
        data.gameTime = GameClock::Instance().GetTime();
        data.playTime = m_playTime;
        data.water = m_water;
        storage.StoreWorld(data);

        if (m_world.slot.empty())
            m_world.slot = WorldSaves::FindFreeSlot();
        if (!m_isAutosave)
            m_world.isTemporary = false;

        const String slot = m_isAutosave ? m_world.slot + WorldSaves::AUTO_SUFFIX : m_world.slot;
        m_saveError = WorldSaves::Write(slot, data);
        m_saveStatus = m_saveError.empty() ? WorldSaveStatus::Done : WorldSaveStatus::Failed;
        m_autosaveTimer = 0.0f;

        if (m_saveError.empty()) {
            Debug::Instance().Log("WorldServer::Write() : world '" + m_world.name + "' is saved to '" + slot + "'");
            Automation::Instance().SetFlag("world.saved");
        }
        else
            Debug::Instance().Warn("WorldServer::Write() : " + m_saveError);

        WorldNotice notice;
        if (!m_saveError.empty())
            notice.textId = "notice.save_failed";
        else
            notice.textId = m_isAutosave ? "notice.autosaved" : "notice.saved";

        SerializedValue message;
        if (message.Store(notice))
            session.Send(message);
    }

    /// ------------------------------------------ вода ------------------------------------------

    /// Вода есть только у опорного тела хоста; у остальных остаётся то, что было в загруженном мире
    private void StoreWater()
    {
        PlanetPlayer@ player = LocalPlayer::local;
        WaterSystem@ water = player !is null ? player.GetWater() : null;
        if (water is null || !player.IsSpawned())
            return;

        const String body = player.GetBodyName();
        if (FindPendingWater(body) >= 0)
            return;

        const String state = water.SaveState();

        for (uint i = 0; i < m_water.size(); ++i) {
            if (m_water[i].body == body) {
                m_water[i].state = state;
                return;
            }
        }

        WaterSave save;
        save.body = body;
        save.state = state;
        m_water.pushBack(save);
    }

    private int FindPendingWater(const String&in body) const
    {
        for (uint i = 0; i < m_pendingWater.size(); ++i) {
            if (m_pendingWater[i] == body)
                return int(i);
        }
        return -1;
    }

    /// Вызывается, когда правки грунта тела уже применены: иначе вода оказалась бы в грунте
    void RestoreWater(const String&in body)
    {
        const int pending = FindPendingWater(body);
        if (!Session::IsHost() || pending < 0)
            return;

        PlanetPlayer@ player = LocalPlayer::local;
        WaterSystem@ water = player !is null ? player.GetWater() : null;
        if (water is null || !(player.GetBodyName() == body))
            return;

        m_pendingWater.erase(uint(pending));

        for (uint i = 0; i < m_water.size(); ++i) {
            if (m_water[i].body == body) {
                if (!water.LoadState(m_water[i].state))
                    Debug::Instance().Warn("WorldServer::RestoreWater() : can't load the water of '" + body + "'");
                return;
            }
        }
    }
}
