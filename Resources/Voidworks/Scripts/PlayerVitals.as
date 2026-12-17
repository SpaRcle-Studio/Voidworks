/// Потребности своего персонажа: здоровье, сытость, вода, бодрость, тепло, каждая от 0 до 1.
/// Всё считается от игрового времени (GameClock): перемотка и ускорение времени действуют так же, как ожидание.
/// Большой скачок времени делится на шаги не длиннее maxStep, чтобы урон начинался с момента, когда потребность опустела.
/// Сытость, вода и бодрость убывают со временем; опустевшая потребность отнимает здоровье,
/// при сытости и воде не ниже wellFedLevel и тепле не ниже половины здоровье восстанавливается.
/// Еда: съеденный предмет или порция блюда (ItemConsumed от сервера, Cooking.as) прибавляет сытость, воду и тепло и может
/// отравить.
/// Вода: под осадками без укрытия сверху вода понемногу прибывает; E на водоёме под прицелом (WaterSystem) - глоток.
/// Сырая вода (глоток из водоёма, Items.json: sicknessChance) может вызвать болезнь на sicknessDuration: сытость и вода
/// убывают быстрее, здоровье понемногу уходит и не восстанавливается. Кипячёная вода (PlayerInventory: кипячение на огне)
/// безопасна.
/// Воздух: с головой (камерой) под водой запас воздуха кончается за breathDuration реальных секунд, дальше тонущий
/// теряет здоровье; над водой запас быстро восстанавливается. Шкалы нет - только строка состояния.
/// Тепло: ощущаемая температура - местная погода (LocalWeather) минус намокание (осадки, вода) и ветер плюс жар костров
/// (PlayerInventory::GetHeatAt), печей и факела в руке (GetHeldHeat). В помещении тёплый воздух и нет ветра
/// (ShelterView.as). Ниже comfortTemperature тепло убывает пропорционально разнице, выше - возвращается;
/// выше hotTemperature быстрее убывает вода. Без погоды (сцена без небесных тел) температура комфортная.
/// Сон (Z): бодрость восстанавливается за sleepDuration секунд, рядом с лежанкой быстрее, сытость и вода убывают
/// в sleepMetabolism раз медленнее; пока спят все игроки, сервер ускоряет время (SleepServer).
/// Игрок просыпается, когда выспался, по Z или замерзая.
/// Смерть (здоровье 0): инвентарь выпадает на месте, через respawnDelay секунд прибывает следующий персонаж (Arrival.as).
/// Значения свои у каждого игрока и не реплицируются; при входе в игру берутся из сохранённых сервером (PlayerState),
/// у нового игрока - полные.
/// Показывают их VitalsHud.as и ScreenEffects.as. Консоль: vitals [health|hunger|thirst|rest|warmth|all <0-100>],
/// god [on|off] - бессмертие.

namespace Vitals
{
    const uint HEALTH = 0;
    const uint HUNGER = 1;
    const uint THIRST = 2;
    const uint REST = 3;
    const uint WARMTH = 4;
    const uint COUNT = 5;

    /// Выставляет PlayerVitals в Awake: глобальные переменные сбрасываются при перезагрузке скриптов
    PlayerVitals@ local;

    String GetId(uint vital)
    {
        if (vital == HEALTH) return "health";
        if (vital == HUNGER) return "hunger";
        if (vital == THIRST) return "thirst";
        if (vital == REST) return "rest";
        if (vital == WARMTH) return "warmth";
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

    /// Спит или мертв: управления нет
    bool IsIncapacitated()
    {
        return local !is null && (local.IsSleeping() || local.IsDead());
    }

    String GetPrompt()
    {
        return local !is null ? local.GetPrompt() : "";
    }

    bool Handle(NetworkMessage@ message)
    {
        ItemConsumed@ consumed = cast<ItemConsumed>(message);
        if (consumed is null)
            return false;

        if (local !is null)
            local.Consume(consumed);
        return true;
    }
}

class PlayerVitals : ScriptBehaviour, IConsoleCommandHandler
{
    /// Длительности и скорости - в секундах игрового времени.
    /// За сколько секунд потребность убывает от полной до нуля
    float hungerDuration = 3600.0f;
    float thirstDuration = 2400.0f;
    float restDuration = 4800.0f;

    /// доля здоровья в секунду за каждую опустевшую потребность
    float depletionDamage = 0.0035f;
    float regenerationRate = 0.0015f;
    /// ожог горячим предметом, реальное время
    float burnInterval = 1.0f;
    float burnDamage = 0.015f;
    float burnLeastHealth = 0.15f;
    float wellFedLevel = 0.6f;

    /// за сколько секунд сна бодрость восстанавливается от нуля
    float sleepDuration = 2400.0f;
    /// доля обычной скорости убывания сытости и воды во сне
    float sleepMetabolism = 0.25f;
    /// бодрее - не спится
    float sleepAllowedBelow = 0.9f;
    /// тепло ниже - игрок просыпается
    float wakeWarmth = 0.15f;

    float comfortTemperature = 16.0f;
    float hotTemperature = 30.0f;
    /// доля тепла в секунду за каждый градус ниже comfortTemperature
    float coldLossPerDegree = 0.0003f;
    /// доля тепла в секунду в комфорте, у огня быстрее
    float warmingRate = 0.01f;
    /// на сколько градусов холоднее под сильными осадками без укрытия и в воде
    float wetChill = 6.0f;
    float waterChill = 8.0f;
    /// реальные секунды: запас воздуха под водой и его восстановление над водой
    float breathDuration = 30.0f;
    float breathRecovery = 4.0f;
    /// доля здоровья в реальную секунду без воздуха
    float drowningDamage = 0.05f;
    /// градусов за каждый м/с ветра сверх windCalm
    float windChill = 0.5f;
    float windCalm = 3.0f;
    /// во сколько раз быстрее убывает вода за каждый градус выше hotTemperature (доля)
    float heatThirst = 0.12f;

    /// доля воды в секунду под сильными осадками
    float rainDrinkRate = 0.01f;
    /// доля воды за глоток из водоёма (E)
    float drinkAmount = 0.1f;
    /// вероятность заболеть от глотка из водоёма
    float drinkSicknessChance = 0.1f;
    /// болезнь: сколько длится, во сколько раз быстрее убывают сытость и вода, доля здоровья в секунду
    float sicknessDuration = 900.0f;
    float sicknessMetabolism = 2.0f;
    float sicknessDamage = 0.0003f;
    /// слабее - не пьется и не мокнет
    float rainStart = 0.15f;
    float shelterCheckInterval = 0.5f;
    float shelterHeight = 30.0f;
    /// доля прямого жара огня в доме: остальное уже в тёплом воздухе
    float indoorFireShare = 0.4f;

    /// реальные секунды
    float respawnDelay = 6.0f;
    /// не меньше этого сытости и воды после возрождения
    float respawnLevel = 0.7f;

    float maxStep = 10.0f;
    /// больше шагов за кадр не делается: при огромной скорости времени шаги становятся длиннее maxStep
    uint maxStepsPerFrame = 200;

    private float m_health = 1.0f;
    private float m_hunger = 1.0f;
    private float m_thirst = 1.0f;
    private float m_rest = 1.0f;
    private float m_warmth = 1.0f;

    private bool m_isInGame = false;
    /// игровое время прошлого кадра; false - еще не запомнено
    private bool m_hasGameTime = false;
    private double m_lastGameTime = 0.0;
    private bool m_isSleeping = false;
    private bool m_isDead = false;
    private float m_deathTimer = 0.0f;
    private String m_deathCause;
    private float m_sleepRepeatTimer = 0.0f;

    private float m_feltTemperature = 16.0f;
    /// жар огня: от костров и печей, он же вместе с факелом в руке, и тепло воздуха в доме
    private float m_fireHeat = 0.0f;
    private float m_heat = 0.0f;
    private float m_indoorWarmth = 0.0f;
    private float m_restBonus = 1.0f;
    private bool m_isSheltered = false;
    private float m_shelterTimer = 0.0f;
    private bool m_isDrinkingRain = false;
    private bool m_isInWater = false;
    private bool m_isHeadUnderwater = false;
    private float m_breath = 1.0f;
    /// секунд игрового времени до конца болезни; 0 - здоров
    private float m_sickness = 0.0f;
    /// болезнь от съеденного, а не от воды
    private bool m_isPoisoned = false;
    private float m_burnTimer = 0.0f;
    /// чит god: потребности полны, урона нет, перемотка времени не вредит
    private bool m_isImmortal = false;

    /// временное сообщение строки состояния
    private String m_notice;
    private float m_noticeTimer = 0.0f;

    private PlanetPlayer@ m_player;
    /// нативный объект: временный LayerMask() создавался бы в куче на каждый луч
    private LayerMask m_anyLayers;

    void Awake()
    {
        @Vitals::local = this;
        gameObject.GetComponent(@m_player);
        ConsoleCommands::Register("vitals", "vitals [health|hunger|thirst|rest|warmth|all <0-100>]", "show or set the player's vitals", this);
        ConsoleCommands::Register("god", "god [on|off]", "full vitals and no damage, also while the time is skipped", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);

        if (Vitals::local is this)
            @Vitals::local = null;
    }

    /// ------------------------------------------ для HUD ------------------------------------------

    float Get(uint vital) const
    {
        if (vital == Vitals::HEALTH) return m_health;
        if (vital == Vitals::HUNGER) return m_hunger;
        if (vital == Vitals::THIRST) return m_thirst;
        if (vital == Vitals::REST) return m_rest;
        if (vital == Vitals::WARMTH) return m_warmth;
        return 0.0f;
    }

    void Set(uint vital, float value)
    {
        value = Math::Clamp(value, 0.0f, 1.0f);

        if (vital == Vitals::HEALTH) m_health = value;
        else if (vital == Vitals::HUNGER) m_hunger = value;
        else if (vital == Vitals::THIRST) m_thirst = value;
        else if (vital == Vitals::REST) m_rest = value;
        else if (vital == Vitals::WARMTH) m_warmth = value;
    }

    void Add(uint vital, float delta)
    {
        Set(vital, Get(vital) + delta);
    }

    bool IsSleeping() const
    {
        return m_isSleeping;
    }

    bool IsDead() const
    {
        return m_isDead;
    }

    /// От чего умер последний раз: id из FindDeathCause
    String GetDeathCause() const
    {
        return m_deathCause;
    }

    private String FindDeathCause() const
    {
        if (m_isHeadUnderwater && m_breath <= 0.0f) return "drowning";
        if (m_warmth <= 0.0f) return "cold";
        if (m_thirst <= 0.0f) return "thirst";
        if (m_hunger <= 0.0f) return "hunger";
        if (m_rest <= 0.0f) return "exhaustion";
        if (m_sickness > 0.0f) return m_isPoisoned ? "poison" : "sickness";
        return "unknown";
    }

    float GetFeltTemperature() const
    {
        return m_feltTemperature;
    }

    /// Что сейчас происходит с персонажем, пусто - ничего заметного
    String GetStatus() const
    {
        if (m_isDead || m_isSleeping)
            return "";

        if (m_isHeadUnderwater && m_breath <= 0.0f)
            return Localization::Get("condition.drowning");
        if (m_isHeadUnderwater && m_breath < 0.35f)
            return Localization::Get("condition.out_of_air");

        if (m_noticeTimer > 0.0f)
            return m_notice;

        if (m_sickness > 0.0f)
            return Localization::Get(m_isPoisoned ? "condition.poisoned" : "condition.sick");

        const bool isLosingWarmth = m_feltTemperature < comfortTemperature;
        if (isLosingWarmth && m_warmth < 0.25f)
            return Localization::Get("condition.freezing");
        if (m_heat > 2.0f && m_warmth < 0.99f)
            return Localization::Get("condition.warming");
        if (!isLosingWarmth && m_indoorWarmth > 2.0f && m_warmth < 0.99f)
            return Localization::Get("condition.warming_indoors");
        if (isLosingWarmth && m_warmth < 0.75f)
            return Localization::Get("condition.cold");
        if (m_thirst < 0.15f)
            return Localization::Get("condition.dehydrated");
        if (m_hunger < 0.15f)
            return Localization::Get("condition.starving");
        if (m_rest < 0.25f)
            return Localization::Get("condition.exhausted");
        if (m_isDrinkingRain && m_thirst < 0.99f)
            return Localization::Get(LocalWeather::isSnow ? "condition.snowflakes" : "condition.rain");
        if (m_feltTemperature > hotTemperature)
            return Localization::Get("condition.hot");
        return "";
    }

    void Consume(const ItemConsumed@ consumed)
    {
        const bool isFood = consumed.food > 0.0f;
        Sounds::Play(isFood ? "eat" : "drink", 0.7f);
        Add(Vitals::HUNGER, consumed.food);
        Add(Vitals::THIRST, consumed.water);
        Add(Vitals::WARMTH, consumed.warmth);
        TryGetSick(consumed.sicknessChance, consumed.sicknessTime > 0.0f ? consumed.sicknessTime : sicknessDuration, isFood);
    }

    bool IsSick() const
    {
        return m_sickness > 0.0f;
    }

    private void TryGetSick(float chance, float duration, bool isFood)
    {
        if (chance <= 0.0f || Random::Instance().Float(0.0f, 1.0f) >= chance)
            return;

        if (m_sickness <= 0.0f || isFood)
            Notify(Localization::Get(isFood ? "notice.got_poisoned" : "notice.got_sick"));
        m_isPoisoned = isFood || (m_isPoisoned && m_sickness > 0.0f);
        m_sickness = Math::Max(m_sickness, duration);
    }

    /// ------------------------------------------ обновление ------------------------------------------

    void Update(float dt)
    {
        const bool isInGame = Session::IsInGame();
        if (isInGame != m_isInGame) {
            m_isInGame = isInGame;
            m_hasGameTime = false;
            m_isSleeping = false;
            m_isDead = false;
            if (isInGame)
                RestoreState(Session::playerState);
        }

        if (!isInGame)
            return;

        /// пока персонаж прибывает, он ничего не тратит
        if (Arrival::IsActive()) {
            m_hasGameTime = false;
            return;
        }

        m_noticeTimer -= dt;
        const float gameDt = TakeGameTime();

        if (m_isDead) {
            m_deathTimer -= dt;
            if (m_deathTimer <= 0.0f)
                Respawn();
            return;
        }

        HandleInput();
        UpdateEnvironment(dt);
        if (m_isImmortal) {
            Restore(1.0f);
            m_breath = 1.0f;
        }
        else {
            if (!GameClock::Instance().IsPaused()) {
                UpdateBreath(dt);
                UpdateBurns(dt);
            }
            Simulate(gameDt);
        }
        UpdateSleepState(dt);

        if (m_health <= 0.0f)
            Die();
    }

    /// Горячий предмет (Heat.as) при себе обжигает раз в burnInterval, но не до смерти
    private void UpdateBurns(float dt)
    {
        m_burnTimer -= dt;
        if (m_burnTimer > 0.0f)
            return;
        m_burnTimer = burnInterval;

        if (PlayerItems::local is null || !PlayerItems::local.HasHotItem())
            return;
        if (m_health > burnLeastHealth)
            m_health = Math::Max(m_health - burnDamage, burnLeastHealth);
        Notify(Localization::Get("notice.hot_item"));
    }

    /// Перемотанное в этом кадре время персонаж не проживает
    void IgnoreTimeSkip()
    {
        m_hasGameTime = false;
    }

    /// Сколько игрового времени прошло с прошлого кадра; время, пошедшее назад (сброс часов), не считается
    private float TakeGameTime()
    {
        const double now = GameClock::Instance().GetTime();
        if (!m_hasGameTime || now < m_lastGameTime) {
            m_hasGameTime = true;
            m_lastGameTime = now;
            return 0.0f;
        }

        const float elapsed = float(now - m_lastGameTime);
        m_lastGameTime = now;
        return elapsed;
    }

    private void Simulate(float gameDt)
    {
        if (gameDt <= 0.0f)
            return;

        const float wantedSteps = Math::Ceiling(gameDt / maxStep);
        const uint steps = uint(Math::Clamp(wantedSteps, 1.0f, float(maxStepsPerFrame)));
        const float step = gameDt / float(steps);

        for (uint i = 0; i < steps && m_health > 0.0f; ++i) {
            UpdateNeeds(step);
            UpdateSleep(step);
        }
    }

    private void HandleInput()
    {
        Input@ input = Input::Instance();
        if (input.IsKeyboardCaptured() || Menu::IsOpen())
            return;

        if (input.GetKeyDown(KeyCode::E) && CanDrink())
            Drink();

        if (!input.GetKeyDown(KeyCode::Z))
            return;

        if (m_isSleeping) {
            Wake();
            return;
        }

        if (m_rest >= sleepAllowedBelow) {
            Notify(Localization::Get("notice.not_tired"));
            return;
        }

        if (m_warmth < wakeWarmth * 2.0f) {
            Notify(Localization::Get("notice.too_cold_to_sleep"));
            return;
        }

        m_isSleeping = true;
        m_sleepRepeatTimer = 0.0f;
    }

    /// Вода под прицелом, и предмет под прицелом её не заслоняет (E - подбор)
    private bool CanDrink()
    {
        PlayerInventory@ inventory = PlayerItems::local;
        if (m_isDead || m_isSleeping || m_isHeadUnderwater || inventory is null || inventory.IsOpen() || inventory.HasTarget())
            return false;
        return inventory.GetWaterDistance() >= 0.0f;
    }

    private void Drink()
    {
        if (m_thirst >= 0.999f) {
            Notify(Localization::Get("notice.not_thirsty"));
            return;
        }

        Sounds::Play("drink", 0.7f);
        Add(Vitals::THIRST, drinkAmount);
        Notify(Localization::Get("notice.drinking"));
        TryGetSick(drinkSicknessChance, sicknessDuration, false);
    }

    /// Подсказка под прицелом, пусто - нет
    String GetPrompt()
    {
        return CanDrink() ? Localization::Get("hud.drink") : "";
    }

    private void UpdateEnvironment(float dt)
    {
        const FVector3 position = gameObject.GetTransform().GetGlobalTranslation();

        PlayerInventory@ inventory = PlayerItems::local;

        m_shelterTimer -= dt;
        if (m_shelterTimer <= 0.0f) {
            m_shelterTimer = shelterCheckInterval;
            m_isSheltered = IsSheltered(position);
            m_fireHeat = (inventory !is null ? inventory.GetHeatAt(position) : 0.0f) + Blocks::GetHeatAt(position);
        }

        m_heat = m_fireHeat * (Shelter::IsIndoors() ? indoorFireShare : 1.0f) + (inventory !is null ? inventory.GetHeldHeat() : 0.0f);
        m_indoorWarmth = Shelter::GetWarmth();
        m_restBonus = inventory !is null && m_isSleeping ? inventory.GetRestBonusAt(position) : 1.0f;

        WaterSystem@ water = m_player !is null ? m_player.GetWater() : null;
        m_isInWater = m_player !is null && m_player.IsInWater();
        m_isHeadUnderwater = water !is null && water.IsCameraUnderwater();

        if (!LocalWeather::isValid) {
            m_feltTemperature = comfortTemperature + m_heat + m_indoorWarmth -(m_isInWater ? waterChill : 0.0f);
            m_isDrinkingRain = false;
            return;
        }

        const bool isWet = !m_isSheltered && LocalWeather::precipitation > rainStart;
        float felt = LocalWeather::temperature;
        if (isWet)
            felt -= wetChill * LocalWeather::precipitation;
        if (m_isInWater)
            felt -= waterChill;
        felt -= windChill * Math::Max(LocalWeather::wind * Shelter::GetWindShare() - windCalm, 0.0f);
        m_feltTemperature = felt + m_heat + m_indoorWarmth;

        m_isDrinkingRain = isWet;
    }

    /// Реальное время: задержать дыхание нельзя ускорением игровых часов
    private void UpdateBreath(float dt)
    {
        if (!m_isHeadUnderwater) {
            m_breath = Math::Min(m_breath + dt / breathRecovery, 1.0f);
            return;
        }

        m_breath = Math::Max(m_breath - dt / breathDuration, 0.0f);
        if (m_breath <= 0.0f)
            m_health = Math::Max(m_health - drowningDamage * dt, 0.0f);
    }

    /// Луч вверх от головы: попадание не в сетевой объект (персонажи) - над игроком крыша, скала или крона
    private bool IsSheltered(const FVector3&in position)
    {
        const FVector3 up = gameObject.GetTransform().TransformDirection(FVector3(0.0f, 1.0f, 0.0f));
        FVector3 start = position + up * 1.2f;
        float remaining = shelterHeight;

        for (int i = 0; i < 4 && remaining > 0.0f; ++i) {
            Optional<RayCastHit>@ result = RayCast3D::Instance().CastSingle(start, up, remaining, m_anyLayers);
            if (result is null || !result.hasValue())
                return false;

            RayCastHit@ hit = result.get();
            SceneObject@ object = hit.GetSceneObject();
            SceneObject@ root = object !is null ? object.GetRoot() : null;
            const bool isNetworkObject = object !is null
                && (object.GetComponent("NetworkObject") !is null || (root !is null && root.GetComponent("NetworkObject") !is null));
            if (!isNetworkObject)
                return true;

            const float skip = hit.distance + 0.05f;
            start = start + up * skip;
            remaining -= skip;
        }

        return false;
    }

    private void UpdateNeeds(float dt)
    {
        const float heatFactor = 1.0f + heatThirst * Math::Max(m_feltTemperature - hotTemperature, 0.0f);
        const bool isSick = m_sickness > 0.0f;
        m_sickness = Math::Max(m_sickness - dt, 0.0f);
        const float metabolism = (m_isSleeping ? sleepMetabolism : 1.0f) * (isSick ? sicknessMetabolism : 1.0f);

        m_hunger = Math::Max(m_hunger - dt * metabolism / hungerDuration, 0.0f);
        m_thirst = Math::Max(m_thirst - dt * metabolism * heatFactor / thirstDuration, 0.0f);
        if (!m_isSleeping)
            m_rest = Math::Max(m_rest - dt / restDuration, 0.0f);

        if (m_isDrinkingRain)
            m_thirst = Math::Min(m_thirst + rainDrinkRate * LocalWeather::precipitation * dt, 1.0f);

        const float deficit = comfortTemperature - m_feltTemperature;
        if (deficit > 0.0f)
            m_warmth = Math::Max(m_warmth - deficit * coldLossPerDegree * dt, 0.0f);
        else
            m_warmth = Math::Min(m_warmth + warmingRate * (1.0f - deficit * 0.1f) * dt, 1.0f);

        float depleted = 0.0f;
        if (m_hunger <= 0.0f) depleted += 1.0f;
        if (m_thirst <= 0.0f) depleted += 1.0f;
        if (m_rest <= 0.0f) depleted += 1.0f;
        if (m_warmth <= 0.0f) depleted += 1.0f;

        if (isSick)
            m_health = Math::Max(m_health - sicknessDamage * dt, 0.0f);

        if (depleted > 0.0f)
            m_health = Math::Max(m_health - depletionDamage * depleted * dt, 0.0f);
        else if (!isSick && m_hunger >= wellFedLevel && m_thirst >= wellFedLevel && m_warmth >= 0.5f)
            m_health = Math::Min(m_health + regenerationRate * dt, 1.0f);
    }

    /// ------------------------------------------ сон ------------------------------------------

    private void UpdateSleep(float dt)
    {
        if (!m_isSleeping)
            return;

        m_rest = Math::Min(m_rest + m_restBonus * dt / sleepDuration, 1.0f);

        if (m_warmth < wakeWarmth) {
            Wake();
            Notify(Localization::Get("notice.woke_from_cold"));
            return;
        }

        if (m_rest >= 1.0f) {
            Wake();
            Notify(Localization::Get("notice.rested"));
        }
    }

    /// Пока игрок спит, сервер должен его слышать (SleepServer); реальные секунды
    private void UpdateSleepState(float dt)
    {
        if (!m_isSleeping)
            return;

        m_sleepRepeatTimer -= dt;
        if (m_sleepRepeatTimer > 0.0f)
            return;

        m_sleepRepeatTimer = SleepRules::REPEAT_INTERVAL;
        SendSleepState(true);
    }

    private void Wake()
    {
        if (!m_isSleeping)
            return;

        m_isSleeping = false;
        SendSleepState(false);
    }

    private void SendSleepState(bool isSleeping)
    {
        SleepState state;
        state.isSleeping = isSleeping;

        SerializedValue data;
        if (data.Store(state))
            Session::client.Send(data);
    }

    void Notify(const String&in text)
    {
        m_notice = text;
        m_noticeTimer = 3.0f;
    }

    /// ------------------------------------------ смерть ------------------------------------------

    private void Die()
    {
        Wake();
        m_deathCause = FindDeathCause();
        m_isDead = true;
        m_deathTimer = respawnDelay;
        m_noticeTimer = 0.0f;

        PlayerInventory@ inventory = PlayerItems::local;
        if (inventory !is null)
            inventory.DropAll();
    }

    private void Respawn()
    {
        m_isDead = false;
        Restore(respawnLevel);

        if (m_player !is null)
            m_player.Respawn();
    }

    /// Здоровье, бодрость и тепло - полные, сытость и вода - не меньше level
    private void Restore(float level)
    {
        m_health = 1.0f;
        m_rest = 1.0f;
        m_warmth = 1.0f;
        m_breath = 1.0f;
        m_sickness = 0.0f;
        m_hunger = Math::Max(m_hunger, level);
        m_thirst = Math::Max(m_thirst, level);
    }

    /// ------------------------------------------ сохранение ------------------------------------------

    void StoreState(PlayerState@ state) const
    {
        state.isDead = m_isDead;
        state.deathCause = m_deathCause;
        state.sickness = m_sickness;
        state.isPoisoned = m_isPoisoned;
        state.vitals.clear();
        for (uint i = 0; i < Vitals::COUNT; ++i)
            state.vitals.pushBack(Get(i));
    }

    /// Вещи умершего уже лежат у тела, поэтому загрузка продолжается сразу возрождением
    private void RestoreState(const PlayerState&in state)
    {
        Restore(1.0f);
        if (!state.isValid || state.vitals.size() != Vitals::COUNT)
            return;

        m_deathCause = state.deathCause;

        for (uint i = 0; i < Vitals::COUNT; ++i)
            Set(i, state.vitals[i]);

        if (state.isDead)
            Restore(respawnLevel);
        else {
            m_sickness = state.sickness;
            m_isPoisoned = state.isPoisoned;
        }
    }

    /// ------------------------------------------ консоль ------------------------------------------

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (command == "god") {
            m_isImmortal = arguments == "on" || (arguments.empty() && !m_isImmortal);
            output = m_isImmortal ? "god on" : "god off";
            return true;
        }

        if (!(command == "vitals"))
            return false;

        Vector<String> words = arguments.SplitWords();
        if (words.size() == 0) {
            output = Describe();
            return true;
        }

        if (words.size() != 2 || !words[1].IsNumber()) {
            output = "usage: vitals [health|hunger|thirst|rest|warmth|all <0-100>]";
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

        text += "; felt " + String::FromFloat(m_feltTemperature, 1) + " C";
        if (m_heat > 0.0f)
            text += " (fire +" + String::FromFloat(m_heat, 1) + ")";
        if (Shelter::IsIndoors())
            text += ", indoors +" + String::FromFloat(m_indoorWarmth, 1);
        if (m_isSheltered)
            text += ", sheltered";
        if (m_isInWater)
            text += ", in water";
        if (m_breath < 1.0f)
            text += ", air " + int(m_breath * 100.0f + 0.5f);
        if (m_sickness > 0.0f)
            text += ", sick " + int(m_sickness) + " s";
        if (m_isSleeping)
            text += ", sleeping";
        if (m_isDead)
            text += ", dead";
        return text;
    }
}
