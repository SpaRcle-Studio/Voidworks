/// Варка. В посуду с водой (Items.json: vessel.pieces - сколько кусков входит) кладут еду (cooked, foodKind): в рюкзаке - на
/// ячейку посуды (Inventory::Move). Куски лежат в метаданных (ItemKeys::PIECES), поэтому у каждой похлёбки своя сытость.
/// Варят на костре (ItemsServer::Boil) или в печи (Processes.json). Блюдо зависит от того, чего в посуде больше
/// (Contents::FindMeal), и съедается порциями. Варка обезвреживает сырые коренья, но не всякий яд (cookedSicknessChance).

namespace Cooking
{
    /// прибавка к сытости за каждый вид еды в посуде, кроме первого
    const float VARIETY_BONUS = 0.1f;

    /// В посуде лежит несваренная еда
    bool IsRaw(const ItemData&in data)
    {
        return Contents::IsKind(data, Contents::RAW_KIND);
    }

    Vector<String> GetPieces(const ItemData&in data)
    {
        Vector<String> pieces;
        if (!data.IsEmpty())
            pieces = data.GetText(ItemKeys::PIECES).SplitWords();
        return pieces;
    }

    /// Сколько кусков food ещё войдёт в pot; 0 - в нём не варят или это не еда для варки
    uint GetRoom(const ItemStack&in pot, const String&in food)
    {
        const ItemDefinition@ definition = pot.IsEmpty() ? null : Items::Get(pot.item);
        if (definition is null || definition.vessel.pieces == 0 || !(Vessels::IsWater(pot.data) || IsRaw(pot.data)))
            return 0;

        const ItemDefinition@ piece = Items::Get(food);
        if (piece is null || piece.foodKind.empty())
            return 0;

        const uint count = GetPieces(pot.data).size();
        const uint limit = Vessels::GetFull(definition, pot.data, Contents::Get(Contents::RAW_FOOD));
        return count >= limit ? 0 : limit - count;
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

        pot.data.SetText(ItemKeys::CONTENT, Contents::RAW_FOOD);
        pot.data.SetText(ItemKeys::PIECES, String::Join(pieces, " "));
        pot.data.Remove(ItemKeys::SERVINGS);
        return added;
    }

    /// Чем содержимое станет на огне: сырая еда - блюдом, сырая вода - кипячёной. null - ничем
    ContentDefinition@ GetHeated(const ItemData&in data)
    {
        const ContentDefinition@ content = Contents::Of(data);
        if (content is null)
            return null;
        return content.kind == Contents::RAW_KIND ? Contents::FindMeal(GetPieces(data)) : Contents::Get(content.heated);
    }

    /// false - ничего не изменилось
    bool Heat(ItemData& data)
    {
        const ContentDefinition@ result = GetHeated(data);
        if (result is null)
            return false;

        data.SetText(ItemKeys::CONTENT, result.id);
        return true;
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

    /// Что даёт один съеденный предмет, а у содержимого посуды - глоток или порция
    ItemConsumed GetServing(const String&in item, const ItemData&in data)
    {
        ItemConsumed result;
        result.item = item;

        const ItemDefinition@ definition = Items::Get(item);
        if (definition is null)
            return result;

        if (Contents::IsEmpty(data)) {
            result.food = definition.food;
            result.water = definition.water;
            result.warmth = definition.warmth;
            result.sicknessChance = definition.sicknessChance;
            result.sicknessTime = definition.sicknessTime;
            return result;
        }

        const ContentDefinition@ content = Contents::Of(data);
        if (content is null)
            return result;

        result.food = content.food;
        result.water = content.water;
        result.warmth = content.warmth;
        result.sicknessChance = content.sicknessChance;
        if (content.kind == Contents::WATER_KIND && definition.vessel.wholeWater > 0.0f) {
            result.water = definition.vessel.wholeWater * float(Vessels::GetLeft(definition, data)) / float(Vessels::GetFull(definition, data, content));
            result.sicknessChance = content.sicknessChance > 0.0f ? definition.vessel.wholeSicknessChance : 0.0f;
        }
        if (content.kind == Contents::MEAL_KIND)
            AddPieces(result, definition, data, content);
        return result;
    }

    /// Сытость и яд блюда - от кусков, из которых оно сварено
    void AddPieces(ItemConsumed& result, const ItemDefinition@ definition, const ItemData&in data, const ContentDefinition@ content)
    {
        const Vector<String> pieces = GetPieces(data);
        if (pieces.size() == 0)
            return;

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
        result.food = food * (1.0f + variety) / float(data.GetInteger(ItemKeys::SHARE, int64(Vessels::GetFull(definition, data, content))));
        result.sicknessChance = 1.0f - healthyChance;
    }

    /// Предмет или содержимое посуды можно съесть или выпить
    bool IsEdible(const String&in item, const ItemData&in data)
    {
        const ItemConsumed serving = GetServing(item, data);
        return serving.food > 0.0f || serving.water > 0.0f;
    }

    /// "Зерно ржи x3, Боровик": что лежит в посуде, по названиям, известным игроку; пусто - ничего
    String DescribePieces(const ItemData&in data)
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
                "state", ItemStates::NORMAL);
        }
        return result;
    }

    /// Подпись ячейки: сколько глотков воды, кусков сырой еды или порций блюда; пусто - посуда пуста или в ней один глоток
    String DescribeFill(const String&in item, const ItemData&in data)
    {
        const ContentDefinition@ content = Contents::Of(data);
        if (content is null)
            return "";

        const ItemDefinition@ definition = Items::Get(item);
        if (content.kind == Contents::MEAL_KIND)
            return "" + Vessels::GetLeft(definition, data);

        const uint full = Vessels::GetFull(definition, data, content);
        const uint left = content.kind == Contents::RAW_KIND ? GetPieces(data).size() : Vessels::GetLeft(definition, data);
        return full > 1 ? "" + left + "/" + full : "";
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
