/// Постройки на сервере: решает, встанет ли деталь (место, опора, материалы в инвентаре строителя), и что обрушится.
/// Сообщения разбирает NetworkConsole и передает сюда (BuildMessages.as).

/// Деталь, которую поставил игрок
class BuildPlacement
{
    uint player = 0;
    uint grid = 0;
    uint part = 0;
}

class BuildServer
{
    /// сколько своих последних деталей игрок может отменить
    uint undoDepth = 64;

    private Vector<BuildGrid@> m_grids;
    private uint m_nextGridId = 1;
    private BlocksServer m_blocks;
    /// в порядке установки; с миром не сохраняется
    private Vector<BuildPlacement> m_placements;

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
        m_placements.clear();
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
                Dismantle(session, players, player, work.grid, work.part, 1, items);
            else
                Install(session, players, player, work, items);
            return true;
        }

        BuildUndoCommand@ undo = cast<BuildUndoCommand>(message);
        if (undo !is null) {
            Undo(session, players, player, items);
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

    /// Сушка за игровое время from..to: у огня, в поленницах (Drying.as). Заодно убираются прогоревшие блоки
    void Dry(NetworkSession@ session, ItemsServer@ items, double from, double to)
    {
        RemoveBurnedAway(session);

        Vector<FireSpot> fires;
        m_blocks.CollectFires(this, fires);
        items.Dry(session, from, to, fires);
        m_blocks.Dry(session, float(to - from), this, fires);
    }

    /// Положение центра детали - как у WorldItem. false - детали нет
    bool GetPartBodyPosition(uint gridId, uint partId, String&out body, FVector3&out position) const
    {
        BuildGrid@ grid = FindGrid(gridId);
        const int index = grid is null ? -1 : grid.FindPart(partId);
        if (index < 0)
            return false;

        body = grid.record.body;
        position = grid.GetBodyPosition(grid.shapes[uint(index)]);
        return true;
    }

    /// Прогоревшие блоки с burnsAway исчезают без остатка
    void RemoveBurnedAway(NetworkSession@ session)
    {
        Vector<uint> grids;
        Vector<uint> parts;
        m_blocks.CollectBurnedAway(this, grids, parts);
        for (uint i = 0; i < grids.size(); ++i) {
            BuildGrid@ grid = FindGrid(grids[i]);
            const int index = grid is null ? -1 : grid.FindPart(parts[i]);
            if (index < 0)
                continue;

            m_blocks.Forget(grids[i], parts[i]);
            Vector<uint> removed;
            removed.pushBack(parts[i]);
            grid.Remove(uint(index));
            SendRemoved(session, grid, removed);
            RemoveEmpty(grid);
        }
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

        Session::SendTo(session, player, notice);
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
        if (part.installed >= definition.total)
            m_blocks.Start(session, grid.record.id, part.id, this);
        if (!command.isFree)
            RememberPlacement(player, grid.record.id, part.id);
    }

    /// Деталь стоянки (Sites.as) на точке земли position с нормалью up, повёрнутая на yaw градусов: новая постройка,
    /// готовая и без топлива
    void PlaceSitePart(NetworkSession@ session, const String&in body, const String&in partId, const FVector3&in position,
        const FVector3&in up, float yaw)
    {
        BuildPartDefinition@ definition = BuildParts::Find(partId);
        if (definition is null)
            return;

        BuildPart part;
        part.type = definition.id;
        part.installed = definition.total;
        part.isGrounded = true;
        part.builtTime = GameClock::Instance().GetTime();
        const IVector3 extents = definition.GetExtents(0);
        part.x = (extents.x / 2) % definition.step;
        part.y = (extents.y / 2) % definition.step;
        part.z = (extents.z / 2) % definition.step;

        BuildGrid@ grid = BuildGrid();
        grid.record.id = m_nextGridId++;
        grid.record.body = body;
        grid.record.rotation = Items::GetSurfaceRotation(up, yaw);
        const FVector3 bottom = FVector3(float(part.x), float(part.y - extents.y / 2), float(part.z)) * BuildMath::UNIT;
        grid.record.position = position - up.Normalized() * definition.sink - grid.record.rotation * bottom;
        m_grids.pushBack(grid);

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
        if (part.installed >= definition.total)
            m_blocks.Start(session, grid.record.id, part.id, this);
    }

    /// Снимает с детали до count штук материалов в инвентарь игрока. false - снять удалось не все: деталь чем-то занята или
    /// в инвентаре нет места
    private bool Dismantle(NetworkSession@ session, PlayersServer@ players, uint player, uint gridId, uint partId, uint count, ItemsServer@ items)
    {
        BuildGrid@ grid = FindGrid(gridId);
        const int index = grid is null ? -1 : grid.FindPart(partId);
        if (index < 0)
            return true;

        BuildPart part = grid.record.parts[uint(index)];
        BuildPartDefinition@ definition = grid.shapes[uint(index)].definition;
        if (definition.IsBlock() && part.installed >= definition.total && !m_blocks.Remove(gridId, partId, definition)) {
            Notify(session, player, definition.furnace !is null ? "notice.furnace_in_use" : "notice.storage_not_empty");
            return false;
        }

        uint taken = 0;
        while (taken < count && part.installed > 0) {
            const String item = definition.GetNextItem(part.installed - 1);
            if (!items.GiveItem(session, players, player, item, Drying::GetBuiltData(item, GameClock::Instance().GetTime() - part.builtTime))) {
                Notify(session, player, "notice.no_room");
                break;
            }
            --part.installed;
            ++taken;
        }
        if (taken == 0)
            return false;

        const bool isComplete = taken == count || part.installed == 0;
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
        return isComplete;
    }

    /// ------------------------------------------ отмена ------------------------------------------

    private void RememberPlacement(uint player, uint grid, uint part)
    {
        uint count = 0;
        int oldest = -1;
        for (uint i = 0; i < m_placements.size(); ++i) {
            if (m_placements[i].player != player)
                continue;
            ++count;
            if (oldest < 0)
                oldest = int(i);
        }
        if (count >= undoDepth)
            m_placements.erase(uint(oldest));

        BuildPlacement placement;
        placement.player = player;
        placement.grid = grid;
        placement.part = part;
        m_placements.pushBack(placement);
    }

    /// Детали, которых уже нет, пропускаются
    private void Undo(NetworkSession@ session, PlayersServer@ players, uint player, ItemsServer@ items)
    {
        for (uint i = m_placements.size(); i > 0; --i) {
            const BuildPlacement placement = m_placements[i - 1];
            if (placement.player != player)
                continue;

            BuildGrid@ grid = FindGrid(placement.grid);
            const bool isGone = grid is null || grid.FindPart(placement.part) < 0;
            if (isGone || Dismantle(session, players, player, placement.grid, placement.part, 0xffffffff, items))
                m_placements.erase(i - 1);
            if (!isGone)
                return;
        }
        Notify(session, player, "notice.nothing_to_undo");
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

        Session::SendTo(session, player, collapse);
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

        Session::SendTo(session, player, snapshot);
        m_blocks.SendSnapshot(session, player, body, this);
    }
}
