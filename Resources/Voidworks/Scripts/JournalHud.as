/// Журнал игрока (Knowledge.as): занимает место окна изготовления над рюкзаком, разметка - Prefabs/UI/Journal.prefab.
/// Слева записи от новых к старым, справа выбранная: картинка, название, когда узнал, текст и что из этого делают.
/// Тексты - Content.json: journal.item.<предмет>, у неопознанного - journal.unknown.<предмет>, у записей прошлых итераций -
/// journal.note.<номер>.
/// J - открыть и закрыть вместе с рюкзаком, ЛКМ - выбрать, колесо - листать.
/// Консоль: journal - что записано; journal open [предмет] - открыть на записи.

namespace Journal
{
    /// Выставляет JournalHud каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    JournalHud@ hud;

    bool IsOpen()
    {
        return hud !is null && hud.IsOpen();
    }
}

class JournalRow
{
    GameObject@ object;
    UIButton@ button;
    Sprite@ icon;
    String shownItem;
}

class JournalHud : ScriptBehaviour, IConsoleCommandHandler
{
    String rowPrefab = "Voidworks/Prefabs/UI/CraftIngredient.prefab";
    uint minRows = 5;
    uint maxRows = 16;
    /// низ окна над низом экрана и зазор над ним
    float bottom = 290.0f;
    float topGap = 8.0f;
    /// отступы списка от верха и низа окна
    float listTop = 50.0f;
    float listBottom = 16.0f;
    float rowStep = 33.0f;

    private PlayerKnowledge m_knowledge;
    private bool m_isOpen = false;

    private GameObject@ m_panel;
    private TransformRect@ m_root;
    private TransformRect@ m_panelRect;
    private GameObject@ m_list;
    private UIScrollBar@ m_scrollBar;
    private GameObject@ m_details;
    private Sprite@ m_detailsIcon;
    private Vector<JournalRow@> m_rows;

    /// номера в m_knowledge.entries, от новых к старым
    private Vector<uint> m_visible;
    private int m_selected = -1;
    /// OpenNote; пусто - ничего не ждёт
    private String m_awaitedNote;
    private uint m_rowsCount = 0;
    private uint m_firstRow = 0;
    private float m_scrollValue = 0.0f;

    /// -1 - еще не выставлялось
    private int m_isShown = -1;
    private bool m_isViewDirty = true;
    /// Knowledge::GetTextRevision, с которой собран список
    private uint m_shownTexts = 0;

    void Awake()
    {
        /// хендлы на нативные объекты после перезагрузки скриптов null - разметка находится заново по именам
        @m_panel = null;
        m_rows.clear();
        @Journal::hud = this;
        @Knowledge::local = m_knowledge;
        ConsoleCommands::Register("journal", "journal [open [item]]", "what the player knows, open the journal", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
        if (Journal::hud is this)
            @Journal::hud = null;
        if (Knowledge::local is m_knowledge)
            @Knowledge::local = null;
    }

    bool IsOpen() const
    {
        return m_isOpen;
    }

    /// Открыть на записи прошлой итерации; новую сначала пришлёт сервер
    void OpenNote(const String&in id)
    {
        m_awaitedNote = id;
    }

    void Update(float dt)
    {
        @Journal::hud = this;
        @Knowledge::local = m_knowledge;

        PlayerInventory@ inventory = PlayerItems::local;
        if (!Session::IsInGame())
            m_knowledge.Clear();

        UpdateOpen(inventory);
        if (!FindLayout())
            return;

        const int state = m_isOpen ? 1 : 0;
        if (state != m_isShown) {
            m_isShown = state;
            m_panel.SetEnabled(m_isOpen);
            m_shownTexts = 0;
            m_firstRow = 0;
            if (!m_isOpen)
                m_knowledge.unread = 0;
        }
        if (!m_isOpen)
            return;

        FitHeight();
        if (m_shownTexts != Knowledge::GetTextRevision())
            Collect();
        HandleInput();
        UpdateScroll();

        if (m_isViewDirty) {
            m_isViewDirty = false;
            ShowRows();
            ShowDetails();
        }
    }

    /// Журнал - вид открытого рюкзака: закрывается вместе с ним и уступает место открытому блоку
    private void UpdateOpen(PlayerInventory@ inventory)
    {
        if (inventory is null || !Session::IsInGame()) {
            m_isOpen = false;
            return;
        }

        if (!m_awaitedNote.empty() && m_knowledge.Has(Knowledge::NOTE, m_awaitedNote)) {
            Select(Knowledge::NOTE, m_awaitedNote);
            m_awaitedNote = "";
            m_isOpen = true;
            inventory.SetOpen(true);
            return;
        }

        Input@ input = Input::Instance();
        if (input.GetKeyDown(KeyCode::J) && !input.IsKeyboardCaptured() && !PlayerControl::IsBlocked() && !Blocks::IsOpen()) {
            m_isOpen = !m_isOpen;
            inventory.SetOpen(m_isOpen);
        }
        m_isOpen = m_isOpen && inventory.IsOpen() && !Blocks::IsOpen();
    }

    private void Select(const String&in kind, const String&in id)
    {
        for (uint i = 0; i < m_knowledge.entries.size(); ++i) {
            if (m_knowledge.entries[i].id == id && m_knowledge.entries[i].kind == kind)
                m_selected = int(i);
        }
        m_isViewDirty = true;
    }

    private void Collect()
    {
        m_shownTexts = Knowledge::GetTextRevision();
        m_isViewDirty = true;

        m_visible.clear();
        for (uint i = m_knowledge.entries.size(); i > 0; --i) {
            if (m_knowledge.entries[i - 1].kind != Knowledge::USE)
                m_visible.pushBack(i - 1);
        }

        bool isSelectedVisible = false;
        for (uint i = 0; i < m_visible.size(); ++i)
            isSelectedVisible = isSelectedVisible || int(m_visible[i]) == m_selected;
        if (!isSelectedVisible)
            m_selected = m_visible.size() > 0 ? int(m_visible[0]) : -1;
        Menu::SetText(m_panel, "Empty", m_visible.size() > 0 ? "" : Localization::Get("journal.empty"));
    }

    /// ------------------------------------------ мышь и прокрутка ------------------------------------------

    private void HandleInput()
    {
        Input@ input = Input::Instance();
        const float scroll = input.GetMouseScroll().y;
        if (scroll > 0.0f && m_firstRow > 0)
            ScrollTo(m_firstRow - 1);
        else if (scroll < 0.0f && m_firstRow < GetMaxFirstRow())
            ScrollTo(m_firstRow + 1);

        if (!input.GetMouseDown(MouseCode::MouseLeft))
            return;

        for (uint i = 0; i < m_rows.size(); ++i) {
            if (m_firstRow + i < m_visible.size() && m_rows[i].object.IsEnabled() && HudRows::IsHovered(m_rows[i].button)) {
                m_selected = int(m_visible[m_firstRow + i]);
                m_isViewDirty = true;
                return;
            }
        }
    }

    private uint GetMaxFirstRow() const
    {
        return m_visible.size() > m_rowsCount ? m_visible.size() - m_rowsCount : 0;
    }

    private void ScrollTo(uint row)
    {
        m_firstRow = row;
        m_isViewDirty = true;
    }

    /// Полосу двигают и мышью: её значение, отличное от выставленного здесь, выбирает строку
    private void UpdateScroll()
    {
        const uint last = GetMaxFirstRow();
        GameObject@ bar = m_scrollBar.GetGameObject();
        if (bar.IsEnabled() != (last > 0))
            bar.SetEnabled(last > 0);

        if (last > 0 && Math::Abs(m_scrollBar.GetValue() - m_scrollValue) > 0.001f) {
            m_scrollValue = m_scrollBar.GetValue();
            const uint row = uint(m_scrollValue * float(last) + 0.5f);
            if (row != m_firstRow)
                ScrollTo(row);
            return;
        }

        if (m_firstRow > last)
            ScrollTo(last);
        if (!m_isViewDirty || last == 0)
            return;

        if (uint(m_scrollValue * float(last) + 0.5f) != m_firstRow) {
            m_scrollValue = float(m_firstRow) / float(last);
            m_scrollBar.SetValue(m_scrollValue);
        }
        m_scrollBar.SetSize(float(m_rowsCount) / float(last + m_rowsCount));
    }

    /// Окно занимает место над рюкзаком: на высоком экране строк больше
    private void FitHeight()
    {
        const float space = m_root.GetLayoutSize().y - bottom - topGap - listTop - listBottom;
        uint rows = space < rowStep ? 1 : uint(space / rowStep);
        rows = rows < minRows ? minRows : Items::Min(rows, maxRows);
        if (rows == m_rowsCount)
            return;

        m_rowsCount = rows;
        m_isViewDirty = true;

        const float height = listTop + listBottom + float(rows) * rowStep;
        m_panelRect.SetSize(FVector2(m_panelRect.GetSizeDelta().x, height));
        m_panelRect.SetAnchoredPosition(FVector2(0.0f, bottom + height * 0.5f));
    }

    /// ------------------------------------------ отображение ------------------------------------------

    private String GetTitle(const KnowledgeEntry@ entry) const
    {
        if (entry.kind == Knowledge::NOTE)
            return Localization::Get("journal.note_title", "iteration", entry.id);
        return Localization::Get(Items::GetNameId(entry.id));
    }

    private void ShowRows()
    {
        for (uint i = 0; i < m_rowsCount; ++i) {
            JournalRow@ row = GetRow(i);
            if (row is null)
                return;

            const uint index = m_firstRow + i;
            const bool isUsed = index < m_visible.size();
            if (row.object.IsEnabled() != isUsed)
                row.object.SetEnabled(isUsed);
            if (!isUsed)
                continue;

            const KnowledgeEntry@ entry = m_knowledge.entries[m_visible[index]];
            const bool isSelected = int(m_visible[index]) == m_selected;
            const bool isNew = m_visible[index] + m_knowledge.unread >= m_knowledge.entries.size();
            SetIcon(row.icon, row.shownItem, entry);
            HudRows::SetText(row.object, "Name", (isSelected ? "> " : "") + GetTitle(entry));
            HudRows::SetText(row.object, "Count", isNew ? "<color=#9BD86A>" + Localization::Get("journal.new") + "</color>" : "");
        }

        for (uint i = m_rowsCount; i < m_rows.size(); ++i) {
            if (m_rows[i].object.IsEnabled())
                m_rows[i].object.SetEnabled(false);
        }
    }

    private void ShowDetails()
    {
        const bool isShown = m_selected >= 0;
        if (m_details.IsEnabled() != isShown)
            m_details.SetEnabled(isShown);
        if (!isShown)
            return;

        const KnowledgeEntry@ entry = m_knowledge.entries[uint(m_selected)];
        String shownItem = "-";
        SetIcon(m_detailsIcon, shownItem, entry);
        Menu::SetText(m_details, "Name", GetTitle(entry));
        Menu::SetText(m_details, "Info", DescribeTime(entry));

        String text;
        if (entry.kind == Knowledge::NOTE)
            text = Localization::Get("journal.note." + entry.id);
        else {
            const bool isIdentified = Knowledge::IsIdentified(Items::Get(entry.id));
            text = Localization::Get((isIdentified ? "journal.item." : "journal.unknown.") + entry.id);

            const String uses = DescribeUses(entry.id);
            if (!uses.empty())
                text += "\n\n" + Localization::Get("journal.uses", "items", uses);
        }
        Menu::SetText(m_details, "Text", text);
    }

    private String DescribeTime(const KnowledgeEntry@ entry) const
    {
        if (LocalWeather::solarDay <= 0.0)
            return Localization::Get("journal.when", "iteration", "" + entry.iteration);
        return Localization::Get("journal.when_day", "iteration", "" + entry.iteration, "day", "" + (int64(entry.time / LocalWeather::solarDay) + 1));
    }

    /// Вещи, которые игрок умеет из этого делать
    private String DescribeUses(const String&in item) const
    {
        Vector<String> results;
        for (uint i = 0; i < Recipes::GetCount(); ++i) {
            const Recipe@ recipe = Recipes::Get(i);
            if (!Knowledge::IsRecipeKnown(recipe))
                continue;

            for (uint j = 0; j < recipe.ingredients.size(); ++j) {
                const String name = recipe.ingredients[j].item == item ? Localization::Get(Items::GetNameId(recipe.result)) : "";
                if (!name.empty() && !Contains(results, name))
                    results.pushBack(name);
            }
        }
        return String::Join(results, ", ");
    }

    private bool Contains(const Vector<String>&in values, const String&in value) const
    {
        for (uint i = 0; i < values.size(); ++i) {
            if (values[i] == value)
                return true;
        }
        return false;
    }

    private void SetIcon(Sprite@ icon, String&inout shownItem, const KnowledgeEntry@ entry) const
    {
        const String item = entry.kind == Knowledge::NOTE ? "note_" + entry.id : entry.id;
        if (shownItem == item)
            return;

        shownItem = item;
        ItemDefinition@ definition = Items::Get(item);
        const bool hasIcon = definition !is null && !definition.icon.empty() && icon.SetTexturePath(Path(definition.icon));
        icon.GetGameObject().SetEnabled(hasIcon);
    }

    /// Строки создаются по мере надобности; null - префаб не загрузился
    private JournalRow@ GetRow(uint index)
    {
        while (m_rows.size() <= index) {
            const uint created = m_rows.size();
            JournalRow@ row = JournalRow();
            @row.object = HudRows::Get(m_list, rowPrefab, "Row " + created, FVector2(0.0f, -rowStep * float(created)));
            if (row.object is null || !row.object.GetComponent(@row.button) || !row.object.GetOrCreateChild("Icon").GetComponent(@row.icon))
                return null;

            row.icon.GetGameObject().SetEnabled(false);
            m_rows.pushBack(row);
        }
        return m_rows[index];
    }

    private bool FindLayout()
    {
        if (m_panel !is null)
            return true;

        GameObject@ panel = gameObject.GetOrCreateChild("Panel");
        if (panel is null)
            return false;

        @m_root = cast<TransformRect>(gameObject.GetTransform());
        @m_panelRect = cast<TransformRect>(panel.GetTransform());
        @m_list = panel.GetOrCreateChild("List");
        @m_details = panel.GetOrCreateChild("Details");
        panel.GetOrCreateChild("ScrollBar").GetComponent(@m_scrollBar);
        m_details.GetOrCreateChild("Icon").GetComponent(@m_detailsIcon);
        if (m_root is null || m_panelRect is null || m_scrollBar is null || m_detailsIcon is null)
            return false;

        m_rowsCount = 0;
        m_isShown = -1;
        @m_panel = panel;
        return true;
    }

    /// ------------------------------------------ консоль ------------------------------------------

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!(command == "journal"))
            return false;

        const Vector<String> words = arguments.SplitWords();
        if (words.size() > 0 && words[0] == "open") {
            if (PlayerItems::local is null || !Session::IsInGame()) {
                output = "not in a game";
                return true;
            }

            m_isOpen = true;
            PlayerItems::local.SetOpen(true);
            if (words.size() > 1)
                Select(Knowledge::ITEM, words[1]);
        }

        output = "unread " + m_knowledge.unread + ":";
        for (uint i = 0; i < m_knowledge.entries.size(); ++i)
            output += " " + m_knowledge.entries[i].kind + "." + m_knowledge.entries[i].id;
        output += "; recipes:";
        for (uint i = 0; i < Recipes::GetCount(); ++i) {
            if (Knowledge::IsRecipeKnown(Recipes::Get(i)))
                output += " " + Recipes::Get(i).id;
        }
        return true;
    }
}
