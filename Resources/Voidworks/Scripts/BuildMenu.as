/// Список деталей построек (Builder::IsMenuOpen): панель Panel, строки - экземпляры rowPrefab по одной на деталь
/// (Building.as), создаются при первом показе. В строке - название и материалы. ЛКМ по строке выбирает деталь.
/// Hint - подсказка кнопок, пока в руке инструмент строителя, а список закрыт; Shelter под ней - закрыто ли помещение, в
/// котором стоит игрок (ShelterView.as).

class BuildMenu : ScriptBehaviour
{
    String rowPrefab = "Voidworks/Prefabs/UI/CraftRow.prefab";
    /// центр первой строки и нижний отступ от краёв окна: его высота - по числу деталей
    float headerHeight = 58.0f;
    float bottomHeight = 26.0f;
    float rowStep = 38.0f;
    float unselectedOpacity = 0.75f;

    private GameObject@ m_panel;
    private GameObject@ m_hint;
    private GameObject@ m_shelter;
    private Vector<UIButton@> m_buttons;
    private Vector<Sprite@> m_backgrounds;
    /// -1 - еще не выставлялось
    private int m_isShown = -1;
    private int m_isHintShown = -1;
    private int m_isShelterShown = -1;
    private String m_shownShelter;
    private int m_shownSelected = -1;
    /// Knowledge::GetTextRevision, с которой собраны строки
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
        const bool isHintShown = !isShown && Building::IsActive() && !PlayerItems::IsInventoryOpen() && !Menu::IsOpen();
        m_isHintShown = SetShown(m_hint, isHintShown, m_isHintShown);
        UpdateShelter(isHintShown);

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

    private void UpdateShelter(bool isHintShown)
    {
        const String text = isHintShown ? Shelter::GetDescription() : "";
        m_isShelterShown = SetShown(m_shelter, !text.empty(), m_isShelterShown);
        if (text.empty() || text == m_shownShelter)
            return;

        m_shownShelter = text;
        HudRows::SetText(gameObject, "Shelter", text);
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
        if (m_panel !is null && m_buttons.size() == BuildParts::GetMenuCount() && m_shownTexts == Knowledge::GetTextRevision())
            return true;

        m_shownTexts = Knowledge::GetTextRevision();
        @m_panel = gameObject.GetOrCreateChild("Panel");
        @m_hint = gameObject.GetOrCreateChild("Hint");
        @m_shelter = gameObject.GetOrCreateChild("Shelter");
        if (m_panel is null || m_hint is null || m_shelter is null)
            return false;

        const float height = headerHeight + bottomHeight + rowStep * float(BuildParts::GetMenuCount() - 1);
        TransformRect@ panelRect = cast<TransformRect>(m_panel.GetTransform());
        panelRect.SetSize(FVector2(panelRect.GetSizeDelta().x, height));
        TransformRect@ titleRect = cast<TransformRect>(m_panel.GetOrCreateChild("Title").GetTransform());
        titleRect.SetAnchoredPosition(FVector2(0.0f, height * 0.5f - 20.0f));

        m_buttons.clear();
        m_backgrounds.clear();
        for (uint i = 0; i < BuildParts::GetMenuCount(); ++i) {
            BuildPartDefinition@ definition = BuildParts::Get(i);
            GameObject@ object = HudRows::Get(m_panel, rowPrefab, "Part " + definition.id,
                FVector2(0.0f, height * 0.5f - headerHeight - rowStep * float(i)));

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
        m_isShelterShown = -1;
        m_shownShelter = "";
        m_shownSelected = -1;
        return true;
    }
}
