/// Ячейки с предметами на экране: рюкзак (InventoryHud.as), открытый блок (BlockHud.as) и список изготовления
/// (CraftingHud.as). Ячейка - экземпляр PREFAB: иконка предмета (ItemIcon.as, без неё - название), число и полоска прочности.

/// Одна ячейка и то, что в ней показано: обновляется только изменившееся
class SlotView
{
    UIButton@ button;
    private ItemIcon m_icon;
    private Sprite@ m_background;
    private TextMesh@ m_name;
    private TextMesh@ m_note;
    private GameObject@ m_highlight;
    private GameObject@ m_wear;
    private Sprite@ m_wearFill;
    private TransformRect@ m_wearRect;
    private RectAnchors m_wearAnchors;

    private String m_shownItem;
    private String m_shownNote;
    private bool m_isHighlightShown = false;
    private bool m_isWearShown = false;
    private String m_shownBarMaterial;
    private float m_shownWear = -1.0f;
    private float m_shownOpacity = 1.0f;

    /// false - это не экземпляр Slots::PREFAB
    bool Initialize(GameObject@ slot)
    {
        if (slot is null || !slot.GetComponent(@button))
            return false;

        slot.GetComponent(@m_background);
        @m_name = Menu::FindText(slot, "Name");
        @m_note = Menu::FindText(slot, "Count");
        @m_highlight = slot.GetOrCreateChild("Selected");
        @m_wear = slot.GetOrCreateChild("Wear");
        if (m_name is null || m_note is null || m_highlight is null || m_wear is null || !m_icon.Initialize(slot))
            return false;

        GameObject@ fill = m_wear.GetOrCreateChild("Fill");
        if (fill !is null) {
            fill.GetComponent(@m_wearFill);
            @m_wearRect = cast<TransformRect>(fill.GetTransform());
        }

        m_highlight.SetEnabled(false);
        m_wear.SetEnabled(false);
        m_name.SetTextId("");
        m_name.text = "";
        m_note.text = "";
        return true;
    }

    /// wear - доля оставшейся прочности, а у сырого (isMoisture) - влажность; 1 - полоски нет
    void Show(const String&in item, const ItemData&in data, const String&in note, float wear, bool isHighlighted, bool isMoisture = false)
    {
        const bool hasIcon = m_icon.Show(item, data);
        if (!(m_shownItem == item)) {
            m_shownItem = item;
            m_name.SetTextId(item.empty() || hasIcon ? "" : Items::GetShortNameId(item));
        }

        if (!(m_shownNote == note)) {
            m_shownNote = note;
            m_note.text = note;
        }

        if (m_isHighlightShown != isHighlighted) {
            m_isHighlightShown = isHighlighted;
            m_highlight.SetEnabled(isHighlighted);
        }

        ShowBar(wear, isMoisture ? Slots::MOISTURE_MATERIAL : (wear < Slots::LOW_WEAR ? Slots::LOW_WEAR_MATERIAL : Slots::WEAR_MATERIAL));
    }

    private void ShowBar(float wear, const String&in material)
    {
        const bool isShown = wear < 1.0f;
        if (m_isWearShown != isShown) {
            m_isWearShown = isShown;
            m_wear.SetEnabled(isShown);
        }
        if (!isShown || m_wearRect is null)
            return;

        if (!(m_shownBarMaterial == material) && m_wearFill !is null) {
            m_shownBarMaterial = material;
            m_wearFill.SetMaterial(Path(material));
        }
        if (Math::Abs(wear - m_shownWear) < 0.005f)
            return;

        m_shownWear = wear;
        m_wearAnchors.min = FVector2(0.0f, 0.0f);
        m_wearAnchors.max = FVector2(Math::Clamp(wear, 0.04f, 1.0f), 1.0f);
        m_wearRect.anchors = m_wearAnchors;
    }

    void SetOpacity(float opacity)
    {
        if (m_background is null || Math::Abs(opacity - m_shownOpacity) < 0.01f)
            return;

        m_shownOpacity = opacity;
        m_background.SetSubtreeOpacity(opacity);
    }

    void SetShown(bool isShown)
    {
        GameObject@ object = button.GetGameObject();
        if (object.IsEnabled() != isShown)
            object.SetEnabled(isShown);
    }

    bool IsShown() const
    {
        return button.GetGameObject().IsEnabled();
    }

    TransformRect@ GetRect()
    {
        return cast<TransformRect>(button.GetGameObject().GetTransform());
    }
}

class SlotsView
{
    private Vector<SlotView@> m_slots;

    uint GetCount() const
    {
        return m_slots.size();
    }

    void Clear()
    {
        m_slots.clear();
    }

    /// Ячейка, созданная прежним экземпляром скрипта, находится по имени; иначе создается из префаба
    bool Add(GameObject@ parent, const String&in name, const FVector2&in position)
    {
        GameObject@ object = HudRows::Get(parent, Slots::PREFAB, name, position);
        SlotView@ slot = SlotView();
        if (!slot.Initialize(object))
            return false;

        slot.SetShown(true);
        m_slots.pushBack(slot);
        return true;
    }

    /// Ровно count ячеек сетки по columns в строке, лишние прячутся
    void Arrange(GameObject@ parent, uint count, uint columns)
    {
        const uint rows = (count + columns - 1) / columns;
        for (uint i = m_slots.size(); i < count; ++i) {
            if (!Add(parent, "Slot " + i, FVector2(0.0f, 0.0f)))
                return;
        }
        for (uint i = 0; i < m_slots.size(); ++i) {
            m_slots[i].SetShown(i < count);
            if (i < count)
                m_slots[i].GetRect().SetAnchoredPosition(Slots::GetPosition(i, columns, rows));
        }
    }

    /// null - нет такой ячейки
    SlotView@ Get(uint slot)
    {
        if (slot >= m_slots.size())
            return null;
        return m_slots[slot];
    }

    /// -1 - нет. Под курсором ячейка Hovered, а без неё - Pressed: ячейка, над которой зажали кнопку, остаётся Pressed,
    /// и когда курсор уже над другой
    int Find(UIControlState state) const
    {
        for (uint i = 0; i < m_slots.size(); ++i) {
            if (m_slots[i].button.GetState() == state && m_slots[i].IsShown())
                return int(i);
        }
        return -1;
    }

    /// Стопка ячейки slot (Blocks::FIRST_SLOT + i у блока) с учётом взятого мышью. note пусто - число или сколько налито
    void ShowStack(uint index, int slot, const ItemStack@ stack, bool isHighlighted, const String&in note = "")
    {
        String item;
        uint count = 0;
        InventoryHand@ hand = InventoryPick::hand;
        if (hand !is null)
            hand.GetShown(slot, stack, item, count);
        else if (stack !is null) {
            item = stack.item;
            count = stack.count;
        }
        isHighlighted = isHighlighted || (hand !is null && hand.IsDraggedOver(slot));

        /// в пустую ячейку под курсором ляжет взятое
        const bool isOwn = stack !is null && count > 0 && stack.item == item;
        const ItemStack@ shown = isOwn ? stack : (count > 0 && hand !is null ? hand.GetSource() : null);
        if (shown is null) {
            m_slots[index].Show(item, Items::NO_DATA, note.empty() ? Slots::DescribeCount(count) : note, 1.0f, isHighlighted);
            return;
        }

        const float moisture = Drying::GetMoisture(shown.data);
        const String fill = note.empty() ? Cooking::DescribeFill(item, shown.data) : note;
        m_slots[index].Show(item, shown.data, fill.empty() ? Slots::DescribeCount(count) : fill,
            moisture > 0.0f ? Math::Min(moisture, 0.999f) : Slots::GetWear(item, shown.data), isHighlighted, moisture > 0.0f);
    }
}

namespace Slots
{
    const String PREFAB = "Voidworks/Prefabs/UI/InventorySlot.prefab";
    const String WEAR_MATERIAL = "Voidworks/Materials/UI/Vitals/Hunger.mat";
    const String LOW_WEAR_MATERIAL = "Voidworks/Materials/UI/Vitals/Health.mat";
    const String MOISTURE_MATERIAL = "Voidworks/Materials/UI/Vitals/Thirst.mat";
    const float LOW_WEAR = 0.25f;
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

    /// Доля оставшейся прочности, 1 - предмет не изношен или не ломается
    float GetWear(const String&in item, const ItemData&in data)
    {
        const int64 wear = data.IsEmpty() ? 0 : data.GetInteger(ItemKeys::WEAR);
        if (wear <= 0)
            return 1.0f;

        ItemDefinition@ definition = Items::Get(item);
        if (definition is null || definition.durability == 0)
            return 1.0f;
        return Math::Clamp(1.0f - float(wear) / float(Items::GetDurability(definition, data)), 0.0f, 0.999f);
    }
}
