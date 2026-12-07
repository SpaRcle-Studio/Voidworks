/// Сон на сервере: пока спят все игроки сервера, игровое время идет в SLEEP_TIME_SCALE раз быстрее (ночь
/// проходит за десятки секунд), после пробуждения любого скорость возвращается прежней.
/// Спящим считается игрок, приславший SleepState не позже HEARD_TIMEOUT секунд назад: отключившийся спящий
/// выпадает сам. Сообщения разбирает NetworkConsole и передает сюда.

namespace SleepRules
{
    const float SLEEP_TIME_SCALE = 90.0f;
    const float HEARD_TIMEOUT = 2.5f;
    /// как часто спящий игрок повторяет SleepState
    const float REPEAT_INTERVAL = 1.0f;
}

class SleepServer
{
    private Vector<uint> m_players;
    /// сколько секунд назад игрок m_players[i] прислал SleepState
    private Vector<float> m_ages;

    private bool m_isAccelerating = false;
    private float m_previousScale = 1.0f;

    void Clear()
    {
        if (m_isAccelerating)
            GameClock::Instance().SetTimeScale(m_previousScale);

        m_players.clear();
        m_ages.clear();
        m_isAccelerating = false;
    }

    /// false - сообщение не о сне
    bool Handle(uint player, NetworkMessage@ message)
    {
        SleepState@ state = cast<SleepState>(message);
        if (state is null)
            return false;

        const int index = Find(player);
        if (!state.isSleeping) {
            if (index >= 0) {
                m_players.erase(uint(index));
                m_ages.erase(uint(index));
            }
            return true;
        }

        if (index >= 0)
            m_ages[uint(index)] = 0.0f;
        else {
            m_players.pushBack(player);
            m_ages.pushBack(0.0f);
        }
        return true;
    }

    void Update(NetworkSession@ session, float dt)
    {
        for (uint i = 0; i < m_players.size(); ) {
            m_ages[i] += dt;
            if (m_ages[i] <= SleepRules::HEARD_TIMEOUT) {
                ++i;
                continue;
            }

            m_players.erase(i);
            m_ages.erase(i);
        }

        const bool isEveryoneAsleep = m_players.size() > 0 && m_players.size() >= session.GetPeersCount();
        if (isEveryoneAsleep == m_isAccelerating)
            return;

        m_isAccelerating = isEveryoneAsleep;
        GameClock@ clock = GameClock::Instance();

        if (isEveryoneAsleep) {
            m_previousScale = clock.GetTimeScale();
            clock.SetTimeScale(Math::Max(m_previousScale, SleepRules::SLEEP_TIME_SCALE));
        }
        else
            clock.SetTimeScale(m_previousScale);
    }

    private int Find(uint player) const
    {
        for (uint i = 0; i < m_players.size(); ++i) {
            if (m_players[i] == player)
                return int(i);
        }
        return -1;
    }
}
