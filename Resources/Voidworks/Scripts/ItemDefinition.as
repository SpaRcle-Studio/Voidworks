/// Описание предмета: запись Voidworks/Items/Items.json. То, чем экземпляры отличаются друг от друга (износ, влажность,
/// содержимое посуды), - не новый предмет, а метаданные стопки (ItemData).

/// Посуда (Vessels.as): что в неё входит и как видно содержимое (Contents.as) и вылепленная форма (PotteryForms.as)
class VesselDefinition
{
    /// сколько входит в сосуд объёма capacity, мл: глотков воды, кусков сырой еды, порций блюда; 0 - этого в нём не бывает
    uint sips = 0;
    uint pieces = 0;
    uint servings = 0;
    float capacity = 4500.0f;
    /// воду выпивают всю сразу (wholeDrink): сколько она даёт и вероятность заболеть от сырой; 0 - пьют по глотку
    float wholeWater = 0.0f;
    float wholeSicknessChance = 0.0f;

    /// вылепленная форма: объект префаба, вместо которого встаёт стенка, и её материал; пусто - формы нет
    String wall;
    String material;

    /// поверхность содержимого в префабе: высота и радиус, м; 0 - снаружи его не видно
    float fillHeight = 0.0f;
    float fillRadius = 0.0f;
    /// на иконке: часть сосуда перед содержимым и место содержимого - середина и ширина, доли иконки (Tools/build_item_icons.py)
    String iconFront;
    FVector3 iconFill;

    void Load(JsonValueView@ entry)
    {
        sips = Json::GetUint(entry, "sips");
        pieces = Json::GetUint(entry, "pieces");
        servings = Json::GetUint(entry, "servings");
        capacity = Json::GetFloat(entry, "capacity", capacity);
        if (entry.Has("wholeDrink")) {
            wholeWater = Json::GetFloat(entry.Get("wholeDrink"), "water");
            wholeSicknessChance = Json::GetFloat(entry.Get("wholeDrink"), "sicknessChance");
        }
        wall = Json::GetText(entry, "wall");
        material = Json::GetText(entry, "material");
        if (entry.Has("fill")) {
            fillHeight = Json::GetFloat(entry.Get("fill"), "height");
            fillRadius = Json::GetFloat(entry.Get("fill"), "radius");
        }
        if (entry.Has("icon")) {
            iconFront = Json::GetText(entry.Get("icon"), "front");
            iconFill = Json::GetVector(entry.Get("icon"), "fill");
        }
    }
}

class ItemDefinition
{
    String id;
    uint maxStack = 1;
    /// раздел списка изготовления и порядок при сортировке рюкзака: номер в Items::categories
    uint category = 0;
    /// нижний слой картинки в ячейке (ItemIcon.as, Tools/build_item_icons.py); пусто - вместо картинки название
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

    /// съедобный: сколько сытости и воды (доли шкалы) дает один предмет. Что дают еда и вода в посуде - Contents.json
    float food = 0.0f;
    float water = 0.0f;
    /// вероятность заболеть, съев предмет
    float sicknessChance = 0.0f;
    /// сколько секунд длится болезнь от него; 0 - как обычно (PlayerVitals::sicknessDuration)
    float sicknessTime = 0.0f;
    /// доля тепла, которую возвращает съеденное
    float warmth = 0.0f;
    /// Варка (Cooking.as). Кусок еды: вид, сытость сваренного и вероятность заболеть от сваренного; вид пуст - не варится
    String foodKind;
    float cooked = 0.0f;
    float cookedSicknessChance = 0.0f;

    VesselDefinition vessel;
    /// поставленный хранит вещи (Vessels.as): сколько ячеек; 0 - не хранит
    uint storage = 0;

    /// поставленный огонь кипятит и варит: сколько секунд горения уходит на один раз; 0 - не кипятит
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
    /// камень, от которого откалывают куски (Knapping.as), и камень, которым бьют
    bool isKnappable = false;
    bool isKnapper = false;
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

    void Load(JsonValueView@ entry)
    {
        id = Json::GetText(entry, "id");
        maxStack = Json::GetUint(entry, "maxStack", 1);
        maxStack = maxStack < 1 ? 1 : maxStack;
        icon = Json::GetText(entry, "icon");
        isUnidentified = Json::GetBool(entry, "unidentified");
        prefab = Json::GetText(entry, "prefab");
        droppedPrefab = Json::GetText(entry, "droppedPrefab");
        effect = Json::GetText(entry, "effect");
        litPrefab = Json::GetText(entry, "litPrefab");

        food = Json::GetFloat(entry, "food");
        water = Json::GetFloat(entry, "water");
        sicknessChance = Json::GetFloat(entry, "sicknessChance");
        sicknessTime = Json::GetFloat(entry, "sicknessTime");
        warmth = Json::GetFloat(entry, "warmth");
        foodKind = Json::GetText(entry, "foodKind");
        cooked = Json::GetFloat(entry, "cooked");
        cookedSicknessChance = Json::GetFloat(entry, "cookedSicknessChance");
        if (entry.Has("vessel"))
            vessel.Load(entry.Get("vessel"));
        storage = Json::GetUint(entry, "storage");

        isPlaceable = Json::GetBool(entry, "placeable");
        isFixed = Json::GetBool(entry, "fixed");
        isReadable = Json::GetBool(entry, "readable");
        footprint = Json::GetFloat(entry, "footprint");
        droppedScale = Json::GetFloat(entry, "droppedScale", droppedScale);
        pickRadius = Json::GetFloat(entry, "pickRadius");
        pickHeight = Json::GetFloat(entry, "pickHeight");
        lyingHeight = Json::GetFloat(entry, "lyingHeight");
        lyingMiddle = Json::GetFloat(entry, "lyingMiddle");
        heat = Json::GetFloat(entry, "heat");
        heatRadius = Json::GetFloat(entry, "heatRadius");
        restBonus = Json::GetFloat(entry, "restBonus", restBonus);
        restRadius = Json::GetFloat(entry, "restRadius");

        isHoldable = Json::GetBool(entry, "holdable");
        heldHeat = Json::GetFloat(entry, "heldHeat");
        if (entry.Has("hold")) {
            holdPosition = Json::GetVector(entry.Get("hold"), "position");
            const FVector3 turn = Json::GetVector(entry.Get("hold"), "turn");
            holdRotation = Quaternion::AngleAxis(turn.z, FVector3(0.0f, 0.0f, 1.0f))
                * Quaternion::AngleAxis(turn.y, FVector3(1.0f, 0.0f, 0.0f)) * Quaternion::AngleAxis(turn.x, FVector3(0.0f, 1.0f, 0.0f));
        }

        tool = Json::GetText(entry, "tool");
        toolSpeed = Math::Max(Json::GetFloat(entry, "toolSpeed", toolSpeed), 0.01f);
        durability = Json::GetUint(entry, "durability");
        digRadius = Json::GetFloat(entry, "digRadius");
        digStrength = Json::GetFloat(entry, "digStrength");
        digInterval = Json::GetFloat(entry, "digInterval", digInterval);
        digPower = Json::GetUint(entry, "digPower");
        fillVolume = Json::GetFloat(entry, "fillVolume");
        isKnappable = Json::GetBool(entry, "knappable");
        isKnapper = Json::GetBool(entry, "knapper");
        isMoldable = Json::GetBool(entry, "moldable");
        formObject = Json::GetText(entry, "form");

        boilFuel = Json::GetFloat(entry, "boilFuel");
        burnTime = Json::GetFloat(entry, "burnTime");
        maxBurnTime = Json::GetFloat(entry, "maxBurnTime");
        burnsAway = Json::GetBool(entry, "burnsAway");
        fuel = Json::GetFloat(entry, "fuel");
        fuelHeat = Json::GetFloat(entry, "fuelHeat", fuelHeat);
        drying = Json::GetFloat(entry, "drying");
        isAirDried = Json::GetBool(entry, "airDried");
        heldBurnTime = Json::GetFloat(entry, "heldBurnTime");
        isIgniter = Json::GetBool(entry, "igniter");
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
