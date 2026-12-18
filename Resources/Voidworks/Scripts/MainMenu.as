/// Меню: главное (вне игры) и паузы (Escape в игре), новая игра, подключение и вопросы с подтверждением. Списки миров
/// и сценариев - WorldListMenu.as, настройки - SettingsMenu.as, графика - GraphicsMenu.as. Экраны - префабы
/// Prefabs/UI/Menu внутри UI.prefab, кнопки и Enter в полях вызывают методы через события в них.
/// Сохраняет и загружает мир только хост: у подключившегося игрока этих кнопок нет, а уход не требует сохранения.
/// В одиночной игре открытое меню останавливает игровое время, в сетевой мир продолжает жить.

enum MenuScreen
{
    None,
    Main,
    Pause,
    NewGame,
    Join,
    Worlds,
    Scenarios,
    Settings,
    Confirm,
    Graphics
}

/// Что сделать после ответа на вопрос
enum MenuAction
{
    None,
    Leave,
    Quit,
    LoadWorld,
    DeleteWorld
}

namespace Menu
{
    /// Выставляет MainMenu каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    MainMenu@ main;

    /// Меню открыто поверх игры: персонаж не слушается
    bool IsOpen()
    {
        return main !is null && main.GetScreen() != MenuScreen::None;
    }

    MenuScreen GetScreen()
    {
        return main !is null ? main.GetScreen() : MenuScreen::None;
    }

    TextMesh@ FindText(GameObject@ parent, const String&in name)
    {
        TextMesh@ text;
        GameObject@ child = parent.GetOrCreateChild(name);
        if (child !is null)
            child.GetComponent(@text);
        return text;
    }

    UIButton@ FindButton(GameObject@ parent, const String&in name)
    {
        UIButton@ button;
        GameObject@ child = parent.GetOrCreateChild(name);
        if (child !is null)
            child.GetComponent(@button);
        return button;
    }

    void SetText(GameObject@ parent, const String&in name, const String&in text)
    {
        TextMesh@ mesh = FindText(parent, name);
        if (mesh !is null && !(mesh.text == text))
            mesh.text = text;
    }

    void SetInteractable(GameObject@ parent, const String&in name, bool isInteractable)
    {
        UIButton@ button = FindButton(parent, name);
        if (button is null || button.IsInteractable() == isInteractable)
            return;

        button.SetInteractable(isInteractable);

        TextMesh@ label = FindText(button.GetGameObject(), "Label");
        if (label !is null)
            label.SetSubtreeOpacity(isInteractable ? 1.0f : 0.35f);
    }

    void SetEnabled(GameObject@ parent, const String&in name, bool isEnabled)
    {
        GameObject@ child = parent.GetOrCreateChild(name);
        if (child !is null && child.IsEnabled() != isEnabled)
            child.SetEnabled(isEnabled);
    }
}

class MainMenu : ScriptBehaviour
{
    EntityRef<GameObject> mainPanel;
    EntityRef<GameObject> pausePanel;
    EntityRef<GameObject> newGamePanel;
    EntityRef<GameObject> joinPanel;
    EntityRef<GameObject> worldsPanel;
    EntityRef<GameObject> settingsPanel;
    EntityRef<GameObject> confirmPanel;
    EntityRef<GameObject> graphicsPanel;

    EntityRef<UIInputField> worldNameInput;
    EntityRef<UIInputField> worldPortInput;
    EntityRef<UIToggle> worldPublicToggle;
    EntityRef<UIInputField> addressInput;
    EntityRef<UIInputField> portInput;

    String defaultAddress = "127.0.0.1";

    private MenuScreen m_screen = MenuScreen::None;
    /// куда возвращает "назад" из вопроса
    private MenuScreen m_confirmOrigin = MenuScreen::Main;
    private bool m_isShown = false;

    private bool m_wasInGame = false;
    private bool m_wasStarted = false;
    private bool m_wasStarting = false;

    private MenuAction m_action = MenuAction::None;
    /// мир для LoadWorld и DeleteWorld
    private String m_actionSlot;
    private bool m_isActionPublic = false;
    private uint m_actionPort = 0;
    /// действие ждёт записи мира
    private bool m_isActionSaving = false;

    /// Escape, который закрыл инвентарь или поле ввода, меню не открывает
    private bool m_wasInputBusy = false;
    private bool m_isPausedByMenu = false;

    void Awake()
    {
        @Menu::main = this;

        SetFieldText(addressInput.get(), defaultAddress);
        SetFieldText(portInput.get(), "" + Session::DEFAULT_PORT);
        SetFieldText(worldPortInput.get(), "" + Session::DEFAULT_PORT);

        m_wasInGame = Session::IsInGame();
        m_wasStarted = Session::IsStarted();
        m_isShown = false;

        if (!m_wasInGame && m_screen == MenuScreen::None)
            Show(MenuScreen::Main);
        else
            Show(m_screen);
    }

    void OnDestroy()
    {
        SetGamePaused(false);
        if (Menu::main is this)
            @Menu::main = null;
    }

    MenuScreen GetScreen() const
    {
        return m_screen;
    }

    /// ------------------------------------------ обновление ------------------------------------------

    void Update(float dt)
    {
        @Menu::main = this;

        UpdateSession();
        UpdateAction();
        HandleEscape();

        if (m_screen == MenuScreen::Main)
            UpdateMainPanel();
        else if (m_screen == MenuScreen::Pause)
            UpdatePausePanel();

        SetGamePaused(Session::IsInGame() && m_screen != MenuScreen::None && World::server !is null && Session::IsHost()
            && !World::server.IsPublic());

        m_wasInputBusy = Input::Instance().IsKeyboardCaptured() || PlayerItems::IsInventoryOpen() || Building::IsMenuOpen() || PlayerControl::IsHandwork();
    }

    private void UpdateSession()
    {
        const bool isInGame = Session::IsInGame();
        const bool isStarted = Session::IsStarted();
        const bool isStarting = World::server !is null && World::server.IsStarting();

        if (isInGame != m_wasInGame) {
            m_wasInGame = isInGame;
            Show(isInGame ? MenuScreen::None : MenuScreen::Main);
            if (!isInGame)
                SetStatus(GetLeaveText());
        }
        else if (!isStarted && !isStarting && (m_wasStarted || m_wasStarting)) {
            /// не дошло до игры: подключение или запуск мира не удались
            if (m_screen == MenuScreen::None)
                Show(MenuScreen::Main);
            SetStatus(GetLeaveText());
        }

        m_wasStarted = isStarted;
        m_wasStarting = isStarting;
    }

    private void HandleEscape()
    {
        Input@ input = Input::Instance();
        if (!input.GetKeyDown(KeyCode::Escape) || input.IsKeyboardCaptured() || m_wasInputBusy || PlayerItems::IsInventoryOpen()
            || Building::IsMenuOpen())
            return;

        if (m_screen == MenuScreen::None) {
            if (Session::IsInGame())
                Show(MenuScreen::Pause);
            return;
        }

        OnBack();
    }

    private void UpdateMainPanel()
    {
        GameObject@ panel = mainPanel.get();
        if (panel is null)
            return;

        const bool isIdle = !Session::IsStarted() && (World::server is null || !World::server.IsStarting());
        Menu::SetInteractable(panel, "ContinueButton", isIdle && WorldListMenu::HasWorlds());
        Menu::SetInteractable(panel, "NewGameButton", isIdle);
        Menu::SetInteractable(panel, "LoadButton", isIdle && WorldListMenu::HasWorlds());
        Menu::SetInteractable(panel, "JoinButton", isIdle);
        Menu::SetInteractable(panel, "ScenariosButton", isIdle);
    }

    private void UpdatePausePanel()
    {
        GameObject@ panel = pausePanel.get();
        if (panel is null || World::server is null)
            return;

        const bool isHost = Session::IsHost();
        const WorldSaveStatus status = World::server.GetSaveStatus();
        Menu::SetInteractable(panel, "SaveButton", isHost && status != WorldSaveStatus::Saving);
        Menu::SetInteractable(panel, "LoadButton", isHost && status != WorldSaveStatus::Saving && WorldListMenu::HasWorlds());

        Menu::SetText(panel, "World", GetWorldText(isHost));

        String text;
        if (!isHost)
            text = Localization::Get("status.host_saves");
        else if (status == WorldSaveStatus::Saving)
            text = Localization::Get("status.saving");
        else if (status == WorldSaveStatus::Done)
            text = Localization::Get("status.saved");
        else if (status == WorldSaveStatus::Failed)
            text = World::server.GetSaveError();
        Menu::SetText(panel, "Status", text);
    }

    private String GetWorldText(bool isHost)
    {
        if (!isHost)
            return Localization::Get("world.remote", "ping", "" + int(Session::client.GetRoundTripTime() * 1000.0f + 0.5f));

        const String name = World::server.GetName();
        if (!World::server.IsPublic())
            return Localization::Get("world.single", "name", name);
        return Localization::Get("world.public", "name", name, "port", "" + World::server.GetPort(), "players", "" + Session::server.GetPeersCount());
    }

    private void SetGamePaused(bool isPaused)
    {
        if (isPaused == m_isPausedByMenu)
            return;

        m_isPausedByMenu = isPaused;
        GameClock::Instance().SetPaused(isPaused);
    }

    /// ------------------------------------------ экраны ------------------------------------------

    void Show(MenuScreen screen)
    {
        if (m_isShown && m_screen == screen)
            return;

        /// Экран закрывает и обрыв связи. Тесты работают с настройками игрока и не должны их менять
        if (m_isShown && !Automation::Instance().IsEnabled()) {
            if (m_screen == MenuScreen::Settings)
                GameSettings::Save();
            else if (m_screen == MenuScreen::Graphics)
                GraphicsOptions::Save();
        }

        m_isShown = true;
        m_screen = screen;
        SetPanelEnabled(mainPanel.get(), screen == MenuScreen::Main);
        SetPanelEnabled(pausePanel.get(), screen == MenuScreen::Pause);
        SetPanelEnabled(newGamePanel.get(), screen == MenuScreen::NewGame);
        SetPanelEnabled(joinPanel.get(), screen == MenuScreen::Join);
        SetPanelEnabled(worldsPanel.get(), screen == MenuScreen::Worlds || screen == MenuScreen::Scenarios);
        SetPanelEnabled(settingsPanel.get(), screen == MenuScreen::Settings);
        SetPanelEnabled(confirmPanel.get(), screen == MenuScreen::Confirm);
        SetPanelEnabled(graphicsPanel.get(), screen == MenuScreen::Graphics);
    }

    private void SetPanelEnabled(GameObject@ panel, bool isEnabled)
    {
        if (panel !is null && panel.IsEnabled() != isEnabled)
            panel.SetEnabled(isEnabled);
    }

    private void SetFieldText(UIInputField@ field, const String&in text)
    {
        if (field !is null)
            field.SetText(text);
    }

    /// Строка главного меню; панель новой игры и подключения показывают её же своей строкой
    void SetStatus(const String&in text)
    {
        if (mainPanel.get() !is null)
            Menu::SetText(mainPanel.get(), "Status", text);
        if (newGamePanel.get() !is null)
            Menu::SetText(newGamePanel.get(), "Status", text);
        if (joinPanel.get() !is null)
            Menu::SetText(joinPanel.get(), "Status", text);
    }

    private String GetLeaveText()
    {
        if (m_wasStarting && World::server !is null && !World::server.GetStartError().empty())
            return World::server.GetStartError();

        const String reason = Session::GetLeaveReason();
        return reason.empty() ? "" : Localization::Get("status.disconnected", "reason", "@disconnect." + reason);
    }

    /// ------------------------------------------ кнопки ------------------------------------------

    void OnBack()
    {
        if (m_screen == MenuScreen::Confirm) {
            if (!m_isActionSaving) {
                m_action = MenuAction::None;
                Show(m_confirmOrigin);
            }
            return;
        }

        if (m_screen == MenuScreen::Graphics) {
            Show(MenuScreen::Settings);
            return;
        }

        if (m_screen == MenuScreen::Pause) {
            Show(MenuScreen::None);
            return;
        }

        Show(Session::IsInGame() ? MenuScreen::Pause : MenuScreen::Main);
    }

    void OnContinue()
    {
        const String slot = WorldListMenu::GetLatestSlot();
        if (slot.empty() || World::server is null)
            return;

        const String error = World::server.Load(slot, false, Session::DEFAULT_PORT);
        SetStatus(error.empty() ? Localization::Get("status.loading") : error);
    }

    void OnOpenNewGame()
    {
        SetStatus("");
        SetFieldText(worldNameInput.get(), Localization::Get("menu.default_world_name"));
        Show(MenuScreen::NewGame);
    }

    void OnStartNewGame()
    {
        UIInputField@ nameField = worldNameInput.get();
        UIInputField@ portField = worldPortInput.get();
        UIToggle@ publicToggle = worldPublicToggle.get();
        if (nameField is null || portField is null || publicToggle is null || World::server is null)
            return;

        const int port = Session::ParsePort(portField.GetText().Trim());
        if (publicToggle.GetValue() && port < 0) {
            SetStatus(Localization::Get("error.port"));
            return;
        }

        WorldStart start;
        start.name = nameField.GetText().Trim();
        if (start.name.empty())
            start.name = Localization::Get("menu.default_world_name");
        start.isPublic = publicToggle.GetValue();
        start.port = port < 0 ? Session::DEFAULT_PORT : uint(port);

        World::server.StartNew(start);
        SetStatus(Localization::Get("status.starting"));
        Show(MenuScreen::Main);
    }

    void OnOpenWorlds()
    {
        WorldListMenu::Open(false);
        Show(MenuScreen::Worlds);
    }

    void OnOpenScenarios()
    {
        WorldListMenu::Open(true);
        Show(MenuScreen::Scenarios);
    }

    void OnOpenSettings()
    {
        Show(MenuScreen::Settings);
    }

    void OnOpenGraphics()
    {
        Show(MenuScreen::Graphics);
    }

    void OnOpenJoin()
    {
        SetStatus("");
        Show(MenuScreen::Join);

        UIInputField@ address = addressInput.get();
        if (address !is null)
            address.ActivateInput();
    }

    void OnJoin()
    {
        UIInputField@ addressField = addressInput.get();
        UIInputField@ portField = portInput.get();
        if (addressField is null || portField is null)
            return;

        const String address = addressField.GetText().Trim();
        const int port = Session::ParsePort(portField.GetText().Trim());

        if (address.empty() || port < 0) {
            SetStatus(Localization::Get("error.address"));
            return;
        }

        const String error = Session::Connect(address, uint(port));
        Show(MenuScreen::Main);
        SetStatus(error.empty() ? Localization::Get("status.connecting", "address", address, "port", "" + port) : error);
    }

    void OnSave()
    {
        if (World::server !is null)
            World::server.Save();
    }

    void OnLeave()
    {
        if (Session::IsHost())
            Ask(MenuAction::Leave, Localization::Get("question.leave"), "question.leave_save", "question.leave_discard");
        else
            Session::Leave();
    }

    void OnQuit()
    {
        if (Session::IsInGame() && Session::IsHost())
            Ask(MenuAction::Quit, Localization::Get("question.quit"), "question.quit_save", "question.quit_discard");
        else
            Quit();
    }

    private void Quit()
    {
        Session::Leave();

        Engine@ engine = ApplicationManager::Instance().GetApplication().GetEngine();
        if (engine !is null)
            engine.RequestQuit();
    }

    /// ------------------------------------------ вопросы ------------------------------------------

    /// Загрузка поверх идущей игры теряет несохранённое, удаление необратимо
    void AskWorld(MenuAction action, const String&in slot, const String&in name, bool isPublic, uint port)
    {
        m_actionSlot = slot;
        m_isActionPublic = isPublic;
        m_actionPort = port;

        if (action == MenuAction::DeleteWorld)
            Ask(action, Localization::Get("question.delete", "name", name), "menu.delete", "");
        else
            Ask(action, Localization::Get("question.load", "name", name), "menu.load", "");
    }

    /// Подписи кнопок - id сообщений; второй кнопки нет, если secondId пуст
    private void Ask(MenuAction action, const String&in question, const String&in firstId, const String&in secondId)
    {
        GameObject@ panel = confirmPanel.get();
        if (panel is null)
            return;

        m_action = action;
        m_isActionSaving = false;
        m_confirmOrigin = m_screen;

        Menu::SetText(panel, "Question", question);
        SetButtonText(panel, "FirstButton", Localization::Get(firstId));
        SetButtonText(panel, "SecondButton", Localization::Get(secondId));
        Menu::SetEnabled(panel, "SecondButton", !secondId.empty());
        Show(MenuScreen::Confirm);
        SetConfirmInteractable(true);
    }

    private void SetButtonText(GameObject@ panel, const String&in name, const String&in text)
    {
        GameObject@ button = panel.GetOrCreateChild(name);
        if (button !is null)
            Menu::SetText(button, "Label", text);
    }

    private void SetConfirmInteractable(bool isInteractable)
    {
        GameObject@ panel = confirmPanel.get();
        if (panel is null)
            return;

        Menu::SetInteractable(panel, "FirstButton", isInteractable);
        Menu::SetInteractable(panel, "SecondButton", isInteractable);
        Menu::SetInteractable(panel, "BackButton", isInteractable);
    }

    void OnConfirmFirst()
    {
        if (World::server is null || m_isActionSaving)
            return;

        if (m_action == MenuAction::Leave || m_action == MenuAction::Quit) {
            m_isActionSaving = true;
            SetConfirmInteractable(false);
            Menu::SetText(confirmPanel.get(), "Question", Localization::Get("status.saving"));
            World::server.Save();
            return;
        }

        const MenuAction action = m_action;
        m_action = MenuAction::None;

        if (action == MenuAction::DeleteWorld) {
            WorldSaves::Delete(m_actionSlot);
            WorldListMenu::Open(false);
            Show(m_confirmOrigin);
            return;
        }

        if (action == MenuAction::LoadWorld) {
            const String error = World::server.Load(m_actionSlot, m_isActionPublic, m_actionPort);
            if (error.empty())
                return;

            Show(m_confirmOrigin);
            WorldListMenu::SetStatus(error);
        }
    }

    void OnConfirmSecond()
    {
        const MenuAction action = m_action;
        m_action = MenuAction::None;

        if (action == MenuAction::Leave)
            Session::Leave();
        else if (action == MenuAction::Quit)
            Quit();
    }

    /// Мир записан - можно уходить; не записался - остаёмся с причиной, чтобы не потерять его
    private void UpdateAction()
    {
        if (!m_isActionSaving || World::server is null)
            return;

        const WorldSaveStatus status = World::server.GetSaveStatus();
        if (status == WorldSaveStatus::Saving)
            return;

        const MenuAction action = m_action;
        m_isActionSaving = false;

        if (status == WorldSaveStatus::Failed) {
            SetConfirmInteractable(true);
            Menu::SetText(confirmPanel.get(), "Question", World::server.GetSaveError());
            return;
        }

        m_action = MenuAction::None;
        if (action == MenuAction::Quit)
            Quit();
        else
            Session::Leave();
    }
}
