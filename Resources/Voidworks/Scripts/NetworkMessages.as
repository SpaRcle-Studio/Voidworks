/// Сообщения игры по сети. Отправка: SerializedValue data; data.Store(message); session.Send(data).
/// Прием: while (session.Receive(data)) { NetworkMessage@ message; if (data.Restore(@message)) ... }
/// Поля сообщения сохраняются по именам: у обеих сторон должны быть одинаковые скрипты.

class NetworkMessage
{
}

class ChatMessage : NetworkMessage
{
    String text;
}

/// Клиент просит сервер изменить скорость игрового времени у всех
class TimeScaleCommand : NetworkMessage
{
    float scale = 1.0f;
}
