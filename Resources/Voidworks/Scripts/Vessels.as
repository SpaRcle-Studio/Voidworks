/// Посуда. Вода в ней - глотки: у кувшина и вазона их servings, у котелка и фляги sips (Items.json), в вылепленной посуде -
/// по объёму (ItemKeys::CAPACITY). Сколько осталось, хранит ItemKeys::SERVINGS, нет свойства - посуда полная.
/// Воду переливают, а блюдо зачерпывают миской (bowl, bowlItem), перетаскивая одно на другое в рюкзаке (Inventory::Move).
///
/// Вазон (placeable) стоит на земле: пустой хранит вещи (storage, WorldItem::content), окно у него общее с сундуком
/// (BlocksView.as), а налитый - источник воды: из него пьют, наливают в него и из него.

namespace Vessels
{
    const uint MIN_STORAGE = 4;
    const uint MAX_STORAGE = 18;

    /// Описания хранилищ для окна блока, по одному на предмет и число ячеек
    Vector<BuildPartDefinition@> storages;

    /// В предмете вода, которую можно перелить
    bool IsWater(const ItemDefinition@ definition)
    {
        return definition !is null && definition.water > 0.0f && definition.food <= 0.0f && !definition.emptyItem.empty();
    }

    /// Глотков в полной посуде
    uint GetFullSips(const ItemDefinition@ definition, const ItemData&in data)
    {
        return Cooking::ScaleByCapacity(definition.servings > 0 ? definition.servings : definition.sips, definition, data);
    }

    uint GetSips(const ItemDefinition@ definition, const ItemData&in data)
    {
        return uint(data.GetInteger(ItemKeys::SERVINGS, int64(GetFullSips(definition, data))));
    }

    void SetSips(ItemStack& stack, const ItemDefinition@ definition, uint sips)
    {
        if (sips < GetFullSips(definition, stack.data))
            stack.data.SetInteger(ItemKeys::SERVINGS, int64(sips));
        else
            stack.data.Remove(ItemKeys::SERVINGS);
    }

    /// Можно наполнить у воды: пустая или с такой же водой, но не до края
    bool CanFill(const ItemDefinition@ definition, const ItemData&in data)
    {
        return definition !is null && !definition.filledItem.empty()
            && (!(definition.filledItem == definition.id) || GetSips(definition, data) < GetFullSips(definition, data));
    }

    /// Сколько поместится. Сырая вода портит кипячёную. false - ничего не изменилось
    bool Pour(ItemStack& from, ItemStack& to)
    {
        const ItemDefinition@ source = Items::Get(from.item);
        const ItemDefinition@ target = Items::Get(to.item);
        if (from.count != 1 || to.count != 1 || !IsWater(source) || target is null)
            return false;

        const bool isStarted = IsWater(target);
        const ItemDefinition@ empty = isStarted ? Items::Get(target.emptyItem) : target;
        const ItemDefinition@ filled = empty is null || empty.filledItem.empty() ? null : Items::Get(empty.filledItem);
        if (filled is null)
            return false;

        const uint full = GetFullSips(filled, to.data);
        const uint stored = isStarted ? GetSips(target, to.data) : 0;
        const uint available = GetSips(source, from.data);
        if (stored >= full || available == 0)
            return false;

        const uint poured = Items::Min(available, full - stored);
        const bool isClean = source.sicknessChance <= 0.0f && (!isStarted || target.sicknessChance <= 0.0f);
        to.item = isClean && !filled.boiledItem.empty() ? filled.boiledItem : filled.id;
        to.data.KeepOwn();
        SetSips(to, filled, stored + poured);

        if (poured < available) {
            SetSips(from, source, available - poured);
            return true;
        }
        from.item = source.emptyItem;
        from.data.KeepOwn();
        return true;
    }

    /// Порции блюда из котелка в пустую миску
    bool Ladle(ItemStack& meal, ItemStack& bowl)
    {
        const ItemDefinition@ source = Items::Get(meal.item);
        const ItemDefinition@ target = Items::Get(bowl.item);
        if (meal.count != 1 || bowl.count != 1 || source is null || target is null || source.bowlItem.empty() || !target.isBowl)
            return false;

        const ItemDefinition@ filled = Items::Get(source.bowlItem);
        if (filled is null)
            return false;

        const uint total = Cooking::GetServingsCount(source, meal.data);
        const uint available = uint(meal.data.GetInteger(ItemKeys::SERVINGS, int64(total)));
        const uint taken = Items::Min(available, Cooking::GetServingsCount(filled, bowl.data));

        bowl.item = filled.id;
        bowl.data.KeepOwn();
        bowl.data.SetText(ItemKeys::CONTENT, meal.data.GetText(ItemKeys::CONTENT));
        bowl.data.SetInteger(ItemKeys::SHARE, int64(total));
        bowl.data.SetInteger(ItemKeys::SERVINGS, int64(taken));
        for (uint i = 0; i < taken; ++i)
            Cooking::TakeServing(meal);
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
        return definition !is null && definition.isPlaceable && (definition.storage > 0 || IsWater(definition));
    }

    /// Хранилище предмета; null - предмет ничего не хранит
    BuildPartDefinition@ GetStorage(const ItemDefinition@ definition, const ItemData&in data)
    {
        if (definition is null || definition.storage == 0)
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
        const uint slots = Cooking::ScaleByCapacity(definition.storage, definition, data);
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
