/// Звуки игрока без места в мире: источники - дочерние объекты камеры. Громкость длинных звуков меняется плавно, короткие
/// играют один раз. Имя звука - путь от папки набора без расширения.

class SoundSource
{
    String name;
    AudioSource@ source;
    float volume = 0.0f;
    float target = 0.0f;
    /// громкость в секунду
    float speed = 1.0f;

    void Update(float dt)
    {
        if (source is null || volume == target)
            return;

        volume = volume < target ? Math::Min(volume + speed * dt, target) : Math::Max(volume - speed * dt, target);
        source.SetVolume(volume);
        if (volume <= 0.0f)
            source.Stop();
    }
}

class SoundSet
{
    private GameObject@ m_root;
    private String m_folder;
    private Vector<SoundSource@> m_list;

    /// rootName - объект с источниками: у каждого набора свой; folder - папка звуков в Voidworks/Audio
    void Initialize(GameObject@ camera, const String&in rootName, const String&in folder)
    {
        @m_root = camera.GetOrCreateChild(rootName);
        m_folder = folder;
        m_list.clear();
    }

    /// Зацикленный звук приходит к громкости volume за seconds
    void SetLoop(const String&in name, float volume, float seconds)
    {
        SoundSource@ sound = Get(name, true);
        if (Math::Abs(sound.target - volume) < 0.004f && (volume > 0.0f) == (sound.target > 0.0f))
            return;

        const bool isSilent = sound.volume <= 0.0f && sound.target <= 0.0f;
        sound.target = volume;
        sound.speed = Math::Abs(volume - sound.volume) / Math::Max(seconds, 0.01f);
        if (isSilent && volume > 0.0f && sound.source !is null) {
            sound.source.SetVolume(sound.volume);
            sound.source.Play();
        }
    }

    void Play(const String&in name, float volume, float pitch = 1.0f)
    {
        SoundSource@ sound = Get(name, false);
        sound.volume = volume;
        sound.target = volume;
        if (sound.source !is null) {
            sound.source.SetVolume(volume);
            sound.source.SetPitch(pitch);
            sound.source.Play();
        }
    }

    void Fade(const String&in name, float seconds)
    {
        SoundSource@ sound = Get(name, false);
        sound.target = 0.0f;
        sound.speed = sound.volume / Math::Max(seconds, 0.01f);
    }

    void Update(float dt)
    {
        for (uint i = 0; i < m_list.size(); ++i)
            m_list[i].Update(dt);
    }

    void StopAll()
    {
        for (uint i = 0; i < m_list.size(); ++i) {
            if (m_list[i].source !is null)
                m_list[i].source.Stop();
            m_list[i].volume = 0.0f;
            m_list[i].target = 0.0f;
        }
    }

    private SoundSource@ Get(const String&in name, bool isLoop)
    {
        for (uint i = 0; i < m_list.size(); ++i) {
            if (m_list[i].name == name)
                return m_list[i];
        }

        SoundSource@ sound = SoundSource();
        sound.name = name;
        m_list.pushBack(sound);

        /// файла нет - звук остаётся немым
        const String path = "Voidworks/Audio/" + m_folder + "/" + name + ".wav";
        GameObject@ object = m_root !is null && Path("Resources/" + path).IsFile() ? m_root.GetOrCreateChild(name) : null;
        if (object !is null && object.GetOrCreateComponent(@sound.source)) {
            sound.source.playOnEnable = false;
            sound.source.SetSpatialize(SpatializeMode::Off);
            sound.source.SetPath(Path(path));
            sound.source.SetLoop(isLoop);
        }
        return sound;
    }
}
