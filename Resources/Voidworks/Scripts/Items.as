/// Предметы: описания из Voidworks/Items/Items.json, стопки, инвентарь и предметы, лежащие в мире.
/// Описания одинаковы у всех процессов, по сети предмет передается своим id.

class ItemDefinition
{
    String id;
    String name;
    uint maxStack = 1;
    /// как предмет выглядит в мире; пусто - не виден, но подбирается
    String prefab;
    /// эффект (частицы), создается вместе с видом предмета в мире
    String effect;

    /// съедобный: сколько сытости и воды (доли шкалы) дает один предмет
    float food = 0.0f;
    float water = 0.0f;
    /// ставится в мир использованием (PlayerInventory::Use)
    bool isPlaceable = false;
    /// лежащий в мире предмет греет: градусы в центре, к heatRadius метрам спадают до нуля
    float heat = 0.0f;
    float heatRadius = 0.0f;
    /// во сне рядом (в пределах restRadius метров) бодрость восстанавливается в restBonus раз быстрее
    float restBonus = 1.0f;
    float restRadius = 0.0f;
    /// выбранный в панели предмет игрок держит в руке (HeldItem.as), и он греет на heldHeat градусов
    bool isHoldable = false;
    float heldHeat = 0.0f;

    bool IsEdible() const
    {
        return food > 0.0f || water > 0.0f;
    }
}

namespace Items
{
    const uint HOTBAR_SIZE = 9;
    const uint BACKPACK_SIZE = 18;
    const uint INVENTORY_SIZE = HOTBAR_SIZE + BACKPACK_SIZE;

    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    Vector<ItemDefinition> definitions;
    bool isLoaded = false;

    uint Min(uint a, uint b)
    {
        return a < b ? a : b;
    }

    float GetFloat(JsonValueView@ entry, const String&in key, float fallback)
    {
        if (!entry.Has(key))
            return fallback;
        return float(entry.Get(key).GetNumber());
    }

    void Load()
    {
        isLoaded = true;
        definitions.clear();

        JsonValue json;
        if (!json.LoadResource("Voidworks/Items/Items.json"))
            return;

        JsonValueView@ list = json.View().Get("items");
        if (list is null || !list.IsValid())
            return;

        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ entry = list.At(i);

            ItemDefinition definition;
            definition.id = String(entry.Get("id").GetString());
            definition.name = String(entry.Get("name").GetString());
            const int64 maxStack = entry.Has("maxStack") ? entry.Get("maxStack").GetInt() : 1;
            definition.maxStack = maxStack < 1 ? 1 : uint(maxStack);
            if (entry.Has("prefab"))
                definition.prefab = String(entry.Get("prefab").GetString());
            if (entry.Has("effect"))
                definition.effect = String(entry.Get("effect").GetString());

            definition.food = GetFloat(entry, "food", 0.0f);
            definition.water = GetFloat(entry, "water", 0.0f);
            definition.isPlaceable = entry.Has("placeable") && entry.Get("placeable").GetBool();
            definition.heat = GetFloat(entry, "heat", 0.0f);
            definition.heatRadius = GetFloat(entry, "heatRadius", 0.0f);
            definition.restBonus = GetFloat(entry, "restBonus", 1.0f);
            definition.restRadius = GetFloat(entry, "restRadius", 0.0f);
            definition.isHoldable = entry.Has("holdable") && entry.Get("holdable").GetBool();
            definition.heldHeat = GetFloat(entry, "heldHeat", 0.0f);

            if (!definition.id.empty())
                definitions.pushBack(definition);
        }
    }

    /// -1 - нет такого предмета
    int Find(const String&in id)
    {
        if (!isLoaded)
            Load();

        for (uint i = 0; i < definitions.size(); ++i) {
            if (definitions[i].id == id)
                return int(i);
        }

        return -1;
    }

    bool Exists(const String&in id)
    {
        return Find(id) >= 0;
    }

    /// 0 - нет такого предмета
    uint GetMaxStack(const String&in id)
    {
        const int index = Find(id);
        return index < 0 ? 0 : definitions[uint(index)].maxStack;
    }

    String GetName(const String&in id)
    {
        const int index = Find(id);
        if (index < 0)
            return id;
        return definitions[uint(index)].name;
    }

    String GetPrefab(const String&in id)
    {
        const int index = Find(id);
        if (index < 0)
            return "";
        return definitions[uint(index)].prefab;
    }

    /// null - нет такого предмета
    ItemDefinition@ Get(const String&in id)
    {
        const int index = Find(id);
        if (index < 0)
            return null;
        return definitions[uint(index)];
    }

    /// Вид предмета (prefab) с эффектом (effect) дочерним объектом, в дереве parent. null - у предмета нет вида
    GameObject@ Instantiate(Scene@ scene, const String&in id, GameObject@ parent)
    {
        ItemDefinition@ definition = Get(id);
        if (scene is null || definition is null || definition.prefab.empty())
            return null;

        GameObject@ object = cast<GameObject>(scene.InstanceFromFile(Path(definition.prefab)));
        if (object is null)
            return null;

        if (!object.MoveToTree(parent)) {
            object.Destroy();
            return null;
        }

        if (definition.effect.empty())
            return object;

        GameObject@ effect = cast<GameObject>(scene.InstanceFromFile(Path(definition.effect)));
        if (effect is null)
            return object;

        /// слой корня экземпляра не берется из префаба, а прозрачные частицы видны только на этом слое
        effect.SetLayer("Particles");
        if (!effect.MoveToTree(object)) {
            effect.Destroy();
            return object;
        }

        Transform@ transform = effect.GetTransform();
        transform.SetTranslation(FVector3::Zero());
        transform.SetQuaternion(Quaternion::Identity());
        return object;
    }

    String GetIds()
    {
        if (!isLoaded)
            Load();

        String result;
        for (uint i = 0; i < definitions.size(); ++i) {
            if (i > 0)
                result += ", ";
            result += definitions[i].id;
        }
        return result;
    }
}

class ItemStack
{
    /// id описания, пусто - ячейка пуста
    String item;
    uint count = 0;

    bool IsEmpty() const
    {
        return count == 0;
    }

    void Clear()
    {
        item = "";
        count = 0;
    }
}

/// Ячейки инвентаря, первые Items::HOTBAR_SIZE - панель быстрого доступа.
/// Одни и те же операции выполняют сервер (его инвентарь главный) и игрок (сразу, не дожидаясь ответа)
class Inventory
{
    Vector<ItemStack> slots;

    void Reset()
    {
        slots.clear();
        for (uint i = 0; i < Items::INVENTORY_SIZE; ++i)
            slots.pushBack(ItemStack());
    }

    bool IsValidSlot(uint slot) const
    {
        return slot < slots.size();
    }

    /// Сначала в начатые стопки, затем в пустые ячейки. Возвращает, сколько не поместилось
    uint Add(const String&in item, uint count)
    {
        const uint maxStack = Items::GetMaxStack(item);
        if (maxStack == 0)
            return count;

        for (uint i = 0; i < slots.size() && count > 0; ++i) {
            if (slots[i].IsEmpty() || !(slots[i].item == item) || slots[i].count >= maxStack)
                continue;

            const uint added = Items::Min(count, maxStack - slots[i].count);
            slots[i].count += added;
            count -= added;
        }

        for (uint i = 0; i < slots.size() && count > 0; ++i) {
            if (!slots[i].IsEmpty())
                continue;

            const uint added = Items::Min(count, maxStack);
            slots[i].item = item;
            slots[i].count = added;
            count -= added;
        }

        return count;
    }

    uint Count(const String&in item) const
    {
        uint count = 0;
        for (uint i = 0; i < slots.size(); ++i) {
            if (slots[i].item == item)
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
            if (slots[i - 1].item == item)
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

    /// count предметов (0 - вся стопка) в пустую ячейку или в стопку того же предмета - сколько влезет;
    /// вся стопка на чужой предмет - обмен ячейками
    bool Move(uint from, uint to, uint count)
    {
        if (from == to || !IsValidSlot(from) || !IsValidSlot(to) || slots[from].IsEmpty())
            return false;

        if (count == 0 || count > slots[from].count)
            count = slots[from].count;

        if (slots[to].IsEmpty() || slots[to].item == slots[from].item) {
            const uint maxStack = Items::GetMaxStack(slots[from].item);
            const uint stored = slots[to].IsEmpty() ? 0 : slots[to].count;
            const uint moved = stored >= maxStack ? 0 : Items::Min(count, maxStack - stored);
            if (moved == 0)
                return false;

            slots[to].item = slots[from].item;
            slots[to].count = stored + moved;
            Take(from, moved);
            return true;
        }

        if (count < slots[from].count)
            return false;

        const String item = slots[to].item;
        const uint stored = slots[to].count;
        slots[to].item = slots[from].item;
        slots[to].count = slots[from].count;
        slots[from].item = item;
        slots[from].count = stored;
        return true;
    }
}

/// Предмет, лежащий в мире. Положение - относительно центра тела body в его осях (у всех игроков одинаково),
/// без тела (сцена без небесных тел) - мировое
class WorldItem
{
    uint id = 0;
    String body;
    String item;
    uint count = 0;
    FVector3 position;
    /// нормаль поверхности, на которой лежит предмет
    FVector3 up = FVector3(0.0f, 1.0f, 0.0f);
    /// поворот вокруг up, градусы
    float yaw = 0.0f;
}
