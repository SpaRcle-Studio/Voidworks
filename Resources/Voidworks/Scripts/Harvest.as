/// Добыча из объектов поверхности: описания из Voidworks/Items/Harvest.json по имени слоя TerrainScatter
/// и, если задан, прототипа: описание с прототипом важнее описания всего слоя.
/// Описания одинаковы у всех процессов: игрок по ним находит ствол под прицелом, сервер - что выпадает и когда отрастает.
/// trunkRadius и trunkHeight - в единицах модели: умножаются на масштаб объекта.

class HarvestDrop
{
    String item;
    uint count = 1;
    /// свежесрубленное: с полной влажностью (Drying.as)
    bool isFresh = false;
}

class HarvestDefinition
{
    String layer;
    /// пусто - все прототипы слоя
    String prototype;
    /// название - Localization/<язык>/Content.json: harvest.<id>
    String id;
    uint hits = 1;
    /// прототип того же слоя, который встает на место добытого объекта; пусто - объект исчезает
    String replacement;
    /// через сколько секунд сервер возвращает добытый объект; 0 - не возвращает
    float regrowth = 0.0f;
    float trunkRadius = 0.5f;
    float trunkHeight = 3.0f;
    Vector<HarvestDrop> drops;
    /// вид инструмента (Items.json: tool): в руке он сокращает число ударов в toolSpeed раз и изнашивается на каждом ударе;
    /// requiresTool - без него объект не добыть
    String tool;
    bool requiresTool = false;

    /// Сколько ударов нужно предметом held в руке (null - голыми руками); 0 - так не добыть
    uint GetHits(const ItemDefinition@ held) const
    {
        if (!IsTool(held))
            return requiresTool ? 0 : hits;

        const uint result = uint(Math::Ceiling(float(hits) / held.toolSpeed));
        return result < 1 ? 1 : result;
    }

    /// Дерево рубят топором, кусты режут ножом, остальное - камень
    String GetHitSound() const
    {
        if (tool == "axe")
            return "chop";
        return tool == "knife" ? "rustle" : "knock";
    }

    bool IsTool(const ItemDefinition@ held) const
    {
        return held !is null && !tool.empty() && held.tool == tool;
    }
}

namespace Harvest
{
    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    Vector<HarvestDefinition> definitions;
    bool isLoaded = false;

    void Load()
    {
        isLoaded = true;
        definitions.clear();

        JsonValue json;
        if (!json.LoadResource("Voidworks/Items/Harvest.json"))
            return;

        JsonValueView@ list = json.View().Get("objects");
        if (list is null || !list.IsValid())
            return;

        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ entry = list.At(i);

            HarvestDefinition definition;
            definition.layer = String(entry.Get("layer").GetString());
            definition.id = String(entry.Get("id").GetString());
            const int64 hits = entry.Has("hits") ? entry.Get("hits").GetInt() : 1;
            definition.hits = hits < 1 ? 1 : uint(hits);
            if (entry.Has("prototype"))
                definition.prototype = String(entry.Get("prototype").GetString());
            if (entry.Has("replacement"))
                definition.replacement = String(entry.Get("replacement").GetString());
            if (entry.Has("regrowth"))
                definition.regrowth = Math::Max(float(entry.Get("regrowth").GetNumber()), 0.0f);
            if (entry.Has("trunkRadius"))
                definition.trunkRadius = float(entry.Get("trunkRadius").GetNumber());
            if (entry.Has("trunkHeight"))
                definition.trunkHeight = float(entry.Get("trunkHeight").GetNumber());
            if (entry.Has("tool"))
                definition.tool = String(entry.Get("tool").GetString());
            definition.requiresTool = entry.Has("requiresTool") && entry.Get("requiresTool").GetBool();

            JsonValueView@ drops = entry.Get("drops");
            if (drops !is null && drops.IsValid()) {
                for (uint j = 0; j < drops.GetCount(); ++j) {
                    JsonValueView@ dropEntry = drops.At(j);

                    HarvestDrop drop;
                    drop.item = String(dropEntry.Get("item").GetString());
                    const int64 count = dropEntry.Has("count") ? dropEntry.Get("count").GetInt() : 1;
                    drop.count = count < 1 ? 1 : uint(count);
                    drop.isFresh = dropEntry.Has("fresh") && dropEntry.Get("fresh").GetBool();

                    if (Items::Exists(drop.item))
                        definition.drops.pushBack(drop);
                }
            }

            if (!definition.layer.empty())
                definitions.pushBack(definition);
        }
    }

    /// -1 - объекты прототипа не добываются
    int Find(const String&in layer, const String&in prototype)
    {
        if (!isLoaded)
            Load();

        int found = -1;
        for (uint i = 0; i < definitions.size(); ++i) {
            if (!(definitions[i].layer == layer))
                continue;

            if (definitions[i].prototype == prototype)
                return int(i);

            if (definitions[i].prototype.empty() && found < 0)
                found = int(i);
        }

        return found;
    }
}
