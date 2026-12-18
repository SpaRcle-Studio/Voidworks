/// Предметы: описания (ItemDefinition.as) из Voidworks/Items/Items.json всех модов, названия, вид в мире и предметы, лежащие
/// в мире. Описания одинаковы у всех процессов, по сети предмет передается своим id.
/// Предмет, описания которого нет (убран из игры, мод отключён), не теряется: он хранит id и метаданные, выглядит как
/// missing и ничего не умеет, а с возвращением описания снова работает.

namespace Items
{
    const uint HOTBAR_SIZE = 9;
    const uint BACKPACK_SIZE = 18;
    const uint INVENTORY_SIZE = HOTBAR_SIZE + BACKPACK_SIZE;

    /// индексы Find, которым не соответствует описание
    const int NONE = -1;
    const int MISSING = -2;

    const ItemData NO_DATA;

    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    Vector<ItemDefinition> definitions;
    /// Items.json: categories; название - Content.json: category.<id>
    Vector<String> categories;
    /// описание неизвестного предмета
    ItemDefinition missing;
    bool isLoaded = false;

    uint Min(uint a, uint b)
    {
        return a < b ? a : b;
    }

    void Load()
    {
        isLoaded = true;
        definitions.clear();
        categories.clear();

        missing.id = "missing";
        missing.icon = "Voidworks/Textures/UI/States/missing.png";
        missing.prefab = "Voidworks/Prefabs/Items/Missing.prefab";
        missing.maxStack = 64;

        JsonValue json;
        if (!json.LoadLayeredResource("Voidworks/Items/Items.json"))
            return;

        JsonValueView@ names = json.View().Get("categories");
        for (uint i = 0; names !is null && i < names.GetCount(); ++i)
            categories.pushBack(Json::GetText(names.At(i), "id"));
        missing.category = categories.size();

        JsonValueView@ list = json.View().Get("items");
        if (list is null || !list.IsValid())
            return;

        for (uint i = 0; i < list.GetCount(); ++i) {
            ItemDefinition definition;
            definition.Load(list.At(i));
            definition.category = FindCategory(Json::GetText(list.At(i), "category"));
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

    /// NONE - id пуст, MISSING - такого предмета нет
    int Find(const String&in id)
    {
        if (!isLoaded)
            Load();
        if (id.empty())
            return NONE;

        for (uint i = 0; i < definitions.size(); ++i) {
            if (definitions[i].id == id)
                return int(i);
        }

        return MISSING;
    }

    bool Exists(const String&in id)
    {
        return Find(id) >= 0;
    }

    /// null - id пуст; у несуществующего предмета - missing
    ItemDefinition@ Get(const String&in id)
    {
        return GetAt(Find(id));
    }

    /// Описание по индексу из Find: без перебора и сравнения строк. null - NONE или индекс устарел
    ItemDefinition@ GetAt(int index)
    {
        if (!isLoaded)
            Load();

        if (index == MISSING)
            return missing;
        if (index < 0 || uint(index) >= definitions.size())
            return null;
        return definitions[uint(index)];
    }

    /// 0 - id пуст
    uint GetMaxStack(const String&in id)
    {
        const ItemDefinition@ definition = Get(id);
        return definition is null ? 0 : definition.maxStack;
    }

    String GetIds()
    {
        String result;
        for (uint i = 0; i < GetCount(); ++i)
            result += (i > 0 ? ", " : "") + definitions[i].id;
        return result;
    }

    /// ------------------------------------------ названия ------------------------------------------

    /// Тексты предмета - Localization/<язык>/Content.json: item.<id> и его формы (item.<id>.acc и другие), у неопознанного
    /// игроком - unknown.<id>
    String GetNameId(const String&in id)
    {
        const int index = Find(id);
        if (index == MISSING)
            return "item.missing";
        return (Knowledge::IsIdentified(GetAt(index)) ? "item." : "unknown.") + id;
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

    /// Предмет вместе с тем, что в нём: "Котелок каши" (Game.json: vessel.filled)
    String GetNameLink(const String&in id, const ItemData&in data)
    {
        return Contents::IsEmpty(data) ? GetNameLink(id) : GetFilledNameLink(id, Contents::GetNameLink(data));
    }

    String GetFilledNameLink(const String&in id, const String&in contentLink)
    {
        return "@vessel.filled(item=" + GetNameLink(id) + ",content=" + contentLink + ")";
    }

    String GetName(const String&in id, const ItemData&in data)
    {
        return Localization::Get("hud.item", "item", GetNameLink(id, data));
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
        return Localization::Get("hud.stack", "item", GetNameLink(id), "count", "" + count, "state", ItemStates::NORMAL);
    }

    /// Название вида инструмента (Items.json: tool) как значение подстановки - Localization/<язык>/Content.json: tool.<вид>
    String GetToolNameLink(const String&in tool)
    {
        return "@tool." + tool;
    }

    /// ------------------------------------------ качество экземпляра ------------------------------------------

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

    /// ------------------------------------------ вид в мире ------------------------------------------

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

    /// ------------------------------------------ поставленные предметы ------------------------------------------

    /// Горит: поставлен, горючий и топливо не кончилось
    bool IsBurning(const WorldItem&in item, double now)
    {
        return item.isPlaced && now < item.burnUntil;
    }

    /// Сгорел и исчез (burnsAway): сервер убирает его при следующем сообщении, игроки уже не видят
    bool IsBurnedAway(const WorldItem&in item, double now)
    {
        if (!item.isPlaced || now < item.burnUntil)
            return false;

        ItemDefinition@ definition = Get(item.item);
        return definition !is null && definition.IsBurnable() && definition.burnsAway;
    }

    /// Доля оставшегося топлива поставленного горючего предмета item с описанием definition, 0..1
    float GetFuelLevel(const WorldItem&in item, const ItemDefinition@ definition, double now)
    {
        if (definition is null || !definition.IsBurnable() || now >= item.burnUntil)
            return 0.0f;

        const float level = float(item.burnUntil - now) / definition.GetMaxBurnTime();
        return level > 1.0f ? 1.0f : level;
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
