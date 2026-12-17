/// На что похож вылепленный сосуд (Pottery.as): описания из Voidworks/Items/Pottery.json, первое подходящее - ответ.
///
/// Pottery.json, shapes: item - что получается, name - предмет, чьим именем сосуд называется во время лепки;
/// height - пределы высоты, см; capacity - сколько входит, л; mouth - во сколько раз горло шире высоты; neck - доля самого
/// узкого места горла от самого широкого кольца.
/// Сосуд, который стал вещью, вещью и остаётся, сколько бы колец на него ни положили: иначе работа пропала бы.

class PotteryShapeDefinition
{
    String id;
    String item;
    String name;
    FVector2 height;
    FVector2 capacity;
    FVector2 mouth;
    FVector2 neck;
}

class PotteryMeasure
{
    /// см
    float height = 0.0f;
    /// л
    float capacity = 0.0f;
    /// диаметр верхнего кольца к высоте
    float mouth = 0.0f;
    /// радиусы самого широкого кольца и самого узкого над ним, м; neck - доля узкого от широкого. Край кувшина может
    /// снова расходиться
    float widest = 0.0f;
    float narrowest = 0.0f;
    float neck = 1.0f;
    /// средняя ровность колец, %
    int evenness = 0;

    /// Ещё одно кольцо сверху, радиус - м
    void AddRing(float radius)
    {
        narrowest = radius > widest ? radius : Math::Min(narrowest, radius);
        widest = Math::Max(widest, radius);
        neck = widest > 0.0f ? narrowest / widest : 1.0f;
    }
}

/// Что значит ровность сосуда. Кривые стенки греются неравномерно: такой сосуд при обжиге раскалывает разница жара топки и
/// его самого, поэтому его ставят в холодную печь и греют понемногу. Ровный сосуд выдерживает любую.
namespace PotteryQuality
{
    /// ровность хорошей и отличной работы, %
    const int GOOD = 78;
    const int BEST = 89;

    /// Разница, градусы, которую выдерживает сосуд с ровностью CROOKED, и прибавка за каждый процент выше
    const int CROOKED = 35;
    const float CROOKED_GAP = 170.0f;
    const float GAP_STEP = 8.0f;
    /// сколько секунд сосуд держится, когда разница больше
    const float ENDURANCE = 10.0f;

    /// 0 - обычная работа, 1 - хорошая, 2 - отличная
    int GetGrade(int evenness)
    {
        return evenness >= BEST ? 2 : (evenness >= GOOD ? 1 : 0);
    }

    /// Сосуд боится резкого нагрева
    bool IsFragile(const ItemData&in data)
    {
        return data.Has(ItemKeys::EVENNESS) && data.GetInteger(ItemKeys::EVENNESS) < GOOD;
    }

    float GetHeatGap(const ItemData&in data)
    {
        return CROOKED_GAP + Math::Max(float(int(data.GetInteger(ItemKeys::EVENNESS)) - CROOKED), 0.0f) * GAP_STEP;
    }
}

namespace PotteryShapes
{
    /// чего не хватает до вещи (GetLack), окончания ключей pottery.needs_<...>
    const int NOTHING = 0;
    const int HIGHER = 1;
    const int LOWER = 2;
    const int NARROWER = 3;
    const int WIDER = 4;
    const int LARGER = 5;
    const int SMALLER = 6;

    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    Vector<PotteryShapeDefinition> definitions;
    bool isLoaded = false;

    void Load()
    {
        isLoaded = true;
        definitions.clear();

        JsonValue json;
        if (!json.LoadLayeredResource("Voidworks/Items/Pottery.json"))
            return;

        JsonValueView@ list = json.View().Get("shapes");
        if (list is null || !list.IsValid())
            return;

        const FVector2 any = FVector2(0.0f, 1000.0f);
        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ entry = list.At(i);

            PotteryShapeDefinition definition;
            definition.id = String(entry.Get("id").GetString());
            definition.item = String(entry.Get("item").GetString());
            definition.name = entry.Has("name") ? String(entry.Get("name").GetString()) : definition.item;
            definition.height = KnapShapes::ReadPair(entry, "height", any);
            definition.capacity = KnapShapes::ReadPair(entry, "capacity", any);
            definition.mouth = KnapShapes::ReadPair(entry, "mouth", any);
            definition.neck = KnapShapes::ReadPair(entry, "neck", any);

            if (Items::Exists(definition.item))
                definitions.pushBack(definition);
        }
    }

    /// null - нет такого описания
    PotteryShapeDefinition@ Get(int index)
    {
        if (!isLoaded)
            Load();
        if (index < 0 || uint(index) >= definitions.size())
            return null;
        return definitions[uint(index)];
    }

    /// Чего не хватает, чтобы сосуд стал вещью index
    int GetLack(const PotteryMeasure&in measure, int index)
    {
        const PotteryShapeDefinition@ shape = Get(index);
        if (shape is null)
            return NOTHING;

        if (measure.height < shape.height.x)
            return HIGHER;
        if (measure.height > shape.height.y)
            return LOWER;
        if (measure.mouth > shape.mouth.y || measure.neck > shape.neck.y)
            return NARROWER;
        if (measure.mouth < shape.mouth.x || measure.neck < shape.neck.x)
            return WIDER;
        if (measure.capacity < shape.capacity.x)
            return LARGER;
        return measure.capacity > shape.capacity.y ? SMALLER : NOTHING;
    }

    /// Ближайшая вещь: самая низкая из тех, которым горло уже подходит. -1 - таких нет
    int FindNearest(const PotteryMeasure&in measure)
    {
        if (!isLoaded)
            Load();

        int result = -1;
        for (uint i = 0; i < definitions.size(); ++i) {
            const PotteryShapeDefinition@ shape = definitions[i];
            if (measure.mouth > shape.mouth.y || measure.mouth < shape.mouth.x || measure.neck > shape.neck.y || measure.neck < shape.neck.x)
                continue;
            if (result < 0 || shape.height.x < definitions[uint(result)].height.x)
                result = int(i);
        }
        return result;
    }

    /// Номер описания, -1 - ни на что не похоже
    int Find(const PotteryMeasure&in measure)
    {
        if (!isLoaded)
            Load();
        for (uint i = 0; i < definitions.size(); ++i) {
            if (GetLack(measure, int(i)) == NOTHING)
                return int(i);
        }
        return -1;
    }
}
