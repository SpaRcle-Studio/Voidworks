/// Содержимое посуды - состояние стопки, а не отдельный предмет: id из Voidworks/Items/Contents.json всех модов лежит в
/// ItemKeys::CONTENT, нет свойства - посуда пуста. Новое содержимое или новая посуда - одна запись, а не по предмету,
/// картинке и префабу на каждое сочетание. Что с содержимым делают - Vessels.as и Cooking.as.
/// Названия - Content.json: content.<id>, его формы (acc) и inside - как оно звучит после названия посуды.

class ContentDefinition
{
    String id;
    /// Contents::WATER_KIND, RAW_KIND или MEAL_KIND
    String kind;
    /// что даёт один глоток или порция, доли шкал; сытость сваренной еды считается по её кускам (Cooking::GetServing)
    float food = 0.0f;
    float water = 0.0f;
    float warmth = 0.0f;
    float sicknessChance = 0.0f;
    /// чем становится на огне; пусто - ничем
    String heated;
    /// Блюдо варится, если доля кусков вида foodKind не меньше share; без foodKind - из любой еды
    String foodKind;
    float share = 0.0f;

    /// поверхность в посуде: начало координат - её середина, радиус - Contents::PREFAB_RADIUS
    String prefab;
    /// картинка той же поверхности и значки поверх иконки посуды (ItemIcon.as)
    String icon;
    Vector<String> badges;

    void Load(JsonValueView@ entry)
    {
        id = Json::GetText(entry, "id");
        kind = Json::GetText(entry, "kind");
        food = Json::GetFloat(entry, "food");
        water = Json::GetFloat(entry, "water");
        warmth = Json::GetFloat(entry, "warmth");
        sicknessChance = Json::GetFloat(entry, "sicknessChance");
        heated = Json::GetText(entry, "heated");
        foodKind = Json::GetText(entry, "foodKind");
        share = Json::GetFloat(entry, "share");
        prefab = Json::GetText(entry, "prefab");
        icon = Json::GetText(entry, "icon");
        badges = Json::GetTexts(entry, "badges");
    }
}

namespace Contents
{
    const String WATER_KIND = "water";
    const String RAW_KIND = "raw";
    const String MEAL_KIND = "meal";

    /// вода, которую набирают в водоёме, и несваренная еда в ней
    const String WATER = "water";
    const String RAW_FOOD = "raw_food";

    /// Tools/build_pottery_models.py: WATER_RADIUS
    const float PREFAB_RADIUS = 0.087f;

    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    Vector<ContentDefinition@> definitions;
    bool isLoaded = false;

    void Load()
    {
        isLoaded = true;
        definitions.clear();

        JsonValue json;
        if (!json.LoadLayeredResource("Voidworks/Items/Contents.json"))
            return;

        JsonValueView@ list = json.View().Get("contents");
        for (uint i = 0; i < list.GetCount(); ++i) {
            ContentDefinition@ definition = ContentDefinition();
            definition.Load(list.At(i));
            definitions.pushBack(definition);
        }
    }

    /// Номер в Contents.json, -1 - нет такого содержимого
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

    /// null - нет такого содержимого
    ContentDefinition@ Get(const String&in id)
    {
        const int index = Find(id);
        return index < 0 ? null : definitions[uint(index)];
    }

    /// Порядок при сортировке: сначала пустая посуда, последней - с неизвестным содержимым
    uint GetOrder(const ItemData&in data)
    {
        if (IsEmpty(data))
            return 0;
        const int index = Find(data.GetText(ItemKeys::CONTENT));
        return index < 0 ? definitions.size() + 1 : uint(index) + 1;
    }

    bool IsEmpty(const ItemData&in data)
    {
        return data.IsEmpty() || !data.Has(ItemKeys::CONTENT);
    }

    /// null - посуда пуста или содержимое неизвестно (мод, из которого оно, отключён)
    ContentDefinition@ Of(const ItemData&in data)
    {
        return IsEmpty(data) ? null : Get(data.GetText(ItemKeys::CONTENT));
    }

    bool IsKind(const ItemData&in data, const String&in kind)
    {
        const ContentDefinition@ definition = Of(data);
        return definition !is null && definition.kind == kind;
    }

    /// Что получится из кусков еды: блюдо с большей долей своего вида, из равных - первое. null - ничего
    ContentDefinition@ FindMeal(const Vector<String>&in pieces)
    {
        if (!isLoaded)
            Load();

        ContentDefinition@ found;
        for (uint i = 0; i < definitions.size(); ++i) {
            ContentDefinition@ meal = definitions[i];
            if (!(meal.kind == MEAL_KIND) || (found !is null && meal.share <= found.share))
                continue;
            if (meal.foodKind.empty() || Cooking::GetShare(pieces, meal.foodKind) >= Math::Max(meal.share, 0.0001f))
                @found = meal;
        }
        return found;
    }

    /// Предмет с содержимым в командах консоли: "pot:water"
    String GetStackId(const ItemStack&in stack)
    {
        return IsEmpty(stack.data) ? stack.item : stack.item + ":" + stack.data.GetText(ItemKeys::CONTENT);
    }

    String GetIds()
    {
        if (!isLoaded)
            Load();

        String result;
        for (uint i = 0; i < definitions.size(); ++i)
            result += (i > 0 ? ", " : "") + definitions[i].id;
        return result;
    }

    /// Содержимое как значение подстановки: "{item.acc}" - "воду"
    String GetNameLink(const String&in id)
    {
        return Get(id) is null ? "@content.missing" : "@content." + id;
    }

    String GetNameLink(const ItemData&in data)
    {
        return GetNameLink(data.GetText(ItemKeys::CONTENT));
    }
}
