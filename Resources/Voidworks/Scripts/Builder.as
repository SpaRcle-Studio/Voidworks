/// Строительство своим игроком: работает, пока в руке инструмент строителя (Items.json: tool "build").
/// ПКМ - поставить каркас выбранной детали туда, где виден силуэт; ЛКМ (держать) - вкладывать материалы в деталь под
/// прицелом; X (держать) - снимать их обратно; U - отменить свою последнюю поставленную деталь; R - повернуть, T - наклонить,
/// B - список деталей (BuildMenu.as), Ctrl - начать новую постройку, а не продолжать соседнюю. Без инструмента E открывает
/// двери и работающие блоки (Blocks.as), R с топливом в выбранной ячейке - подбрасывает в печь, с посудой - кипятит на огне.
/// Выбран предмет, который ставится деталью (Items.json: part, Parts.json: item), - виден её силуэт, R ставит её готовой:
/// в постройку под прицелом или новой постройкой туда, куда лёг бы выброшенный предмет (PlayerInventory::FindDropPoint).
/// Недостроенные детали рядом видны сквозь землю (PartGhost.as), и ту, что закопана, можно выбрать прицелом через грунт.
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
    /// насколько глубже точки попадания в грунт ищется закопанная деталь, м
    float buriedDepth = 1.2f;
    /// сколько ближайших недостроенных деталей видно сквозь землю и до какого расстояния, м
    uint unfinishedCount = 8;
    float unfinishedDistance = 9.0f;

    private uint m_selected = 0;
    /// деталь выбранного в панели предмета (Items.json: part), пока инструмент строителя не в руке
    private BuildPartDefinition@ m_itemPart;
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

    private PartGhost@ m_ghost;
    private Vector<PartGhost@> m_unfinished;
    /// все недостроенные: постройка и номер детали; верно для StructuresView::GetRevision m_frameRevision
    private Vector<Structure@> m_frameStructures;
    private Vector<uint> m_frameParts;
    private uint m_frameRevision = 0xffffffff;
    /// из них ближайшие, с расстоянием
    private Vector<Structure@> m_nearStructures;
    private Vector<uint> m_nearParts;
    private Vector<float> m_nearDistances;

    /// console build_site: постройка ещё не создана
    private bool m_isSitePending = false;
    private float m_siteForward = 5.0f;

    void Awake()
    {
        @Building::local = this;
        @m_ghost = PartGhost();
        m_ghost.name = "Build Ghost";
        m_ghost.hasSolid = true;
        m_unfinished.clear();
        for (uint i = 0; i < unfinishedCount; ++i) {
            PartGhost@ ghost = PartGhost();
            ghost.name = "Unfinished Part " + i;
            m_unfinished.pushBack(ghost);
        }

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

    private void UpdateItemPart()
    {
        @m_itemPart = null;
        if (PlayerItems::local is null || IsActive())
            return;

        const ItemDefinition@ item = PlayerItems::local.GetSelectedDefinition();
        if (item !is null && !item.part.empty())
            @m_itemPart = BuildParts::Find(item.part);
    }

    /// Деталь, силуэт которой показывается
    private BuildPartDefinition@ GetChosen() const
    {
        return m_itemPart !is null ? m_itemPart : BuildParts::Get(m_selected);
    }

    /// R с предметом-деталью. Предмет не выбран в панели (консоль use) - место ищется сразу
    void PlaceItem(const ItemDefinition@ item)
    {
        BuildPartDefinition@ definition = BuildParts::Find(item.part);
        GameObject@ cameraObject = camera.get();
        if (definition is null || IsActive() || Structures::local is null || cameraObject is null || !Session::IsInGame())
            return;

        if (!(m_itemPart is definition) || !m_hasSite) {
            @m_itemPart = definition;
            const FVector3 origin = cameraObject.GetTransform().GetGlobalTranslation();
            UpdateView(origin, cameraObject.GetTransform().TransformDirection(FVector3(0.0f, 0.0f, 1.0f)), true);
        }

        if (m_hasSite && m_isValid)
            Place();
        else if (m_hasSite && Vitals::local !is null)
            Vitals::local.Notify(Localization::Get(m_problem, "item", Items::GetNameLink(item.id)));
    }

    void Select(uint index)
    {
        m_isMenuOpen = false;
        if (index >= BuildParts::GetMenuCount())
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
            const FurnaceDefinition@ furnace = structure.grid.shapes[uint(index)].definition.furnace;
            if (furnace !is null) {
                m_promptKey.pushBack(GetFireTemperature());
                m_promptKey.pushBack(int(PlayerItems::local.GetSelected()));
                m_promptKey.pushBack(CanBoilAtTarget(furnace) ? 1 : 0);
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

        BuildPartDefinition@ definition = GetChosen();
        if (!isActive || definition is null)
            return "";

        if (m_itemPart !is null) {
            if (!m_hasSite)
                return "";
            if (m_isValid)
                return Localization::Get("hud.use_place", "item", Items::GetNameLink(definition.item));
            return Localization::Get("build.problem", "part", definition.GetNameLink(), "problem",
                Localization::Get(m_problem, "item", Items::GetNameLink(definition.item)));
        }

        const String dismantle = DescribeDismantling();
        if (!m_hasSite)
            return dismantle.empty() ? Localization::Get(definition.GetNameId()) : dismantle;
        if (!m_isValid) {
            if (!dismantle.empty())
                return dismantle;
            const String problem = Localization::Get(m_problem, "item", Items::GetNameLink(definition.GetNextItem(0)));
            return Localization::Get("build.problem", "part", definition.GetNameLink(), "problem", problem);
        }

        const String place = Localization::Get("build.place", "part", definition.GetNameLink(), "materials", definition.DescribeMaterials(),
            "support", "" + int(m_support + 0.5f));
        return dismantle.empty() ? place : place + "   " + dismantle;
    }

    /// Пусто - под прицелом нет готовой детали
    private String DescribeDismantling() const
    {
        Structure@ structure = m_hasTarget && Structures::local !is null ? Structures::local.Find(m_targetGrid) : null;
        const int index = structure is null ? -1 : structure.grid.FindPart(m_targetPart);
        if (index < 0)
            return "";
        return Localization::Get("build.dismantle", "part", structure.grid.shapes[uint(index)].definition.GetNameLink());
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
                return Localization::Get("build.unfinished", "part", definition.GetNameLink(), "installed", "" + part.installed,
                    "total", "" + definition.total, "tool", Items::GetToolNameLink("build"));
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

        const String fuel = PlayerItems::local !is null && !definition.furnace.isSealed ? PlayerItems::local.GetSelectedFuelId() : "";
        const String value = "" + GetFireTemperature();
        if (!fuel.empty() || definition.furnace.boilFuel <= 0.0f || !PlayerItems::local.IsSelectedBoilable())
            return Localization::Get(fuel.empty() ? "build.furnace" : "build.furnace_fuel", "part", definition.GetNameLink(),
                "value", value, "fuel", Items::GetNameLink(fuel));

        const ItemData data = PlayerItems::local.GetSelectedData();
        if (!CanBoilAtTarget(definition.furnace))
            return Localization::Get("build.furnace_weak", "part", definition.GetNameLink(), "value", value);
        return Localization::Get(Cooking::IsRaw(data) ? "build.furnace_cook" : "build.furnace_boil", "part", definition.GetNameLink(),
            "value", value, "item", Contents::GetNameLink(data));
    }

    /// Огонь под прицелом горит и вскипятит посуду (FurnaceDefinition::boilFuel)
    private bool CanBoilAtTarget(const FurnaceDefinition@ furnace) const
    {
        const BlockRecord@ record = Blocks::local !is null ? Blocks::local.GetRecord(m_targetGrid, m_targetPart) : null;
        return record !is null && record.CanBoil(furnace);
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
        if (definition is null || definition.furnace is null || Blocks::local is null || PlayerItems::local is null)
            return false;

        if (!PlayerItems::local.GetSelectedFuelId().empty() && !definition.furnace.isSealed) {
            Blocks::local.RequestFuel(m_targetGrid, m_targetPart, PlayerItems::local.GetSelected(), 1);
            return true;
        }
        if (definition.furnace.boilFuel <= 0.0f || !PlayerItems::local.IsSelectedBoilable())
            return false;

        if (CanBoilAtTarget(definition.furnace))
            Blocks::local.RequestBoil(m_targetGrid, m_targetPart, PlayerItems::local.GetSelected());
        return true;
    }

    /// ------------------------------------------ кадр ------------------------------------------

    void Update(float dt)
    {
        @Building::local = this;

        Input@ input = Input::Instance();
        if (Blocks::local !is null && Blocks::local.CanClose() && !input.IsKeyboardCaptured() && input.GetKeyDown(KeyCode::E)) {
            Blocks::local.Close();
            return;
        }

        const bool isReady = Session::IsInGame() && Structures::local !is null && LocalPlayer::local !is null && LocalPlayer::local.IsSpawned()
            && !PlayerControl::IsBlocked() && !PlayerItems::IsInventoryOpen();
        UpdateItemPart();
        const bool isTool = isReady && IsActive();
        const bool isActive = isTool || (isReady && m_itemPart !is null);

        if (!isTool)
            m_isMenuOpen = false;

        if (!isReady) {
            m_hasTarget = false;
            m_hasSite = false;
            m_lastChoice = -1;
            HideGhosts();
            ClearPrompt();
            return;
        }

        if (isTool && !input.IsKeyboardCaptured()) {
            if (input.GetKeyDown(KeyCode::B) || (m_isMenuOpen && input.GetKeyDown(KeyCode::Escape)))
                m_isMenuOpen = !m_isMenuOpen;
            if (input.GetKeyDown(KeyCode::R)) {
                m_yaw = (m_yaw + 1) % 4;
                m_freeYaw += freeRotationStep;
            }
            if (input.GetKeyDown(KeyCode::T))
                ++m_tilt;
            if (input.GetKeyDown(KeyCode::U)) {
                BuildUndoCommand command;
                Session::Send(command);
            }
        }

        /// без инструмента нужны только двери: нет построек - нечего искать
        GameObject@ cameraObject = camera.get();
        if (cameraObject is null || m_isMenuOpen || (!isActive && Structures::local.GetCount() == 0)) {
            m_hasTarget = false;
            m_hasSite = false;
            m_lastChoice = -1;
            HideGhosts();
            UpdatePrompt(isActive);
            return;
        }

        const FVector3 origin = cameraObject.GetTransform().GetGlobalTranslation();
        const FVector3 direction = cameraObject.GetTransform().TransformDirection(FVector3(0.0f, 0.0f, 1.0f));

        m_groundTimer -= dt;
        m_viewTimer -= dt;
        if (!IsViewSame(origin, direction, isActive) || m_viewTimer <= 0.0f)
            UpdateView(origin, direction, isActive);

        /// предмет перед дверью или сундуком берут раньше, чем открывают их
        if (!isTool && PlayerItems::local.TakesUseKey()) {
            ClearPrompt();
            return;
        }
        UpdatePrompt(isActive);

        if (!isTool) {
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
        m_nearStructures.resize(0);
        m_nearParts.resize(0);
        if (isActive && IsActive()) {
            FindUnfinished(origin);
            if (!m_hasTarget && isHit && hitStructure is null)
                FindBuriedTarget(origin, direction, Math::Min((hitPosition - origin).Length() + buriedDepth, reach));
        }
        if (isActive)
            UpdateSite(origin, direction, hitPosition, hitNormal, hitStructure, isHit);
        UpdateGhosts();
    }

    /// false - прицел ни во что не упёрся
    private bool CastView(const FVector3&in origin, const FVector3&in direction, FVector3&out position, FVector3&out normal, Structure@&out structure)
    {
        SceneObject@ object;
        const float length = m_itemPart !is null && PlayerItems::local !is null ? PlayerItems::local.reach : reach;
        if (!WorldRay::Cast(origin, direction, length, position, normal, object))
            return false;

        @structure = Structures::local.FindByObject(object);
        return true;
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

    private void CollectFrames()
    {
        if (m_frameRevision == Structures::local.GetRevision())
            return;

        m_frameRevision = Structures::local.GetRevision();
        m_frameStructures.resize(0);
        m_frameParts.resize(0);
        for (uint i = 0; i < Structures::local.GetCount(); ++i) {
            Structure@ structure = Structures::local.Get(i);
            for (uint j = 0; j < structure.grid.shapes.size(); ++j) {
                if (structure.grid.record.parts[j].installed >= structure.grid.shapes[j].definition.total)
                    continue;
                m_frameStructures.pushBack(structure);
                m_frameParts.pushBack(j);
            }
        }
    }

    /// Недостроенные детали рядом, от ближней к дальней
    private void FindUnfinished(const FVector3&in origin)
    {
        CollectFrames();
        m_nearStructures.resize(0);
        m_nearParts.resize(0);
        m_nearDistances.resize(0);

        for (uint i = 0; i < m_frameParts.size(); ++i) {
            Structure@ structure = m_frameStructures[i];
            /// постройку убрали вместе с телом
            if (m_frameParts[i] >= structure.grid.shapes.size())
                continue;

            const FVector3 position = structure.ToWorld(Structures::local.GetBodyOrigin(), structure.grid.shapes[m_frameParts[i]].position);
            const float distance = (position - origin).Length();
            uint place = m_nearDistances.size();
            while (place > 0 && m_nearDistances[place - 1] > distance)
                --place;
            if (distance > unfinishedDistance || place >= unfinishedCount)
                continue;

            m_nearStructures.pushBack(structure);
            m_nearParts.pushBack(0);
            m_nearDistances.pushBack(0.0f);
            for (uint j = m_nearParts.size() - 1; j > place; --j) {
                @m_nearStructures[j] = m_nearStructures[j - 1];
                m_nearParts[j] = m_nearParts[j - 1];
                m_nearDistances[j] = m_nearDistances[j - 1];
            }
            @m_nearStructures[place] = structure;
            m_nearParts[place] = m_frameParts[i];
            m_nearDistances[place] = distance;

            if (m_nearParts.size() > unfinishedCount) {
                m_nearStructures.resize(unfinishedCount);
                m_nearParts.resize(unfinishedCount);
                m_nearDistances.resize(unfinishedCount);
            }
        }
    }

    /// Прицел упёрся в грунт: недостроенная деталь, в которую взгляд входит не дальше length
    private void FindBuriedTarget(const FVector3&in origin, const FVector3&in direction, float length)
    {
        float nearest = length;
        for (uint i = 0; i < m_nearParts.size(); ++i) {
            Structure@ structure = m_nearStructures[i];
            const FVector3 start = structure.ToGrid(Structures::local.GetBodyOrigin(), origin);
            const FVector3 along = structure.grid.record.rotation.Inverse() * direction;
            const BuildShape@ shape = structure.grid.shapes[m_nearParts[i]];
            for (uint j = 0; j < shape.boxes.size(); ++j) {
                const float distance = CastBox(shape.boxes[j].min, shape.boxes[j].max, start, along);
                if (distance < 0.0f || distance >= nearest)
                    continue;

                nearest = distance;
                m_hasTarget = true;
                m_targetGrid = structure.grid.record.id;
                m_targetPart = structure.grid.record.parts[shape.index].id;
            }
        }
    }

    /// Расстояние по лучу до коробки, -1 - мимо
    private float CastBox(const FVector3&in low, const FVector3&in high, const FVector3&in start, const FVector3&in along) const
    {
        float enter = 0.0f;
        float leave = 1000.0f;
        for (int i = 0; i < 3; ++i) {
            const float from = i == 0 ? start.x : (i == 1 ? start.y : start.z);
            const float step = i == 0 ? along.x : (i == 1 ? along.y : along.z);
            const float near = i == 0 ? low.x : (i == 1 ? low.y : low.z);
            const float far = i == 0 ? high.x : (i == 1 ? high.y : high.z);
            if (Math::Abs(step) < 0.0001f) {
                if (from < near || from > far)
                    return -1.0f;
                continue;
            }

            const float a = (near - from) / step;
            const float b = (far - from) / step;
            enter = Math::Max(enter, Math::Min(a, b));
            leave = Math::Min(leave, Math::Max(a, b));
        }
        return enter <= leave ? enter : -1.0f;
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

        Session::Send(command);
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

        Session::Send(command);
    }

    /// ------------------------------------------ место новой детали ------------------------------------------

    private int GetRotation(const BuildPartDefinition@ definition, int yaw) const
    {
        return definition.tilts[uint(m_tilt) % definition.tilts.size()] * 4 + yaw;
    }

    private void UpdateSite(const FVector3&in origin, const FVector3&in direction, const FVector3&in hitPosition, const FVector3&in hitNormal,
        Structure@ hitStructure, bool isHit)
    {
        BuildPartDefinition@ definition = GetChosen();
        if (definition is null)
            return;

        m_part = BuildPart();
        m_part.type = definition.id;
        m_part.installed = 1;

        const bool isNewWanted = Input::Instance().GetKey(KeyCode::LCtrl) && hitStructure is null;
        Structure@ site;
        if (m_itemPart !is null && hitStructure is null) {
            FVector3 point;
            FVector3 up;
            if (!PlayerItems::local.FindDropPoint(point, up) || !StartSite(definition, point, direction))
                return;
        }
        else {
            if (!isNewWanted)
                @site = FindSite(definition, origin, direction, hitPosition, hitNormal, hitStructure, isHit);
            if (site is null && (hitStructure !is null || !isHit || !StartSite(definition, hitPosition, direction)))
                return;
        }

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
        else if (m_itemPart is null && IsPlayerInside(definition))
            m_problem = "build.player_inside";
        else if (PlayerItems::local is null || PlayerItems::local.CountItem(definition.GetNextItem(0)) == 0)
            m_problem = "build.no_item";
        else if (IsFireFlooded(definition))
            m_problem = "build.in_water";
        m_isValid = m_problem.empty();
    }

    /// Горящим ставится в воду: середина детали под водой
    private bool IsFireFlooded(const BuildPartDefinition@ definition) const
    {
        WaterSystem@ water = LocalPlayer::local !is null ? LocalPlayer::local.GetWater() : null;
        if (definition.furnace is null || !definition.furnace.isStartLit || water is null)
            return false;

        const FVector3 center = FVector3(float(m_part.x), float(m_part.y), float(m_part.z)) * BuildMath::UNIT;
        return water.IsUnderwater(Structures::local.GetBodyOrigin() + m_sitePosition + m_siteRotation * center);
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
        m_siteRotation = Quaternion::FromBasis(turnedRight, up, turnedRight.Cross(up).Normalized());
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
        Sounds::PlayNext(m_itemPart !is null ? "step_wood" : "hammer", 0.6f);

        Session::Send(command);
    }

    /// ------------------------------------------ силуэт ------------------------------------------

    private void HideGhosts()
    {
        m_nearStructures.resize(0);
        m_nearParts.resize(0);
        m_ghost.Hide();
        for (uint i = 0; i < m_unfinished.size(); ++i)
            m_unfinished[i].Hide();
    }

    private void UpdateGhosts()
    {
        UpdateUnfinished();

        BuildPartDefinition@ definition = m_hasSite ? BuildParts::Find(m_part.type) : null;
        if (definition is null) {
            m_ghost.Hide();
            return;
        }

        const FVector3 center = FVector3(float(m_part.x), float(m_part.y), float(m_part.z)) * BuildMath::UNIT;
        m_ghost.Show(gameObject.GetScene(), definition, m_isValid ? "Valid" : "Invalid",
            Structures::local.GetBodyOrigin() + m_sitePosition + m_siteRotation * center, m_siteRotation * BuildMath::GetQuaternion(m_part.rotation));
    }

    /// Деталь держится за свой силуэт, пока она среди ближайших: порядок по расстоянию меняется на каждом шаге
    private void UpdateUnfinished()
    {
        for (uint i = 0; i < m_unfinished.size(); ++i)
            m_unfinished[i].isUsed = false;

        for (int pass = 0; pass < 2; ++pass) {
            for (uint i = 0; i < m_nearParts.size(); ++i) {
                const uint grid = m_nearStructures[i].grid.record.id;
                const uint part = m_nearStructures[i].grid.record.parts[m_nearParts[i]].id;
                PartGhost@ free;
                PartGhost@ own;
                for (uint j = 0; j < m_unfinished.size(); ++j) {
                    if (m_unfinished[j].grid == grid && m_unfinished[j].part == part)
                        @own = m_unfinished[j];
                    else if (!m_unfinished[j].isUsed)
                        @free = m_unfinished[j];
                }

                if (own is null && pass == 1 && free !is null) {
                    @own = free;
                    own.grid = grid;
                    own.part = part;
                }
                if (own is null || own.isUsed)
                    continue;

                own.isUsed = true;
                ShowUnfinished(own, m_nearStructures[i], m_nearStructures[i].grid.shapes[m_nearParts[i]]);
            }
        }

        for (uint i = 0; i < m_unfinished.size(); ++i) {
            if (!m_unfinished[i].isUsed)
                m_unfinished[i].Hide();
        }
    }

    private void ShowUnfinished(PartGhost@ ghost, Structure@ structure, const BuildShape@ shape)
    {
        const bool isTarget = m_hasTarget && m_targetGrid == ghost.grid && m_targetPart == ghost.part;
        ghost.Show(gameObject.GetScene(), shape.definition, isTarget ? "Target" : "Unfinished",
            structure.ToWorld(Structures::local.GetBodyOrigin(), shape.position), structure.grid.record.rotation * shape.orientation);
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

        if (!Session::Send(command))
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

        if (!Session::Send(command))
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

        command.rotation = Quaternion::FromBasis(right, up, forward);
        command.position = ground - Structures::local.GetBodyOrigin() - up * 0.6f;
        return true;
    }
}
