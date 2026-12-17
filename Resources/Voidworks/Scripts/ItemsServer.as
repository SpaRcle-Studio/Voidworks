/// Предметы на сервере: инвентари игроков и предметы, лежащие в мире. Геометрия серверу не нужна: где лечь
/// предмету, решает выбросивший игрок. Сообщения разбирает NetworkConsole и передает сюда.
/// Инвентари лежат в записях игроков (PlayersServer.as).

class ItemsServer
{
    /// выставляется при каждом сообщении
    private PlayersServer@ m_players;

    private Vector<WorldItem> m_worldItems;
    private uint m_nextWorldItemId = 1;

    /// Подписки на предметы мира: игрок m_subscribers[i] получает предметы тела m_subscribedBodies[i]
    private Vector<uint> m_subscribers;
    private Vector<String> m_subscribedBodies;

    /// InventorySnapshot::change игроков m_changePlayers
    private Vector<uint> m_changePlayers;
    private Vector<uint> m_changes;

    bool IsEmpty() const
    {
        return m_worldItems.size() == 0 && m_subscribers.size() == 0;
    }

    void Clear()
    {
        m_worldItems.clear();
        m_subscribers.clear();
        m_subscribedBodies.clear();
        m_changePlayers.clear();
        m_changes.clear();
        m_nextWorldItemId = 1;
    }

    void Store(WorldSaveData&inout data) const
    {
        data.items = m_worldItems;
        data.nextItemId = m_nextWorldItemId;
    }

    void Restore(const WorldSaveData&in data)
    {
        Clear();
        m_worldItems = data.items;
        m_nextWorldItemId = data.nextItemId;
    }

    /// false - сообщение не о предметах. Игрок player уже известен players
    bool Handle(NetworkSession@ session, PlayersServer@ players, uint player, NetworkMessage@ message)
    {
        @m_players = players;
        RemoveBurnedAway(session);

        if (cast<InventoryRequest>(message) !is null) {
            SetChange(player, 0);
            m_players.SendKnowledge(session, player);
            SendInventory(session, player, GetInventory(player));
            return true;
        }

        InventoryMoveCommand@ move = cast<InventoryMoveCommand>(message);
        if (move !is null) {
            const uint index = GetInventory(player);
            for (uint i = 0; i < move.moves.size(); ++i)
                m_players.records[index].inventory.Move(move.moves[i].from, move.moves[i].to, move.moves[i].count);
            if (move.isSorted)
                m_players.records[index].inventory.Sort(Items::HOTBAR_SIZE);
            SetChange(player, move.change);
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

        NoteReadRequest@ read = cast<NoteReadRequest>(message);
        if (read !is null) {
            const int found = FindWorldItem(read.id);
            if (found >= 0 && !m_worldItems[uint(found)].note.empty())
                m_players.Learn(session, player, Knowledge::NOTE, m_worldItems[uint(found)].note);
            return true;
        }

        ItemGiveCommand@ give = cast<ItemGiveCommand>(message);
        if (give !is null) {
            const uint index = GetInventory(player);
            ItemData data;
            if (give.isFresh)
                data.SetInteger(ItemKeys::MOISTURE, Drying::FULL);
            m_players.records[index].inventory.Add(give.item, give.count, data);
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

        StandingVesselRequest@ vessel = cast<StandingVesselRequest>(message);
        if (vessel !is null) {
            UseVessel(session, player, vessel);
            return true;
        }

        StandingStorageCommand@ storage = cast<StandingStorageCommand>(message);
        if (storage !is null) {
            MoveStorage(session, player, storage);
            return true;
        }

        InventoryDropAllRequest@ dropAll = cast<InventoryDropAllRequest>(message);
        if (dropAll !is null) {
            DropAll(session, player, dropAll);
            return true;
        }

        ArrivalLanded@ landed = cast<ArrivalLanded>(message);
        if (landed !is null) {
            Land(session, player, landed);
            return true;
        }

        CraftRequest@ craft = cast<CraftRequest>(message);
        if (craft !is null) {
            Craft(session, player, craft.recipe, craft.count);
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

        ToolUseCommand@ toolUse = cast<ToolUseCommand>(message);
        if (toolUse !is null) {
            UseTool(session, player, toolUse);
            return true;
        }

        TerrainYieldCommand@ yieldCommand = cast<TerrainYieldCommand>(message);
        if (yieldCommand !is null) {
            GiveYield(session, player, yieldCommand);
            return true;
        }

        HandworkSpendCommand@ workSpend = cast<HandworkSpendCommand>(message);
        if (workSpend !is null) {
            const uint index = GetInventory(player);
            ItemDefinition@ definition = Items::Get(workSpend.item);
            if (definition !is null && m_players.records[index].inventory.Remove(workSpend.item, 1) && definition.isUnidentified)
                m_players.Learn(session, player, Knowledge::USE, workSpend.item);
            SendInventory(session, player, index);
            return true;
        }

        HandworkYieldCommand@ workYield = cast<HandworkYieldCommand>(message);
        if (workYield !is null) {
            if (!Items::Exists(workYield.item) || GiveItem(session, m_players, player, workYield.item, workYield.data))
                return true;

            SpawnItem(session, workYield.body, workYield.item, 1, workYield.position, workYield.up, workYield.data);
            SendNotice(session, player, "notice.no_room");
            return true;
        }

        ItemSpendCommand@ spend = cast<ItemSpendCommand>(message);
        if (spend !is null) {
            const uint index = GetInventory(player);
            if (!m_players.records[index].inventory.Remove(spend.item, spend.count))
                SendInventory(session, player, index);
            return true;
        }

        ItemBurnRequest@ burn = cast<ItemBurnRequest>(message);
        if (burn !is null) {
            const uint index = GetInventory(player);
            if (m_players.records[index].inventory.IsValidSlot(burn.slot) && m_players.records[index].inventory.slots[burn.slot].item == burn.item
                && m_players.records[index].inventory.Take(burn.slot, burn.count > 0 ? burn.count : 1) > 0)
                SendInventory(session, player, index);
            return true;
        }

        return false;
    }

    private void Use(NetworkSession@ session, uint player, uint slot)
    {
        const uint index = GetInventory(player);
        if (!m_players.records[index].inventory.IsValidSlot(slot))
            return;

        const String item = m_players.records[index].inventory.slots[slot].item;
        if (Cooking::IsRaw(item)) {
            EmptyPot(session, player, index, slot);
            return;
        }

        ItemDefinition@ definition = Items::Get(item);
        if (definition is null || !definition.IsEdible())
            return;

        const ItemConsumed consumed = Cooking::GetServing(item, m_players.records[index].inventory.slots[slot].data);
        const Vector<String> pieces = Cooking::GetPieces(m_players.records[index].inventory.slots[slot].data);

        if (definition.servings > 0) {
            Cooking::TakeServing(m_players.records[index].inventory.slots[slot]);
        }
        else if (!definition.emptyItem.empty()) {
            if (!m_players.records[index].inventory.ReplaceOne(slot, definition.emptyItem))
                return;
        }
        else if (m_players.records[index].inventory.Take(slot, 1) == 0) {
            return;
        }

        SendInventory(session, player, index);
        if (definition.isUnidentified)
            m_players.Learn(session, player, Knowledge::USE, item);
        for (uint i = 0; i < pieces.size(); ++i) {
            const ItemDefinition@ piece = Items::Get(pieces[i]);
            if (piece !is null && piece.isUnidentified)
                m_players.Learn(session, player, Knowledge::USE, pieces[i]);
        }

        SerializedValue data;
        if (data.Store(consumed))
            session.SendTo(player, data);
    }

    /// Несваренная еда возвращается в рюкзак, вода остаётся в горшке. Все или ничего: без места горшок не меняется
    private void EmptyPot(NetworkSession@ session, uint player, uint index, uint slot)
    {
        const Vector<ItemStack> before = m_players.records[index].inventory.slots;
        const Vector<String> pieces = Cooking::GetPieces(before[slot].data);
        for (uint i = 0; i < pieces.size(); ++i) {
            if (m_players.records[index].inventory.Add(pieces[i], 1) > 0) {
                m_players.records[index].inventory.slots = before;
                SendNotice(session, player, "notice.no_room");
                return;
            }
        }

        m_players.records[index].inventory.slots[slot].item = Items::Get(before[slot].item).cookwareItem;
        m_players.records[index].inventory.slots[slot].data.KeepOwn();
        SendInventory(session, player, index);
    }

    private void Fill(NetworkSession@ session, uint player, uint slot)
    {
        const uint index = GetInventory(player);
        if (!m_players.records[index].inventory.IsValidSlot(slot))
            return;

        ItemDefinition@ definition = Items::Get(m_players.records[index].inventory.slots[slot].item);
        if (!Vessels::CanFill(definition, m_players.records[index].inventory.slots[slot].data))
            return;

        if (m_players.records[index].inventory.ReplaceOne(slot, definition.filledItem))
            SendInventory(session, player, index);
    }

    /// ------------------------------------------ вазон (Vessels.as) ------------------------------------------

    private void UseVessel(NetworkSession@ session, uint player, StandingVesselRequest@ request)
    {
        const int found = FindWorldItem(request.id);
        if (found < 0)
            return;

        const uint worldIndex = uint(found);
        ItemDefinition@ definition = Items::Get(m_worldItems[worldIndex].item);
        if (!m_worldItems[worldIndex].isPlaced || !Vessels::IsStanding(definition))
            return;

        ItemStack vessel;
        vessel.item = m_worldItems[worldIndex].item;
        vessel.count = 1;
        vessel.data = m_worldItems[worldIndex].data;

        const uint index = GetInventory(player);
        if (request.isDrinking) {
            if (!Vessels::IsWater(definition))
                return;

            SerializedValue data;
            if (data.Store(Cooking::GetServing(vessel.item, vessel.data)))
                session.SendTo(player, data);
            Cooking::TakeServing(vessel);
        }
        else {
            if (!m_players.records[index].inventory.IsValidSlot(request.slot) || !IsStorageEmpty(worldIndex)
                || !(Vessels::Pour(m_players.records[index].inventory.slots[request.slot], vessel)
                    || Vessels::Pour(vessel, m_players.records[index].inventory.slots[request.slot])))
                return;
            SendInventory(session, player, index);
        }

        m_worldItems[worldIndex].item = vessel.item;
        m_worldItems[worldIndex].data = vessel.data;
        SendWorldItem(session, m_worldItems[worldIndex]);
    }

    private void MoveStorage(NetworkSession@ session, uint player, StandingStorageCommand@ command)
    {
        const uint index = GetInventory(player);
        const int found = FindWorldItem(command.id);
        BuildPartDefinition@ storage = found < 0 || !m_worldItems[uint(found)].isPlaced ? null
            : Vessels::GetStorage(Items::Get(m_worldItems[uint(found)].item), m_worldItems[uint(found)].data);
        if (storage !is null) {
            BlockRecord record;
            Vessels::OpenRecord(m_worldItems[uint(found)], storage, record);
            record.Transfer(storage, m_players.records[index].inventory, command.from, command.to, command.count);
            m_worldItems[uint(found)].content = record.content;
            SendWorldItem(session, m_worldItems[uint(found)]);
        }
        /// и при отказе: игрок уже переложил у себя
        SendInventory(session, player, index);
    }

    private bool IsStorageEmpty(uint worldIndex) const
    {
        for (uint i = 0; i < m_worldItems[worldIndex].content.slots.size(); ++i) {
            if (!m_worldItems[worldIndex].content.slots[i].IsEmpty())
                return false;
        }
        return true;
    }

    private void UseTool(NetworkSession@ session, uint player, ToolUseCommand@ command)
    {
        const uint index = GetInventory(player);
        if (!m_players.records[index].inventory.IsValidSlot(command.slot) || !(m_players.records[index].inventory.slots[command.slot].item == command.item)) {
            SendInventory(session, player, index);
            return;
        }

        if (!m_players.records[index].inventory.Wear(command.slot, command.uses))
            return;

        SendInventory(session, player, index);
        SendNotice(session, player, "notice.tool_broken");
    }

    private void GiveYield(NetworkSession@ session, uint player, TerrainYieldCommand@ command)
    {
        const uint index = GetInventory(player);
        bool hasLeft = false;
        for (uint i = 0; i < command.items.size() && i < command.counts.size(); ++i) {
            if (!Items::Exists(command.items[i]) || command.counts[i] == 0)
                continue;

            const uint left = m_players.records[index].inventory.Add(command.items[i], command.counts[i]);
            SendReceived(session, player, command.items[i], command.counts[i] - left);
            if (left == 0)
                continue;

            hasLeft = true;
            SpawnItem(session, command.body, command.items[i], left, command.position, command.up);
        }

        SendInventory(session, player, index);
        if (hasLeft)
            SendNotice(session, player, "notice.no_room");
    }

    private void Craft(NetworkSession@ session, uint player, const String&in id, uint count)
    {
        Recipe@ recipe = Recipes::Find(id);
        if (recipe is null)
            return;

        const uint index = GetInventory(player);
        uint crafted = 0;
        while (crafted < count && recipe.Craft(m_players.records[index].inventory))
            ++crafted;

        if (crafted > 0) {
            SendInventory(session, player, index);
            for (uint i = 0; i < recipe.ingredients.size(); ++i) {
                if (Items::Get(recipe.ingredients[i].item).isUnidentified)
                    m_players.Learn(session, player, Knowledge::USE, recipe.ingredients[i].item);
            }
        }
        if (crafted < count && recipe.CanCraft(m_players.records[index].inventory))
            SendNotice(session, player, "notice.no_room");
    }

    /// ------------------------------------------ для других систем сервера ------------------------------------------

    /// Одна штука item из инвентаря игрока. false - её нет
    bool TakeItem(NetworkSession@ session, PlayersServer@ players, uint player, const String&in item)
    {
        @m_players = players;
        const uint index = GetInventory(player);
        if (!m_players.records[index].inventory.Remove(item, 1))
            return false;

        SendInventory(session, player, index);
        return true;
    }

    /// Одна штука item в инвентарь игрока. false - не поместилась
    bool GiveItem(NetworkSession@ session, PlayersServer@ players, uint player, const String&in item, const ItemData&in itemData)
    {
        @m_players = players;
        const uint index = GetInventory(player);
        if (m_players.records[index].inventory.Add(item, 1, itemData) > 0)
            return false;

        SendInventory(session, player, index);
        SendReceived(session, player, item, 1);
        return true;
    }

    bool HasItem(PlayersServer@ players, uint player, const String&in item)
    {
        @m_players = players;
        return m_players.records[GetInventory(player)].inventory.Count(item) > 0;
    }

    /// Есть ли у игрока предмет, которым разжигают (Items.json: igniter)
    bool HasIgniter(PlayersServer@ players, uint player)
    {
        @m_players = players;
        const uint index = GetInventory(player);
        for (uint i = 0; i < m_players.records[index].inventory.slots.size(); ++i) {
            const ItemDefinition@ definition = Items::Get(m_players.records[index].inventory.slots[i].item);
            if (definition !is null && definition.isIgniter)
                return true;
        }
        return false;
    }

    /// null - ячейка пуста
    ItemDefinition@ GetSlotDefinition(PlayersServer@ players, uint player, uint slot)
    {
        @m_players = players;
        const uint index = GetInventory(player);
        if (!m_players.records[index].inventory.IsValidSlot(slot) || m_players.records[index].inventory.slots[slot].IsEmpty())
            return null;
        return Items::Get(m_players.records[index].inventory.slots[slot].item);
    }

    /// 0..1, влажность стопки ячейки (Drying.as)
    float GetSlotMoisture(PlayersServer@ players, uint player, uint slot)
    {
        @m_players = players;
        const uint index = GetInventory(player);
        return m_players.records[index].inventory.IsValidSlot(slot) ? Drying::GetMoisture(m_players.records[index].inventory.slots[slot].data) : 0.0f;
    }

    /// Возвращает, сколько взято
    uint TakeSlot(NetworkSession@ session, PlayersServer@ players, uint player, uint slot, uint count)
    {
        @m_players = players;
        const uint index = GetInventory(player);
        const uint taken = m_players.records[index].inventory.Take(slot, count);
        if (taken > 0)
            SendInventory(session, player, index);
        return taken;
    }

    /// Между инвентарём игрока и работающим блоком
    void Transfer(NetworkSession@ session, PlayersServer@ players, uint player, BlockRecord@ record, const BuildPartDefinition@ definition,
        uint from, uint to, uint count)
    {
        @m_players = players;
        const uint index = GetInventory(player);
        record.Transfer(definition, m_players.records[index].inventory, from, to, count);
        SendInventory(session, player, index);
    }

    /// Что осталось на месте посадки персонажа (Arrival.as)
    private void Land(NetworkSession@ session, uint player, ArrivalLanded@ landed)
    {
        const uint index = GetInventory(player);
        if (!m_players.records[index].isInFlight)
            return;

        m_players.records[index].isInFlight = false;

        for (uint i = 0; i < landed.items.size(); ++i) {
            if (!Items::Exists(landed.items[i].item))
                continue;

            WorldItem worldItem;
            worldItem.id = m_nextWorldItemId++;
            worldItem.body = landed.body;
            worldItem.item = landed.items[i].item;
            worldItem.count = 1;
            worldItem.position = landed.items[i].position;
            worldItem.up = landed.items[i].up;
            worldItem.yaw = landed.items[i].yaw;
            worldItem.isPlaced = landed.items[i].isPlaced;
            if (landed.items[i].isSigned)
                worldItem.note = "" + m_players.records[index].iteration;
            m_worldItems.pushBack(worldItem);
            SendWorldItem(session, worldItem);
        }
    }

    /// Предмет стоянки прошлой итерации (Sites.as): стоящий - не горит
    void PlaceSiteObject(NetworkSession@ session, const String&in body, const SiteObject&in object, const FVector3&in position, const FVector3&in up)
    {
        if (!Items::Exists(object.item))
            return;

        WorldItem worldItem;
        worldItem.id = m_nextWorldItemId++;
        worldItem.body = body;
        worldItem.item = object.item;
        worldItem.count = object.count;
        worldItem.position = position;
        worldItem.up = up;
        worldItem.yaw = object.yaw;
        worldItem.isPlaced = !object.isDropped;
        worldItem.note = object.note;
        if (object.isFresh)
            worldItem.data.SetInteger(ItemKeys::MOISTURE, Drying::FULL);
        m_worldItems.pushBack(worldItem);

        SendWorldItem(session, worldItem);
    }

    void SpawnItem(NetworkSession@ session, const String&in body, const String&in item, uint count, const FVector3&in position, const FVector3&in up)
    {
        SpawnItem(session, body, item, count, position, up, Items::NO_DATA);
    }

    void SpawnItem(NetworkSession@ session, const String&in body, const String&in item, uint count, const FVector3&in position, const FVector3&in up,
        const ItemData&in data)
    {
        if (!Items::Exists(item) || count == 0)
            return;

        WorldItem worldItem;
        worldItem.id = m_nextWorldItemId++;
        worldItem.body = body;
        worldItem.item = item;
        worldItem.count = count;
        worldItem.data = data;
        worldItem.position = position;
        worldItem.up = up;
        worldItem.yaw = float((worldItem.id * 137) % 360);
        m_worldItems.pushBack(worldItem);

        SendWorldItem(session, worldItem);
    }

    /// ------------------------------------------ инвентари ------------------------------------------

    /// Номер записи игрока в m_players
    private uint GetInventory(uint player) const
    {
        return uint(m_players.FindRecord(player));
    }

    private void SendInventory(NetworkSession@ session, uint player, uint index)
    {
        InventorySnapshot snapshot;
        snapshot.slots = m_players.records[index].inventory.slots;
        for (uint i = 0; i < m_changePlayers.size(); ++i) {
            if (m_changePlayers[i] == player)
                snapshot.change = m_changes[i];
        }

        SerializedValue data;
        if (data.Store(snapshot))
            session.SendTo(player, data);

        m_players.LearnInventory(session, player);
    }

    private void SetChange(uint player, uint change)
    {
        for (uint i = 0; i < m_changePlayers.size(); ++i) {
            if (m_changePlayers[i] == player) {
                m_changes[i] = change;
                return;
            }
        }
        m_changePlayers.pushBack(player);
        m_changes.pushBack(change);
    }

    /// ------------------------------------------ предметы мира ------------------------------------------

    private void Drop(NetworkSession@ session, uint player, ItemDropRequest@ request)
    {
        const uint index = GetInventory(player);
        if (!m_players.records[index].inventory.IsValidSlot(request.slot))
            return;

        const String item = m_players.records[index].inventory.slots[request.slot].item;
        const ItemData data = m_players.records[index].inventory.slots[request.slot].data;
        ItemDefinition@ definition = Items::Get(item);
        const bool isPlaced = request.isPlaced && definition !is null && definition.isPlaceable;
        const uint count = m_players.records[index].inventory.Take(request.slot, isPlaced ? 1 : request.count);
        if (count == 0)
            return;

        WorldItem worldItem;
        worldItem.id = m_nextWorldItemId++;
        worldItem.body = request.body;
        worldItem.item = item;
        worldItem.count = count;
        worldItem.data = data;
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

        for (uint slot = 0; slot < m_players.records[index].inventory.slots.size(); ++slot) {
            const String item = m_players.records[index].inventory.slots[slot].item;
            const ItemData data = m_players.records[index].inventory.slots[slot].data;
            const uint count = m_players.records[index].inventory.Take(slot, 0);
            if (count == 0)
                continue;

            WorldItem worldItem;
            worldItem.id = m_nextWorldItemId++;
            worldItem.body = request.body;
            worldItem.item = item;
            worldItem.count = count;
            worldItem.data = data;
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

    /// Добыча объекта слоя layer с масштабом scale (Harvest.as) - в инвентарь игрока; что не поместилось, ложится в точки
    /// positions по кругу
    void GiveHarvest(NetworkSession@ session, PlayersServer@ players, uint player, const String&in body, const String&in layer,
        const String&in prototype, float scale, const Vector<FVector3>&in positions, const Vector<FVector3>&in ups)
    {
        const int definition = Harvest::Find(layer, prototype);
        if (definition < 0)
            return;

        @m_players = players;
        const uint index = GetInventory(player);
        bool hasLeft = false;
        const Vector<HarvestDrop> drops = Harvest::definitions[uint(definition)].drops;
        for (uint i = 0; i < drops.size(); ++i) {
            ItemData data;
            if (drops[i].isFresh)
                data.SetInteger(ItemKeys::MOISTURE, Drying::FULL);

            const uint count = Harvest::definitions[uint(definition)].GetDropCount(drops[i], scale);
            const uint left = m_players.records[index].inventory.Add(drops[i].item, count, data);
            SendReceived(session, player, drops[i].item, count - left);
            if (left == 0)
                continue;

            hasLeft = true;
            if (positions.size() > 0 && ups.size() == positions.size())
                SpawnItem(session, body, drops[i].item, left, positions[i % positions.size()], ups[i % ups.size()], data);
        }

        SendInventory(session, player, index);
        if (hasLeft)
            SendNotice(session, player, "notice.no_room");
    }

    private void SendReceived(NetworkSession@ session, uint player, const String&in item, uint count)
    {
        if (count == 0)
            return;

        ItemReceived received;
        received.item = item;
        received.count = count;

        SerializedValue data;
        if (data.Store(received))
            session.SendTo(player, data);
    }

    private void SendNotice(NetworkSession@ session, uint player, const String&in textId)
    {
        WorldNotice notice;
        notice.textId = textId;

        SerializedValue data;
        if (data.Store(notice))
            session.SendTo(player, data);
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
        if (m_worldItems[worldIndex].isPlaced && definition !is null && (definition.IsBurnable() || definition.isFixed))
            return;
        if (!IsStorageEmpty(worldIndex)) {
            SendNotice(session, player, "notice.storage_not_empty");
            return;
        }

        const uint index = GetInventory(player);
        const uint left = m_players.records[index].inventory.Add(m_worldItems[worldIndex].item, m_worldItems[worldIndex].count, m_worldItems[worldIndex].data);
        if (left == m_worldItems[worldIndex].count) {
            SendNotice(session, player, "notice.no_room");
            return;
        }

        SendReceived(session, player, m_worldItems[worldIndex].item, m_worldItems[worldIndex].count - left);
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
        if (!m_players.records[index].inventory.IsValidSlot(request.slot))
            return;

        ItemDefinition@ fuel = Items::Get(m_players.records[index].inventory.slots[request.slot].item);
        if (fuel is null || fuel.fuel <= 0.0f)
            return;

        const double now = GameClock::Instance().GetTime();
        const double previous = m_worldItems[worldIndex].burnUntil;
        const double start = previous > now ? previous : now;
        const double limit = now + double(target.GetMaxBurnTime());
        const float moisture = Drying::GetMoisture(m_players.records[index].inventory.slots[request.slot].data);
        if (previous <= now && moisture > Drying::WET) {
            SendNotice(session, player, "notice.wet_fuel");
            return;
        }
        if (start >= limit - 1.0 || m_players.records[index].inventory.Take(request.slot, 1) == 0)
            return;

        const double burnUntil = start + double(fuel.GetBurnTime(moisture));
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
        if (!m_players.records[index].inventory.IsValidSlot(request.slot))
            return;

        ItemDefinition@ item = Items::Get(m_players.records[index].inventory.slots[request.slot].item);
        if (item is null)
            return;

        if (Cooking::IsRaw(item.id))
            Cooking::Cook(m_players.records[index].inventory.slots[request.slot]);
        else if (item.boiledItem.empty() || !m_players.records[index].inventory.ReplaceOne(request.slot, item.boiledItem, true))
            return;

        m_worldItems[worldIndex].burnUntil -= double(fire.boilFuel);

        SendInventory(session, player, index);
        SendWorldItem(session, m_worldItems[worldIndex]);
    }

    /// Лежащее у горящего огня сохнет, пока тот горит, а глина (airDried) - всегда (Drying.as). Рассылается, только когда изменилось показанное игрокам
    void Dry(NetworkSession@ session, double from, double to)
    {
        for (uint i = 0; i < m_worldItems.size(); ++i) {
            if (m_worldItems[i].isPlaced || m_worldItems[i].data.IsEmpty() || !m_worldItems[i].data.Has(ItemKeys::MOISTURE))
                continue;

            const ItemDefinition@ definition = Items::Get(m_worldItems[i].item);
            const float seconds = GetFireTime(m_worldItems[i], from, to) * Drying::FIRE_SPEED
                + (definition !is null && definition.isAirDried ? float(to - from) : 0.0f);
            if (seconds <= 0.0f)
                continue;

            const int shown = int(Drying::GetMoisture(m_worldItems[i].data) * 10.0f);
            Drying::Dry(m_worldItems[i].item, m_worldItems[i].data, seconds);
            if (int(Drying::GetMoisture(m_worldItems[i].data) * 10.0f) != shown || !m_worldItems[i].data.Has(ItemKeys::MOISTURE))
                SendWorldItem(session, m_worldItems[i]);
        }
    }

    /// Сколько секунд промежутка рядом с item горел огонь
    private float GetFireTime(const WorldItem&in item, double from, double to) const
    {
        double result = 0.0;
        for (uint i = 0; i < m_worldItems.size(); ++i) {
            if (!m_worldItems[i].isPlaced || m_worldItems[i].burnUntil <= from || !(m_worldItems[i].body == item.body))
                continue;

            const ItemDefinition@ definition = Items::Get(m_worldItems[i].item);
            if (definition is null || definition.burnsAway || !definition.IsBurnable()
                || (m_worldItems[i].position - item.position).Length() > definition.heatRadius * 0.6f)
                continue;

            const double until = m_worldItems[i].burnUntil < to ? m_worldItems[i].burnUntil : to;
            result = until - from > result ? until - from : result;
        }
        return float(result);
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
