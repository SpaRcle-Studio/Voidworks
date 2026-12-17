/// Прилёт персонажа с Луны (docs/PROLOGUE.md). Полный пролог - у нового персонажа: журнал на чёрном экране, катапульта,
/// перелёт, вход в атмосферу, парашют, посадка. После смерти - короткий: запись о прошлом персонаже и спуск на парашюте.
/// Управлять полётом нельзя, только смотреть по сторонам; Space пропускает.
/// Персонаж сидит в капсуле (Capsule.as), его трансформ каждый кадр ставится здесь: положение считается от центра
/// опорного тела в его осях. Опорное тело на время полёта выбирает пролог, а не CelestialSystem.
/// Полёт непрерывный: этапы стыкуются по положению и скорости, опорное тело меняется, когда в окне нет ни Луны, ни Земли.
/// Место посадки - ближайшее к точке появления PlanetPlayer ровное и свободное. Капсулу ставит в мир сервер
/// (ArrivalLanded), персонаж выходит, когда её коллизия готова.
/// Поведение стоит на дочернем объекте персонажа (World.json: objects) и отвечает за прибытие (Arrival.as).
/// Флаги Automation: "prologue.active" - пролог идёт. Консоль: prologue [full|short|skip|<этап> [секунда]|speed <x>].

enum ProloguePhase
{
    None,
    /// строки на чёрном экране
    Journal,
    Launch,
    Cruise,
    Approach,
    Entry,
    Parachute,
    /// удар, ожидание капсулы от сервера
    Touchdown,
    /// откидывается люк
    Opening
}

namespace Prologue
{
    /// Выставляют PrologueDirector и PrologueHud каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    PrologueDirector@ director;
    PrologueHud@ hud;

    const float DEGREES = 57.2957795f;

    /// Персонаж ещё не вышел из капсулы: управления нет
    bool IsActive()
    {
        return director !is null && director.IsActive();
    }

    float Smooth(float value)
    {
        const float t = Math::Clamp(value, 0.0f, 1.0f);
        return t * t * (3.0f - 2.0f * t);
    }

    /// Переход от 0 к 1 с заданными скоростями в начале и в конце (1 - средняя): соседние этапы стыкуются без рывка
    float Hermite(float t, float startSpeed, float endSpeed)
    {
        const float t2 = t * t;
        const float t3 = t2 * t;
        return (t3 - 2.0f * t2 + t) * startSpeed + (3.0f * t2 - 2.0f * t3) + (t3 - t2) * endSpeed;
    }

    /// 0 до from, 1 после to
    float Ramp(float value, float from, float to)
    {
        return Smooth((value - from) / (to - from));
    }

    FVector3 Norm(const FVector3&in value, const FVector3&in fallback)
    {
        const float length = value.Length();
        return length < 0.000001f ? fallback : value / length;
    }

    FVector3 RotateAround(const FVector3&in value, const FVector3&in axis, float degrees)
    {
        const float angle = degrees / DEGREES;
        const float c = Math::Cos(angle);
        return value * c + axis.Cross(value) * Math::Sin(angle) + axis * (axis.Dot(value) * (1.0f - c));
    }
}

class PrologueDirector : ScriptBehaviour, IArrival, IConsoleCommandHandler
{
    String moonBody = "Moon";
    String earthBody = "Earth";
    /// дочерний объект поверхности Луны: Z - вдоль катапульты, начало координат - её середина
    String baseName = "Phoenix Base";

    /// катапульта (Tools/build_prologue_models.py): откуда и докуда едет капсула вдоль Z, высота рельсов и их наклон
    float railStart = -140.0f;
    float railEnd = 150.0f;
    float railHeight = 5.4f;
    float railSlope = 4.0f;

    float launchDelay = 5.5f;
    float launchAcceleration = 48.0f;
    /// в конце окно на полпути от базы к Земле: в нём нет ни той, ни другой, и опорным телом становится Земля
    float launchDuration = 24.0f;

    float cruiseDuration = 34.0f;
    /// скорость сближения в конце перелёта, доля средней: подлёт начинается с неё же
    float cruiseEndSpeed = 0.48f;

    float approachDuration = 26.0f;
    float approachAltitude = 46000.0f;
    /// углы от места посадки в сторону ночи, градусы
    float approachAngle = 112.0f;

    float entryDuration = 15.0f;
    float entryAltitude = 5200.0f;
    float entryAngle = 15.0f;

    float parachuteDuration = 42.0f;
    float parachuteHeight = 900.0f;
    /// после смерти
    float shortParachuteDuration = 16.0f;
    float shortParachuteHeight = 300.0f;
    /// на сколько метров ветер сносит капсулу за спуск
    float drift = 200.0f;

    /// куда откроется люк: градусы от севера к востоку
    float landingHeading = 112.0f;
    /// на сколько градусов капсула поворачивается за спуск
    float parachuteTurn = 60.0f;
    /// с какой высоты ищется место: коллизия земли есть только в паре чанков от персонажа
    float siteHeight = 24.0f;
    /// за сколько секунд капсула наводится на найденное
    float siteBlendTime = 3.2f;
    uint siteCandidates = 160;
    /// перепад высот под капсулой, при котором место ровное
    float siteRoughness = 0.5f;
    /// если места нет, капсула висит столько секунд и садится как получится
    float siteTimeout = 25.0f;

    /// глаза сидящего относительно центра персонажа
    FVector3 seatEye = FVector3(0.0f, 0.52f, 0.6f);
    FVector3 standEye = FVector3(0.0f, 0.7f, 0.0f);
    float lookYawLimit = 75.0f;
    float lookPitchLimit = 50.0f;
    float mouseSensitivity = 0.08f;
    float skipTime = 0.9f;

    private int m_phase = 0;
    private float m_time = 0.0f;
    private bool m_isFull = false;
    private bool m_isSkipping = false;
    private float m_skipTimer = 0.0f;
    private float m_debugSpeed = 1.0f;

    private float m_yaw = 0.0f;
    private float m_pitch = 0.0f;
    private float m_shake = 0.0f;
    private float m_black = 1.0f;

    /// начало перелёта в осях Земли: направление от её центра и расстояние до него
    private FVector3 m_cruiseOutward = FVector3(1.0f, 0.0f, 0.0f);
    private float m_cruiseDistance = 0.0f;
    private FVector3 m_cruiseUp;

    /// плавный поворот от прежней ориентации к той, что задаёт этап
    private Quaternion m_blendFrom;
    private float m_blendTime = 0.0f;
    private float m_blendDuration = 0.0f;

    private FVector3 m_position;
    private FVector3 m_forward = FVector3(0.0f, 0.0f, 1.0f);
    private FVector3 m_up = FVector3(0.0f, 1.0f, 0.0f);

    private Vector<PrologueLine> m_lines;
    private Vector<PrologueLine> m_speech;
    private Vector<PrologueLine> m_telemetry;
    private uint m_shownLine = 0;
    private float m_lineTimer = 0.0f;
    private uint m_soundStep = 0;

    /// высота земли места посадки над радиусом тела и само место (направление от центра)
    private float m_groundAltitude = 0.0f;
    private FVector3 m_site;
    private bool m_hasSite = false;
    private uint m_candidate = 0;
    private float m_siteBlend = 0.0f;
    private float m_hoverTime = 0.0f;
    private bool m_isLandingSent = false;
    /// сколько секунд измеренная высота земли не меняется
    private float m_settledTime = 0.0f;

    private float m_titleTime = -1.0f;

    private PlanetPlayer@ m_player;
    private CapsuleControl@ m_capsule;
    private CelestialSystem@ m_system;
    private Transform@ m_cameraTransform;
    /// Audio/Prologue, делает Tools/build_prologue_sounds.py
    private SoundSet@ m_sounds;
    private Vector<TerrainScatterInstance> m_nearby;

    /// ------------------------------------------ жизненный цикл ------------------------------------------

    void Awake()
    {
        @Prologue::director = this;
        @Arrival::handler = this;
        Prepare();

        ConsoleCommands::Register("prologue", "prologue [full|short|skip|speed <x>|<phase> [second]]", "arrival of the player from the Moon", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
        if (Prologue::director is this)
            @Prologue::director = null;
        if (Arrival::handler is this)
            @Arrival::handler = null;
    }

    /// false - персонажа, камеры или небесных тел нет
    private bool Prepare()
    {
        if (m_cameraTransform !is null)
            return true;

        if (m_player is null && !gameObject.GetParent().GetComponent(@m_player))
            return false;

        @m_system = m_player.GetSystem();
        GameObject@ cameraObject = m_player.camera.get();
        CapsuleControl@ capsule = CapsuleControl();
        if (m_system is null || cameraObject is null || !capsule.Initialize(m_player.gameObject))
            return false;

        @m_capsule = capsule;
        @m_sounds = SoundSet();
        m_sounds.Initialize(cameraObject, "Prologue Sounds", "Prologue");
        @m_cameraTransform = cameraObject.GetTransform();
        return true;
    }

    bool IsActive() const
    {
        return m_phase != ProloguePhase::None;
    }

    bool Begin(bool isFull)
    {
        if (!Prepare() || m_system.FindBodyByName(earthBody) is null || m_system.FindBodyByName(moonBody) is null)
            return false;

        if (!isFull)
            RequestIteration();

        m_isFull = isFull;
        m_isSkipping = false;
        m_skipTimer = 0.0f;
        m_debugSpeed = 1.0f;
        m_yaw = 0.0f;
        m_pitch = 0.0f;
        m_titleTime = -1.0f;
        m_hasSite = false;
        m_isLandingSent = false;
        m_candidate = 0;
        m_siteBlend = 0.0f;
        m_hoverTime = 0.0f;
        m_groundAltitude = m_player.spawnAltitude;

        m_player.Board();
        m_system.autoReference = false;
        m_capsule.SetState(Capsule::FLIGHT);
        m_capsule.SetHatch(0.0f);
        Automation::Instance().SetFlag("prologue.active");

        SetPhase(ProloguePhase::Journal);
        return true;
    }

    private void RequestIteration()
    {
        IterationRequest request;
        SerializedValue data;
        if (data.Store(request))
            Session::client.Send(data);
    }

    private void SetPhase(int phase)
    {
        m_phase = phase;
        m_time = 0.0f;
        m_soundStep = 0;
        m_speech.clear();
        m_telemetry.clear();

        if (phase == ProloguePhase::Journal) {
            m_lines.clear();
            m_shownLine = 0;
            m_lineTimer = 1.2f;
            m_black = 1.0f;
        }
        else if (phase == ProloguePhase::Cruise) {
            LoadLines("cruise");
            BeginCruise();
        }
        else if (phase == ProloguePhase::Approach)
            LoadLines("approach");
        else if (phase == ProloguePhase::Entry)
            LoadLines("entry");
        else if (phase == ProloguePhase::Parachute) {
            LoadLines("parachute");
            BeginBlend(m_isFull ? 3.5f : 0.0f);
        }
    }

    private void BeginBlend(float duration)
    {
        m_blendFrom = m_player.gameObject.GetTransform().GetQuaternion();
        m_blendTime = 0.0f;
        m_blendDuration = duration;
    }

    private void LoadLines(const String&in phase)
    {
        m_speech = PrologueTexts::GetSpeech(phase);
        m_telemetry = PrologueTexts::GetTelemetry(phase);
    }

    void Update(float dt)
    {
        @Prologue::director = this;
        @Arrival::handler = this;
        if (!Prepare())
            return;

        m_sounds.Update(dt);
        UpdateTitle(dt);

        if (m_phase == ProloguePhase::None)
            return;

        if (!Session::IsInGame()) {
            Finish();
            return;
        }

        if (GameClock::Instance().IsPaused())
            return;

        UpdateSkip(dt);
        dt *= m_debugSpeed;
        m_time += dt;
        m_blendTime += dt;

        if (m_phase == ProloguePhase::Journal) UpdateJournal(dt);
        else if (m_phase == ProloguePhase::Launch) UpdateLaunch(dt);
        else if (m_phase == ProloguePhase::Cruise) UpdateCruise(dt);
        else if (m_phase == ProloguePhase::Approach) UpdateApproach(dt);
        else if (m_phase == ProloguePhase::Entry) UpdateEntry(dt);
        else if (m_phase == ProloguePhase::Parachute) UpdateParachute(dt);
        else if (m_phase == ProloguePhase::Touchdown) UpdateTouchdown(dt);
        else if (m_phase == ProloguePhase::Opening) UpdateOpening(dt);

        if (m_phase == ProloguePhase::None)
            return;

        UpdateLook();
        UpdateLines();
        if (Prologue::hud !is null)
            Prologue::hud.SetBlack(m_black);
    }

    /// Персонаж вышел, игра закончилась или лететь больше нельзя
    private void Finish()
    {
        m_phase = ProloguePhase::None;
        m_system.autoReference = true;

        m_capsule.SetPlasma(0.0f);
        m_capsule.SetState(Capsule::NONE);
        m_cameraTransform.SetTranslation(standEye);
        Automation::Instance().ClearFlag("prologue.active");

        m_sounds.SetLoop("hum", 0.0f, 0.3f);
        m_sounds.SetLoop("breath", 0.0f, 1.0f);
        m_sounds.SetLoop("wind", 0.0f, 0.3f);

        if (Prologue::hud !is null) {
            Prologue::hud.SetBlack(0.0f);
            Prologue::hud.SetFlash(0.0f);
            Prologue::hud.SetJournal("", "", 0.0f);
            Prologue::hud.SetSpeech("", 0.0f);
            Prologue::hud.SetTelemetry("", 0.0f);
            Prologue::hud.SetSkipHint("", 0.0f);
        }
        if (!Session::IsInGame())
            m_sounds.StopAll();
    }

    /// ------------------------------------------ пропуск и взгляд ------------------------------------------

    private void UpdateSkip(float dt)
    {
        const bool canSkip = !m_isSkipping && m_phase < ProloguePhase::Touchdown;
        const bool isHeld = canSkip && !Menu::IsOpen() && !Input::Instance().IsKeyboardCaptured() && Input::Instance().GetKey(KeyCode::Space);
        m_skipTimer = isHeld ? m_skipTimer + dt : 0.0f;
        if (m_skipTimer >= skipTime)
            Skip();

        if (Prologue::hud is null)
            return;

        if (m_isSkipping)
            Prologue::hud.SetSkipHint(Localization::Get("prologue.skipping"), 0.6f);
        else
            Prologue::hud.SetSkipHint(Localization::Get("prologue.skip"), canSkip ? (isHeld ? 0.9f : 0.35f) : 0.0f);
    }

    /// Сразу к посадке: на чёрном экране капсула висит над местом, пока под ней не построится земля
    private void Skip()
    {
        m_isSkipping = true;
        m_shake = 0.0f;
        m_capsule.SetPlasma(0.0f);
        m_sounds.StopAll();
        if (Prologue::hud !is null) {
            Prologue::hud.SetJournal("", "", 0.0f);
            Prologue::hud.SetFlash(0.0f);
        }
        SetPhase(ProloguePhase::Parachute);
        m_speech.clear();
        m_telemetry.clear();
    }

    private void UpdateLook()
    {
        Input@ input = Input::Instance();
        if (!Menu::IsOpen() && !input.IsKeyboardCaptured() && m_phase != ProloguePhase::Journal) {
            const FVector2 drag = input.GetMouseDrag();
            const float sensitivity = mouseSensitivity * GameSettings::Get().mouseSensitivity;
            m_yaw = Math::Clamp(m_yaw + drag.x * sensitivity, -lookYawLimit, lookYawLimit);
            m_pitch = Math::Clamp(m_pitch + drag.y * sensitivity, -lookPitchLimit, lookPitchLimit);
        }

        float standing = 0.0f;
        if (m_phase == ProloguePhase::Opening)
            standing = Prologue::Ramp(m_time, 2.2f, 4.0f);

        FVector3 eye = seatEye + (standEye - seatEye) * standing;
        float pitch = m_pitch;
        float yaw = m_yaw;
        if (m_shake > 0.001f) {
            const float t = m_time;
            eye.x += m_shake * 0.016f * (Math::Sin(t * 47.0f) + Math::Sin(t * 83.0f + 1.0f));
            eye.y += m_shake * 0.02f * (Math::Sin(t * 59.0f + 2.0f) + Math::Sin(t * 97.0f));
            pitch += m_shake * 0.7f * (Math::Sin(t * 41.0f + 0.5f) + Math::Sin(t * 71.0f));
            yaw += m_shake * 0.5f * Math::Sin(t * 53.0f + 4.0f);
        }

        m_cameraTransform.SetTranslation(eye);
        m_cameraTransform.SetRotationXYZ(pitch, yaw, 0.0f);
    }

    /// Положение центра персонажа от центра опорного тела; взгляд окна - вдоль forward
    private void SetPose(const FVector3&in offset, const FVector3&in forward, const FVector3&in up)
    {
        m_forward = Prologue::Norm(forward, m_forward);
        m_up = Prologue::Norm(up - m_forward * up.Dot(m_forward), m_up);
        m_position = offset;

        Transform@ transform = m_player.gameObject.GetTransform();
        transform.SetGlobalTranslation(m_system.GetReferenceCenter() + offset);

        Quaternion rotation = Quaternion::FromBasis(m_up.Cross(m_forward), m_up, m_forward);
        if (m_blendTime < m_blendDuration) {
            const float left = 1.0f - m_blendTime / m_blendDuration;
            rotation = (m_blendFrom.Dot(rotation) < 0.0f ? -m_blendFrom : m_blendFrom).Slerp(rotation, 1.0f - left * left * (1.5f - 0.5f * left));
        }
        transform.SetQuaternion(rotation);
    }

    /// Звук этапа step начинается один раз, в момент at
    private bool IsSoundTime(uint step, float at)
    {
        if (m_soundStep != step || m_time < at)
            return false;

        ++m_soundStep;
        return true;
    }

    /// ------------------------------------------ строки ------------------------------------------

    private void UpdateLines()
    {
        if (Prologue::hud is null || m_phase == ProloguePhase::Journal)
            return;

        String speech;
        float speechOpacity = 0.0f;
        for (uint i = 0; i < m_speech.size(); ++i) {
            const float passed = m_time - m_speech[i].at;
            if (passed < 0.0f || passed > m_speech[i].duration)
                continue;

            speech = PrologueTexts::GetText(m_speech[i].textId);
            speechOpacity = Math::Min(Math::Clamp(passed / 0.8f, 0.0f, 1.0f), Math::Clamp((m_speech[i].duration - passed) / 0.8f, 0.0f, 1.0f));
            /// связь обрывается на полуслове
            if (m_phase == ProloguePhase::Entry)
                speechOpacity = Math::Clamp(passed / 0.5f, 0.0f, 1.0f);
        }
        Prologue::hud.SetSpeech(speech, speechOpacity);

        String telemetry;
        for (uint i = 0; i < m_telemetry.size(); ++i) {
            if (m_time >= m_telemetry[i].at)
                telemetry += (telemetry.empty() ? "" : "\n") + GetTelemetry(m_telemetry[i].textId);
        }
        Prologue::hud.SetTelemetry(telemetry, telemetry.empty() ? 0.0f : 1.0f);
    }

    /// distance и altitude - км, height - метры над местом посадки
    private String GetTelemetry(const String&in id)
    {
        const float altitude = m_position.Length() - float(m_system.GetReferenceRadius());
        return Localization::Get(id, "distance", "" + int(altitude / 1000.0f), "altitude", String::FromFloat(altitude / 1000.0f, 1),
            "height", "" + int(Math::Max(altitude - m_groundAltitude, 0.0f) / 10.0f) * 10);
    }

    private void UpdateTitle(float dt)
    {
        if (m_titleTime < 0.0f || Prologue::hud is null)
            return;

        m_titleTime += dt;
        const float opacity = Prologue::Ramp(m_titleTime, 0.0f, 1.6f) * (1.0f - Prologue::Ramp(m_titleTime, 5.0f, 7.0f));
        Prologue::hud.SetTitle(PrologueTexts::GetText(m_isFull ? "prologue.title" : "prologue.short_title"), opacity);
        if (m_titleTime > 7.0f)
            m_titleTime = -1.0f;
    }

    /// ------------------------------------------ журнал ------------------------------------------

    private void UpdateJournal(float dt)
    {
        /// под чёрным экраном строится террейн следующего этапа
        if (m_isFull)
            PlaceOnRail(0.0f);
        else
            PlaceUnderParachute(shortParachuteHeight, 1.0f, dt);

        /// номер и причина смерти приходят с сервера и от PlayerVitals не раньше первого кадра
        if (m_lines.size() == 0 && m_time > 0.4f)
            m_lines = PrologueTexts::GetJournal(m_isFull ? "journal" : "record");
        if (m_lines.size() == 0)
            return;

        m_lineTimer -= dt;
        const bool isOver = m_shownLine >= m_lines.size();
        if (!isOver && m_lineTimer <= 0.0f) {
            m_lineTimer = m_lines[m_shownLine].pause;
            ++m_shownLine;
            m_sounds.Play("tick", 1.0f);
        }

        String times;
        String text;
        for (uint i = 0; i < m_shownLine; ++i) {
            times += (i > 0 ? "\n" : "") + PrologueTexts::GetTime(m_lines[i]);
            text += (i > 0 ? "\n" : "") + PrologueTexts::GetText(m_lines[i].textId);
        }

        /// вспышка инкубатора
        const float left = isOver ? m_lineTimer : 1.0f;
        if (Prologue::hud !is null)
            Prologue::hud.SetJournal(times, text, isOver ? Math::Clamp(left / 0.8f + 1.0f, 0.0f, 1.0f) : 1.0f);

        if (isOver && left <= -0.8f) {
            if (Prologue::hud !is null)
                Prologue::hud.SetJournal("", "", 0.0f);
            SetPhase(m_isFull ? ProloguePhase::Launch : ProloguePhase::Parachute);
        }
    }

    /// ------------------------------------------ катапульта ------------------------------------------

    private bool SwitchTo(const String&in body)
    {
        CelestialBody@ reference = m_system.referenceBody.get();
        if (reference !is null && reference.GetGameObject().GetName() == body)
            return true;
        return m_system.SwitchReferenceByName(body);
    }

    private Transform@ FindBase()
    {
        CelestialBody@ moon = m_system.FindBodyByName(moonBody);
        GameObject@ surface = moon !is null ? moon.surface.get() : null;
        GameObject@ base = surface !is null ? surface.GetOrCreateChild(baseName) : null;
        return base !is null ? base.GetTransform() : null;
    }

    /// passed - секунды после старта катапульты
    private void PlaceOnRail(float passed)
    {
        if (!SwitchTo(moonBody))
            return;

        Transform@ base = FindBase();
        if (base is null)
            return;

        const FVector3 center = m_system.GetReferenceCenter();
        const FVector3 origin = base.GetGlobalTranslation() - center;
        const FVector3 up = base.TransformDirection(FVector3(0.0f, 1.0f, 0.0f));
        const FVector3 along = base.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));
        const FVector3 right = up.Cross(along);

        const float slope = Math::Tan(railSlope / Prologue::DEGREES);
        const float length = railEnd - railStart;
        const float exitTime = Math::Sqrt(2.0f * length / launchAcceleration);
        const float exitSpeed = launchAcceleration * exitTime;

        float distance = 0.5f * launchAcceleration * passed * passed;
        const float flight = passed - exitTime;
        if (flight > 0.0f)
            distance = length + exitSpeed * flight + 12.0f * flight * flight;

        float height = railHeight + distance * slope;
        if (flight > 0.0f)
            height += 16.0f * flight * flight;

        const FVector3 offset = origin + along * (railStart + distance) + up * (height + Capsule::CENTER_HEIGHT);
        const FVector3 railForward = Prologue::Norm(along + up * slope, along);

        if (flight <= 0.0f) {
            SetPose(offset, railForward, up);
            return;
        }

        /// окно поворачивается к базе, потом к Земле
        const float toBase = Prologue::Ramp(flight, 0.2f, 2.6f);
        const FVector3 baseDirection = Prologue::Norm(origin + along * (railStart * 0.4f) - offset, -along);
        FVector3 forward = Prologue::RotateAround(railForward, up, 180.0f * toBase);
        forward = Prologue::Norm(forward + (baseDirection - forward) * (toBase * toBase), forward);

        CelestialBody@ earth = m_system.FindBodyByName(earthBody);
        const FVector3 earthDirection = earth !is null ? earth.GetObserverDirection() : along;
        /// перелёт продолжает этот поворот, когда пройдено чуть больше половины
        const float turnStart = launchDuration - launchDelay - exitTime - 2.9f;
        const float toEarth = Prologue::Ramp(flight, turnStart, turnStart + 5.0f);
        if (toEarth > 0.0f) {
            const FVector3 turned = Prologue::RotateAround(baseDirection, up, 180.0f * toEarth);
            forward = Prologue::Norm(turned + (earthDirection - turned) * (toEarth * toEarth), turned);
        }
        SetPose(offset, forward, up);
    }

    private void UpdateLaunch(float dt)
    {
        const float passed = Math::Max(m_time - launchDelay, 0.0f);
        PlaceOnRail(passed);

        m_black = 1.0f - Prologue::Ramp(m_time, 0.3f, 2.6f);
        const float exitTime = Math::Sqrt(2.0f * (railEnd - railStart) / launchAcceleration);
        m_shake = passed > 0.0f ? (passed < exitTime ? 0.25f + 0.5f * passed / exitTime : 0.75f * (1.0f - Prologue::Ramp(passed - exitTime, 0.0f, 0.35f))) : 0.0f;

        m_sounds.SetLoop("hum", passed > exitTime ? 0.3f : 0.14f, 2.0f);
        m_sounds.SetLoop("breath", passed > exitTime ? 0.7f : 0.45f, 2.0f);
        if (IsSoundTime(0, launchDelay))
            m_sounds.Play("launch", 1.0f);

        if (m_time >= launchDuration)
            SetPhase(ProloguePhase::Cruise);
    }

    /// ------------------------------------------ перелёт ------------------------------------------

    /// Капсула остаётся там, куда её вынес запуск, меняются только оси: опорной становится Земля
    private void BeginCruise()
    {
        PlaceOnRail(launchDuration - launchDelay);
        if (!SwitchTo(earthBody))
            return;

        Transform@ transform = m_player.gameObject.GetTransform();
        const FVector3 offset = transform.GetGlobalTranslation() - m_system.GetReferenceCenter();
        m_cruiseDistance = Math::Max(offset.Length(), 1.0f);
        m_cruiseOutward = offset / m_cruiseDistance;
        m_cruiseUp = transform.TransformDirection(FVector3(0.0f, 1.0f, 0.0f));
        m_cruiseUp = Prologue::Norm(m_cruiseUp - m_cruiseOutward * m_cruiseUp.Dot(m_cruiseOutward), GetHeading(m_cruiseOutward, 0.0f));
        BeginBlend(2.8f);
    }

    /// Расстояние убывает в одно и то же число раз за секунду, а направление на капсулу поворачивается к ночной стороне,
    /// где начинается подлёт. Окно смотрит на центр Земли
    private void UpdateCruise(float dt)
    {
        if (!SwitchTo(earthBody))
            return;

        const float t = Math::Clamp(m_time / cruiseDuration, 0.0f, 1.0f);
        const float endDistance = float(m_system.GetReferenceRadius()) + approachAltitude;
        const float distance = m_cruiseDistance * Math::Pow(endDistance / m_cruiseDistance, Prologue::Hermite(t, 0.3f, cruiseEndSpeed));

        const FVector3 landing = GetLandingDirection();
        const FVector3 night = GetNightTangent(landing);
        const float radians = approachAngle / Prologue::DEGREES;
        const FVector3 endOutward = landing * Math::Cos(radians) + night * Math::Sin(radians);
        const FVector3 endUp = landing * Math::Sin(radians) - night * Math::Cos(radians);

        const FVector3 axis = Prologue::Norm(m_cruiseOutward.Cross(endOutward), m_cruiseUp);
        const float angle = Math::Acos(Math::Clamp(m_cruiseOutward.Dot(endOutward), -1.0f, 1.0f)) * Prologue::DEGREES;
        const float turn = Prologue::Ramp(t, 0.2f, 1.0f);
        const FVector3 outward = Prologue::RotateAround(m_cruiseOutward, axis, angle * turn);

        const FVector3 carriedUp = Prologue::RotateAround(m_cruiseUp, axis, angle);
        const float twist = Math::Atan2(carriedUp.Cross(endUp).Dot(endOutward), carriedUp.Dot(endUp)) * Prologue::DEGREES;
        const FVector3 up = Prologue::RotateAround(Prologue::RotateAround(m_cruiseUp, axis, angle * turn), outward, twist * turn);
        SetPose(outward * distance, -outward, up);

        m_shake = 0.0f;
        m_black = 0.0f;
        for (uint i = 0; i < m_speech.size(); ++i) {
            if (IsSoundTime(i, m_speech[i].at - 0.2f))
                m_sounds.Play("signal", 0.5f);
        }
        m_sounds.SetLoop("breath", 0.6f, 2.0f);

        if (m_time >= cruiseDuration)
            SetPhase(ProloguePhase::Approach);
    }

    /// ------------------------------------------ подлёт и вход в атмосферу ------------------------------------------

    private FVector3 GetLandingDirection() const
    {
        return Prologue::Norm(m_player.spawnDirection, FVector3(0.0f, 1.0f, 0.0f));
    }

    /// Касательная у места посадки в сторону ночи
    private FVector3 GetNightTangent(const FVector3&in landing) const
    {
        const FVector3 star = m_system.GetReferenceStarDirection();
        return Prologue::Norm(landing * star.Dot(landing) - star, FVector3(0.0f, 1.0f, 0.0f));
    }

    /// Капсула в angle градусах от места посадки, окно смотрит вперёд по ходу, на depression градусов ниже горизонта
    private void PlaceOnPath(float angle, float altitude, float depression)
    {
        const FVector3 landing = GetLandingDirection();
        const FVector3 night = GetNightTangent(landing);

        const float radians = angle / Prologue::DEGREES;
        const FVector3 outward = landing * Math::Cos(radians) + night * Math::Sin(radians);
        const FVector3 travel = landing * Math::Sin(radians) - night * Math::Cos(radians);

        const float lowered = depression / Prologue::DEGREES;
        const FVector3 forward = travel * Math::Cos(lowered) - outward * Math::Sin(lowered);
        const FVector3 up = outward * Math::Cos(lowered) + travel * Math::Sin(lowered);
        SetPose(outward * (float(m_system.GetReferenceRadius()) + altitude), forward, up);
    }

    private float GetHorizonDepression(float altitude) const
    {
        const float radius = float(m_system.GetReferenceRadius());
        return Math::Acos(radius / (radius + Math::Max(altitude, 0.0f))) * Prologue::DEGREES;
    }

    private void UpdateApproach(float dt)
    {
        if (!SwitchTo(earthBody))
            return;

        const float t = Math::Clamp(m_time / approachDuration, 0.0f, 1.0f);
        /// начальная и конечная скорости - как у соседних этапов
        const float endDistance = float(m_system.GetReferenceRadius()) + approachAltitude;
        const float ratio = Math::Max(m_cruiseDistance / endDistance, 2.0f);
        const float cruiseSpeed = endDistance * (Math::Pow(ratio, 0.01f) - 1.0f) * 100.0f * cruiseEndSpeed / cruiseDuration;
        const float fall = cruiseSpeed * approachDuration / (approachAltitude - entryAltitude);
        const float altitude = approachAltitude + (entryAltitude - approachAltitude) * Prologue::Hermite(t, fall, 0.27f);
        const float angle = approachAngle + (entryAngle - approachAngle) * Prologue::Hermite(t, 0.0f, 0.36f);
        PlaceOnPath(angle, altitude, Math::Lerp(90.0f, GetHorizonDepression(altitude) + 4.0f, Prologue::Ramp(t, 0.0f, 0.75f)));

        m_shake = 0.12f * Prologue::Ramp(t, 0.85f, 1.0f);
        m_black = 0.0f;
        m_sounds.SetLoop("breath", 0.7f, 2.0f);

        if (m_time >= approachDuration)
            SetPhase(ProloguePhase::Entry);
    }

    private void UpdateEntry(float dt)
    {
        if (!SwitchTo(earthBody))
            return;

        const float t = Math::Clamp(m_time / entryDuration, 0.0f, 1.0f);
        const float startAngle = drift / float(m_system.GetReferenceRadius()) * Prologue::DEGREES;
        const float endAltitude = m_groundAltitude + parachuteHeight;
        const float altitude = entryAltitude + (endAltitude - entryAltitude) * Prologue::Hermite(t, 1.5f, 0.14f);
        const float angle = startAngle + (entryAngle - startAngle) * Math::Pow(1.0f - t, 1.4f);
        PlaceOnPath(angle, altitude, Math::Lerp(GetHorizonDepression(altitude) + 4.0f, 24.0f, Prologue::Ramp(t, 0.1f, 0.9f)));

        const float heat = Prologue::Ramp(t, 0.06f, 0.42f) * (1.0f - Prologue::Ramp(t, 0.74f, 0.95f));
        m_capsule.SetPlasma(heat);
        m_shake = 0.12f + 0.88f * heat;

        if (IsSoundTime(0, 0.0f))
            m_sounds.Play("entry", 1.0f);
        if (m_speech.size() > 0) {
            if (IsSoundTime(1, m_speech[0].at))
                m_sounds.Play("signal", 0.5f);
            if (IsSoundTime(2, m_speech[0].at + m_speech[0].duration))
                m_sounds.Play("static", 0.8f);
        }

        if (m_time >= entryDuration) {
            m_capsule.SetPlasma(0.0f);
            SetPhase(ProloguePhase::Parachute);
        }
    }

    /// ------------------------------------------ парашют ------------------------------------------

    private FVector3 GetHeading(const FVector3&in up, float degrees) const
    {
        const FVector3 north = Prologue::Norm(FVector3(0.0f, 1.0f, 0.0f) - up * up.y, FVector3(0.0f, 0.0f, 1.0f));
        return Prologue::RotateAround(north, up, degrees);
    }

    /// left - доля спуска, которая осталась
    private void PlaceUnderParachute(float height, float left, float dt)
    {
        if (!SwitchTo(earthBody))
            return;

        const float radius = float(m_system.GetReferenceRadius());
        const FVector3 landing = GetLandingDirection();
        const FVector3 night = GetNightTangent(landing);

        m_siteBlend = m_hasSite ? Math::Min(m_siteBlend + dt / siteBlendTime, 1.0f) : 0.0f;
        FVector3 ground = landing * radius;
        if (m_hasSite)
            ground = ground + (m_site * radius - ground) * Prologue::Smooth(m_siteBlend);
        /// к поиску места капсула уже над ним: коллизия земли есть только рядом с персонажем
        ground = ground + night * (drift * Prologue::Ramp(left, 0.3f, 1.0f));

        const FVector3 up = Prologue::Norm(ground, landing);
        const float heading = landingHeading - parachuteTurn * left * left;
        const FVector3 level = GetHeading(up, heading);

        /// под парашютом капсула висит окном вниз и качается, к земле выравнивается
        const float calm = Prologue::Ramp(left, 0.0f, 0.16f);
        const float tilt = (19.0f + 4.0f * Math::Sin(m_time * 0.9f)) * calm / Prologue::DEGREES;
        const float roll = 3.5f * Math::Sin(m_time * 0.63f + 1.0f) * calm;

        const FVector3 forward = level * Math::Cos(tilt) - up * Math::Sin(tilt);
        const FVector3 tilted = Prologue::RotateAround(up * Math::Cos(tilt) + level * Math::Sin(tilt), forward, roll);
        SetPose(up * (radius + m_groundAltitude + height + Capsule::CENTER_HEIGHT - Capsule::EMBED), forward, tilted);
    }

    private void UpdateParachute(float dt)
    {
        const float duration = m_isFull ? parachuteDuration : shortParachuteDuration;
        const float start = m_isFull ? parachuteHeight : shortParachuteHeight;

        /// обратное к высоте ниже: доля спуска, на которой до земли siteHeight метров
        const float holdLeft = (Math::Sqrt(0.0196f + 3.44f * siteHeight / start) - 0.14f) / 1.72f;

        if (m_isSkipping && !m_hasSite)
            m_time = duration * (1.0f - holdLeft * 0.5f);
        if (m_isSkipping && m_hasSite) {
            PlaceUnderParachute(0.0f, 0.0f, 1000.0f);
            m_black = 1.0f;
            Land();
            return;
        }

        float left = Math::Clamp(1.0f - m_time / duration, 0.0f, 1.0f);

        /// места ещё нет: капсула ждёт на высоте, с которой успеет на него навестись
        if (!m_hasSite && left < holdLeft) {
            left = holdLeft;
            m_time = duration * (1.0f - holdLeft);
            m_hoverTime += dt;
            if (m_hoverTime > siteTimeout) {
                m_player.CancelFlight();
                Finish();
                return;
            }
        }

        const float height = start * left * (0.14f + 0.86f * left);
        PlaceUnderParachute(height, left, dt);
        if (m_hasSite)
            RefineGround(dt, 1.5f);
        else if (height < siteHeight * 1.6f)
            SearchSite();

        if (m_capsule.GetState() != Capsule::PARACHUTE)
            m_capsule.SetState(Capsule::PARACHUTE);

        m_black = m_isSkipping ? 1.0f : (m_isFull ? 0.0f : 1.0f - Prologue::Ramp(m_time, 0.1f, 1.8f));
        m_shake = m_isFull && m_time < 1.2f ? 1.6f * (1.0f - m_time / 1.2f) : 0.0f;

        if (!m_isSkipping) {
            m_sounds.SetLoop("hum", 0.0f, 1.0f);
            m_sounds.SetLoop("wind", 0.8f, 2.0f);
            m_sounds.SetLoop("breath", 0.4f, 2.0f);
            if (IsSoundTime(0, 0.0f)) {
                m_sounds.Fade("entry", 1.5f);
                if (m_isFull)
                    m_sounds.Play("chute", 1.0f);
            }
        }

        if (left <= 0.0f)
            Land();
    }

    /// Несколько мест за кадр по спирали от точки появления: ровных, сухих, без построек, деревьев и других капсул
    private void SearchSite()
    {
        if (m_hasSite)
            return;

        const float radius = float(m_system.GetReferenceRadius());
        const FVector3 landing = GetLandingDirection();
        const FVector3 east = GetHeading(landing, 90.0f);
        const FVector3 north = GetHeading(landing, 0.0f);

        for (uint i = 0; i < 4; ++i) {
            const float angle = float(m_candidate) * 2.39996f;
            const float distance = 3.4f * Math::Sqrt(float(m_candidate));
            const FVector3 direction = Prologue::Norm(landing * radius + east * (Math::Cos(angle) * distance) + north * (Math::Sin(angle) * distance), landing);

            float altitude = 0.0f;
            const int result = CheckSite(direction, altitude);
            /// земля под капсулой ещё не построена
            if (result < 0)
                return;

            if (result > 0) {
                m_site = direction;
                m_groundAltitude = altitude;
                m_hasSite = true;
                return;
            }

            m_candidate = (m_candidate + 1) % siteCandidates;
        }
    }

    /// Издалека коллизия земли грубая: по мере снижения и после удара высота места измеряется заново
    private void RefineGround(float dt, float speed)
    {
        float altitude = 0.0f;
        float roughness = 0.0f;
        if (!m_hasSite || !MeasureSite(m_site, altitude, roughness))
            return;

        const float step = speed * dt;
        m_groundAltitude += Math::Clamp(altitude - m_groundAltitude, -step, step);
        m_settledTime = Math::Abs(altitude - m_groundAltitude) < 0.01f ? m_settledTime + dt : 0.0f;
    }

    /// 1 - подходит, 0 - нет, -1 - неизвестно
    private int CheckSite(const FVector3&in direction, float&out altitude)
    {
        float roughness = 0.0f;
        if (!MeasureSite(direction, altitude, roughness))
            return -1;

        if (roughness > siteRoughness)
            return 0;

        const FVector3 ground = m_system.GetReferenceCenter() + direction * (float(m_system.GetReferenceRadius()) + altitude);
        WaterSystem@ water = m_player.GetWater();
        if (water !is null && water.IsUnderwater(ground + direction * 0.3f))
            return 0;

        return HasObjects(ground) ? 0 : 1;
    }

    /// altitude - высота земли, на которой стоит дно: грунт не выше пола. false - земля ещё не построена
    private bool MeasureSite(const FVector3&in direction, float&out altitude, float&out roughness)
    {
        const float radius = float(m_system.GetReferenceRadius());
        const FVector3 center = m_system.GetReferenceCenter();
        const FVector3 heading = GetHeading(direction, landingHeading);
        const FVector3 side = direction.Cross(heading);
        const float castHeight = 70.0f;

        float lowest = 0.0f;
        float highest = 0.0f;
        for (int i = 0; i < 8; ++i) {
            /// центр, круг под дном и площадка перед люком
            FVector3 shift = FVector3::Zero();
            if (i >= 1 && i <= 5)
                shift = heading * (Math::Cos(float(i) * 1.2566f) * Capsule::RADIUS) + side * (Math::Sin(float(i) * 1.2566f) * Capsule::RADIUS);
            else if (i > 5)
                shift = heading * (float(i - 4) * 1.6f);

            const FVector3 start = center + direction * (radius + m_player.spawnAltitude + castHeight) + shift;
            FVector3 ground;
            if (!m_player.FindGround(start, -direction, castHeight * 3.0f, ground))
                return false;

            const float height = (ground - center).Dot(direction) - radius;
            if (i == 0) {
                lowest = height;
                highest = height;
            }
            lowest = Math::Min(lowest, height);
            /// площадка перед люком может быть выше пола
            if (i <= 5)
                highest = Math::Max(highest, height);
            roughness = Math::Max(highest, height) - lowest;
        }

        altitude = Math::Max((highest + lowest) * 0.5f, highest - 0.1f);
        return true;
    }

    /// Деревья, камни и кусты (TerrainScatter); травы и грибы (HarvestDefinition::isSoft) посадке не мешают
    private bool HasObjects(const FVector3&in position)
    {
        CelestialBody@ body = m_system.referenceBody.get();
        GameObject@ surface = body !is null ? body.surface.get() : null;
        Terrain@ terrain;
        if (surface is null || !surface.GetComponent(@terrain) || terrain.scatter is null)
            return false;

        const FVector3 origin = terrain.ToTerrainSpace(position);
        const FVector3 extent = FVector3(5.0f, 5.0f, 5.0f);
        terrain.scatter.FindInstances(m_nearby, origin - extent, origin + extent);
        for (uint i = 0; i < m_nearby.size(); ++i) {
            if ((m_nearby[i].position - origin).Length() >= 3.4f)
                continue;

            const int definition = Harvest::Find(terrain.scatter.GetLayerName(m_nearby[i].layer),
                terrain.scatter.GetPrototypeName(m_nearby[i].layer, m_nearby[i].prototype));
            if (definition < 0 || !Harvest::definitions[uint(definition)].isSoft)
                return true;
        }
        return false;
    }

    /// ------------------------------------------ посадка ------------------------------------------

    private void Land()
    {
        if (m_isSkipping) {
            m_yaw = 0.0f;
            m_pitch = 0.0f;
        }
        m_black = m_isSkipping ? 1.0f : 0.0f;
        m_capsule.SetState(Capsule::FLIGHT);
        m_sounds.SetLoop("wind", 0.0f, 0.2f);
        m_sounds.SetLoop("breath", 0.0f, 0.2f);
        m_sounds.Play("impact", m_isSkipping ? 0.4f : 1.0f);
        m_settledTime = 0.0f;
        m_isLandingSent = false;
        SetPhase(ProloguePhase::Touchdown);
    }

    private void SendLanding()
    {
        ArrivalLanded landed;
        landed.body = earthBody;

        ArrivalItem capsule;
        capsule.item = "capsule";
        capsule.position = m_position - m_up * Capsule::CENTER_HEIGHT;
        capsule.up = m_up;
        capsule.yaw = Items::GetSurfaceYaw(m_up, m_forward);
        capsule.isPlaced = true;
        capsule.isSigned = true;
        landed.items.pushBack(capsule);

        /// парашют первой капсулы уцелел, у следующих сгорает: смертью ткань не добыть
        if (m_isFull) {
            const FVector3 center = m_system.GetReferenceCenter();
            for (int i = 0; i < 3; ++i) {
                const FVector3 side = Prologue::RotateAround(m_forward, m_up, 38.0f + float(i) * 22.0f);
                FVector3 ground;
                if (!m_player.FindGround(center + m_position + side * (3.2f + float(i % 2) * 0.9f) + m_up * 1.5f, -m_up, 6.0f, ground))
                    continue;

                ArrivalItem cloth;
                cloth.item = landed.items.size() % 2 == 1 ? "cloth" : "cord";
                cloth.position = ground - center;
                cloth.up = m_up;
                cloth.yaw = float(i) * 137.0f;
                landed.items.pushBack(cloth);
            }
        }

        SerializedValue data;
        if (data.Store(landed))
            Session::client.Send(data);
        m_isLandingSent = true;
    }

    /// Капсула от сервера уже стоит и держит: пол выше грунта
    private bool HasCapsuleFloor()
    {
        FVector3 ground;
        const FVector3 feet = m_system.GetReferenceCenter() + m_position;
        if (!m_player.FindGround(feet, -m_up, Capsule::CENTER_HEIGHT + 1.0f, ground))
            return false;
        return (feet - ground).Length() < Capsule::CENTER_HEIGHT - Capsule::FLOOR_HEIGHT + 0.08f;
    }

    private void UpdateTouchdown(float dt)
    {
        m_shake = m_isSkipping ? 0.0f : 2.2f * (1.0f - Prologue::Ramp(m_time, 0.0f, 0.55f));

        /// пока рядом строится точная земля, капсула оседает на неё
        if (!m_isLandingSent) {
            RefineGround(dt, m_isSkipping ? 20.0f : 0.5f);
            PlaceUnderParachute(0.0f, 0.0f, dt);
            if (m_settledTime < 0.8f && m_time < 8.0f)
                return;
            SendLanding();
        }

        SetPose(m_position, m_forward, m_up);
        if (m_time < (m_isSkipping ? 0.8f : 2.2f) || (!HasCapsuleFloor() && m_time < 14.0f))
            return;

        m_sounds.Play("hatch", 1.0f);
        m_sounds.Play("nature", 0.9f);
        SetPhase(ProloguePhase::Opening);
    }

    private void UpdateOpening(float dt)
    {
        SetPose(m_position, m_forward, m_up);

        /// звук: воздух, скрежет с 0.6 с, удар люка о землю в 1.75 с
        const float fall = Math::Clamp((m_time - 0.65f) / 1.1f, 0.0f, 1.0f);
        m_capsule.SetHatch(fall * fall * fall);
        m_shake = 0.0f;
        m_black = m_isSkipping ? 1.0f - Prologue::Ramp(m_time, 0.0f, 0.9f) : 0.0f;

        /// глаза привыкают к свету
        const float flash = Prologue::Ramp(m_time, 0.9f, 1.6f) * (1.0f - Prologue::Ramp(m_time, 1.7f, 4.2f));
        if (Prologue::hud !is null)
            Prologue::hud.SetFlash(flash * 0.4f);

        if (m_time < 4.2f)
            return;

        const FVector3 forward = Prologue::RotateAround(m_forward, m_up, m_yaw);
        const FVector3 position = m_system.GetReferenceCenter() + m_position;
        const FVector3 up = m_up;
        const float pitch = m_pitch;
        Finish();
        m_player.Disembark(position + up * 0.03f, up, forward, pitch);
        m_titleTime = 0.0f;
    }

    /// ------------------------------------------ консоль ------------------------------------------

    private int FindPhase(const String&in name) const
    {
        if (name == "journal") return ProloguePhase::Journal;
        if (name == "launch") return ProloguePhase::Launch;
        if (name == "cruise") return ProloguePhase::Cruise;
        if (name == "approach") return ProloguePhase::Approach;
        if (name == "entry") return ProloguePhase::Entry;
        if (name == "parachute") return ProloguePhase::Parachute;
        return ProloguePhase::None;
    }

    private String GetPhaseName() const
    {
        if (m_phase == ProloguePhase::Journal) return "journal";
        if (m_phase == ProloguePhase::Launch) return "launch";
        if (m_phase == ProloguePhase::Cruise) return "cruise";
        if (m_phase == ProloguePhase::Approach) return "approach";
        if (m_phase == ProloguePhase::Entry) return "entry";
        if (m_phase == ProloguePhase::Parachute) return "parachute";
        if (m_phase == ProloguePhase::Touchdown) return "touchdown";
        if (m_phase == ProloguePhase::Opening) return "opening";
        return "none";
    }

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!(command == "prologue"))
            return false;

        Vector<String> words = arguments.ToLower().SplitWords();
        if (words.size() == 0) {
            output = "phase " + GetPhaseName() + ", " + String::FromFloat(m_time, 1) + " s, iteration " + Session::iteration
                + ", " + (m_hasSite ? "landing site is found" : "landing site " + m_candidate);
            return true;
        }

        if (!Session::IsInGame()) {
            output = "not in a game";
            return true;
        }

        if (words[0] == "speed" && words.size() == 2) {
            m_debugSpeed = Math::Max(words[1].ToFloat(1.0f), 0.0f);
            output = "speed " + String::FromFloat(m_debugSpeed, 2);
            return true;
        }

        if (words[0] == "skip") {
            if (IsActive() && !m_isSkipping && m_phase < ProloguePhase::Touchdown)
                Skip();
            output = IsActive() ? "landing" : "there is no prologue to skip";
            return true;
        }

        const int phase = FindPhase(words[0]);
        if (!(words[0] == "full") && !(words[0] == "short") && phase == ProloguePhase::None) {
            output = "usage: prologue [full|short|skip|speed <x>|<phase> [second]]; phases: journal, launch, cruise, approach, entry, parachute";
            return true;
        }

        /// номер нужен и повтору: капсулу, которая уже приземлилась, сервер второй раз не поставит
        if (!IsActive())
            RequestIteration();

        if (phase == ProloguePhase::None || !IsActive()) {
            if (!Begin(!(words[0] == "short"))) {
                output = "there is nowhere to fly from";
                return true;
            }
        }

        if (phase != ProloguePhase::None) {
            if (Prologue::hud !is null)
                Prologue::hud.SetJournal("", "", 0.0f);
            m_isSkipping = false;
            SetPhase(phase);
            m_time = words.size() > 1 ? words[1].ToFloat(0.0f) : 0.0f;
            m_blendTime += m_time;
        }
        output = "phase " + GetPhaseName();
        return true;
    }
}
