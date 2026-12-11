/// Экран настроек (GameSettings.as): изменения действуют сразу, на диск попадают при закрытии экрана (MainMenu).

class SettingsMenu : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<GameObject> panel;
    EntityRef<UIInputField> playerNameInput;
    EntityRef<UISlider> volumeSlider;
    EntityRef<UISlider> sensitivitySlider;
    EntityRef<UISlider> fieldOfViewSlider;
    EntityRef<UISlider> autosaveSlider;
    EntityRef<UIToggle> fullscreenToggle;

    private bool m_isOpen = false;
    /// элементы ещё получают значения из настроек: их события настройки не меняют
    private bool m_isLoading = false;

    void Awake()
    {
        ConsoleCommands::Register("language", "language [code]", "show or select the language of the texts", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
    }

    void Update(float dt)
    {
        const bool isOpen = Menu::GetScreen() == MenuScreen::Settings;
        if (isOpen == m_isOpen)
            return;

        m_isOpen = isOpen;
        if (isOpen)
            ShowSettings();
    }

    private void ShowSettings()
    {
        GameSettingsData@ settings = GameSettings::Get();

        m_isLoading = true;
        if (playerNameInput.get() !is null)
            playerNameInput.get().SetText(settings.playerName);
        SetSlider(volumeSlider.get(), settings.volume * 100.0f);
        SetSlider(sensitivitySlider.get(), settings.mouseSensitivity * 100.0f);
        SetSlider(fieldOfViewSlider.get(), settings.fieldOfView);
        SetSlider(autosaveSlider.get(), settings.autosaveInterval);
        if (fullscreenToggle.get() !is null)
            fullscreenToggle.get().SetValue(settings.isFullscreen);
        m_isLoading = false;

        ShowValues();
    }

    private void SetSlider(UISlider@ slider, float value)
    {
        if (slider !is null)
            slider.SetValue(value);
    }

    private float GetSlider(UISlider@ slider, float fallback)
    {
        return slider !is null ? slider.GetValue() : fallback;
    }

    private void ShowValues()
    {
        GameObject@ object = panel.get();
        if (object is null)
            return;

        GameSettingsData@ settings = GameSettings::Get();
        Menu::SetText(object, "VolumeValue", "" + int(settings.volume * 100.0f + 0.5f) + "%");
        Menu::SetText(object, "SensitivityValue", "" + int(settings.mouseSensitivity * 100.0f + 0.5f) + "%");
        Menu::SetText(object, "FieldOfViewValue", "" + int(settings.fieldOfView + 0.5f));
        Menu::SetText(object, "AutosaveValue", Localization::Get("settings.minutes", "count", "" + int(settings.autosaveInterval + 0.5f)));

        GameObject@ languageButton = object.GetOrCreateChild("LanguageButton");
        if (languageButton !is null)
            Menu::SetText(languageButton, "Label", GetLanguageName());
    }

    private int FindLanguage()
    {
        LocalizationManager@ localization = LocalizationManager::Instance();
        const String code = localization.GetLanguage();
        for (uint i = 0; i < localization.GetLanguagesCount(); ++i) {
            if (localization.GetLanguageCode(i) == code)
                return int(i);
        }
        return -1;
    }

    private String GetLanguageName()
    {
        const int index = FindLanguage();
        return index < 0 ? "" : LocalizationManager::Instance().GetLanguageName(uint(index));
    }

    private void SelectLanguage(const String&in code)
    {
        GameSettings::Get().language = code;
        GameSettings::Apply();
        if (m_isOpen)
            ShowValues();
    }

    /// Кнопка с названием языка: следующий по кругу
    void OnLanguage()
    {
        LocalizationManager@ localization = LocalizationManager::Instance();
        const uint count = localization.GetLanguagesCount();
        if (count > 0)
            SelectLanguage(localization.GetLanguageCode(uint(FindLanguage() + 1) % count));
    }

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!(command == "language"))
            return false;

        LocalizationManager@ localization = LocalizationManager::Instance();
        if (arguments.empty()) {
            output = "language " + localization.GetLanguage() + "; languages:";
            for (uint i = 0; i < localization.GetLanguagesCount(); ++i)
                output += " " + localization.GetLanguageCode(i);
            return true;
        }

        SelectLanguage(arguments);
        output = "language " + localization.GetLanguage();
        return true;
    }

    /// Изменился любой элемент экрана
    void OnChanged()
    {
        if (m_isLoading || !m_isOpen)
            return;

        GameSettingsData@ settings = GameSettings::Get();
        settings.volume = GetSlider(volumeSlider.get(), settings.volume * 100.0f) / 100.0f;
        settings.mouseSensitivity = GetSlider(sensitivitySlider.get(), settings.mouseSensitivity * 100.0f) / 100.0f;
        settings.fieldOfView = GetSlider(fieldOfViewSlider.get(), settings.fieldOfView);
        settings.autosaveInterval = GetSlider(autosaveSlider.get(), settings.autosaveInterval);
        if (fullscreenToggle.get() !is null)
            settings.isFullscreen = fullscreenToggle.get().GetValue();
        if (playerNameInput.get() !is null && !playerNameInput.get().GetText().Trim().empty())
            settings.playerName = playerNameInput.get().GetText().Trim();

        GameSettings::Apply();
        ShowValues();
    }
}
