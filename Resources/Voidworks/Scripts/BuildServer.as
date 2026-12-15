/// Постройки на сервере: решает, встанет ли деталь (место, опора, материалы в инвентаре строителя), и что обрушится.
/// Сообщения разбирает NetworkConsole и передает сюда (BuildMessages.as).

class BuildServer
{
    private Vector<BuildGrid@> m_grids;
    private uint m_nextGridId = 1;
    private BlocksServer m_blocks;

    /// Подписки: игрок m_subscribers[i] получает постройки тела m_subscribedBodies[i]
    private Vector<uint> m_subscribers;
    private Vector<String> m_subscribedBodies;

    bool IsEmpty() const
    {
        return m_grids.size() == 0 && m_subscribers.size() == 0;
    }

    void Clear()
    {
        for (uint i = 0; i < m_grids.size(); ++i)
            m_grids[i].Clear();
        m_grids.clear();
        m_subscribers.clear();
        m_subscribedBodies.clear();
        m_nextGridId = 1;
        m_blocks.Clear();
    }

    void Store(WorldSaveData&inout data) const
    {
        data.grids.clear();
        for (uint i = 0; i < m_grids.size(); ++i)
            data.grids.pushBack(m_grids[i].record);
        data.nextGridId = m_nextGridId;
        m_blocks.Store(data);
    }

    void Restore(const WorldSaveData&in data)
    {
        Clear();
        for (uint i = 0; i < data.grids.size(); ++i) {
            BuildGrid@ grid = BuildGrid();
            grid.SetRecord(data.grids[i]);
            CloseLids(grid);
            if (!grid.IsEmpty())
                m_grids.pushBack(grid);
        }
        m_nextGridId = data.nextGridId;
        m_blocks.Restore(data, this);
    }

    /// Крышку держит открытой игрок, а после загрузки её никто не держит
    private void CloseLids(BuildGrid@ grid)
    {
        for (uint i = 0; i < grid.shapes.size(); ++i) {
            if (!grid.shapes[i].definition.hasLid || !grid.record.parts[i].isOpen)
                continue;

            BuildPart part = grid.record.parts[i];
            part.isOpen = false;
            grid.Change(part);
        }
    }

    /// false - сообщение не о строительстве
    bool Handle(NetworkSession@ session, PlayersServer@ players, uint player, NetworkMessage@ message, ItemsServer@ items)
    {
        BuildGridsRequest@ request = cast<BuildGridsRequest>(message);
        if (request !is null) {
            Subscribe(session, player, request.body);
            return true;
        }

        BuildPlaceCommand@ place = cast<BuildPlaceCommand>(message);
        if (place !is null) {
            Place(session, players, player, place, items);
            return true;
        }

        BuildWorkCommand@ work = cast<BuildWorkCommand>(message);
        if (work !is null) {
            if (work.isDismantling)
                Dismantle(session, players, player, work, items);
            else
                Install(session, players, player, work, items);
            return true;
        }

        BuildOpenCommand@ open = cast<BuildOpenCommand>(message);
        if (open !is null) {
            Open(session, open);
            return true;
        }

        BuildGroundReport@ ground = cast<BuildGroundReport>(message);
        if (ground !is null) {
            UpdateGround(session, player, ground);
            return true;
        }

        BuildDropsCommand@ dropsCommand = cast<BuildDropsCommand>(message);
        if (dropsCommand !is null) {
            const BuildDrops drops = dropsCommand.drops;
            for (uint i = 0; i < drops.items.size() && i < drops.counts.size() && i < drops.positions.size() && i < drops.ups.size(); ++i)
                items.SpawnItem(session, drops.body, drops.items[i], drops.counts[i], drops.positions[i], drops.ups[i],
                    i < drops.data.size() ? drops.data[i] : Items::NO_DATA);
            return true;
        }

        return m_blocks.Handle(session, players, player, message, items, this);
    }

    private BuildGrid@ FindGrid(uint id) const
    {
        for (uint i = 0; i < m_grids.size(); ++i) {
            if (m_grids[i].record.id == id)
                return m_grids[i];
        }
        return null;
    }

    /// ------------------------------------------ для работающих блоков ------------------------------------------

    /// Описание готовой детали, если она работающий блок; иначе null
    BuildPartDefinition@ FindBlock(uint gridId, uint partId) const
    {
        BuildGrid@ grid = FindGrid(gridId);
        const int index = grid is null ? -1 : grid.FindPart(partId);
        if (index < 0)
            return null;

        BuildPartDefinition@ definition = grid.shapes[uint(index)].definition;
        return definition.IsBlock() && grid.record.parts[uint(index)].installed >= definition.total ? definition : null;
    }

    void Dry(NetworkSession@ session, float seconds)
    {
        m_blocks.Dry(session, seconds, this);
    }

    /// Над центром детали есть достроенная деталь, которая закрывает помещения
    bool IsRoofed(uint gridId, uint partId) const
    {
        BuildGrid@ grid = FindGrid(gridId);
        const int index = grid is null ? -1 : grid.FindPart(partId);
        if (index < 0)
            return false;

        const BuildPart part = grid.record.parts[uint(index)];
        for (uint i = 0; i < grid.shapes.size(); ++i) {
            const BuildShape@ shape = grid.shapes[i];
            if (shape.definition.heatLoss > 0.0f && shape.minY >= grid.shapes[uint(index)].maxY && shape.minX <= part.x && shape.maxX >= part.x
                && shape.minZ <= part.z && shape.maxZ >= part.z && shape.maxX > shape.minX && shape.maxZ > shape.minZ
                && grid.record.parts[i].installed >= shape.definition.total)
                return true;
        }
        return false;
    }

    /// Между центрами деталей одной постройки по наибольшей из осей, единицы сетки
    int GetDistance(uint gridId, uint partId, uint otherId) const
    {
        BuildGrid@ grid = FindGrid(gridId);
        const int index = grid is null ? -1 : grid.FindPart(partId);
        const int other = grid is null ? -1 : grid.FindPart(otherId);
        if (index < 0 || other < 0)
            return 0x7fffffff;

        const BuildPart a = grid.record.parts[uint(index)];
        const BuildPart b = grid.record.parts[uint(other)];
        const int x = BuildMath::Abs(a.x - b.x);
        const int y = BuildMath::Abs(a.y - b.y);
        const int z = BuildMath::Abs(a.z - b.z);
        return x > y ? (x > z ? x : z) : (y > z ? y : z);
    }

    String GetBody(uint gridId) const
    {
        BuildGrid@ grid = FindGrid(gridId);
        return grid is null ? "" : grid.record.body;
    }

    /// Всем, кто видит постройку
    void SendToGrid(NetworkSession@ session, uint gridId, const SerializedValue&in data)
    {
        SendToBody(session, GetBody(gridId), data);
    }

    void SetOpen(NetworkSession@ session, uint gridId, uint partId, bool isOpen)
    {
        BuildGrid@ grid = FindGrid(gridId);
        const int index = grid is null ? -1 : grid.FindPart(partId);
        if (index < 0 || grid.record.parts[uint(index)].isOpen == isOpen)
            return;

        BuildPart part = grid.record.parts[uint(index)];
        part.isOpen = isOpen;
        grid.Change(part);
        SendPart(session, grid, part);
    }

    void Notify(NetworkSession@ session, uint player, const String&in textId)
    {
        WorldNotice notice;
        notice.textId = textId;

        SerializedValue data;
        if (data.Store(notice))
            session.SendTo(player, data);
    }

    /// ------------------------------------------ детали ------------------------------------------

    private void Place(NetworkSession@ session, PlayersServer@ players, uint player, BuildPlaceCommand@ command, ItemsServer@ items)
    {
        BuildPartDefinition@ definition = BuildParts::Find(command.part.type);
        if (definition is null || command.part.rotation < 0 || command.part.rotation >= BuildMath::ROTATIONS)
            return;

        BuildPart part = command.part;
        part.installed = command.isFree ? definition.total : 1;
        part.isOpen = false;
        part.builtTime = GameClock::Instance().GetTime();

        BuildGrid@ grid;
        if (command.grid != 0) {
            /// постройка успела исчезнуть или другой игрок занял место
            @grid = FindGrid(command.grid);
            if (grid is null)
                return;

            BuildShape@ shape = BuildShape();
            shape.Set(definition, part);
            float support = 0.0f;
            if (!grid.CheckPlace(shape, support) || (!part.isGrounded && support <= 0.0f))
                return;
        }
        else if (!part.isGrounded || command.body.empty())
            return;

        if (!command.isFree && !items.TakeItem(session, players, player, definition.GetNextItem(0)))
            return;

        if (grid is null) {
            @grid = BuildGrid();
            grid.record.id = m_nextGridId++;
            grid.record.body = command.body;
            grid.record.position = command.position;
            grid.record.rotation = command.rotation;
            m_grids.pushBack(grid);
        }

        part.id = grid.record.nextPartId++;
        grid.Add(part);
        SendPart(session, grid, part);
    }

    private void Install(NetworkSession@ session, PlayersServer@ players, uint player, BuildWorkCommand@ command, ItemsServer@ items)
    {
        BuildGrid@ grid = FindGrid(command.grid);
        const int index = grid is null ? -1 : grid.FindPart(command.part);
        if (index < 0)
            return;

        BuildPart part = grid.record.parts[uint(index)];
        BuildPartDefinition@ definition = grid.shapes[uint(index)].definition;
        if (part.installed >= definition.total || !items.TakeItem(session, players, player, definition.GetNextItem(part.installed)))
            return;

        ++part.installed;
        grid.Change(part);
        SendPart(session, grid, part);
    }

    private void Dismantle(NetworkSession@ session, PlayersServer@ players, uint player, BuildWorkCommand@ command, ItemsServer@ items)
    {
        BuildGrid@ grid = FindGrid(command.grid);
        const int index = grid is null ? -1 : grid.FindPart(command.part);
        if (index < 0)
            return;

        BuildPart part = grid.record.parts[uint(index)];
        BuildPartDefinition@ definition = grid.shapes[uint(index)].definition;
        if (definition.IsBlock() && part.installed >= definition.total && !m_blocks.Remove(command.grid, command.part, definition)) {
            Notify(session, player, definition.furnace !is null ? "notice.furnace_in_use" : "notice.storage_not_empty");
            return;
        }

        const String item = definition.GetNextItem(part.installed - 1);
        if (!items.GiveItem(session, players, player, item, Drying::GetBuiltData(item, GameClock::Instance().GetTime() - part.builtTime))) {
            Notify(session, player, "notice.no_room");
            return;
        }

        --part.installed;
        part.isOpen = false;
        if (part.installed > 0) {
            grid.Change(part);
            SendPart(session, grid, part);
        }
        else {
            Vector<uint> removed;
            removed.pushBack(part.id);
            grid.Remove(uint(index));
            SendRemoved(session, grid, removed);
        }
        Collapse(session, player, grid);
    }

    private void Open(NetworkSession@ session, BuildOpenCommand@ command)
    {
        BuildGrid@ grid = FindGrid(command.grid);
        const int index = grid is null ? -1 : grid.FindPart(command.part);
        if (index >= 0 && grid.shapes[uint(index)].definition.IsDoor())
            SetOpen(session, command.grid, command.part, command.isOpen);
    }

    /// ------------------------------------------ опора ------------------------------------------

    private void UpdateGround(NetworkSession@ session, uint player, BuildGroundReport@ report)
    {
        BuildGrid@ grid = FindGrid(report.grid);
        if (grid is null)
            return;

        SetGrounded(session, grid, report.grounded, true);
        SetGrounded(session, grid, report.hanging, false);
        Collapse(session, player, grid);
    }

    private void SetGrounded(NetworkSession@ session, BuildGrid@ grid, const Vector<uint>&in parts, bool isGrounded)
    {
        for (uint i = 0; i < parts.size(); ++i) {
            const int index = grid.FindPart(parts[i]);
            if (index < 0 || grid.record.parts[uint(index)].isGrounded == isGrounded)
                continue;

            grid.SetGrounded(uint(index), isGrounded);
            SendPart(session, grid, grid.record.parts[uint(index)]);
        }
    }

    /// Детали без опоры рушатся; половина вложенного в каждую пропадает. Куда лягут остатки, решит игрок player
    private void Collapse(NetworkSession@ session, uint player, BuildGrid@ grid)
    {
        Vector<uint> falling;
        grid.FindFalling(falling);
        if (falling.size() == 0) {
            RemoveEmpty(grid);
            return;
        }

        BuildCollapse collapse;
        collapse.drops.body = grid.record.body;
        Vector<uint> removed;

        for (uint i = 0; i < falling.size(); ++i) {
            const BuildPart part = grid.record.parts[falling[i]];
            removed.pushBack(part.id);

            BuildPartDefinition@ definition = grid.shapes[falling[i]].definition;
            uint left = part.installed;
            for (uint j = 0; j < definition.materials.size() && left > 0; ++j) {
                const uint count = Items::Min(left, definition.materials[j].count);
                left -= count;
                if (count / 2 == 0)
                    continue;

                collapse.drops.items.pushBack(definition.materials[j].item);
                collapse.drops.counts.pushBack(count / 2);
                collapse.drops.data.pushBack(Drying::GetBuiltData(definition.materials[j].item, GameClock::Instance().GetTime() - part.builtTime));
                collapse.drops.positions.pushBack(grid.GetBodyPosition(grid.shapes[falling[i]]));
            }
            m_blocks.Spill(grid.record.id, part.id, grid.GetBodyPosition(grid.shapes[falling[i]]), collapse.drops);
        }

        grid.RemoveParts(removed);
        SendRemoved(session, grid, removed);
        RemoveEmpty(grid);

        SerializedValue data;
        if (data.Store(collapse))
            session.SendTo(player, data);
    }

    private void RemoveEmpty(BuildGrid@ grid)
    {
        if (!grid.IsEmpty())
            return;

        for (uint i = 0; i < m_grids.size(); ++i) {
            if (m_grids[i] is grid) {
                m_grids.erase(i);
                return;
            }
        }
    }

    /// ------------------------------------------ рассылка ------------------------------------------

    private void SendPart(NetworkSession@ session, const BuildGrid@ grid, const BuildPart&in part)
    {
        BuildPartUpdate update;
        update.grid = grid.record.id;
        update.body = grid.record.body;
        update.position = grid.record.position;
        update.rotation = grid.record.rotation;
        update.part = part;

        SerializedValue data;
        if (data.Store(update))
            SendToBody(session, grid.record.body, data);
    }

    private void SendRemoved(NetworkSession@ session, const BuildGrid@ grid, const Vector<uint>&in parts)
    {
        BuildPartsRemoved removed;
        removed.grid = grid.record.id;
        removed.body = grid.record.body;
        removed.parts = parts;

        SerializedValue data;
        if (data.Store(removed))
            SendToBody(session, grid.record.body, data);
    }

    /// Игрок, которому отправить не удалось, отключился - его подписка больше не нужна
    private void SendToBody(NetworkSession@ session, const String&in body, const SerializedValue&in data)
    {
        for (uint i = 0; i < m_subscribers.size(); ) {
            if (!(m_subscribedBodies[i] == body) || session.SendTo(m_subscribers[i], data)) {
                ++i;
                continue;
            }

            m_subscribers.erase(i);
            m_subscribedBodies.erase(i);
        }
    }

    /// Подписка заменяет прежнюю; изменения до нее приходят набором - его отправка и есть начало подписки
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

        BuildGridsSnapshot snapshot;
        snapshot.body = body;
        for (uint i = 0; i < m_grids.size(); ++i) {
            if (m_grids[i].record.body == body)
                snapshot.grids.pushBack(m_grids[i].record);
        }

        SerializedValue data;
        if (data.Store(snapshot))
            session.SendTo(player, data);
        m_blocks.SendSnapshot(session, player, body, this);
    }
}
