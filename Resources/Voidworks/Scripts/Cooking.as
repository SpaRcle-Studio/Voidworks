/// Варка. В горшок с водой (Items.json: cookware - сколько кусков входит) кладут еду (cooked, foodKind): в рюкзаке - на
/// ячейку горшка (Inventory::Move). Куски лежат в метаданных горшка (ItemKeys::CONTENT), поэтому у каждой похлёбки своя
/// сытость. Сколько кусков войдёт в вылепленный горшок и сколько выйдет порций, решает его объём (ItemKeys::CAPACITY).
/// Варят на костре (ItemsServer::Boil) или в печи (Processes.json). Блюдо зависит от того, чего в горшке больше
/// (Meals.json), и съедается порциями. Варка обезвреживает сырые коренья, но не всякий яд (cookedSicknessChance).
/// Meals.json: id - предмет блюда, cookware - посуда с сырой едой (Items.json: cookwareItem), из которой оно получается,
/// foodKind и share - какая доля кусков должна быть этого вида. Из подходящих берётся блюдо с большей долей, из равных -
/// первое; без foodKind подходит любая еда.

class MealDefinition
{
    String item;
    String cookware;
    String foodKind;
    float share = 0.0f;
}

namespace Cooking
{
    /// прибавка к сытости за каждый вид еды в горшке, кроме первого
    const float VARIETY_BONUS = 0.1f;
    /// во сколько раз посуда бывает больше обычной (VesselDefinition::capacity)
    const float CAPACITY_LIMIT = 3.0f;

    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    Vector<MealDefinition> meals;
    bool isLoaded = false;

    void Load()
    {
        isLoaded = true;
        meals.clear();

        JsonValue json;
        if (!json.LoadLayeredResource("Voidworks/Items/Meals.json"))
            return;

        JsonValueView@ list = json.View().Get("meals");
        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ entry = list.At(i);

            MealDefinition meal;
            meal.item = String(entry.Get("id").GetString());
            meal.cookware = String(entry.Get("cookware").GetString());
            if (entry.Has("foodKind"))
                meal.foodKind = String(entry.Get("foodKind").GetString());
            meal.share = Items::GetFloat(entry, "share", 0.0f);

            if (Items::Exists(meal.item))
                meals.pushBack(meal);
        }
    }

    /// В предмете лежит сырая еда
    bool IsRaw(const String&in item)
    {
        const ItemDefinition@ definition = Items::Get(item);
        return definition !is null && !definition.cookwareItem.empty();
    }

    Vector<String> GetPieces(const ItemData&in data)
    {
        Vector<String> pieces;
        if (!data.IsEmpty())
            pieces = data.GetText(ItemKeys::CONTENT).SplitWords();
        return pieces;
    }

    /// Сколько кусков food ещё войдёт в pot; 0 - это не горшок или не еда для него
    uint GetRoom(const ItemStack&in pot, const String&in food)
    {
        const ItemDefinition@ definition = pot.IsEmpty() ? null : Items::Get(pot.item);
        if (definition is null || definition.cookware == 0)
            return 0;

        const ItemDefinition@ piece = Items::Get(food);
        if (piece is null || piece.foodKind.empty())
            return 0;

        const uint count = GetPieces(pot.data).size();
        const uint limit = GetPiecesLimit(definition, pot.data);
        return count >= limit ? 0 : limit - count;
    }

    /// count для обычной посуды - для посуды data с её объёмом (ItemKeys::CAPACITY)
    uint ScaleByCapacity(uint count, const ItemDefinition@ definition, const ItemData&in data)
    {
        if (count == 0 || !data.Has(ItemKeys::CAPACITY))
            return count;

        const float share = Math::Clamp(float(data.GetInteger(ItemKeys::CAPACITY)) / definition.vessel.capacity, 0.0f, CAPACITY_LIMIT);
        const uint result = uint(float(count) * share + 0.5f);
        return result < 1 ? 1 : result;
    }

    /// Сколько кусков входит в посуду
    uint GetPiecesLimit(const ItemDefinition@ definition, const ItemData&in data)
    {
        return ScaleByCapacity(definition.cookware, definition, data);
    }

    /// Сколько порций в полной посуде
    uint GetServingsCount(const ItemDefinition@ definition, const ItemData&in data)
    {
        return ScaleByCapacity(definition.servings, definition, data);
    }

    /// Возвращает, сколько вошло
    uint Add(ItemStack& pot, const String&in food, uint count)
    {
        const uint added = Items::Min(count, GetRoom(pot, food));
        if (added == 0)
            return 0;

        Vector<String> pieces = GetPieces(pot.data);
        for (uint i = 0; i < added; ++i)
            pieces.pushBack(food);

        const ItemDefinition@ definition = Items::Get(pot.item);
        if (!definition.cookingItem.empty())
            pot.item = definition.cookingItem;
        pot.data.SetText(ItemKeys::CONTENT, String::Join(pieces, " "));
        /// глотки воды (Vessels.as): дальше это свойство - порции блюда
        pot.data.Remove(ItemKeys::SERVINGS);
        return added;
    }

    void Cook(ItemStack& pot)
    {
        const String meal = GetMeal(pot.item, pot.data);
        if (meal.empty())
            return;

        pot.item = meal;
        pot.data.SetInteger(ItemKeys::SERVINGS, int64(GetServingsCount(Items::Get(meal), pot.data)));
    }

    /// Что сварится в посуде cookware с сырой едой data; пусто - ничего
    String GetMeal(const String&in cookware, const ItemData&in data)
    {
        if (!isLoaded)
            Load();

        const Vector<String> pieces = GetPieces(data);
        int found = -1;
        for (uint i = 0; i < meals.size(); ++i) {
            if (!(meals[i].cookware == cookware) || (found >= 0 && meals[i].share <= meals[uint(found)].share))
                continue;
            if (meals[i].foodKind.empty() || GetShare(pieces, meals[i].foodKind) >= Math::Max(meals[i].share, 0.0001f))
                found = int(i);
        }
        return found < 0 ? "" : meals[uint(found)].item;
    }

    /// Доля кусков вида foodKind
    float GetShare(const Vector<String>&in pieces, const String&in foodKind)
    {
        uint count = 0;
        for (uint i = 0; i < pieces.size(); ++i) {
            const ItemDefinition@ piece = Items::Get(pieces[i]);
            count += piece !is null && piece.foodKind == foodKind ? 1 : 0;
        }
        return pieces.size() == 0 ? 0.0f : float(count) / float(pieces.size());
    }

    /// Что даёт один съеденный предмет, а у блюда - одна порция
    ItemConsumed GetServing(const String&in item, const ItemData&in data)
    {
        ItemConsumed result;
        result.item = item;

        const ItemDefinition@ definition = Items::Get(item);
        if (definition is null)
            return result;

        result.food = definition.food;
        result.water = definition.water;
        result.warmth = definition.warmth;
        result.sicknessChance = definition.sicknessChance;
        result.sicknessTime = definition.sicknessTime;

        if (definition.servings == 0 && Vessels::IsWater(definition) && data.Has(ItemKeys::SERVINGS))
            result.water *= float(Vessels::GetSips(definition, data)) / float(Vessels::GetFullSips(definition, data));

        const Vector<String> pieces = GetPieces(data);
        if (definition.servings == 0 || pieces.size() == 0)
            return result;

        float food = 0.0f;
        float healthyChance = 1.0f;
        uint kinds = 0;
        for (uint i = 0; i < pieces.size(); ++i) {
            const ItemDefinition@ piece = Items::Get(pieces[i]);
            if (piece is null)
                continue;

            food += piece.cooked;
            kinds += CountBefore(pieces, i) == 0 ? 1 : 0;
            healthyChance *= 1.0f - piece.cookedSicknessChance;
            if (piece.cookedSicknessChance > 0.0f)
                result.sicknessTime = Math::Max(result.sicknessTime, piece.sicknessTime);
        }

        const float variety = kinds > 1 ? VARIETY_BONUS * float(kinds - 1) : 0.0f;
        result.food = food * (1.0f + variety) / float(data.GetInteger(ItemKeys::SHARE, int64(GetServingsCount(definition, data))));
        result.sicknessChance = 1.0f - healthyChance;
        return result;
    }

    /// Порция съедена; после последней остаётся пустая посуда
    void TakeServing(ItemStack& meal)
    {
        const ItemDefinition@ definition = Items::Get(meal.item);
        const int64 left = meal.data.GetInteger(ItemKeys::SERVINGS, int64(GetServingsCount(definition, meal.data))) - 1;
        if (left > 0) {
            meal.data.SetInteger(ItemKeys::SERVINGS, left);
            return;
        }

        meal.item = definition.emptyItem;
        meal.data.KeepOwn();
    }

    /// "Зерно ржи x3, Боровик": что лежит в горшке, по названиям, известным игроку; пусто - ничего
    String DescribeContent(const ItemData&in data)
    {
        const Vector<String> pieces = GetPieces(data);
        String result;
        for (uint i = 0; i < pieces.size(); ++i) {
            if (CountBefore(pieces, i) > 0)
                continue;

            uint count = 0;
            for (uint j = i; j < pieces.size(); ++j)
                count += pieces[j] == pieces[i] ? 1 : 0;
            result += (result.empty() ? "" : ", ") + Localization::Get("hud.stack", "item", Items::GetNameLink(pieces[i]), "count", "" + count,
                "state", "normal");
        }
        return result;
    }

    /// Подпись ячейки: сколько глотков воды, кусков в котелке или порций в блюде; пусто - это не они
    String DescribeFill(const String&in item, const ItemData&in data)
    {
        const ItemDefinition@ definition = Items::Get(item);
        if (Vessels::IsWater(definition)) {
            const uint full = Vessels::GetFullSips(definition, data);
            return full > 1 ? "" + Vessels::GetSips(definition, data) + "/" + full : "";
        }

        if (data.IsEmpty() || !data.Has(ItemKeys::CONTENT))
            return "";

        if (data.Has(ItemKeys::SERVINGS))
            return "" + data.GetInteger(ItemKeys::SERVINGS);

        return definition is null ? "" : "" + GetPieces(data).size() + "/" + GetPiecesLimit(definition, data);
    }

    /// Сколько раз кусок index уже встретился раньше
    uint CountBefore(const Vector<String>&in pieces, uint index)
    {
        uint count = 0;
        for (uint i = 0; i < index; ++i)
            count += pieces[i] == pieces[index] ? 1 : 0;
        return count;
    }
}
