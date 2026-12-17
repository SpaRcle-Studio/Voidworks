/// Звуки мира у игрока (Audio/World, делает Tools/build_world_sounds.py): фон - ветер, дождь, редкие птицы днём, сверчки
/// ночью, берег; огонь звучит из своего места; шаги - по тому, на чём стоит игрок. Звуки действий просят другие скрипты -
/// Sounds::Play и Sounds::PlayNext. Сами файлы - в модах: нет файла - нет звука. Пока персонаж прибывает (Arrival.as), мир
/// молчит.
/// Консоль: sounds - что звучит и почему; sounds bird - крик птицы сейчас.

namespace Sounds
{
    const String FOLDER = "Voidworks/Audio/World/";
    const String ACTIONS = "pickup craft eat drink break door splash recall";
    const String ACTIONS_WITH_VARIANTS = "step_water step_wood dig hammer knap knap_dull clay";

    /// Выставляет WorldSounds каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    WorldSounds@ local;

    /// Короткие звуки держатся загруженными: пока файл читается, первое срабатывание было бы немым
    Vector<ResourceRef<Sound>> loaded;
    /// уже пройденные при загрузке: один звук называют многие описания
    Vector<String> names;

    void Preload(uint variants, uint birds)
    {
        loaded.clear();
        for (uint i = 0; i < birds; ++i)
            Load("bird_" + i);

        const Vector<String> single = ACTIONS.Split(" ");
        for (uint i = 0; i < single.size(); ++i)
            Load(single[i]);

        const Vector<String> varied = ACTIONS_WITH_VARIANTS.Split(" ");
        for (uint i = 0; i < varied.size(); ++i)
            LoadVariants(varied[i], variants);

        /// звуки, которые называет контент модов
        Ground::Find(0);
        for (uint i = 0; i < Ground::materials.size(); ++i)
            LoadVariants("step_" + Ground::materials[i].sound, variants);
        for (uint i = 0; i < BuildParts::GetCount(); ++i)
            LoadVariants("step_" + BuildParts::definitions[i].sound, variants);
        Harvest::Find("", "");
        for (uint i = 0; i < Harvest::definitions.size(); ++i) {
            LoadVariants(Harvest::definitions[i].sound, variants);
            if (!Harvest::definitions[i].fallSound.empty())
                Load(Harvest::definitions[i].fallSound);
        }
        names.clear();
    }

    bool HasFile(const String&in name)
    {
        return Path("Resources/" + FOLDER + name + ".wav").IsFile();
    }

    void LoadVariants(const String&in name, uint variants)
    {
        for (uint i = 0; i < variants; ++i)
            Load(name + "_" + i);
    }

    void Load(const String&in name)
    {
        for (uint i = 0; i < names.size(); ++i) {
            if (names[i] == name)
                return;
        }
        names.pushBack(name);
        if (!HasFile(name))
            return;

        ResourceRef<Sound> sound;
        sound.setId(FOLDER + name + ".wav");
        sound.ForceLoad();
        loaded.pushBack(sound);
    }

    void Play(const String&in name, float volume = 1.0f)
    {
        if (local !is null)
            local.Play(name, volume);
    }

    /// Звук с вариантами name_0, name_1...: по очереди и с немного разной высотой
    void PlayNext(const String&in name, float volume = 1.0f)
    {
        if (local !is null)
            local.PlayNext(name, volume);
    }
}

/// Источник в мире: горит ближайший огонь
class FireSound
{
    GameObject@ object;
    AudioSource@ source;
    bool isPlaying = false;
}

class WorldSounds : ScriptBehaviour, IConsoleCommandHandler
{
    uint variants = 3;
    /// раз в столько секунд пересчитывается фон и ищутся огни
    float ambienceInterval = 0.25f;
    float ambienceFade = 2.0f;

    /// м/с: тише не слышно, от сильного - в полную громкость
    float windCalm = 1.5f;
    float windStrong = 16.0f;
    float windVolume = 0.6f;
    float rainVolume = 0.65f;
    /// Одиночные крики bird_0, bird_1... через случайное время, последние birdsMemory не повторяются
    uint birdsVariants = 8;
    uint birdsMemory = 4;
    float birdsVolume = 0.3f;
    float birdsPauseMin = 40.0f;
    float birdsPauseMax = 150.0f;
    float cricketsVolume = 0.2f;
    float shoreVolume = 0.55f;
    float shoreDistance = 26.0f;
    /// доля звуков улицы в помещении и под водой
    float indoorShare = 0.35f;
    float underwaterShare = 0.1f;
    /// холоднее - ни птиц, ни сверчков
    float birdsTemperature = 4.0f;
    float cricketsTemperature = 5.0f;

    uint fireCount = 2;
    float fireDistance = 22.0f;
    float fireVolume = 0.9f;

    /// метры между шагами
    float walkStride = 2.2f;
    float runStride = 3.6f;
    float runSpeed = 7.0f;
    float stepVolume = 0.5f;
    float swimInterval = 1.1f;

    private SoundSet m_sounds;
    private Vector<FireSound@> m_fires;
    private Vector<FVector3> m_burning;
    private Vector<String> m_variantNames;
    private Vector<uint> m_variantNext;

    private float m_timer = 0.0f;
    /// громкость птиц сейчас и секунды до следующего крика
    private float m_birds = 0.0f;
    private float m_birdTimer = 30.0f;
    private Vector<uint> m_lastBirds;
    /// до воды по восьми сторонам, м; проверяется одна за раз
    private Vector<float> m_shore;
    private uint m_shoreSide = 0;

    private FVector3 m_lastPosition;
    private bool m_hasLastPosition = false;
    private float m_walked = 0.0f;
    private float m_swimTimer = 0.0f;
    private bool m_wasInWater = false;
    private String m_ground;
    /// нативный объект: временный LayerMask() создавался бы в куче на каждый шаг
    private LayerMask m_anyLayers;
    private bool m_isReady = false;

    void Awake()
    {
        /// хендлы на нативные объекты после перезагрузки скриптов null
        m_isReady = false;
        m_fires.clear();
        ConsoleCommands::Register("sounds", "sounds [bird]", "ambience and the ground under the player", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
        if (Sounds::local is this)
            @Sounds::local = null;
    }

    void Play(const String&in name, float volume)
    {
        if (m_isReady)
            m_sounds.Play(name, volume, Random::Instance().Float(0.96f, 1.04f));
    }

    void PlayNext(const String&in name, float volume)
    {
        int index = -1;
        for (uint i = 0; i < m_variantNames.size(); ++i) {
            if (m_variantNames[i] == name)
                index = int(i);
        }
        if (index < 0) {
            index = int(m_variantNames.size());
            m_variantNames.pushBack(name);
            m_variantNext.pushBack(0);
        }

        const uint variant = m_variantNext[uint(index)];
        m_variantNext[uint(index)] = (variant + 1) % variants;
        if (m_isReady)
            m_sounds.Play(name + "_" + variant, volume, Random::Instance().Float(0.92f, 1.08f));
    }

    void Update(float dt)
    {
        @Sounds::local = this;
        if (!m_isReady && !Initialize())
            return;

        m_sounds.Update(dt);

        const bool isActive = Session::IsInGame() && LocalPlayer::local !is null && LocalPlayer::local.IsSpawned() && !Arrival::IsActive();
        m_timer -= dt;
        if (m_timer <= 0.0f) {
            m_timer = ambienceInterval;
            UpdateAmbience(isActive);
            UpdateFires(isActive);
        }
        UpdateBirds(dt);

        if (isActive)
            UpdateSteps(dt);
        else
            m_hasLastPosition = false;
    }

    private bool Initialize()
    {
        GameObject@ camera = PlayerItems::local is null ? null : PlayerItems::local.camera.get();
        if (camera is null)
            return false;

        Sounds::Preload(variants, birdsVariants);
        m_sounds.Initialize(camera, "World Sounds", "World");
        for (uint i = 0; i < fireCount; ++i) {
            FireSound@ fire = FireSound();
            @fire.object = gameObject.GetScene().FindOrInstanceGameObject("Fire Sound " + i);
            if (fire.object is null || !fire.object.GetOrCreateComponent(@fire.source))
                return false;

            fire.source.playOnEnable = false;
            if (Sounds::HasFile("fire"))
                fire.source.SetPath(Path(Sounds::FOLDER + "fire.wav"));
            fire.source.SetSpatialize(SpatializeMode::On);
            fire.source.SetLoop(true);
            fire.source.SetVolume(fireVolume);
            fire.source.referenceDistance = 2.0f;
            fire.source.maxDistance = fireDistance;
            m_fires.pushBack(fire);
        }

        m_shore.clear();
        for (uint i = 0; i < 8; ++i)
            m_shore.pushBack(shoreDistance);
        m_isReady = true;
        return true;
    }

    /// ------------------------------------------ фон ------------------------------------------

    private void UpdateAmbience(bool isActive)
    {
        m_birds = 0.0f;
        if (!isActive) {
            SetAmbience(0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.5f);
            return;
        }

        WaterSystem@ water = LocalPlayer::local.GetWater();
        const bool isUnderwater = water !is null && water.IsCameraUnderwater();
        const float share = isUnderwater ? underwaterShare : (Shelter::IsIndoors() ? indoorShare : 1.0f);
        const float fade = isUnderwater ? 0.3f : ambienceFade;

        float wind = 0.0f;
        float rain = 0.0f;
        float crickets = 0.0f;
        if (LocalWeather::isValid) {
            const float strength = Math::Clamp((LocalWeather::wind - windCalm) / (windStrong - windCalm), 0.0f, 1.0f);
            wind = windVolume * Math::Sqrt(strength) * (0.3f + 0.7f * Shelter::GetWindShare());
            if (!LocalWeather::isSnow)
                rain = rainVolume * Math::Sqrt(Math::Clamp(LocalWeather::precipitation, 0.0f, 1.0f));

            const float calm = Math::Clamp(1.0f - LocalWeather::precipitation * 3.0f - strength, 0.0f, 1.0f);
            const bool isDay = LocalWeather::hour > 5.0f && LocalWeather::hour < 20.0f;
            const bool isNight = LocalWeather::hour > 21.0f || LocalWeather::hour < 4.0f;
            if (isDay && LocalWeather::temperature > birdsTemperature)
                m_birds = birdsVolume * calm * share;
            if (isNight && LocalWeather::temperature > cricketsTemperature)
                crickets = cricketsVolume * calm;
        }

        const float closeness = Math::Clamp(1.0f - FindShore(water) / shoreDistance, 0.0f, 1.0f);
        SetAmbience(wind * share, rain * share, crickets * share, shoreVolume * closeness * closeness * share,
            isUnderwater ? 0.6f : 0.0f, fade);
    }

    /// Пауза идёт, только пока птицам есть когда петь
    private void UpdateBirds(float dt)
    {
        if (m_birds < 0.02f)
            return;

        m_birdTimer -= dt;
        if (m_birdTimer <= 0.0f)
            PlayBird();
    }

    private void PlayBird()
    {
        m_birdTimer = Random::Instance().Float(birdsPauseMin, birdsPauseMax);

        uint variant = Random::Instance().UInt32() % birdsVariants;
        while (WasBirdHeard(variant))
            variant = (variant + 1) % birdsVariants;
        m_lastBirds.pushBack(variant);
        if (m_lastBirds.size() > birdsMemory)
            m_lastBirds.erase(0);

        m_sounds.Play("bird_" + variant, m_birds * Random::Instance().Float(0.35f, 1.0f), Random::Instance().Float(0.88f, 1.1f));
    }

    private bool WasBirdHeard(uint variant) const
    {
        for (uint i = 0; i < m_lastBirds.size(); ++i) {
            if (m_lastBirds[i] == variant)
                return true;
        }
        return false;
    }

    private void SetAmbience(float wind, float rain, float crickets, float shore, float underwater, float fade)
    {
        m_sounds.SetLoop("wind", wind, fade);
        m_sounds.SetLoop("rain", rain, fade);
        m_sounds.SetLoop("crickets", crickets, fade);
        m_sounds.SetLoop("shore", shore, fade);
        m_sounds.SetLoop("underwater", underwater, 0.3f);
    }

    /// Ближайшая вода по восьми сторонам, м: за вызов проверяется одна сторона, чуть ниже горизонта
    private float FindShore(WaterSystem@ water)
    {
        Transform@ transform = gameObject.GetTransform();
        m_shoreSide = (m_shoreSide + 1) % m_shore.size();
        const float angle = float(m_shoreSide) * 0.7853982f;
        const FVector3 direction = transform.TransformDirection(FVector3(Math::Sin(angle), -0.12f, Math::Cos(angle))).Normalized();
        const float distance = water is null ? -1.0f : water.RayCast(transform.GetGlobalTranslation() + transform.TransformDirection(FVector3(0.0f, 0.7f, 0.0f)),
            direction, shoreDistance);
        m_shore[m_shoreSide] = distance < 0.0f ? shoreDistance : distance;

        float nearest = shoreDistance;
        for (uint i = 0; i < m_shore.size(); ++i)
            nearest = Math::Min(nearest, m_shore[i]);
        return nearest;
    }

    /// ------------------------------------------ огонь ------------------------------------------

    private void UpdateFires(bool isActive)
    {
        m_burning.resize(0);
        const FVector3 player = gameObject.GetTransform().GetGlobalTranslation();
        if (isActive) {
            PlayerItems::local.CollectFires(m_burning);
            if (Blocks::local !is null)
                Blocks::local.CollectFires(m_burning);
        }

        for (uint i = 0; i < m_fires.size(); ++i) {
            int nearest = -1;
            float distance = fireDistance;
            for (uint j = 0; j < m_burning.size(); ++j) {
                const float length = (m_burning[j] - player).Length();
                if (length < distance) {
                    distance = length;
                    nearest = int(j);
                }
            }

            FireSound@ fire = m_fires[i];
            if (nearest >= 0) {
                fire.object.GetTransform().SetGlobalTranslation(m_burning[uint(nearest)]);
                m_burning.erase(uint(nearest));
            }
            if (fire.isPlaying == (nearest >= 0))
                continue;

            fire.isPlaying = nearest >= 0;
            if (fire.isPlaying)
                fire.source.Play();
            else
                fire.source.Stop();
        }
    }

    /// ------------------------------------------ шаги ------------------------------------------

    private void UpdateSteps(float dt)
    {
        const FVector3 position = gameObject.GetTransform().GetGlobalTranslation() - PlayerItems::local.GetBodyOrigin();
        const float moved = m_hasLastPosition ? (position - m_lastPosition).Length() : 0.0f;
        m_lastPosition = position;
        m_hasLastPosition = true;

        const bool isInWater = LocalPlayer::local.IsInWater();
        const float speed = dt > 0.0f ? moved / dt : 0.0f;
        if (isInWater && !m_wasInWater && speed > 3.0f)
            Play("splash", Math::Clamp(speed / 12.0f, 0.25f, 1.0f));
        m_wasInWater = isInWater;

        /// телепорт и полёт - не ходьба
        if (moved > 5.0f || LocalPlayer::local.IsFlying()) {
            m_walked = 0.0f;
            return;
        }

        if (LocalPlayer::local.IsSwimming()) {
            m_swimTimer -= dt;
            if (m_swimTimer <= 0.0f && speed > 1.0f) {
                m_swimTimer = swimInterval;
                PlayNext("step_water", stepVolume);
            }
            return;
        }

        if (!LocalPlayer::local.IsOnGround())
            return;

        m_walked += moved;
        const bool isRunning = speed > runSpeed;
        if (m_walked < (isRunning ? runStride : walkStride))
            return;

        m_walked = 0.0f;
        m_ground = isInWater ? "water" : FindGround();
        PlayNext("step_" + m_ground, stepVolume * (isRunning ? 1.3f : 0.8f));
    }

    /// На чём стоит игрок: вид звука шагов
    private String FindGround()
    {
        Transform@ transform = gameObject.GetTransform();
        const FVector3 down = transform.TransformDirection(FVector3(0.0f, -1.0f, 0.0f));
        FVector3 start = transform.GetGlobalTranslation();
        float remaining = 3.0f;

        for (int i = 0; i < 4 && remaining > 0.0f; ++i) {
            Optional<RayCastHit>@ result = RayCast3D::Instance().CastSingle(start, down, remaining, m_anyLayers);
            if (result is null || !result.hasValue())
                return "grass";

            RayCastHit@ hit = result.get();
            SceneObject@ object = hit.GetSceneObject();
            SceneObject@ root = object is null ? null : object.GetRoot();
            if (object !is null && (object.GetComponent("NetworkObject") !is null || (root !is null && root.GetComponent("NetworkObject") !is null))) {
                const float skip = hit.distance + 0.05f;
                start = start + down * skip;
                remaining -= skip;
                continue;
            }

            Structure@ structure = Structures::local is null ? null : Structures::local.FindByObject(object);
            if (structure !is null) {
                BuildShape@ shape = structure.grid.FindPartAt(structure.ToGrid(Structures::local.GetBodyOrigin(), hit.position + down * 0.01f));
                return shape is null ? "wood" : shape.definition.sound;
            }

            Terrain@ terrain = TerrainEdits::GetTerrain();
            return terrain is null ? "stone" : GetSound(terrain, hit.position);
        }
        return "grass";
    }

    private String GetSound(Terrain@ terrain, const FVector3&in position) const
    {
        TerrainMaterialSample@ sample = terrain.SampleMaterial(terrain.ToTerrainSpace(position), 0.6f);
        const GroundMaterial@ material;
        float weight = 0.0f;
        for (uint i = 0; sample !is null && i < sample.GetCount(); ++i) {
            if (sample.GetWeightAt(i) > weight) {
                weight = sample.GetWeightAt(i);
                @material = Ground::Find(sample.GetId(i));
            }
        }
        return material is null ? "dirt" : material.sound;
    }

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!(command == "sounds"))
            return false;

        if (arguments == "bird") {
            if (m_isReady && m_birds >= 0.02f)
                PlayBird();
            output = m_birds >= 0.02f ? "bird " + m_lastBirds[m_lastBirds.size() - 1] : "birds are silent now";
            return true;
        }

        float shore = shoreDistance;
        for (uint i = 0; i < m_shore.size(); ++i)
            shore = Math::Min(shore, m_shore[i]);
        uint fires = 0;
        for (uint i = 0; i < m_fires.size(); ++i)
            fires += m_fires[i].isPlaying ? 1 : 0;
        output = "ground " + (m_ground.empty() ? "-" : m_ground) + ", walked " + String::FromFloat(m_walked, 1) + " m, shore " + String::FromFloat(shore, 1) + " m, fires " + fires + ", hour "
            + String::FromFloat(LocalWeather::hour, 1) + ", wind " + String::FromFloat(LocalWeather::wind, 1);
        return true;
    }
}
