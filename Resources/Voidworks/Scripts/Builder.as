/// Строительство своим игроком: работает, пока в руке инструмент строителя (Items.json: tool "build").
/// ПКМ - поставить каркас выбранной детали туда, где виден силуэт; ЛКМ (держать) - вкладывать материалы в деталь под
/// прицелом; X (держать) - снимать их обратно; R - повернуть, T - наклонить, B - список деталей (BuildMenu.as),
/// Ctrl - начать новую постройку, а не продолжать соседнюю. Без инструмента E открывает двери и работающие блоки
/// (Blocks.as), R с топливом в выбранной ячейке - подбрасывает в печь.
///
/// Место детали. Прицел на постройке: ячейка или грань у точки попадания, а если она занята - соседняя в ту сторону, куда
/// прицел сдвинут от центра. Прицел мимо: самая дальняя вдоль взгляда ячейка, которая касается постройки рядом. Иначе
/// деталь начинает новую постройку на земле под прицелом, сетка повёрнута по взгляду.
/// Консоль: build <деталь> <x> <y> <z> [поворот] - готовая деталь даром в ближайшей постройке (координаты - центр
/// в единицах BuildMath::UNIT), в новой - перед игроком; build_site [вперёд] - координаты следующих build считаются
/// в новой постройке; door [open|close] - открыть, закрыть или переключить ближайшую дверь.

class Builder : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<GameObject> camera;

    float reach = 6.0f;
    /// консоль: дальше от игрока постройка не ближайшая, м
    float structureRange = 60.0f;
    float workInterval = 0.3f;
    float freeRotationStep = 15.0f;
    /// при неподвижном взгляде место и деталь под прицелом перепроверяются раз в столько секунд
    float viewInterval = 0.2f;
    float groundInterval = 0.5f;

    private uint m_selected = 0;
    private int m_tilt = 0;
    private int m_yaw = 0;
    private float m_freeYaw = 0.0f;
    private bool m_isMenuOpen = false;

    /// место детали под прицелом
    private bool m_hasSite = false;
    private bool m_isValid = false;
    /// id сообщения локализации, пусто - деталь можно ставить
    private String m_problem;
    private BuildPart m_part;
    private uint m_siteGrid = 0;
    private FVector3 m_sitePosition;
    private Quaternion m_siteRotation;
    private float m_support = 0.0f;
    private float m_viewTimer = 0.0f;

    /// последняя проверка земли под силуэтом
    private float m_groundTimer = 0.0f;
    private bool m_isGroundFound = false;
    private uint m_groundGrid = 0;
    private int m_groundX = 0;
    private int m_groundY = 0;
    private int m_groundZ = 0;
    private int m_groundRotation = 0;
    private BuildPartDefinition@ m_groundDefinition;
    /// примерка детали m_part: один объект на все проверки места
    private BuildShape@ m_probe = BuildShape();

    /// При том же взгляде, постройках и выборе место и деталь под прицелом прежние: поиск не повторяется
    private FVector3 m_lastOrigin;
    private FVector3 m_lastDirection;
    private uint m_lastStructures = 0;
    private uint m_lastInventory = 0;
    private int m_lastChoice = -1;

    private String m_prompt;
    private Vector<int> m_promptKey;
    private Vector<int> m_shownPromptKey;
    private String m_shownProblem;

    /// деталь под прицелом
    private uint m_targetGrid = 0;
    private uint m_targetPart = 0;
    private bool m_hasTarget = false;

    private float m_workTimer = 0.0f;

    private GameObject@ m_ghost;
    private Vector<GameObject@> m_ghostParts;
    private String m_ghostType;
    private int m_ghostState = -1;

    /// console build_site: постройка ещё не создана
    private bool m_isSitePending = false;
    private float m_siteForward = 5.0f;

    private LayerMask m_anyLayers;

    void Awake()
    {
        @Building::local = this;
        ConsoleCommands::Register("build", "build <part> <x> <y> <z> [rotation]", "place a finished part for free in the nearest structure", this);
        ConsoleCommands::Register("build_site", "build_site [forward]", "the next 'build' starts a new structure ahead of the player", this);
        ConsoleCommands::Register("door", "door [open|close]", "open, close or toggle the nearest door", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
        if (Building::local is this)
            @Building::local = null;
    }

    /// ------------------------------------------ для других скриптов ------------------------------------------

    bool IsActive() const
    {
        if (PlayerItems::local is null)
            return false;
        ItemDefinition@ held = PlayerItems::local.GetHeldDefinition();
        return held !is null && held.tool == "build";
    }

    bool IsMenuOpen() const
    {
        return m_isMenuOpen;
    }

    void Select(uint index)
    {
        m_isMenuOpen = false;
        if (index >= BuildParts::GetCount())
            return;

        m_selected = index;
        m_tilt = 0;
    }

    uint GetSelected() const
    {
        return m_selected;
    }

    String GetPrompt() const
    {
        return m_prompt;
    }

    /// Текст собирается заново, только когда изменилось что-то из показанного
    private void UpdatePrompt(bool isActive)
    {
        Structure@ structure = m_hasTarget ? Structures::local.Find(m_targetGrid) : null;
        const int index = structure is null ? -1 : structure.grid.FindPart(m_targetPart);

        m_promptKey.resize(0);
        m_promptKey.pushBack((isActive ? 1 : 0) + (m_isMenuOpen ? 2 : 0) + (m_hasSite ? 4 : 0) + (m_isValid ? 8 : 0));
        m_promptKey.pushBack(int(m_selected));
        m_promptKey.pushBack(int(m_support + 0.5f));
        m_promptKey.pushBack(int(PlayerItems::local.GetRevision()));
        m_promptKey.pushBack(int(Knowledge::GetTextRevision()));
        m_promptKey.pushBack(index < 0 ? -1 : int(m_targetGrid));
        m_promptKey.pushBack(index < 0 ? -1 : int(m_targetPart));
        if (index >= 0) {
            m_promptKey.pushBack(int(structure.grid.record.parts[uint(index)].installed));
            m_promptKey.pushBack(structure.grid.record.parts[uint(index)].isOpen ? 1 : 0);
            if (structure.grid.shapes[uint(index)].definition.furnace !is null) {
                m_promptKey.pushBack(GetFireTemperature());
                m_promptKey.pushBack(int(PlayerItems::local.GetSelected()));
            }
        }

        bool isChanged = m_promptKey.size() != m_shownPromptKey.size() || !(m_problem == m_shownProblem);
        for (uint i = 0; !isChanged && i < m_promptKey.size(); ++i)
            isChanged = m_promptKey[i] != m_shownPromptKey[i];
        if (!isChanged)
            return;

        m_shownPromptKey = m_promptKey;
        m_shownProblem = m_problem;
        m_prompt = BuildPrompt(isActive);
    }

    private void ClearPrompt()
    {
        if (m_shownPromptKey.size() == 0)
            return;
        m_shownPromptKey.resize(0);
        m_prompt = "";
    }

    private String BuildPrompt(bool isActive) const
    {
        if (m_isMenuOpen)
            return "";

        if (m_hasTarget) {
            const String target = DescribeTarget();
            if (!target.empty())
                return target;
        }

        BuildPartDefinition@ definition = BuildParts::Get(m_selected);
        if (!isActive || definition is null)
            return "";

        if (!m_hasSite)
            return Localization::Get(definition.GetNameId());
        if (!m_isValid) {
            const String problem = Localization::Get(m_problem, "item", Items::GetNameLink(definition.GetNextItem(0)));
            return Localization::Get("build.problem", "part", definition.GetNameLink(), "problem", problem);
        }
        return Localization::Get("build.place", "part", definition.GetNameLink(), "materials", definition.DescribeMaterials(),
            "support", "" + int(m_support + 0.5f));
    }

    private String DescribeTarget() const
    {
        Structure@ structure = Structures::local !is null ? Structures::local.Find(m_targetGrid) : null;
        const int index = structure is null ? -1 : structure.grid.FindPart(m_targetPart);
        if (index < 0)
            return "";

        const BuildPart part = structure.grid.record.parts[uint(index)];
        BuildPartDefinition@ definition = structure.grid.shapes[uint(index)].definition;
        const bool isFinished = part.installed >= definition.total;

        if (!IsActive()) {
            if (!isFinished)
                return "";
            if (definition.IsBlock())
                return DescribeBlock(definition);
            return definition.IsDoor() ? Localization::Get(part.isOpen ? "build.close" : "build.open") : "";
        }
        if (isFinished)
            return "";

        const String item = definition.GetNextItem(part.installed);
        const bool hasItem = PlayerItems::local !is null && PlayerItems::local.CountItem(item) > 0;
        return Localization::Get(hasItem ? "build.add" : "build.need", "item", Items::GetNameLink(item), "part", definition.GetNameLink(),
            "installed", "" + part.installed, "total", "" + definition.total);
    }

    /// Огонь печи под прицелом, с шагом 10 градусов
    private int GetFireTemperature() const
    {
        const BlockRecord@ record = Blocks::local !is null ? Blocks::local.GetRecord(m_targetGrid, m_targetPart) : null;
        return int((record !is null ? record.furnace.fire : Furnaces::AMBIENT) / 10.0f + 0.5f) * 10;
    }

    private String DescribeBlock(const BuildPartDefinition@ definition) const
    {
        if (definition.furnace is null)
            return Localization::Get("build.use", "part", definition.GetNameLink());

        const String fuel = PlayerItems::local !is null ? PlayerItems::local.GetSelectedFuelId() : "";
        return Localization::Get(fuel.empty() ? "build.furnace" : "build.furnace_fuel", "part", definition.GetNameLink(),
            "value", "" + GetFireTemperature(), "fuel", Items::GetNameLink(fuel));
    }

    /// Описание готового работающего блока под прицелом, null - там его нет
    private BuildPartDefinition@ FindTargetBlock() const
    {
        Structure@ structure = m_hasTarget && Structures::local !is null ? Structures::local.Find(m_targetGrid) : null;
        const int index = structure is null ? -1 : structure.grid.FindPart(m_targetPart);
        if (index < 0)
            return null;

        BuildPartDefinition@ definition = structure.grid.shapes[uint(index)].definition;
        return definition.IsBlock() && structure.grid.record.parts[uint(index)].installed >= definition.total ? definition : null;
    }

    bool FeedFurnace()
    {
        BuildPartDefinition@ definition = IsActive() ? null : FindTargetBlock();
        if (definition is null || definition.furnace is null || Blocks::local is null || PlayerItems::local.GetSelectedFuelId().empty())
            return false;

        Blocks::local.RequestFuel(m_targetGrid, m_targetPart, PlayerItems::local.GetSelected(), 1);
        return true;
    }

    /// ------------------------------------------ кадр ------------------------------------------

    void Update(float dt)
    {
        @Building::local = this;

        Input@ input = Input::Instance();
        if (Blocks::IsOpen() && !input.IsKeyboardCaptured() && input.GetKeyDown(KeyCode::E)) {
            Blocks::local.Close();
            return;
        }

        const bool isReady = Session::IsInGame() && Structures::local !is null && LocalPlayer::local !is null && LocalPlayer::local.IsSpawned()
            && !PlayerControl::IsBlocked() && !PlayerItems::IsInventoryOpen();
        const bool isActive = isReady && IsActive();

        if (!isActive)
            m_isMenuOpen = false;

        if (!isReady) {
            m_hasTarget = false;
            m_hasSite = false;
            m_lastChoice = -1;
            HideGhost();
            ClearPrompt();
            return;
        }

        if (isActive && !input.IsKeyboardCaptured()) {
            if (input.GetKeyDown(KeyCode::B) || (m_isMenuOpen && input.GetKeyDown(KeyCode::Escape)))
                m_isMenuOpen = !m_isMenuOpen;
            if (input.GetKeyDown(KeyCode::R)) {
                m_yaw = (m_yaw + 1) % 4;
                m_freeYaw += freeRotationStep;
            }
            if (input.GetKeyDown(KeyCode::T))
                ++m_tilt;
        }

        /// без инструмента нужны только двери: нет построек - нечего искать
        GameObject@ cameraObject = camera.get();
        if (cameraObject is null || m_isMenuOpen || (!isActive && Structures::local.GetCount() == 0)) {
            m_hasTarget = false;
            m_hasSite = false;
            m_lastChoice = -1;
            HideGhost();
            UpdatePrompt(isActive);
            return;
        }

        const FVector3 origin = cameraObject.GetTransform().GetGlobalTranslation();
        const FVector3 direction = cameraObject.GetTransform().TransformDirection(FVector3(0.0f, 0.0f, 1.0f));

        m_groundTimer -= dt;
        m_viewTimer -= dt;
        if (!IsViewSame(origin, direction, isActive) || m_viewTimer <= 0.0f)
            UpdateView(origin, direction, isActive);
        UpdatePrompt(isActive);

        if (!isActive) {
            if (m_hasTarget && input.GetKeyDown(KeyCode::E)) {
                if (FindTargetBlock() !is null && Blocks::local !is null)
                    Blocks::local.Open(m_targetGrid, m_targetPart);
                else
                    ToggleDoor();
            }
            return;
        }

        UpdateWork(input, dt);

        if (m_hasSite && m_isValid && input.GetMouseDown(MouseCode::MouseRight))
            Place();
    }

    private bool IsViewSame(const FVector3&in origin, const FVector3&in direction, bool isActive)
    {
        const int choice = (isActive ? 1 : 0) + (Input::Instance().GetKey(KeyCode::LCtrl) ? 2 : 0) + (m_yaw + m_tilt * 4) * 4 + int(m_selected) * 4096;
        const FVector3 position = origin - Structures::local.GetBodyOrigin();
        const uint structures = Structures::local.GetRevision();
        const uint inventory = PlayerItems::local.GetRevision();

        const bool isSame = choice == m_lastChoice && structures == m_lastStructures && inventory == m_lastInventory
            && (position - m_lastOrigin).Length() < 0.004f && direction.Dot(m_lastDirection) > 0.999999f;
        if (isSame)
            return true;

        m_lastChoice = choice;
        m_lastStructures = structures;
        m_lastInventory = inventory;
        m_lastOrigin = position;
        m_lastDirection = direction;
        return false;
    }

    private void UpdateView(const FVector3&in origin, const FVector3&in direction, bool isActive)
    {
        m_viewTimer = viewInterval;

        FVector3 hitPosition;
        FVector3 hitNormal;
        Structure@ hitStructure;
        const bool isHit = CastView(origin, direction, hitPosition, hitNormal, hitStructure);
        UpdateTarget(hitStructure, hitPosition, hitNormal);

        m_hasSite = false;
        if (isActive)
            UpdateSite(origin, direction, hitPosition, hitNormal, hitStructure, isHit);
        UpdateGhost();
    }

    /// false - прицел ни во что не упёрся
    private bool CastView(const FVector3&in origin, const FVector3&in direction, FVector3&out position, FVector3&out normal, Structure@&out structure)
    {
        FVector3 start = origin;
        float remaining = reach;
        for (int i = 0; i < 4 && remaining > 0.0f; ++i) {
            Optional<RayCastHit>@ result = RayCast3D::Instance().CastSingle(start, direction, remaining, m_anyLayers);
            if (result is null || !result.hasValue())
                return false;

            RayCastHit@ hit = result.get();
            SceneObject@ object = hit.GetSceneObject();
            SceneObject@ root = object !is null ? object.GetRoot() : null;
            if (root is null || root.GetComponent("NetworkObject") is null) {
                position = hit.position;
                normal = hit.normal.Normalized();
                @structure = Structures::local.FindByObject(object);
                return true;
            }

            const float skip = hit.distance + 0.05f;
            start = start + direction * skip;
            remaining -= skip;
        }
        return false;
    }

    /// ------------------------------------------ деталь под прицелом ------------------------------------------

    private void UpdateTarget(Structure@ structure, const FVector3&in position, const FVector3&in normal)
    {
        m_hasTarget = false;
        if (structure is null)
            return;

        BuildShape@ shape = structure.grid.FindPartAt(structure.ToGrid(Structures::local.GetBodyOrigin(), position - normal * 0.01f));
        if (shape is null)
            return;

        m_hasTarget = true;
        m_targetGrid = structure.grid.record.id;
        m_targetPart = structure.grid.record.parts[shape.index].id;
    }

    private void ToggleDoor()
    {
        Structure@ structure = Structures::local.Find(m_targetGrid);
        const int index = structure is null ? -1 : structure.grid.FindPart(m_targetPart);
        if (index < 0 || !structure.grid.shapes[uint(index)].definition.IsDoor())
            return;

        BuildOpenCommand command;
        command.grid = m_targetGrid;
        command.part = m_targetPart;
        command.isOpen = !structure.grid.record.parts[uint(index)].isOpen;
        Sounds::Play("door", 0.6f);

        SerializedValue data;
        if (data.Store(command))
            Session::client.Send(data);
    }

    private void UpdateWork(Input@ input, float dt)
    {
        m_workTimer -= dt;
        const bool isInstalling = input.GetMouse(MouseCode::MouseLeft);
        const bool isDismantling = !input.IsKeyboardCaptured() && input.GetKey(KeyCode::X);
        if (!m_hasTarget || isInstalling == isDismantling || m_workTimer > 0.0f)
            return;

        m_workTimer = workInterval;

        BuildWorkCommand command;
        command.grid = m_targetGrid;
        command.part = m_targetPart;
        command.isDismantling = isDismantling;

        SerializedValue data;
        if (data.Store(command))
            Session::client.Send(data);
    }

    /// ------------------------------------------ место новой детали ------------------------------------------

    private int GetRotation(const BuildPartDefinition@ definition, int yaw) const
    {
        return definition.tilts[uint(m_tilt) % definition.tilts.size()] * 4 + yaw;
    }

    private void UpdateSite(const FVector3&in origin, const FVector3&in direction, const FVector3&in hitPosition, const FVector3&in hitNormal,
        Structure@ hitStructure, bool isHit)
    {
        BuildPartDefinition@ definition = BuildParts::Get(m_selected);
        if (definition is null)
            return;

        m_part = BuildPart();
        m_part.type = definition.id;
        m_part.installed = 1;

        const bool isNewWanted = Input::Instance().GetKey(KeyCode::LCtrl) && hitStructure is null;
        Structure@ site;
        if (!isNewWanted)
            @site = FindSite(definition, origin, direction, hitPosition, hitNormal, hitStructure, isHit);

        if (site is null && (hitStructure !is null || !isHit || !StartSite(definition, hitPosition, direction)))
            return;

        m_hasSite = true;
        m_probe.Set(definition, m_part);
        m_part.isGrounded = IsSiteGrounded(site);
        Validate(definition, site);
    }

    /// Касание земли ищут пять лучей: для того же места на сетке ответ действует groundInterval секунд
    private bool IsSiteGrounded(Structure@ site)
    {
        const bool isSame = site !is null && m_siteGrid == m_groundGrid && m_probe.minX == m_groundX && m_probe.minY == m_groundY && m_probe.minZ == m_groundZ
            && m_part.rotation == m_groundRotation && m_probe.definition is m_groundDefinition;
        if (isSame && m_groundTimer > 0.0f)
            return m_isGroundFound;

        m_groundGrid = m_siteGrid;
        m_groundX = m_probe.minX;
        m_groundY = m_probe.minY;
        m_groundZ = m_probe.minZ;
        m_groundRotation = m_part.rotation;
        @m_groundDefinition = m_probe.definition;
        m_groundTimer = groundInterval;
        m_isGroundFound = Structures::local.IsGrounded(m_sitePosition, m_siteRotation, m_probe);
        return m_isGroundFound;
    }

    private void Validate(const BuildPartDefinition@ definition, Structure@ site)
    {
        float support = -1000.0f;
        const bool isFree = site is null || site.grid.CheckPlace(m_probe, support);
        m_support = Math::Max(m_part.isGrounded ? m_probe.strength : 0.0f, support);

        m_problem = "";
        if (!isFree)
            m_problem = "build.taken";
        else if (m_support <= 0.0f)
            m_problem = site is null ? "build.no_ground" : "build.no_support";
        else if (IsPlayerInside(definition))
            m_problem = "build.player_inside";
        else if (PlayerItems::local is null || PlayerItems::local.CountItem(definition.GetNextItem(0)) == 0)
            m_problem = "build.no_item";
        m_isValid = m_problem.empty();
    }

    private bool IsPlayerInside(const BuildPartDefinition@ definition) const
    {
        const FVector3 player = m_siteRotation.Inverse()
            * (gameObject.GetTransform().GetGlobalTranslation() - Structures::local.GetBodyOrigin() - m_sitePosition);

        Vector<AABB> boxes;
        BuildGrid grid;
        grid.AddPartBoxes(definition, m_part, boxes);
        for (uint i = 0; i < boxes.size(); ++i) {
            if (player.x > boxes[i].min.x - 0.35f && player.x < boxes[i].max.x + 0.35f && player.z > boxes[i].min.z - 0.35f
                && player.z < boxes[i].max.z + 0.35f && player.y > boxes[i].min.y - 0.8f && player.y < boxes[i].max.y + 0.8f)
                return true;
        }
        return false;
    }

    /// Постройка под прицелом или рядом с ним, где детали нашлось место (в m_part); null - такой нет
    private Structure@ FindSite(BuildPartDefinition@ definition, const FVector3&in origin, const FVector3&in direction, const FVector3&in hitPosition,
        const FVector3&in hitNormal, Structure@ hitStructure, bool isHit)
    {
        const FVector3 bodyOrigin = Structures::local.GetBodyOrigin();
        m_part.rotation = GetRotation(definition, m_yaw);

        if (hitStructure !is null) {
            const FVector3 normal = hitStructure.grid.record.rotation.Inverse() * hitNormal;
            SnapToHit(definition, hitStructure.grid, hitStructure.ToGrid(bodyOrigin, hitPosition), normal);
            UseSite(hitStructure);
            return hitStructure;
        }

        const float length = isHit ? (hitPosition - origin).Length() + 0.3f : reach;
        for (uint i = 0; i < Structures::local.GetCount(); ++i) {
            Structure@ structure = Structures::local.Get(i);
            const FVector3 start = structure.ToGrid(bodyOrigin, origin);
            if (structure.grid.GetDistance(start) > length + 2.0f)
                continue;

            const FVector3 along = structure.grid.record.rotation.Inverse() * direction;
            if (SnapAlongView(definition, structure.grid, start, along, length)) {
                UseSite(structure);
                return structure;
            }
        }
        return null;
    }

    private void UseSite(Structure@ structure)
    {
        m_siteGrid = structure.grid.record.id;
        m_sitePosition = structure.grid.record.position;
        m_siteRotation = structure.grid.record.rotation;
    }

    private void SnapCenter(const BuildPartDefinition@ definition, const IVector3&in extents, const FVector3&in point)
    {
        m_part.x = BuildMath::Snap(point.x / BuildMath::UNIT, (extents.x / 2) % definition.step, definition.step);
        m_part.y = BuildMath::Snap(point.y / BuildMath::UNIT, (extents.y / 2) % definition.step, definition.step);
        m_part.z = BuildMath::Snap(point.z / BuildMath::UNIT, (extents.z / 2) % definition.step, definition.step);
    }

    /// Место m_part свободно и касается постройки
    private bool IsFree(BuildPartDefinition@ definition, const IVector3&in extents, BuildGrid@ grid)
    {
        m_probe.SetBounds(definition, extents, m_part.x, m_part.y, m_part.z, m_part.installed);
        float support = 0.0f;
        return grid.CheckPlace(m_probe, support) && support > -1000.0f;
    }

    /// point и normal - в осях сетки, метры. Свободного места может и не найтись: тогда остаётся занятое
    private void SnapToHit(BuildPartDefinition@ definition, BuildGrid@ grid, const FVector3&in point, const FVector3&in normal)
    {
        const IVector3 extents = definition.GetExtents(m_part.rotation);
        const FVector3 half = BuildMath::ToVector(extents) * (BuildMath::UNIT * 0.5f);
        const float depth = Math::Abs(normal.x) * half.x + Math::Abs(normal.y) * half.y + Math::Abs(normal.z) * half.z;
        SnapCenter(definition, extents, point + normal * (depth + 0.03f));
        if (IsFree(definition, extents, grid))
            return;

        const BuildPart taken = m_part;
        const FVector3 offset = point - grid.GetPartPosition(m_part);
        /// стороны - от той, куда прицел сдвинут сильнее
        float shifts = 2.0f;
        for (int i = 0; i < 3; ++i) {
            int axis = -1;
            float best = -1.0f;
            for (int j = 0; j < 3; ++j) {
                const float size = j == 0 ? half.x : (j == 1 ? half.y : half.z);
                const float shift = size > 0.0f ? Math::Abs(j == 0 ? offset.x : (j == 1 ? offset.y : offset.z)) / size : -1.0f;
                if (shift > best && shift < shifts) {
                    best = shift;
                    axis = j;
                }
            }
            if (axis < 0)
                break;

            shifts = best;
            m_part = taken;
            if (axis == 0)
                m_part.x += offset.x < 0.0f ? -extents.x : extents.x;
            else if (axis == 1)
                m_part.y += offset.y < 0.0f ? -extents.y : extents.y;
            else
                m_part.z += offset.z < 0.0f ? -extents.z : extents.z;

            if (IsFree(definition, extents, grid))
                return;
        }
        m_part = taken;
    }

    private bool SnapAlongView(BuildPartDefinition@ definition, BuildGrid@ grid, const FVector3&in start, const FVector3&in direction, float length)
    {
        const IVector3 extents = definition.GetExtents(m_part.rotation);
        bool isFirst = true;
        for (float distance = length; distance > 0.8f; distance -= 0.2f) {
            const int lastX = m_part.x;
            const int lastY = m_part.y;
            const int lastZ = m_part.z;
            SnapCenter(definition, extents, start + direction * distance);
            if (!isFirst && lastX == m_part.x && lastY == m_part.y && lastZ == m_part.z)
                continue;
            isFirst = false;

            if (IsFree(definition, extents, grid))
                return true;
        }
        return false;
    }

    /// Новая постройка: деталь занимает первую ячейку сетки, стоящей на точке point
    private bool StartSite(const BuildPartDefinition@ definition, const FVector3&in point, const FVector3&in view)
    {
        const FVector3 fromCenter = point - Structures::local.GetBodyOrigin();
        if (fromCenter.Length() < 1.0f)
            return false;

        const FVector3 up = fromCenter.Normalized();
        const FVector3 side = up.Cross(view);
        if (side.Length() < 0.01f)
            return false;

        const FVector3 right = side.Normalized();
        const FVector3 forward = right.Cross(up).Normalized();
        const float angle = Math::ToRad(m_freeYaw);
        const FVector3 turnedRight = (right * Math::Cos(angle) + forward * Math::Sin(angle)).Normalized();

        m_siteGrid = 0;
        m_siteRotation = BuildMath::QuaternionFromBasis(turnedRight, up, turnedRight.Cross(up).Normalized());
        m_part.rotation = GetRotation(definition, 0);

        const IVector3 extents = definition.GetExtents(m_part.rotation);
        m_part.x = (extents.x / 2) % definition.step;
        m_part.y = (extents.y / 2) % definition.step;
        m_part.z = (extents.z / 2) % definition.step;

        const FVector3 bottom = FVector3(float(m_part.x), float(m_part.y - extents.y / 2), float(m_part.z)) * BuildMath::UNIT;
        m_sitePosition = fromCenter - up * definition.sink - m_siteRotation * bottom;
        return true;
    }

    private void Place()
    {
        BuildPlaceCommand command;
        command.grid = m_siteGrid;
        command.body = LocalPlayer::local.GetBodyName();
        command.position = m_sitePosition;
        command.rotation = m_siteRotation;
        command.part = m_part;
        Sounds::PlayNext("hammer", 0.6f);

        SerializedValue data;
        if (data.Store(command))
            Session::client.Send(data);
    }

    /// ------------------------------------------ силуэт ------------------------------------------

    private void HideGhost()
    {
        if (m_ghost !is null && m_ghostState != 0)
            m_ghost.SetEnabled(false);
        m_ghostState = 0;
    }

    private void DestroyGhost()
    {
        if (m_ghost !is null)
            m_ghost.Destroy();
        @m_ghost = null;
        m_ghostParts.clear();
        m_ghostType = "";
    }

    private void UpdateGhost()
    {
        if (!m_hasSite) {
            HideGhost();
            return;
        }

        if (m_ghost is null || !(m_ghostType == m_part.type)) {
            DestroyGhost();
            CreateGhost();
        }
        if (m_ghost is null)
            return;

        const int state = m_isValid ? 1 : 2;
        if (state != m_ghostState) {
            m_ghostState = state;
            m_ghost.SetEnabled(true);
            for (uint i = 0; i < m_ghostParts.size(); ++i) {
                Mesh3D@ mesh = cast<Mesh3D@>(m_ghostParts[i].GetComponent("Mesh3D"));
                if (mesh !is null)
                    mesh.SetMaterial(Path(m_isValid ? "Voidworks/Materials/Building/GhostValid.mat" : "Voidworks/Materials/Building/GhostInvalid.mat"));
            }
        }

        const FVector3 center = FVector3(float(m_part.x), float(m_part.y), float(m_part.z)) * BuildMath::UNIT;
        Transform@ transform = m_ghost.GetTransform();
        transform.SetGlobalTranslation(Structures::local.GetBodyOrigin() + m_sitePosition + m_siteRotation * center);
        transform.SetQuaternion(m_siteRotation * BuildMath::GetQuaternion(m_part.rotation));
    }

    private void CreateGhost()
    {
        BuildPartDefinition@ definition = BuildParts::Find(m_part.type);
        if (definition is null)
            return;

        GameObject@ stale = gameObject.GetScene().FindOrInstanceGameObject("Build Ghost");
        if (stale !is null)
            stale.Destroy();

        @m_ghost = gameObject.GetScene().InstanceGameObject("Build Ghost");
        if (m_ghost is null)
            return;

        for (uint i = 0; i < definition.visuals.size(); ++i) {
            GameObject@ object = m_ghost.CreateChild("Visual");
            Mesh3D@ mesh = cast<Mesh3D@>(object.GetOrCreateComponent("Mesh3D"));
            mesh.meshPath = Path(definition.visuals[i].model);
            mesh.castShadows = false;
            m_ghostParts.pushBack(object);
        }

        m_ghostType = m_part.type;
        m_ghostState = -1;
    }

    /// ------------------------------------------ консоль ------------------------------------------

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (command == "build_site") {
            m_isSitePending = true;
            m_siteForward = arguments.ToFloat(5.0f);
            output = "the next part starts a new structure";
            return true;
        }

        if (command == "build") {
            output = BuildCommand(arguments);
            return true;
        }

        if (command == "door") {
            output = DoorCommand(arguments);
            return true;
        }
        return false;
    }

    private String DoorCommand(const String&in arguments)
    {
        if (!Session::IsInGame() || Structures::local is null)
            return "not in a game";

        const FVector3 player = gameObject.GetTransform().GetGlobalTranslation() - Structures::local.GetBodyOrigin();
        Structure@ structure;
        int index = -1;
        float nearest = structureRange;
        for (uint i = 0; i < Structures::local.GetCount(); ++i) {
            Structure@ current = Structures::local.Get(i);
            for (uint j = 0; j < current.grid.shapes.size(); ++j) {
                if (!current.grid.shapes[j].definition.IsDoor())
                    continue;
                const float distance = (current.ToWorld(FVector3::Zero(), current.grid.shapes[j].position) - player).Length();
                if (distance >= nearest)
                    continue;
                nearest = distance;
                @structure = current;
                index = int(j);
            }
        }

        if (structure is null)
            return "no door nearby";

        BuildOpenCommand command;
        command.grid = structure.grid.record.id;
        command.part = structure.grid.record.parts[uint(index)].id;
        command.isOpen = arguments == "open" || (!(arguments == "close") && !structure.grid.record.parts[uint(index)].isOpen);

        SerializedValue data;
        if (!data.Store(command) || !Session::client.Send(data))
            return "not sent";
        return "door " + command.part + (command.isOpen ? " opens" : " closes");
    }

    private String BuildCommand(const String&in arguments)
    {
        const String usage = "usage: build <part> <x> <y> <z> [rotation]; parts: " + BuildParts::GetIds();
        Vector<String> words = arguments.SplitWords();
        if (words.size() < 4)
            return usage;

        BuildPartDefinition@ definition = BuildParts::Find(words[0]);
        if (definition is null)
            return usage;
        if (!Session::IsInGame() || Structures::local is null || LocalPlayer::local is null || !LocalPlayer::local.IsSpawned())
            return "not in a game";

        BuildPlaceCommand command;
        command.isFree = true;
        command.body = LocalPlayer::local.GetBodyName();
        command.part.type = definition.id;
        command.part.x = words[1].ToInt(0);
        command.part.y = words[2].ToInt(0);
        command.part.z = words[3].ToInt(0);
        command.part.rotation = words.size() > 4 ? words[4].ToInt(0) : 0;
        command.part.installed = definition.total;

        Structure@ structure = m_isSitePending ? null : FindNearest();
        if (structure !is null) {
            command.grid = structure.grid.record.id;
            command.position = structure.grid.record.position;
            command.rotation = structure.grid.record.rotation;
        }
        else if (!FindCommandSite(command))
            return "no ground ahead";

        m_isSitePending = false;

        BuildShape@ shape = BuildShape();
        shape.Set(definition, command.part);
        command.part.isGrounded = Structures::local.IsGrounded(command.position, command.rotation, shape);

        float support = 0.0f;
        if (structure !is null && !structure.grid.CheckPlace(shape, support))
            return "the place is taken";
        if (!command.part.isGrounded && support <= 0.0f)
            return "no support";

        SerializedValue data;
        if (!data.Store(command) || !Session::client.Send(data))
            return "not connected";
        return "built " + definition.id + (command.part.isGrounded ? " on the ground" : "");
    }

    private Structure@ FindNearest() const
    {
        const FVector3 player = gameObject.GetTransform().GetGlobalTranslation() - Structures::local.GetBodyOrigin();
        Structure@ nearest;
        float distance = structureRange;
        for (uint i = 0; i < Structures::local.GetCount(); ++i) {
            const float current = (Structures::local.Get(i).grid.record.position - player).Length();
            if (current >= distance)
                continue;
            distance = current;
            @nearest = Structures::local.Get(i);
        }
        return nearest;
    }

    /// Сетка на земле впереди игрока: верх ячейки (0, 0, 0) на 40 см выше грунта
    private bool FindCommandSite(BuildPlaceCommand&inout command)
    {
        GameObject@ cameraObject = camera.get();
        if (cameraObject is null)
            return false;

        const FVector3 origin = cameraObject.GetTransform().GetGlobalTranslation();
        const FVector3 up = (origin - Structures::local.GetBodyOrigin()).Normalized();
        const FVector3 view = cameraObject.GetTransform().TransformDirection(FVector3(0.0f, 0.0f, 1.0f));
        const FVector3 right = up.Cross(view).Normalized();
        const FVector3 forward = right.Cross(up).Normalized();

        FVector3 ground;
        FVector3 normal;
        if (!Structures::local.CastGround(origin + forward * m_siteForward + up * 5.0f, -up, 30.0f, ground, normal))
            return false;

        command.rotation = BuildMath::QuaternionFromBasis(right, up, forward);
        command.position = ground - Structures::local.GetBodyOrigin() - up * 0.6f;
        return true;
    }
}
