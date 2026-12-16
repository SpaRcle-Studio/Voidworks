/// Варка. В горшок с водой (Items.json: cookware - сколько кусков входит) кладут еду (cooked, foodKind): в рюкзаке - на
/// ячейку горшка (Inventory::Move). Куски лежат в метаданных горшка (ItemKeys::CONTENT), поэтому у каждой похлёбки своя
/// сытость. Варят на костре (ItemsServer::Boil) или в печи (Processes.json). Блюдо зависит от того, чего в горшке больше,
/// и съедается порциями. Варка обезвреживает сырые коренья, но не всякий яд (cookedSicknessChance).

namespace Cooking
{
    /// горшок, в который уже положили еду
    const String RAW = "pot_cooking";
    const String RAW_EMPTIED = "pot_water";

    const String GRAIN = "grain";
    const String MUSHROOM = "mushroom";
    const String BERRY = "berry";

    /// прибавка к сытости за каждый вид еды в горшке, кроме первого
    const float VARIETY_BONUS = 0.1f;

    bool IsRaw(const String&in item)
    {
        return item == RAW;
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
        return count >= definition.cookware ? 0 : definition.cookware - count;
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

        pot.item = RAW;
        pot.data.SetText(ItemKeys::CONTENT, String::Join(pieces, " "));
        return added;
    }

    void Cook(ItemStack& pot)
    {
        pot.item = GetMeal(GetPieces(pot.data));
        pot.data.SetInteger(ItemKeys::SERVINGS, int64(Items::Get(pot.item).servings));
    }

    String GetMeal(const ItemData&in data)
    {
        return GetMeal(GetPieces(data));
    }

    String GetMeal(const Vector<String>&in pieces)
    {
        uint grain = 0;
        uint mushrooms = 0;
        uint berries = 0;
        for (uint i = 0; i < pieces.size(); ++i) {
            const ItemDefinition@ piece = Items::Get(pieces[i]);
            if (piece is null)
                continue;

            grain += piece.foodKind == GRAIN ? 1 : 0;
            mushrooms += piece.foodKind == MUSHROOM ? 1 : 0;
            berries += piece.foodKind == BERRY ? 1 : 0;
        }

        if (berries == pieces.size() && berries > 0)
            return "pot_compote";
        if (grain > 0 && grain * 2 >= pieces.size())
            return "pot_porridge";
        return mushrooms > 0 && mushrooms * 2 >= pieces.size() ? "pot_mushroom_soup" : "pot_stew";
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
        result.food = food * (1.0f + variety) / float(definition.servings);
        result.sicknessChance = 1.0f - healthyChance;
        return result;
    }

    /// Порция съедена; после последней остаётся пустая посуда
    void TakeServing(ItemStack& meal)
    {
        const ItemDefinition@ definition = Items::Get(meal.item);
        const int64 left = meal.data.GetInteger(ItemKeys::SERVINGS, int64(definition.servings)) - 1;
        if (left > 0) {
            meal.data.SetInteger(ItemKeys::SERVINGS, left);
            return;
        }

        meal.item = definition.emptyItem;
        meal.data.Clear();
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

    /// Подпись ячейки: сколько кусков в горшке или порций в блюде; пусто - это не они
    String DescribeFill(const String&in item, const ItemData&in data)
    {
        if (data.IsEmpty() || !data.Has(ItemKeys::CONTENT))
            return "";

        if (data.Has(ItemKeys::SERVINGS))
            return "" + data.GetInteger(ItemKeys::SERVINGS);

        const ItemDefinition@ definition = Items::Get(item);
        return definition is null ? "" : "" + GetPieces(data).size() + "/" + definition.cookware;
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
