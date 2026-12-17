/// Консоль разработчика (читы). Открывается клавишей ` (Tilde), закрывается ей же, Escape или кликом мимо строки.
/// Up/Down - история команд.
///
/// Команды живут в реестре ConsoleCommands: любой скрипт реализует IConsoleCommandHandler и регистрирует
/// свои команды в Awake, а снимает в OnDestroy. Глобальный реестр сбрасывается при перезагрузке скриптов,
/// Awake после нее вызывается снова - поэтому регистрация именно там.
/// Одно имя могут зарегистрировать несколько обработчиков (погода на каждой планете): выполняет первый,
/// вернувший true.
///
/// Команды запуска - аргументы командной строки "+команда параметры" (например "+connect 127.0.0.1"),
/// выполняются по порядку начиная с первого кадра, когда все скрипты уже зарегистрировали свои команды.
/// "+wait <секунды>" откладывает следующие команды запуска. Их вывод пишется и в лог движка.
/// Те же команды выполняет внешний клиент движка (console.execute): консоль отвечает на его запросы каждый кадр.

interface IConsoleCommandHandler
{
    /// false - команда здесь сейчас недоступна (объект выключен и т.п.), реестр спросит следующий обработчик
    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output);
}

class ConsoleCommand
{
    String name;
    String usage;
    String description;
    IConsoleCommandHandler@ handler;
}

namespace ConsoleCommands
{
    Vector<ConsoleCommand@> commands;

    void Register(const String&in name, const String&in usage, const String&in description, IConsoleCommandHandler@ handler)
    {
        for (uint i = 0; i < commands.size(); ++i) {
            if (commands[i].name == name && commands[i].handler is handler)
                return;
        }

        ConsoleCommand@ command = ConsoleCommand();
        command.name = name;
        command.usage = usage;
        command.description = description;
        @command.handler = handler;
        commands.pushBack(command);
    }

    void Unregister(IConsoleCommandHandler@ handler)
    {
        uint i = 0;
        while (i < commands.size()) {
            if (commands[i].handler is handler)
                commands.erase(i);
            else
                ++i;
        }
    }

    String Execute(const String&in line)
    {
        const String text = line.Trim();
        if (text.empty())
            return "";

        const String word = text.SplitWords()[0];
        const String name = word.ToLower();
        const String arguments = text.substring(word.length()).Trim();

        bool isKnown = false;
        for (uint i = 0; i < commands.size(); ++i) {
            ConsoleCommand@ command = commands[i];
            if (!(command.name == name) || command.handler is null)
                continue;

            isKnown = true;

            String output;
            if (command.handler.OnConsoleCommand(name, arguments, output))
                return output;
        }

        if (isKnown)
            return "'" + name + "' is not available here";

        return "Unknown command '" + name + "', type 'help'";
    }

    String GetHelp()
    {
        String result = "Commands:";
        for (uint i = 0; i < commands.size(); ++i) {
            /// одно имя у нескольких обработчиков - показываем один раз
            bool isDuplicate = false;
            for (uint j = 0; j < i; ++j) {
                if (commands[j].name == commands[i].name) {
                    isDuplicate = true;
                    break;
                }
            }

            if (!isDuplicate)
                result = result + "\n  " + commands[i].usage + "  -  " + commands[i].description;
        }
        return result;
    }
}

class DevConsole : ScriptBehaviour, IConsoleCommandHandler
{
    /// Окно консоли, включается при открытии
    EntityRef<GameObject> panel;
    EntityRef<UIInputField> input;
    EntityRef<TextMesh> output;

    uint maxLines = 20;
    uint maxHistory = 32;
    float timeScaleMax = 100000000.0f;

    private Vector<String> m_lines;
    private Vector<String> m_history;
    private int m_historyIndex = -1;
    private bool m_isOpen = false;
    /// Окно включается не сразу (SetEnabled применяется позже) - строка активируется, когда станет активной
    private bool m_isWaitingForInput = false;
    /// Поле-значение переживает перезагрузку скриптов: команды запуска не повторяются
    private bool m_isLaunchExecuted = false;
    /// следующая команда запуска и время до нее (wait)
    private uint m_launchIndex = 0;
    private float m_launchDelay = 0.0f;

    void Awake()
    {
        ConsoleCommands::Register("help", "help", "list of commands", this);
        ConsoleCommands::Register("clear", "clear", "clear the console", this);
        ConsoleCommands::Register("mods", "mods [enable <id> | disable <id> | priority <id> <number>]", "mods in the order of loading", this);
        ConsoleCommands::Register("timescale", "timescale [x]", "game time speed, 0 - stop", this);
        ConsoleCommands::Register("handoff", "handoff [note]", "return control to the automation client: sets the 'handoff' flag", this);

        UIInputField@ field = input.get();
        Behaviour@ behaviour = cast<Behaviour@>(gameObject.GetComponent("Behaviour"));
        if (field !is null && behaviour !is null)
            field.SetSubmitReceiver(behaviour, "OnSubmit");

        SetPanelEnabled(false);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
    }

    void Update(float dt)
    {
        if (!m_isLaunchExecuted)
            ExecuteLaunchCommands(dt);

        ExecuteAutomationRequests();

        Input@ keys = Input::Instance();
        UIInputField@ field = input.get();

        if (!m_isOpen) {
            if (keys.GetKeyDown(KeyCode::Tilde))
                Open();
            return;
        }

        if (field is null)
            return;

        if (m_isWaitingForInput) {
            if (keys.GetKeyDown(KeyCode::Tilde)) {
                Close();
                return;
            }

            field.ActivateInput();
            m_isWaitingForInput = !field.IsEditing();
            return;
        }

        /// строку закрыли Escape или кликом мимо
        if (!field.IsEditing() || keys.GetKeyDownRaw(KeyCode::Tilde)) {
            Close();
            return;
        }

        if (keys.GetKeyDownRaw(KeyCode::UpArrow))
            BrowseHistory(1);
        else if (keys.GetKeyDownRaw(KeyCode::DownArrow))
            BrowseHistory(-1);
    }

    private void ExecuteLaunchCommands(float dt)
    {
        Application@ application = ApplicationManager::Instance().GetApplication();
        if (application is null)
            return;

        Engine@ engine = application.GetEngine();
        if (engine is null)
            return;

        m_launchDelay -= dt;

        const uint count = engine.GetLaunchCommandsCount();
        while (m_launchIndex < count && m_launchDelay <= 0.0f) {
            const String line = engine.GetLaunchCommand(m_launchIndex);
            ++m_launchIndex;

            Vector<String> words = line.SplitWords();
            if (words.size() > 0 && words[0].ToLower() == "wait") {
                m_launchDelay = words.size() > 1 ? Math::Max(words[1].ToFloat(0.0f), 0.0f) : 0.0f;
                Debug::Instance().Log("DevConsole : launch command '" + line + "'");
                continue;
            }

            const String result = ExecuteLine(line);
            Debug::Instance().Log("DevConsole : launch command '" + line + "' -> " + result);
        }

        m_isLaunchExecuted = m_launchIndex >= count;
    }

    /// Запросы console.execute внешнего клиента (Automation движка, --automation-port)
    private void ExecuteAutomationRequests()
    {
        Automation@ automation = Automation::Instance();
        if (automation is null || !automation.IsEnabled())
            return;

        uint64 request = automation.TakeConsoleRequest();
        while (request != 0) {
            automation.RespondConsole(request, ExecuteLine(automation.GetConsoleRequest(request)));
            request = automation.TakeConsoleRequest();
        }
    }

    private String ExecuteLine(const String&in line)
    {
        Print("> " + line);

        const String result = ConsoleCommands::Execute(line);
        if (!result.empty())
            Print(result);

        return result;
    }

    private void Open()
    {
        m_isOpen = true;
        m_isWaitingForInput = true;
        m_historyIndex = -1;
        SetPanelEnabled(true);

        UIInputField@ field = input.get();
        if (field !is null)
            field.SetText("");
    }

    private void Close()
    {
        m_isOpen = false;
        m_isWaitingForInput = false;

        UIInputField@ field = input.get();
        if (field !is null)
            field.DeactivateInput();

        SetPanelEnabled(false);
    }

    private void SetPanelEnabled(bool enabled)
    {
        GameObject@ panelObject = panel.get();
        if (panelObject !is null)
            panelObject.SetEnabled(enabled);
    }

    /// Enter в строке (событие UIInputField)
    void OnSubmit()
    {
        UIInputField@ field = input.get();
        if (field is null)
            return;

        const String line = field.GetText();
        field.SetText("");

        if (line.Trim().empty())
            return;

        AddToHistory(line);
        ExecuteLine(line);
    }

    void Print(const String&in text)
    {
        /// многострочный ответ - отдельными строками, чтобы лимит строк работал по видимым строкам
        uint begin = 0;
        for (uint i = 0; i <= text.size(); ++i) {
            if (i == text.size() || text.byteAt(i) == 10) {
                m_lines.pushBack(text.substring(begin, i - begin));
                begin = i + 1;
            }
        }

        while (m_lines.size() > maxLines)
            m_lines.erase(0);

        RefreshOutput();
    }

    private void RefreshOutput()
    {
        TextMesh@ text = output.get();
        if (text is null)
            return;

        String joined;
        for (uint i = 0; i < m_lines.size(); ++i) {
            if (i > 0)
                joined = joined + "\n";
            joined = joined + m_lines[i];
        }
        text.text = joined;
    }

    private void AddToHistory(const String&in line)
    {
        if (m_history.size() == 0 || !(m_history[m_history.size() - 1] == line))
            m_history.pushBack(line);

        while (m_history.size() > maxHistory)
            m_history.erase(0);

        m_historyIndex = -1;
    }

    /// direction 1 - к старым командам, -1 - к новым
    private void BrowseHistory(int direction)
    {
        UIInputField@ field = input.get();
        if (field is null || m_history.size() == 0)
            return;

        const int count = int(m_history.size());
        m_historyIndex = m_historyIndex + direction;

        if (m_historyIndex < 0) {
            m_historyIndex = -1;
            field.SetText("");
            return;
        }

        if (m_historyIndex >= count)
            m_historyIndex = count - 1;

        field.SetText(m_history[uint(count - 1 - m_historyIndex)]);
    }

    /// ------------------------------------------ команды ------------------------------------------

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out result)
    {
        if (command == "help") {
            result = ConsoleCommands::GetHelp();
            return true;
        }

        if (command == "clear") {
            m_lines.clear();
            RefreshOutput();
            result = "";
            return true;
        }

        if (command == "mods") {
            result = Mods::Execute(arguments);
            return true;
        }

        if (command == "timescale") {
            result = ExecuteTimeScale(arguments);
            return true;
        }

        /// Клиент ждёт флаг (wait.flag) и снимает его сам; заметка - в логе
        if (command == "handoff") {
            Automation@ automation = Automation::Instance();
            if (automation is null || !automation.IsEnabled()) {
                result = "automation is disabled";
                return true;
            }

            Debug::Instance().Log("DevConsole : handoff " + arguments);
            automation.SetFlag("handoff");
            result = "control returned";
            return true;
        }

        return false;
    }

    private String ExecuteTimeScale(const String&in arguments)
    {
        GameClock@ clock = GameClock::Instance();

        if (arguments.empty())
            return "time scale: " + String::FromFloat(clock.GetTimeScale(), 3);

        if (!arguments.IsNumber())
            return "usage: timescale [x]";

        const float scale = Math::Clamp(arguments.ToFloat(1.0f), 0.0f, timeScaleMax);
        Session::RequestTimeScale(scale);

        /// в игре скорость меняет сервер - ответ придет позже
        return "time scale: " + String::FromFloat(scale, 3);
    }
}
