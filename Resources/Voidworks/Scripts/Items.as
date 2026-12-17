/// Предметы: описания из Voidworks/Items/Items.json всех модов, стопки, инвентарь и предметы, лежащие в мире.
/// Описания одинаковы у всех процессов, по сети предмет передается своим id.

class ItemDefinition
{
    String id;
    uint maxStack = 1;
    /// раздел списка изготовления и порядок при сортировке рюкзака: номер в Items::categories
    uint category = 0;
    /// картинка в ячейке (Tools/build_item_icons.py); пусто - вместо неё название
    String icon;
    /// пока игрок не применил предмет, вместо названия - описание, а свойства скрыты (Knowledge.as)
    bool isUnidentified = false;
    /// как предмет выглядит в мире; пусто - не виден, но подбирается
    String prefab;
    /// вид выброшенного (не поставленного) предмета; пусто - prefab
    String droppedPrefab;
    /// пока предмет горит: эффект (частицы) и дополнительный вид без слоя частиц - дочерние объекты вида
    String effect;
    String litPrefab;

    /// съедобный: сколько сытости и воды (доли шкалы) дает один предмет
    float food = 0.0f;
    float water = 0.0f;
    /// что остаётся в ячейке после съеденного (пустая фляга); пусто - ничего
    String emptyItem;
    /// чем становится, если наполнить у воды (WaterSystem под прицелом); пусто - не наполняется
    String filledItem;
    /// вероятность заболеть, выпив предмет (сырая вода)
    float sicknessChance = 0.0f;
    /// сколько секунд длится болезнь от него; 0 - как обычно (PlayerVitals::sicknessDuration)
    float sicknessTime = 0.0f;
    /// доля тепла, которую возвращает съеденное
    float warmth = 0.0f;

    /// Варка (Cooking.as). Кусок еды: вид, сытость сваренного и вероятность заболеть от сваренного; вид пуст - не варится
    String foodKind;
    float cooked = 0.0f;
    float cookedSicknessChance = 0.0f;
    /// посуда с водой: сколько кусков еды входит; 0 - в предмете не варят
    uint cookware = 0;
    /// чем становится посуда, когда в неё положили еду; пусто - остаётся собой
    String cookingItem;
    /// в предмете лежит сырая еда, без неё он - cookwareItem; пусто - сырой еды нет
    String cookwareItem;
    /// блюдо или вода: сколько порций; 0 - съедается целиком
    uint servings = 0;

    /// Посуда (Vessels.as). Вода, которую выпивают за раз: сколько в ней глотков, если её переливать
    uint sips = 0;
    /// пустая миска и чем она становится, если зачерпнуть этого блюда; пусто - его не зачерпнуть
    bool isBowl = false;
    String bowlItem;
    /// поставленный хранит вещи: сколько ячеек; 0 - не хранит
    uint storage = 0;

    /// чем становится, если вскипятить на огне (boilFuel); пусто - не кипятится
    String boiledItem;
    /// поставленный огонь кипятит: сколько секунд горения уходит на одно кипячение; 0 - не кипятит
    float boilFuel = 0.0f;
    /// ставится в мир использованием (PlayerInventory::Use); heat и restBonus действуют только у поставленного
    bool isPlaceable = false;
    /// поставленный предмет не подбирается
    bool isFixed = false;
    /// на поставленном предмете надпись (WorldItem::note): E - прочитать в журнал
    bool isReadable = false;
    /// под поставленным предметом не растёт трава: половина стороны площадки, м; 0 - растёт
    float footprint = 0.0f;
    /// во сколько раз лежащий предмет крупнее настоящего размера: мелкие в траве не видны
    float droppedScale = 1.0f;
    /// на сколько метров взгляд может пройти мимо поставленного предмета, чтобы его выбрать; 0 - как у мелких
    float pickRadius = 0.0f;
    /// на такой высоте над землёй, м, середина предмета, по которой его выбирают взглядом
    float pickHeight = 0.0f;
    /// поставленный предмет греет: градусы в центре, к heatRadius метрам спадают до нуля
    float heat = 0.0f;
    float heatRadius = 0.0f;
    /// во сне рядом (в пределах restRadius метров) бодрость восстанавливается в restBonus раз быстрее
    float restBonus = 1.0f;
    float restRadius = 0.0f;
    /// выбранный в панели предмет игрок держит в руке (HeldItem.as), и он греет на heldHeat градусов
    bool isHoldable = false;
    float heldHeat = 0.0f;
    /// чем работает предмет в руке: build - строит (Builder.as), axe, knife, pick - добыча (Harvest.json: tool),
    /// dig - копает (TerrainDigger.as); пусто - не инструмент
    String tool;
    /// во сколько раз меньше ударов нужно добыче с этим инструментом
    float toolSpeed = 1.0f;
    /// сколько применений выдерживает инструмент (ItemKeys::WEAR), затем ломается; 0 - не ломается.
    /// Износ стопкой не делится: ломающимся предметам нужен maxStack 1
    uint durability = 0;
    /// копающий инструмент: кисть за один взмах, м, и секунд между взмахами
    float digRadius = 0.0f;
    float digStrength = 0.0f;
    float digInterval = 0.5f;
    /// копает грунт твёрдостью до digPower (Ground.json: hardness)
    uint digPower = 0;
    /// грунт для засыпки (TerrainDigger.as): сколько м³ насыпает одна штука; 0 - не засыпается
    float fillVolume = 0.0f;

    /// Горение, секунды игрового времени. Поставленный предмет горит burnTime, топливо продлевает до maxBurnTime;
    /// погасший работает (греет) снова только после топлива, а с burnsAway исчезает. Горящий не подбирается.
    float burnTime = 0.0f;
    float maxBurnTime = 0.0f;
    bool burnsAway = false;
    /// предмет - топливо: на сколько секунд продлевает горение
    float fuel = 0.0f;
    /// температура его пламени в прогретой печи с открытой заслонкой (Blocks.as)
    float fuelHeat = 700.0f;
    /// держит влагу: за сколько секунд высыхает под крышей (Drying.as); 0 - всегда сухой
    float drying = 0.0f;
    /// сохнет и просто лёжа на земле
    bool isAirDried = false;
    /// предмет в руке сгорает за heldBurnTime секунд (одна штука из стопки)
    float heldBurnTime = 0.0f;
    /// горящим в руке разжигают печь
    bool isIgniter = false;
    /// камень, от которого откалывают куски (Knapping.as)
    bool isKnappable = false;
    /// глина, из которой лепят посуду (Pottery.as)
    bool isMoldable = false;
    /// Как предмет стоит в руке своего игрока относительно неё: сдвиг, м, и наклоны вокруг Y, X и Z, градусы; у чужих игроков - как в префабе
    FVector3 holdPosition;
    Quaternion holdRotation = Quaternion::Identity();
    /// Выброшенный лежит на боку: высота рукояти над землёй, м (0 - стоит, как в префабе), и где на рукояти середина предмета
    float lyingHeight = 0.0f;
    float lyingMiddle = 0.0f;
    /// объект префаба, который заменяет форма сколотой вещи (KnapForms.as), пусто - форма не видна
    String formObject;
    /// сосуд: как на нём видна вылепленная форма (PotteryForms.as)
    VesselDefinition vessel;

    bool IsEdible() const
    {
        return food > 0.0f || water > 0.0f;
    }

    bool IsBurnable() const
    {
        return burnTime > 0.0f;
    }

    float GetMaxBurnTime() const
    {
        return maxBurnTime > burnTime ? maxBurnTime : burnTime;
    }

    /// На сколько секунд топливо с влажностью moisture (0..1) продлевает горение и каким жаром горит
    float GetBurnTime(float moisture) const
    {
        return fuel * (1.0f - Drying::FUEL_LOSS * moisture);
    }

    float GetBurnHeat(float moisture) const
    {
        return fuelHeat * (1.0f - Drying::HEAT_LOSS * moisture);
    }
}

namespace Items
{
    const uint HOTBAR_SIZE = 9;
    const uint BACKPACK_SIZE = 18;
    const uint INVENTORY_SIZE = HOTBAR_SIZE + BACKPACK_SIZE;

    const ItemData NO_DATA;

    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    Vector<ItemDefinition> definitions;
    /// Items.json: categories; название - Content.json: category.<id>
    Vector<String> categories;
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

    /// Массив из трёх чисел
    FVector3 ReadVector(JsonValueView@ list)
    {
        if (list is null || !list.IsValid() || list.GetCount() != 3)
            return FVector3(0.0f, 0.0f, 0.0f);
        return FVector3(float(list.At(0).GetNumber()), float(list.At(1).GetNumber()), float(list.At(2).GetNumber()));
    }

    void Load()
    {
        isLoaded = true;
        definitions.clear();
        categories.clear();

        JsonValue json;
        if (!json.LoadLayeredResource("Voidworks/Items/Items.json"))
            return;

        JsonValueView@ names = json.View().Get("categories");
        for (uint i = 0; names !is null && i < names.GetCount(); ++i)
            categories.pushBack(String(names.At(i).Get("id").GetString()));

        JsonValueView@ list = json.View().Get("items");
        if (list is null || !list.IsValid())
            return;

        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ entry = list.At(i);

            ItemDefinition definition;
            definition.id = String(entry.Get("id").GetString());
            const int64 maxStack = entry.Has("maxStack") ? entry.Get("maxStack").GetInt() : 1;
            definition.maxStack = maxStack < 1 ? 1 : uint(maxStack);
            definition.category = FindCategory(entry.Has("category") ? String(entry.Get("category").GetString()) : "");
            if (entry.Has("icon"))
                definition.icon = String(entry.Get("icon").GetString());
            definition.isUnidentified = entry.Has("unidentified") && entry.Get("unidentified").GetBool();
            if (entry.Has("prefab"))
                definition.prefab = String(entry.Get("prefab").GetString());
            if (entry.Has("droppedPrefab"))
                definition.droppedPrefab = String(entry.Get("droppedPrefab").GetString());
            if (entry.Has("effect"))
                definition.effect = String(entry.Get("effect").GetString());
            if (entry.Has("litPrefab"))
                definition.litPrefab = String(entry.Get("litPrefab").GetString());

            definition.food = GetFloat(entry, "food", 0.0f);
            definition.water = GetFloat(entry, "water", 0.0f);
            if (entry.Has("emptyItem"))
                definition.emptyItem = String(entry.Get("emptyItem").GetString());
            if (entry.Has("filledItem"))
                definition.filledItem = String(entry.Get("filledItem").GetString());
            definition.sicknessChance = GetFloat(entry, "sicknessChance", 0.0f);
            definition.sicknessTime = GetFloat(entry, "sicknessTime", 0.0f);
            definition.warmth = GetFloat(entry, "warmth", 0.0f);
            if (entry.Has("foodKind"))
                definition.foodKind = String(entry.Get("foodKind").GetString());
            definition.cooked = GetFloat(entry, "cooked", 0.0f);
            definition.cookedSicknessChance = GetFloat(entry, "cookedSicknessChance", 0.0f);
            definition.cookware = uint(GetFloat(entry, "cookware", 0.0f));
            if (entry.Has("cookingItem"))
                definition.cookingItem = String(entry.Get("cookingItem").GetString());
            if (entry.Has("cookwareItem"))
                definition.cookwareItem = String(entry.Get("cookwareItem").GetString());
            definition.servings = uint(GetFloat(entry, "servings", 0.0f));
            definition.sips = uint(GetFloat(entry, "sips", 0.0f));
            definition.storage = uint(GetFloat(entry, "storage", 0.0f));
            definition.isBowl = entry.Has("bowl") && entry.Get("bowl").GetBool();
            if (entry.Has("bowlItem"))
                definition.bowlItem = String(entry.Get("bowlItem").GetString());
            if (entry.Has("boiledItem"))
                definition.boiledItem = String(entry.Get("boiledItem").GetString());
            definition.boilFuel = GetFloat(entry, "boilFuel", 0.0f);
            definition.isPlaceable = entry.Has("placeable") && entry.Get("placeable").GetBool();
            definition.isFixed = entry.Has("fixed") && entry.Get("fixed").GetBool();
            definition.isReadable = entry.Has("readable") && entry.Get("readable").GetBool();
            definition.footprint = GetFloat(entry, "footprint", 0.0f);
            definition.droppedScale = GetFloat(entry, "droppedScale", 1.0f);
            definition.pickRadius = GetFloat(entry, "pickRadius", 0.0f);
            definition.pickHeight = GetFloat(entry, "pickHeight", 0.0f);
            definition.heat = GetFloat(entry, "heat", 0.0f);
            definition.heatRadius = GetFloat(entry, "heatRadius", 0.0f);
            definition.restBonus = GetFloat(entry, "restBonus", 1.0f);
            definition.restRadius = GetFloat(entry, "restRadius", 0.0f);
            definition.isHoldable = entry.Has("holdable") && entry.Get("holdable").GetBool();
            definition.heldHeat = GetFloat(entry, "heldHeat", 0.0f);
            if (entry.Has("tool"))
                definition.tool = String(entry.Get("tool").GetString());
            definition.toolSpeed = Math::Max(GetFloat(entry, "toolSpeed", 1.0f), 0.01f);
            const int64 durability = entry.Has("durability") ? entry.Get("durability").GetInt() : 0;
            definition.durability = durability < 0 ? 0 : uint(durability);
            definition.digRadius = GetFloat(entry, "digRadius", 0.0f);
            definition.digStrength = GetFloat(entry, "digStrength", 0.0f);
            definition.digInterval = GetFloat(entry, "digInterval", definition.digInterval);
            const int64 digPower = entry.Has("digPower") ? entry.Get("digPower").GetInt() : 0;
            definition.digPower = digPower < 0 ? 0 : uint(digPower);
            definition.fillVolume = GetFloat(entry, "fillVolume", 0.0f);
            definition.burnTime = GetFloat(entry, "burnTime", 0.0f);
            definition.maxBurnTime = GetFloat(entry, "maxBurnTime", 0.0f);
            definition.burnsAway = entry.Has("burnsAway") && entry.Get("burnsAway").GetBool();
            definition.fuel = GetFloat(entry, "fuel", 0.0f);
            definition.fuelHeat = GetFloat(entry, "fuelHeat", definition.fuelHeat);
            definition.drying = GetFloat(entry, "drying", 0.0f);
            definition.isAirDried = entry.Has("airDried") && entry.Get("airDried").GetBool();
            definition.heldBurnTime = GetFloat(entry, "heldBurnTime", 0.0f);
            definition.isIgniter = entry.Has("igniter") && entry.Get("igniter").GetBool();
            definition.isKnappable = entry.Has("knappable") && entry.Get("knappable").GetBool();
            definition.isMoldable = entry.Has("moldable") && entry.Get("moldable").GetBool();
            definition.lyingHeight = GetFloat(entry, "lyingHeight", 0.0f);
            definition.lyingMiddle = GetFloat(entry, "lyingMiddle", 0.0f);
            if (entry.Has("hold")) {
                definition.holdPosition = ReadVector(entry.Get("hold").Get("position"));
                const FVector3 turn = ReadVector(entry.Get("hold").Get("turn"));
                definition.holdRotation = Quaternion::AngleAxis(turn.z, FVector3(0.0f, 0.0f, 1.0f))
                    * Quaternion::AngleAxis(turn.y, FVector3(1.0f, 0.0f, 0.0f)) * Quaternion::AngleAxis(turn.x, FVector3(0.0f, 1.0f, 0.0f));
            }
            if (entry.Has("form"))
                definition.formObject = String(entry.Get("form").GetString());
            if (entry.Has("vessel")) {
                JsonValueView@ vessel = entry.Get("vessel");
                definition.vessel.wall = String(vessel.Get("wall").GetString());
                definition.vessel.material = String(vessel.Get("material").GetString());
                if (vessel.Has("fill"))
                    definition.vessel.fill = String(vessel.Get("fill").GetString());
                definition.vessel.capacity = GetFloat(vessel, "capacity", definition.vessel.capacity);
                definition.vessel.fillHeight = GetFloat(vessel, "fillHeight", definition.vessel.fillHeight);
                definition.vessel.fillRadius = GetFloat(vessel, "fillRadius", definition.vessel.fillRadius);
            }

            if (!definition.id.empty())
                definitions.pushBack(definition);
        }
    }

    /// Неизвестный раздел - последний
    uint FindCategory(const String&in id)
    {
        for (uint i = 0; i < categories.size(); ++i) {
            if (categories[i] == id)
                return i;
        }
        return categories.size() == 0 ? 0 : categories.size() - 1;
    }

    /// Описания в порядке Items.json: индексы те же, что у Find
    uint GetCount()
    {
        if (!isLoaded)
            Load();
        return definitions.size();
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

    /// Тексты предмета - Localization/<язык>/Content.json: item.<id> и его формы (item.<id>.acc и другие), у неопознанного
    /// игроком - unknown.<id>
    String GetNameId(const String&in id)
    {
        return (Knowledge::IsIdentified(Get(id)) ? "item." : "unknown.") + id;
    }

    /// Название для узкой ячейки: item.<id>.short, а без него обычное
    String GetShortNameId(const String&in id)
    {
        const String form = GetNameId(id) + ".short";
        return Localization::Has(form) ? form : GetNameId(id);
    }

    /// Предмет как значение подстановки: нужную форму выбирает перевод, "{item.acc}"
    String GetNameLink(const String&in id)
    {
        return "@" + GetNameId(id);
    }

    /// Подпись предмета с надписью note (WorldItem::note): item.<id>.note с подстановкой {note}, без неё - название
    String DescribeNote(const String&in id, const String&in note)
    {
        const String form = GetNameId(id) + ".note";
        return !note.empty() && Localization::Has(form) ? Localization::Get(form, "note", note) : Localization::Get(GetNameId(id));
    }

    /// "4 камня", "Факел x2"
    String DescribeCount(const String&in id, uint count)
    {
        const String form = GetNameId(id) + ".count";
        if (Localization::Has(form))
            return Localization::Get(form, "count", "" + count);
        return Localization::Get("hud.stack", "item", GetNameLink(id), "count", "" + count, "state", "other");
    }

    String FormatPercent(float value)
    {
        return "" + int(value * 100.0f + 0.5f);
    }

    String FormatNumber(float value)
    {
        return String::FromFloat(value, Math::Abs(value - float(int(value))) < 0.05f ? 0 : 1);
    }

    /// Насколько удачна сколотая вещь: 0 - обычная, 1 - хорошая, 2 - отличная. Острота и крепость спорят друг с другом
    /// (KnapShapes::GetQuality), отличная вещь сочетает обе
    int GetGrade(const ItemData&in data)
    {
        if (data.Has(ItemKeys::EVENNESS))
            return PotteryQuality::GetGrade(int(data.GetInteger(ItemKeys::EVENNESS)));

        const float sharpness = (float(data.GetInteger(ItemKeys::SHARPNESS, 100)) - 75.0f) / 55.0f;
        const float toughness = (float(data.GetInteger(ItemKeys::TOUGHNESS, 100)) - 60.0f) / 80.0f;
        const float score = (sharpness + toughness) * 0.5f;
        return score >= 0.86f ? 2 : (score >= 0.68f ? 1 : 0);
    }

    /// Скорость инструмента с его остротой
    float GetToolSpeed(const ItemDefinition@ definition, const ItemData&in data)
    {
        return definition.toolSpeed * float(data.GetInteger(ItemKeys::SHARPNESS, 100)) / 100.0f;
    }

    /// Сколько применений выдержит этот экземпляр, 0 - не ломается
    uint GetDurability(const ItemDefinition@ definition, const ItemData&in data)
    {
        if (definition.durability == 0)
            return 0;

        const uint result = uint(float(definition.durability) * float(data.GetInteger(ItemKeys::TOUGHNESS, 100)) / 100.0f + 0.5f);
        return result < 1 ? 1 : result;
    }

    /// Свойства предмета для игрока, по одному на строку: чем работает, сколько прочности, чем полезен
    Vector<String> DescribeProperties(const String&in id, const ItemData&in data)
    {
        Vector<String> lines;
        ItemDefinition@ definition = Get(id);
        if (definition is null)
            return lines;

        if (!Knowledge::IsIdentified(definition)) {
            lines.pushBack(Localization::Get("item_info.unidentified"));
            return lines;
        }

        const int grade = GetGrade(data);
        if (grade > 0)
            lines.pushBack(Localization::Get("item_info.grade", "grade", "" + grade));
        if (!definition.tool.empty())
            lines.pushBack(Localization::Get("item_info.tool", "tool", GetToolNameLink(definition.tool)));
        if (definition.durability > 0) {
            const int64 total = int64(GetDurability(definition, data));
            const int64 left = total - data.GetInteger(ItemKeys::WEAR);
            lines.pushBack(Localization::Get("item_info.durability", "left", "" + (left < 0 ? 0 : left), "total", "" + total));
        }
        if (data.Has(ItemKeys::SHARPNESS))
            lines.pushBack(Localization::Get("item_info.sharpness", "value", "" + data.GetInteger(ItemKeys::SHARPNESS)));
        if (definition.durability == 0 && data.Has(ItemKeys::TOUGHNESS))
            lines.pushBack(Localization::Get("item_info.toughness", "value", "" + data.GetInteger(ItemKeys::TOUGHNESS)));
        if (data.Has(ItemKeys::EVENNESS))
            lines.pushBack(Localization::Get("item_info.vessel", "capacity", String::FromFloat(float(data.GetInteger(ItemKeys::CAPACITY)) / 1000.0f, 1),
                "evenness", "" + data.GetInteger(ItemKeys::EVENNESS)));
        if (definition.isAirDried && PotteryQuality::IsFragile(data))
            lines.pushBack(Localization::Get("item_info.fragile"));
        const String content = Cooking::DescribeContent(data);
        if (!content.empty())
            lines.pushBack(content);
        const ItemConsumed serving = Cooking::GetServing(id, data);
        if (serving.food > 0.0f)
            lines.pushBack(Localization::Get("item_info.food", "value", FormatPercent(serving.food)));
        if (serving.water > 0.0f && !Cooking::IsRaw(id))
            lines.pushBack(Localization::Get("item_info.water", "value", FormatPercent(serving.water)));
        if (serving.warmth > 0.0f)
            lines.pushBack(Localization::Get("item_info.warmth", "value", FormatPercent(serving.warmth)));
        if (Vessels::IsWater(definition)) {
            if (Vessels::GetFullSips(definition, data) > 1)
                lines.pushBack(Localization::Get("item_info.sips", "count", "" + Vessels::GetSips(definition, data), "total", "" + Vessels::GetFullSips(definition, data)));
            lines.pushBack(Localization::Get("item_info.pours"));
        }
        else if (definition.servings > 0)
            lines.pushBack(Localization::Get("item_info.servings", "count", "" + data.GetInteger(ItemKeys::SERVINGS, int64(Cooking::GetServingsCount(definition, data)))));
        if (!definition.bowlItem.empty())
            lines.pushBack(Localization::Get("item_info.ladle"));
        if (definition.isBowl)
            lines.pushBack(Localization::Get("item_info.bowl"));
        if (definition.storage > 0)
            lines.pushBack(Localization::Get("item_info.storage", "count", "" + Vessels::GetStorageSize(definition, data)));
        if (definition.cooked > 0.0f)
            lines.pushBack(Localization::Get("item_info.cooked", "value", FormatPercent(definition.cooked)));
        if (definition.cookware > 0)
            lines.pushBack(Localization::Get(Cooking::IsRaw(id) ? "item_info.cook" : "item_info.cookware"));
        if (definition.cookedSicknessChance > 0.0f)
            lines.pushBack(Localization::Get("item_info.poisonous"));
        else if (definition.sicknessChance > 0.0f)
            lines.pushBack(Localization::Get(definition.foodKind.empty() ? "item_info.sickness" : "item_info.sickness_food"));
        if (!definition.filledItem.empty())
            lines.pushBack(Localization::Get("item_info.fillable"));
        if (definition.isPlaceable && definition.heat > 0.0f)
            lines.pushBack(Localization::Get("item_info.heat", "value", FormatNumber(definition.heat)));
        if (definition.isPlaceable && definition.restBonus > 1.0f)
            lines.pushBack(Localization::Get("item_info.rest", "value", FormatNumber(definition.restBonus)));
        if (definition.burnTime > 0.0f)
            lines.pushBack(Localization::Get("item_info.burn_time", "value", FormatNumber(definition.burnTime / 60.0f)));
        const float moisture = Drying::GetMoisture(data);
        if (moisture > 0.0f)
            lines.pushBack(Localization::Get(definition.isAirDried ? "item_info.moisture_air" : "item_info.moisture", "value", FormatPercent(moisture)));
        const float temperature = Heat::Get(data);
        if (temperature > Furnaces::AMBIENT + 20.0f)
            lines.pushBack(Localization::Get("item_info.temperature", "value", "" + int(temperature)));
        if (definition.fuel > 0.0f)
            lines.pushBack(Localization::Get("item_info.fuel", "value", FormatNumber(definition.GetBurnTime(moisture) / 60.0f), "heat",
                FormatNumber(definition.GetBurnHeat(moisture))));
        if (definition.fillVolume > 0.0f)
            lines.pushBack(Localization::Get("item_info.fill"));
        return lines;
    }

    /// Название вида инструмента (Items.json: tool) как значение подстановки - Localization/<язык>/Content.json: tool.<вид>
    String GetToolNameLink(const String&in tool)
    {
        return "@tool." + tool;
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
        return GetAt(Find(id));
    }

    /// Описание по индексу из Find: без перебора и сравнения строк. null - индекс -1 или устарел
    ItemDefinition@ GetAt(int index)
    {
        if (!isLoaded)
            Load();

        if (index < 0 || uint(index) >= definitions.size())
            return null;
        return definitions[uint(index)];
    }

    /// Вид предмета в дереве parent: поставленного (isPlaced) - prefab, выброшенного - droppedPrefab или prefab.
    /// У горящего (isLit) - еще effect и litPrefab дочерними объектами. null - у предмета нет вида
    GameObject@ Instantiate(Scene@ scene, const String&in id, GameObject@ parent, bool isPlaced, bool isLit)
    {
        ItemDefinition@ definition = Get(id);
        if (scene is null || definition is null)
            return null;

        const String prefab = !isPlaced && !definition.droppedPrefab.empty() ? definition.droppedPrefab : definition.prefab;
        GameObject@ object = InstanceChild(scene, prefab, parent, "");
        if (object is null || !isLit)
            return object;

        /// слой корня экземпляра не берется из префаба, а прозрачные частицы видны только на этом слое
        InstanceChild(scene, definition.effect, object, "Particles");
        InstanceChild(scene, definition.litPrefab, object, "");
        return object;
    }

    /// Экземпляр prefab в начале координат parent; layer пусто - слой по умолчанию
    GameObject@ InstanceChild(Scene@ scene, const String&in prefab, GameObject@ parent, const String&in layer)
    {
        if (prefab.empty())
            return null;

        GameObject@ object = cast<GameObject>(scene.InstanceFromFile(Path(prefab)));
        if (object is null)
            return null;

        if (!layer.empty())
            object.SetLayer(layer);

        if (!object.MoveToTree(parent)) {
            object.Destroy();
            return null;
        }

        Transform@ transform = object.GetTransform();
        transform.SetTranslation(FVector3::Zero());
        transform.SetQuaternion(Quaternion::Identity());
        return object;
    }

    /// Касательная к поверхности с нормалью up, от которой отсчитывается WorldItem::yaw
    FVector3 GetSurfaceTangent(const FVector3&in up)
    {
        const FVector3 helper = Math::Abs(up.y) < 0.9f ? FVector3(0.0f, 1.0f, 0.0f) : FVector3(1.0f, 0.0f, 0.0f);
        return (helper - up * helper.Dot(up)).Normalized();
    }

    /// Ось Y - по нормали, поворот вокруг нее на yaw градусов
    Quaternion GetSurfaceRotation(const FVector3&in normal, float yaw)
    {
        FVector3 up = normal.Normalized();
        if (up.Length() < 0.5f)
            up = FVector3(0.0f, 1.0f, 0.0f);

        const FVector3 tangent = GetSurfaceTangent(up);
        const float angle = yaw * 0.0174532925f;
        const FVector3 forward = tangent * Math::Cos(angle) + up.Cross(tangent) * Math::Sin(angle);
        return Quaternion::FromBasis(up.Cross(forward), up, forward);
    }

    /// Обратное к GetSurfaceRotation: yaw предмета, ось Z которого смотрит вдоль forward. up - единичный
    float GetSurfaceYaw(const FVector3&in up, const FVector3&in forward)
    {
        const FVector3 tangent = GetSurfaceTangent(up);
        return Math::Atan2(forward.Dot(up.Cross(tangent)), forward.Dot(tangent)) * 57.2957795f;
    }

    /// Горит: поставлен, горючий и топливо не кончилось
    bool IsBurning(const WorldItem&in item, double now)
    {
        return item.isPlaced && now < item.burnUntil;
    }

    /// Поставленный предмет действует (греет, ускоряет сон): негорючий - всегда, горючий - пока горит
    bool IsWorking(const WorldItem&in item, double now)
    {
        if (!item.isPlaced)
            return false;

        ItemDefinition@ definition = Get(item.item);
        return definition !is null && (!definition.IsBurnable() || now < item.burnUntil);
    }

    /// Сгорел и исчез (burnsAway): сервер убирает его при следующем сообщении, игроки уже не видят
    bool IsBurnedAway(const WorldItem&in item, double now)
    {
        if (!item.isPlaced || now < item.burnUntil)
            return false;

        ItemDefinition@ definition = Get(item.item);
        return definition !is null && definition.IsBurnable() && definition.burnsAway;
    }

    /// Доля оставшегося топлива поставленного горючего предмета, 0..1
    float GetFuelLevel(const WorldItem&in item, double now)
    {
        return GetFuelLevel(item, Get(item.item), now);
    }

    /// definition - описание item
    float GetFuelLevel(const WorldItem&in item, const ItemDefinition@ definition, double now)
    {
        if (definition is null || !definition.IsBurnable() || now >= item.burnUntil)
            return 0.0f;

        const float level = float(item.burnUntil - now) / definition.GetMaxBurnTime();
        return level > 1.0f ? 1.0f : level;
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

/// Ключи ItemData
namespace ItemKeys
{
    /// сколько применений инструмента уже потрачено (Items.json: durability)
    const String WEAR = "wear";
    /// скорость и прочность сколотой вещи, % от описания (KnapShapes.as); нет свойства - 100
    const String SHARPNESS = "sharpness";
    const String TOUGHNESS = "toughness";
    /// форма сколотой (KnapForms.as) или вылепленной (PotteryForms.as) вещи
    const String FORM = "form";
    /// вылепленный сосуд: ровность, % (PotteryQuality), и сколько входит, мл
    const String EVENNESS = "evenness";
    const String CAPACITY = "capacity";
    /// влажность, 0..Drying::FULL
    const String MOISTURE = "moisture";
    /// когда остынет, игровое время в миллисекундах (Heat.as)
    const String HEAT = "heat";
    /// куски еды в горшке через пробел и сколько порций осталось (Cooking.as)
    const String CONTENT = "content";
    const String SERVINGS = "servings";
    /// на сколько порций поделена еда CONTENT, если блюдо зачерпнули из котелка (Vessels::Ladle)
    const String SHARE = "share";

    /// Не мешает складывать стопки: у общей - среднее по числу штук
    bool IsAveraged(const String&in key)
    {
        return key == MOISTURE || key == HEAT;
    }

    /// Принадлежит самой вещи, а не её содержимому и состоянию
    bool IsOwn(const String&in key)
    {
        return key == FORM || key == EVENNESS || key == CAPACITY;
    }
}

class ItemProperty
{
    String key;
    int64 integer = 0;
    String text;
}

/// Метаданные экземпляра предмета: свойства по ключам (ItemKeys), у описания предмета их нет.
/// Хранятся и передаются по сети вместе со стопкой; складываются стопки, у которых равны все свойства, кроме усредняемых
/// (ItemKeys::IsAveraged)
class ItemData
{
    Vector<ItemProperty> properties;

    bool IsEmpty() const
    {
        return properties.size() == 0;
    }

    void Clear()
    {
        properties.clear();
    }

    bool Has(const String&in key) const
    {
        return Find(key) >= 0;
    }

    int64 GetInteger(const String&in key, int64 fallback = 0) const
    {
        const int index = Find(key);
        return index < 0 ? fallback : properties[uint(index)].integer;
    }

    void SetInteger(const String&in key, int64 value)
    {
        properties[Ensure(key)].integer = value;
    }

    /// пусто - нет свойства
    String GetText(const String&in key) const
    {
        const int index = Find(key);
        return index < 0 ? "" : properties[uint(index)].text;
    }

    void SetText(const String&in key, const String&in value)
    {
        properties[Ensure(key)].text = value;
    }

    void Remove(const String&in key)
    {
        const int index = Find(key);
        if (index >= 0)
            properties.erase(uint(index));
    }

    /// Предмет стал другим, но вещь та же (сосуд обожгли, наполнили, опустошили): остаются её собственные свойства.
    /// isSameWater - вода в нём та же: вскипела
    void KeepOwn(bool isSameWater = false)
    {
        for (uint i = properties.size(); i > 0; --i) {
            if (!ItemKeys::IsOwn(properties[i - 1].key) && !(isSameWater && properties[i - 1].key == ItemKeys::SERVINGS))
                properties.erase(i - 1);
        }
    }

    /// Стопки можно сложить: сырое с сухим не смешивается. Порядок свойств не важен
    bool CanMerge(const ItemData&in other) const
    {
        return Drying::IsWet(this) == Drying::IsWet(other) && HasAll(other) && other.HasAll(this);
    }

    /// Все неусредняемые свойства other есть и здесь
    bool HasAll(const ItemData&in other) const
    {
        for (uint i = 0; i < other.properties.size(); ++i) {
            if (ItemKeys::IsAveraged(other.properties[i].key))
                continue;

            const int index = Find(other.properties[i].key);
            if (index < 0 || properties[uint(index)].integer != other.properties[i].integer
                || !(properties[uint(index)].text == other.properties[i].text))
                return false;
        }
        return true;
    }

    /// К стопке из count штук добавлено added штук с метаданными other
    void Merge(uint count, const ItemData&in other, uint added)
    {
        if (count == 0) {
            properties = other.properties;
            return;
        }

        for (uint i = properties.size(); i > 0; --i) {
            const String key = properties[i - 1].key;
            if (ItemKeys::IsAveraged(key) && !other.Has(key))
                Average(key, count, 0, added);
        }
        for (uint i = 0; i < other.properties.size(); ++i) {
            if (ItemKeys::IsAveraged(other.properties[i].key))
                Average(other.properties[i].key, count, other.properties[i].integer, added);
        }
    }

    private void Average(const String&in key, uint count, int64 value, uint added)
    {
        /// остывшее остыло сейчас, а не в начале мира
        const int64 least = key == ItemKeys::HEAT ? int64(GameClock::Instance().GetTime() * 1000.0) : 0;
        int64 own = GetInteger(key);
        own = own > least ? own : least;
        value = value > least ? value : least;

        const int64 result = (own * int64(count) + value * int64(added)) / int64(count + added);
        if (result > least)
            SetInteger(key, result);
        else
            Remove(key);
    }

    /// -1 - нет свойства
    int Find(const String&in key) const
    {
        for (uint i = 0; i < properties.size(); ++i) {
            if (properties[i].key == key)
                return int(i);
        }
        return -1;
    }

    private uint Ensure(const String&in key)
    {
        const int index = Find(key);
        if (index >= 0)
            return uint(index);

        ItemProperty property;
        property.key = key;
        properties.pushBack(property);
        return properties.size() - 1;
    }
}

class ItemStack
{
    /// id описания, пусто - ячейка пуста
    String item;
    uint count = 0;
    ItemData data;

    bool IsEmpty() const
    {
        return count == 0;
    }

    void Clear()
    {
        item = "";
        count = 0;
        data.Clear();
    }
}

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

    /// Один предмет ячейки slot становится item: в той же ячейке, если она опустела, иначе - куда поместится.
    /// Все или ничего: без места инвентарь не меняется. isSameWater - как в ItemData::KeepOwn
    bool ReplaceOne(uint slot, const String&in item, bool isSameWater = false)
    {
        if (!IsValidSlot(slot) || slots[slot].IsEmpty())
            return false;

        const Vector<ItemStack> before = slots;
        Take(slot, 1);

        if (slots[slot].IsEmpty()) {
            slots[slot].item = item;
            slots[slot].count = 1;
            slots[slot].data = before[slot].data;
            slots[slot].data.KeepOwn(isSameWater);
            return true;
        }

        if (Add(item, 1) > 0) {
            slots = before;
            return false;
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

    /// Ячейки от first и дальше: начатые стопки складываются, порядок - разделы и описания Items.json, затем износ.
    /// Результат зависит только от содержимого: игрок и сервер сортируют каждый у себя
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
        if (index == otherIndex)
            return stack.data.GetInteger(ItemKeys::WEAR) < other.data.GetInteger(ItemKeys::WEAR);

        const ItemDefinition@ definition = Items::GetAt(index);
        const ItemDefinition@ otherDefinition = Items::GetAt(otherIndex);
        if (definition is null || otherDefinition is null)
            return definition !is null;
        return definition.category == otherDefinition.category ? index < otherIndex : definition.category < otherDefinition.category;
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
    /// поставлен использованием (постройка), а не выброшен
    bool isPlaced = false;
    /// игровое время (GameClock), когда погаснет; у негорючих 0
    double burnUntil = 0.0;
    /// надпись на предмете, пусто - нет
    String note;
    /// ItemStack::data выброшенной стопки
    ItemData data;
    /// вещи в поставленном хранилище (Vessels.as)
    Inventory content;
}
