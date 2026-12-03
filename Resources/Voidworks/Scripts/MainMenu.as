/// Главное меню: играть можно только после Host или Connect (Session::IsInGame). После выхода из игры меню
/// показывается снова с причиной. Кнопки и Enter в полях вызывают методы через события в префабе UI.

class MainMenu : ScriptBehaviour
{
    EntityRef<GameObject> menuPanel;
    EntityRef<GameObject> connectPanel;
    EntityRef<UIButton> hostButton;
    EntityRef<UIButton> connectButton;
    EntityRef<UIInputField> addressInput;
    EntityRef<UIInputField> portInput;
    EntityRef<TextMesh> status;

    String defaultAddress = "127.0.0.1";

    private bool m_wasInGame = false;
    private bool m_wasStarted = false;

    void Awake()
    {
        UIInputField@ address = addressInput.get();
        if (address !is null)
            address.SetText(defaultAddress);

        UIInputField@ port = portInput.get();
        if (port !is null)
            port.SetText("" + Session::DEFAULT_PORT);

        m_wasInGame = Session::IsInGame();
        m_wasStarted = Session::IsStarted();

        if (m_wasInGame)
            ShowPanels(false, false);
        else
            ShowMenu("");
    }

    void Update(float dt)
    {
        const bool isInGame = Session::IsInGame();
        const bool isStarted = Session::IsStarted();

        if (isInGame != m_wasInGame) {
            m_wasInGame = isInGame;
            m_wasStarted = isStarted;

            if (isInGame)
                ShowPanels(false, false);
            else
                ShowMenu(GetLeaveText());
            return;
        }

        /// подключение не удалось - сессия закончилась, не дойдя до игры
        if (isStarted != m_wasStarted) {
            m_wasStarted = isStarted;
            if (!isStarted)
                ShowMenu(GetLeaveText());
        }

        SetButtonsInteractable(!isStarted);
    }

    /// ------------------------------------------ события кнопок ------------------------------------------

    void OnHost()
    {
        const String error = Session::Host(Session::DEFAULT_PORT);
        ShowMenu(error.empty() ? "starting..." : error);
    }

    void OnOpenConnect()
    {
        if (Session::IsStarted())
            return;

        ShowPanels(false, true);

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
            SetStatus("enter an address and a port from 0 to 65535");
            return;
        }

        const String error = Session::Connect(address, uint(port));
        ShowMenu(error.empty() ? "connecting to " + address + ":" + port + "..." : error);
    }

    void OnBack()
    {
        ShowMenu("");
    }

    /// ------------------------------------------ отображение ------------------------------------------

    private String GetLeaveText()
    {
        const String reason = Session::GetLeaveReason();
        if (reason.empty())
            return "";
        return "disconnected: " + reason;
    }

    private void ShowMenu(const String&in text)
    {
        ShowPanels(true, false);
        SetStatus(text);
    }

    private void ShowPanels(bool isMenu, bool isConnect)
    {
        GameObject@ menu = menuPanel.get();
        if (menu !is null)
            menu.SetEnabled(isMenu);

        GameObject@ connect = connectPanel.get();
        if (connect !is null)
            connect.SetEnabled(isConnect);
    }

    private void SetStatus(const String&in text)
    {
        TextMesh@ statusText = status.get();
        if (statusText !is null)
            statusText.text = text;
    }

    private void SetButtonsInteractable(bool isInteractable)
    {
        UIButton@ host = hostButton.get();
        if (host !is null && host.IsInteractable() != isInteractable)
            host.SetInteractable(isInteractable);

        UIButton@ connect = connectButton.get();
        if (connect !is null && connect.IsInteractable() != isInteractable)
            connect.SetInteractable(isInteractable);
    }
}
