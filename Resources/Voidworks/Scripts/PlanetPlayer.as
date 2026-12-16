/// Игрок на сферической планете.
/// Ходьба: CharacterController, ось капсулы и "вверх" - против гравитации GravityField планеты.
/// Плавание: центр игрока глубже swimDepth под поверхностью воды (WaterSystem опорного тела) - гравитации нет, движение
/// по взгляду камеры, Space/C - вверх/вниз; без команды вниз вода выталкивает центр к floatDepth (голова над водой).
/// Space, стоя на дне у поверхности, - прыжок на берег.
/// Течение (WaterSystem::GetFlowAt) сносит плывущего со скоростью воды × currentDrift, идущего вброд - слабее, по глубине.
/// Полёт (F): без гравитации и коллизий, Shift - ускорение, Ctrl - ещё быстрее (для облёта планеты),
/// Alt - перелёты между планетами (множители перемножаются).
/// Объект игрока ориентируется по гравитации целиком, камера - дочерний объект (тангаж).
/// Появление в игре: все игроки - в одной точке тела spawnBody. Коллизия террейна строится не сразу и только рядом
/// с игроком, поэтому он висит в точке без гравитации, пока луч вниз не найдет землю, и только тогда ставится на нее.
/// Игрок, уже игравший в этом мире, появляется там, где его запомнил сервер (PlayerState): он висит в этой точке,
/// пока не применены правки грунта и под ним нет земли.
/// Новый персонаж и следующий после смерти прилетают в капсуле (Prologue.as): пока она летит (m_isPassenger), положением,
/// камерой и временем посадки управляет пролог, после посадки он зовёт Disembark.
/// Стоящий на земле игрок - флаг Automation "player.spawned" (его ждут внешние тесты).
/// Пока игрок спит или мертв (PlayerVitals), управления и обзора нет; после смерти PlayerVitals вызывает Respawn.
/// Чит: Ctrl+1-9 - телепорт на тела системы (Меркурий ... Нептун, 3 - Земля, 4 - Луна) на дневную сторону, в полёт;
/// Ctrl+0 - к Солнцу, в трёх радиусах от центра. Без Ctrl цифры выбирают ячейку инвентаря (PlayerInventory).
/// Чит: колесо мыши - скорость игрового времени (GameClock), шаг timeScaleStep за щелчок.
/// Консоль: tp <тело> - то же, что телепорт клавишами.

namespace LocalPlayer
{
    /// Выставляет PlanetPlayer каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    PlanetPlayer@ local;
}

class PlanetPlayer : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<GameObject> camera;
    EntityRef<GameObject> planet;
    EntityRef<GameObject> solarSystem;

    float walkSpeed = 5.0f;
    float runSpeed = 12.0f;
    float jumpSpeed = 6.0f;
    float swimSpeed = 2.5f;
    float swimSprintSpeed = 4.5f;
    /// глубина центра игрока (м), с которой он плывёт; выходит из воды на 0.15 м мельче
    float swimDepth = 0.4f;
    /// камера на 0.7 м выше центра: ближе к воде ближняя плоскость при взгляде вниз режет поверхность
    float floatDepth = 0.3f;
    /// доля скорости течения, с которой сносит плывущего
    float currentDrift = 1.0f;
    float flySpeed = 30.0f;
    float flyBoost = 15.0f;
    float flyTurboBoost = 300.0f;
    /// для перелётов между планетами, умножается вместе с остальными
    float flyHyperBoost = 100.0f;
    float mouseSensitivity = 0.1f;
    float alignSpeed = 8.0f;
    /// высота (в радиусах тела), с которой в полёте начинает выравниваться горизонт
    float flightAlignAltitude = 1.0f;
    float minMoveDistance = 0.001f;
    bool startFlying = false;

    /// Точка появления: направление от центра тела spawnBody в его осях и примерная высота над его радиусом.
    /// Точную высоту находит луч вниз. 24.75 градуса северной широты, 177.6 долготы: луг у озера, лес в сотне метров
    String spawnBody = "Earth";
    FVector3 spawnDirection = FVector3(-0.90734658f, 0.41865974f, 0.03802909f);
    float spawnAltitude = 96.0f;
    /// на сколько выше найденной земли ставится игрок
    float spawnLift = 1.5f;
    /// Коллизия есть только в паре чанков от игрока: если под точкой ее нет дольше spawnScanDwell секунд,
    /// точка ожидания сдвигается на spawnScanStep выше, затем ниже и т.д., до spawnScanRange
    float spawnScanStep = 60.0f;
    float spawnScanRange = 2000.0f;
    float spawnScanDwell = 1.0f;
    /// Столько секунд ждет первая точка: после дальнего переноса (возрождение с другой планеты) террейн у точки
    /// строится с нуля, и сдвиг точки раньше, чем появится коллизия, сбивает ее построение
    float spawnSettleTime = 15.0f;

    float timeScaleStep = 2.0f;
    float minTimeScale = 0.0625f;
    float maxTimeScale = 100000000.0f;

    private CharacterController@ m_controller;
    private GravityField@ m_gravityField;
    private CelestialSystem@ m_system;
    private CursorLock m_cursorLock;

    private FVector3 m_up;
    private FVector3 m_forward;
    private float m_pitch = 0.0f;
    private float m_pitchSign = -1.0f;
    private float m_verticalSpeed = 0.0f;
    private bool m_isFlying = true;
    private bool m_isSwimming = false;
    private bool m_isOnGround = false;
    private bool m_isInWater = false;
    /// скорость течения у центра игрока по прошлому шагу физики
    private FVector3 m_waterFlow;
    /// после прыжка из воды игрок не плывёт, пока не вылетит из неё
    private float m_swimBlockTime = 0.0f;
    private bool m_isInitialized = false;
    private bool m_isInGame = false;
    private bool m_isSpawning = false;
    private bool m_isPassenger = false;
    private int m_spawnScanIndex = 0;
    private float m_spawnScanTime = 0.0f;
    /// высота земли над радиусом тела, найденная прошлым появлением: следующее ищет с нее
    private float m_spawnGroundAltitude = 0.0f;

    private bool m_isRestoring = false;
    private PlayerState m_restoredState;
    private float m_restoreTime = 0.0f;

    /// настройка, уже применённая к камере
    private float m_fieldOfView = 0.0f;

    /// ------------------------------------------ векторная математика ------------------------------------------

    /// Нормализация с запасным вектором для почти нулевой длины
    private FVector3 Norm(const FVector3&in a, const FVector3&in fallback)
    {
        const float length = a.Length();
        if (length < 0.000001f)
            return fallback;
        return a / length;
    }

    /// Поворот вектора вокруг единичной оси на угол в градусах (Родриг)
    private FVector3 RotateAround(const FVector3&in v, const FVector3&in axis, float degrees)
    {
        const float angle = degrees * 0.0174532925f;
        const float c = Math::Cos(angle);
        const float s = Math::Sin(angle);
        return v * c + axis.Cross(v) * s + axis * (axis.Dot(v) * (1.0f - c));
    }

    /// Кватернион из ортонормированного базиса: локальные X = right, Y = up, Z = forward
    private Quaternion QuaternionFromBasis(const FVector3&in right, const FVector3&in up, const FVector3&in forward)
    {
        Quaternion q;
        const float trace = right.x + up.y + forward.z;
        if (trace > 0.0f) {
            const float s = Math::Sqrt(trace + 1.0f) * 2.0f;
            q.w = 0.25f * s;
            q.x = (up.z - forward.y) / s;
            q.y = (forward.x - right.z) / s;
            q.z = (right.y - up.x) / s;
        }
        else if (right.x > up.y && right.x > forward.z) {
            const float s = Math::Sqrt(1.0f + right.x - up.y - forward.z) * 2.0f;
            q.w = (up.z - forward.y) / s;
            q.x = 0.25f * s;
            q.y = (up.x + right.y) / s;
            q.z = (forward.x + right.z) / s;
        }
        else if (up.y > forward.z) {
            const float s = Math::Sqrt(1.0f + up.y - right.x - forward.z) * 2.0f;
            q.w = (forward.x - right.z) / s;
            q.x = (up.x + right.y) / s;
            q.y = 0.25f * s;
            q.z = (forward.y + up.z) / s;
        }
        else {
            const float s = Math::Sqrt(1.0f + forward.z - right.x - up.y) * 2.0f;
            q.w = (right.y - up.x) / s;
            q.x = (forward.x + right.z) / s;
            q.y = (forward.y + up.z) / s;
            q.z = 0.25f * s;
        }
        return q;
    }

    /// ------------------------------------------ жизненный цикл ------------------------------------------

    void Awake()
    {
        /// курсор захватывается только в игре: до нее он нужен меню
        m_cursorLock.SetLockMode(CursorLockMode::PlayMode);

        if (gameObject is null)
            return;

        @m_controller = cast<CharacterController@>(gameObject.GetComponent("CharacterController"));

        GameObject@ planetObject = planet.get();
        if (planetObject !is null)
            @m_gravityField = cast<GravityField@>(planetObject.GetComponent("GravityField"));

        GameObject@ systemObject = solarSystem.get();
        if (systemObject !is null)
            @m_system = cast<CelestialSystem@>(systemObject.GetComponent("CelestialSystem"));

        m_isFlying = startFlying;
        @LocalPlayer::local = this;

        ConsoleCommands::Register("tp", "tp <mercury|venus|earth|moon|mars|jupiter|saturn|uranus|neptune|sun>", "teleport to a body, on the day side", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);

        if (LocalPlayer::local is this)
            @LocalPlayer::local = null;
    }

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!(command == "tp"))
            return false;

        String name = arguments;
        name.ToLowerInPlace();

        if (name == "mercury") TeleportTo("Mercury", 1500.0f, 0.0f);
        else if (name == "venus") TeleportTo("Venus", 1500.0f, 0.0f);
        else if (name == "earth") TeleportTo("Earth", 2500.0f, 0.0f);
        else if (name == "moon") TeleportTo("Moon", 1000.0f, 0.0f);
        else if (name == "mars") TeleportTo("Mars", 1500.0f, 0.0f);
        else if (name == "jupiter") TeleportTo("Jupiter", 0.0f, 0.6f);
        else if (name == "saturn") TeleportTo("Saturn", 0.0f, 0.6f);
        else if (name == "uranus") TeleportTo("Uranus", 0.0f, 0.6f);
        else if (name == "neptune") TeleportTo("Neptune", 0.0f, 0.6f);
        else if (name == "sun") TeleportTo("Sun", 0.0f, 2.0f);
        else {
            output = "unknown body '" + arguments + "'";
            return true;
        }

        output = "teleported to " + name;
        return true;
    }

    /// ------------------------------------------ телепорт (чит) ------------------------------------------

    private void HandleTeleport()
    {
        Input@ input = Input::Instance();
        if (!input.GetKey(KeyCode::LCtrl))
            return;

        /// высота над радиусом: метры + доля радиуса (газовые гиганты - вид с орбиты)
        if (input.GetKeyDown(KeyCode::_1)) TeleportTo("Mercury", 1500.0f, 0.0f);
        if (input.GetKeyDown(KeyCode::_2)) TeleportTo("Venus", 1500.0f, 0.0f);
        if (input.GetKeyDown(KeyCode::_3)) TeleportTo("Earth", 2500.0f, 0.0f);
        if (input.GetKeyDown(KeyCode::_4)) TeleportTo("Moon", 1000.0f, 0.0f);
        if (input.GetKeyDown(KeyCode::_5)) TeleportTo("Mars", 1500.0f, 0.0f);
        if (input.GetKeyDown(KeyCode::_6)) TeleportTo("Jupiter", 0.0f, 0.6f);
        if (input.GetKeyDown(KeyCode::_7)) TeleportTo("Saturn", 0.0f, 0.6f);
        if (input.GetKeyDown(KeyCode::_8)) TeleportTo("Uranus", 0.0f, 0.6f);
        if (input.GetKeyDown(KeyCode::_9)) TeleportTo("Neptune", 0.0f, 0.6f);
        if (input.GetKeyDown(KeyCode::_0)) TeleportTo("Sun", 0.0f, 2.0f);
    }

    /// ------------------------------------------ скорость времени (чит) ------------------------------------------

    private void HandleTimeScale()
    {
        const int wheel = Input::Instance().GetMouseWheel();
        if (wheel == 0)
            return;

        GameClock@ clock = GameClock::Instance();
        /// с нуля (время остановлено) умножением не выйти
        const float current = Math::Max(clock.GetTimeScale(), minTimeScale);
        Session::RequestTimeScale(Math::Clamp(current * Math::Pow(timeScaleStep, float(wheel)), minTimeScale, maxTimeScale));
    }

    private void TeleportTo(const String&in bodyName, float altitude, float altitudeInRadii)
    {
        if (m_system is null || m_isPassenger || !m_system.SwitchReferenceByName(bodyName))
            return;

        const FVector3 center = m_system.GetReferenceCenter();
        const float radius = float(m_system.GetReferenceRadius());

        /// дневная сторона, умеренные широты: между направлением на звезду и северным полюсом тела (+Y)
        const FVector3 toStar = m_system.GetReferenceStarDirection();
        const FVector3 direction = Norm(toStar + FVector3(0.0f, 0.4f, 0.0f), FVector3(1.0f, 0.0f, 0.0f));

        PlaceInFlight(center + direction * (radius * (1.0f + altitudeInRadii) + altitude), direction);
    }

    /// В полете: с включенным контроллером позиция вернулась бы к его собственной
    void PlaceInFlight(const FVector3&in position, const FVector3&in up)
    {
        PlaceAt(position, up);

        m_isFlying = true;
        ApplyFlyMode();
    }

    void LookAt(const FVector3&in target)
    {
        const FVector3 view = Norm(target - camera.get().GetTransform().GetGlobalTranslation(), m_forward);
        const float height = Math::Clamp(view.Dot(m_up), -1.0f, 1.0f);
        m_forward = Norm(view - m_up * height, m_forward);
        const FVector3 right = Norm(m_up.Cross(m_forward), FVector3(1.0f, 0.0f, 0.0f));
        gameObject.GetTransform().SetQuaternion(QuaternionFromBasis(right, m_up, m_forward));
        m_pitch = -Math::Asin(height) * 57.2957795f;
        /// в полёте тангаж берётся из поворота камеры (UpdateUp)
        camera.get().GetTransform().SetRotationXYZ(m_pitch, 0.0f, 0.0f);
    }

    /// Взгляд - по касательной в сторону полюса
    private void PlaceAt(const FVector3&in position, const FVector3&in up)
    {
        Transform@ transform = gameObject.GetTransform();
        transform.SetGlobalTranslation(position);

        m_up = up;
        const FVector3 pole = FVector3(0.0f, 1.0f, 0.0f);
        m_forward = Norm(pole - m_up * pole.Dot(m_up), FVector3(0.0f, 0.0f, 1.0f));
        const FVector3 right = Norm(m_up.Cross(m_forward), FVector3(1.0f, 0.0f, 0.0f));
        transform.SetQuaternion(QuaternionFromBasis(right, m_up, m_forward));
        m_pitch = 0.0f;
    }

    /// ------------------------------------------ появление ------------------------------------------

    /// После смерти: следующий персонаж прилетает в капсуле, без пролога (тестовая сцена) - сразу в точке появления
    void Respawn()
    {
        if (!m_isInGame)
            return;

        Automation::Instance().ClearFlag("player.spawned");
        if (!Prologue::Begin(false))
            BeginSpawn();
    }

    /// Капсула взяла персонажа: без коллизий и гравитации, трансформ двигает пролог
    void Board()
    {
        m_isPassenger = true;
        m_isSpawning = false;
        m_isRestoring = false;
        m_isFlying = true;
        ApplyFlyMode();
        Automation::Instance().ClearFlag("player.spawned");
    }

    /// Персонаж стоит в точке position, взгляд - вдоль forward с наклоном pitch (градусы, вниз - больше нуля)
    void Disembark(const FVector3&in position, const FVector3&in up, const FVector3&in forward, float pitch)
    {
        PlaceAt(position, up);
        m_forward = Norm(forward - m_up * forward.Dot(m_up), m_forward);
        const FVector3 right = Norm(m_up.Cross(m_forward), FVector3(1.0f, 0.0f, 0.0f));
        gameObject.GetTransform().SetQuaternion(QuaternionFromBasis(right, m_up, m_forward));
        m_pitch = pitch;

        m_isPassenger = false;
        m_isInitialized = true;
        m_isFlying = startFlying;
        ApplyFlyMode();
        Automation::Instance().SetFlag("player.spawned");
    }

    /// Капсуле негде сесть: обычное появление
    void CancelFlight()
    {
        m_isPassenger = false;
        if (m_isInGame)
            BeginSpawn();
    }

    /// Без небесных тел (тестовая сцена) игрок появляется там, где стоит в сцене
    private void BeginSpawn()
    {
        if (m_system is null || !m_system.SwitchReferenceByName(spawnBody)) {
            Automation::Instance().SetFlag("player.spawned");
            return;
        }

        m_isSpawning = true;
        m_spawnScanIndex = 0;
        m_spawnScanTime = 0.0f;

        /// пока земли нет, игрок без коллизий и гравитации
        m_isFlying = true;
        ApplyFlyMode();

        /// CelestialSystem выбирает опорное тело по наблюдателю: игрок, оставшийся до следующего кадра у прежнего
        /// тела, вернул бы его опорным
        UpdateSpawn(0.0f);
    }

    private bool IsReferenceBody(const String&in name)
    {
        CelestialBody@ body = m_system.referenceBody.get();
        return body !is null && body.GetGameObject().GetName() == name;
    }

    /// 0, +step, -step, +2*step, -2*step...
    private float GetSpawnScanOffset(int index)
    {
        if (index % 2 == 1)
            return spawnScanStep * float((index + 1) / 2);
        return -spawnScanStep * float(index / 2);
    }

    private void UpdateSpawn(float dt)
    {
        if (!IsReferenceBody(spawnBody) && !m_system.SwitchReferenceByName(spawnBody))
            return;

        const FVector3 up = Norm(spawnDirection, FVector3(0.0f, 1.0f, 0.0f));
        const float radius = float(m_system.GetReferenceRadius());
        const FVector3 center = m_system.GetReferenceCenter();
        const FVector3 point = center + up * (radius + spawnAltitude + m_spawnGroundAltitude + GetSpawnScanOffset(m_spawnScanIndex));

        FVector3 ground;
        if (FindGround(point + up * spawnScanStep, -up, spawnScanStep * 2.0f, ground)) {
            m_spawnGroundAltitude = (ground - center).Length() - radius - spawnAltitude;
            PlaceAt(ground + up * spawnLift, up);
            m_isSpawning = false;
            m_isInitialized = true;
            m_isFlying = startFlying;
            ApplyFlyMode();
            Automation::Instance().SetFlag("player.spawned");
            return;
        }

        /// игрок и есть наблюдатель террейна: держим его в точке, чтобы рядом строилась коллизия
        PlaceAt(point, up);

        m_spawnScanTime += dt;
        if (m_spawnScanTime < (m_spawnScanIndex == 0 ? spawnSettleTime : spawnScanDwell))
            return;

        m_spawnScanTime = 0.0f;
        ++m_spawnScanIndex;
        if (Math::Abs(GetSpawnScanOffset(m_spawnScanIndex)) > spawnScanRange)
            m_spawnScanIndex = 0;
    }

    /// ------------------------------------------ сохранение ------------------------------------------

    /// Персонаж стоит в мире, а не ждёт земли в точке появления
    bool IsSpawned() const
    {
        return m_isInGame && m_isInitialized && !m_isSpawning && !m_isRestoring && !m_isPassenger;
    }

    /// Имя опорного тела, пусто - сцена без небесных тел
    String GetBodyName() const
    {
        CelestialBody@ body = m_system !is null ? m_system.referenceBody.get() : null;
        return body !is null ? body.GetGameObject().GetName() : "";
    }

    void StoreState(PlayerState@ state)
    {
        state.body = GetBodyName();
        if (state.body.empty())
            return;

        state.position = gameObject.GetTransform().GetGlobalTranslation() - m_system.GetReferenceCenter();
        state.up = m_up;
        state.forward = m_forward;
        state.pitch = m_pitch;
        state.isFlying = m_isFlying;
        state.isValid = true;
    }

    /// false - возвращать некуда, нужно обычное появление
    private bool BeginRestore()
    {
        m_restoredState = Session::playerState;
        if (!m_restoredState.isValid || m_restoredState.isDead || m_system is null || !m_system.SwitchReferenceByName(m_restoredState.body))
            return false;

        m_isRestoring = true;
        m_restoreTime = 0.0f;
        m_isFlying = true;
        ApplyFlyMode();
        UpdateRestore(0.0f);
        return true;
    }

    private void UpdateRestore(float dt)
    {
        if (!IsReferenceBody(m_restoredState.body) && !m_system.SwitchReferenceByName(m_restoredState.body))
            return;

        const FVector3 position = m_system.GetReferenceCenter() + m_restoredState.position;
        PlaceAt(position, m_restoredState.up);
        m_forward = Norm(m_restoredState.forward - m_up * m_restoredState.forward.Dot(m_up), m_forward);
        const FVector3 right = Norm(m_up.Cross(m_forward), FVector3(1.0f, 0.0f, 0.0f));
        gameObject.GetTransform().SetQuaternion(QuaternionFromBasis(right, m_up, m_forward));
        m_pitch = m_restoredState.pitch;

        m_restoreTime += dt;
        if (!m_restoredState.isFlying && m_restoreTime < spawnSettleTime && !HasSupport(position))
            return;

        m_isRestoring = false;
        m_isInitialized = true;
        m_isFlying = m_restoredState.isFlying;
        ApplyFlyMode();
        Automation::Instance().SetFlag("player.spawned");
    }

    /// Под игроком построена земля или его держит вода. Секунда - чтобы чанки перестроились после правок грунта
    private bool HasSupport(const FVector3&in position)
    {
        if (m_restoreTime < 1.0f || !TerrainEdits::IsSynced())
            return false;

        WaterSystem@ water = GetWater();
        if (water !is null && water.IsUnderwater(position))
            return true;

        FVector3 ground;
        return FindGround(position, -m_up, 5.0f, ground);
    }

    /// Первое попадание луча не в сетевой объект: на точке появления могут стоять другие игроки
    bool FindGround(const FVector3&in origin, const FVector3&in direction, float length, FVector3&out ground)
    {
        FVector3 start = origin;
        float remaining = length;

        for (int i = 0; i < 4 && remaining > 0.0f; ++i) {
            Optional<RayCastHit>@ result = RayCast3D::Instance().CastSingle(start, direction, remaining, LayerMask());
            if (result is null || !result.hasValue())
                return false;

            RayCastHit@ hit = result.get();
            if (!IsNetworkObject(hit.GetSceneObject())) {
                ground = hit.position;
                return true;
            }

            const float skip = hit.distance + 0.05f;
            start = start + direction * skip;
            remaining -= skip;
        }

        return false;
    }

    private bool IsNetworkObject(SceneObject@ object)
    {
        if (object is null)
            return false;

        if (object.GetComponent("NetworkObject") !is null)
            return true;

        SceneObject@ root = object.GetRoot();
        return root !is null && root.GetComponent("NetworkObject") !is null;
    }

    private FVector3 GetGravity(const FVector3&in position)
    {
        if (m_gravityField is null)
            return FVector3(0.0f, -9.81f, 0.0f);
        /// Сумма всех активных полей: поле планеты выключается, когда опорным становится другое тело (Луна)
        return m_gravityField.GetTotalGravityAt(position);
    }

    private void InitializeOrientation()
    {
        Transform@ transform = gameObject.GetTransform();
        const FVector3 position = transform.GetGlobalTranslation();
        m_up = Norm(-GetGravity(position), FVector3(0.0f, 1.0f, 0.0f));

        /// Начальное направление взгляда - любая касательная
        FVector3 helper = FVector3(0.0f, 0.0f, 1.0f);
        if (Math::Abs(helper.Dot(m_up)) > 0.9f)
            helper = FVector3(1.0f, 0.0f, 0.0f);
        m_forward = Norm(helper - m_up * helper.Dot(m_up), FVector3(0.0f, 0.0f, 1.0f));

        m_isInitialized = true;
        ApplyFlyMode();
    }

    /// Объект игрока может повернуть не только скрипт: при смене опорного тела (CelestialSystem) игрок переносится
    /// в оси нового тела. Базис берётся из трансформа, иначе старые векторы вернули бы прежний поворот
    private void ReadBasisFromTransform()
    {
        Transform@ transform = gameObject.GetTransform();
        m_up = Norm(transform.TransformDirection(FVector3(0.0f, 1.0f, 0.0f)), m_up);
        m_forward = Norm(transform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f)), m_forward);
    }

    private void ApplyFlyMode()
    {
        /// В полёте коллизии нет: на скорости в сотни м/с коллизия чанков всё равно не успевает строиться
        if (m_controller !is null)
            m_controller.SetEnabled(!m_isFlying);
        m_verticalSpeed = 0.0f;
    }

    private FVector3 GetViewDirection()
    {
        GameObject@ cameraObject = camera.get();
        if (cameraObject is null)
            return m_forward;
        return cameraObject.GetTransform().TransformDirection(FVector3(0.0f, 0.0f, 1.0f));
    }

    /// В полёте горизонт выравнивается постепенно по мере снижения: на краю поля тела "вверх" отличается
    /// почти на 180 градусов, и быстрый поворот переворачивает небо вокруг взгляда
    private float GetFlightAlignWeight(const FVector3&in position)
    {
        if (!m_isFlying || m_system is null)
            return 1.0f;

        const float radius = float(m_system.GetReferenceRadius());
        if (radius <= 0.0f)
            return 1.0f;

        const float altitude = (position - m_system.GetReferenceCenter()).Length() - radius;
        const float weight = Math::Clamp(1.0f - altitude / (radius * flightAlignAltitude), 0.0f, 1.0f);
        return weight * weight;
    }

    /// Плавно поворачивает базис игрока за новым "вверх" (гравитация меняется при движении по сфере)
    private void UpdateUp(const FVector3&in position, const FVector3&in view, float dt)
    {
        const FVector3 gravity = GetGravity(position);
        if (gravity.Length() < 0.001f)
            return; /// в открытом космосе ориентация сохраняется

        const FVector3 targetUp = Norm(-gravity, m_up);
        const float factor = Math::Clamp(alignSpeed * dt * GetFlightAlignWeight(position), 0.0f, 1.0f);
        m_up = Norm(m_up + (targetUp - m_up) * factor, targetUp);

        /// forward остаётся в касательной плоскости
        const FVector3 tangentForward = Norm(m_forward - m_up * m_forward.Dot(m_up), m_forward);

        if (!m_isFlying || camera.get() is null) {
            m_forward = tangentForward;
            return;
        }

        /// При входе в поле нового тела "вверх" поворачивается почти на 180 градусов: взгляд сохраняется,
        /// меняются только рыскание и тангаж, иначе проекция на горизонт разворачивает камеру
        const float sinPitch = Math::Clamp(view.Dot(m_up), -1.0f, 1.0f);
        m_forward = Norm(view - m_up * sinPitch, tangentForward);
        m_pitch = Math::Clamp(m_pitchSign * Math::Asin(sinPitch) * 57.2957795f, -89.0f, 89.0f);
    }

    /// Без Host или Connect игрок стоит, курсор свободен для меню; в игре курсор свободен, пока открыто меню или инвентарь
    private bool UpdateInGame()
    {
        const bool isInGame = Session::IsInGame();

        if (isInGame && !PlayerItems::IsInventoryOpen() && !Building::IsMenuOpen() && !Menu::IsOpen())
            m_cursorLock.Lock();
        else
            m_cursorLock.Unlock();

        if (isInGame == m_isInGame)
            return isInGame;

        m_isInGame = isInGame;
        Automation::Instance().ClearFlag("player.spawned");

        m_isSpawning = false;
        m_isRestoring = false;
        m_isPassenger = false;
        if (isInGame && !BeginRestore()) {
            const bool isDead = Session::playerState.isValid && Session::playerState.isDead;
            if ((!Session::hasPrologue && !isDead) || !Prologue::Begin(!isDead))
                BeginSpawn();
        }

        return isInGame;
    }

    private void ApplyFieldOfView()
    {
        const float fieldOfView = GameSettings::Get().fieldOfView;
        GameObject@ cameraObject = camera.get();
        if (cameraObject is null || Math::Abs(fieldOfView - m_fieldOfView) < 0.01f)
            return;

        Camera@ component;
        if (cameraObject.GetComponent(@component)) {
            component.FOV = fieldOfView;
            m_fieldOfView = fieldOfView;
        }
    }

    void Update(float dt)
    {
        @LocalPlayer::local = this;
        ApplyFieldOfView();

        if (gameObject is null || !UpdateInGame() || m_isPassenger)
            return;

        if (m_isSpawning) {
            UpdateSpawn(dt);
            return;
        }

        if (m_isRestoring) {
            UpdateRestore(dt);
            return;
        }

        if (!m_isInitialized)
            InitializeOrientation();
        else
            ReadBasisFromTransform();

        Input@ input = Input::Instance();
        const bool isIncapacitated = PlayerControl::IsBlocked();

        if (!isIncapacitated) {
            if (input.GetKeyDown(KeyCode::F)) {
                m_isFlying = !m_isFlying;
                ApplyFlyMode();
            }

            HandleTeleport();
            if (!PlayerItems::IsInventoryOpen())
                HandleTimeScale();
        }

        /// Знак тангажа относительно "вверх" зависит от осей камеры - берётся из текущего поворота
        const FVector3 view = GetViewDirection();
        if (Math::Abs(m_pitch) > 2.0f)
            m_pitchSign = (view.Dot(m_up) * m_pitch) < 0.0f ? -1.0f : 1.0f;

        Transform@ transform = gameObject.GetTransform();
        UpdateUp(transform.GetGlobalTranslation(), view, dt);

        /// ---- обзор: рыскание вокруг "вверх" игрока, тангаж - у камеры. Пока набирается текст (консоль) или открыт
        /// инвентарь, или игрок спит или мертв, обзор стоит
        FVector2 mouseDrag = input.GetMouseDrag();
        if (input.IsKeyboardCaptured() || PlayerItems::IsInventoryOpen() || Building::IsMenuOpen() || isIncapacitated) {
            mouseDrag.x = 0.0f;
            mouseDrag.y = 0.0f;
        }
        const float sensitivity = mouseSensitivity * GameSettings::Get().mouseSensitivity;
        m_forward = Norm(RotateAround(m_forward, m_up, mouseDrag.x * sensitivity), m_forward);

        const FVector3 right = Norm(m_up.Cross(m_forward), FVector3(1.0f, 0.0f, 0.0f));
        transform.SetQuaternion(QuaternionFromBasis(right, m_up, m_forward));

        m_pitch += mouseDrag.y * sensitivity;
        if (m_pitch < -89.0f) m_pitch = -89.0f;
        if (m_pitch > 89.0f) m_pitch = 89.0f;

        GameObject@ cameraObject = camera.get();
        if (cameraObject !is null)
            cameraObject.GetTransform().SetRotationXYZ(m_pitch, 0.0f, 0.0f);

        if (m_isFlying)
            UpdateFlight(transform, dt);
    }

    private FVector3 GetInputDirection(bool withVertical)
    {
        Input@ input = Input::Instance();
        FVector3 direction = FVector3::Zero();
        if (PlayerControl::IsBlocked())
            return direction;

        const FVector3 right = m_up.Cross(m_forward);

        FVector3 forward = m_forward;
        /// в полёте летим туда, куда смотрит камера (с учётом тангажа)
        if (withVertical) {
            GameObject@ cameraObject = camera.get();
            if (cameraObject !is null)
                forward = cameraObject.GetTransform().TransformDirection(FVector3(0.0f, 0.0f, 1.0f));
        }

        if (input.GetKey(KeyCode::W)) direction += forward;
        if (input.GetKey(KeyCode::S)) direction -= forward;
        if (input.GetKey(KeyCode::D)) direction += right;
        if (input.GetKey(KeyCode::A)) direction -= right;

        if (withVertical) {
            if (input.GetKey(KeyCode::Space)) direction += m_up;
            if (input.GetKey(KeyCode::C)) direction -= m_up;
        }

        return Norm(direction, FVector3::Zero());
    }

    private void UpdateFlight(Transform@ transform, float dt)
    {
        Input@ input = Input::Instance();

        float speed = flySpeed;
        if (input.GetKey(KeyCode::LShift))
            speed *= flyBoost;
        if (input.GetKey(KeyCode::LCtrl))
            speed *= flyTurboBoost;
        if (input.GetKey(KeyCode::LAlt))
            speed *= flyHyperBoost;

        const FVector3 direction = GetInputDirection(true);
        transform.SetGlobalTranslation(transform.GetGlobalTranslation() + direction * (speed * dt));
    }

    /// Центр игрока в воде (по прошлому шагу физики)
    bool IsInWater() const
    {
        return m_isInWater;
    }

    bool IsSwimming() const
    {
        return m_isSwimming;
    }

    /// Стоит или идёт по земле (по прошлому шагу физики)
    bool IsOnGround() const
    {
        return m_isOnGround;
    }

    bool IsFlying() const
    {
        return m_isFlying;
    }

    /// Вода опорного тела, null - её нет
    WaterSystem@ GetWater()
    {
        return PlanetWater::Find(m_system);
    }

    /// Глубина центра игрока под поверхностью воды; ниже нуля - над водой или воды нет
    private float UpdateWaterState(const FVector3&in position, float dt)
    {
        WaterSystem@ water = PlanetWater::Find(m_system);
        float depth = -1.0f;
        m_waterFlow = FVector3(0.0f, 0.0f, 0.0f);
        if (water !is null && water.IsUnderwater(position)) {
            depth = water.GetDepthAt(position);
            m_waterFlow = water.GetFlowAt(position);
        }

        m_isInWater = depth > 0.0f;
        m_swimBlockTime -= dt;
        m_isSwimming = m_swimBlockTime <= 0.0f && (m_isSwimming ? depth > swimDepth - 0.15f : depth > swimDepth);
        return depth;
    }

    private void Swim(float depth, float dt)
    {
        Input@ input = Input::Instance();
        const float speed = input.GetKey(KeyCode::LShift) ? swimSprintSpeed : swimSpeed;

        FVector3 velocity = GetInputDirection(true) * speed;
        const float vertical = velocity.Dot(m_up);

        /// У поверхности вверх не всплыть: голова и так над водой
        if (depth < floatDepth && vertical > 0.0f)
            velocity -= m_up * vertical;

        /// Ныряние (взгляд или C вниз) не выталкивается
        if (vertical > -0.2f * speed)
            velocity += m_up * Math::Clamp((depth - floatDepth) * 2.0f, -1.0f, 1.5f);

        velocity += m_waterFlow * currentDrift;

        m_verticalSpeed = 0.0f;
        if (input.GetKeyDown(KeyCode::Space) && !PlayerControl::IsBlocked() && m_controller.IsGrounded() && depth < floatDepth + 0.4f) {
            m_isSwimming = false;
            m_swimBlockTime = 0.6f;
            m_verticalSpeed = jumpSpeed;
        }

        m_controller.Move(velocity * dt, minMoveDistance, dt);
    }

    void FixedUpdate()
    {
        if (!m_isInGame || !m_isInitialized || m_isFlying || m_controller is null || gameObject is null) {
            m_isSwimming = false;
            m_isInWater = false;
            m_isOnGround = false;
            return;
        }

        Input@ input = Input::Instance();
        const float dt = Time::Instance().FixedDeltaTime();

        const FVector3 position = gameObject.GetTransform().GetGlobalTranslation();
        const float gravity = GetGravity(position).Length();

        m_controller.SetUpDirection(m_up);

        const float waterDepth = UpdateWaterState(position, dt);
        if (m_isSwimming) {
            Swim(waterDepth, dt);
            return;
        }

        const float speed = input.GetKey(KeyCode::LShift) ? runSpeed : walkSpeed;
        FVector3 displacement = GetInputDirection(false) * (speed * dt);

        if (m_isInWater) {
            FVector3 drift = m_waterFlow - m_up * m_waterFlow.Dot(m_up);
            displacement += drift * (currentDrift * Math::Clamp(waterDepth / swimDepth, 0.0f, 1.0f) * dt);
        }

        /// Сразу после прыжка проба земли ещё достаёт до неё
        const bool grounded = m_verticalSpeed <= 0.0f && m_controller.IsGrounded();
        m_isOnGround = grounded;
        if (grounded) {
            m_verticalSpeed = 0.0f;
            if (input.GetKeyDown(KeyCode::Space) && !PlayerControl::IsBlocked())
                m_verticalSpeed = jumpSpeed;
        }

        float verticalStep = m_verticalSpeed * dt - 0.5f * gravity * dt * dt;
        if (grounded && m_verticalSpeed <= 0.0f)
            verticalStep = -0.5f * gravity * dt * dt - 0.05f; /// прижимает к склону при ходьбе вниз
        else
            m_verticalSpeed -= gravity * dt;

        displacement += m_up * verticalStep;

        m_controller.Move(displacement, minMoveDistance, dt);
    }
}
