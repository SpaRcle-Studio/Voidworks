/// Подсказка у предмета под курсором: название и свойства. Показывается, пока её просят каждый кадр (Tooltip::Show),
/// над элементом, к которому относится, и не выходит за экран.

namespace Tooltip
{
    /// Выставляет ItemTooltip каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    ItemTooltip@ view;

    void Show(TransformRect@ target, const String&in title, const String&in text)
    {
        if (view !is null && target !is null)
            view.Show(target, title, text);
    }

    void ShowItem(TransformRect@ target, const String&in item, const ItemData&in data)
    {
        Show(target, Localization::Get(Items::GetNameId(item)), String::Join(Items::DescribeProperties(item, data), "\n"));
    }
}

class ItemTooltip : ScriptBehaviour
{
    float padding = 10.0f;
    float titleHeight = 20.0f;
    /// зазор между элементом и подсказкой
    float distance = 8.0f;
    float minWidth = 80.0f;

    private GameObject@ m_panel;
    private TransformRect@ m_rect;
    private TransformRect@ m_root;
    private TextMesh@ m_title;
    private TextMesh@ m_text;

    private TransformRect@ m_target;
    private String m_shownTitle;
    private String m_shownText;
    private bool m_isRequested = false;
    private bool m_isShown = true;

    void Awake()
    {
        @m_panel = null;
        @m_target = null;
    }

    void OnDestroy()
    {
        if (Tooltip::view is this)
            @Tooltip::view = null;
    }

    void Show(TransformRect@ target, const String&in title, const String&in text)
    {
        if (!EnsureLayout())
            return;

        @m_target = target;
        m_isRequested = true;
        if (!(m_shownTitle == title)) {
            m_shownTitle = title;
            m_title.text = title;
        }
        if (!(m_shownText == text)) {
            m_shownText = text;
            m_text.text = text;
        }
    }

    void Update(float dt)
    {
        @Tooltip::view = this;
        if (!EnsureLayout())
            return;

        if (m_isRequested != m_isShown) {
            m_isShown = m_isRequested;
            m_panel.SetEnabled(m_isShown);
        }
        if (m_isRequested)
            Place();

        m_isRequested = false;
        @m_target = null;
    }

    private void Place()
    {
        const float textHeight = m_shownText.empty() ? 0.0f : m_text.GetPreferredHeight() + 4.0f;
        const float textWidth = m_shownText.empty() ? 0.0f : m_text.GetPreferredWidth();
        const FVector2 size(Math::Max(Math::Max(m_title.GetPreferredWidth(), textWidth), minWidth) + padding * 2.0f,
            titleHeight + textHeight + padding * 2.0f);

        /// layoutRect - в общих координатах холста, x и y - левый нижний угол
        const FRect screen = m_root.layoutRect;
        const FRect target = m_target.layoutRect;
        const float centerX = target.x + target.w * 0.5f - screen.x - screen.w * 0.5f;
        const float centerY = target.y + target.h * 0.5f - screen.y - screen.h * 0.5f;

        const float limitX = Math::Max((screen.w - size.x) * 0.5f, 0.0f);
        const float shift = (target.h + size.y) * 0.5f + distance;
        const bool isAbove = centerY + shift + size.y * 0.5f < screen.h * 0.5f;
        m_rect.SetSize(size);
        m_rect.SetAnchoredPosition(FVector2(Math::Clamp(centerX, -limitX, limitX), isAbove ? centerY + shift : centerY - shift));
    }

    private bool EnsureLayout()
    {
        if (m_panel !is null)
            return true;

        GameObject@ panel = gameObject.GetOrCreateChild("Panel");
        if (panel is null)
            return false;

        @m_root = cast<TransformRect>(gameObject.GetTransform());
        @m_rect = cast<TransformRect>(panel.GetTransform());
        @m_title = Menu::FindText(panel, "Title");
        @m_text = Menu::FindText(panel, "Text");
        if (m_root is null || m_rect is null || m_title is null || m_text is null)
            return false;

        @m_panel = panel;
        m_shownTitle = "";
        m_shownText = "";
        m_title.text = "";
        m_text.text = "";
        m_isShown = true;
        return true;
    }
}
