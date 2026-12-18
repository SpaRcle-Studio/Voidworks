/// Метаданные предметов: то, чем экземпляры одного предмета отличаются друг от друга, и стопка с ними.

/// Ключи ItemData
namespace ItemKeys
{
    /// сколько применений инструмента уже потрачено (Items.json: durability)
    const String WEAR = "wear";
    /// скорость и прочность сколотой вещи, % от описания (KnapShapes.as); нет свойства - 100
    const String SHARPNESS = "sharpness";
    const String TOUGHNESS = "toughness";
    /// форма сколотой (KnapForms.as) или вылепленной (PotteryForms.as) вещи
    const String FORM = "form";
    /// вылепленный сосуд: ровность, % (PotteryQuality), и сколько входит, мл
    const String EVENNESS = "evenness";
    const String CAPACITY = "capacity";
    /// влажность, 0..Drying::FULL
    const String MOISTURE = "moisture";
    /// когда остынет, игровое время в миллисекундах (Heat.as)
    const String HEAT = "heat";
    /// что налито или лежит в посуде (Contents.as) и сколько глотков или порций осталось; нет свойства SERVINGS - полная
    const String CONTENT = "content";
    const String SERVINGS = "servings";
    /// куски еды через пробел (Cooking.as)
    const String PIECES = "pieces";
    /// на сколько порций поделена еда PIECES, если блюдо зачерпнули из котелка (Vessels::Ladle)
    const String SHARE = "share";

    /// Не мешает складывать стопки: у общей - среднее по числу штук
    bool IsAveraged(const String&in key)
    {
        return key == MOISTURE || key == HEAT;
    }

    /// Принадлежит самой вещи, а не её содержимому и состоянию
    bool IsOwn(const String&in key)
    {
        return key == FORM || key == EVENNESS || key == CAPACITY;
    }
}

class ItemProperty
{
    String key;
    int64 integer = 0;
    String text;
}

/// Метаданные экземпляра предмета: свойства по ключам (ItemKeys), у описания предмета их нет.
/// Хранятся и передаются по сети вместе со стопкой; складываются стопки, у которых равны все свойства, кроме усредняемых
/// (ItemKeys::IsAveraged)
class ItemData
{
    Vector<ItemProperty> properties;

    bool IsEmpty() const
    {
        return properties.size() == 0;
    }

    void Clear()
    {
        properties.clear();
    }

    bool Has(const String&in key) const
    {
        return Find(key) >= 0;
    }

    int64 GetInteger(const String&in key, int64 fallback = 0) const
    {
        const int index = Find(key);
        return index < 0 ? fallback : properties[uint(index)].integer;
    }

    void SetInteger(const String&in key, int64 value)
    {
        properties[Ensure(key)].integer = value;
    }

    /// пусто - нет свойства
    String GetText(const String&in key) const
    {
        const int index = Find(key);
        return index < 0 ? "" : properties[uint(index)].text;
    }

    void SetText(const String&in key, const String&in value)
    {
        properties[Ensure(key)].text = value;
    }

    void Remove(const String&in key)
    {
        const int index = Find(key);
        if (index >= 0)
            properties.erase(uint(index));
    }

    /// Вещь та же, но её содержимое и состояние сменились (сосуд обожгли, наполнили, опустошили): остаются её собственные
    /// свойства
    void KeepOwn()
    {
        for (uint i = properties.size(); i > 0; --i) {
            if (!ItemKeys::IsOwn(properties[i - 1].key))
                properties.erase(i - 1);
        }
    }

    /// Стопки можно сложить: сырое с сухим не смешивается. Порядок свойств не важен
    bool CanMerge(const ItemData&in other) const
    {
        return Drying::IsWet(this) == Drying::IsWet(other) && HasAll(other) && other.HasAll(this);
    }

    /// Все неусредняемые свойства other есть и здесь
    bool HasAll(const ItemData&in other) const
    {
        for (uint i = 0; i < other.properties.size(); ++i) {
            if (ItemKeys::IsAveraged(other.properties[i].key))
                continue;

            const int index = Find(other.properties[i].key);
            if (index < 0 || properties[uint(index)].integer != other.properties[i].integer
                || !(properties[uint(index)].text == other.properties[i].text))
                return false;
        }
        return true;
    }

    /// К стопке из count штук добавлено added штук с метаданными other
    void Merge(uint count, const ItemData&in other, uint added)
    {
        if (count == 0) {
            properties = other.properties;
            return;
        }

        for (uint i = properties.size(); i > 0; --i) {
            const String key = properties[i - 1].key;
            if (ItemKeys::IsAveraged(key) && !other.Has(key))
                Average(key, count, 0, added);
        }
        for (uint i = 0; i < other.properties.size(); ++i) {
            if (ItemKeys::IsAveraged(other.properties[i].key))
                Average(other.properties[i].key, count, other.properties[i].integer, added);
        }
    }

    private void Average(const String&in key, uint count, int64 value, uint added)
    {
        /// остывшее остыло сейчас, а не в начале мира
        const int64 least = key == ItemKeys::HEAT ? int64(GameClock::Instance().GetTime() * 1000.0) : 0;
        int64 own = GetInteger(key);
        own = own > least ? own : least;
        value = value > least ? value : least;

        const int64 result = (own * int64(count) + value * int64(added)) / int64(count + added);
        if (result > least)
            SetInteger(key, result);
        else
            Remove(key);
    }

    /// -1 - нет свойства
    int Find(const String&in key) const
    {
        for (uint i = 0; i < properties.size(); ++i) {
            if (properties[i].key == key)
                return int(i);
        }
        return -1;
    }

    private uint Ensure(const String&in key)
    {
        const int index = Find(key);
        if (index >= 0)
            return uint(index);

        ItemProperty property;
        property.key = key;
        properties.pushBack(property);
        return properties.size() - 1;
    }
}

class ItemStack
{
    /// id описания, пусто - ячейка пуста. Описания может и не быть (Items::missing): такой предмет хранится как есть
    String item;
    uint count = 0;
    ItemData data;

    bool IsEmpty() const
    {
        return count == 0;
    }

    void Clear()
    {
        item = "";
        count = 0;
        data.Clear();
    }

    /// Можно израсходовать как предмет id: посуда с содержимым - нет
    bool IsSpare(const String&in id) const
    {
        return item == id && Contents::IsEmpty(data);
    }
}
