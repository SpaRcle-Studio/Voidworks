/// Лепка из глины: сосуд (PotteryWall.as) перед камерой растёт жгут за жгутом.
///
/// Вход - предмет с moldable в Items.json (PlayerInventory::Use). Ком расплющивают в дно зажатой левой кнопкой. Дальше мышь
/// ведёт руку вокруг края: с зажатой левой жгут ложится туда, где прошла рука, - дрожь и уход в сторону остаются в стенке.
/// Радиусом круга игрок задаёт форму: кольцо сдвигается от нижнего не больше чем на maxShift. Движение назад снимает жгут
/// незамкнутого кольца. Правая - вращает сосуд и заглаживает швы под пальцем. E или Escape - закончить.
///
/// Светлый круг перед рукой - кольцо, которое выйдет, если вести ровно; его цвет - насколько ровно рука идёт сейчас.
///
/// Глина тратится по мере лепки (coilPerClay). Похожее на вещь (PotteryShapes.as) по окончании попадает в рюкзак сырым,
/// непохожее сминается, и глина возвращается. Незамкнутое кольцо снимается.
///
/// Консоль: clay [end | bottom <радиус, см> | ring <радиус, см> <неровность, см> | smooth <доля 0..1>], без параметров -
/// состояние; начатое консолью ничего не тратит и не даёт.

namespace Pottery
{
    /// Выставляет PotteryView каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    PotteryView@ local;

    const float TURN = 6.2831853f;
    const uint SIDES = 64;

    /// о чём говорит подсказка (PotteryView::GetPromptState)
    const int SAY_BOTTOM = 0;
    const int SAY_PRESSING = 1;
    const int SAY_START = 2;
    const int SAY_LAYING = 3;
    const int SAY_CLOSING = 4;
    const int SAY_RING = 5;
    const int SAY_LACK = 6;
    const int SAY_READY = 7;
    const int SAY_SMOOTHING = 8;
    const int SAY_NO_CLAY = 9;

    bool IsActive()
    {
        return local !is null && local.IsActive();
    }

    String GetPrompt()
    {
        return local !is null ? local.GetPrompt() : "";
    }

    /// item - из чего лепят, пусто - ничего не тратить и не давать
    bool Begin(const String&in item)
    {
        return local !is null && local.Begin(item);
    }

    /// -pi..pi
    float WrapAngle(float angle)
    {
        return angle - Math::Round(angle / TURN) * TURN;
    }

    FVector3 GetDirection(float angle)
    {
        return FVector3(Math::Cos(angle), 0.0f, Math::Sin(angle));
    }
}

class PotteryView : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<GameObject> camera;

    /// Всё увеличено относительно камеры: на вид это то же самое, но глина не доходит до ее ближней плоскости
    float viewScale = 1.7f;
    /// край сосуда относительно камеры до увеличения, м
    FVector3 rimPosition = FVector3(0.0f, 0.02f, 0.54f);
    /// наклон сосуда к камере во время лепки и заглаживания, градусы
    float layTilt = 48.0f;
    float smoothTilt = 18.0f;

    /// м движения руки на точку движения мыши
    float handSpeed = 0.00028f;
    /// какая доля движения поперёк стенки доходит до руки
    float radialShare = 0.6f;
    float turnSpeed = 0.35f;
    /// м высоты пальца на точку движения мыши
    float fingerSpeed = 0.0003f;

    float ringHeight = 0.026f;
    float wallThickness = 0.016f;
    int ringsLimit = 13;
    /// на сколько кольцо выходит за нижнее или отступает от его края, м
    float maxShift = 0.011f;
    /// пределы радиуса стенки, м
    float radiusMin = 0.035f;
    float radiusMax = 0.165f;

    /// ком и дно: радиусы, м, объём, м3, и секунды до самого широкого дна
    float lumpRadius = 0.045f;
    float bottomMin = 0.06f;
    float bottomMax = 0.12f;
    float bottomVolume = 0.00026f;
    float pressTime = 1.8f;

    /// сколько жгута выходит из одной штуки глины и из остатка кома, ушедшего на дно, м
    float coilPerClay = 1.25f;
    float coilFromBottom = 0.5f;

    /// среднее отклонение кольца от круга, при котором ровность падает до нуля, м
    float unevenLimit = 0.013f;

    /// углы пальца и доля шва, которую он снимает на точку движения мыши
    float fingerAngle = 0.6f;
    float fingerAmount = 0.01f;

    float ringTime = 1.8f;

    private bool m_isActive = false;
    private GameObject@ m_root;
    private GameObject@ m_pivot;
    /// вращается вокруг своей оси
    private GameObject@ m_pot;
    private PotteryWall m_wall;
    private GameObject@ m_coil;
    private GameObject@ m_guide;
    private ProceduralMesh@ m_guideView;
    private GameObject@ m_finger;

    /// из чего лепят, пусто - начато консолью
    private String m_item;
    /// сколько штук глины потрачено и сколько жгута от них осталось, м
    private uint m_spent = 0;
    private float m_coilLeft = 0.0f;
    private bool m_isOutOfClay = false;

    private bool m_hasBottom = false;
    /// 0..1 - насколько расплющен ком
    private float m_press = 0.0f;
    private bool m_isPressing = false;
    private float m_bottomThickness = 0.0f;

    /// рука в осях сосуда
    private float m_handAngle = 0.0f;
    private float m_handRadius = 0.0f;
    private bool m_isLaying = false;
    private bool m_isSmoothing = false;
    private float m_fingerHeight = 0.0f;

    /// верхнее кольцо ещё не замкнуто: откуда начато, в какую сторону ведётся и сколько радиан уложено
    private bool m_isOpen = false;
    private float m_start = 0.0f;
    private float m_direction = 1.0f;
    private float m_laid = 0.0f;
    private Vector<float> m_radii;
    /// средний радиус уложенного
    private float m_laidRadius = 0.0f;
    /// радиан до следующего звука
    private float m_soundLeft = 0.0f;

    private float m_spin = 0.0f;
    private float m_tilt = 0.0f;
    private float m_lift = 0.0f;
    private int m_guideMaterial = -1;

    private PotteryMeasure m_measure;
    private int m_shapeIndex = -1;
    /// ровность только что замкнутого кольца и сколько секунд ещё о ней говорить
    private int m_ringEvenness = 0;
    private float m_ringLeft = 0.0f;

    private String m_prompt;
    /// из чего собран m_prompt: склейка строк аллоцирует; -1 - собрать заново
    private int m_promptState = -1;
    private int m_promptValue = -1;

    void Awake()
    {
        /// хендлы на объекты после перезагрузки скриптов null: продолжить не с чем, прежний вид убирается
        if (m_isActive && camera.get() !is null)
            camera.get().GetOrCreateChild("Pottery").Destroy();
        m_isActive = false;
        m_prompt = "";
        ConsoleCommands::Register("clay", "clay [end | bottom <cm> | ring <radius cm> <wobble cm> | smooth <0..1>]", "clay modelling without spending items", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
        if (Pottery::local is this)
            @Pottery::local = null;
    }

    bool IsActive() const
    {
        return m_isActive;
    }

    String GetPrompt() const
    {
        return m_prompt;
    }

    bool Begin(const String&in item)
    {
        if (m_isActive)
            return true;

        GameObject@ cameraObject = camera.get();
        if (cameraObject is null || !Session::IsInGame() || Vitals::IsIncapacitated())
            return false;

        GameObject@ stale = cameraObject.GetOrCreateChild("Pottery");
        stale.Destroy();

        @m_root = cameraObject.CreateChild("Pottery");
        m_root.GetTransform().SetTranslation(FVector3::Zero());
        m_root.GetTransform().SetScale(FVector3(viewScale, viewScale, viewScale));
        @m_pivot = m_root.CreateChild("Pivot");
        m_pivot.GetTransform().SetTranslation(rimPosition);
        @m_pot = m_pivot.CreateChild("Pot");
        m_wall.sides = int(Pottery::SIDES);
        m_wall.ringHeight = ringHeight;
        m_wall.thickness = wallThickness;
        m_wall.Create(m_pot, "Wall", "Voidworks/Materials/Pottery/WetClay.mat");

        PotteryWall board;
        board.Create(m_pot, "Board", "Voidworks/Materials/Knapping/Hammer.mat");
        board.GetObject().GetTransform().SetTranslation(FVector3(0.0f, -0.022f, 0.0f));
        board.SetBottom(0.165f, 0.022f);
        board.Build();

        BuildGuide();
        BuildCoil();
        BuildFinger();

        m_isActive = true;
        m_item = item;
        m_spent = 0;
        m_coilLeft = 0.0f;
        m_isOutOfClay = false;
        m_hasBottom = false;
        m_press = 0.0f;
        m_isPressing = false;
        m_isLaying = false;
        m_isSmoothing = false;
        m_isOpen = false;
        m_direction = 1.0f;
        m_handAngle = -1.2f;
        m_spin = 0.0f;
        m_tilt = layTilt;
        m_ringLeft = 0.0f;
        m_promptState = -1;
        m_radii.clear();
        for (uint i = 0; i < Pottery::SIDES; ++i)
            m_radii.pushBack(0.0f);

        SetBottom(lumpRadius);
        PressBottom(lumpRadius);
        Recognize();
        m_lift = GetRimHeight();
        UpdateView(1.0f);
        RefreshPrompt();
        return true;
    }

    /// Вещь - в рюкзак, непохожее на вещь сминается обратно в глину
    private void Finish()
    {
        if (m_isOpen) {
            m_wall.RemoveRing();
            m_isOpen = false;
        }
        Recognize();

        if (!m_item.empty() && PlayerItems::local !is null && m_shapeIndex >= 0) {
            const PotteryShapeDefinition@ shape = PotteryShapes::Get(m_shapeIndex);
            ItemData data;
            data.SetInteger(ItemKeys::MOISTURE, Drying::FULL);
            data.SetText(ItemKeys::FORM, PotteryForms::Write(m_wall));
            data.SetInteger(ItemKeys::EVENNESS, int64(m_measure.evenness));
            data.SetInteger(ItemKeys::CAPACITY, int64(m_measure.capacity * 1000.0f));
            PlayerItems::local.SendHandwork(shape.item, data);
            if (PotteryQuality::GetGrade(m_measure.evenness) > 1) {
                Loot::AddText(Localization::Get("pottery.praise", "item", Items::GetNameLink(shape.name)));
                Sounds::Play("recall", 0.6f);
            }
        }
        else if (!m_item.empty() && PlayerItems::local !is null) {
            for (uint i = 0; i < m_spent; ++i)
                PlayerItems::local.SendHandwork(m_item, ItemData());
        }
        End();
    }

    void End()
    {
        m_isActive = false;
        m_prompt = "";

        if (m_root !is null)
            m_root.Destroy();

        @m_root = null;
        @m_pivot = null;
        @m_pot = null;
        m_wall.Clear();
        @m_coil = null;
        @m_guide = null;
        @m_guideView = null;
        @m_finger = null;
    }

    void Update(float dt)
    {
        @Pottery::local = this;

        if (!m_isActive)
            return;

        if (!Session::IsInGame() || Vitals::IsIncapacitated() || m_root is null || Menu::IsOpen()) {
            End();
            return;
        }

        m_ringLeft = Math::Max(m_ringLeft - dt, 0.0f);

        Input@ input = Input::Instance();
        if (!input.IsKeyboardCaptured()) {
            if (input.GetKeyDown(KeyCode::E) || input.GetKeyDown(KeyCode::Escape)) {
                Finish();
                return;
            }
            if (m_hasBottom)
                UpdateHand(input);
            else
                UpdateBottom(input, dt);
        }

        UpdateView(dt);
        RefreshPrompt();
    }

    /// ------------------------------------------ вид ------------------------------------------

    /// Светящийся обруч радиуса 1, нужный радиус - его трансформом
    private void BuildGuide()
    {
        @m_guide = m_pot.CreateChild("Guide");
        m_guide.GetOrCreateComponent(@m_guideView);
        m_guideView.SetMaterial(Path("Voidworks/Materials/Knapping/EdgeGood.mat"));
        m_guideView.castShadows = false;
        m_guideMaterial = Knapping::MARK_GOOD;

        const int sides = int(Pottery::SIDES);
        GridMesh@ mesh;
        m_guide.GetOrCreateComponent(@mesh);
        mesh.isClosed = true;
        mesh.SetSize(5, sides + 1);
        for (int i = 0; i <= sides; ++i) {
            const FVector3 outward = Pottery::GetDirection(Pottery::TURN * float(i) / float(sides));
            for (int row = 0; row < 5; ++row) {
                const float side = row == 1 || row == 2 ? 0.008f : -0.008f;
                const float height = row == 2 || row == 3 ? 0.0016f : 0.0f;
                mesh.SetPoint(row, i, outward * (1.0f + side) + FVector3(0.0f, height, 0.0f), FVector2(0.0f, 0.0f));
            }
        }
        mesh.Build();
    }

    /// Конец жгута, который рука кладёт на край
    private void BuildCoil()
    {
        @m_coil = m_pot.CreateChild("Coil");
        ConvexMesh@ mesh = KnapForms::CreateMesh(m_coil, "Voidworks/Materials/Pottery/WetClay.mat");
        mesh.surfacesCount = 1;
        mesh.concavity = -0.7f;

        const float radius = 0.009f;
        const float half = 0.03f;
        mesh.SetBox(FVector3(radius, half, radius), 0);
        for (uint i = 0; i < 12; ++i) {
            const FVector3 around = Pottery::GetDirection(Pottery::TURN * (float(i) + 0.5f) / 12.0f);
            mesh.Cut(around, radius, 0);
            mesh.Cut((around + FVector3(0.0f, 1.0f, 0.0f)).Normalized(), (radius + half) * 0.64f, 0);
        }
        mesh.Build();
    }

    private void BuildFinger()
    {
        @m_finger = m_pot.CreateChild("Finger");
        ConvexMesh@ mesh = KnapForms::CreateMesh(m_finger, "Voidworks/Materials/Knapping/EdgeTarget.mat");
        mesh.SetBox(FVector3(0.002f, 0.002f, 0.002f), 0);
        mesh.Build();
    }

    private void UpdateView(float dt)
    {
        const float share = Math::Min(dt * 7.0f, 1.0f);
        m_lift = Math::Lerp(m_lift, m_isSmoothing ? GetRimHeight() * 0.6f : GetRimHeight(), share);
        m_tilt = Math::Lerp(m_tilt, m_isSmoothing ? smoothTilt : layTilt, share);

        m_pivot.GetTransform().SetQuaternion(Quaternion::AngleAxis(-m_tilt, FVector3(1.0f, 0.0f, 0.0f)));
        m_pot.GetTransform().SetQuaternion(GetSpin());
        m_pot.GetTransform().SetTranslation(FVector3(0.0f, -m_lift, 0.0f));

        m_wall.Build();
        UpdateCoil();
        UpdateGuide();

        m_finger.SetEnabled(m_isSmoothing);
        if (m_isSmoothing) {
            const float angle = GetFrontAngle();
            m_finger.GetTransform().SetTranslation(Pottery::GetDirection(angle) * (GetWallRadius(angle) + wallThickness * 0.5f) + FVector3(0.0f, m_fingerHeight, 0.0f));
        }
    }

    private void UpdateCoil()
    {
        const bool isShown = m_hasBottom && !m_isSmoothing && !m_isOutOfClay && GetClosedRings() < ringsLimit;
        m_coil.SetEnabled(isShown);
        if (!isShown)
            return;

        const FVector3 outward = Pottery::GetDirection(m_handAngle);
        const FVector3 forward = FVector3(-outward.z, 0.0f, outward.x) * m_direction;
        const FVector3 along = (forward * 0.7f + FVector3(0.0f, 1.0f, 0.0f) + outward * 0.25f).Normalized();
        const float height = GetRimHeight() + (m_isLaying ? ringHeight * 0.5f : ringHeight * 0.9f);

        Transform@ transform = m_coil.GetTransform();
        transform.SetTranslation(outward * m_handRadius + FVector3(0.0f, height, 0.0f) + along * 0.026f);
        transform.SetQuaternion(Quaternion::FromToRotation(FVector3(0.0f, 1.0f, 0.0f), along));
    }

    private void UpdateGuide()
    {
        const bool isShown = m_hasBottom && !m_isSmoothing && GetClosedRings() < ringsLimit;
        m_guide.SetEnabled(isShown);
        if (!isShown)
            return;

        const float radius = m_isOpen ? m_laidRadius : m_handRadius;
        m_guide.GetTransform().SetScale(FVector3(radius, 1.0f, radius));
        m_guide.GetTransform().SetTranslation(FVector3(0.0f, GetRimHeight() + 0.002f, 0.0f));

        int material = Knapping::MARK_GOOD;
        if (m_isOpen) {
            const int grade = PotteryQuality::GetGrade(GetEvenness(Math::Abs(m_handRadius - m_laidRadius)));
            material = grade > 1 ? Knapping::MARK_BEST : (grade > 0 ? Knapping::MARK_TARGET : Knapping::MARK_GOOD);
        }
        if (material != m_guideMaterial) {
            m_guideMaterial = material;
            m_guideView.SetMaterial(Path("Voidworks/Materials/Knapping/" + Knapping::GetMarkName(material) + ".mat"));
        }
    }

    private Quaternion GetSpin() const
    {
        return Quaternion::AngleAxis(m_spin, FVector3(0.0f, 1.0f, 0.0f));
    }

    /// Угол стороны сосуда, обращённой к камере
    private float GetFrontAngle() const
    {
        const FVector3 front = GetSpin().Inverse() * FVector3(0.0f, 0.0f, -1.0f);
        return Math::Atan2(front.z, front.x);
    }

    /// ------------------------------------------ форма ------------------------------------------

    private int GetClosedRings() const
    {
        return m_wall.GetRingsCount() - (m_isOpen ? 1 : 0);
    }

    /// Высота края, на который ложится жгут
    private float GetRimHeight() const
    {
        return m_bottomThickness + float(GetClosedRings()) * ringHeight;
    }

    private float GetWallRadius(float angle) const
    {
        const int rings = GetClosedRings();
        if (rings == 0)
            return m_wall.GetRadius(-1, angle);
        const int ring = int((m_fingerHeight - m_bottomThickness) / ringHeight);
        return m_wall.GetRadius(ring < 0 ? 0 : (ring < rings ? ring : rings - 1), angle);
    }

    private int GetEvenness(float deviation) const
    {
        return int(Math::Clamp(1.0f - deviation / unevenLimit, 0.0f, 1.0f) * 100.0f + 0.5f);
    }

    private PotteryMeasure Measure() const
    {
        PotteryMeasure measure;
        const int rings = GetClosedRings();
        if (rings == 0)
            return measure;

        float evenness = 0.0f;
        for (int i = 0; i < rings; ++i) {
            evenness += float(GetEvenness(m_wall.GetRingDeviation(i)));
            measure.capacity += m_wall.GetRingCapacity(i) * 1000.0f;
            measure.AddRing(m_wall.GetRingRadius(i));
        }

        measure.evenness = int(evenness / float(rings) + 0.5f);
        measure.height = GetRimHeight() * 100.0f;
        measure.mouth = m_wall.GetRingRadius(rings - 1) * 200.0f / measure.height;
        return measure;
    }

    private void Recognize()
    {
        m_measure = Measure();
        m_shapeIndex = PotteryShapes::Find(m_measure);
        m_promptState = -1;
    }

    /// Вещь, которая выйдет, если замкнуть кольцо этого радиуса; -1 - не выйдет
    private int Predict() const
    {
        PotteryMeasure measure = m_measure;
        const float radius = Math::Max(m_laidRadius - wallThickness * 0.5f, 0.0f);
        measure.height = (GetRimHeight() + ringHeight) * 100.0f;
        measure.capacity += 3.1415927f * radius * radius * ringHeight * 1000.0f;
        measure.mouth = m_laidRadius * 200.0f / measure.height;
        measure.AddRing(m_laidRadius);
        return PotteryShapes::Find(measure);
    }

    private void SetBottom(float radius)
    {
        m_bottomThickness = GetBottomThickness(radius);
        m_wall.SetBottom(radius, m_bottomThickness);
        m_wall.GetObject().GetTransform().SetScale(FVector3(1.0f, 1.0f, 1.0f));
        m_handRadius = radius;
    }

    /// Объём кома не меняется
    private float GetBottomThickness(float radius) const
    {
        return bottomVolume / (3.1415927f * radius * radius);
    }

    /// Пока ком расплющивают, меняется только размер: сетка пишется заново, когда дно готово
    private void PressBottom(float radius)
    {
        m_bottomThickness = GetBottomThickness(radius);
        m_handRadius = radius;
        m_wall.GetObject().GetTransform().SetScale(FVector3(radius / lumpRadius, m_bottomThickness / m_wall.GetBottomThickness(), radius / lumpRadius));
    }

    /// ------------------------------------------ дно ------------------------------------------

    private bool TakeClay(float coil)
    {
        if (!m_item.empty() && (PlayerItems::local is null || !PlayerItems::local.SpendOnHandwork(m_item))) {
            m_isOutOfClay = true;
            return false;
        }
        ++m_spent;
        m_coilLeft += coil;
        return true;
    }

    private void UpdateBottom(Input@ input, float dt)
    {
        if (input.GetMouseDown(MouseCode::MouseLeft) && (m_spent > 0 || TakeClay(coilFromBottom))) {
            m_isPressing = true;
            Sounds::PlayNext("clay", 0.8f);
        }
        if (!m_isPressing)
            return;

        const float radius = Math::Lerp(lumpRadius, bottomMax, m_press * (2.0f - m_press));
        if (!input.GetMouse(MouseCode::MouseLeft)) {
            m_isPressing = false;
            m_hasBottom = radius >= bottomMin;
            if (m_hasBottom)
                SetBottom(radius);
            return;
        }

        m_press = Math::Min(m_press + dt / pressTime, 1.0f);
        PressBottom(radius);
    }

    /// ------------------------------------------ жгут ------------------------------------------

    private void UpdateHand(Input@ input)
    {
        const FVector2 drag = input.GetMouseDrag();

        const bool wasSmoothing = m_isSmoothing;
        m_isSmoothing = input.GetMouse(MouseCode::MouseRight) && !m_isLaying;
        if (wasSmoothing && !m_isSmoothing)
            Recognize();
        if (m_isSmoothing) {
            if (input.GetMouseDown(MouseCode::MouseRight))
                m_fingerHeight = GetRimHeight() * 0.5f;
            Smooth(drag);
            return;
        }

        if (input.GetMouseDown(MouseCode::MouseLeft))
            m_isLaying = true;
        if (m_isLaying && !input.GetMouse(MouseCode::MouseLeft)) {
            m_isLaying = false;
            /// начатое случайно: после замкнутого кольца рука успевает пройти дальше
            if (m_isOpen && m_laid < 0.45f) {
                m_coilLeft += m_laid * m_laidRadius;
                m_wall.RemoveRing();
                m_isOpen = false;
            }
        }

        /// без нажатия рука ждёт у конца начатого жгута
        if (m_isOpen && !m_isLaying)
            return;
        if (GetClosedRings() >= ringsLimit)
            return;

        const float angle = m_handAngle;
        const float radius = m_handRadius;
        MoveHand(drag.x * handSpeed, -drag.y * handSpeed / Math::Sin(Math::ToRad(layTilt)));
        if (m_isLaying && !Lay(angle, radius)) {
            m_handAngle = angle;
            m_handRadius = radius;
        }
    }

    /// Рука держится у края: ближе и дальше maxShift от нижнего кольца она не уходит
    private void MoveHand(float x, float z)
    {
        const FVector3 outward = Pottery::GetDirection(m_handAngle);
        FVector3 step = GetSpin().Inverse() * FVector3(x, 0.0f, z);
        step = step - outward * (step.Dot(outward) * (1.0f - radialShare));

        const FVector3 point = outward * m_handRadius + step;
        const float length = point.Length();
        if (length < 0.001f)
            return;

        m_handAngle = Math::Atan2(point.z, point.x);
        const float low = m_wall.GetRadius(GetClosedRings() - 1, m_handAngle);
        m_handRadius = Math::Clamp(length, Math::Max(low - maxShift, radiusMin), Math::Min(low + maxShift, radiusMax));
    }

    /// Жгут от прежнего места руки до нынешнего. false - глина кончилась
    private bool Lay(float fromAngle, float fromRadius)
    {
        const float step = Pottery::WrapAngle(m_handAngle - fromAngle);
        if (Math::Abs(step) < 0.00001f)
            return true;

        if (!m_isOpen) {
            m_isOpen = true;
            m_start = fromAngle;
            m_laid = 0.0f;
            m_wall.AddRing();
        }

        float before = m_laid;
        m_laid += step * m_direction;
        if (m_laid < 0.0f) {
            m_direction = -m_direction;
            m_laid = -m_laid;
            before = 0.0f;
        }

        m_coilLeft -= (m_laid - before) * m_handRadius;
        if (m_coilLeft < 0.0f && !TakeClay(coilPerClay)) {
            m_coilLeft += (m_laid - before) * m_handRadius;
            m_laid = before;
            return false;
        }
        m_isOutOfClay = false;

        ShapeRing(before, fromRadius);
        m_soundLeft -= Math::Abs(step);
        if (m_soundLeft <= 0.0f) {
            m_soundLeft = 1.1f;
            Sounds::PlayNext("clay", 0.35f);
        }

        if (m_laid >= Pottery::TURN)
            CloseRing();
        return true;
    }

    private void ShapeRing(float before, float fromRadius)
    {
        const int ring = m_wall.GetRingsCount() - 1;
        const float sideStep = Pottery::TURN / float(Pottery::SIDES);
        /// конец жгута сходит на нет, радиан
        const float ramp = sideStep * 3.0f;

        float sum = 0.0f;
        uint count = 0;
        for (uint i = 0; i < Pottery::SIDES; ++i) {
            float distance = Pottery::WrapAngle((float(i) * sideStep - m_start) * m_direction);
            if (distance < 0.0f)
                distance += Pottery::TURN;

            if (m_laid > before && distance >= before && distance <= m_laid + sideStep)
                m_radii[i] = Math::Lerp(fromRadius, m_handRadius, Math::Clamp((distance - before) / (m_laid - before), 0.0f, 1.0f));
            if (distance <= m_laid) {
                sum += m_radii[i];
                ++count;
            }
            m_wall.SetSide(ring, int(i), distance <= m_laid ? m_radii[i] : m_wall.GetSideRadius(ring, int(i)), (m_laid - distance) / ramp);
        }
        m_laidRadius = count > 0 ? sum / float(count) : m_handRadius;
    }

    private void CloseRing()
    {
        const int ring = m_wall.GetRingsCount() - 1;
        for (uint i = 0; i < Pottery::SIDES; ++i)
            m_wall.SetSide(ring, int(i), m_radii[i], 1.0f);
        m_wall.Blend(ring, int(Math::Ceiling(m_start / Pottery::TURN * float(Pottery::SIDES))), 6);

        m_isOpen = false;
        m_ringEvenness = GetEvenness(m_wall.GetRingDeviation(ring));
        m_ringLeft = ringTime;
        Recognize();
        Sounds::PlayNext("clay", 0.9f);
    }

    /// ------------------------------------------ заглаживание ------------------------------------------

    private void Smooth(const FVector2&in drag)
    {
        m_spin -= drag.x * turnSpeed;
        m_fingerHeight = Math::Clamp(m_fingerHeight - drag.y * fingerSpeed, m_bottomThickness, GetRimHeight());

        const float path = Math::Abs(drag.x) + Math::Abs(drag.y);
        if (path <= 0.0f || GetClosedRings() == 0)
            return;

        m_wall.Smooth(GetFrontAngle(), m_fingerHeight, fingerAngle, ringHeight * 1.6f, Math::Min(path * fingerAmount, 0.5f));

        m_soundLeft -= path * 0.004f;
        if (m_soundLeft <= 0.0f) {
            m_soundLeft = 1.1f;
            Sounds::PlayNext("clay", 0.2f);
        }
    }

    /// ------------------------------------------ подсказка ------------------------------------------

    private int GetPromptState() const
    {
        if (!m_hasBottom)
            return m_isPressing ? Pottery::SAY_PRESSING : (m_isOutOfClay ? Pottery::SAY_NO_CLAY : Pottery::SAY_BOTTOM);
        if (m_isSmoothing)
            return Pottery::SAY_SMOOTHING;
        if (m_isOutOfClay)
            return Pottery::SAY_NO_CLAY;
        if (m_ringLeft > 0.0f)
            return Pottery::SAY_RING;
        const int predicted = m_isOpen ? Predict() : -1;
        if (predicted >= 0 && predicted != m_shapeIndex)
            return Pottery::SAY_CLOSING;
        if (m_shapeIndex >= 0)
            return Pottery::SAY_READY;
        if (m_isLaying)
            return m_laid < 2.0f || GetClosedRings() > 0 ? Pottery::SAY_LAYING : Pottery::SAY_LACK;
        return GetClosedRings() == 0 ? Pottery::SAY_START : Pottery::SAY_LACK;
    }

    private int GetPromptValue(int state) const
    {
        if (state == Pottery::SAY_PRESSING)
            return int(m_handRadius * 200.0f + 0.5f);
        if (state == Pottery::SAY_SMOOTHING)
            return int((1.0f - m_wall.GetSeam()) * 100.0f + 0.5f);
        if (state == Pottery::SAY_RING)
            return m_ringEvenness;
        if (state == Pottery::SAY_CLOSING)
            return Predict();
        return 0;
    }

    private void RefreshPrompt()
    {
        const int state = GetPromptState();
        const int value = GetPromptValue(state);
        if (state == m_promptState && value == m_promptValue)
            return;
        m_promptState = state;
        m_promptValue = value;

        /// вещь, о которой речь: будущая, готовая или ближайшая
        const int index = state == Pottery::SAY_CLOSING ? value : (m_shapeIndex >= 0 ? m_shapeIndex : PotteryShapes::FindNearest(m_measure));
        const PotteryShapeDefinition@ shape = PotteryShapes::Get(index);
        const String item = shape is null ? "" : Items::GetNameLink(shape.name);

        String text;
        if (state == Pottery::SAY_BOTTOM)
            text = Localization::Get("pottery.bottom");
        else if (state == Pottery::SAY_PRESSING)
            text = Localization::Get("pottery.pressing", "value", "" + value);
        else if (state == Pottery::SAY_START)
            text = Localization::Get("pottery.start");
        else if (state == Pottery::SAY_LAYING)
            text = Localization::Get("pottery.laying");
        else if (state == Pottery::SAY_CLOSING)
            text = Localization::Get("pottery.closing", "item", item);
        else if (state == Pottery::SAY_RING)
            text = Localization::Get("pottery.ring", "value", "" + value, "grade", "" + PotteryQuality::GetGrade(value));
        else if (state == Pottery::SAY_LACK)
            text = DescribeLack(shape, index, item);
        else if (state == Pottery::SAY_READY) {
            text = Localization::Get("pottery.looks_like", "item", item, "capacity", String::FromFloat(m_measure.capacity, 1),
                "value", "" + m_measure.evenness, "grade", "" + PotteryQuality::GetGrade(m_measure.evenness));
            const String next = "pottery.next_" + shape.id;
            if (Localization::Has(next))
                text += "   " + Localization::Get(next);
        }
        else if (state == Pottery::SAY_SMOOTHING)
            text = Localization::Get("pottery.smoothing", "value", "" + value);
        else
            text = Localization::Get("pottery.no_clay");

        m_prompt = text + "\n" + Localization::Get("pottery.controls", "finish", m_shapeIndex >= 0 ? "take" : (m_spent > 0 ? "crush" : "leave"));
    }

    private String DescribeLack(const PotteryShapeDefinition@ shape, int index, const String&in item) const
    {
        if (shape is null)
            return "";

        const int lack = PotteryShapes::GetLack(m_measure, index);
        if (lack == PotteryShapes::HIGHER) {
            const int rings = int(Math::Ceiling((shape.height.x * 0.01f - m_bottomThickness) / ringHeight)) - GetClosedRings();
            return Localization::Get("pottery.needs_higher", "item", item, "rings", "" + (rings > 1 ? rings : 1));
        }
        if (lack == PotteryShapes::LOWER)
            return Localization::Get("pottery.needs_lower");
        if (lack == PotteryShapes::NARROWER)
            return Localization::Get("pottery.needs_narrower");
        if (lack == PotteryShapes::WIDER)
            return Localization::Get("pottery.needs_wider");
        return Localization::Get(lack == PotteryShapes::LARGER ? "pottery.needs_larger" : "pottery.needs_smaller");
    }

    /// ------------------------------------------ консоль ------------------------------------------

    /// Кольцо, какое вышло бы у неровной руки: овал и сдвиг в сторону вместе отходят от круга на wobble
    private void AddRing(float radius, float wobble)
    {
        if (m_isOpen)
            m_wall.RemoveRing();
        m_wall.AddRing();
        const float shift = float(m_wall.GetRingsCount()) * 1.7f;
        for (uint i = 0; i < Pottery::SIDES; ++i) {
            const float angle = Pottery::TURN * float(i) / float(Pottery::SIDES);
            m_radii[i] = radius + wobble * (0.6f * Math::Sin(angle + shift) + 0.4f * Math::Sin(angle * 2.0f - shift));
        }
        m_start = 0.0f;
        m_isOpen = true;
        CloseRing();
        m_handRadius = radius;
    }

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        Vector<String> words = arguments.SplitWords();
        const String action = words.size() > 0 ? words[0] : "";

        if (action.empty() && !m_isActive && !Begin("")) {
            output = "modelling is not available";
            return true;
        }

        if (!m_isActive) {
            output = "not modelling";
            return true;
        }

        const float first = words.size() > 1 ? words[1].ToFloat(0.0f) : 0.0f;
        const float second = words.size() > 2 ? words[2].ToFloat(0.0f) : 0.0f;

        if (action == "end") {
            End();
            output = "ended";
            return true;
        }
        if (action == "bottom" && GetClosedRings() == 0) {
            SetBottom(Math::Clamp(first * 0.01f, bottomMin, bottomMax));
            m_hasBottom = true;
        }
        else if (action == "ring" && m_hasBottom && GetClosedRings() < ringsLimit)
            AddRing(Math::Clamp(first * 0.01f, radiusMin, radiusMax), second * 0.01f);
        else if (action == "smooth") {
            for (int i = 0; i < GetClosedRings(); ++i)
                m_wall.Smooth(0.0f, m_bottomThickness + (float(i) + 0.5f) * ringHeight, 1000.0f, ringHeight * 0.5f, first);
            Recognize();
        }

        output = Describe();
        return true;
    }

    private String Describe() const
    {
        return "rings " + GetClosedRings() + ", laid " + String::FromFloat(m_isOpen ? Math::ToDeg(m_laid) : 0.0f, 0) + " deg, height "
            + String::FromFloat(GetRimHeight() * 100.0f, 1) + " cm, capacity " + String::FromFloat(m_measure.capacity, 2) + " l, mouth "
            + String::FromFloat(m_measure.mouth, 2) + ", even " + m_measure.evenness + ", last ring " + m_ringEvenness + ", smooth "
            + String::FromFloat(1.0f - m_wall.GetSeam(), 2) + ", shape " + (m_shapeIndex < 0 ? "none" : PotteryShapes::Get(m_shapeIndex).id)
            + ", clay " + m_spent + ", hand " + String::FromFloat(Math::ToDeg(m_handAngle), 0) + " deg " + String::FromFloat(m_handRadius * 100.0f, 1) + " cm"
            + (m_hasBottom ? "" : ", no bottom");
    }
}
