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
    /// трава или гриб: на них можно приземлиться
    bool isSoft = false;
    Vector<HarvestDrop> drops;
    /// вид инструмента (Items.json: tool): в руке он сокращает число ударов в toolSpeed раз и изнашивается на каждом ударе;
    /// requiresTool - без него объект не добыть
    String tool;
    bool requiresTool = false;
    /// инструмент берёт объект масштабом не больше toolScale; 0 - любой
    float toolScale = 0.0f;
    /// Огневая проходка: объект fireTime секунд рядом с горящим огнём (ближе fireReach м от края ствола) раскаляется, вода
    /// на раскалённом заменяет его прототипом с именем firePrefix + своё имя (TerrainObjects.as); firePrefix пусто - не раскаляется
    String firePrefix;
    float fireTime = 600.0f;
    float fireReach = 1.0f;
    /// звуки удара и последнего удара; fallSound пусто - такой же, как остальные
    String sound = "knock";
    String fallSound;

    /// hits и drops - для объекта с масштабом 1: ударов нужно пропорционально масштабу, добычи - объёму
    bool isSized = false;
    /// объект с масштабом от splitScale раскалывается на splitPieces частей в splitRatio своего размера, и добыча - только то,
    /// что не ушло в них; 0 - добывается целиком
    float splitScale = 0.0f;
    uint splitPieces = 2;
    float splitRatio = 0.65f;

    /// Сколько ударов нужно предметом held в руке (null - голыми руками) со скоростью speed (PlayerInventory::GetHeldToolSpeed)
    /// по объекту с масштабом scale; 0 - так не добыть
    uint GetHits(const ItemDefinition@ held, float speed, float scale) const
    {
        const bool isWithTool = IsTool(held);
        if ((!isWithTool && requiresTool) || (isWithTool && IsTooBig(scale)))
            return 0;

        const uint result = uint(Math::Ceiling(float(hits) * (isSized ? scale : 1.0f) / (isWithTool ? speed : 1.0f)));
        return result < 1 ? 1 : result;
    }

    /// Инструменту не по силам (toolScale)
    bool IsTooBig(float scale) const
    {
        return toolScale > 0.0f && scale > toolScale;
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
        if (!json.LoadLayeredResource("Voidworks/Items/Harvest.json"))
            return;

        JsonValueView@ list = json.View().Get("objects");
        if (list is null || !list.IsValid())
            return;

        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ entry = list.At(i);

            HarvestDefinition definition;
            definition.layer = Json::GetText(entry, "layer");
            definition.id = Json::GetText(entry, "id");
            const uint hits = Json::GetUint(entry, "hits", 1);
            definition.hits = hits < 1 ? 1 : hits;
            definition.prototype = Json::GetText(entry, "prototype");
            definition.replacement = Json::GetText(entry, "replacement");
            definition.regrowth = Math::Max(Json::GetFloat(entry, "regrowth"), 0.0f);
            definition.trunkRadius = Json::GetFloat(entry, "trunkRadius", definition.trunkRadius);
            definition.trunkHeight = Json::GetFloat(entry, "trunkHeight", definition.trunkHeight);
            definition.clearing = Json::GetFloat(entry, "clearing");
            definition.isSoft = Json::GetBool(entry, "soft");
            definition.tool = Json::GetText(entry, "tool");
            definition.sound = Json::GetText(entry, "sound", definition.sound);
            definition.fallSound = Json::GetText(entry, "fallSound");
            definition.requiresTool = Json::GetBool(entry, "requiresTool");
            definition.toolScale = Json::GetFloat(entry, "toolScale");
            definition.isSized = Json::GetBool(entry, "sized");
            if (entry.Has("fireCrack")) {
                JsonValueView@ fire = entry.Get("fireCrack");
                definition.firePrefix = Json::GetText(fire, "prefix");
                definition.fireTime = Json::GetFloat(fire, "time", definition.fireTime);
                definition.fireReach = Json::GetFloat(fire, "reach", definition.fireReach);
            }
            if (entry.Has("split")) {
                JsonValueView@ split = entry.Get("split");
                definition.splitScale = Json::GetFloat(split, "scale");
                definition.splitPieces = Json::GetUint(split, "pieces", 2);
                definition.splitRatio = Json::GetFloat(split, "ratio", definition.splitRatio);
            }

            JsonValueView@ drops = entry.Get("drops");
            if (drops !is null && drops.IsValid()) {
                for (uint j = 0; j < drops.GetCount(); ++j) {
                    JsonValueView@ dropEntry = drops.At(j);

                    HarvestDrop drop;
                    drop.item = Json::GetText(dropEntry, "item");
                    const uint count = Json::GetUint(dropEntry, "count", 1);
                    drop.count = count < 1 ? 1 : count;
                    drop.isFresh = Json::GetBool(dropEntry, "fresh");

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
