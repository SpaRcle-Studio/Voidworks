/// Экран со списком: сохранённые миры или отладочные сценарии (DebugScenarios.as). Строки Row0..Row5 стоят в префабе UI,
/// остальное листается. Запущенный отсюда мир можно сразу открыть для других игроков.

namespace WorldListMenu
{
    const uint ROWS_COUNT = 6;

    /// Выставляет WorldList каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    WorldList@ local;

    void Open(bool isScenarios)
    {
        if (local !is null)
            local.Open(isScenarios);
    }

    void SetStatus(const String&in text)
    {
        if (local !is null)
            local.SetStatus(text);
    }

    bool HasWorlds()
    {
        return local !is null && local.HasWorlds();
    }

    /// Последнее сохранение, ручное или автоматическое; пусто - сохранений нет
    String GetLatestSlot()
    {
        return local !is null ? local.GetLatestSlot() : "";
    }
}

class WorldList : ScriptBehaviour
{
    EntityRef<GameObject> panel;
    EntityRef<UIToggle> publicToggle;
    EntityRef<UIInputField> portInput;

    private Vector<WorldSaveEntry> m_worlds;
    /// список на диске читается, только когда мог измениться
    private bool m_isRead = false;
    private WorldSaveStatus m_lastStatus = WorldSaveStatus::None;

    private bool m_isScenarios = false;
    private uint m_page = 0;
    /// номер в списке, -1 - не выбрано
    private int m_selected = -1;
    /// повторный щелчок по выбранной строке запускает её
    private float m_clickTimer = 0.0f;

    void Awake()
    {
        @WorldListMenu::local = this;
        m_isRead = false;

        UIInputField@ port = portInput.get();
        if (port !is null)
            port.SetText("" + Session::DEFAULT_PORT);
    }

    void OnDestroy()
    {
        if (WorldListMenu::local is this)
            @WorldListMenu::local = null;
    }

    void Update(float dt)
    {
        @WorldListMenu::local = this;
        m_clickTimer -= dt;

        if (World::server !is null && World::server.GetSaveStatus() != m_lastStatus) {
            m_lastStatus = World::server.GetSaveStatus();
            m_isRead = m_isRead && m_lastStatus != WorldSaveStatus::Done;
        }
    }

    bool HasWorlds()
    {
        ReadWorlds();
        return m_worlds.size() > 0;
    }

    String GetLatestSlot()
    {
        ReadWorlds();
        return m_worlds.size() > 0 ? m_worlds[0].slot : "";
    }

    private void ReadWorlds()
    {
        if (m_isRead)
            return;

        m_isRead = true;
        m_worlds = WorldSaves::Enumerate();
    }

    /// ------------------------------------------ отображение ------------------------------------------

    void Open(bool isScenarios)
    {
        m_isScenarios = isScenarios;
        m_isRead = false;
        m_page = 0;
        m_selected = -1;
        SetStatus("");
        Refresh();
    }

    void SetStatus(const String&in text)
    {
        if (panel.get() !is null)
            Menu::SetText(panel.get(), "Status", text);
    }

    private uint GetCount()
    {
        if (m_isScenarios)
            return DebugScenarios::GetCount();

        ReadWorlds();
        return m_worlds.size();
    }

    private void Refresh()
    {
        GameObject@ object = panel.get();
        if (object is null)
            return;

        const uint count = GetCount();
        const uint pages = count == 0 ? 1 : (count + WorldListMenu::ROWS_COUNT - 1) / WorldListMenu::ROWS_COUNT;
        if (m_page >= pages)
            m_page = pages - 1;

        Menu::SetText(object, "Title", Localization::Get(m_isScenarios ? "menu.scenarios" : "menu.load_world"));
        Menu::SetText(object, "Page", pages > 1 ? "" + (m_page + 1) + " / " + pages : "");
        Menu::SetEnabled(object, "PreviousButton", pages > 1);
        Menu::SetEnabled(object, "NextButton", pages > 1);
        Menu::SetEnabled(object, "DeleteButton", !m_isScenarios);
        Menu::SetText(object, "Empty", count == 0 ? Localization::Get("world.empty") : "");

        for (uint i = 0; i < WorldListMenu::ROWS_COUNT; ++i)
            RefreshRow(object.GetOrCreateChild("Row" + i), m_page * WorldListMenu::ROWS_COUNT + i, count);

        GameObject@ start = object.GetOrCreateChild("StartButton");
        if (start !is null)
            Menu::SetText(start, "Label", Localization::Get(m_isScenarios ? "menu.start" : "menu.load"));

        Menu::SetInteractable(object, "StartButton", m_selected >= 0);
        Menu::SetInteractable(object, "DeleteButton", m_selected >= 0);
    }

    private void RefreshRow(GameObject@ row, uint index, uint count)
    {
        if (row is null)
            return;

        const bool isUsed = index < count;
        if (row.IsEnabled() != isUsed)
            row.SetEnabled(isUsed);
        if (!isUsed)
            return;

        if (m_isScenarios) {
            Menu::SetText(row, "Name", DebugScenarios::GetName(index));
            Menu::SetText(row, "Info", DebugScenarios::GetDescription(index));
        }
        else {
            const String name = m_worlds[index].name;
            Menu::SetText(row, "Name", m_worlds[index].isAuto ? Localization::Get("world.autosave", "name", name) : name);
            Menu::SetText(row, "Info", Localization::Get("world.info", "date", m_worlds[index].date,
                "time", WorldSaves::FormatPlayTime(m_worlds[index].playTime)));
        }
        Menu::SetEnabled(row, "Selected", int(index) == m_selected);
    }

    /// ------------------------------------------ кнопки ------------------------------------------

    void OnRow0() { Select(0); }
    void OnRow1() { Select(1); }
    void OnRow2() { Select(2); }
    void OnRow3() { Select(3); }
    void OnRow4() { Select(4); }
    void OnRow5() { Select(5); }

    private void Select(uint row)
    {
        const int index = int(m_page * WorldListMenu::ROWS_COUNT + row);
        const bool isRepeated = index == m_selected && m_clickTimer > 0.0f;
        m_selected = index;
        m_clickTimer = 0.4f;
        Refresh();

        if (isRepeated)
            OnStart();
    }

    void OnPrevious()
    {
        if (m_page == 0)
            return;
        --m_page;
        Refresh();
    }

    void OnNext()
    {
        if ((m_page + 1) * WorldListMenu::ROWS_COUNT >= GetCount())
            return;
        ++m_page;
        Refresh();
    }

    void OnDelete()
    {
        if (m_isScenarios || m_selected < 0 || Menu::main is null)
            return;

        const WorldSaveEntry entry = m_worlds[uint(m_selected)];
        Menu::main.AskWorld(MenuAction::DeleteWorld, entry.slot, entry.name, false, 0);
    }

    void OnStart()
    {
        UIToggle@ toggle = publicToggle.get();
        UIInputField@ portField = portInput.get();
        if (m_selected < 0 || uint(m_selected) >= GetCount() || toggle is null || portField is null || World::server is null || Menu::main is null)
            return;

        const bool isPublic = toggle.GetValue();
        int port = Session::ParsePort(portField.GetText().Trim());
        if (port < 0) {
            if (isPublic) {
                SetStatus(Localization::Get("error.port"));
                return;
            }
            port = int(Session::DEFAULT_PORT);
        }

        if (m_isScenarios) {
            DebugScenarios::Start(uint(m_selected), isPublic, uint(port));
            Menu::main.SetStatus(Localization::Get("status.starting"));
            Menu::main.Show(MenuScreen::Main);
            return;
        }

        const WorldSaveEntry entry = m_worlds[uint(m_selected)];
        if (Session::IsInGame()) {
            Menu::main.AskWorld(MenuAction::LoadWorld, entry.slot, entry.name, isPublic, uint(port));
            return;
        }

        const String error = World::server.Load(entry.slot, isPublic, uint(port));
        if (!error.empty()) {
            SetStatus(error);
            return;
        }

        Menu::main.SetStatus(Localization::Get("status.loading"));
        Menu::main.Show(MenuScreen::Main);
    }
}
