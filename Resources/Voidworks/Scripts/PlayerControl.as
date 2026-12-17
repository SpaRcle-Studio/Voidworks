/// Слушается ли персонаж игрока. Захват клавиатуры (консоль, поля ввода) и открытый рюкзак проверяются отдельно:
/// в них часть управления остаётся.

namespace PlayerControl
{
    bool IsBlocked()
    {
        return Menu::IsOpen() || Vitals::IsIncapacitated() || Arrival::IsActive() || Knapping::IsActive();
    }
}
