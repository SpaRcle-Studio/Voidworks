/// Ячейки инвентаря, первые Items::HOTBAR_SIZE - панель быстрого доступа.
/// Одни и те же операции выполняют сервер (его инвентарь главный) и игрок (сразу, не дожидаясь ответа)
class Inventory
{
    Vector<ItemStack> slots;

    void Reset()
    {
        SetSize(Items::INVENTORY_SIZE);
    }

    /// Пустые ячейки
    void SetSize(uint size)
    {
        slots.clear();
        for (uint i = 0; i < size; ++i)
            slots.pushBack(ItemStack());
    }

    bool IsValidSlot(uint slot) const
    {
        return slot < slots.size();
    }

    bool IsEmpty() const
    {
        for (uint i = 0; i < slots.size(); ++i) {
            if (!slots[i].IsEmpty())
                return false;
        }
        return true;
    }

    /// Сначала в начатые стопки, затем в пустые ячейки. Возвращает, сколько не поместилось
    uint Add(const String&in item, uint count)
    {
        return Add(item, count, Items::NO_DATA);
    }

    uint Add(const String&in item, uint count, const ItemData&in data)
    {
        const uint maxStack = Items::GetMaxStack(item);
        if (maxStack == 0)
            return count;

        for (uint i = 0; i < slots.size() && count > 0; ++i) {
            if (slots[i].IsEmpty() || !(slots[i].item == item) || slots[i].count >= maxStack || !slots[i].data.CanMerge(data))
                continue;

            const uint added = Items::Min(count, maxStack - slots[i].count);
            slots[i].data.Merge(slots[i].count, data, added);
            slots[i].count += added;
            count -= added;
        }

        for (uint i = 0; i < slots.size() && count > 0; ++i) {
            if (!slots[i].IsEmpty())
                continue;

            const uint added = Items::Min(count, maxStack);
            slots[i].item = item;
            slots[i].count = added;
            slots[i].data = data;
            count -= added;
        }

        return count;
    }

    /// Ячейка первого инструмента вида tool (Items.json: tool), -1 - нет
    int FindTool(const String&in tool) const
    {
        for (uint i = 0; i < slots.size(); ++i) {
            if (slots[i].IsEmpty())
                continue;

            ItemDefinition@ definition = Items::Get(slots[i].item);
            if (definition !is null && definition.tool == tool)
                return int(i);
        }
        return -1;
    }

    /// Износ инструмента в ячейке slot на uses применений. true - инструмент сломался и исчез
    bool Wear(uint slot, uint uses)
    {
        if (!IsValidSlot(slot) || slots[slot].IsEmpty())
            return false;

        ItemDefinition@ definition = Items::Get(slots[slot].item);
        if (definition is null || definition.durability == 0)
            return false;

        const int64 wear = slots[slot].data.GetInteger(ItemKeys::WEAR) + int64(uses);
        if (wear < int64(Items::GetDurability(definition, slots[slot].data))) {
            slots[slot].data.SetInteger(ItemKeys::WEAR, wear);
            return false;
        }

        Take(slot, 1);
        slots[slot].data.Remove(ItemKeys::WEAR);
        return true;
    }

    uint Count(const String&in item) const
    {
        uint count = 0;
        for (uint i = 0; i < slots.size(); ++i) {
            if (slots[i].IsSpare(item))
                count += slots[i].count;
        }
        return count;
    }

    /// Все или ничего: false - предметов меньше count
    bool Remove(const String&in item, uint count)
    {
        if (Count(item) < count)
            return false;

        for (uint i = slots.size(); i > 0 && count > 0; --i) {
            if (slots[i - 1].IsSpare(item))
                count -= Take(i - 1, count);
        }
        return true;
    }

    /// count 0 - вся стопка. Возвращает, сколько взято
    uint Take(uint slot, uint count)
    {
        if (!IsValidSlot(slot) || slots[slot].IsEmpty())
            return 0;

        if (count == 0 || count > slots[slot].count)
            count = slots[slot].count;

        slots[slot].count -= count;
        if (slots[slot].count == 0)
            slots[slot].Clear();

        return count;
    }

    /// count предметов (0 - вся стопка) в пустую ячейку или в стопку того же предмета - сколько влезет; еда на котелок -
    /// в котелок (Cooking.as); посуда на посуду - перелить или зачерпнуть (Vessels.as); вся стопка на чужой предмет - обмен
    /// ячейками
    bool Move(uint from, uint to, uint count)
    {
        if (from == to || !IsValidSlot(from) || !IsValidSlot(to) || slots[from].IsEmpty())
            return false;

        if (count == 0 || count > slots[from].count)
            count = slots[from].count;

        const uint put = Cooking::Add(slots[to], slots[from].item, count);
        if (put > 0) {
            Take(from, put);
            return true;
        }
        if (!slots[to].IsEmpty() && Vessels::Combine(slots[from], slots[to]))
            return true;

        if (slots[to].IsEmpty() || (slots[to].item == slots[from].item && slots[to].data.CanMerge(slots[from].data))) {
            const uint maxStack = Items::GetMaxStack(slots[from].item);
            const uint stored = slots[to].IsEmpty() ? 0 : slots[to].count;
            const uint moved = stored >= maxStack ? 0 : Items::Min(count, maxStack - stored);
            if (moved == 0)
                return false;

            slots[to].item = slots[from].item;
            slots[to].count = stored + moved;
            slots[to].data.Merge(stored, slots[from].data, moved);
            Take(from, moved);
            return true;
        }

        if (count < slots[from].count)
            return false;

        const ItemStack stored = slots[to];
        slots[to] = slots[from];
        slots[from] = stored;
        return true;
    }

    /// Ячейки от first и дальше: начатые стопки складываются, порядок - разделы и описания Items.json, затем содержимое и
    /// износ. Результат зависит только от содержимого: игрок и сервер сортируют каждый у себя
    void Sort(uint first)
    {
        Vector<ItemStack> sorted;
        for (uint i = first; i < slots.size(); ++i) {
            if (slots[i].IsEmpty())
                continue;

            uint place = sorted.size();
            while (place > 0 && IsBefore(slots[i], sorted[place - 1]))
                --place;

            sorted.pushBack(ItemStack());
            for (uint j = sorted.size() - 1; j > place; --j)
                sorted[j] = sorted[j - 1];
            sorted[place] = slots[i];
        }

        for (uint i = first; i < slots.size(); ++i)
            slots[i].Clear();

        uint slot = first;
        for (uint i = 0; i < sorted.size(); ++i) {
            uint left = sorted[i].count;
            const uint maxStack = Items::GetMaxStack(sorted[i].item);
            if (slot > first && slots[slot - 1].item == sorted[i].item && slots[slot - 1].data.CanMerge(sorted[i].data)
                && slots[slot - 1].count < maxStack) {
                const uint added = Items::Min(left, maxStack - slots[slot - 1].count);
                slots[slot - 1].data.Merge(slots[slot - 1].count, sorted[i].data, added);
                slots[slot - 1].count += added;
                left -= added;
            }
            if (left == 0)
                continue;

            slots[slot] = sorted[i];
            slots[slot].count = left;
            ++slot;
        }
    }

    private bool IsBefore(const ItemStack&in stack, const ItemStack&in other) const
    {
        const int index = Items::Find(stack.item);
        const int otherIndex = Items::Find(other.item);
        if (index == otherIndex) {
            const uint order = Contents::GetOrder(stack.data);
            const uint otherOrder = Contents::GetOrder(other.data);
            return order == otherOrder ? stack.data.GetInteger(ItemKeys::WEAR) < other.data.GetInteger(ItemKeys::WEAR) : order < otherOrder;
        }

        const ItemDefinition@ definition = Items::GetAt(index);
        const ItemDefinition@ otherDefinition = Items::GetAt(otherIndex);
        if (definition is null || otherDefinition is null)
            return definition !is null;
        return definition.category == otherDefinition.category ? index < otherIndex : definition.category < otherDefinition.category;
    }
}
