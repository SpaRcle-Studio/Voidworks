/// Перекладывание предметов мышью в открытом рюкзаке и блоке (InventoryHud.as, BlockHud.as).
/// ЛКМ - взять стопку, положить, поменять местами; ПКМ - взять половину, положить одну штуку.
/// Взятую стопку можно и просто перетащить с зажатой кнопкой. Протянуть её с зажатой ЛКМ по ячейкам - разделить поровну,
/// с ПКМ - по одной в каждую. Двойной щелчок - собрать такие же предметы. Щелчок мимо окон - выбросить.
/// Shift+ЛКМ - на другую сторону (рюкзак и панель, а у открытого блока - блок), с зажатой кнопкой - каждую ячейку под
/// курсором, двойной - все такие же. Цифра - поменять с ячейкой панели, Q - выбросить (Ctrl+Q - стопку), средняя кнопка -
/// сортировать рюкзак. Еда на горшок с водой - в горшок (Cooking.as).
///
/// Взятое остаётся в своей ячейке инвентаря, рука помнит только откуда и сколько: закрытый рюкзак, смерть и обрыв связи
/// ничего не теряют.

namespace InventoryPick
{
    /// Выставляет InventoryHud каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    InventoryHand@ hand;
    /// ячейка под курсором: своя, у блока - с Blocks::FIRST_SLOT, топка - Blocks::FIRE_SLOT; -1 - нет
    int hovered = -1;

    uint GetRevision()
    {
        return hand is null ? 0 : hand.GetRevision();
    }
}

/// Что делает зажатая кнопка мыши
enum HandDrag
{
    None,
    /// стопка взята этим нажатием: отпустили над другой ячейкой - положить туда
    Carry,
    /// взятая стопка делится поровну между ячейками под курсором
    Spread,
    /// по одной штуке в каждую ячейку под курсором
    Drip,
    /// ячейки под курсором уходят на другую сторону
    Transfer
}

class InventoryHand
{
    /// повторный щелчок по ячейке не позже этого - двойной, секунды
    float doubleClickTime = 0.3f;
    /// Сколько ждать пропавший из ячейки предмет: снимок сервера, отправленный до перекладывания, ненадолго возвращает
    /// прежнее содержимое
    float lostTime = 0.3f;

    private PlayerInventory@ m_inventory;
    /// откуда и сколько взято; -1 - рука пуста
    private int m_slot = -1;
    private String m_item;
    private uint m_count = 0;
    private float m_lostTimer = 0.0f;

    private HandDrag m_drag = HandDrag::None;
    private MouseCode m_button = MouseCode::MouseLeft;
    /// ячейки, по которым протянули курсор; первая - где нажали
    private Vector<int> m_dragged;

    private int m_clickedSlot = -1;
    private float m_clickTimer = 0.0f;
    /// что ушло на другую сторону последним щелчком
    private String m_transferredItem;
    /// растёт при каждом изменении показанного: взятого и протянутых ячеек
    private uint m_revision = 0;

    uint GetRevision() const
    {
        return m_revision;
    }

    bool HasStack() const
    {
        return m_slot >= 0;
    }

    const String& GetItem() const
    {
        return m_item;
    }

    /// Ячейка, из которой взято; null - рука пуста
    const ItemStack@ GetSource() const
    {
        return GetStack(m_slot);
    }

    /// Сколько останется в руке, если отпустить кнопку сейчас
    uint GetCount() const
    {
        return IsSpreading() ? m_count - GetShare() * m_dragged.size() : m_count;
    }

    bool IsDraggedOver(int slot) const
    {
        return m_drag != HandDrag::Transfer && m_drag != HandDrag::Carry && IsDragged(slot);
    }

    /// Что показать в ячейке slot: без взятого из неё и с долей, которую она получит
    void GetShown(int slot, const ItemStack@ stack, String&out item, uint&out count) const
    {
        item = stack is null ? "" : stack.item;
        count = stack is null ? 0 : stack.count;
        if (slot == m_slot)
            count -= Items::Min(m_count, count);

        if (IsSpreading() && IsDragged(slot) && !CanCookIn(slot)) {
            const uint maxStack = Items::GetMaxStack(m_item);
            count += Items::Min(GetShare(), maxStack > count ? maxStack - count : 0);
            item = m_item;
        }

        if (count == 0)
            item = "";
    }

    void Clear()
    {
        if (m_slot >= 0 || m_drag != HandDrag::None)
            ++m_revision;

        m_slot = -1;
        m_count = 0;
        m_lostTimer = 0.0f;
        m_drag = HandDrag::None;
        m_dragged.clear();
        m_clickedSlot = -1;
    }

    /// isOutside - курсор мимо всех окон
    void Update(PlayerInventory@ inventory, int hovered, bool isOutside, float dt)
    {
        @m_inventory = inventory;
        m_clickTimer -= dt;
        if (!Validate(dt))
            return;

        Input@ input = Input::Instance();
        HandleKeys(input, hovered);

        if (m_drag == HandDrag::None) {
            if (input.GetMouseDown(MouseCode::MouseLeft))
                PressLeft(hovered, isOutside, input.GetKeyRaw(KeyCode::LShift));
            else if (input.GetMouseDown(MouseCode::MouseRight))
                PressRight(hovered, isOutside);
            else if (input.GetMouseDown(MouseCode::MouseMiddle) && hovered >= 0 && hovered < int(Blocks::FIRST_SLOT))
                Sort(inventory);
        }
        else if (hovered >= 0)
            DragOver(hovered);

        if (m_drag != HandDrag::None && !input.GetMouse(m_button))
            Release(hovered, isOutside);

        inventory.SendMoves();
    }

    /// Взятая стопка осталась бы ссылкой на чужую ячейку: с ней сортировки нет
    void Sort(PlayerInventory@ inventory)
    {
        if (m_slot < 0)
            inventory.Sort();
    }

    /// Взятое ещё на месте. false - ячейка сейчас показывает другое
    private bool Validate(float dt)
    {
        if (m_slot < 0)
            return true;

        if (m_slot >= int(Blocks::FIRST_SLOT) && !Blocks::IsOpen()) {
            Clear();
            return true;
        }

        const ItemStack@ stack = GetStack(m_slot);
        if (stack !is null && stack.count > 0 && stack.item == m_item) {
            m_lostTimer = 0.0f;
            if (m_count > stack.count) {
                m_count = stack.count;
                ++m_revision;
            }
            return true;
        }

        m_lostTimer += dt;
        if (m_lostTimer > lostTime)
            Clear();
        return false;
    }

    /// ------------------------------------------ кнопки ------------------------------------------

    private void HandleKeys(Input@ input, int hovered)
    {
        if (hovered < 0 || m_slot >= 0)
            return;

        const bool isOwn = hovered < int(Blocks::FIRST_SLOT);
        if (isOwn && input.GetKeyDown(KeyCode::Q))
            m_inventory.Drop(uint(hovered), input.GetKey(KeyCode::LCtrl) ? 0 : 1);

        if (hovered == int(Blocks::FIRE_SLOT) || input.GetKey(KeyCode::LCtrl))
            return;

        for (uint i = 0; i < Items::HOTBAR_SIZE; ++i) {
            if (!input.GetKeyDown(KeyCode(int(KeyCode::_1) + int(i))) || int(i) == hovered)
                continue;

            if (IsEmpty(hovered))
                Move(int(i), hovered, 0);
            else
                Move(hovered, int(i), 0);
        }
    }

    private void PressLeft(int hovered, bool isOutside, bool isTransfer)
    {
        if (isOutside) {
            Drop(0);
            return;
        }
        if (hovered < 0)
            return;

        const bool isRepeated = hovered == m_clickedSlot && m_clickTimer > 0.0f;
        m_clickedSlot = -1;

        if (m_slot < 0 && isTransfer) {
            if (isRepeated && !m_transferredItem.empty())
                TransferSame(hovered);

            if (!IsEmpty(hovered)) {
                m_transferredItem = GetStack(hovered).item;
                StartClick(hovered);
                TransferSlot(hovered);
            }
            StartDrag(HandDrag::Transfer, MouseCode::MouseLeft, hovered);
            return;
        }

        if (m_slot < 0) {
            if (Take(hovered, false)) {
                StartClick(hovered);
                StartDrag(HandDrag::Carry, MouseCode::MouseLeft, hovered);
            }
            return;
        }

        if (isRepeated)
            Gather();
        else
            StartDrag(HandDrag::Spread, MouseCode::MouseLeft, hovered);
    }

    private void PressRight(int hovered, bool isOutside)
    {
        m_clickedSlot = -1;
        if (isOutside) {
            Drop(1);
            return;
        }
        if (hovered < 0)
            return;

        if (m_slot < 0) {
            if (Take(hovered, true))
                StartDrag(HandDrag::Carry, MouseCode::MouseRight, hovered);
            return;
        }

        StartDrag(HandDrag::Drip, MouseCode::MouseRight, hovered);
        Place(hovered, 1);
    }

    private void StartClick(int slot)
    {
        m_clickedSlot = slot;
        m_clickTimer = doubleClickTime;
    }

    private void StartDrag(HandDrag drag, MouseCode button, int slot)
    {
        m_drag = drag;
        m_button = button;
        m_dragged.clear();
        m_dragged.pushBack(slot);
        ++m_revision;
    }

    private void DragOver(int hovered)
    {
        if (m_drag == HandDrag::Carry || IsDragged(hovered))
            return;

        if (m_drag == HandDrag::Transfer) {
            if (!IsSameSide(m_dragged[0], hovered))
                return;
            m_dragged.pushBack(hovered);
            TransferSlot(hovered);
            return;
        }

        if (m_slot < 0 || !CanStack(hovered))
            return;

        if (m_drag == HandDrag::Drip) {
            m_dragged.pushBack(hovered);
            Place(hovered, 1);
        }
        else if (CanStack(m_dragged[0]) && m_dragged.size() < m_count) {
            m_dragged.pushBack(hovered);
            ++m_revision;
        }
    }

    private void Release(int hovered, bool isOutside)
    {
        const HandDrag drag = m_drag;
        const Vector<int> dragged = m_dragged;
        const uint share = GetShare();
        m_drag = HandDrag::None;
        m_dragged.clear();
        ++m_revision;

        if (m_slot < 0)
            return;

        if (drag == HandDrag::Carry) {
            if (isOutside)
                Drop(0);
            else if (hovered >= 0 && hovered != dragged[0]) {
                PlaceAll(hovered);
                Clear();
            }
            return;
        }

        if (drag != HandDrag::Spread)
            return;

        if (dragged.size() == 1) {
            PlaceAll(dragged[0]);
            return;
        }
        for (uint i = 0; i < dragged.size() && m_slot >= 0; ++i)
            Place(dragged[i], share);
    }

    /// ------------------------------------------ рука ------------------------------------------

    private bool Take(int slot, bool isHalf)
    {
        const ItemStack@ stack = GetStack(slot);
        if (stack is null || stack.count == 0)
            return false;

        m_slot = slot;
        m_item = stack.item;
        m_count = isHalf ? (stack.count + 1) / 2 : stack.count;
        ++m_revision;
        return true;
    }

    /// count штук из руки в ячейку slot - сколько влезет; в ту, откуда взято, - просто вернуть
    private void Place(int slot, uint count)
    {
        count = Items::Min(count, m_count);
        ++m_revision;

        uint placed = count;
        if (slot == int(Blocks::FIRE_SLOT)) {
            /// сколько топлива взяла топка, решает сервер
            Move(m_slot, slot, count);
        }
        else if (slot != m_slot) {
            const uint before = GetSlotCount(m_slot);
            Move(m_slot, slot, count);
            const uint after = GetSlotCount(m_slot);
            placed = before > after ? before - after : 0;
        }

        m_count -= Items::Min(placed, m_count);
        if (m_count == 0)
            Drain();
    }

    /// Всё из руки; целая стопка на чужой предмет - обмен, и в руке уже он
    private void PlaceAll(int slot)
    {
        if (slot == m_slot || slot == int(Blocks::FIRE_SLOT) || CanStack(slot)) {
            Place(slot, m_count);
            return;
        }

        if (m_count < GetSlotCount(m_slot) || !Move(m_slot, slot, 0))
            return;

        ++m_revision;
        const ItemStack@ stack = GetStack(m_slot);
        if (stack is null || stack.count == 0) {
            Drain();
            return;
        }
        m_item = stack.item;
        m_count = stack.count;
    }

    private void Drain()
    {
        m_slot = -1;
        m_count = 0;
    }

    /// Такие же предметы из всех ячеек - к взятой стопке, начатые стопки первыми
    private void Gather()
    {
        const uint maxStack = Items::GetMaxStack(m_item);
        const ItemStack@ source = GetStack(m_slot);
        if (source is null)
            return;

        const uint blockSlots = GetBlockSlotsCount();
        for (int pass = 0; pass < 2; ++pass) {
            for (uint i = 0; i < m_inventory.GetSlotsCount() + blockSlots; ++i) {
                const int slot = i < m_inventory.GetSlotsCount() ? int(i) : int(Blocks::FIRST_SLOT + i - m_inventory.GetSlotsCount());
                const uint count = GetSlotCount(slot);
                if (slot == m_slot || count == 0 || (count >= maxStack) != (pass == 1) || !AreSame(slot, m_slot))
                    continue;

                const uint before = GetSlotCount(m_slot);
                if (before >= maxStack)
                    return;

                Move(slot, m_slot, 0);
                m_count += GetSlotCount(m_slot) - before;
                ++m_revision;
            }
        }
    }

    /// count 0 - всё из руки. Из блока на землю не выбросить: взятое уходит в рюкзак
    private void Drop(uint count)
    {
        if (m_slot < 0)
            return;

        const uint dropped = count == 0 ? m_count : Items::Min(count, m_count);
        if (m_slot >= int(Blocks::FIRST_SLOT)) {
            if (Blocks::local !is null)
                Blocks::local.Move(uint(m_slot), Blocks::ANY_SLOT, dropped);
        }
        else
            m_inventory.Drop(uint(m_slot), dropped);

        m_count -= dropped;
        ++m_revision;
        if (m_count == 0)
            Drain();
    }

    /// ------------------------------------------ на другую сторону ------------------------------------------

    /// Открыт блок - между ним и инвентарём (топливо у печи - в топку), иначе между рюкзаком и панелью
    private void TransferSlot(int slot)
    {
        if (slot == int(Blocks::FIRE_SLOT) || IsEmpty(slot))
            return;

        ++m_revision;
        BuildPartDefinition@ definition = Blocks::local !is null ? Blocks::local.GetOpenDefinition() : null;
        if (definition !is null) {
            ItemDefinition@ item = Items::Get(GetStack(slot).item);
            if (slot < int(Blocks::FIRST_SLOT) && definition.furnace !is null && item !is null && item.fuel > 0.0f)
                Move(slot, int(Blocks::FIRE_SLOT), 0);
            else
                Blocks::local.Move(uint(slot), Blocks::ANY_SLOT, 0);
            return;
        }

        const bool isHotbar = slot < int(Items::HOTBAR_SIZE);
        const uint first = isHotbar ? Items::HOTBAR_SIZE : 0;
        const uint last = isHotbar ? Items::INVENTORY_SIZE : Items::HOTBAR_SIZE;
        for (int pass = 0; pass < 2; ++pass) {
            for (uint i = first; i < last && !IsEmpty(slot); ++i) {
                if (IsEmpty(int(i)) ? pass == 1 : pass == 0 && AreSame(int(i), slot))
                    Move(slot, int(i), 0);
            }
        }
    }

    private void TransferSame(int slot)
    {
        const String item = m_transferredItem;
        const uint blockSlots = GetBlockSlotsCount();
        for (uint i = 0; i < m_inventory.GetSlotsCount() + blockSlots; ++i) {
            const int other = i < m_inventory.GetSlotsCount() ? int(i) : int(Blocks::FIRST_SLOT + i - m_inventory.GetSlotsCount());
            if (IsSameSide(slot, other) && !IsEmpty(other) && GetStack(other).item == item)
                TransferSlot(other);
        }
    }

    private bool IsSameSide(int slot, int other) const
    {
        const int border = int(Blocks::IsOpen() ? Blocks::FIRST_SLOT : Items::HOTBAR_SIZE);
        return (slot < border) == (other < border);
    }

    /// ------------------------------------------ ячейки ------------------------------------------

    /// Содержимое своей ячейки или ячейки открытого блока; null - нет такой ячейки
    const ItemStack@ GetStack(int slot) const
    {
        if (slot < 0 || m_inventory is null)
            return null;
        if (slot < int(Blocks::FIRST_SLOT))
            return m_inventory.GetSlotStack(uint(slot));

        const BlockRecord@ record = Blocks::local !is null ? Blocks::local.GetOpenRecord() : null;
        const uint index = uint(slot) - Blocks::FIRST_SLOT;
        if (record is null || !record.content.IsValidSlot(index))
            return null;
        return record.content.slots[index];
    }

    private uint GetBlockSlotsCount() const
    {
        const BlockRecord@ record = Blocks::local !is null ? Blocks::local.GetOpenRecord() : null;
        return record is null ? 0 : record.content.slots.size();
    }

    private uint GetSlotCount(int slot) const
    {
        const ItemStack@ stack = GetStack(slot);
        return stack is null ? 0 : stack.count;
    }

    private bool IsEmpty(int slot) const
    {
        return GetSlotCount(slot) == 0;
    }

    private bool AreSame(int slot, int other) const
    {
        const ItemStack@ stack = GetStack(slot);
        const ItemStack@ otherStack = GetStack(other);
        return stack !is null && otherStack !is null && stack.item == otherStack.item && stack.data.CanMerge(otherStack.data);
    }

    /// Взятое ляжет в ячейку без обмена
    private bool CanStack(int slot) const
    {
        return slot == m_slot || CanCookIn(slot)
            || (slot != int(Blocks::FIRE_SLOT) && GetStack(slot) !is null && (IsEmpty(slot) || AreSame(slot, m_slot)));
    }

    /// В ячейке горшок, в который взятая еда ещё войдёт. Только между своими ячейками (Inventory::Move)
    private bool CanCookIn(int slot) const
    {
        const int first = int(Blocks::FIRST_SLOT);
        const ItemStack@ pot = slot < 0 || slot >= first || m_slot < 0 || m_slot >= first ? null : GetStack(slot);
        return pot !is null && Cooking::GetRoom(pot, m_item) > 0;
    }

    private bool IsDragged(int slot) const
    {
        for (uint i = 0; i < m_dragged.size(); ++i) {
            if (m_dragged[i] == slot)
                return true;
        }
        return false;
    }

    private bool IsSpreading() const
    {
        return m_drag == HandDrag::Spread && m_dragged.size() > 1;
    }

    private uint GetShare() const
    {
        return m_dragged.size() == 0 ? 0 : m_count / m_dragged.size();
    }

    /// count 0 - вся стопка. false - ничего не изменилось (у топки - запрос не отправлен)
    private bool Move(int from, int to, uint count)
    {
        const int first = int(Blocks::FIRST_SLOT);
        if (from < first && to < first)
            return m_inventory.Move(uint(from), uint(to), count);
        if (Blocks::local is null)
            return false;

        if (to != int(Blocks::FIRE_SLOT)) {
            const uint revision = Blocks::local.GetRevision();
            Blocks::local.Move(uint(from), uint(to), count);
            return revision != Blocks::local.GetRevision();
        }

        if (from >= first)
            return false;
        m_inventory.SendMoves();
        Blocks::local.AddFuel(uint(from), count);
        return true;
    }
}
