/// Настройки игрока и его постоянный номер. Хранятся в своём слоте сохранений, отдельно от миров.

class GameSettingsData
{
    /// по нему сервер находит игрока в сохранённом мире
    String playerId;
    String playerName = "Player";
    /// код языка из Localization/Languages.json; пусто - язык системы
    String language;
    float volume = 1.0f;
    float mouseSensitivity = 1.0f;
    float fieldOfView = 60.0f;
    /// минуты, 0 - автосохранение выключено
    float autosaveInterval = 10.0f;
    bool isFullscreen = false;
}

namespace GameSettings
{
    const String GROUP = "profile";
    const String SLOT = "settings";
    const String FILE = "settings.json";

    /// Глобальные переменные сбрасываются при перезагрузке скриптов: настройки загружаются заново при первом обращении
    GameSettingsData data;
    bool isLoaded = false;

    GameSettingsData@ Get()
    {
        if (!isLoaded)
            Load();
        return data;
    }

    void Load()
    {
        isLoaded = true;

        SaveSlot@ slot = SaveSystem::Instance().OpenSlot(GROUP, SLOT);
        if (slot !is null && slot.HasFile(FILE)) {
            GameSettingsData loaded;
            if (DeserializeScriptValue(slot.GetFile(FILE), loaded))
                data = loaded;
            else
                Debug::Instance().Warn("GameSettings::Load() : the settings are corrupted, defaults are used");
        }

        if (data.playerId.empty()) {
            data.playerId = "player_" + Random::Instance().Int64();
            Save();
        }

        /// тесты не зависят от языка игрока
        if (Automation::Instance().IsEnabled())
            data.language = "en";
    }

    void Save()
    {
        SaveSlot@ slot = SaveSystem::Instance().OpenSlot(GROUP, SLOT);
        if (slot is null || !slot.SetFile(FILE, SerializeScriptValue(data)) || !SaveSystem::Instance().FlushSlot(GROUP, SLOT))
            Debug::Instance().Warn("GameSettings::Save() : " + SaveSystem::Instance().GetError());
    }

    /// Чувствительность и угол обзора применяет PlanetPlayer. Под управлением Automation окно не трогаем
    void Apply()
    {
        AudioMixer::Instance().SetMasterVolume(Get().volume);

        LocalizationManager::Instance().SetLanguage(Get().language);

        if (Automation::Instance().IsEnabled())
            return;

        Engine@ engine = ApplicationManager::Instance().GetApplication().GetEngine();
        if (engine !is null && engine.IsFullscreen() != Get().isFullscreen)
            engine.SetFullscreen(Get().isFullscreen);
    }
}
