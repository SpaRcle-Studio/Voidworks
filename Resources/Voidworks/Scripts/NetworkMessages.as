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

/// Изменение ландшафта: игрок -> сервер (запоминает) -> игроки, подписанные на тело body. Террейн - поверхность
/// тела body, позиция - в координатах террейна (Terrain::ToTerrainSpace): у всех одинаковы, в отличие от мировых.
/// Правки складываются в плотность, поэтому порядок применения у разных игроков не важен
class TerrainEditCommand : NetworkMessage
{
    String body;
    FVector3 position;
    float radius = 1.0f;
    float strength = 0.0f;
    bool isAdditive = false;
}

/// Игрок подписывается на изменения ландшафта тела body (его опорного) вместо прежнего тела
/// и просит все изменения этого тела
class TerrainEditsRequest : NetworkMessage
{
    String body;
}

/// Ответ сервера на TerrainEditsRequest: все изменения ландшафта тела body с начала игры
class TerrainEditsSnapshot : NetworkMessage
{
    String body;
    Vector<TerrainEditCommand> edits;
}
