/// Добыча из объектов поверхности: описания из Voidworks/Items/Harvest.json по имени слоя TerrainScatter.
/// Описания одинаковы у всех процессов: игрок по ним находит ствол под прицелом, сервер - что выпадает.
/// trunkRadius и trunkHeight - в единицах модели: умножаются на масштаб объекта.

class HarvestDrop
{
    String item;
    uint count = 1;
}

class HarvestDefinition
{
    String layer;
    String name;
    uint hits = 1;
    /// прототип того же слоя, который встает на место добытого объекта; пусто - объект исчезает
    String replacement;
    float trunkRadius = 0.5f;
    float trunkHeight = 3.0f;
    Vector<HarvestDrop> drops;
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
            definition.name = entry.Has("name") ? String(entry.Get("name").GetString()) : definition.layer;
            const int64 hits = entry.Has("hits") ? entry.Get("hits").GetInt() : 1;
            definition.hits = hits < 1 ? 1 : uint(hits);
            if (entry.Has("replacement"))
                definition.replacement = String(entry.Get("replacement").GetString());
            if (entry.Has("trunkRadius"))
                definition.trunkRadius = float(entry.Get("trunkRadius").GetNumber());
            if (entry.Has("trunkHeight"))
                definition.trunkHeight = float(entry.Get("trunkHeight").GetNumber());

            JsonValueView@ drops = entry.Get("drops");
            if (drops !is null && drops.IsValid()) {
                for (uint j = 0; j < drops.GetCount(); ++j) {
                    JsonValueView@ dropEntry = drops.At(j);

                    HarvestDrop drop;
                    drop.item = String(dropEntry.Get("item").GetString());
                    const int64 count = dropEntry.Has("count") ? dropEntry.Get("count").GetInt() : 1;
                    drop.count = count < 1 ? 1 : uint(count);

                    if (Items::Exists(drop.item))
                        definition.drops.pushBack(drop);
                }
            }

            if (!definition.layer.empty())
                definitions.pushBack(definition);
        }
    }

    /// -1 - объекты слоя не добываются
    int Find(const String&in layer)
    {
        if (!isLoaded)
            Load();

        for (uint i = 0; i < definitions.size(); ++i) {
            if (definitions[i].layer == layer)
                return int(i);
        }

        return -1;
    }
}
