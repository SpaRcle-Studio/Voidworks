/// Инвентарь на экране: панель быстрого доступа (всегда в игре), рюкзак (открыт - PlayerInventory::IsOpen),
/// прицел и подсказка под ним (подбор, добыча, иначе использование выбранного предмета). Ячейки создаются при первом показе
/// детьми hotbar и backpack.
/// В открытом рюкзаке: ЛКМ - взять стопку и положить в другую ячейку (на чужой предмет - обмен), ПКМ со взятой
/// стопкой - положить один предмет, Q - выбросить один предмет из ячейки под курсором (Ctrl+Q - стопку).
/// С открытым блоком (BlockHud.as) предметы перекладываются и между ним и рюкзаком, Shift+ЛКМ - сразу на другую сторону.

namespace InventoryPick
{
    /// ячейка взятой мышью стопки: своя, а у блока - с Blocks::FIRST_SLOT; -1 - ничего не взято
    int slot = -1;
}

class InventoryHud : ScriptBehaviour
{
    EntityRef<GameObject> hotbar;
    EntityRef<GameObject> backpack;
    EntityRef<TextMesh> prompt;
    EntityRef<GameObject> crosshair;

    private SlotsView m_slots;
    /// ячейки показывают этот инвентарь в этой ревизии (PlayerInventory::GetRevision) и с этой взятой стопкой
    private PlayerInventory@ m_shownInventory;
    private uint m_shownRevision = 0;
    private int m_shownPicked = -1;
    private bool m_areSlotsShown = false;

    private bool m_isHotbarShown = true;
    private bool m_isBackpackShown = true;
    private bool m_isCrosshairShown = true;
    private String m_shownPrompt = "-";
    /// подсказка кадра: присваивание в поле переиспользует его ёмкость, локальная строка аллоцировала бы каждый кадр
    private String m_prompt;

    void Awake()
    {
        /// хендлы на нативные объекты после перезагрузки скриптов null - ячейки находятся заново по именам
        m_slots.Clear();
    }

    void Update(float dt)
    {
        PlayerInventory@ inventory = PlayerItems::local;
        const bool isShown = inventory !is null && Session::IsInGame();
        const bool isOpen = isShown && inventory.IsOpen();

        m_isHotbarShown = SetShown(hotbar.get(), isShown && !Building::IsMenuOpen(), m_isHotbarShown);
        m_isBackpackShown = SetShown(backpack.get(), isOpen, m_isBackpackShown);
        m_isCrosshairShown = SetShown(crosshair.get(), isShown && !isOpen && !Building::IsMenuOpen() && !Vitals::IsIncapacitated(),
            m_isCrosshairShown);

        if (!isOpen || (InventoryPick::slot >= int(Blocks::FIRST_SLOT) && !Blocks::IsOpen()))
            InventoryPick::slot = -1;

        m_prompt = "";
        if (isShown && !isOpen && !Vitals::IsIncapacitated()) {
            m_prompt = Building::GetPrompt();
            if (m_prompt.empty())
                m_prompt = inventory.GetPrompt();
            if (m_prompt.empty())
                m_prompt = TerrainObjectsNetwork::GetPrompt();
            if (m_prompt.empty())
                m_prompt = Vitals::GetPrompt();
            if (m_prompt.empty())
                m_prompt = inventory.GetUsePrompt();
        }
        SetPrompt(m_prompt);

        if (!isShown || !EnsureSlots())
            return;

        if (isOpen)
            HandleMouse(inventory);

        const int picked = InventoryPick::slot;
        const uint revision = inventory.GetRevision();
        if (m_areSlotsShown && inventory is m_shownInventory && revision == m_shownRevision && picked == m_shownPicked)
            return;

        for (uint i = 0; i < m_slots.GetCount(); ++i) {
            const bool isHighlighted = int(i) == picked || (i == inventory.GetSelected() && picked < 0);
            const String item = inventory.GetSlotItem(i);
            m_slots.Show(i, item, Slots::Describe(item, inventory.GetSlotCount(i), inventory.GetSlotData(i)), isHighlighted);
        }

        @m_shownInventory = inventory;
        m_shownRevision = revision;
        m_shownPicked = picked;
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
    }

    /// ------------------------------------------ мышь ------------------------------------------

    private void HandleMouse(PlayerInventory@ inventory)
    {
        Input@ input = Input::Instance();
        int hovered = m_slots.FindHovered();
        if (hovered < 0 && Blocks::hud !is null)
            hovered = Blocks::hud.FindHoveredSlot();

        if (hovered >= 0 && hovered < int(m_slots.GetCount()) && input.GetKeyDown(KeyCode::Q)) {
            inventory.Drop(uint(hovered), input.GetKey(KeyCode::LCtrl) ? 0 : 1);
            return;
        }

        const int picked = InventoryPick::slot;
        if (input.GetMouseDown(MouseCode::MouseLeft)) {
            if (hovered < 0) {
                InventoryPick::slot = -1;
                return;
            }

            if (picked < 0) {
                if (GetCount(inventory, hovered) == 0)
                    return;
                if (input.GetKey(KeyCode::LShift))
                    MoveAcross(inventory, hovered);
                else
                    InventoryPick::slot = hovered;
                return;
            }

            Move(inventory, picked, hovered, 0);
            InventoryPick::slot = -1;
            return;
        }

        if (input.GetMouseDown(MouseCode::MouseRight) && hovered >= 0 && picked >= 0) {
            Move(inventory, picked, hovered, 1);
            if (GetCount(inventory, picked) == 0)
                InventoryPick::slot = -1;
        }
    }

    private uint GetCount(PlayerInventory@ inventory, int slot) const
    {
        if (slot < int(Blocks::FIRST_SLOT))
            return inventory.GetSlotCount(uint(slot));

        const BlockRecord@ record = Blocks::local !is null ? Blocks::local.GetOpenRecord() : null;
        const uint index = uint(slot) - Blocks::FIRST_SLOT;
        return record !is null && record.content.IsValidSlot(index) ? record.content.slots[index].count : 0;
    }

    private void Move(PlayerInventory@ inventory, int from, int to, uint count)
    {
        const int first = int(Blocks::FIRST_SLOT);
        if (from < first && to < first)
            inventory.Move(uint(from), uint(to), count);
        else if (Blocks::local is null)
            return;
        else if (to != int(Blocks::FIRE_SLOT))
            Blocks::local.Move(uint(from), uint(to), count);
        else if (from < first)
            Blocks::local.AddFuel(uint(from), count);
    }

    /// На другую сторону: топливо у печи - в топку
    private void MoveAcross(PlayerInventory@ inventory, int from)
    {
        BuildPartDefinition@ definition = Blocks::local !is null ? Blocks::local.GetOpenDefinition() : null;
        if (definition is null)
            return;

        if (from < int(Blocks::FIRST_SLOT) && definition.furnace !is null) {
            ItemDefinition@ item = Items::Get(inventory.GetSlotItem(uint(from)));
            if (item !is null && item.fuel > 0.0f) {
                Blocks::local.AddFuel(uint(from), 0);
                return;
            }
        }
        Blocks::local.Move(uint(from), Blocks::ANY_SLOT, 0);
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

        for (uint i = 0; i < Items::INVENTORY_SIZE; ++i) {
            const bool isHotbar = i < Items::HOTBAR_SIZE;
            const FVector2 position = isHotbar ? Slots::GetPosition(i, Items::HOTBAR_SIZE, 1)
                : Slots::GetPosition(i - Items::HOTBAR_SIZE, Items::HOTBAR_SIZE, Items::BACKPACK_SIZE / Items::HOTBAR_SIZE);
            if (!m_slots.Add(isHotbar ? hotbarObject : backpackObject, "Slot " + i, position)) {
                m_slots.Clear();
                return false;
            }
        }
        return true;
    }
}
