/// Работающие блоки у игрока (Blocks.as): копии состояний, открытый блок, свет и тепло печей. Принадлежит StructuresView.
/// Перекладывание игрок применяет сразу, как и в своём инвентаре, остальное - только после ответа сервера.
/// Окно открытого блока - BlockHud.as, ячейки - InventoryHud.as.
/// Консоль, для ближайшего блока (block <деталь> ... - ближайшего такого): block - состояние; block open, close; block move <откуда> <куда> [число] - номера ячеек,
/// у блока с 1000 (Blocks::FIRST_SLOT), 3000 - куда поместится; block fuel <предмет> [число]; block light; block draft <номер>.

namespace Blocks
{
    /// Выставляет StructuresView каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    BlocksView@ local;

    bool IsOpen()
    {
        return local !is null && local.IsOpen();
    }

    /// Сколько градусов добавляют печи в точке мира
    float GetHeatAt(const FVector3&in position)
    {
        return local !is null ? local.GetHeatAt(position) : 0.0f;
    }
}

class BlockView
{
    BlockRecord record;
    BuildPartDefinition@ definition;
    /// огонь печи: есть, пока она горит
    GameObject@ fire;
    FireLight@ light;
    Vector<ParticleSystem@> particles;
}

class BlocksView : IConsoleCommandHandler
{
    /// дальше от открытого блока он закрывается, м
    float openDistance = 4.5f;
    float floodInterval = 0.5f;
    /// температура топки, при которой пламя в полную силу
    float brightTemperature = 700.0f;

    private StructuresView@ m_structures;
    private Vector<BlockView@> m_views;
    private bool m_isOpen = false;
    private uint m_openGrid = 0;
    private uint m_openPart = 0;
    /// содержимое открытого блока пришло
    private bool m_isLoaded = false;
    private float m_openTime = 0.0f;
    /// открытое хранилище, стоящее на земле (Vessels.as), и его содержимое; null - открыта деталь постройки
    private BuildPartDefinition@ m_storage;
    private BlockRecord m_storageRecord;
    /// растёт при каждом изменении содержимого: окно перерисовывает ячейки только после него
    private uint m_revision = 0;
    private float m_floodTimer = 0.0f;

    void Init(StructuresView@ structures)
    {
        @m_structures = structures;
        @Blocks::local = this;
        ConsoleCommands::Register("block", "block [part] [open|close|move <from> <to> [count]|fuel <item> [count]|light|draft <number>]",
            "state of the nearest chest or furnace and actions with it", this);
    }

    void Shutdown()
    {
        /// огонь исчезает вместе с постройкой: при закрытии сцены его объект уже уничтожен
        Close();
        m_views.clear();
        ConsoleCommands::Unregister(this);
        @m_structures = null;
        if (Blocks::local is this)
            @Blocks::local = null;
    }

    /// ------------------------------------------ состояния ------------------------------------------

    bool Handle(NetworkMessage@ message)
    {
        BlockUpdate@ update = cast<BlockUpdate>(message);
        if (update !is null) {
            Apply(update.record);
            return true;
        }

        BlocksSnapshot@ snapshot = cast<BlocksSnapshot>(message);
        if (snapshot !is null) {
            if (snapshot.body == m_structures.GetBody()) {
                for (uint i = 0; i < snapshot.records.size(); ++i)
                    Apply(snapshot.records[i]);
            }
            return true;
        }
        return false;
    }

    private void Apply(const BlockRecord&in record)
    {
        BuildPartDefinition@ definition = FindDefinition(record.grid, record.part);
        if (definition is null)
            return;

        BlockView@ view = Find(record.grid, record.part);
        if (view is null) {
            @view = BlockView();
            m_views.pushBack(view);
        }
        view.record = record;
        @view.definition = definition;
        ++m_revision;
        m_isLoaded = m_isLoaded || (m_isOpen && record.grid == m_openGrid && record.part == m_openPart);
    }

    private BlockView@ Find(uint grid, uint part) const
    {
        for (uint i = 0; i < m_views.size(); ++i) {
            if (m_views[i].record.part == part && m_views[i].record.grid == grid)
                return m_views[i];
        }
        return null;
    }

    /// Описание готовой детали, если она работающий блок
    private BuildPartDefinition@ FindDefinition(uint gridId, uint partId) const
    {
        Structure@ structure = m_structures.Find(gridId);
        const int index = structure is null ? -1 : structure.grid.FindPart(partId);
        if (index < 0)
            return null;

        BuildPartDefinition@ definition = structure.grid.shapes[uint(index)].definition;
        return definition.IsBlock() && structure.grid.record.parts[uint(index)].installed >= definition.total ? definition : null;
    }

    /// Деталь разобрана, недостроена или обрушилась
    void Remove(uint grid, uint part)
    {
        for (uint i = 0; i < m_views.size(); ++i) {
            if (m_views[i].record.part != part || m_views[i].record.grid != grid)
                continue;
            DestroyFire(m_views[i]);
            m_views.erase(i);
            break;
        }
        if (m_isOpen && m_openGrid == grid && m_openPart == part)
            Close();
    }

    /// Постройка исчезает вместе с объектами огня
    void RemoveGrid(uint grid)
    {
        for (uint i = m_views.size(); i > 0; --i) {
            if (m_views[i - 1].record.grid == grid)
                Remove(grid, m_views[i - 1].record.part);
        }
        if (m_isOpen && m_openGrid == grid)
            Close();
    }

    /// null - печь не топили: она холодная и пустая
    const BlockRecord@ GetRecord(uint grid, uint part) const
    {
        BlockView@ view = Find(grid, part);
        if (view is null)
            return null;
        return view.record;
    }

    float GetHeatAt(const FVector3&in position) const
    {
        float heat = 0.0f;
        for (uint i = 0; i < m_views.size(); ++i) {
            if (m_views[i].definition.furnace is null)
                continue;

            FVector3 center;
            if (!m_structures.GetPartPosition(m_views[i].record.grid, m_views[i].record.part, center))
                continue;

            const float received = m_views[i].record.GetHeatAt(m_views[i].definition.furnace, (center - position).Length());
            if (received > 0.0f && !m_structures.HasWallBetween(position, center, m_views[i].record.grid, m_views[i].record.part))
                heat += received;
        }
        return heat;
    }

    /// Места горящих печей в мире
    void CollectFires(Vector<FVector3>& positions) const
    {
        for (uint i = 0; i < m_views.size(); ++i) {
            FVector3 center;
            if (m_views[i].record.furnace.isLit && m_structures.GetPartPosition(m_views[i].record.grid, m_views[i].record.part, center))
                positions.pushBack(center);
        }
    }

    /// Сколько жара дают печи помещения
    float GetRoomHeat(const Room@ room) const
    {
        float heat = 0.0f;
        for (uint i = 0; i < room.furnaces.size(); ++i) {
            const BlockView@ view = Find(room.grid, room.furnaces[i]);
            if (view !is null && view.definition.furnace !is null)
                heat += view.record.GetHeat(view.definition.furnace);
        }
        return heat;
    }

    /// ------------------------------------------ открытый блок ------------------------------------------

    bool IsOpen() const
    {
        return m_isOpen;
    }

    uint GetRevision() const
    {
        return m_revision;
    }

    /// null - ничего не открыто или содержимое ещё не пришло
    const BlockRecord@ GetOpenRecord() const
    {
        if (!m_isOpen || !m_isLoaded)
            return null;
        if (m_storage !is null)
            return m_storageRecord;
        return GetRecord(m_openGrid, m_openPart);
    }

    BuildPartDefinition@ GetOpenDefinition() const
    {
        if (!m_isOpen)
            return null;
        if (m_storage !is null)
            return m_storage;
        return FindDefinition(m_openGrid, m_openPart);
    }

    /// Хранилище, стоящее на земле (Vessels.as): его содержимое игрок уже знает
    private void OpenStorage(uint id)
    {
        Close();
        @m_storage = PlayerItems::local.GetStorage(id, m_storageRecord);
        if (m_storage is null)
            return;

        m_isOpen = true;
        m_isLoaded = true;
        m_openGrid = Blocks::WORLD_GRID;
        m_openPart = id;
        m_openTime = 0.0f;
        ++m_revision;
        PlayerItems::local.SetOpen(true);
    }

    /// Предмет id, стоящий на земле, изменился на сервере
    void OnStorageChanged(uint id)
    {
        if (!m_isOpen || m_storage is null || m_openPart != id)
            return;

        @m_storage = PlayerItems::local.GetStorage(id, m_storageRecord);
        if (m_storage is null)
            Close();
        ++m_revision;
    }

    /// Нажатие, открывшее блок, его же не закрывает
    bool CanClose() const
    {
        return m_isOpen && m_openTime > 0.1f;
    }

    void Open(uint grid, uint part)
    {
        if (grid == Blocks::WORLD_GRID) {
            if (PlayerItems::local !is null)
                OpenStorage(part);
            return;
        }

        const BuildPartDefinition@ definition = FindDefinition(grid, part);
        if (definition is null || PlayerItems::local is null)
            return;
        if (definition.hasLid)
            Sounds::Play("door", 0.4f);

        Close();
        m_isOpen = true;
        m_isLoaded = false;
        m_openGrid = grid;
        m_openPart = part;
        m_openTime = 0.0f;
        ++m_revision;
        SendOpen(true);
        PlayerItems::local.SetOpen(true);
    }

    void Close()
    {
        if (!m_isOpen)
            return;

        m_isOpen = false;
        m_isLoaded = false;
        ++m_revision;
        if (m_openGrid != Blocks::WORLD_GRID)
            SendOpen(false);
        @m_storage = null;
        if (PlayerItems::local !is null)
            PlayerItems::local.SetOpen(false);
    }

    private void SendOpen(bool isOpen)
    {
        BlockOpenRequest request;
        request.grid = m_openGrid;
        request.part = m_openPart;
        request.isOpen = isOpen;
        Send(request);
    }

    private void Send(NetworkMessage@ message)
    {
        if (Session::IsInGame())
            Session::Send(message);
    }

    void Move(uint from, uint to, uint count)
    {
        if (m_isOpen && m_storage !is null) {
            if (!PlayerItems::local.Transfer(m_storageRecord, m_storage, from, to, count))
                return;

            ++m_revision;
            StandingStorageCommand command;
            command.id = m_openPart;
            command.from = from;
            command.to = to;
            command.count = count;
            Send(command);
            return;
        }

        BlockView@ view = m_isLoaded ? Find(m_openGrid, m_openPart) : null;
        if (view is null || PlayerItems::local is null || !PlayerItems::local.Transfer(view.record, view.definition, from, to, count))
            return;

        ++m_revision;
        BlockMoveCommand command;
        command.from = from;
        command.to = to;
        command.count = count;
        Send(command);
    }

    /// ------------------------------------------ печь ------------------------------------------

    void RequestFuel(uint grid, uint part, uint slot, uint count)
    {
        Sounds::PlayNext("step_wood", 0.6f);
        FurnaceFuelRequest request;
        request.grid = grid;
        request.part = part;
        request.slot = slot;
        request.count = count;
        Send(request);
    }

    void RequestBoil(uint grid, uint part, uint slot)
    {
        FurnaceBoilRequest request;
        request.grid = grid;
        request.part = part;
        request.slot = slot;
        Send(request);
    }

    /// Топливо из ячейки инвентаря в открытую печь
    void AddFuel(uint slot, uint count)
    {
        if (m_isOpen)
            RequestFuel(m_openGrid, m_openPart, slot, count);
    }

    void SetDraft(uint draft)
    {
        if (m_isOpen)
            RequestDraft(m_openGrid, m_openPart, draft);
    }

    void Light()
    {
        if (m_isOpen)
            RequestLight(m_openGrid, m_openPart);
    }

    private void RequestDraft(uint grid, uint part, uint draft)
    {
        FurnaceDraftCommand command;
        command.grid = grid;
        command.part = part;
        command.draft = draft;
        Send(command);
    }

    private void RequestLight(uint grid, uint part)
    {
        FurnaceLightRequest request;
        request.grid = grid;
        request.part = part;
        request.hasIgniter = PlayerItems::local !is null && PlayerItems::local.IsHeldIgniter();
        Send(request);
    }

    /// ------------------------------------------ кадр ------------------------------------------

    void Update(float dt, const FVector3&in player)
    {
        @Blocks::local = this;

        if (m_isOpen) {
            m_openTime += dt;
            FVector3 center;
            const bool isPresent = m_storage !is null ? PlayerItems::local.GetWorldItemPosition(m_openPart, center)
                : m_structures.GetPartPosition(m_openGrid, m_openPart, center);
            if (!PlayerItems::IsInventoryOpen() || !isPresent || (center - player).Length() > openDistance)
                Close();
        }

        const double now = GameClock::Instance().GetTime();
        m_floodTimer -= dt;
        const bool isFloodChecked = m_floodTimer <= 0.0f;
        if (isFloodChecked)
            m_floodTimer = floodInterval;

        for (uint i = 0; i < m_views.size(); ++i) {
            if (m_views[i].definition.furnace !is null)
                UpdateFurnace(m_views[i], now, isFloodChecked);
        }
    }

    private void UpdateFurnace(BlockView@ view, double now, bool isFloodChecked)
    {
        view.record.Advance(view.definition.furnace, now);
        if (!view.record.furnace.isLit) {
            DestroyFire(view);
            return;
        }

        if (isFloodChecked)
            CheckFlood(view);

        if (view.fire is null)
            CreateFire(view);
        if (view.fire is null)
            return;

        const float power = Math::Clamp(view.record.furnace.fire / brightTemperature, 0.25f, 1.2f);
        if (view.light !is null)
            view.light.power = power;
        for (uint i = 0; i < view.particles.size(); ++i)
            view.particles[i].SetEmissionScale(power);
    }

    private void CheckFlood(BlockView@ view)
    {
        WaterSystem@ water = LocalPlayer::local !is null ? LocalPlayer::local.GetWater() : null;
        FVector3 center;
        if (water is null || !m_structures.GetPartPosition(view.record.grid, view.record.part, center) || !water.IsUnderwater(center))
            return;

        FurnaceFloodReport report;
        report.grid = view.record.grid;
        report.part = view.record.part;
        Send(report);
    }

    private void CreateFire(BlockView@ view)
    {
        Structure@ structure = m_structures.Find(view.record.grid);
        const int index = structure is null ? -1 : structure.grid.FindPart(view.record.part);
        if (index < 0 || structure.object is null)
            return;

        @view.fire = Items::InstanceChild(m_structures.gameObject.GetScene(), view.definition.furnace.effect, structure.object, "Particles");
        if (view.fire is null)
            return;

        const BuildShape@ shape = structure.grid.shapes[uint(index)];
        view.fire.GetTransform().SetTranslation(shape.position + shape.orientation * view.definition.furnace.effectOffset);
        view.fire.GetTransform().SetQuaternion(shape.orientation);

        GameObject@ light = view.fire.GetOrCreateChild("Light");
        if (light !is null)
            light.GetComponent(@view.light);

        view.particles.clear();
        AddParticles(view, view.fire.GetOrCreateChild("Fire"));
        AddParticles(view, view.fire.GetOrCreateChild("Smoke"));
    }

    private void AddParticles(BlockView@ view, GameObject@ object)
    {
        ParticleSystem@ particles;
        if (object !is null && object.GetComponent(@particles))
            view.particles.pushBack(particles);
    }

    private void DestroyFire(BlockView@ view)
    {
        if (view.fire !is null)
            view.fire.Destroy();
        @view.fire = null;
        @view.light = null;
        view.particles.clear();
    }

    /// ------------------------------------------ консоль ------------------------------------------

    /// type пусто - любой. false - такого блока рядом нет
    private bool FindNearest(const String&in type, uint&out grid, uint&out part) const
    {
        const FVector3 player = m_structures.gameObject.GetTransform().GetGlobalTranslation();
        float nearest = 20.0f;
        for (uint i = 0; i < m_structures.GetCount(); ++i) {
            const BuildGridRecord@ record = m_structures.Get(i).grid.record;
            for (uint j = 0; j < record.parts.size(); ++j) {
                FVector3 center;
                if ((!type.empty() && !(record.parts[j].type == type)) || FindDefinition(record.id, record.parts[j].id) is null || !m_structures.GetPartPosition(record.id, record.parts[j].id, center))
                    continue;
                const float distance = (center - player).Length();
                if (distance >= nearest)
                    continue;
                nearest = distance;
                grid = record.id;
                part = record.parts[j].id;
            }
        }
        return nearest < 20.0f;
    }

    private String Describe(uint grid, uint part) const
    {
        const BuildPartDefinition@ definition = FindDefinition(grid, part);
        String text = definition.id + (m_isOpen && m_openGrid == grid && m_openPart == part ? ", open" : ", closed");

        const BlockRecord@ record = GetRecord(grid, part);
        if (record is null)
            return text + ", unused";

        if (definition.furnace !is null) {
            text += record.furnace.isLit ? ", lit" : ", out";
            text += ", fire " + int(record.furnace.fire + 0.5f) + ", walls " + int(record.furnace.walls + 0.5f) + ", fuel " + int(record.furnace.fuel + 0.5f)
                + ", draft " + record.furnace.draft;
        }

        text += ", items:";
        for (uint i = 0; i < record.content.slots.size(); ++i) {
            if (record.content.slots[i].IsEmpty())
                continue;

            text += " " + Contents::GetStackId(record.content.slots[i]) + " x" + record.content.slots[i].count;
            const float moisture = Drying::GetMoisture(record.content.slots[i].data);
            if (moisture > 0.0f)
                text += " wet " + ItemInfo::FormatPercent(moisture) + "%";
        }
        return text;
    }

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!(command == "block"))
            return false;

        Vector<String> words = arguments.SplitWords();
        String type;
        if (words.size() > 0 && BuildParts::Find(words[0]) !is null) {
            type = words[0];
            words.erase(0);
        }

        uint grid = 0;
        uint part = 0;
        if (!Session::IsInGame() || !FindNearest(type, grid, part)) {
            output = "no blocks nearby";
            return true;
        }

        const String action = words.size() > 0 ? words[0] : "";
        if (action == "open")
            Open(grid, part);
        else if (action == "close")
            Close();
        else if (action == "light")
            RequestLight(grid, part);
        else if (action == "draft" && words.size() > 1)
            RequestDraft(grid, part, uint(words[1].ToInt(0)));
        else if (action == "move" && words.size() > 2)
            Move(uint(words[1].ToInt(0)), uint(words[2].ToInt(0)), words.size() > 3 ? uint(words[3].ToInt(0)) : 0);
        else if (action == "fuel" && words.size() > 1) {
            const int slot = PlayerItems::local.FindSlot(words[1]);
            if (slot < 0) {
                output = "no '" + words[1] + "' in the inventory";
                return true;
            }
            RequestFuel(grid, part, uint(slot), words.size() > 2 ? uint(words[2].ToInt(0)) : 0);
        }
        output = Describe(grid, part);
        return true;
    }
}
