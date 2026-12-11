/// Звуки пролога (Audio/Prologue, делает Tools/build_prologue_sounds.py): источники - дочерние объекты камеры, без
/// пространства. Громкость длинных звуков меняется плавно, короткие играют один раз.

class PrologueSound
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

class PrologueSounds
{
    private GameObject@ m_root;
    private Vector<PrologueSound@> m_list;

    void Initialize(GameObject@ camera)
    {
        @m_root = camera.GetOrCreateChild("Prologue Sounds");
        m_list.clear();
    }

    /// Зацикленный звук приходит к громкости volume за seconds
    void SetLoop(const String&in name, float volume, float seconds)
    {
        PrologueSound@ sound = Get(name, true);
        if (sound.target == volume)
            return;

        sound.target = volume;
        sound.speed = Math::Abs(volume - sound.volume) / Math::Max(seconds, 0.01f);
        if (volume > 0.0f && sound.source !is null && !sound.source.IsPlaying() && !sound.source.IsPending()) {
            sound.source.SetVolume(sound.volume);
            sound.source.Play();
        }
    }

    void Play(const String&in name, float volume)
    {
        PrologueSound@ sound = Get(name, false);
        sound.volume = volume;
        sound.target = volume;
        if (sound.source !is null) {
            sound.source.SetVolume(volume);
            sound.source.Play();
        }
    }

    void Fade(const String&in name, float seconds)
    {
        PrologueSound@ sound = Get(name, false);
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

    private PrologueSound@ Get(const String&in name, bool isLoop)
    {
        for (uint i = 0; i < m_list.size(); ++i) {
            if (m_list[i].name == name)
                return m_list[i];
        }

        PrologueSound@ sound = PrologueSound();
        sound.name = name;
        m_list.pushBack(sound);

        GameObject@ object = m_root !is null ? m_root.GetOrCreateChild(name) : null;
        if (object !is null && object.GetOrCreateComponent(@sound.source)) {
            sound.source.SetSpatialize(SpatializeMode::Off);
            sound.source.SetPath(Path("Voidworks/Audio/Prologue/" + name + ".wav"));
            sound.source.SetLoop(isLoop);
        }
        return sound;
    }
}
