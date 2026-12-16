/// Сообщения строительства (остальные - NetworkMessages.as). Постройки хранит сервер (BuildServer.as), игрок просит изменить
/// их и сообщает то, чего сервер без геометрии мира не знает: что касается земли и где лягут обломки.

/// Игрок подписывается на постройки тела body вместо прежнего, ответ - BuildGridsSnapshot
class BuildGridsRequest : NetworkMessage
{
    String body;
}

class BuildGridsSnapshot : NetworkMessage
{
    String body;
    Vector<BuildGridRecord> grids;
}

/// Поставить каркас детали: нужна первая штука её материалов. grid 0 - новая постройка, её место - body, position, rotation.
/// part: type, место, поворот и isGrounded. isFree - чит: деталь сразу готова
class BuildPlaceCommand : NetworkMessage
{
    uint grid = 0;
    String body;
    FVector3 position;
    Quaternion rotation;
    BuildPart part;
    bool isFree = false;
}

/// Вложить одну штуку материала или снять её обратно в инвентарь
class BuildWorkCommand : NetworkMessage
{
    uint grid = 0;
    uint part = 0;
    bool isDismantling = false;
}

/// Разобрать последнюю из деталей, которые поставил этот игрок, и вернуть ему всё вложенное
class BuildUndoCommand : NetworkMessage
{
}

class BuildOpenCommand : NetworkMessage
{
    uint grid = 0;
    uint part = 0;
    bool isOpen = false;
}

/// Грунт под постройкой изменился: какие детали теперь касаются земли, а какие нет
class BuildGroundReport : NetworkMessage
{
    uint grid = 0;
    Vector<uint> grounded;
    Vector<uint> hanging;
}

/// Новая или изменившаяся деталь: сервер -> подписанным на body. Место постройки - для тех, у кого её ещё нет
class BuildPartUpdate : NetworkMessage
{
    uint grid = 0;
    String body;
    FVector3 position;
    Quaternion rotation;
    BuildPart part;
}

class BuildPartsRemoved : NetworkMessage
{
    uint grid = 0;
    String body;
    Vector<uint> parts;
}

/// Стопки предметов: positions - относительно центра тела body
class BuildDrops
{
    String body;
    Vector<String> items;
    Vector<uint> counts;
    /// ItemStack::data стопок, по одному на каждую из items
    Vector<ItemData> data;
    Vector<FVector3> positions;
    Vector<FVector3> ups;
}

/// Материалы обрушившихся деталей там, где детали были: сервер -> игрок, из-за которого они упали
class BuildCollapse : NetworkMessage
{
    BuildDrops drops;
}

/// Ответ: где эти материалы легли
class BuildDropsCommand : NetworkMessage
{
    BuildDrops drops;
}
