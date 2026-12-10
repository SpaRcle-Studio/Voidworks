/// Предметы на сервере: инвентари игроков и предметы, лежащие в мире. Геометрия серверу не нужна: где лечь
/// предмету, решает выбросивший игрок. Сообщения разбирает NetworkConsole и передает сюда.
/// Инвентарь привязан к номеру игрока (соединению) и не сохраняется, как и предметы мира.

class ItemsServer
{
    /// инвентарь игрока m_players[i] - m_inventories[i]
    private Vector<uint> m_players;
    private Vector<Inventory> m_inventories;

    private Vector<WorldItem> m_worldItems;
    private uint m_nextWorldItemId = 1;

    /// Подписки на предметы мира: игрок m_subscribers[i] получает предметы тела m_subscribedBodies[i]
    private Vector<uint> m_subscribers;
    private Vector<String> m_subscribedBodies;

    bool IsEmpty() const
    {
        return m_players.size() == 0 && m_worldItems.size() == 0 && m_subscribers.size() == 0;
    }

    void Clear()
    {
        m_players.clear();
        m_inventories.clear();
        m_worldItems.clear();
        m_subscribers.clear();
        m_subscribedBodies.clear();
        m_nextWorldItemId = 1;
    }

    /// false - сообщение не о предметах
    bool Handle(NetworkSession@ session, uint player, NetworkMessage@ message)
    {
        RemoveBurnedAway(session);

        if (cast<InventoryRequest>(message) !is null) {
            SendInventory(session, player, GetInventory(player));
            return true;
        }

        InventoryMoveCommand@ move = cast<InventoryMoveCommand>(message);
        if (move !is null) {
            const uint index = GetInventory(player);
            m_inventories[index].Move(move.from, move.to, move.count);
            /// и при отказе: игрок уже переложил у себя
            SendInventory(session, player, index);
            return true;
        }

        ItemDropRequest@ drop = cast<ItemDropRequest>(message);
        if (drop !is null) {
            Drop(session, player, drop);
            return true;
        }

        ItemPickupRequest@ pickup = cast<ItemPickupRequest>(message);
        if (pickup !is null) {
            Pickup(session, player, pickup.id);
            return true;
        }

        ItemGiveCommand@ give = cast<ItemGiveCommand>(message);
        if (give !is null) {
            const uint index = GetInventory(player);
            m_inventories[index].Add(give.item, give.count);
            SendInventory(session, player, index);
            return true;
        }

        WorldItemsRequest@ request = cast<WorldItemsRequest>(message);
        if (request !is null) {
            Subscribe(session, player, request.body);
            return true;
        }

        ItemUseRequest@ use = cast<ItemUseRequest>(message);
        if (use !is null) {
            Use(session, player, use.slot);
            return true;
        }

        ItemFillRequest@ fill = cast<ItemFillRequest>(message);
        if (fill !is null) {
            Fill(session, player, fill.slot);
            return true;
        }

        InventoryDropAllRequest@ dropAll = cast<InventoryDropAllRequest>(message);
        if (dropAll !is null) {
            DropAll(session, player, dropAll);
            return true;
        }

        CraftRequest@ craft = cast<CraftRequest>(message);
        if (craft !is null) {
            Craft(session, player, craft.recipe);
            return true;
        }

        ItemFuelRequest@ fuel = cast<ItemFuelRequest>(message);
        if (fuel !is null) {
            AddFuel(session, player, fuel);
            return true;
        }

        ItemExtinguishRequest@ extinguish = cast<ItemExtinguishRequest>(message);
        if (extinguish !is null) {
            Extinguish(session, extinguish.id);
            return true;
        }

        ItemBoilRequest@ boil = cast<ItemBoilRequest>(message);
        if (boil !is null) {
            Boil(session, player, boil);
            return true;
        }

        ItemBurnRequest@ burn = cast<ItemBurnRequest>(message);
        if (burn !is null) {
            const uint index = GetInventory(player);
            if (m_inventories[index].IsValidSlot(burn.slot) && m_inventories[index].slots[burn.slot].item == burn.item
                && m_inventories[index].Take(burn.slot, burn.count > 0 ? burn.count : 1) > 0)
                SendInventory(session, player, index);
            return true;
        }

        return false;
    }

    private void Use(NetworkSession@ session, uint player, uint slot)
    {
        const uint index = GetInventory(player);
        if (!m_inventories[index].IsValidSlot(slot))
            return;

        const String item = m_inventories[index].slots[slot].item;
        ItemDefinition@ definition = Items::Get(item);
        if (definition is null || !definition.IsEdible())
            return;

        if (!definition.emptyItem.empty()) {
            if (!m_inventories[index].ReplaceOne(slot, definition.emptyItem))
                return;
        }
        else if (m_inventories[index].Take(slot, 1) == 0) {
            return;
        }

        SendInventory(session, player, index);

        ItemConsumed consumed;
        consumed.item = item;

        SerializedValue data;
        if (data.Store(consumed))
            session.SendTo(player, data);
    }

    private void Fill(NetworkSession@ session, uint player, uint slot)
    {
        const uint index = GetInventory(player);
        if (!m_inventories[index].IsValidSlot(slot))
            return;

        ItemDefinition@ definition = Items::Get(m_inventories[index].slots[slot].item);
        if (definition is null || definition.filledItem.empty())
            return;

        if (m_inventories[index].ReplaceOne(slot, definition.filledItem))
            SendInventory(session, player, index);
    }

    private void Craft(NetworkSession@ session, uint player, const String&in id)
    {
        Recipe@ recipe = Recipes::Find(id);
        if (recipe is null)
            return;

        const uint index = GetInventory(player);
        if (recipe.Craft(m_inventories[index]))
            SendInventory(session, player, index);
    }

    /// ------------------------------------------ инвентари ------------------------------------------

    /// Индекс инвентаря игрока; нового игрока заводит
    private uint GetInventory(uint player)
    {
        for (uint i = 0; i < m_players.size(); ++i) {
            if (m_players[i] == player)
                return i;
        }

        Inventory inventory;
        inventory.Reset();

        m_players.pushBack(player);
        m_inventories.pushBack(inventory);
        return m_players.size() - 1;
    }

    private void SendInventory(NetworkSession@ session, uint player, uint index)
    {
        InventorySnapshot snapshot;
        snapshot.slots = m_inventories[index].slots;

        SerializedValue data;
        if (data.Store(snapshot))
            session.SendTo(player, data);
    }

    /// ------------------------------------------ предметы мира ------------------------------------------

    private void Drop(NetworkSession@ session, uint player, ItemDropRequest@ request)
    {
        const uint index = GetInventory(player);
        if (!m_inventories[index].IsValidSlot(request.slot))
            return;

        const String item = m_inventories[index].slots[request.slot].item;
        ItemDefinition@ definition = Items::Get(item);
        const bool isPlaced = request.isPlaced && definition !is null && definition.isPlaceable;
        const uint count = m_inventories[index].Take(request.slot, isPlaced ? 1 : request.count);
        if (count == 0)
            return;

        WorldItem worldItem;
        worldItem.id = m_nextWorldItemId++;
        worldItem.body = request.body;
        worldItem.item = item;
        worldItem.count = count;
        worldItem.position = request.position;
        worldItem.up = request.up;
        /// соседние предметы лежат по-разному: шаг поворота не кратен полному обороту
        worldItem.yaw = float((worldItem.id * 137) % 360);
        worldItem.isPlaced = isPlaced;
        if (isPlaced && definition.IsBurnable())
            worldItem.burnUntil = GameClock::Instance().GetTime() + double(definition.burnTime);
        m_worldItems.pushBack(worldItem);

        SendInventory(session, player, index);
        SendWorldItem(session, worldItem);
    }

    private void DropAll(NetworkSession@ session, uint player, InventoryDropAllRequest@ request)
    {
        if (request.positions.size() == 0 || request.ups.size() != request.positions.size())
            return;

        const uint index = GetInventory(player);
        uint dropped = 0;

        for (uint slot = 0; slot < m_inventories[index].slots.size(); ++slot) {
            const String item = m_inventories[index].slots[slot].item;
            const uint count = m_inventories[index].Take(slot, 0);
            if (count == 0)
                continue;

            WorldItem worldItem;
            worldItem.id = m_nextWorldItemId++;
            worldItem.body = request.body;
            worldItem.item = item;
            worldItem.count = count;
            worldItem.position = request.positions[dropped % request.positions.size()];
            worldItem.up = request.ups[dropped % request.ups.size()];
            worldItem.yaw = float((worldItem.id * 137) % 360);
            m_worldItems.pushBack(worldItem);
            ++dropped;

            SendWorldItem(session, worldItem);
        }

        if (dropped > 0)
            SendInventory(session, player, index);
    }

    /// Предметы добычи объекта слоя layer (Harvest.as): каждая выпадающая стопка - в свою точку по кругу
    void SpawnHarvest(NetworkSession@ session, const String&in body, const String&in layer, const String&in prototype,
        const Vector<FVector3>&in positions, const Vector<FVector3>&in ups)
    {
        const int definition = Harvest::Find(layer, prototype);
        if (definition < 0 || positions.size() == 0 || ups.size() != positions.size())
            return;

        const Vector<HarvestDrop> drops = Harvest::definitions[uint(definition)].drops;
        for (uint i = 0; i < drops.size(); ++i) {
            WorldItem worldItem;
            worldItem.id = m_nextWorldItemId++;
            worldItem.body = body;
            worldItem.item = drops[i].item;
            worldItem.count = drops[i].count;
            worldItem.position = positions[i % positions.size()];
            worldItem.up = ups[i % ups.size()];
            worldItem.yaw = float((worldItem.id * 137) % 360);
            m_worldItems.pushBack(worldItem);

            SendWorldItem(session, worldItem);
        }
    }

    /// Не поместившееся остается лежать
    private void Pickup(NetworkSession@ session, uint player, uint id)
    {
        int found = -1;
        for (uint i = 0; i < m_worldItems.size(); ++i) {
            if (m_worldItems[i].id == id) {
                found = int(i);
                break;
            }
        }

        /// предмет успел подобрать другой игрок
        if (found < 0)
            return;

        const uint worldIndex = uint(found);
        ItemDefinition@ definition = Items::Get(m_worldItems[worldIndex].item);
        if (m_worldItems[worldIndex].isPlaced && definition !is null && definition.IsBurnable())
            return;

        const uint index = GetInventory(player);
        const uint left = m_inventories[index].Add(m_worldItems[worldIndex].item, m_worldItems[worldIndex].count);
        if (left == m_worldItems[worldIndex].count)
            return;

        m_worldItems[worldIndex].count = left;
        SendInventory(session, player, index);
        SendWorldItem(session, m_worldItems[worldIndex]);

        if (left == 0)
            m_worldItems.erase(worldIndex);
    }

    /// Топливо продлевает горение от текущего момента (погасший разгорается снова), не дальше maxBurnTime вперед;
    /// полный огонь топливо не берет
    private void AddFuel(NetworkSession@ session, uint player, ItemFuelRequest@ request)
    {
        int found = -1;
        for (uint i = 0; i < m_worldItems.size(); ++i) {
            if (m_worldItems[i].id == request.id) {
                found = int(i);
                break;
            }
        }
        if (found < 0)
            return;

        const uint worldIndex = uint(found);
        ItemDefinition@ target = Items::Get(m_worldItems[worldIndex].item);
        if (!m_worldItems[worldIndex].isPlaced || target is null || !target.IsBurnable() || target.burnsAway)
            return;

        const uint index = GetInventory(player);
        if (!m_inventories[index].IsValidSlot(request.slot))
            return;

        ItemDefinition@ fuel = Items::Get(m_inventories[index].slots[request.slot].item);
        if (fuel is null || fuel.fuel <= 0.0f)
            return;

        const double now = GameClock::Instance().GetTime();
        const double previous = m_worldItems[worldIndex].burnUntil;
        const double start = previous > now ? previous : now;
        const double limit = now + double(target.GetMaxBurnTime());
        if (start >= limit - 1.0 || m_inventories[index].Take(request.slot, 1) == 0)
            return;

        const double burnUntil = start + double(fuel.fuel);
        m_worldItems[worldIndex].burnUntil = burnUntil < limit ? burnUntil : limit;

        SendInventory(session, player, index);
        SendWorldItem(session, m_worldItems[worldIndex]);
    }

    /// Погасший в воде огонь: костер остается стоять, сгорающий (факел) - лежать обычным предметом, его можно подобрать
    private void Extinguish(NetworkSession@ session, uint id)
    {
        const int found = FindWorldItem(id);
        if (found < 0)
            return;

        const uint worldIndex = uint(found);
        const double now = GameClock::Instance().GetTime();
        ItemDefinition@ definition = Items::Get(m_worldItems[worldIndex].item);
        if (definition is null || !Items::IsBurning(m_worldItems[worldIndex], now))
            return;

        if (definition.burnsAway) {
            m_worldItems[worldIndex].isPlaced = false;
            m_worldItems[worldIndex].burnUntil = 0.0;
        }
        else {
            m_worldItems[worldIndex].burnUntil = now;
        }

        SendWorldItem(session, m_worldItems[worldIndex]);
    }

    /// Кипячение забирает boilFuel секунд горения: огонь, которому осталось меньше, не кипятит
    private void Boil(NetworkSession@ session, uint player, ItemBoilRequest@ request)
    {
        const int found = FindWorldItem(request.id);
        if (found < 0)
            return;

        const uint worldIndex = uint(found);
        const double now = GameClock::Instance().GetTime();
        ItemDefinition@ fire = Items::Get(m_worldItems[worldIndex].item);
        if (fire is null || fire.boilFuel <= 0.0f || !Items::IsBurning(m_worldItems[worldIndex], now)
            || m_worldItems[worldIndex].burnUntil - now < double(fire.boilFuel))
            return;

        const uint index = GetInventory(player);
        if (!m_inventories[index].IsValidSlot(request.slot))
            return;

        ItemDefinition@ item = Items::Get(m_inventories[index].slots[request.slot].item);
        if (item is null || item.boiledItem.empty() || !m_inventories[index].ReplaceOne(request.slot, item.boiledItem))
            return;

        m_worldItems[worldIndex].burnUntil -= double(fire.boilFuel);

        SendInventory(session, player, index);
        SendWorldItem(session, m_worldItems[worldIndex]);
    }

    /// -1 - предмета нет (подобран или сгорел)
    private int FindWorldItem(uint id) const
    {
        for (uint i = 0; i < m_worldItems.size(); ++i) {
            if (m_worldItems[i].id == id)
                return int(i);
        }
        return -1;
    }

    /// Сгоревшие предметы с burnsAway: игроки их уже не показывают, сервер убирает и рассылает удаление
    private void RemoveBurnedAway(NetworkSession@ session)
    {
        const double now = GameClock::Instance().GetTime();
        for (uint i = m_worldItems.size(); i > 0; --i) {
            if (!Items::IsBurnedAway(m_worldItems[i - 1], now))
                continue;

            m_worldItems[i - 1].count = 0;
            SendWorldItem(session, m_worldItems[i - 1]);
            m_worldItems.erase(i - 1);
        }
    }

    /// Подписка заменяет прежнюю; предметы, разосланные до нее, приходят набором - его отправка и есть начало подписки
    private void Subscribe(NetworkSession@ session, uint player, const String&in body)
    {
        bool isSubscribed = false;
        for (uint i = 0; i < m_subscribers.size(); ++i) {
            if (m_subscribers[i] == player) {
                m_subscribedBodies[i] = body;
                isSubscribed = true;
                break;
            }
        }

        if (!isSubscribed) {
            m_subscribers.pushBack(player);
            m_subscribedBodies.pushBack(body);
        }

        WorldItemsSnapshot snapshot;
        snapshot.body = body;
        for (uint i = 0; i < m_worldItems.size(); ++i) {
            if (m_worldItems[i].body == body)
                snapshot.items.pushBack(m_worldItems[i]);
        }

        SerializedValue data;
        if (data.Store(snapshot))
            session.SendTo(player, data);
    }

    /// Всем подписанным на тело предмета, включая автора изменения: у него предмет меняет только сервер.
    /// Игрок, которому отправить не удалось, отключился - его подписка больше не нужна
    private void SendWorldItem(NetworkSession@ session, const WorldItem&in item)
    {
        WorldItemUpdate update;
        update.item = item;

        SerializedValue data;
        if (!data.Store(update))
            return;

        for (uint i = 0; i < m_subscribers.size(); ) {
            if (!(m_subscribedBodies[i] == item.body)) {
                ++i;
                continue;
            }

            if (session.SendTo(m_subscribers[i], data)) {
                ++i;
                continue;
            }

            m_subscribers.erase(i);
            m_subscribedBodies.erase(i);
        }
    }
}
