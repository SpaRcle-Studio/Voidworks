/// Список полученных предметов справа от прицела: добыча, подбор, разборка (ItemReceived). Повторный предмет прибавляется
/// к своей строке. Текст - дочерний объект List.

namespace Loot
{
    /// Выставляет LootHud каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    LootHud@ hud;

    void Add(const String&in item, uint count)
    {
        if (hud !is null)
            hud.Add(item, count);
    }
}

class LootLine
{
    String item;
    uint count = 0;
    float timeLeft = 0.0f;
}

class LootHud : ScriptBehaviour
{
    /// сколько секунд видна строка
    float lifetime = 4.0f;
    uint maxLines = 6;

    private GameObject@ m_list;
    private Vector<LootLine> m_lines;
    private bool m_isDirty = true;

    void Awake()
    {
        @m_list = null;
        @Loot::hud = this;
    }

    void OnDestroy()
    {
        if (Loot::hud is this)
            @Loot::hud = null;
    }

    void Add(const String&in item, uint count)
    {
        m_isDirty = true;
        for (uint i = 0; i < m_lines.size(); ++i) {
            if (m_lines[i].item == item) {
                m_lines[i].count += count;
                m_lines[i].timeLeft = lifetime;
                return;
            }
        }

        LootLine line;
        line.item = item;
        line.count = count;
        line.timeLeft = lifetime;
        m_lines.pushBack(line);
        if (m_lines.size() > maxLines)
            m_lines.erase(0);
    }

    void Update(float dt)
    {
        @Loot::hud = this;

        if (!Session::IsInGame())
            m_lines.clear();

        for (uint i = m_lines.size(); i > 0; --i) {
            m_lines[i - 1].timeLeft -= dt;
            if (m_lines[i - 1].timeLeft <= 0.0f) {
                m_lines.erase(i - 1);
                m_isDirty = true;
            }
        }

        if (m_isDirty)
            Show();
    }

    private void Show()
    {
        if (m_list is null)
            @m_list = gameObject.GetOrCreateChild("List");
        if (m_list is null)
            return;

        m_isDirty = false;
        m_list.SetEnabled(true);

        String text;
        for (uint i = 0; i < m_lines.size(); ++i)
            text += (i > 0 ? "\n+" : "+") + Items::DescribeCount(m_lines[i].item, m_lines[i].count);
        HudRows::SetText(gameObject, "List", text);
    }
}
