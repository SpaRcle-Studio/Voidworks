/// Список деталей построек (Builder::IsMenuOpen): панель Panel, строки - экземпляры rowPrefab по одной на деталь
/// (Building.as), создаются при первом показе. В строке - название и материалы. ЛКМ по строке выбирает деталь.
/// Hint - подсказка кнопок, пока в руке инструмент строителя, а список закрыт.

class BuildMenu : ScriptBehaviour
{
    String rowPrefab = "Voidworks/Prefabs/UI/CraftRow.prefab";
    float firstRowY = 186.0f;
    float rowStep = 39.0f;
    float unselectedOpacity = 0.75f;

    private GameObject@ m_panel;
    private GameObject@ m_hint;
    private Vector<UIButton@> m_buttons;
    private Vector<Sprite@> m_backgrounds;
    /// -1 - еще не выставлялось
    private int m_isShown = -1;
    private int m_isHintShown = -1;
    private int m_shownSelected = -1;
    /// Localization::GetRevision, с которой собраны строки
    private uint m_shownTexts = 0;

    void Awake()
    {
        /// хендлы на нативные объекты после перезагрузки скриптов null - строки находятся заново по именам
        @m_panel = null;
        m_buttons.clear();
        m_backgrounds.clear();
    }

    void Update(float dt)
    {
        if (!EnsureRows())
            return;

        const bool isShown = Building::IsMenuOpen();
        m_isShown = SetShown(m_panel, isShown, m_isShown);
        m_isHintShown = SetShown(m_hint, !isShown && Building::IsActive() && !PlayerItems::IsInventoryOpen() && !Menu::IsOpen(), m_isHintShown);

        if (!isShown)
            return;

        const int selected = int(Building::local.GetSelected());
        if (selected != m_shownSelected) {
            m_shownSelected = selected;
            for (uint i = 0; i < m_backgrounds.size(); ++i) {
                if (m_backgrounds[i] !is null)
                    m_backgrounds[i].SetSubtreeOpacity(int(i) == selected ? 1.0f : unselectedOpacity);
            }
        }

        if (!Input::Instance().GetMouseDown(MouseCode::MouseLeft))
            return;

        for (uint i = 0; i < m_buttons.size(); ++i) {
            const UIControlState buttonState = m_buttons[i].GetState();
            if (buttonState == UIControlState::Hovered || buttonState == UIControlState::Pressed) {
                Building::local.Select(i);
                return;
            }
        }
    }

    private int SetShown(GameObject@ object, bool isShown, int wasShown)
    {
        const int state = isShown ? 1 : 0;
        if (state != wasShown)
            object.SetEnabled(isShown);
        return state;
    }

    private bool EnsureRows()
    {
        if (m_panel !is null && m_buttons.size() == BuildParts::GetCount() && m_shownTexts == Localization::GetRevision())
            return true;

        m_shownTexts = Localization::GetRevision();
        @m_panel = gameObject.GetOrCreateChild("Panel");
        @m_hint = gameObject.GetOrCreateChild("Hint");
        if (m_panel is null || m_hint is null)
            return false;

        m_buttons.clear();
        m_backgrounds.clear();
        for (uint i = 0; i < BuildParts::GetCount(); ++i) {
            BuildPartDefinition@ definition = BuildParts::Get(i);
            GameObject@ object = HudRows::Get(m_panel, rowPrefab, "Part " + definition.id, FVector2(0.0f, firstRowY - rowStep * float(i)));

            UIButton@ button;
            Sprite@ background;
            if (object is null || !object.GetComponent(@button)) {
                m_buttons.clear();
                m_backgrounds.clear();
                return false;
            }
            object.GetComponent(@background);

            HudRows::SetTextId(object, "Name", definition.GetNameId());
            HudRows::SetText(object, "Cost", definition.DescribeMaterials());
            m_buttons.pushBack(button);
            m_backgrounds.pushBack(background);
        }

        m_isShown = -1;
        m_isHintShown = -1;
        m_shownSelected = -1;
        return true;
    }
}
