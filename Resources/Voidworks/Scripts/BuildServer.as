/// Постройки на сервере: решает, встанет ли деталь (место, опора, материалы в инвентаре строителя), и что обрушится.
/// Сообщения разбирает NetworkConsole и передает сюда (BuildMessages.as).

class BuildServer
{
    private Vector<BuildGrid@> m_grids;
    private uint m_nextGridId = 1;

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
    }

    void Store(WorldSaveData&inout data) const
    {
        data.grids.clear();
        for (uint i = 0; i < m_grids.size(); ++i)
            data.grids.pushBack(m_grids[i].record);
        data.nextGridId = m_nextGridId;
    }

    void Restore(const WorldSaveData&in data)
    {
        Clear();
        for (uint i = 0; i < data.grids.size(); ++i) {
            BuildGrid@ grid = BuildGrid();
            grid.SetRecord(data.grids[i]);
            if (!grid.IsEmpty())
                m_grids.pushBack(grid);
        }
        m_nextGridId = data.nextGridId;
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
            const BuildDrops drops = dropsCommand.drops;            for (uint i = 0; i < drops.items.size() && i < drops.counts.size() && i < drops.positions.size() && i < drops.ups.size(); ++i)
                items.SpawnItem(session, drops.body, drops.items[i], drops.counts[i], drops.positions[i], drops.ups[i]);
            return true;
        }

        return false;
    }

    private BuildGrid@ FindGrid(uint id) const
    {
        for (uint i = 0; i < m_grids.size(); ++i) {
            if (m_grids[i].record.id == id)
                return m_grids[i];
        }
        return null;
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
        if (!items.GiveItem(session, players, player, grid.shapes[uint(index)].definition.GetNextItem(part.installed - 1))) {
            WorldNotice notice;
            notice.text = "No room in the backpack";

            SerializedValue data;
            if (data.Store(notice))
                session.SendTo(player, data);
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
        if (index < 0 || !grid.shapes[uint(index)].definition.IsDoor() || grid.record.parts[uint(index)].isOpen == command.isOpen)
            return;

        BuildPart part = grid.record.parts[uint(index)];
        part.isOpen = command.isOpen;
        grid.Change(part);
        SendPart(session, grid, part);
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
                collapse.drops.positions.pushBack(grid.GetBodyPosition(grid.shapes[falling[i]]));
            }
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
    }
}
