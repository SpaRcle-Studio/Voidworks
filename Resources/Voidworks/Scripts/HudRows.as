/// Строки списков, которые создаются из префаба детьми панели (изготовление, журнал, детали построек), и ячейки предметов

/// Строка с кнопкой в корне и иконкой предмета
class HudRow
{
    GameObject@ object;
    UIButton@ button;
    ItemIcon icon;

    /// false - префаб не загрузился или он не такой
    bool Create(GameObject@ panel, const String&in prefab, const String&in name, const FVector2&in position)
    {
        @object = HudRows::Get(panel, prefab, name, position);
        return object !is null && object.GetComponent(@button) && icon.Initialize(object);
    }

    void SetShown(bool isShown)
    {
        if (object.IsEnabled() != isShown)
            object.SetEnabled(isShown);
    }
}

/// Прокрутка списка колесом и полосой: first - первая видная строка, last - первая строка в самом низу, visible - сколько
/// строк видно
class HudScroll
{
    uint first = 0;

    private UIScrollBar@ m_bar;
    private float m_value = 0.0f;

    void Initialize(UIScrollBar@ bar)
    {
        @m_bar = bar;
        m_value = 0.0f;
    }

    /// true - строка сменилась
    bool HandleWheel(uint last)
    {
        const float scroll = Input::Instance().GetMouseScroll().y;
        if (scroll > 0.0f && first > 0)
            --first;
        else if (scroll < 0.0f && first < last)
            ++first;
        else
            return false;
        return true;
    }

    /// Полосу двигают и мышью: её значение, отличное от выставленного здесь, выбирает строку. isChanged - список
    /// изменился. true - строка сменилась
    bool Update(uint last, uint visible, bool isChanged)
    {
        GameObject@ object = m_bar.GetGameObject();
        if (object.IsEnabled() != (last > 0))
            object.SetEnabled(last > 0);

        const uint before = first;
        if (last > 0 && Math::Abs(m_bar.GetValue() - m_value) > 0.001f) {
            m_value = m_bar.GetValue();
            first = uint(m_value * float(last) + 0.5f);
            return first != before;
        }

        first = Items::Min(first, last);
        const bool isMoved = first != before;
        if ((!isChanged && !isMoved) || last == 0)
            return isMoved;

        if (uint(m_value * float(last) + 0.5f) != first) {
            m_value = float(first) / float(last);
            m_bar.SetValue(m_value);
        }
        m_bar.SetSize(float(visible) / float(last + visible));
        return isMoved;
    }
}

namespace HudRows
{
    /// Строка, созданная прежним экземпляром скрипта, находится по имени; иначе создается из prefab
    GameObject@ Get(GameObject@ panel, const String&in prefab, const String&in name, const FVector2&in position)
    {
        GameObject@ object = Prefabs::GetOrInstance(panel, prefab, name, "UI", "UIButton");
        TransformRect@ rect = object is null ? null : cast<TransformRect>(object.GetTransform());
        if (rect !is null) {
            rect.SetAnchoredPosition(position);
            rect.localPriority = 1;
        }
        return object;
    }

    bool IsHovered(const UIButton@ button)
    {
        const UIControlState state = button.GetState();
        return state == UIControlState::Hovered || state == UIControlState::Pressed;
    }

    void SetText(GameObject@ row, const String&in name, const String&in text)
    {
        GameObject@ child = row.GetOrCreateChild(name);
        TextMesh@ mesh;
        if (child !is null && child.GetComponent(@mesh))
            mesh.text = text;
    }

    /// Сообщение локализации: текст сам меняется вместе с языком
    void SetTextId(GameObject@ row, const String&in name, const String&in id)
    {
        GameObject@ child = row.GetOrCreateChild(name);
        TextMesh@ mesh;
        if (child !is null && child.GetComponent(@mesh))
            mesh.SetTextId(id);
    }
}
