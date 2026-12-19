/// Влажность дров (ItemKeys::MOISTURE): у свежесрубленного дерева полная (Harvest.json: fresh). Items.json: drying - за сколько
/// секунд игрового времени предмет высыхает в поленнице под крышей.
/// Сырое горит недолго и без жара, погасший огонь от него не разгорается.
/// Сохнет то, что лежит у горящего огня, в поленнице (Parts.json: isDrying) и в камере горячей печи (Blocks.as), но не в
/// рюкзаке и не в сундуке. Влажность меняет сервер, стопки при слиянии её усредняют (ItemData::Merge).

namespace Drying
{
    /// полная влажность в ItemKeys::MOISTURE
    const int64 FULL = 1000000;
    /// во сколько раз быстрее, чем под крышей
    const float FIRE_SPEED = 8.0f;
    const float FURNACE_SPEED = 4.0f;
    const float CHAMBER_SPEED = 20.0f;
    const float OPEN_SPEED = 0.25f;
    /// с влажностью выше этой огонь не разжечь
    const float WET = 0.5f;
    /// доли времени горения и жара, которые отнимает полная влажность
    const float FUEL_LOSS = 0.6f;
    const float HEAT_LOSS = 0.4f;
    /// на таком расстоянии от огня поленница сохнет быстрее, м
    const float FURNACE_DISTANCE = 2.5f;
    /// лежащее сохнет у огня ближе этой доли его heatRadius
    const float FIRE_REACH = 0.6f;

    /// 0..1
    float GetMoisture(const ItemData&in data)
    {
        return data.IsEmpty() ? 0.0f : float(data.GetInteger(ItemKeys::MOISTURE)) / float(FULL);
    }

    bool IsWet(const ItemData&in data)
    {
        return GetMoisture(data) > WET;
    }

    /// Влажность бревна, пролежавшего в постройке seconds
    ItemData GetBuiltData(const String&in item, double seconds)
    {
        ItemData data;
        ItemDefinition@ definition = Items::Get(item);
        if (definition is null || definition.drying <= 0.0f || seconds >= double(definition.drying))
            return data;

        data.SetInteger(ItemKeys::MOISTURE, int64(double(FULL) * (1.0 - Math::Max(seconds, 0.0) / double(definition.drying))));
        return data;
    }

    void MakeFresh(ItemData& data)
    {
        data.SetInteger(ItemKeys::MOISTURE, FULL);
    }

    /// false - предмет и так сухой или его описания нет: состояние неизвестного предмета не меняется
    bool Dry(const String&in item, ItemData& data, float seconds)
    {
        const int64 moisture = data.IsEmpty() ? 0 : data.GetInteger(ItemKeys::MOISTURE);
        if (moisture <= 0 || !Items::Exists(item))
            return false;

        ItemDefinition@ definition = Items::Get(item);
        const int64 left = definition is null || definition.drying <= 0.0f ? 0 : moisture - int64(float(FULL) * seconds / definition.drying);
        if (left > 0)
            data.SetInteger(ItemKeys::MOISTURE, left);
        else
            data.Remove(ItemKeys::MOISTURE);
        return true;
    }
}

/// Ход высыхания на сервере
class DryingServer
{
    /// шаг игрового времени и пауза между проверками, секунды
    private double m_step = 20.0;
    private float m_interval = 1.0f;
    private float m_timer = 0.0f;
    private double m_time = -1.0;

    void Clear()
    {
        m_time = -1.0;
    }

    void Update(NetworkSession@ session, ItemsServer@ items, BuildServer@ building, float dt)
    {
        m_timer -= dt;
        if (m_timer > 0.0f)
            return;
        m_timer = m_interval;

        const double now = GameClock::Instance().GetTime();
        if (m_time < 0.0 || now < m_time) {
            m_time = now;
            return;
        }
        if (now - m_time < m_step)
            return;

        building.Dry(session, items, m_time, now);
        m_time = now;
    }
}
