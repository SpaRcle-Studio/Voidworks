/// Игрок на сферической планете.
/// Ходьба: CharacterController, ось капсулы и "вверх" - против гравитации GravityField планеты.
/// Полёт (F): без гравитации и коллизий, Shift - ускорение, Ctrl - ещё быстрее (для облёта планеты),
/// Alt - перелёты между планетами (множители перемножаются).
/// Объект игрока ориентируется по гравитации целиком, камера - дочерний объект (тангаж).
/// Чит: 1-9 - телепорт на тела системы (Меркурий ... Нептун, 3 - Земля, 4 - Луна) на дневную сторону, в полёт;
/// 0 - к Солнцу, в трёх радиусах от центра.
/// Чит: колесо мыши - скорость игрового времени (GameClock), шаг timeScaleStep за щелчок.
/// Консоль: tp <тело> - то же, что телепорт клавишами.
class PlanetPlayer : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<GameObject> camera;
    EntityRef<GameObject> planet;
    EntityRef<GameObject> solarSystem;

    float walkSpeed = 5.0f;
    float runSpeed = 12.0f;
    float jumpSpeed = 6.0f;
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
    bool startFlying = true;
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
    private bool m_isInitialized = false;

    /// ------------------------------------------ векторная математика ------------------------------------------
    /// У FVector3/Quaternion в скриптах нет операторов

    private FVector3 V(float x, float y, float z) { return MathUtils::Instance().MakeFVector3(x, y, z); }
    private FVector3 Add(const FVector3&in a, const FVector3&in b) { return V(a.x + b.x, a.y + b.y, a.z + b.z); }
    private FVector3 Sub(const FVector3&in a, const FVector3&in b) { return V(a.x - b.x, a.y - b.y, a.z - b.z); }
    private FVector3 Mul(const FVector3&in a, float s) { return V(a.x * s, a.y * s, a.z * s); }
    private float Dot(const FVector3&in a, const FVector3&in b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
    private float Len(const FVector3&in a) { return MathUtils::Instance().Sqrt(Dot(a, a)); }

    private FVector3 Cross(const FVector3&in a, const FVector3&in b)
    {
        return V(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);
    }

    private FVector3 Norm(const FVector3&in a, const FVector3&in fallback)
    {
        const float length = Len(a);
        if (length < 0.000001f)
            return fallback;
        return Mul(a, 1.0f / length);
    }

    /// Поворот вектора вокруг единичной оси на угол в градусах (Родриг)
    private FVector3 RotateAround(const FVector3&in v, const FVector3&in axis, float degrees)
    {
        MathUtils@ math = MathUtils::Instance();
        const float angle = degrees * 0.0174532925f;
        const float c = math.Cos(angle);
        const float s = math.Sin(angle);
        return Add(Add(Mul(v, c), Mul(Cross(axis, v), s)), Mul(axis, Dot(axis, v) * (1.0f - c)));
    }

    /// Кватернион из ортонормированного базиса: локальные X = right, Y = up, Z = forward
    private Quaternion QuaternionFromBasis(const FVector3&in right, const FVector3&in up, const FVector3&in forward)
    {
        MathUtils@ math = MathUtils::Instance();
        Quaternion q;
        const float trace = right.x + up.y + forward.z;
        if (trace > 0.0f) {
            const float s = math.Sqrt(trace + 1.0f) * 2.0f;
            q.w = 0.25f * s;
            q.x = (up.z - forward.y) / s;
            q.y = (forward.x - right.z) / s;
            q.z = (right.y - up.x) / s;
        }
        else if (right.x > up.y && right.x > forward.z) {
            const float s = math.Sqrt(1.0f + right.x - up.y - forward.z) * 2.0f;
            q.w = (up.z - forward.y) / s;
            q.x = 0.25f * s;
            q.y = (up.x + right.y) / s;
            q.z = (forward.x + right.z) / s;
        }
        else if (up.y > forward.z) {
            const float s = math.Sqrt(1.0f + up.y - right.x - forward.z) * 2.0f;
            q.w = (forward.x - right.z) / s;
            q.x = (up.x + right.y) / s;
            q.y = 0.25f * s;
            q.z = (forward.y + up.z) / s;
        }
        else {
            const float s = math.Sqrt(1.0f + forward.z - right.x - up.y) * 2.0f;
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
        m_cursorLock.SetLockMode(CursorLockMode::PlayMode);
        m_cursorLock.Lock();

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

        ConsoleCommands::Register("tp", "tp <mercury|venus|earth|moon|mars|jupiter|saturn|uranus|neptune|sun>", "teleport to a body, on the day side", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
    }

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!(command == "tp"))
            return false;

        String name = arguments;
        StringUtils::Instance().ToLower(name);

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
        MathUtils@ math = MathUtils::Instance();
        /// с нуля (время остановлено) умножением не выйти
        const float current = math.Max(clock.GetTimeScale(), minTimeScale);
        clock.SetTimeScale(math.ClampFloat(current * math.Pow(timeScaleStep, float(wheel)), minTimeScale, maxTimeScale));
    }

    private void TeleportTo(const String&in bodyName, float altitude, float altitudeInRadii)
    {
        if (m_system is null || !m_system.SwitchReferenceByName(bodyName))
            return;

        const FVector3 center = m_system.GetReferenceCenter();
        const float radius = float(m_system.GetReferenceRadius());

        /// дневная сторона, умеренные широты: между направлением на звезду и северным полюсом тела (+Y)
        const FVector3 toStar = m_system.GetReferenceStarDirection();
        const FVector3 direction = Norm(Add(toStar, V(0.0f, 0.4f, 0.0f)), V(1.0f, 0.0f, 0.0f));

        Transform@ transform = gameObject.GetTransform();
        transform.SetGlobalTranslation(Add(center, Mul(direction, radius * (1.0f + altitudeInRadii) + altitude)));

        /// взгляд - по касательной в сторону полюса, горизонт и звезда видны сразу
        m_up = direction;
        m_forward = Norm(Sub(V(0.0f, 1.0f, 0.0f), Mul(m_up, Dot(V(0.0f, 1.0f, 0.0f), m_up))), V(0.0f, 0.0f, 1.0f));
        const FVector3 right = Norm(Cross(m_up, m_forward), V(1.0f, 0.0f, 0.0f));
        transform.SetQuaternion(QuaternionFromBasis(right, m_up, m_forward));
        m_pitch = 0.0f;

        m_isFlying = true;
        ApplyFlyMode();
    }

    private FVector3 GetGravity(const FVector3&in position)
    {
        if (m_gravityField is null)
            return V(0.0f, -9.81f, 0.0f);
        /// Сумма всех активных полей: поле планеты выключается, когда опорным становится другое тело (Луна)
        return m_gravityField.GetTotalGravityAt(position);
    }

    private void InitializeOrientation()
    {
        Transform@ transform = gameObject.GetTransform();
        const FVector3 position = transform.GetGlobalTranslation();
        m_up = Norm(Mul(GetGravity(position), -1.0f), V(0.0f, 1.0f, 0.0f));

        /// Начальное направление взгляда - любая касательная
        FVector3 helper = V(0.0f, 0.0f, 1.0f);
        if (MathUtils::Instance().Abs(Dot(helper, m_up)) > 0.9f)
            helper = V(1.0f, 0.0f, 0.0f);
        m_forward = Norm(Sub(helper, Mul(m_up, Dot(helper, m_up))), V(0.0f, 0.0f, 1.0f));

        m_isInitialized = true;
        ApplyFlyMode();
    }

    /// Объект игрока может повернуть не только скрипт: при смене опорного тела (CelestialSystem) игрок переносится
    /// в оси нового тела. Базис берётся из трансформа, иначе старые векторы вернули бы прежний поворот
    private void ReadBasisFromTransform()
    {
        Transform@ transform = gameObject.GetTransform();
        m_up = Norm(transform.TransformDirection(V(0.0f, 1.0f, 0.0f)), m_up);
        m_forward = Norm(transform.TransformDirection(V(0.0f, 0.0f, 1.0f)), m_forward);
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
        return cameraObject.GetTransform().TransformDirection(V(0.0f, 0.0f, 1.0f));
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

        const float altitude = Len(Sub(position, m_system.GetReferenceCenter())) - radius;
        const float weight = MathUtils::Instance().ClampFloat(1.0f - altitude / (radius * flightAlignAltitude), 0.0f, 1.0f);
        return weight * weight;
    }

    /// Плавно поворачивает базис игрока за новым "вверх" (гравитация меняется при движении по сфере)
    private void UpdateUp(const FVector3&in position, const FVector3&in view, float dt)
    {
        const FVector3 gravity = GetGravity(position);
        if (Len(gravity) < 0.001f)
            return; /// в открытом космосе ориентация сохраняется

        const FVector3 targetUp = Norm(Mul(gravity, -1.0f), m_up);
        const float factor = MathUtils::Instance().ClampFloat(alignSpeed * dt * GetFlightAlignWeight(position), 0.0f, 1.0f);
        m_up = Norm(Add(m_up, Mul(Sub(targetUp, m_up), factor)), targetUp);

        /// forward остаётся в касательной плоскости
        const FVector3 tangentForward = Norm(Sub(m_forward, Mul(m_up, Dot(m_forward, m_up))), m_forward);

        if (!m_isFlying || camera.get() is null) {
            m_forward = tangentForward;
            return;
        }

        /// При входе в поле нового тела "вверх" поворачивается почти на 180 градусов: взгляд сохраняется,
        /// меняются только рыскание и тангаж, иначе проекция на горизонт разворачивает камеру
        MathUtils@ math = MathUtils::Instance();
        const float sinPitch = math.ClampFloat(Dot(view, m_up), -1.0f, 1.0f);
        m_forward = Norm(Sub(view, Mul(m_up, sinPitch)), tangentForward);
        m_pitch = math.ClampFloat(m_pitchSign * math.Asin(sinPitch) * 57.2957795f, -89.0f, 89.0f);
    }

    void Update(float dt)
    {
        if (gameObject is null)
            return;

        if (!m_isInitialized)
            InitializeOrientation();
        else
            ReadBasisFromTransform();

        Input@ input = Input::Instance();

        if (input.GetKeyDown(KeyCode::F)) {
            m_isFlying = !m_isFlying;
            ApplyFlyMode();
        }

        HandleTeleport();
        HandleTimeScale();

        /// Знак тангажа относительно "вверх" зависит от осей камеры - берётся из текущего поворота
        const FVector3 view = GetViewDirection();
        if (MathUtils::Instance().Abs(m_pitch) > 2.0f)
            m_pitchSign = (Dot(view, m_up) * m_pitch) < 0.0f ? -1.0f : 1.0f;

        Transform@ transform = gameObject.GetTransform();
        UpdateUp(transform.GetGlobalTranslation(), view, dt);

        /// ---- обзор: рыскание вокруг "вверх" игрока, тангаж - у камеры. Пока набирается текст (консоль), обзор стоит
        FVector2 mouseDrag = input.GetMouseDrag();
        if (input.IsKeyboardCaptured()) {
            mouseDrag.x = 0.0f;
            mouseDrag.y = 0.0f;
        }
        m_forward = Norm(RotateAround(m_forward, m_up, mouseDrag.x * mouseSensitivity), m_forward);

        const FVector3 right = Norm(Cross(m_up, m_forward), V(1.0f, 0.0f, 0.0f));
        transform.SetQuaternion(QuaternionFromBasis(right, m_up, m_forward));

        m_pitch += mouseDrag.y * mouseSensitivity;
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
        FVector3 direction = V(0.0f, 0.0f, 0.0f);
        const FVector3 right = Cross(m_up, m_forward);

        FVector3 forward = m_forward;
        /// в полёте летим туда, куда смотрит камера (с учётом тангажа)
        if (withVertical) {
            GameObject@ cameraObject = camera.get();
            if (cameraObject !is null)
                forward = cameraObject.GetTransform().TransformDirection(V(0.0f, 0.0f, 1.0f));
        }

        if (input.GetKey(KeyCode::W)) direction = Add(direction, forward);
        if (input.GetKey(KeyCode::S)) direction = Sub(direction, forward);
        if (input.GetKey(KeyCode::D)) direction = Add(direction, right);
        if (input.GetKey(KeyCode::A)) direction = Sub(direction, right);

        if (withVertical) {
            if (input.GetKey(KeyCode::Space)) direction = Add(direction, m_up);
            if (input.GetKey(KeyCode::C)) direction = Sub(direction, m_up);
        }

        return Norm(direction, V(0.0f, 0.0f, 0.0f));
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
        transform.SetGlobalTranslation(Add(transform.GetGlobalTranslation(), Mul(direction, speed * dt)));
    }

    void FixedUpdate()
    {
        if (!m_isInitialized || m_isFlying || m_controller is null || gameObject is null)
            return;

        Input@ input = Input::Instance();
        const float dt = Time::Instance().FixedDeltaTime();

        const FVector3 position = gameObject.GetTransform().GetGlobalTranslation();
        const float gravity = Len(GetGravity(position));

        m_controller.SetUpDirection(m_up);

        const float speed = input.GetKey(KeyCode::LShift) ? runSpeed : walkSpeed;
        FVector3 displacement = Mul(GetInputDirection(false), speed * dt);

        /// Сразу после прыжка проба земли ещё достаёт до неё
        const bool grounded = m_verticalSpeed <= 0.0f && m_controller.IsGrounded();
        if (grounded) {
            m_verticalSpeed = 0.0f;
            if (input.GetKeyDown(KeyCode::Space))
                m_verticalSpeed = jumpSpeed;
        }

        float verticalStep = m_verticalSpeed * dt - 0.5f * gravity * dt * dt;
        if (grounded && m_verticalSpeed <= 0.0f)
            verticalStep = -0.5f * gravity * dt * dt - 0.05f; /// прижимает к склону при ходьбе вниз
        else
            m_verticalSpeed -= gravity * dt;

        displacement = Add(displacement, Mul(m_up, verticalStep));

        m_controller.Move(displacement, minMoveDistance, dt);
    }
}
