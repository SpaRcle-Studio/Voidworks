/// Посуда (Items.json: vessel) и то, что с ней делают: наполняют, переливают, черпают, опустошают. Содержимое (Contents.as)
/// считается глотками воды, кусками сырой еды или порциями блюда, в вылепленной посуде - по объёму (ItemKeys::CAPACITY).
/// Сколько осталось, хранит ItemKeys::SERVINGS, нет свойства - посуда полная.
/// Воду переливают, а блюдо зачерпывают миской, перетаскивая одно на другое в рюкзаке (Inventory::Move).
///
/// Вазон (placeable) стоит на земле: пустой хранит вещи (storage, WorldItem::content), окно у него общее с сундуком
/// (BlocksView.as), а налитый - источник воды: из него пьют, наливают в него и из него.

namespace Vessels
{
    const uint MIN_STORAGE = 4;
    const uint MAX_STORAGE = 18;
    /// во сколько раз посуда бывает больше обычной (VesselDefinition::capacity)
    const float CAPACITY_LIMIT = 3.0f;

    /// Описания хранилищ для окна блока, по одному на предмет и число ячеек
    Vector<BuildPartDefinition@> storages;

    /// count для обычной посуды - для посуды data с её объёмом
    uint ScaleByCapacity(uint count, const ItemDefinition@ definition, const ItemData&in data)
    {
        if (count == 0 || !data.Has(ItemKeys::CAPACITY))
            return count;

        const float share = Math::Clamp(float(data.GetInteger(ItemKeys::CAPACITY)) / definition.vessel.capacity, 0.0f, CAPACITY_LIMIT);
        const uint result = uint(float(count) * share + 0.5f);
        return result < 1 ? 1 : result;
    }

    /// Сколько глотков, кусков или порций content входит в посуду; 0 - такого в ней не бывает
    uint GetFull(const ItemDefinition@ definition, const ItemData&in data, const ContentDefinition@ content)
    {
        if (definition is null || content is null)
            return 0;

        uint count = definition.vessel.servings;
        if (content.kind == Contents::WATER_KIND)
            count = definition.vessel.sips;
        else if (content.kind == Contents::RAW_KIND)
            count = definition.vessel.pieces;
        return ScaleByCapacity(count, definition, data);
    }

    /// Глотков или порций содержимого осталось
    uint GetLeft(const ItemDefinition@ definition, const ItemData&in data)
    {
        return uint(data.GetInteger(ItemKeys::SERVINGS, int64(GetFull(definition, data, Contents::Of(data)))));
    }

    void SetLeft(ItemStack& stack, uint left)
    {
        if (left < GetFull(Items::Get(stack.item), stack.data, Contents::Of(stack.data)))
            stack.data.SetInteger(ItemKeys::SERVINGS, int64(left));
        else
            stack.data.Remove(ItemKeys::SERVINGS);
    }

    /// Прежнее содержимое исчезает
    void Fill(ItemStack& stack, const ContentDefinition@ content, uint left)
    {
        stack.data.KeepOwn();
        stack.data.SetText(ItemKeys::CONTENT, content.id);
        SetLeft(stack, left);
    }

    /// Один глоток или порция; из посуды, которую выпивают сразу, - вся вода
    void TakeServing(ItemStack& stack)
    {
        const ItemDefinition@ definition = Items::Get(stack.item);
        const uint left = GetLeft(definition, stack.data);
        if (left <= 1 || (definition.vessel.wholeWater > 0.0f && IsWater(stack.data)))
            stack.data.KeepOwn();
        else
            SetLeft(stack, left - 1);
    }

    bool IsWater(const ItemData&in data)
    {
        return Contents::IsKind(data, Contents::WATER_KIND);
    }

    /// Можно наполнить у воды: пустая или с такой же водой, но не до края
    bool CanFill(const ItemDefinition@ definition, const ItemData&in data)
    {
        if (definition is null || definition.vessel.sips == 0)
            return false;
        return Contents::IsEmpty(data) || (data.GetText(ItemKeys::CONTENT) == Contents::WATER
            && GetLeft(definition, data) < GetFull(definition, data, Contents::Of(data)));
    }

    /// Из этой посуды черпают миской
    bool IsLadled(const ItemDefinition@ definition, const ItemData&in data)
    {
        return definition !is null && definition.vessel.pieces > 0 && Contents::IsKind(data, Contents::MEAL_KIND);
    }

    /// Пустая миска: в ней не варят, в неё зачерпывают
    bool IsEmptyBowl(const ItemDefinition@ definition, const ItemData&in data)
    {
        return definition !is null && definition.vessel.servings > 0 && definition.vessel.pieces == 0 && Contents::IsEmpty(data);
    }

    /// Сколько поместится. Сырая вода портит кипячёную. false - ничего не изменилось
    bool Pour(ItemStack& from, ItemStack& to)
    {
        if (from.count != 1 || to.count != 1 || !IsWater(from.data) || !(Contents::IsEmpty(to.data) || IsWater(to.data)))
            return false;

        const ContentDefinition@ source = Contents::Of(from.data);
        const ContentDefinition@ target = Contents::Of(to.data);
        const ItemDefinition@ definition = Items::Get(to.item);
        const uint full = GetFull(definition, to.data, source);
        const uint stored = target is null ? 0 : GetLeft(definition, to.data);
        const uint available = GetLeft(Items::Get(from.item), from.data);
        if (stored >= full || available == 0)
            return false;

        const uint poured = Items::Min(available, full - stored);
        Fill(to, target !is null && target.sicknessChance > source.sicknessChance ? target : source, stored + poured);
        if (poured < available)
            SetLeft(from, available - poured);
        else
            from.data.KeepOwn();
        return true;
    }

    /// Порции блюда из котелка в пустую миску
    bool Ladle(ItemStack& meal, ItemStack& bowl)
    {
        const ItemDefinition@ source = Items::Get(meal.item);
        const ItemDefinition@ target = Items::Get(bowl.item);
        if (meal.count != 1 || bowl.count != 1 || !IsLadled(source, meal.data) || !IsEmptyBowl(target, bowl.data))
            return false;

        const ContentDefinition@ content = Contents::Of(meal.data);
        const uint taken = Items::Min(GetLeft(source, meal.data), GetFull(target, bowl.data, content));
        Fill(bowl, content, taken);
        bowl.data.SetText(ItemKeys::PIECES, meal.data.GetText(ItemKeys::PIECES));
        bowl.data.SetInteger(ItemKeys::SHARE, int64(GetFull(source, meal.data, content)));
        for (uint i = 0; i < taken; ++i)
            TakeServing(meal);
        return true;
    }

    /// Одну посуду перетащили на другую: в какую сторону льётся или черпается, решает содержимое
    bool Combine(ItemStack& a, ItemStack& b)
    {
        return Pour(a, b) || Pour(b, a) || Ladle(a, b) || Ladle(b, a);
    }

    /// ------------------------------------------ вазон ------------------------------------------

    /// Стоит на земле, и с ним можно что-то делать
    bool IsStanding(const ItemDefinition@ definition)
    {
        return definition !is null && definition.isPlaceable && (definition.storage > 0 || definition.vessel.sips > 0);
    }

    /// Хранилище предмета; null - предмет ничего не хранит или в нём вода
    BuildPartDefinition@ GetStorage(const ItemDefinition@ definition, const ItemData&in data)
    {
        if (definition is null || definition.storage == 0 || !Contents::IsEmpty(data))
            return null;

        const uint slots = GetStorageSize(definition, data);
        for (uint i = 0; i < storages.size(); ++i) {
            if (storages[i].storage == slots && storages[i].id == definition.id)
                return storages[i];
        }

        BuildPartDefinition@ storage = BuildPartDefinition();
        storage.id = definition.id;
        storage.storage = slots;
        storages.pushBack(storage);
        return storage;
    }

    uint GetStorageSize(const ItemDefinition@ definition, const ItemData&in data)
    {
        const uint slots = ScaleByCapacity(definition.storage, definition, data);
        return slots < MIN_STORAGE ? MIN_STORAGE : Items::Min(slots, MAX_STORAGE);
    }

    /// Содержимое стоящего предмета как блок (BlockRecord::Transfer)
    void OpenRecord(const WorldItem&in item, const BuildPartDefinition@ storage, BlockRecord& record)
    {
        record.Reset(storage, Blocks::WORLD_GRID, item.id);
        for (uint i = 0; i < record.content.slots.size() && i < item.content.slots.size(); ++i)
            record.content.slots[i] = item.content.slots[i];
    }
}
