/// Предметы у игрока: копия своего инвентаря, выбранная ячейка панели, предметы мира на опорном теле и их вид.
/// Инвентарь и предметы мира главные на сервере (ItemsServer.as): перекладывание игрок применяет сразу и отправляет
/// командой, подбор и выброс - только запросом, результат приходит снимком инвентаря и изменениями предметов мира.
/// Управление: 1-9 - ячейка панели, E - подобрать, Q - выбросить один предмет (Ctrl+Q - стопку),
/// R - использовать выбранный предмет (съесть или поставить в мир; под прицелом поставленный огонь, а выбрано
/// топливо - подкинуть), Tab - рюкзак (курсор свободен; перекладывание мышью - InventoryHand.as, изготовление -
/// CraftingHud.as). Выбранный предмет с holdable игрок держит в руке (HeldItem.as), горящий в руке прогорает.
/// Поставленный предмет - постройка: греет, ускоряет сон, горит (Items.json); выброшенный только лежит.
/// Вода гасит огонь: горящий поставленный предмет в воде гасит сервер по запросу любого видящего его игрока (у сервера
/// нет террейна), горящий в воде не ставится. Факел в руке под водой не горит, а погружение горящего гасит его насовсем.
/// R с предметом, который кипятится (фляга воды), на горящий огонь с boilFuel - кипячение за счёт его топлива.
/// Пока игрок спит или мертв (PlayerVitals), действий нет.
/// Консоль: give <предмет>[:содержимое] [число].

namespace PlayerItems
{
    /// Выставляет PlayerInventory каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    PlayerInventory@ local;

    /// вид предмета мира: нет (сгорел), обычный, горящий
    const int VISUAL_NONE = 0;
    const int VISUAL_UNLIT = 1;
    const int VISUAL_LIT = 2;

    bool IsInventoryOpen()
    {
        return local !is null && local.IsOpen();
    }

    bool Handle(NetworkMessage@ message)
    {
        return local !is null && local.Handle(message);
    }

    /// вид подсказки (Prompt::Update)
    const int PROMPT_PICK_UP = 0;
    const int PROMPT_NOTE = 1;
    const int PROMPT_FIRE = 2;
    const int PROMPT_FILL = 3;
    const int PROMPT_EAT = 4;
    const int PROMPT_DRINK = 5;
    const int PROMPT_IN_WATER = 6;
    const int PROMPT_PLACE_LIT = 7;
    const int PROMPT_PLACE = 8;
    const int PROMPT_EMPTY_POT = 9;
    const int PROMPT_KNAP = 10;
    const int PROMPT_MOLD = 11;
    const int PROMPT_VESSEL = 12;
}

/// Текст подсказки и состояние, из которого он собран: склейка строк аллоцирует, поэтому текст собирается заново,
/// только когда состояние или язык меняются
class Prompt
{
    String text;

    private int m_kind = -1;
    private uint m_item = 0;
    private uint m_count = 0;
    private int m_percent = 0;
    private int m_selected = -1;
    private uint m_texts = 0;

    /// true - состояние сменилось, text нужно собрать заново
    bool Update(int kind, uint item, uint count, int percent, int selected)
    {
        const uint texts = Knowledge::GetTextRevision();
        if (kind == m_kind && item == m_item && count == m_count && percent == m_percent && selected == m_selected && texts == m_texts)
            return false;

        m_kind = kind;
        m_item = item;
        m_count = count;
        m_percent = percent;
        m_selected = selected;
        m_texts = texts;
        return true;
    }

    void Clear()
    {
        m_kind = -1;
        if (!text.empty())
            text = "";
    }
}

class PlayerInventory : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<GameObject> camera;
    EntityRef<GameObject> solarSystem;

    /// дальность подбора и выброса, м
    float reach = 3.0f;
    /// на сколько луч взгляда может пройти мимо предмета, чтобы его подобрать, м
    float pickRadius = 0.35f;
    /// половина стороны площадки без травы под лежащим предметом и дальность, на которой она есть, м
    float droppedFootprint = 0.3f;
    float droppedFootprintDistance = 25.0f;
    /// Взгляд не упирается в поверхность: предмет падает из точки на этой доле reach впереди, луч вниз до dropDepth
    float dropForward = 0.6f;
    float dropDepth = 4.0f;
    /// круче этого (косинус угла с "вверх" игрока) предмет не лежит и падает к подножию
    float minDropSlope = 0.6f;
    /// огонь поставленного предмета - на такой высоте над точкой, где он стоит, м; в воде он гаснет
    float flameHeight = 0.2f;
    /// раз в столько секунд горящие предметы мира проверяются на воду
    float floodCheckInterval = 0.5f;

    private Inventory m_inventory;
    private uint m_selected = 0;
    /// растет при каждом изменении ячеек или выбора: HUD перерисовывает ячейки только после него
    private uint m_revision = 0;
    /// перекладывания, применённые у себя и ещё не отправленные (SendMoves)
    private Vector<InventoryMove> m_moves;
    /// номер последнего отправленного InventoryMoveCommand
    private uint m_change = 0;
    private bool m_isOpen = false;
    private bool m_isInGame = false;

    /// тело, на предметы которого подписан игрок; m_isSubscribed - запрос отправлен
    private String m_body;
    private CelestialBody@ m_bodyHandle;
    private bool m_isSubscribed = false;
    private Vector<WorldItem> m_worldItems;
    private uint m_worldRevision = 0;
    /// нативный объект: временный LayerMask() создавался бы в куче на каждый луч
    private LayerMask m_anyLayers;
    /// вид m_worldItems[i] (GetVisualState): пересоздается, когда огонь гаснет или разгорается
    private Vector<int> m_visualStates;
    /// индекс описания m_worldItems[i] и выбранной ячейки (Items::GetAt), -1 - нет
    private Vector<int> m_worldDefinitions;
    private int m_selectedDefinition = -1;
    /// блики над лежащими предметами
    private ItemGlints m_glints;
    /// индекс в m_worldItems предмета, на который смотрит игрок; -1 - нет
    private int m_target = -1;

    /// предмет в руке прогорает: сколько секунд игрового времени уже горит m_burningItem
    private String m_burningItem;
    private float m_heldBurned = 0.0f;
    private double m_lastGameTime = -1.0;
    /// рука с предметом под водой: факел в ней не горит
    private bool m_isHandUnderwater = false;
    private HeldItem@ m_held;

    private float m_floodCheckTimer = 0.0f;
    /// огонь под прицелом в воде: топливо и кипячение не предлагаются
    private bool m_isTargetFlooded = false;

    /// подсказки GetPrompt и GetUsePrompt
    private Prompt m_prompt;
    private Prompt m_usePrompt;

    /// Вид предметов мира - дети контейнера с именами GetVisualName. Контейнер стоит в центре опорного тела
    private GameObject@ m_container;
    private CelestialSystem@ m_system;

    void Awake()
    {
        GameObject@ systemObject = solarSystem.get();
        if (systemObject !is null)
            systemObject.GetComponent(@m_system);
        gameObject.GetComponent(@m_held);

        /// после перезагрузки скриптов хендл потерян: вид предметов строится заново в новом контейнере
        @m_container = null;
        @PlayerItems::local = this;

        /// описания после перезагрузки скриптов загружаются заново: индексы прежнего экземпляра могли устареть
        RefreshDefinitions();

        ConsoleCommands::Register("give", "give <item>[:content] [count [fresh]]", "put items into the inventory, pot:water - a filled vessel", this);
        ConsoleCommands::Register("craft", "craft <recipe>", "craft an item from the inventory", this);
        ConsoleCommands::Register("use", "use <item>", "use an item from the inventory: eat, place, fill", this);
        ConsoleCommands::Register("inventory", "inventory", "items in the inventory", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);

        if (PlayerItems::local is this)
            @PlayerItems::local = null;
    }

    /// ------------------------------------------ для InventoryHud ------------------------------------------

    bool IsOpen() const
    {
        return m_isOpen;
    }

    /// Рюкзак открывается и закрывается вместе с работающим блоком (BlocksView.as)
    void SetOpen(bool isOpen)
    {
        m_isOpen = isOpen;
    }

    /// Между инвентарём и открытым блоком. false - ничего не изменилось
    bool Transfer(BlockRecord& record, const BuildPartDefinition@ definition, uint from, uint to, uint count)
    {
        SendMoves();
        if (!record.Transfer(definition, m_inventory, from, to, count))
            return false;
        OnSlotsChanged();
        return true;
    }

    /// -1 - предмета нет
    int FindSlot(const String&in item) const
    {
        for (uint i = 0; i < m_inventory.slots.size(); ++i) {
            if (m_inventory.slots[i].item == item)
                return int(i);
        }
        return -1;
    }

    /// Выбранное в панели топливо, пусто - выбрано другое
    String GetSelectedFuelId() const
    {
        ItemDefinition@ fuel = GetSelectedFuel();
        return fuel is null ? "" : fuel.id;
    }

    uint GetSelected() const
    {
        return m_selected;
    }

    uint GetRevision() const
    {
        return m_revision;
    }

    uint GetWorldItemsCount() const
    {
        return m_worldItems.size();
    }

    /// id лежащего предмета по близости к игроку, 0 - столько их рядом нет
    uint GetNearItem(uint index) const
    {
        return m_glints.GetItem(index);
    }

    /// Предмет мира: место относительно центра опорного тела (GetBodyOrigin), "вверх" и число. hint - индекс, под которым
    /// предмет был найден раньше. Возвращает индекс предмета, -1 - такого нет
    int GetWorldItem(uint id, int hint, FVector3&out position, FVector3&out up, uint&out count) const
    {
        int index = hint;
        if (index < 0 || uint(index) >= m_worldItems.size() || m_worldItems[uint(index)].id != id)
            index = FindWorldItem(id);
        if (index < 0)
            return -1;

        const WorldItem@ item = m_worldItems[uint(index)];
        position = item.position;
        up = item.up;
        count = item.count;
        return index;
    }

    String DescribeWorldItem(uint id) const
    {
        const int index = FindWorldItem(id);
        return index < 0 ? "" : DescribeStack("hud.stack", m_worldItems[uint(index)]);
    }

    /// Растёт, когда у лежащих предметов меняется описание (DescribeWorldItem)
    uint GetWorldRevision() const
    {
        return m_worldRevision;
    }

    private String DescribeStack(const String&in message, const WorldItem@ item) const
    {
        return Localization::Get(message, "item", Items::GetNameLink(item.item, item.data), "count", "" + item.count, "state",
            ItemStates::GetId(item.data));
    }

    /// Площадки предметов, под которыми не растёт трава; player - относительно центра тела. Лежащим площадка нужна, чтобы
    /// их было видно, и только рядом с игроком
    void CollectFootprints(StructureFootprints@ footprints, const FVector3&in player) const
    {
        for (uint i = 0; i < m_worldItems.size(); ++i) {
            ItemDefinition@ definition = GetWorldDefinition(i);
            if (definition is null)
                continue;

            const float size = m_worldItems[i].isPlaced ? definition.footprint : droppedFootprint;
            const float distance = (m_worldItems[i].position - player).Length();
            if (size <= 0.0f || (!m_worldItems[i].isPlaced && distance > droppedFootprintDistance))
                continue;

            footprints.Add(m_worldItems[i].position, Items::GetSurfaceRotation(m_worldItems[i].up, m_worldItems[i].yaw), size, size, distance);
        }
    }

    uint GetSlotsCount() const
    {
        return m_inventory.slots.size();
    }

    String GetSlotItem(uint slot) const
    {
        if (!m_inventory.IsValidSlot(slot))
            return "";
        return m_inventory.slots[slot].item;
    }

    /// null - нет такой ячейки
    const ItemStack@ GetSlotStack(uint slot) const
    {
        if (!m_inventory.IsValidSlot(slot))
            return null;
        return m_inventory.slots[slot];
    }

    /// Инструмент в руке (GetHeldDefinition) применён uses раз: износ сразу у себя и командой серверу.
    /// Сломавшийся исчезает, о поломке сообщает сервер
    void UseHeldTool(uint uses)
    {
        ItemDefinition@ held = GetHeldDefinition();
        if (held is null || held.durability == 0)
            return;

        ToolUseCommand command;
        command.slot = m_selected;
        command.item = held.id;
        command.uses = uses;

        m_inventory.Wear(m_selected, uses);
        OnSlotsChanged();

        Session::Send(command);
    }

    /// Убирает count штук item сразу у себя и командой серверу. Все или ничего: false - столько нет
    bool Spend(const String&in item, uint count)
    {
        if (!m_isSubscribed || !m_inventory.Remove(item, count))
            return false;

        OnSlotsChanged();

        ItemSpendCommand command;
        command.item = item;
        command.count = count;

        Session::Send(command);
        return true;
    }

    /// Качество вещи, которая выйдет по рецепту из того, что есть
    ItemData GetCraftQuality(const Recipe@ recipe) const
    {
        return recipe.GetQuality(m_inventory);
    }

    /// Форма сделанной руками вещи в руке (ItemForms), пусто - нет
    String GetHeldForm() const
    {
        return GetHeldDefinition() is null ? "" : m_inventory.slots[m_selected].data.GetText(ItemKeys::FORM);
    }

    /// Что в посуде в руке (Contents.as), пусто - ничего
    String GetHeldContent() const
    {
        return GetHeldDefinition() is null ? "" : m_inventory.slots[m_selected].data.GetText(ItemKeys::CONTENT);
    }

    /// Во сколько раз меньше ударов нужно инструментом в руке
    float GetHeldToolSpeed() const
    {
        ItemDefinition@ held = GetHeldDefinition();
        return held is null ? 1.0f : Items::GetToolSpeed(held, m_inventory.slots[m_selected].data);
    }

    /// Одна штука item ушла в ручную работу: сразу у себя и командой серверу. false - её нет
    bool SpendOnHandwork(const String&in item)
    {
        if (!m_isSubscribed || !m_inventory.Remove(item, 1))
            return false;

        OnSlotsChanged();

        HandworkSpendCommand command;
        command.item = item;

        Session::Send(command);
        return true;
    }

    /// Сделанная руками вещь - серверу в рюкзак; не поместившаяся ляжет под взглядом, а если там нет поверхности - у ног
    void SendHandwork(const String&in item, const ItemData&in itemData)
    {
        if (!m_isSubscribed)
            return;

        FVector3 position;
        FVector3 up;
        if (!FindDropPoint(position, up)) {
            position = gameObject.GetTransform().GetGlobalTranslation();
            up = gameObject.GetTransform().TransformDirection(FVector3(0.0f, 1.0f, 0.0f));
        }

        HandworkYieldCommand command;
        command.body = m_body;
        command.position = position - GetBodyOrigin();
        command.up = up;
        command.item = item;
        command.data = itemData;

        Session::Send(command);
    }

    /// Выкопанное - серверу в рюкзак; не поместившееся ляжет в мировую точку position
    void SendYield(const Vector<String>&in items, const Vector<uint>&in counts, const FVector3&in position, const FVector3&in up)
    {
        if (!m_isSubscribed || items.size() == 0)
            return;

        TerrainYieldCommand command;
        command.body = m_body;
        command.position = position - GetBodyOrigin();
        command.up = up;
        command.items = items;
        command.counts = counts;

        Session::Send(command);
    }

    /// При себе есть предмет, который обжигает (Heat.as)
    bool HasHotItem() const
    {
        for (uint i = 0; i < m_inventory.slots.size(); ++i) {
            if (!m_inventory.slots[i].data.IsEmpty() && Heat::IsHot(m_inventory.slots[i].data))
                return true;
        }
        return false;
    }

    uint CountItem(const String&in item) const
    {
        return m_inventory.Count(item);
    }

    /// Подсказка под прицелом, пусто - нет
    const String& GetPrompt()
    {
        if (m_target < 0) {
            m_prompt.Clear();
            return m_prompt.text;
        }

        const WorldItem@ item = m_worldItems[uint(m_target)];
        ItemDefinition@ definition = GetWorldDefinition(uint(m_target));
        if (definition !is null && item.isPlaced && definition.IsBurnable()) {
            UpdateFirePrompt(item, definition);
            return m_prompt.text;
        }

        if (definition !is null && item.isPlaced && definition.isFixed) {
            if (!m_prompt.Update(PlayerItems::PROMPT_NOTE, item.id, 0, 0, -1))
                return m_prompt.text;

            if (definition.isReadable)
                m_prompt.text = Localization::Get("hud.read");
            else
                m_prompt.text = Items::DescribeNote(item.item, item.note);
            return m_prompt.text;
        }

        if (item.isPlaced && Vessels::IsStanding(definition)) {
            UpdateVesselPrompt(item, definition);
            return m_prompt.text;
        }

        if (m_prompt.Update(PlayerItems::PROMPT_PICK_UP, item.id, item.count, int(ItemStates::GetMask(item.data)), int(m_worldRevision)))
            m_prompt.text = DescribeStack("hud.pick_up", item);
        return m_prompt.text;
    }

    bool HasTarget() const
    {
        return m_target >= 0;
    }

    /// E сейчас - предмету под прицелом: подобрать, прочитать, открыть
    bool TakesUseKey() const
    {
        if (m_target < 0)
            return false;
        const ItemDefinition@ definition = GetWorldDefinition(uint(m_target));
        return definition is null || !m_worldItems[uint(m_target)].isPlaced || (!definition.IsBurnable() && (!definition.isFixed || definition.isReadable));
    }

    /// Вазон (Vessels.as): что в нём и что сделает посуда в выбранной ячейке
    private void UpdateVesselPrompt(const WorldItem@ item, ItemDefinition@ definition)
    {
        const bool isWater = Vessels::IsWater(item.data);
        const uint sips = isWater ? Vessels::GetLeft(definition, item.data) : 0;
        if (!m_prompt.Update(PlayerItems::PROMPT_VESSEL, item.id, sips, int(m_revision), int(m_worldRevision)))
            return;

        const int pouring = GetPouring(item);
        const String heldName = GetSelectedDefinition() is null ? "" : GetSelectedName();
        const String message = isWater ? (pouring > 0 ? "hud.vessel_water_in" : (pouring < 0 ? "hud.vessel_water_out" : "hud.vessel_water"))
            : (pouring > 0 ? "hud.storage_pour_in" : "hud.storage");
        m_prompt.text = Localization::Get(message, "item", Items::GetNameLink(item.item, item.data), "count", "" + sips, "held", heldName);
    }

    /// Предмет выбранной ячейки с тем, что в нём, значением подстановки. Ячейка не пуста
    private String GetSelectedName() const
    {
        return Items::GetNameLink(m_inventory.slots[m_selected].item, m_inventory.slots[m_selected].data);
    }

    /// Куда польётся вода, если использовать выбранную посуду на вазоне item: 1 - в него, -1 - из него, 0 - никуда
    private int GetPouring(const WorldItem@ item) const
    {
        if (!m_inventory.IsValidSlot(m_selected) || m_inventory.slots[m_selected].IsEmpty() || !item.content.IsEmpty())
            return 0;

        ItemStack held = m_inventory.slots[m_selected];
        ItemStack vessel;
        vessel.item = item.item;
        vessel.count = 1;
        vessel.data = item.data;
        return Vessels::Pour(held, vessel) ? 1 : (Vessels::Pour(vessel, held) ? -1 : 0);
    }

    private void RequestVessel(uint id, bool isDrinking)
    {
        SendMoves();

        StandingVesselRequest request;
        request.id = id;
        request.slot = m_selected;
        request.isDrinking = isDrinking;

        Session::Send(request);
    }

    /// Поставленное хранилище id; null - такого нет. Содержимое - в record
    BuildPartDefinition@ GetStorage(uint id, BlockRecord& record) const
    {
        const int index = FindWorldItem(id);
        if (index < 0 || !m_worldItems[uint(index)].isPlaced)
            return null;

        BuildPartDefinition@ storage = Vessels::GetStorage(GetWorldDefinition(uint(index)), m_worldItems[uint(index)].data);
        if (storage !is null)
            Vessels::OpenRecord(m_worldItems[uint(index)], storage, record);
        return storage;
    }

    /// Мировое положение предмета id. false - такого нет
    bool GetWorldItemPosition(uint id, FVector3&out position) const
    {
        const int index = FindWorldItem(id);
        if (index < 0)
            return false;
        position = GetBodyOrigin() + m_worldItems[uint(index)].position;
        return true;
    }

    /// Расстояние до воды под прицелом (WaterSystem опорного тела) не дальше reach и не за поверхностью; -1 - воды нет
    float GetWaterDistance()
    {
        GameObject@ cameraObject = camera.get();
        WaterSystem@ water = GetWaterSystem();
        if (cameraObject is null || water is null)
            return -1.0f;

        Transform@ cameraTransform = cameraObject.GetTransform();
        const FVector3 origin = cameraTransform.GetGlobalTranslation();
        const FVector3 direction = cameraTransform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));

        /// луч по воде дешевле физического: заслонение поверхностью проверяется, только когда вода в досягаемости
        const float distance = water.RayCast(origin, direction, reach);
        if (distance < 0.0f)
            return distance;

        FVector3 position;
        FVector3 normal;
        if (CastSurface(origin, direction, reach, position, normal) && (position - origin).Length() + 0.05f < distance)
            return -1.0f;

        return distance;
    }

    private WaterSystem@ GetWaterSystem()
    {
        return PlanetWater::Find(m_system);
    }

    /// Горящий не подбирается: вместо [E] - запас топлива и [R], если выбрано топливо
    private void UpdateFirePrompt(const WorldItem@ item, ItemDefinition@ definition)
    {
        const double now = GameClock::Instance().GetTime();
        const float level = Items::GetFuelLevel(item, definition, now);
        ItemDefinition@ fuel = definition.burnsAway ? null : GetSelectedFuel();
        const bool isBoilable = fuel is null && definition.boilFuel > 0.0f && IsSelectedBoilable();
        const bool canBoil = isBoilable && Items::IsBurning(item, now) && item.burnUntil - now >= double(definition.boilFuel);

        const uint flags = uint((m_isTargetFlooded ? 1 : 0) + (canBoil ? 2 : 0));
        const int percent = level > 0.0f ? int(level * 100.0f + 0.5f) : -1;
        if (!m_prompt.Update(PlayerItems::PROMPT_FIRE, item.id, flags, percent, int(m_revision)))
            return;

        const String name = Items::GetNameLink(definition.id);
        if (m_isTargetFlooded) {
            m_prompt.text = Localization::Get("hud.fire_in_water", "item", name);
            return;
        }

        const String text = Localization::Get(level > 0.0f ? "hud.fire" : "hud.fire_out", "item", name, "percent", ItemInfo::FormatPercent(level));
        if (fuel !is null)
            m_prompt.text = Localization::Get("hud.fire_add", "fuel", Items::GetNameLink(fuel.id), "state", text);
        else if (canBoil) {
            const ItemData data = m_inventory.slots[m_selected].data;
            m_prompt.text = Localization::Get(Cooking::IsRaw(data) ? "hud.fire_cook" : "hud.fire_boil", "item", Contents::GetNameLink(data),
                "state", text);
        }
        else if (isBoilable)
            m_prompt.text = Localization::Get("hud.fire_weak", "state", text);
        else
            m_prompt.text = text;
    }

    private ItemDefinition@ GetSelectedDefinition() const
    {
        return Items::GetAt(m_selectedDefinition);
    }

    private ItemDefinition@ GetWorldDefinition(uint index) const
    {
        return Items::GetAt(m_worldDefinitions[index]);
    }

    /// После любого изменения ячеек или выбора
    private void OnSlotsChanged()
    {
        ++m_revision;
        m_selectedDefinition = !m_inventory.IsValidSlot(m_selected) || m_inventory.slots[m_selected].IsEmpty() ? Items::NONE
            : Items::Find(m_inventory.slots[m_selected].item);
    }

    private void RefreshDefinitions()
    {
        m_worldDefinitions.resize(0);
        for (uint i = 0; i < m_worldItems.size(); ++i)
            m_worldDefinitions.pushBack(Items::Find(m_worldItems[i].item));
        OnSlotsChanged();
    }

    /// Содержимое выбранной в панели посуды кипятят или варят
    private bool IsSelectedBoilable() const
    {
        return GetSelectedDefinition() !is null && Cooking::GetHeated(m_inventory.slots[m_selected].data) !is null;
    }

    /// null - выбранный в панели предмет не топливо
    private ItemDefinition@ GetSelectedFuel() const
    {
        ItemDefinition@ definition = GetSelectedDefinition();
        return definition !is null && definition.fuel > 0.0f ? definition : null;
    }

    /// count 0 - вся стопка. Сразу у себя, серверу - вместе с другими перекладываниями кадра (SendMoves).
    /// false - ничего не изменилось
    bool Move(uint from, uint to, uint count)
    {
        if (!m_inventory.Move(from, to, count))
            return false;

        OnSlotsChanged();

        InventoryMove move;
        move.from = from;
        move.to = to;
        move.count = count;
        m_moves.pushBack(move);
        return true;
    }

    /// Рюкзак без панели быстрого доступа
    void Sort()
    {
        m_inventory.Sort(Items::HOTBAR_SIZE);
        OnSlotsChanged();
        SendMoves(true);
    }

    /// Порядок команд важен: вызывается перед любой другой командой, которая меняет инвентарь
    void SendMoves(bool isSorted = false)
    {
        if (m_moves.size() == 0 && !isSorted)
            return;

        ++m_change;

        InventoryMoveCommand command;
        command.moves = m_moves;
        command.isSorted = isSorted;
        command.change = m_change;
        m_moves.clear();

        Session::Send(command);
    }

    /// Предмет в руке (HeldItem.as): выбранный в панели, если его можно держать; пусто - руки свободны
    String GetHeldItem() const
    {
        ItemDefinition@ definition = GetHeldDefinition();
        return definition is null ? "" : definition.id;
    }

    /// Описание предмета в руке (GetHeldItem) без копирования его id; null - руки свободны
    ItemDefinition@ GetHeldDefinition() const
    {
        if (!m_isInGame || Vitals::IsIncapacitated())
            return null;

        ItemDefinition@ definition = GetSelectedDefinition();
        if (definition is null || !definition.isHoldable)
            return null;

        return definition;
    }

    /// Сколько градусов добавляет предмет в руке
    float GetHeldHeat() const
    {
        ItemDefinition@ definition = GetHeldDefinition();
        if (definition is null || (definition.heldBurnTime > 0.0f && m_isHandUnderwater))
            return 0.0f;
        return definition.heldHeat;
    }

    /// Предмет в руке горит (HeldItem.as показывает огонь): горящий в руке и не под водой
    bool IsHeldLit() const
    {
        ItemDefinition@ definition = GetHeldDefinition();
        return definition !is null && definition.heldBurnTime > 0.0f && !m_isHandUnderwater;
    }

    /// Предметом в руке сейчас можно разжечь печь
    bool IsHeldIgniter() const
    {
        return IsHeldLit() && GetHeldDefinition().isIgniter;
    }

    /// Подсказка использования выбранного предмета, пусто - его нельзя использовать
    const String& GetUsePrompt()
    {
        const ItemDefinition@ definition = m_isOpen ? null : GetSelectedDefinition();
        int percent = 0;
        const int kind = definition is null ? -1 : GetUseKind(definition, percent);
        if (kind < 0) {
            m_usePrompt.Clear();
            return m_usePrompt.text;
        }

        if (!m_usePrompt.Update(kind, 0, 0, percent, int(m_revision)))
            return m_usePrompt.text;

        const String name = GetSelectedName();
        const ItemData data = m_inventory.slots[m_selected].data;
        /// едят и пьют содержимое, а не посуду
        const String meal = Contents::IsEmpty(data) ? name : Contents::GetNameLink(data);
        if (kind == PlayerItems::PROMPT_FILL)
            m_usePrompt.text = Localization::Get("hud.use_fill", "item", Items::GetNameLink(definition.id));
        else if (kind == PlayerItems::PROMPT_EAT)
            m_usePrompt.text = Localization::Get("hud.use_eat", "item", meal);
        else if (kind == PlayerItems::PROMPT_DRINK)
            m_usePrompt.text = Localization::Get("hud.use_drink", "item", meal);
        else if (kind == PlayerItems::PROMPT_EMPTY_POT)
            m_usePrompt.text = Localization::Get("hud.use_empty_pot");
        else if (kind == PlayerItems::PROMPT_KNAP)
            m_usePrompt.text = Localization::Get("knapping.use", "item", name);
        else if (kind == PlayerItems::PROMPT_MOLD)
            m_usePrompt.text = Localization::Get("pottery.use", "item", name);
        else if (kind == PlayerItems::PROMPT_IN_WATER)
            m_usePrompt.text = Localization::Get("hud.use_in_water", "item", name);
        else if (kind == PlayerItems::PROMPT_PLACE_LIT)
            m_usePrompt.text = Localization::Get("hud.use_place_lit", "item", name, "percent", "" + percent);
        else
            m_usePrompt.text = Localization::Get("hud.use_place", "item", name);
        return m_usePrompt.text;
    }

    /// Что сделает R с выбранным предметом (PlayerItems::PROMPT_FILL и другие), -1 - ничего. percent - сколько осталось
    /// гореть факелу в руке
    private int GetUseKind(const ItemDefinition@ definition, int& percent)
    {
        const ItemStack@ stack = m_inventory.slots[m_selected];
        if (Vessels::CanFill(definition, stack.data) && GetWaterDistance() >= 0.0f)
            return PlayerItems::PROMPT_FILL;
        if (Cooking::IsRaw(stack.data))
            return PlayerItems::PROMPT_EMPTY_POT;
        if (definition.isKnappable)
            return PlayerItems::PROMPT_KNAP;
        if (definition.isMoldable)
            return PlayerItems::PROMPT_MOLD;
        if (definition.isPlaceable) {
            if (definition.IsBurnable() && IsDropPointFlooded())
                return PlayerItems::PROMPT_IN_WATER;
            if (definition.heldBurnTime > 0.0f && GetHeldDefinition() is definition) {
                percent = int(GetHeldFuelLevel(definition) * 100.0f + 0.5f);
                return PlayerItems::PROMPT_PLACE_LIT;
            }
            return PlayerItems::PROMPT_PLACE;
        }

        const ItemConsumed serving = Cooking::GetServing(stack.item, stack.data);
        if (serving.food > 0.0f)
            return PlayerItems::PROMPT_EAT;
        return serving.water > 0.0f ? PlayerItems::PROMPT_DRINK : -1;
    }

    /// Точка, куда лег бы предмет, под водой
    private bool IsDropPointFlooded()
    {
        WaterSystem@ water = GetWaterSystem();
        FVector3 position;
        FVector3 up;
        if (water is null || !FindDropPoint(position, up))
            return false;
        return water.IsUnderwater(position + up * flameHeight);
    }

    /// Доля несгоревшего у предмета в руке: прогорает m_burningItem, сменился - начнет с полного
    private float GetHeldFuelLevel(const ItemDefinition@ definition) const
    {
        if (!(definition.id == m_burningItem))
            return 1.0f;
        return Math::Clamp(1.0f - m_heldBurned / definition.heldBurnTime, 0.0f, 1.0f);
    }

    /// Съедобный предмет съедается (результат приходит от сервера), ставящийся - ставится под прицел,
    /// наполняемый (фляга) - наполняется, если под прицелом вода, из горшка с несваренной едой она вынимается, от камня
    /// начинают откалывать куски, из глины - лепить
    void Use(uint slot)
    {
        if (!m_inventory.IsValidSlot(slot) || m_inventory.slots[slot].IsEmpty())
            return;

        ItemDefinition@ definition = Items::Get(m_inventory.slots[slot].item);
        if (definition is null)
            return;

        if (definition.isKnappable) {
            if (HasKnapper())
                Knapping::Begin(definition.id);
            else if (Vitals::local !is null)
                Vitals::local.Notify(Localization::Get("knapping.need_hammer"));
            return;
        }

        if (definition.isMoldable) {
            Pottery::Begin(definition.id);
            return;
        }

        if (Vessels::CanFill(definition, m_inventory.slots[slot].data) && GetWaterDistance() >= 0.0f) {
            ItemFillRequest fill;
            fill.slot = slot;

            Session::Send(fill);
            return;
        }

        if (definition.isPlaceable) {
            if (!definition.IsBurnable() || !IsDropPointFlooded())
                Drop(slot, 1, true);
            return;
        }

        if (!Cooking::IsEdible(m_inventory.slots[slot].item, m_inventory.slots[slot].data) && !Cooking::IsRaw(m_inventory.slots[slot].data))
            return;

        ItemUseRequest request;
        request.slot = slot;

        Session::Send(request);
    }

    /// Есть чем откалывать куски от камня (Items.json: knapper)
    private bool HasKnapper() const
    {
        for (uint i = 0; i < m_inventory.slots.size(); ++i) {
            const ItemDefinition@ definition = Items::Get(m_inventory.slots[i].item);
            if (definition !is null && definition.isKnapper)
                return true;
        }
        return false;
    }

    /// Сколько штук каждого предмета в инвентаре, по индексам Items::Find; посуда с содержимым не в счёт
    void CollectCounts(Vector<uint>& counts) const
    {
        counts.clear();
        for (uint i = 0; i < Items::GetCount(); ++i)
            counts.pushBack(0);

        for (uint i = 0; i < m_inventory.slots.size(); ++i) {
            const int index = Items::Find(m_inventory.slots[i].item);
            if (index >= 0 && Contents::IsEmpty(m_inventory.slots[i].data))
                counts[uint(index)] += m_inventory.slots[i].count;
        }
    }

    void RequestCraft(const String&in recipe, uint count = 1)
    {
        SendMoves();
        Sounds::Play("craft", 0.6f);

        CraftRequest request;
        request.recipe = recipe;
        request.count = count;

        Session::Send(request);
    }

    /// Весь инвентарь ложится на землю вокруг игрока (смерть). Точки - по спирали, каждая опущена лучом на поверхность
    void DropAll()
    {
        if (!m_isSubscribed)
            return;

        uint stacks = 0;
        for (uint i = 0; i < m_inventory.slots.size(); ++i) {
            if (!m_inventory.slots[i].IsEmpty())
                ++stacks;
        }
        if (stacks == 0)
            return;

        Transform@ transform = gameObject.GetTransform();
        const FVector3 center = transform.GetGlobalTranslation();
        const FVector3 up = transform.TransformDirection(FVector3(0.0f, 1.0f, 0.0f));
        const FVector3 right = transform.TransformDirection(FVector3(1.0f, 0.0f, 0.0f));
        const FVector3 forward = transform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));
        const FVector3 bodyOrigin = GetBodyOrigin();

        InventoryDropAllRequest request;
        request.body = m_body;

        for (uint i = 0; i < stacks; ++i) {
            /// золотой угол: соседние стопки не ложатся друг на друга
            const float angle = float(i) * 2.3999632f;
            const float radius = 0.6f + 0.35f * Math::Sqrt(float(i));
            const FVector3 point = center + (right * Math::Cos(angle) + forward * Math::Sin(angle)) * radius;

            FVector3 position;
            FVector3 normal;
            if (!CastSurface(point + up * 1.5f, -up, dropDepth + 1.5f, position, normal))
                continue;

            request.positions.pushBack(position - bodyOrigin);
            request.ups.pushBack(normal);
        }

        if (request.positions.size() == 0) {
            request.positions.pushBack(center - bodyOrigin);
            request.ups.pushBack(up);
        }

        Session::Send(request);
    }

    /// Сколько градусов добавляют греющие поставленные предметы (Items.json: heat, heatRadius) в точке
    float GetHeatAt(const FVector3&in position)
    {
        const FVector3 bodyOrigin = GetBodyOrigin();
        const double now = GameClock::Instance().GetTime();
        float heat = 0.0f;

        for (uint i = 0; i < m_worldItems.size(); ++i) {
            ItemDefinition@ definition = GetWorldDefinition(i);
            if (definition is null || definition.heat <= 0.0f || definition.heatRadius <= 0.0f || !IsWorking(i, definition, now))
                continue;

            const FVector3 source = bodyOrigin + m_worldItems[i].position + m_worldItems[i].up * 0.25f;
            const float closeness = 1.0f - (source - position).Length() / definition.heatRadius;
            if (closeness > 0.0f && (Structures::local is null || !Structures::local.HasWallBetween(position, source, 0, 0)))
                heat += definition.heat * closeness * closeness * (3.0f - 2.0f * closeness);
        }

        return heat;
    }

    /// Места горящих поставленных предметов в мире
    void CollectFires(Vector<FVector3>& positions) const
    {
        const FVector3 bodyOrigin = GetBodyOrigin();
        for (uint i = 0; i < m_worldItems.size(); ++i) {
            if (m_visualStates[i] == PlayerItems::VISUAL_LIT)
                positions.pushBack(bodyOrigin + m_worldItems[i].position);
        }
    }

    /// Сколько жара дают поставленные предметы в помещении игрока; structure - его постройка
    float GetRoomHeat(const ShelterView@ shelter, const Structure@ structure)
    {
        const FVector3 bodyOrigin = GetBodyOrigin();
        const double now = GameClock::Instance().GetTime();
        float heat = 0.0f;

        for (uint i = 0; i < m_worldItems.size(); ++i) {
            ItemDefinition@ definition = GetWorldDefinition(i);
            if (definition is null || definition.heat <= 0.0f || !IsWorking(i, definition, now))
                continue;
            if (shelter.IsInRoom(structure, bodyOrigin + m_worldItems[i].position + m_worldItems[i].up * 0.25f))
                heat += definition.heat;
        }
        return heat;
    }

    /// Во сколько раз быстрее восстанавливается бодрость во сне в точке (Items.json: restBonus, restRadius)
    float GetRestBonusAt(const FVector3&in position)
    {
        const FVector3 bodyOrigin = GetBodyOrigin();
        const double now = GameClock::Instance().GetTime();
        float bonus = 1.0f;

        for (uint i = 0; i < m_worldItems.size(); ++i) {
            ItemDefinition@ definition = GetWorldDefinition(i);
            if (definition is null || definition.restBonus <= bonus || !IsWorking(i, definition, now))
                continue;

            if ((bodyOrigin + m_worldItems[i].position - position).Length() <= definition.restRadius)
                bonus = definition.restBonus;
        }

        return bonus;
    }

    /// Поставленный предмет действует (греет, ускоряет сон): негорючий - всегда, горючий - пока горит
    private bool IsWorking(uint index, const ItemDefinition@ definition, double now) const
    {
        const WorldItem@ item = m_worldItems[index];
        return item.isPlaced && (!definition.IsBurnable() || now < item.burnUntil);
    }

    /// count 0 - вся стопка; isPlaced - поставить один предмет
    void Drop(uint slot, uint count, bool isPlaced = false)
    {
        if (!m_isSubscribed || !m_inventory.IsValidSlot(slot) || m_inventory.slots[slot].IsEmpty())
            return;

        FVector3 position;
        FVector3 up;
        if (!FindDropPoint(position, up))
            return;

        SendMoves();

        ItemDropRequest request;
        request.slot = slot;
        request.count = count;
        request.body = m_body;
        request.position = position - GetBodyOrigin();
        request.up = up;
        request.isPlaced = isPlaced;

        Session::Send(request);
    }

    /// ------------------------------------------ обновление ------------------------------------------

    void Update(float dt)
    {
        @PlayerItems::local = this;

        if (!UpdateInGame())
            return;

        UpdateSubscription();
        UpdateContainer(dt);

        const double now = GameClock::Instance().GetTime();
        UpdateVisualStates(now);
        UpdateHandWater();
        UpdateHeldBurn(now);
        UpdateFloodedFires(dt, now);

        Input@ input = Input::Instance();
        if (input.IsKeyboardCaptured() || PlayerControl::IsBlocked()) {
            m_isOpen = m_isOpen && !PlayerControl::IsBlocked();
            m_target = -1;
            return;
        }

        if (input.GetKeyDown(KeyCode::Tab))
            m_isOpen = !m_isOpen;
        else if (m_isOpen && input.GetKeyDown(KeyCode::Escape))
            m_isOpen = false;

        /// Ctrl+цифра - телепорт (PlanetPlayer), цифра над ячейкой - перекладывание (InventoryHand.as)
        if (!input.GetKey(KeyCode::LCtrl) && (!m_isOpen || InventoryPick::hovered < 0))
            SelectByKeys(input);

        if (m_isOpen) {
            m_target = -1;
            return;
        }

        UpdateTarget(now);

        ItemDefinition@ target = null;
        if (m_target >= 0)
            @target = GetWorldDefinition(uint(m_target));
        const bool isTargetFire = target !is null && m_worldItems[uint(m_target)].isPlaced && target.IsBurnable();
        m_isTargetFlooded = isTargetFire && IsFireFlooded(m_worldItems[uint(m_target)]);
        const bool canFeedTarget = isTargetFire && !m_isTargetFlooded;
        const bool isTargetFixed = target !is null && m_worldItems[uint(m_target)].isPlaced && target.isFixed;

        const bool isTargetVessel = target !is null && m_worldItems[uint(m_target)].isPlaced && Vessels::IsStanding(target);
        if (input.GetKeyDown(KeyCode::E) && isTargetVessel && !input.GetKey(KeyCode::LShift)) {
            if (Vessels::IsWater(m_worldItems[uint(m_target)].data))
                RequestVessel(m_worldItems[uint(m_target)].id, true);
            else if (Blocks::local !is null)
                Blocks::local.Open(Blocks::WORLD_GRID, m_worldItems[uint(m_target)].id);
        }
        else if (input.GetKeyDown(KeyCode::E) && m_target >= 0 && !isTargetFire) {
            if (!isTargetFixed)
                RequestPickup(m_worldItems[uint(m_target)].id);
            else if (target.isReadable)
                RequestRead(m_worldItems[uint(m_target)]);
        }

        if (input.GetKeyDown(KeyCode::Q))
            Drop(m_selected, input.GetKey(KeyCode::LCtrl) ? 0 : 1);

        if (input.GetKeyDown(KeyCode::R)) {
            if (Building::FeedFurnace())
                return;
            if (canFeedTarget && !target.burnsAway && GetSelectedFuel() !is null)
                RequestFuel(m_worldItems[uint(m_target)].id, m_selected);
            else if (canFeedTarget && target.boilFuel > 0.0f && IsSelectedBoilable())
                RequestBoil(m_worldItems[uint(m_target)].id, m_selected);
            else if (isTargetVessel && GetPouring(m_worldItems[uint(m_target)]) != 0)
                RequestVessel(m_worldItems[uint(m_target)].id, false);
            else
                Use(m_selected);
        }
    }

    /// Рука (HeldItem.as) под водой. Горящий в руке, ушедший под воду, гаснет насовсем: сервер убирает одну штуку
    private void UpdateHandWater()
    {
        WaterSystem@ water = GetWaterSystem();
        const bool isUnderwater = water !is null && m_held !is null && water.IsUnderwater(m_held.GetHandPosition());

        if (isUnderwater && !m_isHandUnderwater && IsHeldLit()) {
            ItemBurnRequest request;
            request.slot = m_selected;
            request.item = GetHeldItem();
            request.count = 1;

            Session::Send(request);

            m_heldBurned = 0.0f;
            if (Vitals::local !is null)
                Vitals::local.Notify(Localization::Get("notice.went_out", "item", Items::GetNameLink(request.item)));
        }

        m_isHandUnderwater = isUnderwater;
    }

    private bool IsFireFlooded(const WorldItem&in item)
    {
        WaterSystem@ water = GetWaterSystem();
        return water !is null && water.IsUnderwater(GetBodyOrigin() + item.position + item.up * flameHeight);
    }

    /// Горящие предметы мира в воде (затопленные или упавшие в нее) - запрос сервера погасить
    private void UpdateFloodedFires(float dt, double now)
    {
        m_floodCheckTimer -= dt;
        if (m_floodCheckTimer > 0.0f)
            return;
        m_floodCheckTimer = floodCheckInterval;

        for (uint i = 0; i < m_worldItems.size(); ++i) {
            if (!Items::IsBurning(m_worldItems[i], now) || !IsFireFlooded(m_worldItems[i]))
                continue;

            ItemExtinguishRequest request;
            request.id = m_worldItems[i].id;

            Session::Send(request);
        }
    }

    private void RequestBoil(uint id, uint slot)
    {
        ItemBoilRequest request;
        request.id = id;
        request.slot = slot;

        Session::Send(request);
    }

    /// Предмет в руке сгорает за heldBurnTime игрового времени: сгоревшие штуки убирает сервер.
    /// Прогресс сбрасывается, только когда в руке другой горящий предмет
    private void UpdateHeldBurn(double now)
    {
        const float elapsed = m_lastGameTime >= 0.0 && now > m_lastGameTime ? float(now - m_lastGameTime) : 0.0f;
        m_lastGameTime = now;

        ItemDefinition@ definition = GetHeldDefinition();
        if (definition is null || definition.heldBurnTime <= 0.0f || m_isHandUnderwater)
            return;

        if (!(definition.id == m_burningItem)) {
            m_burningItem = definition.id;
            m_heldBurned = 0.0f;
        }

        m_heldBurned += elapsed;
        if (m_heldBurned < definition.heldBurnTime)
            return;

        const uint count = uint(m_heldBurned / definition.heldBurnTime);
        m_heldBurned -= float(count) * definition.heldBurnTime;

        ItemBurnRequest request;
        request.slot = m_selected;
        request.item = definition.id;
        request.count = count;

        Session::Send(request);
    }

    private void RequestFuel(uint id, uint slot)
    {
        Sounds::PlayNext("step_wood", 0.6f);
        ItemFuelRequest request;
        request.id = id;
        request.slot = slot;

        Session::Send(request);
    }

    /// Вне игры инвентаря нет: при входе он запрашивается заново
    private bool UpdateInGame()
    {
        const bool isInGame = Session::IsInGame();
        if (isInGame == m_isInGame)
            return isInGame;

        m_isInGame = isInGame;
        m_isOpen = false;
        m_selected = 0;
        m_inventory.Reset();
        m_moves.clear();
        m_change = 0;
        m_burningItem = "";
        m_heldBurned = 0.0f;
        m_lastGameTime = -1.0;
        m_isHandUnderwater = false;
        OnSlotsChanged();
        ClearWorldItems();
        m_body = "";
        m_isSubscribed = false;

        if (isInGame) {
            InventoryRequest request;
            Session::Send(request);
        }

        return isInGame;
    }

    private void SelectByKeys(Input@ input)
    {
        for (uint i = 0; i < Items::HOTBAR_SIZE; ++i) {
            if (input.GetKeyDown(KeyCode(int(KeyCode::_1) + int(i))) && m_selected != i) {
                m_selected = i;
                OnSlotsChanged();
            }
        }
    }

    /// ------------------------------------------ предметы мира ------------------------------------------

    /// Без небесных тел (тестовая сцена) - пустая строка, положения мировые
    private String GetBodyName()
    {
        if (m_system is null)
            return "";

        CelestialBody@ body = m_system.referenceBody.get();
        if (body is null)
            return "";

        return body.GetGameObject().GetName();
    }

    /// Опорное тело в сцене не вращается: его оси - оси сцены, остается только сдвиг
    FVector3 GetBodyOrigin() const
    {
        if (m_system is null)
            return FVector3::Zero();
        return m_system.GetReferenceCenter();
    }

    private void UpdateSubscription()
    {
        /// имя тела - новая строка при каждом запросе: подписка сверяется по самому телу
        CelestialBody@ bodyHandle = m_system is null ? null : m_system.referenceBody.get();
        if (m_isSubscribed && bodyHandle is m_bodyHandle)
            return;

        const String body = GetBodyName();
        if (m_isSubscribed && body == m_body) {
            @m_bodyHandle = bodyHandle;
            return;
        }

        WorldItemsRequest request;
        request.body = body;

        if (!Session::Send(request))
            return;

        ClearWorldItems();
        m_body = body;
        @m_bodyHandle = bodyHandle;
        m_isSubscribed = true;
    }

    bool Handle(NetworkMessage@ message)
    {
        InventorySnapshot@ inventory = cast<InventorySnapshot>(message);
        if (inventory !is null) {
            /// отправлен до последних перекладываний: снимок с ними ещё придёт
            if (inventory.change != 0 && inventory.change < m_change)
                return true;

            m_inventory.slots = inventory.slots;
            OnSlotsChanged();

            /// предметы, пришедшие уже мертвому (запрос в пути в момент смерти, выдача), выпадают так же
            if (Vitals::local !is null && Vitals::local.IsDead())
                DropAll();
            return true;
        }

        WorldItemsSnapshot@ snapshot = cast<WorldItemsSnapshot>(message);
        if (snapshot !is null) {
            /// набор тела, с которого игрок уже улетел, не нужен
            if (snapshot.body == m_body) {
                ClearWorldItems();
                for (uint i = 0; i < snapshot.items.size(); ++i)
                    AddWorldItem(snapshot.items[i]);
            }
            return true;
        }

        ItemReceived@ received = cast<ItemReceived>(message);
        if (received !is null) {
            Loot::Add(received.item, received.content, received.count);
            return true;
        }

        WorldItemUpdate@ update = cast<WorldItemUpdate>(message);
        if (update !is null) {
            if (update.item.body == m_body)
                ApplyWorldItem(update.item);
            return true;
        }

        return false;
    }

    private int FindWorldItem(uint id) const
    {
        for (uint i = 0; i < m_worldItems.size(); ++i) {
            if (m_worldItems[i].id == id)
                return int(i);
        }
        return -1;
    }

    private void ApplyWorldItem(const WorldItem&in item)
    {
        const int index = FindWorldItem(item.id);
        if (index < 0) {
            if (item.count > 0)
                AddWorldItem(item);
            return;
        }

        /// Вид, если огонь разгорелся, пересоздаст UpdateVisualStates. Погасший в воде факел лежит, а не стоит: у лежащего
        /// свой вид, как и у посуды с другим содержимым
        if (item.count > 0) {
            const bool isVisualChanged = m_worldItems[uint(index)].isPlaced != item.isPlaced
                || !(m_worldItems[uint(index)].data.GetText(ItemKeys::CONTENT) == item.data.GetText(ItemKeys::CONTENT));
            if (isVisualChanged)
                DestroyVisual(uint(index));

            m_worldItems[uint(index)].content = item.content;
            m_worldItems[uint(index)].count = item.count;
            m_worldItems[uint(index)].burnUntil = item.burnUntil;
            m_worldItems[uint(index)].data = item.data;
            ++m_worldRevision;
            m_worldItems[uint(index)].isPlaced = item.isPlaced;

            if (isVisualChanged)
                SpawnVisual(uint(index), GameClock::Instance().GetTime());
            if (Blocks::local !is null)
                Blocks::local.OnStorageChanged(item.id);
            return;
        }

        DestroyVisual(uint(index));
        m_worldItems.erase(uint(index));
        m_visualStates.erase(uint(index));
        m_worldDefinitions.erase(uint(index));
        m_target = -1;
    }

    private void AddWorldItem(const WorldItem&in item)
    {
        m_worldItems.pushBack(item);
        m_visualStates.pushBack(PlayerItems::VISUAL_NONE);
        m_worldDefinitions.pushBack(Items::Find(item.item));
        SpawnVisual(m_worldItems.size() - 1, GameClock::Instance().GetTime());
    }

    private void ClearWorldItems()
    {
        for (uint i = 0; i < m_worldItems.size(); ++i)
            DestroyVisual(i);

        m_worldItems.clear();
        m_visualStates.clear();
        m_worldDefinitions.clear();
        m_target = -1;
    }

    /// Первая надпись note на опорном теле. false - такой нет
    bool ReadNote(const String&in note)
    {
        for (uint i = 0; i < m_worldItems.size(); ++i) {
            ItemDefinition@ definition = GetWorldDefinition(i);
            if (definition !is null && definition.isReadable && m_worldItems[i].note == note) {
                RequestRead(m_worldItems[i]);
                return true;
            }
        }
        return false;
    }

    private void RequestRead(const WorldItem@ item)
    {
        NoteReadRequest request;
        request.id = item.id;

        Session::Send(request);
        if (Journal::hud !is null)
            Journal::hud.OpenNote(item.note);
    }

    private void RequestPickup(uint id)
    {
        ItemPickupRequest request;
        request.id = id;

        Session::Send(request);
    }

    /// Предмет за стеной или в земле не выбирается: дальше поверхности под прицелом - только на pickRadius
    private void UpdateTarget(double now)
    {
        m_target = -1;
        if (m_worldItems.size() == 0)
            return;

        GameObject@ cameraObject = camera.get();
        if (cameraObject is null)
            return;

        Transform@ cameraTransform = cameraObject.GetTransform();
        const FVector3 origin = cameraTransform.GetGlobalTranslation();
        const FVector3 direction = cameraTransform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));

        float surface = reach;
        Optional<RayCastHit>@ hit = RayCast3D::Instance().CastSingle(origin, direction, reach, m_anyLayers);
        if (hit !is null && hit.hasValue())
            surface = hit.get().distance;

        const FVector3 eye = origin - GetBodyOrigin();
        const float eyeX = eye.x;
        const float eyeY = eye.y;
        const float eyeZ = eye.z;
        const float directionX = direction.x;
        const float directionY = direction.y;
        const float directionZ = direction.z;

        float limit = reach;
        for (uint i = 0; i < m_worldItems.size(); ++i) {
            const WorldItem@ item = m_worldItems[i];
            ItemDefinition@ definition = item.isPlaced ? GetWorldDefinition(i) : null;
            if (definition !is null && now >= item.burnUntil && definition.IsBurnable() && definition.burnsAway)
                continue;

            const float radius = definition !is null && definition.pickRadius > 0.0f ? definition.pickRadius : pickRadius;
            /// у высокого предмета смотрят на середину, а не туда, где он касается земли
            ItemDefinition@ shape = GetWorldDefinition(i);
            const float height = shape !is null ? shape.pickHeight : 0.0f;
            const float offsetX = item.position.x + item.up.x * height - eyeX;
            const float offsetY = item.position.y + item.up.y * height - eyeY;
            const float offsetZ = item.position.z + item.up.z * height - eyeZ;
            const float along = offsetX * directionX + offsetY * directionY + offsetZ * directionZ;
            if (along <= 0.0f || along > limit || along > surface + radius)
                continue;

            const float sideX = offsetX - directionX * along;
            const float sideY = offsetY - directionY * along;
            const float sideZ = offsetZ - directionZ * along;
            if (sideX * sideX + sideY * sideY + sideZ * sideZ > radius * radius)
                continue;

            limit = along;
            m_target = int(i);
        }
    }

    private bool FindDropPoint(FVector3&out position, FVector3&out up)
    {
        GameObject@ cameraObject = camera.get();
        if (cameraObject is null)
            return false;

        Transform@ cameraTransform = cameraObject.GetTransform();
        const FVector3 origin = cameraTransform.GetGlobalTranslation();
        const FVector3 direction = cameraTransform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));
        const FVector3 playerUp = gameObject.GetTransform().TransformDirection(FVector3(0.0f, 1.0f, 0.0f));

        FVector3 hitPosition;
        FVector3 hitNormal;
        if (CastSurface(origin, direction, reach, hitPosition, hitNormal)) {
            if (hitNormal.Dot(playerUp) >= minDropSlope) {
                position = hitPosition;
                up = hitNormal;
                return true;
            }

            /// в стену - к ее подножию
            return CastSurface(hitPosition - direction * pickRadius, -playerUp, dropDepth, position, up);
        }

        return CastSurface(origin + direction * (reach * dropForward), -playerUp, dropDepth, position, up);
    }

    /// Первое попадание не в сетевой объект: свой и чужие персонажи - сетевые объекты
    bool CastSurface(const FVector3&in origin, const FVector3&in direction, float length, FVector3&out position, FVector3&out normal)
    {
        if (!WorldRay::Cast(origin, direction, length, position, normal))
            return false;

        if (normal.Length() < 0.5f)
            normal = -direction;
        return true;
    }

    /// ------------------------------------------ вид предметов мира ------------------------------------------

    private String GetVisualName(uint id) const
    {
        return "Item " + id;
    }

    private void UpdateContainer(float dt)
    {
        if (m_container is null)
            CreateContainer();

        if (m_container is null)
            return;

        PlaceContainer();
        m_glints.Update(m_worldItems, gameObject.GetTransform().GetGlobalTranslation() - GetBodyOrigin(), dt);
    }

    /// CelestialSystem при смене опорного тела поворачивает свободные объекты, а оси контейнера - всегда оси тела
    private void PlaceContainer()
    {
        Transform@ transform = m_container.GetTransform();
        transform.SetGlobalTranslation(GetBodyOrigin());
        transform.SetQuaternion(Quaternion::Identity());
    }

    private void CreateContainer()
    {
        Scene@ scene = gameObject.GetScene();
        if (scene is null)
            return;

        /// контейнер прежнего экземпляра скрипта (до перезагрузки): его детей уже не найти по хендлам
        GameObject@ stale = scene.FindOrInstanceGameObject("World Items");
        if (stale !is null)
            stale.Destroy();

        @m_container = scene.InstanceGameObject("World Items");
        if (m_container is null)
            return;

        PlaceContainer();
        m_glints.Initialize(scene, m_container);

        const double now = GameClock::Instance().GetTime();
        for (uint i = 0; i < m_worldItems.size(); ++i)
            SpawnVisual(i, now);
    }

    /// Items::IsBurnedAway и Items::IsBurning для m_worldItems[index]
    private int GetVisualState(uint index, double now) const
    {
        const WorldItem@ item = m_worldItems[index];
        if (!item.isPlaced)
            return PlayerItems::VISUAL_UNLIT;
        if (now < item.burnUntil)
            return PlayerItems::VISUAL_LIT;

        ItemDefinition@ definition = GetWorldDefinition(index);
        return definition !is null && definition.IsBurnable() && definition.burnsAway ? PlayerItems::VISUAL_NONE : PlayerItems::VISUAL_UNLIT;
    }

    private void UpdateVisualStates(double now)
    {
        for (uint i = 0; i < m_worldItems.size(); ++i) {
            if (GetVisualState(i, now) == m_visualStates[i])
                continue;

            DestroyVisual(i);
            SpawnVisual(i, now);
        }
    }

    private void SpawnVisual(uint index, double now)
    {
        const WorldItem@ item = m_worldItems[index];
        m_visualStates[index] = GetVisualState(index, now);
        if (m_container is null || m_visualStates[index] == PlayerItems::VISUAL_NONE)
            return;

        const bool isLit = m_visualStates[index] == PlayerItems::VISUAL_LIT;
        GameObject@ object = Items::Instantiate(gameObject.GetScene(), item.item, m_container, item.isPlaced, isLit);
        if (object is null)
            return;

        object.SetName(GetVisualName(item.id));
        ItemVisuals::Apply(object, item.item, item.data.GetText(ItemKeys::FORM), item.data.GetText(ItemKeys::CONTENT));

        Transform@ transform = object.GetTransform();
        transform.SetTranslation(item.position);
        transform.SetQuaternion(Items::GetSurfaceRotation(item.up, item.yaw));

        ItemDefinition@ definition = GetWorldDefinition(index);
        if (definition is null || (item.isPlaced && definition.vessel.wall.empty()))
            return;

        transform.SetScale(FVector3(definition.droppedScale, definition.droppedScale, definition.droppedScale));
        if (definition.lyingHeight > 0.0f) {
            const Quaternion lying = Items::GetSurfaceRotation(item.up, item.yaw) * Quaternion::AngleAxis(-90.0f, FVector3(0.0f, 0.0f, 1.0f));
            const FVector3 middle = lying * FVector3(0.0f, definition.lyingMiddle * definition.droppedScale, 0.0f);
            transform.SetTranslation(item.position + item.up * definition.lyingHeight - middle);
            transform.SetQuaternion(lying);
        }
    }

    private void DestroyVisual(uint index)
    {
        if (m_container is null || m_visualStates[index] == PlayerItems::VISUAL_NONE)
            return;

        GameObject@ object = m_container.GetOrCreateChild(GetVisualName(m_worldItems[index].id));
        if (object !is null)
            object.Destroy();
    }

    /// ------------------------------------------ консоль ------------------------------------------

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (command == "craft") {
            output = ExecuteCraft(arguments.ToLower());
            return true;
        }

        if (command == "inventory") {
            for (uint i = 0; i < m_inventory.slots.size(); ++i) {
                if (m_inventory.slots[i].IsEmpty())
                    continue;

                output += (output.empty() ? "" : ", ") + Contents::GetStackId(m_inventory.slots[i]) + " x" + m_inventory.slots[i].count;

                const Vector<ItemProperty> properties = m_inventory.slots[i].data.properties;
                for (uint j = 0; j < properties.size(); ++j) {
                    if (properties[j].key == ItemKeys::FORM)
                        output += " form #" + String::ToHex(properties[j].text.Fnv1a64(), 16);
                    else if (!(properties[j].key == ItemKeys::CONTENT))
                        output += " " + properties[j].key + " " + (properties[j].text.empty() ? "" + properties[j].integer : properties[j].text);
                }
            }
            if (output.empty())
                output = "empty";
            return true;
        }

        if (command == "use") {
            for (uint i = 0; i < m_inventory.slots.size(); ++i) {
                if (!m_inventory.slots[i].IsEmpty() && Contents::GetStackId(m_inventory.slots[i]) == arguments.ToLower()) {
                    Use(i);
                    output = "used " + arguments;
                    return true;
                }
            }
            output = "no '" + arguments + "' in the inventory";
            return true;
        }

        if (!(command == "give"))
            return false;

        Vector<String> words = arguments.SplitWords();
        const bool isFresh = words.size() == 3 && words[2] == "fresh";
        if (words.size() == 0 || (words.size() > 2 && !isFresh)) {
            output = "usage: give <item>[:content] [count [fresh]]; items: " + Items::GetIds() + "; contents: " + Contents::GetIds();
            return true;
        }

        const Vector<String> names = words[0].ToLower().Split(":");
        const String item = names[0];
        const String content = names.size() > 1 ? names[1] : "";
        if (!content.empty() && Vessels::GetFull(Items::Get(item), Items::NO_DATA, Contents::Get(content)) == 0) {
            output = "'" + item + "' can't hold '" + content + "'; contents: " + Contents::GetIds();
            return true;
        }
        if (!Items::Exists(item)) {
            output = "unknown item '" + words[0] + "'; items: " + Items::GetIds();
            return true;
        }

        uint count = 1;
        if (words.size() >= 2) {
            if (!words[1].IsInteger() || words[1].ToInt(0) <= 0) {
                output = "usage: give <item> [count]";
                return true;
            }
            count = uint(words[1].ToInt(1));
        }

        if (!Session::IsInGame()) {
            output = "not in a game";
            return true;
        }

        ItemGiveCommand give;
        give.item = item;
        give.content = content;
        give.count = count;
        give.isFresh = isFresh;
        output = Session::Send(give) ? "given " + count + " " + words[0] : "not connected";
        return true;
    }

    private String ExecuteCraft(const String&in id)
    {
        Recipe@ recipe = Recipes::Find(id);
        if (recipe is null) {
            String ids;
            for (uint i = 0; i < Recipes::GetCount(); ++i)
                ids += (i > 0 ? ", " : "") + Recipes::Get(i).id;
            return "usage: craft <recipe>; recipes: " + ids;
        }

        if (!Session::IsInGame())
            return "not in a game";

        if (!recipe.CanCraft(m_inventory))
            return "not enough items: " + recipe.DescribeIngredients();

        RequestCraft(recipe.id);
        return "crafting " + recipe.result;
    }
}
