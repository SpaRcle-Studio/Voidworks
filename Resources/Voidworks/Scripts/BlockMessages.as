/// Сообщения работающих блоков (Blocks.as). Содержимое хранилища видят только игроки, которые его открыли, печь - все
/// подписанные на постройки её тела: от неё зависят свет и тепло.

/// Открыть блок или закрыть открытый. У игрока открыт не больше чем один, ответ на открытие - BlockUpdate
class BlockOpenRequest : NetworkMessage
{
    uint grid = 0;
    uint part = 0;
    bool isOpen = false;
}

/// Переложить между инвентарём и открытым блоком (BlockRecord::Transfer)
class BlockMoveCommand : NetworkMessage
{
    uint from = 0;
    uint to = 0;
    uint count = 0;
}

/// Топливо из ячейки инвентаря в топку: count штук, 0 - сколько поместится
class FurnaceFuelRequest : NetworkMessage
{
    uint grid = 0;
    uint part = 0;
    uint slot = 0;
    uint count = 0;
}

class FurnaceDraftCommand : NetworkMessage
{
    uint grid = 0;
    uint part = 0;
    uint draft = 0;
}

/// hasIgniter - в руке горящий предмет (Items.json: igniter): высекать искру не нужно
class FurnaceLightRequest : NetworkMessage
{
    uint grid = 0;
    uint part = 0;
    bool hasIgniter = false;
}

/// Вскипятить или сварить содержимое посуды из ячейки инвентаря на горящем блоке (FurnaceDefinition::boilFuel)
class FurnaceBoilRequest : NetworkMessage
{
    uint grid = 0;
    uint part = 0;
    uint slot = 0;
}

/// Печь оказалась в воде. Воду проверяет игрок: у сервера нет террейна
class FurnaceFloodReport : NetworkMessage
{
    uint grid = 0;
    uint part = 0;
}

/// Состояние блока целиком: сервер -> игроки, которые его видят
class BlockUpdate : NetworkMessage
{
    BlockRecord record;
}

/// Печи тела: сервер -> игрок вместе с набором построек
class BlocksSnapshot : NetworkMessage
{
    String body;
    Vector<BlockRecord> records;
}
