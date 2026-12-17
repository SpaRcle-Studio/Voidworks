/// Прибытие персонажа в мир: как новый персонаж и следующий после смерти попадают на землю, решает мод (IArrival). Пока оно
/// идёт, персонаж - пассажир: положением и камерой управляет прибытие (PlanetPlayer::Board, Disembark, CancelFlight).
/// Без прибытия персонаж сразу стоит в точке появления.
/// Приземлившийся сообщает серверу, что осталось на месте посадки (ArrivalLanded, ItemsServer.as).

interface IArrival
{
    /// isFirst - персонаж новый, иначе прошлый погиб. false - прибыть нельзя
    bool Begin(bool isFirst);
    bool IsActive() const;
}

namespace Arrival
{
    /// Выставляет сам IArrival каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    IArrival@ handler;

    bool Begin(bool isFirst)
    {
        return handler !is null && handler.Begin(isFirst);
    }

    bool IsActive()
    {
        return handler !is null && handler.IsActive();
    }
}

/// Предмет, который остаётся на месте посадки; положение - как у WorldItem
class ArrivalItem
{
    String item;
    FVector3 position;
    FVector3 up;
    float yaw = 0.0f;
    bool isPlaced = false;
    /// номер персонажа - в WorldItem::note
    bool isSigned = false;
}

/// Персонаж приземлился: сервер один раз за персонажа кладёт items в мир
class ArrivalLanded : NetworkMessage
{
    String body;
    Vector<ArrivalItem> items;
}

/// Внешний вид, который персонаж носит на себе временно (капсула): дочерний объект из prefab. Ставит владелец, остальным
/// игрокам значения реплицируются. Что значит state, знает поведение в самом префабе
class CharacterAttachment : ScriptBehaviour
{
    /// пусто - ничего
    [replicated]
    String prefab;
    [replicated]
    int state = 0;

    private GameObject@ m_visual;
    private String m_visualPrefab;

    void Update(float dt)
    {
        /// после перезагрузки скриптов хендл вида потерян: прежний вид находится по имени и создаётся заново
        if (m_visual is null && !m_visualPrefab.empty()) {
            GameObject@ stale = gameObject.GetOrCreateChild(GetVisualName());
            if (stale !is null)
                stale.Destroy();
            m_visualPrefab = "";
        }

        Refresh();
    }

    void Set(const String&in newPrefab, int newState)
    {
        prefab = newPrefab;
        state = newState;
        Refresh();
    }

    GameObject@ GetVisual() const
    {
        return m_visual;
    }

    private void Refresh()
    {
        if (prefab == m_visualPrefab)
            return;

        if (m_visual !is null)
            m_visual.Destroy();
        @m_visual = null;

        m_visualPrefab = prefab;
        if (prefab.empty())
            return;

        @m_visual = Items::InstanceChild(gameObject.GetScene(), prefab, gameObject, "");
        if (m_visual !is null)
            m_visual.SetName(GetVisualName());
    }

    private String GetVisualName() const
    {
        return "Attachment";
    }
}
