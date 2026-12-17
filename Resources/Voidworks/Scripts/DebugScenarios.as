/// Отладочные сценарии: новый временный мир и консольные команды, которые выполняются, когда игрок встал на землю.
/// Описания - Voidworks/Scenarios/Scenarios.json; команда "wait <секунды>" откладывает следующие.
/// Консоль: scenario [id] - список или запуск. Конец команд - флаг Automation "scenario.ready".

class DebugScenario
{
    /// название и описание - Localization/<язык>/Content.json: scenario.<id> и scenario.<id>.description
    String id;
    Vector<String> commands;
}

namespace DebugScenarios
{
    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    Vector<DebugScenario> definitions;
    bool isLoaded = false;

    DebugScenarioRunner@ runner;

    void Load()
    {
        isLoaded = true;
        definitions.clear();

        JsonValue json;
        if (!json.LoadLayeredResource("Voidworks/Scenarios/Scenarios.json"))
            return;

        JsonValueView@ list = json.View().Get("scenarios");
        if (list is null || !list.IsValid())
            return;

        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ entry = list.At(i);

            DebugScenario scenario;
            scenario.id = String(entry.Get("id").GetString());

            JsonValueView@ commands = entry.Get("commands");
            for (uint j = 0; j < commands.GetCount(); ++j)
                scenario.commands.pushBack(String(commands.At(j).GetString()));

            definitions.pushBack(scenario);
        }
    }

    uint GetCount()
    {
        if (!isLoaded)
            Load();
        return definitions.size();
    }

    String GetName(uint index)
    {
        return index < GetCount() ? Localization::Get("scenario." + definitions[index].id) : "";
    }

    String GetDescription(uint index)
    {
        return index < GetCount() ? Localization::Get("scenario." + definitions[index].id + ".description") : "";
    }

    void Start(uint index, bool isPublic, uint port)
    {
        if (runner !is null && index < GetCount())
            runner.Start(definitions[index], isPublic, port);
    }
}

class DebugScenarioRunner : ScriptBehaviour, IConsoleCommandHandler
{
    private Vector<String> m_commands;
    private uint m_next = 0;
    private float m_delay = 0.0f;
    private bool m_isRunning = false;
    /// мир сценария уже запущен: до этого игрок ещё может стоять в прежнем
    private bool m_isWorldStarted = false;

    void Awake()
    {
        @DebugScenarios::runner = this;
        ConsoleCommands::Register("scenario", "scenario [id]", "start a debug scenario in a new temporary world", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
        if (DebugScenarios::runner is this)
            @DebugScenarios::runner = null;
    }

    void Start(const DebugScenario&in scenario, bool isPublic, uint port)
    {
        if (World::server is null)
            return;

        WorldStart start;
        start.name = Localization::Get("scenario." + scenario.id);
        start.isPublic = isPublic;
        start.port = port;
        start.isTemporary = true;
        World::server.StartNew(start);

        Automation::Instance().ClearFlag("scenario.ready");
        m_commands = scenario.commands;
        m_next = 0;
        m_delay = 0.0f;
        m_isWorldStarted = false;
        m_isRunning = true;
    }

    void Update(float dt)
    {
        if (!m_isRunning || World::server is null || World::server.IsStarting())
            return;

        if (!Session::IsStarted()) {
            m_isRunning = false;
            return;
        }

        m_isWorldStarted = m_isWorldStarted || Session::IsInGame();
        if (!m_isWorldStarted || LocalPlayer::local is null || !LocalPlayer::local.IsSpawned())
            return;

        if (!LocalPlayer::local.GetBodyName().empty() && !TerrainEdits::IsSynced())
            return;

        /// один долгий кадр (перемотка времени) не заменяет ожидание: ответы сервера приходят за несколько кадров
        m_delay -= Math::Min(dt, 0.1f);
        while (m_next < m_commands.size() && m_delay <= 0.0f)
            Execute(m_commands[m_next++]);

        if (m_next < m_commands.size() || m_delay > 0.0f)
            return;

        m_isRunning = false;
        Automation::Instance().SetFlag("scenario.ready");
    }

    private void Execute(const String&in line)
    {
        Vector<String> words = line.SplitWords();
        if (words.size() == 2 && words[0] == "wait") {
            m_delay = words[1].ToFloat(0.0f);
            return;
        }

        Debug::Instance().Log("DebugScenarioRunner::Execute() : '" + line + "' -> " + ConsoleCommands::Execute(line));
        /// сценарий начинается после перемотки: иначе персонаж умер бы за неё от голода
        if (Vitals::local !is null)
            Vitals::local.IgnoreTimeSkip();
    }

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!(command == "scenario"))
            return false;

        String ids;
        for (uint i = 0; i < DebugScenarios::GetCount(); ++i) {
            if (DebugScenarios::definitions[i].id == arguments) {
                DebugScenarios::Start(i, false, Session::DEFAULT_PORT);
                output = "starting '" + arguments + "'";
                return true;
            }
            ids += (i > 0 ? ", " : "") + DebugScenarios::definitions[i].id;
        }

        output = "usage: scenario [id]; scenarios: " + ids;
        return true;
    }
}
