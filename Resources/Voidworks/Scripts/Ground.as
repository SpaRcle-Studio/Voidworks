/// Материалы грунта: описания из Voidworks/Items/Ground.json по id материала террейна (шейдер плотности тела,
/// Terrain::SampleMaterial). Копание выносит грунт по объёму правки: каждые volume м³ материала дают одну штуку item.
/// Материал твёрже digPower инструмента в руке не копается. Материал насыпанного решает шейдер плотности по месту, поэтому
/// засыпка принимает только главный предмет (первый в drops) материалов под кистью.

class GroundDrop
{
    String item;
    float volume = 1.0f;
}

class GroundMaterial
{
    uint id = 0;
    String name;
    uint hardness = 0;
    /// звук шагов (WorldSounds.as)
    String sound = "dirt";
    Vector<GroundDrop> drops;
}

namespace Ground
{
    /// доля твёрдого грунта под кистью, с которой копание отказывает
    const float HARD_SHARE = 0.5f;
    /// с какой доли материала под кистью его предметом можно засыпать
    const float FILL_SHARE = 0.3f;

    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    Vector<GroundMaterial> materials;
    bool isLoaded = false;

    void Load()
    {
        isLoaded = true;
        materials.clear();

        JsonValue json;
        if (!json.LoadLayeredResource("Voidworks/Items/Ground.json"))
            return;

        JsonValueView@ list = json.View().Get("materials");
        if (list is null || !list.IsValid())
            return;

        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ entry = list.At(i);
            if (!entry.Has("id"))
                continue;

            GroundMaterial material;
            material.id = uint(entry.Get("id").GetInt());
            if (entry.Has("name"))
                material.name = String(entry.Get("name").GetString());
            const int64 hardness = entry.Has("hardness") ? entry.Get("hardness").GetInt() : 0;
            material.hardness = hardness < 0 ? 0 : uint(hardness);
            if (entry.Has("sound"))
                material.sound = String(entry.Get("sound").GetString());

            JsonValueView@ drops = entry.Get("drops");
            if (drops !is null && drops.IsValid()) {
                for (uint j = 0; j < drops.GetCount(); ++j) {
                    JsonValueView@ dropEntry = drops.At(j);

                    GroundDrop drop;
                    drop.item = String(dropEntry.Get("item").GetString());
                    drop.volume = Items::GetFloat(dropEntry, "volume", 1.0f);

                    if (Items::Exists(drop.item) && drop.volume > 0.0f)
                        material.drops.pushBack(drop);
                }
            }

            materials.pushBack(material);
        }
    }

    GroundMaterial@ Find(uint id)
    {
        if (!isLoaded)
            Load();

        for (uint i = 0; i < materials.size(); ++i) {
            if (materials[i].id == id)
                return materials[i];
        }
        return null;
    }

    String GetName(uint id)
    {
        GroundMaterial@ material = Find(id);
        if (material is null || material.name.empty())
            return "" + id;
        return material.name;
    }

    /// Чем засыпать материал; null - ничем
    ItemDefinition@ GetFillItem(uint id)
    {
        GroundMaterial@ material = Find(id);
        ItemDefinition@ definition = material is null || material.drops.size() == 0 ? null : Items::Get(material.drops[0].item);
        return definition !is null && definition.fillVolume > 0.0f ? definition : null;
    }

    /// Сколько м³ грунта сдвигает правка-сфера на ровной поверхности: глубина в центре strength, к краю убывает
    /// до нуля линейно (Terrain::ApplyDeformation)
    float GetEditVolume(float radius, float strength)
    {
        return strength * 3.14159265f * radius * radius / 3.0f;
    }

    /// Доля материалов твёрже power в пробе
    float GetHardShare(const TerrainMaterialSample&in sample, uint power)
    {
        float share = 0.0f;
        for (uint i = 0; i < sample.GetCount(); ++i) {
            GroundMaterial@ material = Find(sample.GetId(i));
            if (material !is null && material.hardness > power)
                share += sample.GetWeightAt(i);
        }
        return share;
    }
}
