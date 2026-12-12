/// Ячейки с предметами на экране: рюкзак (InventoryHud.as) и открытый блок (BlockHud.as). Ячейка - экземпляр PREFAB.

class SlotsView
{
    private Vector<UIButton@> m_buttons;
    private Vector<TextMesh@> m_names;
    private Vector<TextMesh@> m_notes;
    private Vector<GameObject@> m_highlights;
    /// что показано в ячейках: обновляется только изменившееся
    private Vector<String> m_shownItems;
    private Vector<String> m_shownNotes;
    private Vector<bool> m_shownHighlights;

    uint GetCount() const
    {
        return m_buttons.size();
    }

    void Clear()
    {
        m_buttons.clear();
        m_names.clear();
        m_notes.clear();
        m_highlights.clear();
        m_shownItems.clear();
        m_shownNotes.clear();
        m_shownHighlights.clear();
    }

    /// Ячейка, созданная прежним экземпляром скрипта, находится по имени; иначе создается из префаба
    bool Add(GameObject@ parent, const String&in name, const FVector2&in position)
    {
        GameObject@ slot = GetSlot(parent, name, position);
        UIButton@ button;
        if (slot is null || !slot.GetComponent(@button))
            return false;

        m_buttons.pushBack(button);
        m_names.pushBack(Menu::FindText(slot, "Name"));
        m_notes.pushBack(Menu::FindText(slot, "Count"));
        GameObject@ highlight = slot.GetOrCreateChild("Selected");
        if (highlight !is null)
            highlight.SetEnabled(false);
        m_highlights.pushBack(highlight);

        /// заведомо отличается от показываемого: первый Show заполнит ячейку
        m_shownItems.pushBack("-");
        m_shownNotes.pushBack("-");
        m_shownHighlights.pushBack(false);
        return true;
    }

    private GameObject@ GetSlot(GameObject@ parent, const String&in name, const FVector2&in position)
    {
        GameObject@ slot = parent.GetOrCreateChild(name);
        UIButton@ button;
        if (slot !is null && slot.GetComponent(@button))
            return slot;

        /// GetOrCreateChild создал пустой объект
        if (slot !is null)
            slot.Destroy();

        @slot = cast<GameObject>(parent.GetScene().InstanceFromFile(Path(Slots::PREFAB)));
        if (slot is null)
            return null;

        slot.SetName(name);
        slot.SetLayer("UI");
        if (!slot.MoveToTree(parent)) {
            slot.Destroy();
            return null;
        }

        TransformRect@ rect = cast<TransformRect>(slot.GetTransform());
        if (rect !is null) {
            rect.SetSize(FVector2(Slots::SIZE, Slots::SIZE));
            rect.SetAnchoredPosition(position);
            rect.localPriority = 1;
        }
        return slot;
    }

    /// Ячейка под курсором, -1 - нет
    int FindHovered() const
    {
        for (uint i = 0; i < m_buttons.size(); ++i) {
            const UIControlState state = m_buttons[i].GetState();
            if (state == UIControlState::Hovered || state == UIControlState::Pressed)
                return int(i);
        }
        return -1;
    }

    /// note - в углу ячейки: число или ход обработки
    void Show(uint slot, const String&in item, const String&in note, bool isHighlighted)
    {
        if (!(m_shownItems[slot] == item)) {
            m_shownItems[slot] = item;
            if (m_names[slot] !is null)
                m_names[slot].SetTextId(item.empty() ? "" : Items::GetShortNameId(item));
        }

        if (!(m_shownNotes[slot] == note)) {
            m_shownNotes[slot] = note;
            if (m_notes[slot] !is null)
                m_notes[slot].text = note;
        }

        if (m_shownHighlights[slot] != isHighlighted) {
            m_shownHighlights[slot] = isHighlighted;
            if (m_highlights[slot] !is null)
                m_highlights[slot].SetEnabled(isHighlighted);
        }
    }
}

namespace Slots
{
    const String PREFAB = "Voidworks/Prefabs/UI/InventorySlot.prefab";
    const float SIZE = 64.0f;
    const float STEP = 70.0f;

    /// Центр ячейки index в сетке из columns столбцов и rows строк вокруг начала координат родителя
    FVector2 GetPosition(uint index, uint columns, uint rows)
    {
        return FVector2(STEP * (float(index % columns) - float(columns - 1) * 0.5f), STEP * (float(rows - 1) * 0.5f - float(index / columns)));
    }

    String DescribeCount(uint count)
    {
        return count > 1 ? "" + count : "";
    }

    /// Изношенный инструмент - остаток прочности, иначе число
    String Describe(const String&in item, uint count, const ItemData@ data)
    {
        const String wearNote = data is null ? "" : Items::DescribeWear(item, data);
        return wearNote.empty() ? DescribeCount(count) : wearNote;
    }
}
