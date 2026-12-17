/// На что похож сколотый камень (Knapping.as): описания из Voidworks/Items/Knapping.json, первое подходящее - ответ.
/// Проверяются и то, что осталось в руках, и отлетевшие части.
///
/// Knapping.json, shapes: item - что получается; inHands - только из оставшегося в руках;
/// form - вещь сохраняет свою форму (KnapForms.as), вперёд смотрит "edge" - острая сторона или "tip" - острый конец;
/// length, width, thickness - пределы размеров, см; ratio - во сколько раз длина хотя бы больше ширины;
/// edge - сколько хотя бы острых ребер (до KnapShapes::SHARP градусов), см.
/// Качество, % от описания предмета: от среднего угла острых ребер - скорость (angle -> sharpness), от толщины -
/// прочность (thickness -> toughness); пары чисел - на концах пределов.

class KnapShapeDefinition
{
    String id;
    String item;
    bool isInHands = false;
    String form;
    FVector2 length;
    FVector2 width;
    FVector2 thickness;
    float ratio = 1.0f;
    float edge = 0.0f;
    FVector2 angle = FVector2(0.0f, 90.0f);
    FVector2 sharpness = FVector2(100.0f, 100.0f);
    FVector2 toughness = FVector2(100.0f, 100.0f);
}

/// Размеры повернутой по форме коробки и острые ребра, см и градусы
class KnapMeasure
{
    float length = 0.0f;
    float width = 0.0f;
    float thickness = 0.0f;
    float edge = 0.0f;
    float angle = 180.0f;
}

namespace KnapShapes
{
    /// тупее - не режет, градусы
    const float SHARP = 75.0f;
    const uint DIRECTIONS = 64;
    const uint TURNS = 24;

    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    Vector<KnapShapeDefinition> definitions;
    bool isLoaded = false;

    FVector2 ReadPair(JsonValueView@ entry, const String&in key, const FVector2&in fallback)
    {
        if (!entry.Has(key))
            return fallback;

        JsonValueView@ pair = entry.Get(key);
        return FVector2(float(pair.At(0).GetNumber()), float(pair.At(1).GetNumber()));
    }

    void Load()
    {
        isLoaded = true;
        definitions.clear();

        JsonValue json;
        if (!json.LoadLayeredResource("Voidworks/Items/Knapping.json"))
            return;

        JsonValueView@ list = json.View().Get("shapes");
        if (list is null || !list.IsValid())
            return;

        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ entry = list.At(i);

            KnapShapeDefinition definition;
            definition.id = String(entry.Get("id").GetString());
            definition.item = String(entry.Get("item").GetString());
            definition.isInHands = entry.Has("inHands") && entry.Get("inHands").GetBool();
            if (entry.Has("form"))
                definition.form = String(entry.Get("form").GetString());
            definition.length = ReadPair(entry, "length", definition.length);
            definition.width = ReadPair(entry, "width", definition.width);
            definition.thickness = ReadPair(entry, "thickness", definition.thickness);
            definition.ratio = Items::GetFloat(entry, "ratio", definition.ratio);
            definition.edge = Items::GetFloat(entry, "edge", definition.edge);
            definition.angle = ReadPair(entry, "angle", definition.angle);
            definition.sharpness = ReadPair(entry, "sharpness", definition.sharpness);
            definition.toughness = ReadPair(entry, "toughness", definition.toughness);

            if (Items::Exists(definition.item))
                definitions.pushBack(definition);
        }
    }

    /// null - нет такого описания
    KnapShapeDefinition@ Get(int index)
    {
        if (!isLoaded)
            Load();
        if (index < 0 || uint(index) >= definitions.size())
            return null;
        return definitions[uint(index)];
    }

    /// Направления спирали Фибоначчи расходятся по сфере равномерно; первая половина из count - полусфера
    FVector3 GetDirection(uint index, uint count, float shift)
    {
        const float y = 1.0f - 2.0f * (float(index) + 0.5f) / float(count);
        const float angle = float(index) * 2.3999632f + shift;
        const float radius = Math::Sqrt(Math::Max(1.0f - y * y, 0.0f));
        return FVector3(radius * Math::Cos(angle), y, radius * Math::Sin(angle));
    }

    FVector3 GetThinAxis(const ConvexMesh@ mesh)
    {
        FVector3 result = FVector3(0.0f, 1.0f, 0.0f);
        float least = 1000000.0f;
        for (uint i = 0; i < DIRECTIONS; ++i) {
            const FVector3 direction = GetDirection(i, DIRECTIONS * 2, 0.0f);
            const float extent = mesh.GetExtent(direction);
            if (extent < least) {
                least = extent;
                result = direction;
            }
        }
        return result;
    }

    /// Самое длинное направление поперек thin
    FVector3 GetLongAxis(const ConvexMesh@ mesh, const FVector3&in thin)
    {
        const FVector3 helper = Math::Abs(thin.y) < 0.9f ? FVector3(0.0f, 1.0f, 0.0f) : FVector3(1.0f, 0.0f, 0.0f);
        const FVector3 side = helper.Cross(thin).Normalized();
        const FVector3 other = thin.Cross(side);

        FVector3 result = side;
        float most = 0.0f;
        for (uint i = 0; i < TURNS; ++i) {
            const float turn = 3.1415927f * float(i) / float(TURNS);
            const FVector3 direction = side * Math::Cos(turn) + other * Math::Sin(turn);
            const float extent = mesh.GetExtent(direction);
            if (extent > most) {
                most = extent;
                result = direction;
            }
        }
        return result;
    }

    /// Угол ребра между соседними гранями, градусы
    float GetAngle(const ConvexMesh@ mesh, int face, int neighbour)
    {
        return 180.0f - Math::ToDeg(Math::Acos(Math::Clamp(mesh.GetFaceNormal(face).Dot(mesh.GetFaceNormal(neighbour)), -1.0f, 1.0f)));
    }

    KnapMeasure Measure(const ConvexMesh@ mesh)
    {
        KnapMeasure result;
        const FVector3 thin = GetThinAxis(mesh);
        const FVector3 along = GetLongAxis(mesh, thin);
        result.length = mesh.GetExtent(along) * 100.0f;
        result.width = mesh.GetExtent(thin.Cross(along)) * 100.0f;
        result.thickness = mesh.GetExtent(thin) * 100.0f;

        float angles = 0.0f;
        for (int face = 0; face < mesh.GetFacesCount(); ++face) {
            for (int edge = 0; edge < mesh.GetEdgesCount(face); ++edge) {
                /// ребро общее у двух граней, считается один раз
                const int neighbour = mesh.GetNeighbour(face, edge);
                if (neighbour <= face)
                    continue;

                const float angle = GetAngle(mesh, face, neighbour);
                if (angle > SHARP)
                    continue;

                const float length = (mesh.GetEdgeEnd(face, edge) - mesh.GetEdgeStart(face, edge)).Length() * 100.0f;
                result.edge += length;
                angles += length * angle;
            }
        }
        if (result.edge > 0.0f)
            result.angle = angles / result.edge;
        return result;
    }

    bool IsInside(float value, const FVector2&in range)
    {
        return value >= range.x && value <= range.y;
    }

    /// Номер описания, -1 - просто обломок. isFlake - отлетевшая часть, а не то, что осталось в руках
    int Find(const KnapMeasure&in measure, bool isFlake)
    {
        if (!isLoaded)
            Load();

        for (uint i = 0; i < definitions.size(); ++i) {
            const KnapShapeDefinition@ definition = definitions[i];
            if (isFlake && definition.isInHands)
                continue;
            if (IsInside(measure.length, definition.length) && IsInside(measure.width, definition.width) && IsInside(measure.thickness, definition.thickness)
                && measure.length >= measure.width * definition.ratio && measure.edge >= definition.edge)
                return int(i);
        }
        return -1;
    }

    /// Ради чего откалывают куски: первое описание не для рук, -1 - нет
    int GetTarget()
    {
        return FindFirst(false);
    }

    /// Во что превращают то, что в руках, -1 - нет
    int GetHandsTarget()
    {
        return FindFirst(true);
    }

    int FindFirst(bool isInHands)
    {
        if (!isLoaded)
            Load();

        for (uint i = 0; i < definitions.size(); ++i) {
            if (definitions[i].isInHands == isInHands)
                return int(i);
        }
        return -1;
    }

    /// Чего не хватает до описания index: окончание ключа knapping.needs_<...> и значение lack в knapping.will_<...>
    String GetLack(const KnapMeasure&in measure, int index)
    {
        const KnapShapeDefinition@ definition = Get(index);
        if (definition is null || measure.length < definition.length.x || measure.width < definition.width.x || measure.thickness < definition.thickness.x)
            return "small";
        if (measure.thickness > definition.thickness.y)
            return "thinner";
        if (measure.length > definition.length.y || measure.width > definition.width.y || measure.length < measure.width * definition.ratio)
            return "narrower";
        return "edge";
    }

    float Map(float value, const FVector2&in from, const FVector2&in to)
    {
        return Math::Lerp(to.x, to.y, Math::Clamp((value - from.x) / Math::Max(from.y - from.x, 0.001f), 0.0f, 1.0f));
    }

    /// Качество вещи по описанию index; у обычного (100 %) свойств нет, такие складываются в стопку
    ItemData GetQuality(const KnapMeasure&in measure, int index)
    {
        ItemData data;
        const KnapShapeDefinition@ definition = Get(index);
        if (definition is null)
            return data;

        const int sharpness = int(Map(measure.angle, definition.angle, definition.sharpness) + 0.5f);
        const int toughness = int(Map(measure.thickness, definition.thickness, definition.toughness) + 0.5f);
        if (sharpness != 100)
            data.SetInteger(ItemKeys::SHARPNESS, sharpness);
        if (toughness != 100)
            data.SetInteger(ItemKeys::TOUGHNESS, toughness);
        return data;
    }
}
