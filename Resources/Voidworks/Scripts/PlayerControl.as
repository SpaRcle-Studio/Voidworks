/// Слушается ли персонаж игрока. Захват клавиатуры (консоль, поля ввода) и открытый рюкзак проверяются отдельно:
/// в них часть управления остаётся.

namespace PlayerControl
{
    /// Мышь занята ручной работой
    bool IsHandwork()
    {
        return Knapping::IsActive() || Pottery::IsActive();
    }

    bool IsBlocked()
    {
        return Menu::IsOpen() || Vitals::IsIncapacitated() || Arrival::IsActive() || IsHandwork();
    }
}
