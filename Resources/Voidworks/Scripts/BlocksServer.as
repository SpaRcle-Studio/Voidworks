/// Работающие блоки на сервере (Blocks.as): содержимое и состояние. Запись блока появляется при первом обращении к готовой
/// детали и исчезает вместе с ней. Сообщения приходят через BuildServer.

class BlocksServer
{
    private Vector<BlockRecord@> m_records;

    /// игрок m_viewers[i] держит открытым блок m_viewedParts[i] постройки m_viewedGrids[i]
    private Vector<uint> m_viewers;
    private Vector<uint> m_viewedGrids;
    private Vector<uint> m_viewedParts;

    void Clear()
    {
        m_records.clear();
        m_viewers.clear();
        m_viewedGrids.clear();
        m_viewedParts.clear();
    }

    void Store(WorldSaveData&inout data) const
    {
        data.blocks.clear();
        for (uint i = 0; i < m_records.size(); ++i)
            data.blocks.pushBack(m_records[i]);
    }

    void Restore(const WorldSaveData&in data, BuildServer@ building)
    {
        Clear();
        for (uint i = 0; i < data.blocks.size(); ++i) {
            BuildPartDefinition@ definition = building.FindBlock(data.blocks[i].grid, data.blocks[i].part);
            if (definition is null)
                continue;

            /// число ячеек могло измениться вместе с описанием детали
            BlockRecord@ record = BlockRecord();
            record.Reset(definition, data.blocks[i].grid, data.blocks[i].part);
            record.furnace = data.blocks[i].furnace;
            for (uint j = 0; j < record.content.slots.size() && j < data.blocks[i].content.slots.size(); ++j) {
                record.content.slots[j] = data.blocks[i].content.slots[j];
                record.progress[j] = data.blocks[i].progress[j];
                record.overheat[j] = data.blocks[i].overheat[j];
                if (j < record.temperatures.size() && j < data.blocks[i].temperatures.size())
                    record.temperatures[j] = data.blocks[i].temperatures[j];
            }
            m_records.pushBack(record);
        }
    }

    /// false - сообщение не о блоках
    bool Handle(NetworkSession@ session, PlayersServer@ players, uint player, NetworkMessage@ message, ItemsServer@ items, BuildServer@ building)
    {
        BlockOpenRequest@ open = cast<BlockOpenRequest>(message);
        if (open !is null) {
            Close(session, player, building);
            if (open.isOpen)
                Open(session, player, open, building);
            return true;
        }

        BlockMoveCommand@ move = cast<BlockMoveCommand>(message);
        if (move !is null) {
            Move(session, players, player, move, items, building);
            return true;
        }

        FurnaceFuelRequest@ fuel = cast<FurnaceFuelRequest>(message);
        if (fuel !is null) {
            AddFuel(session, players, player, fuel, items, building);
            return true;
        }

        FurnaceDraftCommand@ draft = cast<FurnaceDraftCommand>(message);
        if (draft !is null) {
            BuildPartDefinition@ definition;
            BlockRecord@ record = GetFurnace(draft.grid, draft.part, building, definition);
            if (record !is null && draft.draft < definition.furnace.drafts.size()) {
                record.furnace.draft = draft.draft;
                Send(session, record, definition, building);
            }
            return true;
        }

        FurnaceLightRequest@ light = cast<FurnaceLightRequest>(message);
        if (light !is null) {
            Light(session, players, player, light, items, building);
            return true;
        }

        FurnaceBoilRequest@ boil = cast<FurnaceBoilRequest>(message);
        if (boil !is null) {
            BuildPartDefinition@ definition;
            BlockRecord@ record = GetFurnace(boil.grid, boil.part, building, definition);
            if (record !is null && record.CanBoil(definition.furnace) && items.HeatSlot(session, players, player, boil.slot)) {
                record.furnace.fuel -= definition.furnace.boilFuel;
                Send(session, record, definition, building);
            }
            return true;
        }

        FurnaceFloodReport@ flood = cast<FurnaceFloodReport>(message);
        if (flood !is null) {
            BuildPartDefinition@ definition;
            BlockRecord@ record = GetFurnace(flood.grid, flood.part, building, definition);
            if (record !is null && record.furnace.isLit) {
                record.furnace.isLit = false;
                record.furnace.fire = Furnaces::AMBIENT;
                record.furnace.walls = Furnaces::AMBIENT;
                Send(session, record, definition, building);
            }
            return true;
        }

        return false;
    }

    /// ------------------------------------------ записи ------------------------------------------

    private int Find(uint grid, uint part) const
    {
        for (uint i = 0; i < m_records.size(); ++i) {
            if (m_records[i].part == part && m_records[i].grid == grid)
                return int(i);
        }
        return -1;
    }

    /// null - такой готовой детали нет или она не работающий блок
    private BlockRecord@ Get(uint grid, uint part, BuildServer@ building, BuildPartDefinition@&out definition)
    {
        @definition = building.FindBlock(grid, part);
        if (definition is null)
            return null;

        const int index = Find(grid, part);
        if (index >= 0)
            return m_records[uint(index)];

        BlockRecord@ record = BlockRecord();
        record.Reset(definition, grid, part);
        m_records.pushBack(record);
        return record;
    }

    /// Печь, доведённая до текущего времени
    private BlockRecord@ GetFurnace(uint grid, uint part, BuildServer@ building, BuildPartDefinition@&out definition)
    {
        BlockRecord@ record = Get(grid, part, building, definition);
        if (record is null || definition.furnace is null)
            return null;

        record.Advance(definition.furnace, GameClock::Instance().GetTime());
        return record;
    }

    /// Деталь достроена: блок получает топливо, с которым ставится (FurnaceDefinition::startFuel)
    void Start(NetworkSession@ session, uint grid, uint part, BuildServer@ building)
    {
        BuildPartDefinition@ definition;
        BlockRecord@ record = Get(grid, part, building, definition);
        if (record is null || definition.furnace is null || definition.furnace.startFuel <= 0.0f)
            return;

        record.Start(definition.furnace, GameClock::Instance().GetTime());
        Send(session, record, definition, building);
    }

    /// Прогоревшие блоки с burnsAway: номера построек и деталей, которые пора убрать
    void CollectBurnedAway(BuildServer@ building, Vector<uint>& grids, Vector<uint>& parts)
    {
        const double now = GameClock::Instance().GetTime();
        for (uint i = 0; i < m_records.size(); ++i) {
            BuildPartDefinition@ definition = building.FindBlock(m_records[i].grid, m_records[i].part);
            if (definition is null || definition.furnace is null || !definition.furnace.burnsAway)
                continue;

            m_records[i].Advance(definition.furnace, now);
            if (m_records[i].IsBurnedAway(definition.furnace)) {
                grids.pushBack(m_records[i].grid);
                parts.pushBack(m_records[i].part);
            }
        }
    }

    /// Блок исчез сам: запись удаляется, что бы в нём ни было
    void Forget(uint grid, uint part)
    {
        const int index = Find(grid, part);
        if (index >= 0)
            m_records.erase(uint(index));
    }

    /// Горящие сейчас блоки
    void CollectFires(BuildServer@ building, Vector<FireSpot>& fires)
    {
        const double now = GameClock::Instance().GetTime();
        for (uint i = 0; i < m_records.size(); ++i) {
            BuildPartDefinition@ definition = building.FindBlock(m_records[i].grid, m_records[i].part);
            if (definition is null || definition.furnace is null || !m_records[i].furnace.isLit)
                continue;

            m_records[i].Advance(definition.furnace, now);
            FireSpot fire;
            if (!m_records[i].furnace.isLit || !building.GetPartBodyPosition(m_records[i].grid, m_records[i].part, fire.body, fire.position))
                continue;
            fire.dryingRadius = definition.furnace.heatRadius * Drying::FIRE_REACH;
            fires.pushBack(fire);
        }
    }

    /// Деталь разбирают. false - сначала блок нужно освободить или погасить; иначе его запись удалена
    bool Remove(uint grid, uint part, const BuildPartDefinition@ definition)
    {
        const int index = Find(grid, part);
        if (index < 0)
            return true;

        BlockRecord@ record = m_records[uint(index)];
        if (definition.furnace !is null)
            record.Advance(definition.furnace, GameClock::Instance().GetTime());
        if (!record.content.IsEmpty() || record.furnace.isLit)
            return false;

        m_records.erase(uint(index));
        return true;
    }

    /// Деталь обрушилась: содержимое высыпается на её месте
    void Spill(uint grid, uint part, const FVector3&in position, BuildDrops&inout drops)
    {
        const int index = Find(grid, part);
        if (index < 0)
            return;

        for (uint i = 0; i < m_records[uint(index)].content.slots.size(); ++i) {
            const ItemStack stack = m_records[uint(index)].GetStack(i);
            if (stack.IsEmpty())
                continue;
            drops.items.pushBack(stack.item);
            drops.counts.pushBack(stack.count);
            drops.data.pushBack(stack.data);
            drops.positions.pushBack(position);
        }
        m_records.erase(uint(index));
    }

    /// Содержимое поленниц сохнет (Drying.as), seconds - игровое время с прошлого раза, fires - горящие блоки
    void Dry(NetworkSession@ session, float seconds, BuildServer@ building, const Vector<FireSpot>&in fires)
    {
        for (uint i = 0; i < m_records.size(); ++i) {
            BlockRecord@ record = m_records[i];
            BuildPartDefinition@ definition = building.FindBlock(record.grid, record.part);
            if (definition is null || !definition.isDrying || record.content.IsEmpty())
                continue;

            const float speed = IsNearFire(record, building, fires) ? Drying::FURNACE_SPEED
                : (building.IsRoofed(record.grid, record.part) ? 1.0f : Drying::OPEN_SPEED);
            bool isChanged = false;
            for (uint j = 0; j < record.content.slots.size(); ++j) {
                if (!record.content.slots[j].IsEmpty())
                    isChanged = Drying::Dry(record.content.slots[j].item, record.content.slots[j].data, seconds * speed) || isChanged;
            }
            if (isChanged)
                Send(session, record, definition, building);
        }
    }

    private bool IsNearFire(const BlockRecord@ record, BuildServer@ building, const Vector<FireSpot>&in fires) const
    {
        String body;
        FVector3 position;
        if (!building.GetPartBodyPosition(record.grid, record.part, body, position))
            return false;

        for (uint i = 0; i < fires.size(); ++i) {
            if (fires[i].body == body && (fires[i].position - position).Length() <= Drying::FURNACE_DISTANCE)
                return true;
        }
        return false;
    }

    /// ------------------------------------------ рассылка ------------------------------------------

    private void Send(NetworkSession@ session, BlockRecord@ record, const BuildPartDefinition@ definition, BuildServer@ building)
    {
        BlockUpdate update;
        update.record = record;

        SerializedValue data;
        if (!data.Store(update))
            return;

        if (definition.furnace !is null) {
            building.SendToGrid(session, record.grid, data);
            return;
        }

        for (uint i = m_viewers.size(); i > 0; --i) {
            if (m_viewedParts[i - 1] == record.part && m_viewedGrids[i - 1] == record.grid && !session.SendTo(m_viewers[i - 1], data))
                RemoveViewer(session, i - 1, building);
        }
    }

    void SendSnapshot(NetworkSession@ session, uint player, const String&in body, BuildServer@ building)
    {
        BlocksSnapshot snapshot;
        snapshot.body = body;
        const double now = GameClock::Instance().GetTime();
        for (uint i = 0; i < m_records.size(); ++i) {
            BuildPartDefinition@ definition = building.FindBlock(m_records[i].grid, m_records[i].part);
            if (definition is null || definition.furnace is null || !(building.GetBody(m_records[i].grid) == body))
                continue;
            m_records[i].Advance(definition.furnace, now);
            snapshot.records.pushBack(m_records[i]);
        }

        Session::SendTo(session, player, snapshot);
    }

    /// ------------------------------------------ открытые блоки ------------------------------------------

    private int FindViewer(uint player) const
    {
        for (uint i = 0; i < m_viewers.size(); ++i) {
            if (m_viewers[i] == player)
                return int(i);
        }
        return -1;
    }

    private void Open(NetworkSession@ session, uint player, BlockOpenRequest@ request, BuildServer@ building)
    {
        BuildPartDefinition@ definition;
        BlockRecord@ record = Get(request.grid, request.part, building, definition);
        if (record is null)
            return;
        if (definition.furnace !is null)
            record.Advance(definition.furnace, GameClock::Instance().GetTime());

        m_viewers.pushBack(player);
        m_viewedGrids.pushBack(request.grid);
        m_viewedParts.pushBack(request.part);
        if (definition.hasLid)
            building.SetOpen(session, request.grid, request.part, true);
        Send(session, record, definition, building);
    }

    private void Close(NetworkSession@ session, uint player, BuildServer@ building)
    {
        const int index = FindViewer(player);
        if (index >= 0)
            RemoveViewer(session, uint(index), building);
    }

    /// Крышка закрывается, когда отошёл последний
    private void RemoveViewer(NetworkSession@ session, uint index, BuildServer@ building)
    {
        const uint grid = m_viewedGrids[index];
        const uint part = m_viewedParts[index];
        m_viewers.erase(index);
        m_viewedGrids.erase(index);
        m_viewedParts.erase(index);

        for (uint i = 0; i < m_viewers.size(); ++i) {
            if (m_viewedParts[i] == part && m_viewedGrids[i] == grid)
                return;
        }

        BuildPartDefinition@ definition = building.FindBlock(grid, part);
        if (definition !is null && definition.hasLid)
            building.SetOpen(session, grid, part, false);
    }

    private void Move(NetworkSession@ session, PlayersServer@ players, uint player, BlockMoveCommand@ command, ItemsServer@ items, BuildServer@ building)
    {
        const int index = FindViewer(player);
        BuildPartDefinition@ definition;
        BlockRecord@ record;
        if (index >= 0)
            @record = Get(m_viewedGrids[uint(index)], m_viewedParts[uint(index)], building, definition);
        if (record is null)
            return;
        if (definition.furnace !is null)
            record.Advance(definition.furnace, GameClock::Instance().GetTime());

        /// и при отказе: игрок уже переложил у себя
        items.Transfer(session, players, player, record, definition, command.from, command.to, command.count);
        Send(session, record, definition, building);
    }

    /// ------------------------------------------ печь ------------------------------------------

    private void AddFuel(NetworkSession@ session, PlayersServer@ players, uint player, FurnaceFuelRequest@ request, ItemsServer@ items, BuildServer@ building)
    {
        BuildPartDefinition@ definition;
        BlockRecord@ record = GetFurnace(request.grid, request.part, building, definition);
        if (record is null)
            return;

        ItemDefinition@ fuel = items.GetSlotDefinition(players, player, request.slot);
        uint count = record.GetFuelRoom(definition.furnace, fuel);
        if (count == 0)
            return;
        if (request.count > 0)
            count = Items::Min(count, request.count);

        const float moisture = items.GetSlotMoisture(players, player, request.slot);
        count = items.TakeSlot(session, players, player, request.slot, count);
        if (count == 0)
            return;
        record.AddFuel(definition.furnace, fuel, count, moisture);
        Send(session, record, definition, building);
    }

    private void Light(NetworkSession@ session, PlayersServer@ players, uint player, FurnaceLightRequest@ request, ItemsServer@ items, BuildServer@ building)
    {
        BuildPartDefinition@ definition;
        BlockRecord@ record = GetFurnace(request.grid, request.part, building, definition);
        if (record is null || record.furnace.isLit)
            return;

        if (record.furnace.fuel <= 0.0f) {
            building.Notify(session, player, "notice.no_fuel");
            return;
        }

        if (record.furnace.fuelHeat < Furnaces::MIN_LIGHT_HEAT) {
            building.Notify(session, player, "notice.wet_fuel");
            return;
        }

        const bool hasIgniter = request.hasIgniter && items.HasIgniter(players, player);
        if (!hasIgniter && (!items.HasItem(players, player, definition.furnace.striker)
            || !items.TakeItem(session, players, player, definition.furnace.tinder))) {
            building.Notify(session, player, "notice.no_tinder");
            return;
        }

        record.furnace.isLit = true;
        Send(session, record, definition, building);
    }
}
