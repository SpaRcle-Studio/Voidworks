/// Строка выбора из списка (Prefabs/UI/OptionRow.prefab): стрелки листают значения по кругу, о выборе узнаёт
/// IMenuOptionListener на родителе строки.

interface IMenuOptionListener
{
    void OnMenuOptionChanged(MenuOption@ option);
}

class MenuOption : ScriptBehaviour
{
    private Vector<String> m_values;
    /// -1 - показан текст не из списка (SetCustomValue)
    private int m_index = -1;

    void Awake()
    {
        Component@ receiver = gameObject.GetComponent("Behaviour");
        SetClickReceiver("PreviousButton", receiver, "OnPrevious");
        SetClickReceiver("NextButton", receiver, "OnNext");
    }

    private void SetClickReceiver(const String&in name, Component@ receiver, const String&in method)
    {
        UIButton@ button = Menu::FindButton(gameObject, name);
        if (button !is null)
            button.SetClickReceiver(receiver, method);
    }

    String GetName() const
    {
        return gameObject.GetName();
    }

    int GetIndex() const
    {
        return m_index;
    }

    void SetLabel(const String&in text)
    {
        Menu::SetText(gameObject, "Label", text);
    }

    void SetValues(const Vector<String>&in values, int index)
    {
        m_values = values;
        SetIndex(index);
    }

    void SetIndex(int index)
    {
        m_index = index >= 0 && uint(index) < m_values.size() ? index : -1;
        if (m_index >= 0)
            Menu::SetText(gameObject, "Value", m_values[uint(m_index)]);
    }

    /// Значение, которого нет в списке; стрелки переходят к началу или концу списка
    void SetCustomValue(const String&in text)
    {
        m_index = -1;
        Menu::SetText(gameObject, "Value", text);
    }

    void OnPrevious()
    {
        Step(-1);
    }

    void OnNext()
    {
        Step(1);
    }

    private void Step(int direction)
    {
        const int count = int(m_values.size());
        if (count == 0)
            return;

        if (m_index < 0)
            SetIndex(direction > 0 ? 0 : count - 1);
        else
            SetIndex((m_index + direction + count) % count);

        GameObject@ parent = cast<GameObject>(gameObject.GetParent());
        IMenuOptionListener@ listener;
        if (parent !is null && parent.GetComponent(@listener))
            listener.OnMenuOptionChanged(this);
    }
}
