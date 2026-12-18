/// Чтение необязательных полей описаний (Items.json, Parts.json и другие): нет поля - остаётся fallback

namespace Json
{
    float GetFloat(JsonValueView@ entry, const String&in key, float fallback = 0.0f)
    {
        return entry.Has(key) ? float(entry.Get(key).GetNumber()) : fallback;
    }

    /// Отрицательное число - 0
    uint GetUint(JsonValueView@ entry, const String&in key, uint fallback = 0)
    {
        if (!entry.Has(key))
            return fallback;
        const int64 value = entry.Get(key).GetInt();
        return value < 0 ? 0 : uint(value);
    }

    bool GetBool(JsonValueView@ entry, const String&in key)
    {
        return entry.Has(key) && entry.Get(key).GetBool();
    }

    String GetText(JsonValueView@ entry, const String&in key, const String&in fallback = "")
    {
        return entry.Has(key) ? String(entry.Get(key).GetString()) : fallback;
    }

    /// Массив из трёх чисел
    FVector3 GetVector(JsonValueView@ entry, const String&in key, const FVector3&in fallback = FVector3(0.0f, 0.0f, 0.0f))
    {
        if (!entry.Has(key) || entry.Get(key).GetCount() != 3)
            return fallback;

        JsonValueView@ list = entry.Get(key);
        return FVector3(float(list.At(0).GetNumber()), float(list.At(1).GetNumber()), float(list.At(2).GetNumber()));
    }

    Vector<String> GetTexts(JsonValueView@ entry, const String&in key)
    {
        Vector<String> result;
        if (!entry.Has(key))
            return result;

        JsonValueView@ list = entry.Get(key);
        for (uint i = 0; i < list.GetCount(); ++i)
            result.pushBack(String(list.At(i).GetString()));
        return result;
    }
}
