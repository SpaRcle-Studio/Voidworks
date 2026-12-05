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

/// ------------------------------------------ предметы ------------------------------------------
/// Инвентари и предметы мира хранит сервер (ItemsServer.as); игрок только просит изменить их.
/// Число count 0 в командах - вся стопка.

/// Игрок просит свой инвентарь, ответ - InventorySnapshot
class InventoryRequest : NetworkMessage
{
}

/// Инвентарь игрока целиком: сервер -> игрок после каждого изменения
class InventorySnapshot : NetworkMessage
{
    Vector<ItemStack> slots;
}

/// Переложить предметы между ячейками своего инвентаря (Inventory::Move)
class InventoryMoveCommand : NetworkMessage
{
    uint from = 0;
    uint to = 0;
    uint count = 0;
}

/// Выбросить предметы из ячейки slot; положение - как у WorldItem
class ItemDropRequest : NetworkMessage
{
    uint slot = 0;
    uint count = 0;
    String body;
    FVector3 position;
    FVector3 up;
}

/// Подобрать предмет мира id - сколько поместится в инвентарь
class ItemPickupRequest : NetworkMessage
{
    uint id = 0;
}

/// Чит: положить предметы в свой инвентарь
class ItemGiveCommand : NetworkMessage
{
    String item;
    uint count = 0;
}

/// Игрок подписывается на предметы тела body (его опорного) вместо прежнего тела и просит их все
class WorldItemsRequest : NetworkMessage
{
    String body;
}

/// Ответ сервера на WorldItemsRequest: все предметы тела body
class WorldItemsSnapshot : NetworkMessage
{
    String body;
    Vector<WorldItem> items;
}

/// Предмет мира появился или изменилось его число: сервер -> игроки, подписанные на его тело; count 0 - предмет убран
class WorldItemUpdate : NetworkMessage
{
    WorldItem item;
}
