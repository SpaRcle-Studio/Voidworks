/// Экран настроек графики: строки - экземпляры OptionRow с именами из GraphicsOptions. Изменения применяются сразу
/// (Engine::SetGraphicsSettings), в данные пользователя записываются при закрытии экрана (MainMenu), движок
/// загружает их при запуске.

namespace GraphicsOptions
{
    const String PRESET = "Preset";
    const String SHADOWS = "Shadows";
    const String AMBIENT_OCCLUSION = "AmbientOcclusion";
    const String BLOOM = "Bloom";
    const String CLOUDS = "Clouds";
    const String FOG = "Fog";
    const String REFLECTIONS = "Reflections";
    const String ANTI_ALIASING = "AntiAliasing";
    const String VSYNC = "VSync";
    const String FRAME_LIMIT = "FrameLimit";

    /// Пресеты качества: Low, Medium, High, Ultra
    const int PRESETS_COUNT = 4;

    /// Значения строки сглаживания: выключено, FXAA, иначе число сэмплов MSAA
    const int ANTI_ALIASING_OFF = 0;
    const int ANTI_ALIASING_FXAA = 1;

    Engine@ GetEngine()
    {
        Application@ application = ApplicationManager::Instance().GetApplication();
        return application !is null ? application.GetEngine() : null;
    }

    void Save()
    {
        Engine@ engine = GetEngine();
        if (engine !is null && !engine.SaveGraphicsSettings())
            Debug::Instance().Warn("GraphicsOptions::Save() : failed to save the graphics settings");
    }

    /// Строки, которые задаёт пресет
    Vector<String> GetQualityRows()
    {
        Vector<String> rows;
        rows.pushBack(SHADOWS);
        rows.pushBack(AMBIENT_OCCLUSION);
        rows.pushBack(BLOOM);
        rows.pushBack(CLOUDS);
        rows.pushBack(FOG);
        rows.pushBack(REFLECTIONS);
        return rows;
    }

    Vector<String> GetRows()
    {
        Vector<String> rows = GetQualityRows();
        rows.pushBack(ANTI_ALIASING);
        rows.pushBack(VSYNC);
        rows.pushBack(FRAME_LIMIT);
        return rows;
    }

    String GetLabelId(const String&in row)
    {
        if (row == PRESET)
            return "graphics.preset";
        if (row == SHADOWS)
            return "graphics.shadows";
        if (row == AMBIENT_OCCLUSION)
            return "graphics.ambient_occlusion";
        if (row == BLOOM)
            return "graphics.bloom";
        if (row == CLOUDS)
            return "graphics.clouds";
        if (row == FOG)
            return "graphics.fog";
        if (row == REFLECTIONS)
            return "graphics.reflections";
        if (row == ANTI_ALIASING)
            return "graphics.anti_aliasing";
        if (row == VSYNC)
            return "graphics.vsync";
        return "graphics.frame_limit";
    }

    Vector<int> GetValues(const String&in row)
    {
        Vector<int> values;
        if (row == ANTI_ALIASING) {
            values.pushBack(ANTI_ALIASING_OFF);
            values.pushBack(ANTI_ALIASING_FXAA);
            values.pushBack(2);
            values.pushBack(4);
            values.pushBack(8);
        }
        else if (row == VSYNC) {
            values.pushBack(0);
            values.pushBack(1);
        }
        else if (row == FRAME_LIMIT) {
            values.pushBack(0);
            values.pushBack(30);
            values.pushBack(60);
            values.pushBack(120);
            values.pushBack(144);
        }
        else {
            values.pushBack(int(Quality::None));
            values.pushBack(int(Quality::Low));
            values.pushBack(int(Quality::Medium));
            values.pushBack(int(Quality::High));
            /// тени High и Ultra в RenderSettings движка одинаковы, SSAO выше High нет
            if (row == SHADOWS)
                values.pushBack(int(Quality::Extreme));
            else if (!(row == AMBIENT_OCCLUSION))
                values.pushBack(int(Quality::Ultra));
        }
        return values;
    }

    String GetValueText(const String&in row, int value)
    {
        if (row == ANTI_ALIASING) {
            if (value == ANTI_ALIASING_FXAA)
                return Localization::Get("graphics.fxaa");
            return value <= ANTI_ALIASING_OFF ? Localization::Get("graphics.off") : Localization::Get("graphics.samples", "count", "" + value);
        }
        if (row == VSYNC)
            return Localization::Get(value != 0 ? "graphics.on" : "graphics.off");
        if (row == FRAME_LIMIT)
            return value <= 0 ? Localization::Get("graphics.off") : Localization::Get("graphics.fps", "count", "" + value);

        switch (Quality(value)) {
            case Quality::Low: return Localization::Get("graphics.low");
            case Quality::Medium: return Localization::Get("graphics.medium");
            case Quality::High: return Localization::Get("graphics.high");
            case Quality::Ultra: return Localization::Get("graphics.ultra");
            case Quality::Extreme: return Localization::Get("graphics.extreme");
        }
        return Localization::Get("graphics.off");
    }

    String GetPresetText(int preset)
    {
        switch (preset) {
            case 0: return Localization::Get("graphics.low");
            case 1: return Localization::Get("graphics.medium");
            case 2: return Localization::Get("graphics.high");
        }
        return Localization::Get("graphics.ultra");
    }

    /// Значения строк GetQualityRows для пресета
    Vector<int> GetPresetValues(int preset)
    {
        Vector<int> values;
        if (preset == 0) {
            values.pushBack(int(Quality::Low));
            values.pushBack(int(Quality::None));
            values.pushBack(int(Quality::Low));
            values.pushBack(int(Quality::Low));
            values.pushBack(int(Quality::Low));
            values.pushBack(int(Quality::None));
        }
        else if (preset == 1) {
            values.pushBack(int(Quality::Medium));
            values.pushBack(int(Quality::Low));
            values.pushBack(int(Quality::Medium));
            values.pushBack(int(Quality::Medium));
            values.pushBack(int(Quality::Medium));
            values.pushBack(int(Quality::None));
        }
        else if (preset == 2) {
            values.pushBack(int(Quality::High));
            values.pushBack(int(Quality::High));
            values.pushBack(int(Quality::High));
            values.pushBack(int(Quality::High));
            values.pushBack(int(Quality::High));
            values.pushBack(int(Quality::None));
        }
        else {
            values.pushBack(int(Quality::Extreme));
            values.pushBack(int(Quality::High));
            values.pushBack(int(Quality::Ultra));
            values.pushBack(int(Quality::Ultra));
            values.pushBack(int(Quality::Ultra));
            values.pushBack(int(Quality::Medium));
        }
        return values;
    }

    int GetValue(ActiveGraphicsSettings@ settings, const String&in row)
    {
        if (row == SHADOWS)
            return int(settings.shadowsQuality);
        if (row == AMBIENT_OCCLUSION)
            return int(settings.SSAO);
        if (row == BLOOM)
            return int(settings.bloom);
        if (row == CLOUDS)
            return int(settings.volumetricClouds);
        if (row == FOG)
            return int(settings.volumetricFog);
        if (row == REFLECTIONS)
            return int(settings.SSR);
        if (row == ANTI_ALIASING) {
            if (settings.MSAA > 1)
                return int(settings.MSAA);
            return settings.FXAA ? ANTI_ALIASING_FXAA : ANTI_ALIASING_OFF;
        }
        if (row == VSYNC)
            return settings.vsync ? 1 : 0;
        if (row == FRAME_LIMIT)
            return settings.framerateLimit.hasValue() ? int(settings.framerateLimit.get()) : 0;
        return 0;
    }

    void SetValue(ActiveGraphicsSettings@ settings, const String&in row, int value)
    {
        if (row == SHADOWS)
            settings.shadowsQuality = Quality(value);
        else if (row == AMBIENT_OCCLUSION)
            settings.SSAO = Quality(value);
        else if (row == BLOOM)
            settings.bloom = Quality(value);
        else if (row == CLOUDS)
            settings.volumetricClouds = Quality(value);
        else if (row == FOG)
            settings.volumetricFog = Quality(value);
        else if (row == REFLECTIONS)
            settings.SSR = Quality(value);
        else if (row == ANTI_ALIASING) {
            settings.FXAA = value == ANTI_ALIASING_FXAA;
            settings.MSAA = value > ANTI_ALIASING_FXAA ? uint8(value) : uint8(1);
        }
        else if (row == VSYNC)
            settings.vsync = value != 0;
        else if (row == FRAME_LIMIT) {
            Optional<uint> limit;
            if (value > 0)
                limit.set(uint(value));
            settings.framerateLimit = limit;
        }
    }

    /// Индекс значения в списке строки, -1 - нет в списке. Сглаживание движок хранит как предел числа сэмплов
    int FindIndex(const String&in row, int value)
    {
        Vector<int> values = GetValues(row);
        int found = -1;
        for (uint i = 0; i < values.size(); ++i) {
            if (values[i] == value)
                return int(i);
            if (row == ANTI_ALIASING && values[i] < value)
                found = int(i);
        }
        return found;
    }

    /// -1 - качество не совпадает ни с одним пресетом
    int FindPreset(ActiveGraphicsSettings@ settings)
    {
        Vector<String> rows = GetQualityRows();
        for (int preset = 0; preset < PRESETS_COUNT; ++preset) {
            Vector<int> values = GetPresetValues(preset);
            bool isMatch = true;
            for (uint i = 0; i < rows.size() && isMatch; ++i)
                isMatch = GetValue(settings, rows[i]) == values[i];
            if (isMatch)
                return preset;
        }
        return -1;
    }
}

class GraphicsMenu : ScriptBehaviour, IMenuOptionListener
{
    void OnEnable()
    {
        Engine@ engine = GraphicsOptions::GetEngine();
        if (engine !is null)
            ShowSettings(engine.GetGraphicsSettings());
    }

    private MenuOption@ FindOption(const String&in row)
    {
        MenuOption@ option;
        GameObject@ child = gameObject.GetOrCreateChild(row);
        if (child !is null)
            child.GetComponent(@option);
        return option;
    }

    private void ShowSettings(ActiveGraphicsSettings@ settings)
    {
        MenuOption@ preset = FindOption(GraphicsOptions::PRESET);
        if (preset !is null) {
            Vector<String> texts;
            for (int i = 0; i < GraphicsOptions::PRESETS_COUNT; ++i)
                texts.pushBack(GraphicsOptions::GetPresetText(i));
            preset.SetLabel(Localization::Get(GraphicsOptions::GetLabelId(GraphicsOptions::PRESET)));
            preset.SetValues(texts, GraphicsOptions::FindPreset(settings));
            if (preset.GetIndex() < 0)
                preset.SetCustomValue(Localization::Get("graphics.custom"));
        }

        Vector<String> rows = GraphicsOptions::GetRows();
        for (uint i = 0; i < rows.size(); ++i) {
            MenuOption@ option = FindOption(rows[i]);
            if (option is null)
                continue;

            Vector<int> values = GraphicsOptions::GetValues(rows[i]);
            Vector<String> texts;
            for (uint j = 0; j < values.size(); ++j)
                texts.pushBack(GraphicsOptions::GetValueText(rows[i], values[j]));

            const int value = GraphicsOptions::GetValue(settings, rows[i]);
            option.SetLabel(Localization::Get(GraphicsOptions::GetLabelId(rows[i])));
            option.SetValues(texts, GraphicsOptions::FindIndex(rows[i], value));
            if (option.GetIndex() < 0)
                option.SetCustomValue(GraphicsOptions::GetValueText(rows[i], value));
        }
    }

    void OnMenuOptionChanged(MenuOption@ option)
    {
        Engine@ engine = GraphicsOptions::GetEngine();
        if (engine is null || option.GetIndex() < 0)
            return;

        ActiveGraphicsSettings@ settings = engine.GetGraphicsSettings();
        const String row = option.GetName();
        if (row == GraphicsOptions::PRESET) {
            Vector<String> rows = GraphicsOptions::GetQualityRows();
            Vector<int> values = GraphicsOptions::GetPresetValues(option.GetIndex());
            for (uint i = 0; i < rows.size(); ++i)
                GraphicsOptions::SetValue(settings, rows[i], values[i]);
        }
        else {
            Vector<int> values = GraphicsOptions::GetValues(row);
            GraphicsOptions::SetValue(settings, row, values[uint(option.GetIndex())]);
        }

        engine.SetGraphicsSettings(settings);
        ShowSettings(settings);
    }
}
