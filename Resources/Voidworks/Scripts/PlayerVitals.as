/// Потребности своего персонажа: здоровье, сытость, вода, бодрость, каждая от 0 до 1.
/// Сытость, вода и бодрость убывают со временем, пока идет игра; опустевшая потребность отнимает здоровье,
/// при сытости и воде не ниже wellFedLevel и не нулевой бодрости здоровье восстанавливается.
/// Значения свои у каждого игрока и не реплицируются; при входе в игру сбрасываются в полные.
/// Показывает их VitalsHud.as. Консоль: vitals [health|hunger|thirst|rest|all <0-100>].

namespace Vitals
{
    const uint HEALTH = 0;
    const uint HUNGER = 1;
    const uint THIRST = 2;
    const uint REST = 3;
    const uint COUNT = 4;

    /// Выставляет PlayerVitals в Awake: глобальные переменные сбрасываются при перезагрузке скриптов
    PlayerVitals@ local;

    String GetId(uint vital)
    {
        if (vital == HEALTH) return "health";
        if (vital == HUNGER) return "hunger";
        if (vital == THIRST) return "thirst";
        if (vital == REST) return "rest";
        return "";
    }

    /// COUNT - нет такой
    uint FindById(const String&in id)
    {
        for (uint i = 0; i < COUNT; ++i) {
            if (GetId(i) == id)
                return i;
        }
        return COUNT;
    }
}

class PlayerVitals : ScriptBehaviour, IConsoleCommandHandler
{
    /// за сколько секунд игры потребность убывает от полной до нуля
    float hungerDuration = 2400.0f;
    float thirstDuration = 1500.0f;
    float restDuration = 5400.0f;

    /// доля здоровья в секунду за каждую опустевшую потребность
    float depletionDamage = 0.0035f;
    float regenerationRate = 0.0015f;
    float wellFedLevel = 0.6f;

    private float m_health = 1.0f;
    private float m_hunger = 1.0f;
    private float m_thirst = 1.0f;
    private float m_rest = 1.0f;
    private bool m_isInGame = false;

    void Awake()
    {
        @Vitals::local = this;
        ConsoleCommands::Register("vitals", "vitals [health|hunger|thirst|rest|all <0-100>]", "show or set the player's vitals", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);

        if (Vitals::local is this)
            @Vitals::local = null;
    }

    float Get(uint vital) const
    {
        if (vital == Vitals::HEALTH) return m_health;
        if (vital == Vitals::HUNGER) return m_hunger;
        if (vital == Vitals::THIRST) return m_thirst;
        if (vital == Vitals::REST) return m_rest;
        return 0.0f;
    }

    void Set(uint vital, float value)
    {
        value = Math::Clamp(value, 0.0f, 1.0f);

        if (vital == Vitals::HEALTH) m_health = value;
        else if (vital == Vitals::HUNGER) m_hunger = value;
        else if (vital == Vitals::THIRST) m_thirst = value;
        else if (vital == Vitals::REST) m_rest = value;
    }

    void Add(uint vital, float delta)
    {
        Set(vital, Get(vital) + delta);
    }

    void Update(float dt)
    {
        const bool isInGame = Session::IsInGame();
        if (isInGame != m_isInGame) {
            m_isInGame = isInGame;
            if (isInGame)
                Restore();
        }

        if (!isInGame || GameClock::Instance().IsPaused())
            return;

        m_hunger = Math::Max(m_hunger - dt / hungerDuration, 0.0f);
        m_thirst = Math::Max(m_thirst - dt / thirstDuration, 0.0f);
        m_rest = Math::Max(m_rest - dt / restDuration, 0.0f);

        float depleted = 0.0f;
        if (m_hunger <= 0.0f) depleted += 1.0f;
        if (m_thirst <= 0.0f) depleted += 1.0f;
        if (m_rest <= 0.0f) depleted += 1.0f;

        if (depleted > 0.0f)
            m_health = Math::Max(m_health - depletionDamage * depleted * dt, 0.0f);
        else if (m_hunger >= wellFedLevel && m_thirst >= wellFedLevel)
            m_health = Math::Min(m_health + regenerationRate * dt, 1.0f);
    }

    private void Restore()
    {
        for (uint i = 0; i < Vitals::COUNT; ++i)
            Set(i, 1.0f);
    }

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!(command == "vitals"))
            return false;

        Vector<String> words = arguments.SplitWords();
        if (words.size() == 0) {
            output = Describe();
            return true;
        }

        if (words.size() != 2 || !words[1].IsNumber()) {
            output = "usage: vitals [health|hunger|thirst|rest|all <0-100>]";
            return true;
        }

        const String id = words[0].ToLower();
        const float value = words[1].ToFloat(0.0f) / 100.0f;

        if (id == "all") {
            for (uint i = 0; i < Vitals::COUNT; ++i)
                Set(i, value);
        }
        else {
            const uint vital = Vitals::FindById(id);
            if (vital == Vitals::COUNT) {
                output = "unknown vital '" + words[0] + "'";
                return true;
            }
            Set(vital, value);
        }

        output = Describe();
        return true;
    }

    private String Describe()
    {
        String text;
        for (uint i = 0; i < Vitals::COUNT; ++i) {
            if (i > 0)
                text += ", ";
            text += Vitals::GetId(i) + " " + int(Get(i) * 100.0f + 0.5f);
        }
        return text;
    }
}
