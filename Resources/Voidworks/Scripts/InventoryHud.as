/// Инвентарь на экране: панель быстрого доступа (всегда в игре), рюкзак (открыт - PlayerInventory::IsOpen),
/// прицел и подсказка под ним (подбор, добыча, иначе использование выбранного предмета). Ячейки создаются при первом показе
/// детьми hotbar и backpack. Перекладывание мышью и клавишами - InventoryHand.as, взятая стопка - объект held у курсора,
/// название и свойства предмета под курсором - ItemTooltip.as.
/// Консоль: hover <ячейка> - ячейка под курсором для проверки без мыши, -1 - настоящий курсор.

class InventoryHud : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<GameObject> hotbar;
    EntityRef<GameObject> backpack;
    EntityRef<TextMesh> prompt;
    EntityRef<GameObject> crosshair;
    /// кнопка во весь экран позади окон: курсор над ней - мимо окон
    EntityRef<UIButton> outside;
    EntityRef<GameObject> held;
    /// центр ячеек рюкзака относительно его окна: над ними заголовок
    float backpackOffset = -13.0f;
    /// высота подсказки над низом экрана во время лепки: на обычном месте она закрыла бы сосуд
    float potteryPromptHeight = 137.0f;
    /// состояния предметов меняются и без ревизии инвентаря (горячее остывает): ячейки и подсказка сверяются раз в столько
    /// секунд
    float refreshInterval = 0.5f;

    private SlotsView m_slots;
    private InventoryHand m_hand;
    /// ячейки показывают этот инвентарь в этой ревизии (PlayerInventory::GetRevision) и с этой взятой стопкой
    private PlayerInventory@ m_shownInventory;
    private uint m_shownRevision = 0;
    private uint m_shownHand = 0;
    private bool m_areSlotsShown = false;
    private float m_refreshTimer = 0.0f;
    private int m_testHover = -1;

    /// подсказка предмета в ячейке m_tipSlot, собранная при этих ревизиях
    private int m_tipSlot = -1;
    private uint m_tipRevision = 0;
    private uint m_tipBlockRevision = 0;
    private uint m_tipTexts = 0;
    private String m_tipTitle;
    private String m_tipText;

    private UIButton@ m_sortButton;
    private ItemIcon m_heldIcon;
    private TextMesh@ m_heldCount;
    private TextMesh@ m_heldName;

    private bool m_isHotbarShown = true;
    private bool m_isBackpackShown = true;
    private bool m_isOutsideShown = true;
    private bool m_isHeldShown = true;
    private bool m_isCrosshairShown = true;
    private bool m_isPromptLowered = false;
    private String m_shownPrompt = "-";
    /// подсказка кадра: присваивание в поле переиспользует его ёмкость, локальная строка аллоцировала бы каждый кадр
    private String m_prompt;

    void Awake()
    {
        /// хендлы на нативные объекты после перезагрузки скриптов null - ячейки находятся заново по именам
        m_slots.Clear();
        @m_heldCount = null;
        m_tipSlot = -1;
        m_hand.Clear();
        ConsoleCommands::Register("hover", "hover <slot>", "pretend the cursor is over an inventory slot, -1 - the real cursor", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
        if (InventoryPick::hand is m_hand)
            @InventoryPick::hand = null;
    }

    void Update(float dt)
    {
        @InventoryPick::hand = m_hand;
        PlayerInventory@ inventory = PlayerItems::local;
        const bool isShown = inventory !is null && Session::IsInGame();
        const bool isOpen = isShown && inventory.IsOpen();

        m_isHotbarShown = SetShown(hotbar.get(), isShown && !Building::IsMenuOpen(), m_isHotbarShown);
        m_isBackpackShown = SetShown(backpack.get(), isOpen, m_isBackpackShown);
        m_isCrosshairShown = SetShown(crosshair.get(), isShown && !isOpen && !Building::IsMenuOpen() && !Vitals::IsIncapacitated()
            && !PlayerControl::IsHandwork(), m_isCrosshairShown);

        UIButton@ outsideButton = outside.get();
        if (outsideButton !is null)
            m_isOutsideShown = SetShown(outsideButton.GetGameObject(), isOpen, m_isOutsideShown);

        m_prompt = "";
        if (isShown && !isOpen && !Vitals::IsIncapacitated()) {
            m_prompt = Knapping::GetPrompt();
            if (m_prompt.empty())
                m_prompt = Pottery::GetPrompt();
            if (m_prompt.empty())
                m_prompt = Building::GetPrompt();
            if (m_prompt.empty())
                m_prompt = inventory.GetPrompt();
            if (m_prompt.empty())
                m_prompt = TerrainObjectsNetwork::GetPrompt();
            if (m_prompt.empty())
                m_prompt = Vitals::GetPrompt();
            if (m_prompt.empty())
                m_prompt = inventory.GetUsePrompt();
            if (m_prompt.empty())
                m_prompt = TerrainEdits::GetPrompt();
        }
        SetPrompt(m_prompt);

        InventoryPick::hovered = -1;
        if (!isShown || !EnsureSlots()) {
            m_hand.Clear();
            ShowHeld();
            return;
        }

        m_refreshTimer -= dt;
        const bool isRefreshed = m_refreshTimer <= 0.0f;
        if (isRefreshed) {
            m_refreshTimer = refreshInterval;
            m_tipSlot = -1;
        }

        if (isOpen)
            HandleMouse(inventory, outsideButton, dt);
        else
            m_hand.Clear();
        ShowHeld();

        const uint revision = inventory.GetRevision();
        if (!isRefreshed && m_areSlotsShown && inventory is m_shownInventory && revision == m_shownRevision && m_hand.GetRevision() == m_shownHand)
            return;

        for (uint i = 0; i < m_slots.GetCount(); ++i)
            m_slots.ShowStack(i, int(i), inventory.GetSlotStack(i), i == inventory.GetSelected());

        @m_shownInventory = inventory;
        m_shownRevision = revision;
        m_shownHand = m_hand.GetRevision();
        m_areSlotsShown = true;
    }

    /// Возвращает, что теперь показано
    private bool SetShown(GameObject@ object, bool isShown, bool wasShown)
    {
        if (object is null || isShown == wasShown)
            return wasShown;

        object.SetEnabled(isShown);
        return isShown;
    }

    private void SetPrompt(const String&in text)
    {
        if (text == m_shownPrompt)
            return;

        TextMesh@ mesh = prompt.get();
        if (mesh is null)
            return;

        m_shownPrompt = text;
        mesh.text = text;

        if (m_isPromptLowered != Pottery::IsActive()) {
            m_isPromptLowered = !m_isPromptLowered;
            /// подсказка привязана к середине экрана
            TransformRect@ rect = cast<TransformRect>(mesh.GetGameObject().GetTransform());
            const float middle = cast<TransformRect>(gameObject.GetTransform()).GetLayoutSize().y * 0.5f;
            rect.SetVisualOffset(FVector2(0.0f, m_isPromptLowered ? potteryPromptHeight - middle - rect.GetAnchoredPosition().y : 0.0f));
        }
    }

    /// ------------------------------------------ мышь ------------------------------------------

    private void HandleMouse(PlayerInventory@ inventory, UIButton@ outsideButton, float dt)
    {
        const UIControlState outsideState = outsideButton is null ? UIControlState::Idle : outsideButton.GetState();
        bool isOutside = outsideState == UIControlState::Hovered;
        int hovered = FindSlot(UIControlState::Hovered);
        if (hovered < 0 && !isOutside) {
            hovered = FindSlot(UIControlState::Pressed);
            isOutside = hovered < 0 && outsideState == UIControlState::Pressed;
        }

        if (m_testHover >= 0) {
            hovered = m_testHover;
            isOutside = false;
        }

        InventoryPick::hovered = hovered;
        m_hand.Update(inventory, hovered, isOutside, dt);

        if (m_sortButton !is null && Input::Instance().GetMouseDown(MouseCode::MouseLeft) && HudRows::IsHovered(m_sortButton))
            m_hand.Sort(inventory);

        if (hovered < 0 || m_hand.HasStack())
            return;

        const bool isOwn = hovered < int(Blocks::FIRST_SLOT);
        SlotView@ view = isOwn ? m_slots.Get(uint(hovered)) : Blocks::hud.GetSlot(hovered);
        const ItemStack@ stack = m_hand.GetStack(hovered);
        if (view is null || stack is null || stack.count == 0)
            return;

        const uint blockRevision = Blocks::local is null ? 0 : Blocks::local.GetRevision();
        if (hovered != m_tipSlot || inventory.GetRevision() != m_tipRevision || blockRevision != m_tipBlockRevision
            || Knowledge::GetTextRevision() != m_tipTexts) {
            m_tipSlot = hovered;
            m_tipRevision = inventory.GetRevision();
            m_tipBlockRevision = blockRevision;
            m_tipTexts = Knowledge::GetTextRevision();
            m_tipTitle = Items::GetName(stack.item, stack.data);
            m_tipText = String::Join(ItemInfo::Describe(stack.item, stack.data), "\n");
        }
        Tooltip::Show(view.GetRect(), m_tipTitle, m_tipText);
    }

    /// Своя ячейка или ячейка открытого блока в этом состоянии, -1 - нет
    private int FindSlot(UIControlState state) const
    {
        const int slot = m_slots.Find(state);
        return slot >= 0 || Blocks::hud is null ? slot : Blocks::hud.FindSlot(state);
    }

    /// Стопка у курсора: объект двигает UICursor
    private void ShowHeld()
    {
        GameObject@ object = held.get();
        if (object is null)
            return;

        if (m_heldCount is null) {
            @m_heldName = Menu::FindText(object, "Name");
            TextMesh@ count = Menu::FindText(object, "Count");
            if (count is null || m_heldName is null || !m_heldIcon.Initialize(object))
                return;
            @m_heldCount = count;
        }

        m_isHeldShown = SetShown(object, m_hand.HasStack(), m_isHeldShown);
        if (!m_hand.HasStack() || m_hand.GetRevision() == m_shownHand)
            return;

        const ItemStack@ source = m_hand.GetSource();
        const bool hasIcon = source is null ? m_heldIcon.Show(m_hand.GetItem()) : m_heldIcon.Show(m_hand.GetItem(), source.data);
        m_heldName.SetTextId(hasIcon ? "" : Items::GetShortNameId(m_hand.GetItem()));
        m_heldCount.text = Slots::DescribeCount(m_hand.GetCount());
    }

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!(command == "hover"))
            return false;

        m_testHover = int(arguments.Trim().ToInt(-1));
        output = "hover " + m_testHover;
        return true;
    }

    /// ------------------------------------------ ячейки ------------------------------------------

    private bool EnsureSlots()
    {
        if (m_slots.GetCount() == Items::INVENTORY_SIZE)
            return true;

        GameObject@ hotbarObject = hotbar.get();
        GameObject@ backpackObject = backpack.get();
        if (hotbarObject is null || backpackObject is null)
            return false;

        m_slots.Clear();
        m_areSlotsShown = false;
        @m_sortButton = Menu::FindButton(backpackObject.GetOrCreateChild("Header"), "Sort");

        for (uint i = 0; i < Items::INVENTORY_SIZE; ++i) {
            const bool isHotbar = i < Items::HOTBAR_SIZE;
            const FVector2 position = isHotbar ? Slots::GetPosition(i, Items::HOTBAR_SIZE, 1)
                : Slots::GetPosition(i - Items::HOTBAR_SIZE, Items::HOTBAR_SIZE, Items::BACKPACK_SIZE / Items::HOTBAR_SIZE) + FVector2(0.0f, backpackOffset);
            if (!m_slots.Add(isHotbar ? hotbarObject : backpackObject, "Slot " + i, position)) {
                m_slots.Clear();
                return false;
            }
        }
        return true;
    }
}
