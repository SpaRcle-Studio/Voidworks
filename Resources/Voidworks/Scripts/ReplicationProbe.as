/// Проверка реплицируемых свойств: value - поле с тегом [replicated]. Кто симулирует объект (NetworkObject::IsMine),
/// увеличивает его раз в interval секунд, остальные получают значение по сети. HUD (NetworkHud.as) показывает
/// значения всех проб: у всех игроков они должны совпадать, у подключившегося позже - тоже, а после смены владельца
/// счет продолжается с полученного значения.

class ReplicationProbe : ScriptBehaviour
{
    [replicated]
    int value = 0;

    float interval = 2.0f;

    private NetworkObject@ m_networkObject;
    private float m_timer = 0.0f;

    void Awake()
    {
        /// хендлы на нативные объекты после перезагрузки скриптов null - берем заново здесь
        gameObject.GetComponent(@m_networkObject);
    }

    void Update(float dt)
    {
        if (m_networkObject is null || !m_networkObject.IsMine())
            return;

        m_timer += dt;
        if (m_timer < interval)
            return;

        m_timer = 0.0f;
        ++value;
    }
}
