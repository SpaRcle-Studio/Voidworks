/// Строительство: описания деталей из Voidworks/Building/Parts.json и повороты на сетке. Сетка постройки - BuildGrid.as,
/// сервер - BuildServer.as, вид и столкновения - Structures.as, установка деталей игроком - Builder.as.
/// Описания одинаковы у всех процессов, по сети деталь передается своим id.
///
/// Место на сетке - в целых единицах BuildMath::UNIT (1/8 м), центр детали - точка в этих единицах. Ячейка - 8 единиц,
/// клетка подсетки - 2 (25 см). Размер детали по оси 0 - тонкая: лежит на грани ячейки (стена, пол) или на ребре (балка).
/// Поля описания: size - размер в единицах; step - шаг установки (8 - по ячейкам, 2 - по подсетке); sink - на сколько метров
/// первая деталь новой постройки уходит в землю; tilts - доступные наклоны (BuildMath::Rotate); visuals - модели
/// Models/Building, from - с какой доли вложенных материалов видна, isLeaf - створка двери; boxes - столкновения в осях
/// детали, closedBoxes и openBoxes - добавка закрытой и открытой двери; hinge - X петли; lid - Y и Z петли крышки;
/// leafAnimation - клип открытия створки из Animations/Building (кривые объекта Hinge), без него створка поворачивается сразу.
/// Тепло (Rooms.as), на квадратный метр: heatLoss - сколько уходит сквозь деталь, airLeak - щели, openLeak - они же у
/// открытой двери; seals - наружные стороны наклонной детали, остальные её стороны открыты.
/// storage и furnace - работающий блок (Blocks.as). sound - звук шагов по детали (WorldSounds.as), без него wood.
/// Прочность - у BuildGrid: strength, lossUp, lossSide, lossHang.

namespace BuildMath
{
    const float UNIT = 0.125f;
    const int CELL = 8;
    const int ROTATIONS = 24;

    IVector3 MakePoint(int x, int y, int z)
    {
        IVector3 point;
        point.x = x;
        point.y = y;
        point.z = z;
        return point;
    }

    /// Поворот rotation = tilt * 4 + yaw: наклон, затем yaw четвертей оборота вокруг оси Y сетки. Наклон 0 - деталь стоит,
    /// 1 - перевернута, 2..5 - лежит на боку (ось Y детали смотрит вдоль Z), повернутая вокруг своей оси на 0..3 четверти
    IVector3 Rotate(int rotation, const IVector3&in point)
    {
        int x = point.x;
        int y = point.y;
        int z = point.z;
        const int tilt = rotation / 4;

        if (tilt == 1) {
            y = -y;
            z = -z;
        }
        else if (tilt >= 2) {
            for (int i = 2; i < tilt; ++i) {
                const int turned = z;
                z = -x;
                x = turned;
            }
            const int raised = -z;
            z = y;
            y = raised;
        }

        for (int i = 0; i < rotation % 4; ++i) {
            const int turned = z;
            z = -x;
            x = turned;
        }
        return MakePoint(x, y, z);
    }

    FVector3 ToVector(const IVector3&in point)
    {
        return FVector3(float(point.x), float(point.y), float(point.z));
    }

    Quaternion GetQuaternion(int rotation)
    {
        return QuaternionFromBasis(ToVector(Rotate(rotation, MakePoint(1, 0, 0))), ToVector(Rotate(rotation, MakePoint(0, 1, 0))),
            ToVector(Rotate(rotation, MakePoint(0, 0, 1))));
    }

    Quaternion QuaternionFromBasis(const FVector3&in right, const FVector3&in up, const FVector3&in forward)
    {
        const float trace = right.x + up.y + forward.z;
        if (trace > 0.0f) {
            const float s = Math::Sqrt(trace + 1.0f) * 2.0f;
            return Quaternion((up.z - forward.y) / s, (forward.x - right.z) / s, (right.y - up.x) / s, 0.25f * s);
        }
        if (right.x > up.y && right.x > forward.z) {
            const float s = Math::Sqrt(1.0f + right.x - up.y - forward.z) * 2.0f;
            return Quaternion(0.25f * s, (up.x + right.y) / s, (forward.x + right.z) / s, (up.z - forward.y) / s);
        }
        if (up.y > forward.z) {
            const float s = Math::Sqrt(1.0f + up.y - right.x - forward.z) * 2.0f;
            return Quaternion((up.x + right.y) / s, 0.25f * s, (forward.y + up.z) / s, (forward.x - right.z) / s);
        }
        const float s = Math::Sqrt(1.0f + forward.z - right.x - up.y) * 2.0f;
        return Quaternion((forward.x + right.z) / s, (forward.y + up.z) / s, 0.25f * s, (right.y - up.x) / s);
    }

    int Abs(int value)
    {
        return value < 0 ? -value : value;
    }

    int FloorDiv(int value, int divisor)
    {
        const int result = value / divisor;
        return value % divisor != 0 && value < 0 ? result - 1 : result;
    }

    /// Ближайшая к value точка вида остаток + step * n
    int Snap(float value, int rest, int step)
    {
        return int(Math::Round((value - float(rest)) / float(step))) * step + rest;
    }
}

class BuildMaterial
{
    String item;
    uint count = 1;
}

class BuildVisual
{
    /// номер среди моделей всех деталей (BuildParts::visualsCount)
    uint index = 0;
    String model;
    String material;
    float from = 0.0f;
    bool isLeaf = false;
}

class BuildPartDefinition
{
    String id;
    IVector3 size;
    int step = 8;
    float sink = 0.0f;
    String sound = "wood";
    Vector<int> tilts;

    float strength = 50.0f;
    float lossUp = 10.0f;
    float lossSide = 20.0f;
    float lossHang = 30.0f;

    Vector<BuildMaterial> materials;
    /// штук всех материалов
    uint total = 0;

    Vector<BuildVisual> visuals;
    Vector<AABB> boxes;
    Vector<AABB> closedBoxes;
    Vector<AABB> openBoxes;
    float hinge = 0.0f;
    bool hasLid = false;
    FVector3 lid;
    String leafAnimation;

    /// стена помещения (Rooms.as); heatLoss 0 - не закрывает ничего
    float heatLoss = 0.0f;
    float airLeak = 0.0f;
    float openLeak = 0.0f;
    Vector<IVector3> seals;

    /// работающий блок (Blocks.as): число ячеек хранилища или печь
    uint storage = 0;
    /// что помещается в хранилище; пусто - всё
    Vector<String> accepts;
    /// содержимое хранилища сохнет (Drying.as)
    bool isDrying = false;
    FurnaceDefinition@ furnace;

    bool IsDoor() const
    {
        return openBoxes.size() > 0;
    }

    bool IsBlock() const
    {
        return storage > 0 || furnace !is null;
    }

    bool IsAccepted(const String&in item) const
    {
        for (uint i = 0; i < accepts.size(); ++i) {
            if (accepts[i] == item)
                return true;
        }
        return accepts.size() == 0;
    }

    /// Материал, который вкладывается следующим после installed штук
    String GetNextItem(uint installed) const
    {
        uint left = installed;
        for (uint i = 0; i < materials.size(); ++i) {
            if (left < materials[i].count)
                return materials[i].item;
            left -= materials[i].count;
        }
        return "";
    }

    /// Как деталь выглядит: число видных моделей и состояние двери. Пока оно то же, вид не меняется
    int GetLook(uint installed, bool isOpen) const
    {
        const float progress = float(installed) / float(total) + 0.001f;
        int shown = 0;
        for (uint i = 0; i < visuals.size(); ++i) {
            if (progress >= visuals[i].from)
                ++shown;
        }
        return shown * 4 + (installed >= total ? 2 : 0) + (isOpen ? 1 : 0);
    }

    /// Размер вдоль осей сетки
    IVector3 GetExtents(int rotation) const
    {
        IVector3 extents = BuildMath::Rotate(rotation, size);
        extents.x = BuildMath::Abs(extents.x);
        extents.y = BuildMath::Abs(extents.y);
        extents.z = BuildMath::Abs(extents.z);
        return extents;
    }

    String DescribeMaterials() const
    {
        String result;
        for (uint i = 0; i < materials.size(); ++i)
            result += (i > 0 ? ", " : "") + Items::DescribeCount(materials[i].item, materials[i].count);
        return result;
    }

    /// Название - Localization/<язык>/Content.json
    String GetNameId() const
    {
        return "part." + id;
    }

    /// Деталь как значение подстановки
    String GetNameLink() const
    {
        return "@part." + id;
    }
}

namespace BuildParts
{
    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    Vector<BuildPartDefinition@> definitions;
    uint visualsCount = 0;
    bool isLoaded = false;

    void LoadBoxes(JsonValueView@ entry, const String&in key, Vector<AABB>&inout boxes)
    {
        if (!entry.Has(key))
            return;

        JsonValueView@ list = entry.Get(key);
        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ numbers = list.At(i);
            AABB box;
            box.min = FVector3(float(numbers.At(0).GetNumber()), float(numbers.At(1).GetNumber()), float(numbers.At(2).GetNumber()));
            box.max = FVector3(float(numbers.At(3).GetNumber()), float(numbers.At(4).GetNumber()), float(numbers.At(5).GetNumber()));
            boxes.pushBack(box);
        }
    }

    void Load()
    {
        isLoaded = true;
        definitions.clear();
        visualsCount = 0;

        JsonValue json;
        if (!json.LoadLayeredResource("Voidworks/Building/Parts.json"))
            return;

        JsonValueView@ list = json.View().Get("parts");
        if (list is null || !list.IsValid())
            return;

        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ entry = list.At(i);

            BuildPartDefinition@ definition = BuildPartDefinition();
            definition.id = String(entry.Get("id").GetString());

            JsonValueView@ size = entry.Get("size");
            definition.size = BuildMath::MakePoint(int(size.At(0).GetInt()), int(size.At(1).GetInt()), int(size.At(2).GetInt()));
            definition.step = entry.Has("step") ? int(entry.Get("step").GetInt()) : BuildMath::CELL;
            definition.sink = Items::GetFloat(entry, "sink", 0.0f);
            if (entry.Has("sound"))
                definition.sound = String(entry.Get("sound").GetString());

            if (entry.Has("tilts")) {
                JsonValueView@ tilts = entry.Get("tilts");
                for (uint j = 0; j < tilts.GetCount(); ++j)
                    definition.tilts.pushBack(int(tilts.At(j).GetInt()));
            }
            else
                definition.tilts.pushBack(0);

            definition.strength = Items::GetFloat(entry, "strength", definition.strength);
            definition.lossUp = Items::GetFloat(entry, "lossUp", definition.lossUp);
            definition.lossSide = Items::GetFloat(entry, "lossSide", definition.lossSide);
            definition.lossHang = Items::GetFloat(entry, "lossHang", definition.lossHang);

            JsonValueView@ materials = entry.Get("materials");
            for (uint j = 0; j < materials.GetCount(); ++j) {
                BuildMaterial material;
                material.item = String(materials.At(j).Get("item").GetString());
                material.count = uint(materials.At(j).Get("count").GetInt());
                definition.materials.pushBack(material);
                definition.total += material.count;
            }

            JsonValueView@ visuals = entry.Get("visuals");
            for (uint j = 0; j < visuals.GetCount(); ++j) {
                JsonValueView@ visualEntry = visuals.At(j);
                BuildVisual visual;
                visual.model = "Voidworks/Models/Building/" + String(visualEntry.Get("model").GetString()) + ".obj";
                visual.material = "Voidworks/Materials/Building/" + String(visualEntry.Get("material").GetString()) + ".mat";
                visual.from = Items::GetFloat(visualEntry, "from", 0.0f);
                visual.isLeaf = visualEntry.Has("isLeaf") && visualEntry.Get("isLeaf").GetBool();
                visual.index = visualsCount++;
                definition.visuals.pushBack(visual);
            }

            LoadBoxes(entry, "boxes", definition.boxes);
            LoadBoxes(entry, "closedBoxes", definition.closedBoxes);
            LoadBoxes(entry, "openBoxes", definition.openBoxes);
            definition.hinge = Items::GetFloat(entry, "hinge", 0.0f);
            if (entry.Has("lid")) {
                JsonValueView@ lid = entry.Get("lid");
                definition.hasLid = true;
                definition.lid = FVector3(0.0f, float(lid.At(0).GetNumber()), float(lid.At(1).GetNumber()));
            }
            if (entry.Has("leafAnimation"))
                definition.leafAnimation = "Voidworks/Animations/Building/" + String(entry.Get("leafAnimation").GetString()) + ".animation";

            definition.heatLoss = Items::GetFloat(entry, "heatLoss", 0.0f);
            definition.airLeak = Items::GetFloat(entry, "airLeak", 0.0f);
            definition.openLeak = Items::GetFloat(entry, "openLeak", 0.0f);
            if (entry.Has("seals")) {
                JsonValueView@ seals = entry.Get("seals");
                for (uint j = 0; j < seals.GetCount(); ++j) {
                    JsonValueView@ side = seals.At(j);
                    definition.seals.pushBack(BuildMath::MakePoint(int(side.At(0).GetInt()), int(side.At(1).GetInt()), int(side.At(2).GetInt())));
                }
            }

            definition.storage = uint(Items::GetFloat(entry, "storage", 0.0f));
            definition.isDrying = entry.Has("isDrying") && entry.Get("isDrying").GetBool();
            if (entry.Has("accepts")) {
                JsonValueView@ accepts = entry.Get("accepts");
                for (uint j = 0; j < accepts.GetCount(); ++j)
                    definition.accepts.pushBack(String(accepts.At(j).GetString()));
            }
            if (entry.Has("furnace")) {
                @definition.furnace = FurnaceDefinition();
                definition.furnace.Load(entry.Get("furnace"));
            }

            if (!definition.id.empty() && definition.total > 0)
                definitions.pushBack(definition);
        }
    }

    uint GetCount()
    {
        if (!isLoaded)
            Load();
        return definitions.size();
    }

    BuildPartDefinition@ Get(uint index)
    {
        return index < GetCount() ? definitions[index] : null;
    }

    /// null - нет такой детали
    BuildPartDefinition@ Find(const String&in id)
    {
        for (uint i = 0; i < GetCount(); ++i) {
            if (definitions[i].id == id)
                return definitions[i];
        }
        return null;
    }

    String GetIds()
    {
        String result;
        for (uint i = 0; i < GetCount(); ++i)
            result += (i > 0 ? ", " : "") + definitions[i].id;
        return result;
    }
}

/// Инструмент строителя в руке (Builder.as): копание, добыча и использование предметов уступают ему кнопки
namespace Building
{
    /// Выставляет Builder каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    Builder@ local;

    bool IsActive()
    {
        return local !is null && local.IsActive();
    }

    bool IsMenuOpen()
    {
        return local !is null && local.IsMenuOpen();
    }

    String GetPrompt()
    {
        return local !is null ? local.GetPrompt() : "";
    }

    /// Выбранное топливо - в печь под прицелом. false - там не печь или выбрано не топливо
    bool FeedFurnace()
    {
        return local !is null && local.FeedFurnace();
    }
}
