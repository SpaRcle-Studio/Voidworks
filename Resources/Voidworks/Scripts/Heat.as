/// Температура предметов (ItemKeys::HEAT): хранится игровое время, когда предмет остынет. Остывает он равномерно, поэтому
/// среднее этого времени у слитых стопок - точное среднее их температур, а пересчитывать её по таймеру не нужно.
/// Нагревает камера печи (Blocks.as). Горячее нельзя долго держать при себе (PlayerVitals.as): его кладут остыть.

namespace Heat
{
    /// градусы в секунду игрового времени
    const float COOLING = 3.0f;
    /// с этой температуры предмет обжигает и подписан как горячий
    const float HOT = 120.0f;
    /// сырая глина с такой влажностью при такой температуре трескается (Processes.json: wetOutput)
    const float CRACK_MOISTURE = 0.05f;
    const float CRACK_TEMPERATURE = 130.0f;

    /// градусы; now - игровое время, секунды
    float Get(const ItemData&in data, double now)
    {
        const double left = data.IsEmpty() ? 0.0 : double(data.GetInteger(ItemKeys::HEAT)) / 1000.0 - now;
        return left <= 0.0 ? Furnaces::AMBIENT : Furnaces::AMBIENT + float(left) * COOLING;
    }

    float Get(const ItemData&in data)
    {
        return data.IsEmpty() ? Furnaces::AMBIENT : Get(data, GameClock::Instance().GetTime());
    }

    void Set(ItemData& data, float temperature, double now)
    {
        if (temperature > Furnaces::AMBIENT + 1.0f)
            data.SetInteger(ItemKeys::HEAT, int64((now + double((temperature - Furnaces::AMBIENT) / COOLING)) * 1000.0));
        else
            data.Remove(ItemKeys::HEAT);
    }

    bool IsHot(const ItemData&in data)
    {
        return Get(data) > HOT;
    }
}
