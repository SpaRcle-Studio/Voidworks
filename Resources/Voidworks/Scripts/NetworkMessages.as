/// Сообщения игры по сети. Отправка: Session::Send(message) игроком, Session::SendTo(session, player, message) сервером.
/// Прием: while (session.Receive(data)) { NetworkMessage@ message; if (data.Restore(@message)) ... }
/// Поля сообщения сохраняются по именам: у обеих сторон должны быть одинаковые скрипты.

class NetworkMessage
{
}

class ChatMessage : NetworkMessage
{
    String text;
}

/// Сообщение сервера игроку на экран: язык у каждого игрока свой, поэтому передаётся id сообщения локализации
class WorldNotice : NetworkMessage
{
    String textId;
}

/// ------------------------------------------ вход игрока ------------------------------------------

/// Состояние персонажа, которое считает сам игрок: сервер его только хранит
class PlayerState
{
    /// false - персонаж ещё не появлялся
    bool isValid = false;
    bool isDead = false;
    String body;
    /// относительно центра тела body в его осях
    FVector3 position;
    FVector3 up;
    FVector3 forward;
    float pitch = 0.0f;
    bool isFlying = false;
    /// по номерам Vitals
    Vector<float> vitals;
    float sickness = 0.0f;
    /// болен от еды, а не от воды
    bool isPoisoned = false;
    /// от чего умер (PlayerVitals::GetDeathCause)
    String deathCause;
}

/// Первое сообщение игрока: id - постоянный номер из GameSettings. Играть можно после PlayerJoinReply
class PlayerJoinRequest : NetworkMessage
{
    String id;
    String name;
}

class PlayerJoinReply : NetworkMessage
{
    PlayerState state;
    /// номер персонажа: у каждого новой, общий счёт на весь мир
    uint iteration = 0;
    /// персонаж ещё не прибывал (Arrival.as). В отладочных мирах - сразу на земле
    bool isFirstArrival = false;
}

/// Прошлый персонаж умер, прибывает следующий: ответ - IterationReply с его номером
class IterationRequest : NetworkMessage
{
}

class IterationReply : NetworkMessage
{
    uint iteration = 0;
}

/// Сервер просит состояние персонажа сейчас, ответ - PlayerStateReport. Сам игрок присылает его и без запроса
class PlayerStateRequest : NetworkMessage
{
}

class PlayerStateReport : NetworkMessage
{
    PlayerState state;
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
    /// номер последнего учтённого перекладывания этого игрока (InventoryMoveCommand::change), 0 - их не было
    uint change = 0;
}

/// Одно перекладывание между ячейками своего инвентаря (Inventory::Move)
class InventoryMove
{
    uint from = 0;
    uint to = 0;
    uint count = 0;
}

/// Перекладывания одного кадра по порядку, затем сортировка рюкзака, если isSorted (Inventory::Sort).
/// Игрок уже применил их у себя и снимки с меньшим change пропускает: они устарели
class InventoryMoveCommand : NetworkMessage
{
    Vector<InventoryMove> moves;
    bool isSorted = false;
    uint change = 0;
}

/// Выбросить предметы из ячейки slot; положение - как у WorldItem. isPlaced - поставить один (Items.json: placeable)
class ItemDropRequest : NetworkMessage
{
    uint slot = 0;
    uint count = 0;
    String body;
    FVector3 position;
    FVector3 up;
    bool isPlaced = false;
}

/// Подкинуть один предмет-топливо из ячейки slot в горючий поставленный предмет мира id
class ItemFuelRequest : NetworkMessage
{
    uint id = 0;
    uint slot = 0;
}

/// Горящий поставленный предмет мира id оказался в воде - погасить. Воду проверяет игрок: у сервера нет террейна
class ItemExtinguishRequest : NetworkMessage
{
    uint id = 0;
}

/// Нагреть на горящем поставленном предмете мира id посуду из ячейки slot: вода вскипит, еда сварится (Cooking::Heat)
class ItemBoilRequest : NetworkMessage
{
    uint id = 0;
    uint slot = 0;
}

/// Предмет item в руке сгорел: убрать count штук из ячейки slot
class ItemBurnRequest : NetworkMessage
{
    uint slot = 0;
    String item;
    uint count = 0;
}

/// Инструмент item в ячейке slot применён uses раз (Inventory::Wear): игрок износил его у себя сразу.
/// Снимок инвентаря сервер присылает, только если инструмент сломался или ячейки разошлись
class ToolUseCommand : NetworkMessage
{
    uint slot = 0;
    String item;
    uint uses = 1;
}

/// Выкопанный грунт (Ground.as): сколько штук каких предметов считает копающий. Сервер кладёт их в рюкзак,
/// а не поместившееся - в точку position тела body
class TerrainYieldCommand : NetworkMessage
{
    String body;
    FVector3 position;
    FVector3 up;
    Vector<String> items;
    Vector<uint> counts;
}

/// Игрок потратил count штук item (засыпка грунтом): у себя уже убрал. Снимок инвентаря сервер присылает, только
/// если столько у игрока нет
class ItemSpendCommand : NetworkMessage
{
    String item;
    uint count = 1;
}

/// Одна штука item пошла в ручную работу (Knapping.as, Pottery.as): потрачена, у себя игрок её уже убрал
class HandworkSpendCommand : NetworkMessage
{
    String item;
}

/// Сделанная руками вещь с её качеством: в рюкзак, а не поместившаяся - в точку position тела body
class HandworkYieldCommand : NetworkMessage
{
    String body;
    FVector3 position;
    FVector3 up;
    String item;
    ItemData data;
}

/// Подобрать предмет мира id - сколько поместится в инвентарь
class ItemPickupRequest : NetworkMessage
{
    uint id = 0;
}

/// Прочитать надпись предмета мира id (Items.json: readable): она попадает в журнал (Knowledge.as)
class NoteReadRequest : NetworkMessage
{
    uint id = 0;
}

/// Чит: положить предметы в свой инвентарь; content - посуду с содержимым (Contents.as), isFresh - свежесрубленные, с полной
/// влажностью
class ItemGiveCommand : NetworkMessage
{
    String item;
    String content;
    uint count = 0;
    bool isFresh = false;
}

/// Съесть один предмет из ячейки slot; при успехе ответ - ItemConsumed и снимок инвентаря
class ItemUseRequest : NetworkMessage
{
    uint slot = 0;
}

/// Сервер -> игрок: что положено в его рюкзак добычей, подбором или разборкой (LootHud.as). Сам инвентарь приходит
/// снимком
class ItemReceived : NetworkMessage
{
    String item;
    /// что в посуде (Contents.as), пусто - ничего
    String content;
    uint count = 0;
}

/// Сервер -> игрок: предмет или порция блюда съедены (Cooking::GetServing), потребности меняет сам игрок (PlayerVitals)
class ItemConsumed : NetworkMessage
{
    String item;
    float food = 0.0f;
    float water = 0.0f;
    float warmth = 0.0f;
    float sicknessChance = 0.0f;
    float sicknessTime = 0.0f;
}

/// Наполнить у воды посуду ячейки slot (Vessels::CanFill). Воду под прицелом проверяет игрок:
/// у сервера нет террейна
class ItemFillRequest : NetworkMessage
{
    uint slot = 0;
}

/// Выпить глоток из вазона, предмета мира id, или перелить воду между ним и посудой ячейки slot (Vessels.as)
class StandingVesselRequest : NetworkMessage
{
    uint id = 0;
    uint slot = 0;
    bool isDrinking = false;
}

/// Переложить между инвентарём и хранилищем, предметом мира id: ячейки - как в BlockMoveCommand
class StandingStorageCommand : NetworkMessage
{
    uint id = 0;
    uint from = 0;
    uint to = 0;
    uint count = 0;
}

/// Выбросить весь инвентарь (смерть): непустые ячейки по порядку ложатся в точки positions по кругу,
/// положения - как у WorldItem
class InventoryDropAllRequest : NetworkMessage
{
    String body;
    Vector<FVector3> positions;
    Vector<FVector3> ups;
}

/// Изготовить по рецепту recipe (Recipes.as) count раз или сколько получится
class CraftRequest : NetworkMessage
{
    String recipe;
    uint count = 1;
}

/// ------------------------------------------ сон ------------------------------------------

/// Игрок спит: повторяется, пока он спит (SleepServer считает спящими только недавно приславших),
/// при пробуждении - один раз с isSleeping false
class SleepState : NetworkMessage
{
    bool isSleeping = false;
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

/// ------------------------------------------ объекты поверхности ------------------------------------------
/// Деревья, кусты, камни (TerrainObjects.as). Область - ячейка (x, y, z) сетки TerrainObjectsNetwork::AREA_SIZE
/// в координатах террейна тела. Пока область никто не менял, ее объекты у каждого игрока из своей генерации
/// и по сети не передаются. Сервер (TerrainObjectsServer.as) хранит объекты только измененных областей.

/// Игрок подписывается на объекты тела body (его опорного) вместо прежнего тела и просит все измененные области
class TerrainObjectsRequest : NetworkMessage
{
    String body;
}

/// Игрок меняет объекты области: instances - объекты области, как их видит он. Сервер берет их, только если
/// область еще не менялась, иначе меняет свой набор: изменения разных игроков не затирают друг друга.
/// Если убираемых объектов у сервера уже нет (их добыл другой игрок), изменение не применяется.
/// Добыча (Harvest.as): harvestLayer и harvestPrototype - слой и прототип добытого объекта, предметы ложатся
/// в точки dropPositions с "вверх" dropUps - относительно центра тела, как WorldItem
class TerrainObjectsChange : NetworkMessage
{
    String body;
    int x = 0;
    int y = 0;
    int z = 0;
    Vector<TerrainScatterInstance> instances;
    Vector<uint64> removed;
    Vector<TerrainScatterInstance> added;
    String harvestLayer;
    String harvestPrototype;
    Vector<FVector3> dropPositions;
    Vector<FVector3> dropUps;
}

/// Объекты измененной области: сервер -> игроки, подписанные на тело, включая автора изменения
class TerrainObjectsArea : NetworkMessage
{
    String body;
    int x = 0;
    int y = 0;
    int z = 0;
    Vector<TerrainScatterInstance> instances;
}

/// Ответ сервера на TerrainObjectsRequest: все измененные области тела body
class TerrainObjectsSnapshot : NetworkMessage
{
    String body;
    Vector<TerrainObjectsArea> areas;
}
