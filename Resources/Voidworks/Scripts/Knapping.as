/// Скалывание камня: заготовка - выпуклый многогранник (ConvexMesh) перед камерой, каждый удар отсекает от нее плоскостью скол.
///
/// Вход - предмет с knappable в Items.json (PlayerInventory::Use), нужен камень-отбойник. Мышь ведет прицел по заготовке,
/// с зажатой правой кнопкой - вращает ее, левая - замах, отпускание - удар. E или Escape - закончить.
///
/// Предмет тратится с первым сколом. Отлетевшее, похожее на вещь (KnapShapes.as), сразу попадает в рюкзак, похожее
/// на вещь в руках - по окончании; обломок пропадает. Форму считает игрок, сервер получает готовую вещь и ее качество.
///
/// Скол отходит от грани под прицелом, отбойник бьет по ближайшему к прицелу ребру со стороны соседней грани:
///  - расстояние от прицела до ребра - длина скола, замах - толщина;
///  - чем тупее ребро, тем сильнее нужен удар (GetNeededPower), слабый не откалывает ничего;
///  - сильный удар по тонкой заготовке ломает ее пополам.
/// В руках всегда остается большая часть.
///
/// Что отойдет, видно до удара: Predict примеряет удар на форме заготовки и возвращает ее обратно. С замахом показан скол
/// от удара этой силы, без замаха перебираются силы по одной за кадр (ScanEdge): зеленое ребро - от него можно отколоть вещь,
/// ради которой бьют (KnapShapes::GetTarget), или закончить вещь в руках; голубое - работа выйдет отличной (Items::GetGrade).
///
/// Консоль: knap [end | aim <x> <y> | turn <x> <y> | strike <сила 0..1> | reset <номер>], без параметров - состояние; начатое
/// консолью ничего не тратит и не дает.

namespace Knapping
{
    /// Выставляет Knapping каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    KnappingView@ local;

    const int CORTEX = 0;
    const int FRESH = 1;

    /// что отойдет от удара (KnappingView::Predict)
    const int NOTHING = 0;
    const int LUMP = 1;
    const int FLAKE = 2;
    /// отойдет цель (KnapShapes::GetTarget)
    const int TARGET = 3;
    const int SNAP = 4;
    /// в руках останется готовая вещь (KnapShapes::GetHandsTarget); готовая останется вещью; перестанет ею быть
    const int HANDS = 5;
    const int KEEP = 6;
    const int RUIN = 7;

    /// материалы линий и ребра: обычный, удача, отличная работа (Items::GetGrade), неудача
    const int MARK_GOOD = 0;
    const int MARK_TARGET = 1;
    const int MARK_BEST = 2;
    const int MARK_BAD = 3;

    String GetMarkName(int mark)
    {
        if (mark == MARK_TARGET)
            return "EdgeTarget";
        if (mark == MARK_BEST)
            return "EdgeBest";
        return mark == MARK_BAD ? "EdgeBad" : "EdgeGood";
    }

    bool IsSuccess(int prediction)
    {
        return prediction == TARGET || prediction == HANDS;
    }

    const uint SCAN_STEPS = 12;
    const uint MAX_LINES = 16;
    const float LINE_WIDTH = 0.0009f;

    bool IsActive()
    {
        return local !is null && local.IsActive();
    }

    String GetPrompt()
    {
        return local !is null ? local.GetPrompt() : "";
    }

    /// item - что скалывается, пусто - ничего не тратить и не давать
    bool Begin(const String&in item)
    {
        return local !is null && local.Begin(item);
    }
}

/// Плоскость, отсекшая от коробки часть: форма заготовки - коробка и их список
class KnapCut
{
    FVector3 normal;
    float distance = 0.0f;
    int surface = 0;
}

class KnapShape
{
    FVector3 halfSize;
    int surface = 0;
    Vector<KnapCut> cuts;

    void SetBox(const FVector3&in size, int boxSurface)
    {
        halfSize = size;
        surface = boxSurface;
        cuts.clear();
    }

    void AddCut(const FVector3&in normal, float distance, int cutSurface)
    {
        KnapCut cut;
        cut.normal = normal;
        cut.distance = distance;
        cut.surface = cutSurface;
        cuts.pushBack(cut);
    }

    void Apply(ConvexMesh@ mesh) const
    {
        mesh.SetBox(halfSize, surface);
        for (uint i = 0; i < cuts.size(); ++i)
            mesh.Cut(cuts[i].normal, cuts[i].distance, cuts[i].surface);
        mesh.Build();
    }
}

/// Отлетевшая часть: летит в осях корня и исчезает
class KnapPiece
{
    GameObject@ object;
    FVector3 position;
    FVector3 velocity;
    FVector3 axis;
    Quaternion rotation;
    /// градусы в секунду
    float spin = 0.0f;
    float age = 0.0f;
}

class KnappingView : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<GameObject> camera;

    /// Всё увеличено относительно камеры: на вид это то же самое, но отбойник не доходит до ее ближней плоскости
    float viewScale = 1.7f;
    /// заготовка относительно камеры до увеличения, м; выше середины экрана - под ней подсказка
    FVector3 blankPosition = FVector3(0.0f, 0.06f, 0.32f);
    FVector3 blankHalfSize = FVector3(0.062f, 0.044f, 0.026f);
    uint blankCuts = 20;

    /// м прицела на точку движения мыши и градусы вращения на нее же
    float aimSpeed = 0.00018f;
    float turnSpeed = 0.35f;
    float aimRadius = 0.09f;

    /// секунды полного замаха
    float chargeTime = 1.25f;
    /// пока удар удачен, замах во столько раз медленнее: момент можно успеть поймать
    float targetSlowdown = 3.0f;
    /// секунды похвалы
    float rewardTime = 2.5f;
    /// слабее - отбойник только касается
    float tapPower = 0.12f;

    /// толщина скола у ребра при слабом и при полном ударе, м
    float thicknessMin = 0.0015f;
    float thicknessMax = 0.026f;
    /// короче скол не бывает: отношение длины к толщине
    float lengthMin = 2.0f;
    /// предельная длина скола при полном ударе, м; слабый удар обрывает скол раньше
    float lengthMax = 0.11f;
    /// на сколько скол скошен к ближнему концу ребра
    float sideTilt = 0.55f;

    /// угол ребра (градусы), до которого хватает любого удара, и угол, который не взять и полным
    float sharpAngle = 85.0f;
    float bluntAngle = 168.0f;

    /// заготовка тоньше power * snapThickness ломается от удара сильнее snapPower
    float snapThickness = 0.022f;
    float snapPower = 0.6f;

    float pieceGravity = 5.0f;
    float pieceLife = 1.4f;

    private bool m_isActive = false;
    private GameObject@ m_root;
    /// вращается вокруг центра объема заготовки
    private GameObject@ m_pivot;
    private GameObject@ m_blank;
    private ConvexMesh@ m_mesh;
    private GameObject@ m_hammer;
    /// от середины отбойника до его конца
    private float m_hammerOffset = 0.0f;
    private GameObject@ m_edgeMark;
    private ProceduralMesh@ m_edgeMarkMesh;
    private GameObject@ m_aimMark;
    /// линия, по которой отойдет скол: отрезки от m_outline[i * 2] до m_outline[i * 2 + 1] в осях заготовки
    private Vector<GameObject@> m_lines;
    private Vector<ProceduralMesh@> m_lineMeshes;
    private uint m_shownLines = 0;
    private Vector<FVector3> m_outline;
    private FVector3 m_outlineNormal;
    private Vector<KnapPiece@> m_pieces;

    /// что скалывается, пусто - начато консолью
    private String m_item;
    /// первый скол снят, предмет потрачен
    private bool m_isSpent = false;
    /// на что похоже то, что в руках: номер в KnapShapes, -1 - обломок
    private KnapMeasure m_measure;
    private int m_shapeIndex = -1;

    private KnapShape m_shape;
    /// 0 - следующая заготовка случайная; нетронутая остается той же
    private uint m_seed = 0;
    private Quaternion m_rotation;
    private FVector3 m_center;
    private FVector2 m_aim;

    /// под прицелом: точки и направления в осях заготовки
    private bool m_hasTarget = false;
    private FVector3 m_hit;
    private FVector3 m_edgePoint;
    private FVector3 m_edgeDirection;
    /// -1..1: где на ребре точка удара
    private float m_edgeShare = 0.0f;
    private float m_edgeLength = 0.0f;
    private FVector3 m_faceNormal;
    private FVector3 m_platformNormal;
    private float m_edgeAngle = 0.0f;
    /// Knapping::MARK_GOOD...
    private int m_edgeMaterial = Knapping::MARK_GOOD;
    private int m_lineMaterial = Knapping::MARK_GOOD;

    /// похвала за отлетевшую вещь: сколько секунд ещё видна и за какое качество
    private float m_rewardTime = 0.0f;
    private ItemData m_rewardData;

    /// что отойдет от удара силой m_charge и чего не хватает до цели (KnapShapes::GetLack)
    private int m_predicted = Knapping::NOTHING;
    private String m_predictedLack;
    /// вещь, о которой предсказание: номер в KnapShapes, ее качество, % и Items::GetGrade
    private int m_predictedShape = -1;
    private int m_predictedSharpness = 100;
    private int m_predictedToughness = 100;
    private int m_predictedGrade = 0;
    /// силой m_scanPower от ребра под прицелом выходит удача (Knapping::IsSuccess); m_scanLeft - сколько сил ещё не проверено в этой точке
    private bool m_isTargetEdge = false;
    private float m_scanPower = 0.0f;
    private uint m_scanStep = 0;
    private uint m_scanLeft = 0;
    private FVector3 m_scanHit;
    /// состояние, из которого собран m_prompt: склейка строк аллоцирует; -1 - собрать заново
    private int m_promptState = -1;
    private String m_promptLack;

    private float m_charge = 0.0f;
    private bool m_isCharging = false;
    /// 0..1 - ход отбойника к заготовке после отпускания, меньше нуля - удара нет
    private float m_swing = -1.0f;
    private float m_swingPower = 0.0f;
    private float m_recoil = 0.0f;
    private FVector3 m_recoilDirection;

    private String m_prompt;
    private String m_result;
    private uint m_strikes = 0;

    void Awake()
    {
        /// хендлы на объекты после перезагрузки скриптов null: продолжить не с чем, прежний вид убирается
        if (m_isActive && camera.get() !is null)
            camera.get().GetOrCreateChild("Knapping").Destroy();
        m_isActive = false;
        m_prompt = "";
        m_pieces.clear();
        ConsoleCommands::Register("knap", "knap [end | aim <x> <y> | turn <x> <y> | strike <0..1> | reset <seed>]", "stone knapping without spending items", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
        if (Knapping::local is this)
            @Knapping::local = null;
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

        GameObject@ stale = cameraObject.GetOrCreateChild("Knapping");
        stale.Destroy();

        @m_root = cameraObject.CreateChild("Knapping");
        m_root.GetTransform().SetTranslation(FVector3::Zero());
        m_root.GetTransform().SetScale(FVector3(viewScale, viewScale, viewScale));
        @m_pivot = m_root.CreateChild("Pivot");
        m_pivot.GetTransform().SetTranslation(blankPosition);
        @m_blank = CreateConvex(m_pivot, "Blank", "Voidworks/Materials/Knapping/Flint.mat");
        m_blank.GetComponent(@m_mesh);

        @m_hammer = CreateConvex(m_root, "Hammer", "Voidworks/Materials/Knapping/Hammer.mat");
        BuildHammer();

        m_edgeMaterial = Knapping::MARK_GOOD;
        m_lineMaterial = Knapping::MARK_GOOD;
        m_rewardTime = 0.0f;
        @m_edgeMark = CreateLine("Edge", @m_edgeMarkMesh);
        ProceduralMesh@ aimMesh;
        @m_aimMark = CreateLine("Aim", @aimMesh);
        m_aimMark.GetTransform().SetScale(FVector3(0.0022f, 0.0022f, 0.0022f));
        m_lines.clear();
        m_lineMeshes.clear();
        for (uint i = 0; i < Knapping::MAX_LINES; ++i) {
            ProceduralMesh@ lineMesh;
            m_lines.pushBack(CreateLine("Line " + i, @lineMesh));
            m_lineMeshes.pushBack(lineMesh);
            m_lines[i].SetEnabled(false);
        }
        m_shownLines = 0;

        m_isActive = true;
        m_item = item;
        m_isSpent = false;
        m_promptState = -1;
        m_predicted = Knapping::NOTHING;
        m_aim = FVector2(0.0f, 0.0f);
        m_charge = 0.0f;
        m_isCharging = false;
        m_swing = -1.0f;
        m_recoil = 0.0f;
        m_strikes = 0;
        m_result = "";
        m_rotation = Quaternion::FromEuler(FVector3(-18.0f, 25.0f, 0.0f));
        Reset(m_seed != 0 ? m_seed : uint(Random::Instance().Int32Range(1, 1000)));
        RefreshPrompt();
        return true;
    }

    /// Вещь в руках - в рюкзак, обломок пропадает
    private void Finish()
    {
        if (m_isSpent && m_shapeIndex >= 0)
            Give(m_mesh, m_measure, m_shapeIndex);
        End();
    }

    private void Give(const ConvexMesh@ mesh, const KnapMeasure&in measure, int shapeIndex)
    {
        if (m_item.empty() || PlayerItems::local is null)
            return;

        const KnapShapeDefinition@ shape = KnapShapes::Get(shapeIndex);
        ItemData data = KnapShapes::GetQuality(measure, shapeIndex);
        if (!shape.form.empty())
            data.SetText(ItemKeys::FORM, KnapForms::Write(mesh, shape.form == "edge"));
        PlayerItems::local.SendHandwork(shape.item, data);

        const int grade = shape.form.empty() ? 0 : Items::GetGrade(data);
        if (grade > 0) {
            m_rewardTime = rewardTime;
            m_rewardData = data;
            m_promptState = -1;
        }
        if (grade > 1) {
            Loot::AddText(Localization::Get("knapping.praise", "item", Items::GetNameLink(shape.item)));
            Sounds::Play("recall", 0.6f);
        }
    }

    void End()
    {
        m_isActive = false;
        m_prompt = "";
        if (m_isSpent)
            m_seed = 0;

        if (m_root !is null)
            m_root.Destroy();

        m_pieces.clear();
        @m_root = null;
        @m_pivot = null;
        @m_blank = null;
        @m_mesh = null;
        @m_hammer = null;
        @m_edgeMark = null;
        @m_edgeMarkMesh = null;
        @m_aimMark = null;
        m_lines.clear();
        m_lineMeshes.clear();
        m_shownLines = 0;
    }

    void Update(float dt)
    {
        @Knapping::local = this;

        if (!m_isActive)
            return;

        if (!Session::IsInGame() || Vitals::IsIncapacitated() || m_mesh is null || Menu::IsOpen()) {
            End();
            return;
        }

        UpdatePieces(dt);
        m_rewardTime = Math::Max(m_rewardTime - dt, 0.0f);

        Input@ input = Input::Instance();
        if (!input.IsKeyboardCaptured()) {
            if (input.GetKeyDown(KeyCode::E) || input.GetKeyDown(KeyCode::Escape)) {
                Finish();
                return;
            }
            UpdateInput(input, dt);
        }

        UpdateSwing(dt);
        /// первый скол не на что снять: предмета уже нет
        if (!m_isActive)
            return;

        if (m_swing < 0.0f) {
            UpdateTarget();
            UpdatePrediction();
        }
        UpdateView(dt);
        RefreshPrompt();
    }

    /// ------------------------------------------ заготовка ------------------------------------------

    private GameObject@ CreateConvex(GameObject@ parent, const String&in name, const String&in material)
    {
        GameObject@ object = parent.CreateChild(name);
        object.GetTransform().SetTranslation(FVector3::Zero());
        KnapForms::CreateMesh(object, material);
        return object;
    }

    /// Светящийся куб со стороной 1 на заготовке: размер и направление - его трансформом (PlaceLine)
    private GameObject@ CreateLine(const String&in name, ProceduralMesh@&out mesh)
    {
        GameObject@ object = CreateConvex(m_blank, name, "Voidworks/Materials/Knapping/EdgeGood.mat");
        object.GetComponent(@mesh);
        mesh.castShadows = false;

        ConvexMesh@ box;
        object.GetComponent(@box);
        box.SetBox(FVector3(0.5f, 0.5f, 0.5f), 0);
        box.Build();
        return object;
    }

    private void PlaceLine(GameObject@ line, const FVector3&in start, const FVector3&in end, const FVector3&in up) const
    {
        const FVector3 along = end - start;
        const float length = along.Length();
        if (length < 0.00001f)
            return;

        Transform@ transform = line.GetTransform();
        transform.SetTranslation((start + end) * 0.5f);
        transform.SetQuaternion(Quaternion::LookRotation(along / length, up));
        transform.SetScale(FVector3(Knapping::LINE_WIDTH, Knapping::LINE_WIDTH, length));
    }

    private FVector3 GetRandomDirection() const
    {
        Random@ random = Random::Instance();
        const float y = random.Float(-1.0f, 1.0f);
        const float angle = random.Float(0.0f, 6.2831853f);
        const float radius = Math::Sqrt(Math::Max(1.0f - y * y, 0.0f));
        return FVector3(radius * Math::Cos(angle), y, radius * Math::Sin(angle));
    }

    /// Доля 0..1, одна и та же для номера и заготовки
    private float GetShare(uint seed, uint index) const
    {
        const float value = Math::Abs(Math::Sin(float(seed % 1000) * 12.9898f + float(index) * 78.233f)) * 43758.545f;
        return value - float(int(value));
    }

    void Reset(uint seed)
    {
        m_seed = seed;
        m_shape.SetBox(blankHalfSize, Knapping::CORTEX);

        for (uint i = 0; i < blankCuts; ++i) {
            FVector3 direction = KnapShapes::GetDirection(i, blankCuts, GetShare(seed, 900) * 6.2831853f);
            direction = (direction + FVector3(GetShare(seed, i * 4) - 0.5f, GetShare(seed, i * 4 + 1) - 0.5f, GetShare(seed, i * 4 + 2) - 0.5f) * 0.5f).Normalized();
            m_shape.AddCut(direction, GetEllipsoidHeight(blankHalfSize, direction) * Math::Lerp(0.8f, 1.0f, GetShare(seed, i * 4 + 3)), Knapping::CORTEX);
        }

        m_shape.Apply(m_mesh);
        m_center = m_mesh.GetCenter();
        Recognize();
    }

    private void Recognize()
    {
        m_measure = KnapShapes::Measure(m_mesh);
        m_shapeIndex = KnapShapes::Find(m_measure, false);
        m_isTargetEdge = false;
        m_scanLeft = Knapping::SCAN_STEPS;
        m_outline.clear();
    }

    private float GetEllipsoidHeight(const FVector3&in halfSize, const FVector3&in direction) const
    {
        return (halfSize * direction).Length();
    }

    private void BuildHammer()
    {
        const FVector3 halfSize = FVector3(0.018f, 0.029f, 0.02f);
        KnapShape shape;
        shape.SetBox(halfSize, 0);
        for (uint i = 0; i < 44; ++i) {
            const FVector3 direction = KnapShapes::GetDirection(i, 44, 0.0f);
            shape.AddCut(direction, GetEllipsoidHeight(halfSize, direction), 0);
        }

        ConvexMesh@ mesh;
        m_hammer.GetComponent(@mesh);
        mesh.surfacesCount = 1;
        mesh.concavity = 0.0f;
        shape.Apply(mesh);
        /// середина камня - на его длину выше точки удара
        m_hammerOffset = halfSize.y;
    }

    /// ------------------------------------------ ввод ------------------------------------------

    private void UpdateInput(Input@ input, float dt)
    {
        const FVector2 drag = input.GetMouseDrag();
        if (input.GetMouse(MouseCode::MouseRight) && !m_isCharging)
            Turn(drag.x * turnSpeed, drag.y * turnSpeed);
        else if (m_swing < 0.0f)
            MoveAim(drag.x * aimSpeed, -drag.y * aimSpeed);

        if (m_swing >= 0.0f)
            return;

        if (input.GetMouseDown(MouseCode::MouseLeft)) {
            m_isCharging = true;
            m_charge = 0.0f;
        }

        if (!m_isCharging)
            return;

        /// сила удара - та, для которой скол показан в прошлом кадре
        if (!input.GetMouse(MouseCode::MouseLeft)) {
            m_isCharging = false;
            Swing(m_charge);
            return;
        }
        m_charge = Math::Min(m_charge + dt / (Knapping::IsSuccess(m_predicted) ? chargeTime * targetSlowdown : chargeTime), 1.0f);
    }

    private void MoveAim(float x, float y)
    {
        m_aim.x += x;
        m_aim.y += y;
        const float length = Math::Sqrt(m_aim.x * m_aim.x + m_aim.y * m_aim.y);
        if (length > aimRadius) {
            m_aim.x *= aimRadius / length;
            m_aim.y *= aimRadius / length;
        }
    }

    private void Turn(float yaw, float pitch)
    {
        const Quaternion turn = Quaternion::AngleAxis(-yaw, FVector3(0.0f, 1.0f, 0.0f)) * Quaternion::AngleAxis(-pitch, FVector3(1.0f, 0.0f, 0.0f));
        m_rotation = (turn * m_rotation).Normalized();
    }

    private void Swing(float power)
    {
        if (!m_hasTarget) {
            m_charge = 0.0f;
            return;
        }

        m_swing = 0.0f;
        m_swingPower = power;
    }

    /// ------------------------------------------ прицел ------------------------------------------

    /// Точка корня в осях заготовки
    private FVector3 ToBlank(const FVector3&in point) const
    {
        return m_rotation.Inverse() * (point - blankPosition) + m_center;
    }

    private FVector3 FromBlank(const FVector3&in point) const
    {
        return blankPosition + m_rotation * (point - m_center);
    }

    private void UpdateTarget()
    {
        m_hasTarget = false;

        const FVector3 origin = ToBlank(FVector3::Zero());
        const FVector3 direction = (ToBlank(blankPosition + FVector3(m_aim.x, m_aim.y, 0.0f)) - origin).Normalized();
        const int face = m_mesh.Raycast(origin, direction);
        if (face < 0)
            return;

        m_faceNormal = m_mesh.GetFaceNormal(face);
        m_hit = origin + direction * ((m_mesh.GetFaceDistance(face) - m_faceNormal.Dot(origin)) / m_faceNormal.Dot(direction));

        const int edge = m_mesh.FindNearestEdge(face, m_hit);
        const int platform = edge < 0 ? -1 : m_mesh.GetNeighbour(face, edge);
        if (platform < 0)
            return;

        m_platformNormal = m_mesh.GetFaceNormal(platform);
        const FVector3 start = m_mesh.GetEdgeStart(face, edge);
        const FVector3 along = m_mesh.GetEdgeEnd(face, edge) - start;
        m_edgeLength = along.Length();
        if (m_edgeLength < 0.0001f)
            return;

        m_edgeDirection = along / m_edgeLength;
        const float share = Math::Clamp((m_hit - start).Dot(m_edgeDirection) / m_edgeLength, 0.0f, 1.0f);
        m_edgePoint = start + along * share;
        m_edgeShare = share * 2.0f - 1.0f;
        m_edgeAngle = 180.0f - Math::ToDeg(Math::Acos(Math::Clamp(m_faceNormal.Dot(m_platformNormal), -1.0f, 1.0f)));
        m_hasTarget = true;
    }

    /// Сила, с которой от ребра под прицелом что-то отколется; больше 1 - не отколоть
    private float GetNeededPower() const
    {
        return Math::Max((m_edgeAngle - sharpAngle) / (bluntAngle - sharpAngle), tapPower);
    }

    /// ------------------------------------------ удар ------------------------------------------

    private void UpdateSwing(float dt)
    {
        if (m_swing < 0.0f)
            return;

        m_swing += dt / 0.07f;
        if (m_swing < 1.0f)
            return;

        m_swing = -1.0f;
        m_charge = 0.0f;
        Strike(m_swingPower);
    }

    private void Strike(float power)
    {
        ++m_strikes;
        m_recoil = power;
        m_recoilDirection = m_rotation * -m_platformNormal;

        if (power < GetNeededPower()) {
            SetResult(power < tapPower ? "tap" : (GetNeededPower() > 1.0f ? "blunt" : "weak"));
            Sounds::PlayNext("knap_dull", Math::Lerp(0.25f, 0.7f, power));
            return;
        }

        FVector3 normal;
        float distance = 0.0f;
        const bool isSnap = GetStrikePlane(power, normal, distance);
        Split(normal, distance, power, isSnap ? "snap" : "flake");
    }

    /// Плоскость, по которой удар такой силы расколет заготовку. true - сломает ее пополам, а не снимет скол
    private bool GetStrikePlane(float power, FVector3&out normal, float&out distance) const
    {
        if (power <= snapPower || m_measure.thickness * 0.01f >= power * snapThickness) {
            GetFlakePlane(power, normal, distance);
            return false;
        }

        normal = KnapShapes::GetLongAxis(m_mesh, KnapShapes::GetThinAxis(m_mesh));
        distance = normal.Dot(m_center + (m_edgePoint - m_center) * 0.35f);
        return true;
    }

    /// Что отойдет от удара силой power по ребру под прицелом (Knapping::NOTHING...); линия скола - в m_outline
    private int Predict(float power)
    {
        m_outline.clear();
        m_predictedLack = "";
        if (power < GetNeededPower())
            return Knapping::NOTHING;

        FVector3 normal;
        float distance = 0.0f;
        const bool isSnap = GetStrikePlane(power, normal, distance);

        /// без Build пробный скол не виден; отходит меньшая часть, как в Split
        const float volume = m_mesh.GetVolume();
        m_mesh.Save();
        bool isCut = m_mesh.Cut(-normal, -distance, Knapping::FRESH);
        if (isCut && m_mesh.GetVolume() > volume * 0.5f) {
            m_mesh.Restore();
            normal = -normal;
            distance = -distance;
            isCut = m_mesh.Cut(-normal, -distance, Knapping::FRESH);
        }
        if (!isCut) {
            m_mesh.Restore();
            return Knapping::NOTHING;
        }

        /// срез - последняя грань
        const int cap = m_mesh.GetFacesCount() - 1;
        m_outlineNormal = normal;
        for (int edge = 0; edge < m_mesh.GetEdgesCount(cap); ++edge) {
            m_outline.pushBack(m_mesh.GetEdgeStart(cap, edge));
            m_outline.pushBack(m_mesh.GetEdgeEnd(cap, edge));
        }

        const KnapMeasure piece = KnapShapes::Measure(m_mesh);
        m_mesh.Restore();
        if (isSnap)
            return Knapping::SNAP;

        m_mesh.Cut(normal, distance, Knapping::FRESH);
        const KnapMeasure rest = KnapShapes::Measure(m_mesh);
        m_mesh.Restore();
        return Judge(piece, rest);
    }

    /// Готовая вещь в руках важнее отходящей: удар, который ее испортит, не удача, даже если отойдет цель
    private int Judge(const KnapMeasure&in piece, const KnapMeasure&in rest)
    {
        const int pieceShape = KnapShapes::Find(piece, true);
        const int restShape = KnapShapes::Find(rest, false);
        const bool isReady = m_isSpent && m_shapeIndex >= 0;

        if (isReady && restShape != m_shapeIndex) {
            m_predictedShape = m_shapeIndex;
            return Knapping::RUIN;
        }
        if (pieceShape >= 0 && pieceShape == KnapShapes::GetTarget()) {
            SetPredictedThing(piece, pieceShape);
            return Knapping::TARGET;
        }
        if (isReady || (restShape >= 0 && restShape == KnapShapes::GetHandsTarget())) {
            SetPredictedThing(rest, restShape);
            return isReady ? Knapping::KEEP : Knapping::HANDS;
        }

        m_predictedLack = KnapShapes::GetLack(piece, KnapShapes::GetTarget());
        return pieceShape < 0 ? Knapping::LUMP : Knapping::FLAKE;
    }

    private void SetPredictedThing(const KnapMeasure&in measure, int shape)
    {
        const ItemData data = KnapShapes::GetQuality(measure, shape);
        m_predictedShape = shape;
        m_predictedSharpness = int(data.GetInteger(ItemKeys::SHARPNESS, 100));
        m_predictedToughness = int(data.GetInteger(ItemKeys::TOUGHNESS, 100));
        m_predictedGrade = Items::GetGrade(data);
    }

    private void UpdatePrediction()
    {
        if (!m_hasTarget) {
            m_predicted = Knapping::NOTHING;
            m_isTargetEdge = false;
            m_outline.clear();
        }
        else if (m_isCharging) {
            m_predicted = Predict(m_charge);
            /// линия ребра без замаха строится заново
            m_scanLeft = Knapping::SCAN_STEPS;
        }
        else
            ScanEdge();
    }

    /// Найденная сила проверяется и дальше, пока прицел движется: ребро остается зеленым без мигания
    private void ScanEdge()
    {
        if ((m_hit - m_scanHit).Length() > 0.0002f) {
            m_scanHit = m_hit;
            m_scanLeft = Knapping::SCAN_STEPS;
        }
        if (m_scanLeft == 0)
            return;

        const float needed = GetNeededPower();
        if (needed > 1.0f) {
            m_isTargetEdge = false;
            m_scanLeft = 0;
            m_outline.clear();
            return;
        }

        if (!m_isTargetEdge)
            m_scanStep = (m_scanStep + 1) % Knapping::SCAN_STEPS;
        m_scanPower = Math::Lerp(needed, 1.0f, (float(m_scanStep) + 0.5f) / float(Knapping::SCAN_STEPS));
        m_isTargetEdge = Knapping::IsSuccess(Predict(m_scanPower));
        m_scanLeft = m_isTargetEdge ? 0 : m_scanLeft - 1;
        if (!m_isTargetEdge)
            m_outline.clear();
    }

    /// Плоскость проходит через две прямые, параллельные ребру: на площадке в thickness от него и на грани в length.
    /// Наклон вдоль ребра уводит ее глубже у ближнего конца: скол снимает угол, а не кромку целиком
    private void GetFlakePlane(float power, FVector3&out normal, float&out distance) const
    {
        const float thickness = Math::Lerp(thicknessMin, thicknessMax, power * power);
        const float aimed = (m_hit - m_edgePoint).Length();
        const float length = Math::Max(Math::Min(aimed, lengthMax * power), thickness * lengthMin);

        const FVector3 onPlatform = m_edgePoint + GetInward(m_platformNormal, m_faceNormal) * thickness;
        const FVector3 onFace = m_edgePoint + GetInward(m_faceNormal, m_platformNormal) * length;

        normal = m_edgeDirection.Cross(onFace - onPlatform).Normalized();
        if (normal.Dot(m_edgePoint - onPlatform) < 0.0f)
            normal = -normal;

        normal = (normal + m_edgeDirection * (m_edgeShare * sideTilt)).Normalized();
        distance = normal.Dot(onPlatform);
    }

    /// Направление в грани normal от ее общего ребра с гранью other
    private FVector3 GetInward(const FVector3&in normal, const FVector3&in other) const
    {
        return (normal * normal.Dot(other) - other).Normalized();
    }

    private void Split(FVector3 normal, float distance, float power, const String&in result)
    {
        const float before = m_mesh.GetVolume();
        KnapShape piece = m_shape;

        if (!m_mesh.Cut(normal, distance, Knapping::FRESH)) {
            SetResult("weak");
            Sounds::PlayNext("knap_dull", 0.5f);
            return;
        }

        if (m_mesh.GetVolume() < before * 0.5f) {
            normal = -normal;
            distance = -distance;
        }

        if (!m_isSpent && !m_item.empty() && (PlayerItems::local is null || !PlayerItems::local.SpendOnHandwork(m_item))) {
            End();
            return;
        }
        m_isSpent = true;

        m_shape.AddCut(normal, distance, Knapping::FRESH);
        piece.AddCut(-normal, -distance, Knapping::FRESH);

        m_shape.Apply(m_mesh);
        Recognize();

        SpawnPiece(piece, normal, power);
        SpawnChips(normal, power);

        SetResult(result);
        if (result == "snap")
            Sounds::PlayNext("knock", 0.8f);
        Sounds::PlayNext("knap", Math::Lerp(0.45f, 1.0f, power));
    }

    private void SetResult(const String&in result)
    {
        m_result = result;
        m_promptState = -1;
    }

    /// Окончание ключа knapping.<...>, о чем сейчас говорит подсказка
    private String GetPromptState() const
    {
        if (m_isCharging || m_swing >= 0.0f) {
            if (Knapping::IsSuccess(m_predicted))
                return "will_target";
            if (m_predicted == Knapping::KEEP)
                return "will_keep";
            if (m_predicted == Knapping::RUIN)
                return "will_ruin";
            if (m_predicted == Knapping::SNAP)
                return "will_snap";
            if (m_predicted == Knapping::NOTHING)
                return GetNeededPower() > 1.0f ? "blunt" : "will_nothing";
            return m_predicted == Knapping::FLAKE ? "will_flake" : "will_lump";
        }

        if (m_rewardTime > 0.0f)
            return "got";
        if (m_isSpent && m_shapeIndex >= 0)
            return "looks_like";
        if (m_isTargetEdge)
            return m_predictedShape == KnapShapes::GetTarget() ? "target_edge" : "hands_edge";
        if (!m_result.empty() && !(m_result == "flake"))
            return m_result;
        if (!m_isSpent)
            return "start";

        /// до головки ещё далеко: говорить о ней рано
        const String lack = KnapShapes::GetLack(m_measure, KnapShapes::GetHandsTarget());
        return lack == "thinner" && m_measure.thickness > KnapShapes::Get(KnapShapes::GetHandsTarget()).thickness.y * 1.2f ? "early" : "needs_" + lack;
    }

    private void RefreshPrompt()
    {
        const int state = (m_isCharging || m_swing >= 0.0f ? 1 : 0) + (GetNeededPower() > 1.0f ? 2 : 0) + (m_isTargetEdge ? 4 : 0) + m_predicted * 8
            + (m_rewardTime > 0.0f ? 64 : 0) + (m_predictedShape + 1) * 128 + m_predictedSharpness * 2048 + m_predictedToughness * 2048 * 256;
        if (state == m_promptState && m_predictedLack == m_promptLack)
            return;
        m_promptState = state;
        m_promptLack = m_predictedLack;

        const String name = GetPromptState();
        const KnapShapeDefinition@ shape = m_isSpent ? KnapShapes::Get(m_shapeIndex) : null;

        String text;
        if (name == "got")
            text = DescribeThing(name, null, m_rewardData);
        else if (name == "looks_like")
            text = DescribeThing(name, shape, KnapShapes::GetQuality(m_measure, m_shapeIndex));
        else if (name == "will_target" || name == "will_keep") {
            ItemData data;
            data.SetInteger(ItemKeys::SHARPNESS, m_predictedSharpness);
            data.SetInteger(ItemKeys::TOUGHNESS, m_predictedToughness);
            text = DescribeThing(name, KnapShapes::Get(m_predictedShape), data);
        }
        else if (name == "needs_thinner")
            text = Localization::Get("knapping." + name, "value", String::FromFloat(m_measure.thickness, 1), "limit",
                String::FromFloat(KnapShapes::Get(KnapShapes::GetHandsTarget()).thickness.y, 1));
        else {
            const KnapShapeDefinition@ shown = KnapShapes::Get(m_predictedShape);
            text = Localization::Get("knapping." + name, "item", shown is null ? "" : Items::GetNameLink(shown.item), "lack", m_predictedLack);
        }

        m_prompt = text + "\n" + Localization::Get("knapping.controls", "finish", shape !is null ? "take" : (m_isSpent ? "drop" : "leave"));
    }

    /// Текст knapping.<name> о вещи shape и ее качество
    private String DescribeThing(const String&in name, const KnapShapeDefinition@ shape, const ItemData&in data) const
    {
        const String grade = "" + Items::GetGrade(data);
        return Localization::Get("knapping." + name, "item", shape is null ? "" : Items::GetNameLink(shape.item), "grade", grade) + " "
            + Localization::Get("knapping.quality", "sharpness", "" + data.GetInteger(ItemKeys::SHARPNESS, 100), "toughness",
                "" + data.GetInteger(ItemKeys::TOUGHNESS, 100), "grade", grade);
    }

    /// ------------------------------------------ отлетевшее ------------------------------------------

    private void SpawnPiece(const KnapShape&in shape, const FVector3&in normal, float power)
    {
        KnapPiece@ piece = KnapPiece();
        @piece.object = CreateConvex(m_root, "Flake", "Voidworks/Materials/Knapping/Flint.mat");

        ConvexMesh@ mesh;
        piece.object.GetComponent(@mesh);
        shape.Apply(mesh);

        const KnapMeasure measure = KnapShapes::Measure(mesh);
        const int shapeIndex = KnapShapes::Find(measure, true);
        if (shapeIndex >= 0)
            Give(mesh, measure, shapeIndex);

        piece.position = FromBlank(FVector3::Zero());
        piece.rotation = m_rotation;
        piece.velocity = m_rotation * normal * (0.16f + 0.25f * power) + FVector3(0.0f, 0.1f, 0.0f);
        piece.axis = m_rotation * m_edgeDirection;
        piece.spin = 120.0f + 200.0f * power;
        AddPiece(piece);
    }

    private void SpawnChips(const FVector3&in normal, float power)
    {
        Random@ random = Random::Instance();
        const uint count = 3 + uint(power * 5.0f);
        for (uint i = 0; i < count; ++i) {
            KnapPiece@ piece = KnapPiece();
            @piece.object = CreateConvex(m_root, "Chip", "Voidworks/Materials/Knapping/Flint.mat");

            const float size = random.Float(0.0007f, 0.0022f);
            KnapShape shape;
            shape.SetBox(FVector3(size, size * 0.4f, size * random.Float(0.5f, 1.0f)), Knapping::FRESH);
            shape.AddCut(GetRandomDirection(), size * 0.35f, Knapping::FRESH);
            shape.AddCut(GetRandomDirection(), size * 0.4f, Knapping::FRESH);

            ConvexMesh@ mesh;
            piece.object.GetComponent(@mesh);
            shape.Apply(mesh);

            piece.position = FromBlank(m_edgePoint);
            piece.rotation = Quaternion::Identity();
            piece.velocity = (m_rotation * normal + GetRandomDirection() * 0.8f) * random.Float(0.25f, 0.7f);
            piece.axis = GetRandomDirection();
            piece.spin = random.Float(300.0f, 900.0f);
            AddPiece(piece);
        }
    }

    private void AddPiece(KnapPiece@ piece)
    {
        Transform@ transform = piece.object.GetTransform();
        transform.SetTranslation(piece.position);
        transform.SetQuaternion(piece.rotation);
        m_pieces.pushBack(piece);
    }

    private void UpdatePieces(float dt)
    {
        uint i = 0;
        while (i < m_pieces.size()) {
            KnapPiece@ piece = m_pieces[i];
            piece.age += dt;
            if (piece.age > pieceLife || piece.object is null) {
                if (piece.object !is null)
                    piece.object.Destroy();
                m_pieces.erase(i);
                continue;
            }

            piece.velocity += FVector3(0.0f, -pieceGravity * dt, 0.0f);
            piece.position += piece.velocity * dt;
            piece.rotation = (Quaternion::AngleAxis(piece.spin * dt, piece.axis) * piece.rotation).Normalized();

            Transform@ transform = piece.object.GetTransform();
            transform.SetTranslation(piece.position);
            transform.SetQuaternion(piece.rotation);
            ++i;
        }
    }

    /// ------------------------------------------ вид ------------------------------------------

    private void UpdateView(float dt)
    {
        /// центр объема после скола сдвинулся: заготовка доезжает, а не прыгает
        m_center = m_center.Lerp(m_mesh.GetCenter(), Math::Min(dt * 8.0f, 1.0f));
        m_recoil = Math::Max(m_recoil - dt * 7.0f, 0.0f);

        Transform@ pivot = m_pivot.GetTransform();
        pivot.SetTranslation(blankPosition + m_recoilDirection * (m_recoil * 0.012f));
        pivot.SetQuaternion(m_rotation);
        m_blank.GetTransform().SetTranslation(-m_center);

        UpdateMarks();
        UpdateHammer();
    }

    private void UpdateMarks()
    {
        const bool isShown = m_hasTarget && m_swing < 0.0f;
        m_edgeMark.SetEnabled(isShown);
        m_aimMark.SetEnabled(isShown);
        UpdateLines(isShown);
        if (!isShown)
            return;

        const int material = GetNeededPower() > 1.0f ? Knapping::MARK_BAD : GetLineMaterial();
        if (material != m_edgeMaterial) {
            m_edgeMaterial = material;
            m_edgeMarkMesh.SetMaterial(GetMarkMaterial(material));
        }

        const FVector3 middle = m_edgePoint - m_edgeDirection * (m_edgeShare * m_edgeLength * 0.5f);
        const FVector3 half = m_edgeDirection * (m_edgeLength * 0.5f);
        PlaceLine(m_edgeMark, middle - half, middle + half, (m_faceNormal + m_platformNormal).Normalized());
        m_aimMark.GetTransform().SetTranslation(m_hit);
    }

    private Path GetMarkMaterial(int mark) const
    {
        return Path("Voidworks/Materials/Knapping/" + Knapping::GetMarkName(mark) + ".mat");
    }

    private int GetLineMaterial() const
    {
        if (m_isCharging ? Knapping::IsSuccess(m_predicted) : m_isTargetEdge)
            return m_predictedGrade > 1 ? Knapping::MARK_BEST : Knapping::MARK_TARGET;
        return m_isCharging && (m_predicted == Knapping::SNAP || m_predicted == Knapping::RUIN) ? Knapping::MARK_BAD : Knapping::MARK_GOOD;
    }

    private void UpdateLines(bool isShown)
    {
        uint count = isShown ? m_outline.size() / 2 : 0;
        count = count < Knapping::MAX_LINES ? count : Knapping::MAX_LINES;
        while (m_shownLines < count)
            m_lines[m_shownLines++].SetEnabled(true);
        while (m_shownLines > count)
            m_lines[--m_shownLines].SetEnabled(false);
        if (count == 0)
            return;

        const int material = GetLineMaterial();
        if (material != m_lineMaterial) {
            m_lineMaterial = material;
            for (uint i = 0; i < m_lineMeshes.size(); ++i)
                m_lineMeshes[i].SetMaterial(GetMarkMaterial(material));
        }

        for (uint i = 0; i < count; ++i)
            PlaceLine(m_lines[i], m_outline[i * 2], m_outline[i * 2 + 1], m_outlineNormal);
    }

    /// Отбойник висит над точкой удара со стороны площадки, отходит с замахом и касается ребра в конце удара
    private void UpdateHammer()
    {
        m_hammer.SetEnabled(m_hasTarget);
        if (!m_hasTarget)
            return;

        /// прочь от прицела и немного к камере: отбойник не закрывает грань, от которой отходит скол, и сам не прячется за заготовкой
        FVector3 direction = m_rotation * (m_platformNormal * 0.5f - GetInward(m_faceNormal, m_platformNormal));
        direction.z = 0.0f;
        direction = direction.Normalized();
        direction.z = -0.45f;
        direction = direction.Normalized();

        const float rest = 0.018f + 0.055f * (m_swing >= 0.0f ? m_swingPower : m_charge);
        const float gap = m_swing >= 0.0f ? rest * (1.0f - Math::Clamp(m_swing, 0.0f, 1.0f)) : rest;

        Transform@ transform = m_hammer.GetTransform();
        transform.SetTranslation(FromBlank(m_edgePoint) + direction * (m_hammerOffset + gap));
        transform.SetQuaternion(Quaternion::FromToRotation(FVector3(0.0f, 1.0f, 0.0f), direction));
    }

    /// ------------------------------------------ консоль ------------------------------------------

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        Vector<String> words = arguments.SplitWords();
        const String action = words.size() > 0 ? words[0] : "";

        if (action.empty() && !m_isActive && !Begin("")) {
            output = "knapping is not available";
            return true;
        }

        if (!m_isActive) {
            output = "not knapping";
            return true;
        }

        if (action == "end") {
            End();
            output = "ended";
            return true;
        }

        const float first = words.size() > 1 ? words[1].ToFloat(0.0f) : 0.0f;
        const float second = words.size() > 2 ? words[2].ToFloat(0.0f) : 0.0f;

        if (action == "aim") {
            m_aim = FVector2(0.0f, 0.0f);
            MoveAim(first, second);
        }
        else if (action == "turn")
            Turn(first, second);
        else if (action == "reset")
            Reset(uint(Math::Max(first, 0.0f)));

        UpdateTarget();
        if (action == "strike" && m_hasTarget)
            Strike(Math::Clamp(first, 0.0f, 1.0f));

        output = m_isActive ? Describe() : "not knapping";
        return true;
    }

    private String Describe() const
    {
        String text = "volume " + String::FromFloat(m_mesh.GetVolume() * 1000000.0f, 2) + " cm3, faces " + m_mesh.GetFacesCount()
            + ", strikes " + m_strikes + ", last " + (m_result.empty() ? "none" : m_result)
            + ", shape " + (m_shapeIndex < 0 ? "none" : KnapShapes::Get(m_shapeIndex).id)
            + ", size " + String::FromFloat(m_measure.length, 1) + " x " + String::FromFloat(m_measure.width, 1) + " x "
            + String::FromFloat(m_measure.thickness, 1) + " cm, sharp " + String::FromFloat(m_measure.edge, 1) + " cm of "
            + String::FromFloat(m_measure.angle, 0) + " deg";
        if (m_isCharging && Knapping::IsSuccess(m_predicted))
            text += ", release now " + KnapShapes::Get(m_predictedShape).id;
        if (m_hasTarget)
            text += ", edge " + String::FromFloat(m_edgeAngle, 0) + " deg, needs " + String::FromFloat(GetNeededPower(), 2)
                + (m_isTargetEdge ? ", " + KnapShapes::Get(m_predictedShape).id + " at " + String::FromFloat(m_scanPower, 3) : (m_scanLeft > 0 ? ", scanning" : ", no target piece"));
        else
            text += ", no target";
        return text;
    }
}
