/// Инвентарь на экране: панель быстрого доступа (всегда в игре), рюкзак (открыт - PlayerInventory::IsOpen),
/// прицел и подсказка под ним (подбор, добыча, иначе использование выбранного предмета). Ячейки - экземпляры slotPrefab, создаются при первом показе детьми hotbar и backpack.
/// В открытом рюкзаке: ЛКМ - взять стопку и положить в другую ячейку (на чужой предмет - обмен), ПКМ со взятой
/// стопкой - положить один предмет, Q - выбросить один предмет из ячейки под курсором (Ctrl+Q - стопку).

class InventoryHud : ScriptBehaviour
{
    EntityRef<GameObject> hotbar;
    EntityRef<GameObject> backpack;
    EntityRef<TextMesh> prompt;
    EntityRef<GameObject> crosshair;

    String slotPrefab = "Voidworks/Prefabs/UI/InventorySlot.prefab";
    float slotSize = 64.0f;
    float slotSpacing = 6.0f;

    private Vector<UIButton@> m_buttons;
    private Vector<TextMesh@> m_names;
    private Vector<TextMesh@> m_counts;
    private Vector<GameObject@> m_highlights;
    /// что показано в ячейках: обновляется только изменившееся
    private Vector<String> m_shownNames;
    private Vector<uint> m_shownCounts;
    private Vector<bool> m_shownHighlights;
    /// ячейки показывают этот инвентарь в этой ревизии (PlayerInventory::GetRevision) и с этой взятой стопкой
    private PlayerInventory@ m_shownInventory;
    private uint m_shownRevision = 0;
    private int m_shownPicked = -1;
    private bool m_areSlotsShown = false;

    private bool m_isHotbarShown = true;
    private bool m_isBackpackShown = true;
    private bool m_isCrosshairShown = true;
    private String m_shownPrompt = "-";
    /// ячейка взятой мышью стопки; -1 - ничего не взято
    private int m_picked = -1;

    void Awake()
    {
        /// хендлы на нативные объекты после перезагрузки скриптов null - ячейки находятся заново по именам
        m_buttons.clear();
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

        if (!isOpen)
            m_picked = -1;

        String prompt;
        if (isShown && !isOpen && !Vitals::IsIncapacitated()) {
            prompt = Building::GetPrompt();
            if (prompt.empty())
                prompt = inventory.GetPrompt();
            if (prompt.empty())
                prompt = TerrainObjectsNetwork::GetPrompt();
            if (prompt.empty())
                prompt = Vitals::GetPrompt();
            if (prompt.empty())
                prompt = inventory.GetUsePrompt();
        }
        SetPrompt(prompt);

        if (!isShown || !EnsureSlots())
            return;

        if (isOpen)
            HandleMouse(inventory);

        const uint revision = inventory.GetRevision();
        if (m_areSlotsShown && inventory is m_shownInventory && revision == m_shownRevision && m_picked == m_shownPicked)
            return;

        for (uint i = 0; i < m_buttons.size(); ++i) {
            const bool isHighlighted = int(i) == m_picked || (i == inventory.GetSelected() && m_picked < 0);
            ShowSlot(i, inventory.GetSlotItem(i), inventory.GetSlotCount(i), isHighlighted);
        }

        @m_shownInventory = inventory;
        m_shownRevision = revision;
        m_shownPicked = m_picked;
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

    private void HandleMouse(PlayerInventory@ inventory)
    {
        Input@ input = Input::Instance();
        const int hovered = FindHoveredSlot();

        if (hovered >= 0 && input.GetKeyDown(KeyCode::Q)) {
            inventory.Drop(uint(hovered), input.GetKey(KeyCode::LCtrl) ? 0 : 1);
            return;
        }

        if (input.GetMouseDown(MouseCode::MouseLeft)) {
            if (hovered < 0) {
                m_picked = -1;
                return;
            }

            if (m_picked < 0) {
                if (inventory.GetSlotCount(uint(hovered)) > 0)
                    m_picked = hovered;
                return;
            }

            inventory.Move(uint(m_picked), uint(hovered), 0);
            m_picked = -1;
            return;
        }

        if (input.GetMouseDown(MouseCode::MouseRight) && hovered >= 0 && m_picked >= 0) {
            inventory.Move(uint(m_picked), uint(hovered), 1);
            if (inventory.GetSlotCount(uint(m_picked)) == 0)
                m_picked = -1;
        }
    }

    private int FindHoveredSlot()
    {
        for (uint i = 0; i < m_buttons.size(); ++i) {
            const UIControlState state = m_buttons[i].GetState();
            if (state == UIControlState::Hovered || state == UIControlState::Pressed)
                return int(i);
        }
        return -1;
    }

    private void ShowSlot(uint slot, const String&in item, uint count, bool isHighlighted)
    {
        if (!(m_shownNames[slot] == item)) {
            m_shownNames[slot] = item;
            if (m_names[slot] !is null)
                m_names[slot].SetTextId(item.empty() ? "" : Items::GetShortNameId(item));
        }

        if (m_shownCounts[slot] != count) {
            m_shownCounts[slot] = count;
            if (m_counts[slot] !is null)
                m_counts[slot].text = count > 1 ? ("" + count) : "";
        }

        if (m_shownHighlights[slot] != isHighlighted) {
            m_shownHighlights[slot] = isHighlighted;
            if (m_highlights[slot] !is null)
                m_highlights[slot].SetEnabled(isHighlighted);
        }
    }

    /// ------------------------------------------ ячейки ------------------------------------------

    private bool EnsureSlots()
    {
        if (m_buttons.size() == Items::INVENTORY_SIZE)
            return true;

        GameObject@ hotbarObject = hotbar.get();
        GameObject@ backpackObject = backpack.get();
        if (hotbarObject is null || backpackObject is null)
            return false;

        m_buttons.clear();
        m_names.clear();
        m_counts.clear();
        m_highlights.clear();
        m_shownNames.clear();
        m_shownCounts.clear();
        m_shownHighlights.clear();
        m_areSlotsShown = false;

        const float step = slotSize + slotSpacing;
        const float hotbarStart = -step * float(Items::HOTBAR_SIZE - 1) * 0.5f;
        const uint backpackRows = (Items::BACKPACK_SIZE + Items::HOTBAR_SIZE - 1) / Items::HOTBAR_SIZE;
        const float backpackTop = step * float(backpackRows - 1) * 0.5f;

        for (uint i = 0; i < Items::INVENTORY_SIZE; ++i) {
            const bool isHotbar = i < Items::HOTBAR_SIZE;
            const uint index = isHotbar ? i : i - Items::HOTBAR_SIZE;
            const uint column = index % Items::HOTBAR_SIZE;
            const uint row = index / Items::HOTBAR_SIZE;

            const FVector2 position = FVector2(hotbarStart + step * float(column), isHotbar ? 0.0f : backpackTop - step * float(row));
            GameObject@ slot = GetSlot(isHotbar ? hotbarObject : backpackObject, "Slot " + i, position);

            UIButton@ button;
            if (slot is null || !slot.GetComponent(@button))
                return false;

            m_buttons.pushBack(button);
            m_names.pushBack(FindText(slot, "Name"));
            m_counts.pushBack(FindText(slot, "Count"));
            m_highlights.pushBack(slot.GetOrCreateChild("Selected"));

            /// заведомо отличается от показываемого: первый ShowSlot заполнит ячейку
            m_shownNames.pushBack("-");
            m_shownCounts.pushBack(0xFFFFFFFF);
            m_shownHighlights.pushBack(true);
        }

        return true;
    }

    /// Ячейка, созданная прежним экземпляром скрипта, находится по имени; иначе создается из префаба
    private GameObject@ GetSlot(GameObject@ parent, const String&in name, const FVector2&in position)
    {
        GameObject@ slot = parent.GetOrCreateChild(name);
        UIButton@ button;
        if (slot !is null && slot.GetComponent(@button))
            return slot;

        /// GetOrCreateChild создал пустой объект
        if (slot !is null)
            slot.Destroy();

        @slot = cast<GameObject>(gameObject.GetScene().InstanceFromFile(Path(slotPrefab)));
        if (slot is null)
            return null;

        slot.SetName(name);
        slot.SetLayer("UI");
        if (!slot.MoveToTree(parent)) {
            slot.Destroy();
            return null;
        }

        TransformRect@ rect = cast<TransformRect>(slot.GetTransform());
        if (rect !is null) {
            rect.SetSize(FVector2(slotSize, slotSize));
            rect.SetAnchoredPosition(position);
        }

        return slot;
    }

    private TextMesh@ FindText(GameObject@ slot, const String&in name)
    {
        GameObject@ child = slot.GetOrCreateChild(name);
        TextMesh@ text;
        if (child !is null)
            child.GetComponent(@text);
        return text;
    }
}
