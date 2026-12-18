/// Временные состояния предмета, видные игроку: выводятся из метаданных стопки (ItemData), от вида предмета не зависят.
/// Новое состояние - бит, проверка в GetMask и строка в Load; значок badge ложится слоем на любую иконку (ItemIcon.as),
/// слово для подписи выбирает перевод (Game.json: hud.stack, state).

class ItemState
{
    uint bit = 0;
    String id;
    /// пусто - состояние видно без значка
    String badge;
}

namespace ItemStates
{
    const uint HOT = 1;
    const uint WET = 2;

    const String NORMAL = "normal";

    /// Глобальные переменные сбрасываются при перезагрузке скриптов: список собирается заново при первом обращении.
    /// Важное первым: в подписи называется одно
    Vector<ItemState@> states;

    void Load()
    {
        Add(HOT, "hot", "Voidworks/Textures/UI/States/hot.png");
        /// влажность показывает полоска ячейки (SlotsView::ShowStack)
        Add(WET, "wet", "");
    }

    void Add(uint bit, const String&in id, const String&in badge)
    {
        ItemState@ state = ItemState();
        state.bit = bit;
        state.id = id;
        state.badge = badge;
        states.pushBack(state);
    }

    uint GetCount()
    {
        if (states.size() == 0)
            Load();
        return states.size();
    }

    uint GetMask(const ItemData&in data)
    {
        if (data.IsEmpty())
            return 0;
        return (Heat::IsHot(data) ? HOT : 0) | (Drying::IsWet(data) ? WET : 0);
    }

    /// Состояние предмета в подписи
    String GetId(const ItemData&in data)
    {
        const uint mask = GetMask(data);
        for (uint i = 0; i < GetCount(); ++i) {
            if ((mask & states[i].bit) != 0)
                return states[i].id;
        }
        return NORMAL;
    }
}
