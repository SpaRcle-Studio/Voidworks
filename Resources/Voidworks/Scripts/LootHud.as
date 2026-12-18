/// Список полученных предметов справа от прицела: добыча, подбор, разборка (ItemReceived). Повторный предмет прибавляется
/// к своей строке. Ниже - что игрок при этом узнал (Knowledge.as). Текст - дочерний объект List.

namespace Loot
{
    /// Выставляет LootHud каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    LootHud@ hud;

    /// content - что в посуде (Contents.as), пусто - ничего
    void Add(const String&in item, const String&in content, uint count)
    {
        if (hud !is null)
            hud.Add(item, content, count);
        Sounds::Play("pickup", 0.4f);
    }

    void AddText(const String&in text)
    {
        if (hud !is null)
            hud.AddText(text);
    }
}

class LootLine
{
    /// пусто - строка показывает text
    String item;
    String content;
    String text;
    uint count = 0;
    float timeLeft = 0.0f;
}

class LootHud : ScriptBehaviour
{
    /// сколько секунд видна строка
    float lifetime = 4.0f;
    float textLifetime = 7.0f;
    uint maxLines = 8;

    private GameObject@ m_list;
    private Vector<LootLine> m_lines;
    private bool m_isDirty = true;
    /// на месте списка открытое окно
    private bool m_isCovered = false;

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

    void Add(const String&in item, const String&in content, uint count)
    {
        m_isDirty = true;
        for (uint i = 0; i < m_lines.size(); ++i) {
            if (m_lines[i].item == item && m_lines[i].content == content) {
                m_lines[i].count += count;
                m_lines[i].timeLeft = lifetime;
                return;
            }
        }

        LootLine line;
        line.item = item;
        line.content = content;
        line.count = count;
        line.timeLeft = lifetime;
        Push(line);
    }

    void AddText(const String&in text)
    {
        m_isDirty = true;

        LootLine line;
        line.text = text;
        line.timeLeft = textLifetime;
        Push(line);
    }

    private void Push(const LootLine&in line)
    {
        m_lines.pushBack(line);
        if (m_lines.size() > maxLines)
            m_lines.erase(0);
    }

    void Update(float dt)
    {
        @Loot::hud = this;

        if (!Session::IsInGame() && m_lines.size() > 0) {
            m_lines.clear();
            m_isDirty = true;
        }

        const bool isCovered = PlayerItems::IsInventoryOpen();
        if (isCovered != m_isCovered) {
            m_isCovered = isCovered;
            m_isDirty = true;
        }

        for (uint i = m_lines.size(); i > 0; --i) {
            /// узнанное, пока открыт рюкзак, видно после него
            if (m_isCovered && m_lines[i - 1].item.empty())
                continue;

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
        for (uint i = 0; !m_isCovered && i < m_lines.size(); ++i) {
            text += (i > 0 ? "\n" : "") + (m_lines[i].item.empty() ? m_lines[i].text : "+" + Describe(m_lines[i]));
        }
        HudRows::SetText(gameObject, "List", text);
    }

    private String Describe(const LootLine&in line) const
    {
        if (line.content.empty())
            return Items::DescribeCount(line.item, line.count);
        return Localization::Get("hud.stack", "item", Items::GetFilledNameLink(line.item, Contents::GetNameLink(line.content)), "count", "" + line.count,
            "state", ItemStates::NORMAL);
    }
}
