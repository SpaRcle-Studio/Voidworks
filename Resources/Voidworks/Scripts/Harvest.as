/// Добыча из объектов поверхности: описания из Voidworks/Items/Harvest.json по имени слоя TerrainScatter
/// и, если задан, прототипа: описание с прототипом важнее описания всего слоя.
/// Описания одинаковы у всех процессов: игрок по ним находит ствол под прицелом, сервер - что выпадает и когда отрастает.
/// trunkRadius и trunkHeight - в единицах модели: умножаются на масштаб объекта.
/// Валун (sized, split) раскалывается на меньшие, пока они не станут мельче split.scale; добыча есть на каждом шаге.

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
    /// вокруг мелкого растения трава ниже: радиус круга, м; 0 - не ниже
    float clearing = 0.0f;
    /// трава или гриб: на них можно приземлиться (Prologue.as)
    bool isSoft = false;
    Vector<HarvestDrop> drops;
    /// вид инструмента (Items.json: tool): в руке он сокращает число ударов в toolSpeed раз и изнашивается на каждом ударе;
    /// requiresTool - без него объект не добыть
    String tool;
    bool requiresTool = false;
    /// звук удара; пусто - по инструменту
    String sound;

    /// hits и drops - для объекта с масштабом 1: ударов нужно пропорционально масштабу, добычи - объёму
    bool isSized = false;
    /// объект с масштабом от splitScale раскалывается на splitPieces частей в splitRatio своего размера, и добыча - только то,
    /// что не ушло в них; 0 - добывается целиком
    float splitScale = 0.0f;
    uint splitPieces = 2;
    float splitRatio = 0.65f;

    /// Сколько ударов нужно предметом held в руке (null - голыми руками) по объекту с масштабом scale; 0 - так не добыть
    uint GetHits(const ItemDefinition@ held, float scale) const
    {
        const bool isWithTool = IsTool(held);
        if (!isWithTool && requiresTool)
            return 0;

        const uint result = uint(Math::Ceiling(float(hits) * (isSized ? scale : 1.0f) / (isWithTool ? held.toolSpeed : 1.0f)));
        return result < 1 ? 1 : result;
    }

    bool IsSplit(float scale) const
    {
        return splitScale > 0.0f && scale >= splitScale;
    }

    uint GetDropCount(const HarvestDrop&in drop, float scale) const
    {
        if (!isSized)
            return drop.count;

        float volume = scale * scale * scale;
        if (IsSplit(scale))
            volume *= Math::Max(1.0f - float(splitPieces) * splitRatio * splitRatio * splitRatio, 0.0f);
        const uint count = uint(float(drop.count) * volume + 0.5f);
        return count < 1 ? 1 : count;
    }

    /// Дерево рубят топором, кусты режут ножом, остальное - камень
    String GetHitSound() const
    {
        if (!sound.empty())
            return sound;
        if (tool == "axe")
            return "chop";
        return tool == "knife" ? "rustle" : "knock";
    }

    /// harvest.<id>, а когда игрок опознал первую добычу - harvest.<id>.known, если такой текст есть
    String GetNameId() const
    {
        const String name = "harvest." + id;
        const ItemDefinition@ first = drops.size() > 0 ? Items::Get(drops[0].item) : null;
        if (first is null || !first.isUnidentified || !Knowledge::IsIdentified(first) || !Localization::Has(name + ".known"))
            return name;
        return name + ".known";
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
            definition.clearing = Items::GetFloat(entry, "clearing", 0.0f);
            definition.isSoft = entry.Has("soft") && entry.Get("soft").GetBool();
            if (entry.Has("tool"))
                definition.tool = String(entry.Get("tool").GetString());
            if (entry.Has("sound"))
                definition.sound = String(entry.Get("sound").GetString());
            definition.requiresTool = entry.Has("requiresTool") && entry.Get("requiresTool").GetBool();
            definition.isSized = entry.Has("sized") && entry.Get("sized").GetBool();
            if (entry.Has("split")) {
                JsonValueView@ split = entry.Get("split");
                definition.splitScale = Items::GetFloat(split, "scale", 0.0f);
                definition.splitPieces = uint(Items::GetFloat(split, "pieces", 2.0f));
                definition.splitRatio = Items::GetFloat(split, "ratio", definition.splitRatio);
            }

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
