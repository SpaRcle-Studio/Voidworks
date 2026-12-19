/// Объекты поверхности опорного тела (деревья, кусты, камни) - слои TerrainScatter с флагом interactive.
/// Их находит TerrainScatter::FindInstances в координатах террейна. Пока область никто не менял, объекты у каждого
/// игрока из своей генерации; измененные области общие: их наборы хранит сервер (TerrainObjectsServer.as),
/// у игрока они заменяют генерацию через TerrainScatter::SetOverride.
/// Свое изменение игрок применяет сразу и отправляет серверу вместе с объектами области, как видит их он;
/// ответ сервера - набор области, который заменяет свой.
/// Игрок подписан на области опорного тела: при входе в игру и смене тела он просит все измененные области.
/// Вне игры изменения только свои и сбрасываются при входе и выходе.
/// Добыча (Harvest.as), только в игре: ЛКМ по стволу под прицелом, удар раз в hitInterval, пока кнопка зажата;
/// число ударов зависит от инструмента в руке (HarvestDefinition::GetHits), каждый удар им изнашивает его;
/// после последнего удара объект заменяется прототипом replacement (пнем), предметы выдает сервер, он же через regrowth
/// секунд возвращает объект на место. Объект под прицелом - флаг Automation "harvest.target".
/// Огневая проходка (Harvest.json: fireCrack): валун, который долго грел горящий блок (Blocks.as), раскаляется; R с водой
/// в посуде раскалывает его - он становится треснувшим прототипом, который берёт и слабый инструмент.
/// Консоль: objects [радиус [x y z]] - объекты вокруг игрока или точки террейна и контрольная сумма их id, не зависящая от порядка:
/// у процессов, видящих один набор, она совпадает; objects_hide [радиус] - убрать ближайший объект;
/// objects_harvest [радиус [id]] - сразу добыть ближайший добываемый объект, id - только такой (Harvest.json); objects_goto
/// [радиус [id]] - встать рядом с ним.

namespace TerrainObjectsNetwork
{
    /// Сторона области, м: у всех игроков одна, иначе их области не совпадут
    const float AREA_SIZE = 32.0f;

    /// id объекта, встающего на место добытого: отличается от id добытого и у всех одинаков
    const uint64 REPLACEMENT_ID_SALT = 0x9E3779B97F4A7C15;

    /// Выставляет TerrainObjects каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    TerrainObjects@ local;

    bool Handle(NetworkMessage@ message)
    {
        return local !is null && local.Handle(message);
    }

    /// ЛКМ занята добычей: копание (TerrainDigger) ее не берет
    bool IsHarvesting()
    {
        return local !is null && local.IsHarvesting();
    }

    String GetPrompt()
    {
        return local !is null ? local.GetPrompt() : "";
    }

    /// R с водой на раскалённый валун под прицелом. false - здесь это не сделать
    bool PourWater()
    {
        return local !is null && local.PourWater();
    }
}

class TerrainObjects : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<GameObject> solarSystem;
    EntityRef<GameObject> camera;

    /// дальность удара от камеры, м
    float reach = 3.5f;
    float hitInterval = 0.5f;
    /// сколько недобитых объектов игрок помнит
    uint maxDamaged = 16;
    /// на сколько части расколотого объекта раздвинуты от его центра и утоплены в землю: доли его масштаба, м
    float splitSpread = 0.75f;
    float splitEmbed = 0.2f;
    /// дальность, на которой трава вокруг мелких растений ниже (HarvestDefinition::clearing), м, и её высота у растения
    float clearingDistance = 18.0f;
    float clearingHeight = 0.45f;
    /// раз в столько секунд проверяется, какие объекты греет огонь (HarvestDefinition::firePrefix)
    float heatInterval = 0.5f;

    private CelestialSystem@ m_system;

    private bool m_isInGame = false;
    /// тело, на области которого подписан игрок; m_isSubscribed - запрос отправлен
    private String m_body;
    private CelestialBody@ m_bodyHandle;
    private bool m_isSubscribed = false;

    /// объект под прицелом и его описание в Harvest::definitions
    private bool m_hasTarget = false;
    private TerrainScatterInstance m_target;
    private int m_targetDefinition = -1;

    /// нативные объекты: локальные переменные создавались бы в куче каждый кадр
    private TerrainScatterInstance m_candidate;
    private Vector<TerrainScatterInstance> m_nearby;
    private Vector<TerrainScatterInstance> m_plants;
    private LayerMask m_anyLayers;

    /// описания (FindDefinition) прототипов, которые уже встретились на этом теле
    private TerrainScatter@ m_knownScatter;
    private Vector<int> m_knownPrototypes;
    private Vector<int> m_knownDefinitions;

    /// взгляд и набор объектов (TerrainScatter::GetInstancesRevision) последнего поиска цели: пока они те же,
    /// поиск не повторяется. Набор меняется и при добыче другими игроками - она приходит подменой области
    private FVector3 m_searchOrigin;
    private FVector3 m_searchDirection;
    private uint64 m_searchRevision = 0;
    private bool m_hasSearch = false;
    private bool m_isSearchFound = false;

    private uint m_hits = 0;
    private float m_hitTimer = 0.0f;
    /// недобитые объекты, от давних к последнему
    private Vector<uint64> m_damagedIds;
    private Vector<uint> m_damagedHits;
    /// ЛКМ нажата по объекту и еще не отпущена: после добычи копание не начинается, пока кнопку не отпустят
    private bool m_isHolding = false;
    /// m_hasTarget, о котором знает Automation (флаг "harvest.target")
    private bool m_isTargetReported = false;

    /// Объекты, которые грел огонь, и сколько секунд игрового времени: без огня остывают так же быстро. Только у себя:
    /// кто полил камень, тот и раскалывает его для всех
    private Vector<uint64> m_heatedIds;
    private Vector<float> m_heatedSeconds;
    private Vector<uint64> m_heatingIds;
    private Vector<FVector3> m_fires;
    private float m_heatTimer = 0.0f;
    private double m_heatTime = -1.0;

    void Awake()
    {
        GameObject@ systemObject = solarSystem.get();
        if (systemObject !is null)
            systemObject.GetComponent(@m_system);

        @TerrainObjectsNetwork::local = this;

        ConsoleCommands::Register("objects", "objects [radius [x y z]]", "terrain objects around the player or a terrain point and the checksum of their ids", this);
        ConsoleCommands::Register("objects_hide", "objects_hide [radius]", "remove the nearest terrain object", this);
        ConsoleCommands::Register("objects_harvest", "objects_harvest [radius [id]]", "harvest the nearest harvestable terrain object at once", this);
        ConsoleCommands::Register("objects_goto", "objects_goto [radius [id]]", "move to the nearest harvestable terrain object", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);

        if (TerrainObjectsNetwork::local is this)
            @TerrainObjectsNetwork::local = null;
    }

    void Update(float dt)
    {
        @TerrainObjectsNetwork::local = this;

        UpdateInGame();
        if (!m_isInGame) {
            ClearTarget();
            m_isHolding = false;
        }
        else {
            UpdateSubscription();
            UpdateHeat(dt);
            UpdateHarvest(dt);
        }

        if (m_hasTarget != m_isTargetReported) {
            m_isTargetReported = m_hasTarget;
            if (m_hasTarget)
                Automation::Instance().SetFlag("harvest.target");
            else
                Automation::Instance().ClearFlag("harvest.target");
        }
    }

    bool IsHarvesting() const
    {
        return m_hasTarget || m_isHolding;
    }

    String GetPrompt() const
    {
        if (!m_hasTarget || m_targetDefinition < 0)
            return "";

        const uint index = uint(m_targetDefinition);
        const HarvestDefinition@ definition = Harvest::definitions[index];
        const String object = "@" + definition.GetNameId();
        const float heat = GetHeat(m_target.id);
        if (!definition.firePrefix.empty() && heat >= definition.fireTime)
            return Localization::Get(CanPourWater() ? "hud.fire_crack_pour" : "hud.fire_crack_hot", "object", object);
        if (!definition.firePrefix.empty() && heat > 0.0f)
            return Localization::Get("hud.fire_crack_heating", "object", object, "percent", "" + int(heat * 100.0f / definition.fireTime));

        const ItemDefinition@ held = GetHeldDefinition();
        const uint total = definition.GetHits(held, GetHeldToolSpeed(), m_target.axisY.Length());
        if (total == 0 && definition.IsTool(held))
            return Localization::Get(definition.firePrefix.empty() ? "hud.harvest_too_big" : "hud.harvest_fire_crack", "object", object);
        if (total == 0)
            return Localization::Get("hud.harvest_tool", "object", object, "tool", Items::GetToolNameLink(definition.tool));

        if (m_hits == 0)
            return Localization::Get("hud.harvest", "object", object);

        return Localization::Get("hud.harvest_hits", "object", object, "hits", "" + m_hits, "total", "" + total);
    }

    /// ------------------------------------------ огневая проходка ------------------------------------------

    /// Секунды, которые объект грел огонь
    private float GetHeat(uint64 id) const
    {
        const int index = FindId(m_heatedIds, id);
        return index < 0 ? 0.0f : m_heatedSeconds[uint(index)];
    }

    private int FindId(const Vector<uint64>&in ids, uint64 id) const
    {
        for (uint i = 0; i < ids.size(); ++i) {
            if (ids[i] == id)
                return int(i);
        }
        return -1;
    }

    private void UpdateHeat(float dt)
    {
        m_heatTimer -= dt;
        if (m_heatTimer > 0.0f)
            return;
        m_heatTimer = heatInterval;

        const double now = GameClock::Instance().GetTime();
        const float passed = m_heatTime < 0.0 || now < m_heatTime ? 0.0f : float(now - m_heatTime);
        m_heatTime = now;

        Terrain@ terrain = GetTerrain();
        if (terrain is null || terrain.scatter is null)
            return;

        m_heatingIds.resize(0);
        m_fires.resize(0);
        if (Blocks::local !is null)
            Blocks::local.CollectFires(m_fires);
        for (uint i = 0; i < m_fires.size(); ++i)
            CollectHeated(terrain, terrain.ToTerrainSpace(m_fires[i]));

        for (uint i = m_heatedIds.size(); i > 0; --i) {
            if (FindId(m_heatingIds, m_heatedIds[i - 1]) >= 0)
                continue;
            m_heatedSeconds[i - 1] -= passed;
            if (m_heatedSeconds[i - 1] > 0.0f)
                continue;
            m_heatedIds.erase(i - 1);
            m_heatedSeconds.erase(i - 1);
        }

        for (uint i = 0; i < m_heatingIds.size(); ++i) {
            const int found = FindId(m_heatedIds, m_heatingIds[i]);
            if (found >= 0) {
                m_heatedSeconds[uint(found)] += passed;
                continue;
            }
            m_heatedIds.pushBack(m_heatingIds[i]);
            m_heatedSeconds.pushBack(passed);
        }
    }

    /// Объекты, которые раскаляются (HarvestDefinition::firePrefix), у огня в точке fire террейна
    private void CollectHeated(Terrain@ terrain, const FVector3&in fire)
    {
        const float searchSize = 6.0f;
        terrain.scatter.FindInstances(m_nearby, fire - FVector3(searchSize, searchSize, searchSize), fire + FVector3(searchSize, searchSize, searchSize));
        for (uint i = 0; i < m_nearby.size(); ++i) {
            const int index = FindDefinition(terrain.scatter, m_nearby[i]);
            if (index < 0 || Harvest::definitions[uint(index)].firePrefix.empty() || FindId(m_heatingIds, m_nearby[i].id) >= 0)
                continue;

            const HarvestDefinition@ definition = Harvest::definitions[uint(index)];
            const float scale = m_nearby[i].axisY.Length();
            if (scale <= 0.0f)
                continue;

            const FVector3 up = m_nearby[i].axisY * (1.0f / scale);
            const float along = Math::Clamp((fire - m_nearby[i].position).Dot(up), 0.0f, definition.trunkHeight * scale);
            const float distance = (fire - (m_nearby[i].position + up * along)).Length() - definition.trunkRadius * scale;
            if (distance <= definition.fireReach)
                m_heatingIds.pushBack(m_nearby[i].id);
        }
    }

    /// В выбранной ячейке посуда с водой
    private bool CanPourWater() const
    {
        return PlayerItems::local !is null && PlayerItems::local.GetSelectedDefinition() !is null
            && Vessels::IsWater(PlayerItems::local.GetSelectedData());
    }

    /// R: вода из выбранной посуды на раскалённый объект под прицелом - он трескается (прототип firePrefix + имя).
    /// false - здесь это не сделать
    bool PourWater()
    {
        Terrain@ terrain = GetTerrain();
        if (!m_hasTarget || m_targetDefinition < 0 || terrain is null || terrain.scatter is null || !CanPourWater())
            return false;

        const HarvestDefinition@ definition = Harvest::definitions[uint(m_targetDefinition)];
        if (definition.firePrefix.empty() || GetHeat(m_target.id) < definition.fireTime)
            return false;

        const int cracked = FindPrototype(terrain.scatter, m_target.layer,
            definition.firePrefix + terrain.scatter.GetPrototypeName(m_target.layer, m_target.prototype));
        if (cracked < 0)
            return false;

        VesselPourOutCommand command;
        command.slot = PlayerItems::local.GetSelected();
        Session::Send(command);

        Vector<TerrainScatterInstance> added;
        TerrainScatterInstance instance = terrain.scatter.ChangePrototype(m_target, cracked);
        instance.id = m_target.id ^ TerrainObjectsNetwork::REPLACEMENT_ID_SALT;
        added.pushBack(instance);

        Vector<FVector3> noPositions;
        Vector<FVector3> noUps;
        ChangeArea(terrain, m_target, added, "", "", noPositions, noUps);

        Sounds::Play("splash", 0.8f);
        Sounds::Play("break", 0.9f);
        SetDamage(m_target.id, 0);
        ClearTarget();
        return true;
    }

    /// Растёт при каждом изменении набора объектов вокруг
    uint64 GetInstancesRevision()
    {
        Terrain@ terrain = m_isInGame ? GetTerrain() : null;
        return terrain is null || terrain.scatter is null ? 0 : terrain.scatter.GetInstancesRevision();
    }

    /// Круги низкой травы вокруг мелких растений; player - относительно центра тела. Площадок в шейдере мало, поэтому
    /// растения - после построек и предметов
    void CollectFootprints(StructureFootprints@ footprints, const FVector3&in player)
    {
        Terrain@ terrain = m_isInGame ? GetTerrain() : null;
        if (terrain is null || terrain.scatter is null)
            return;

        const FVector3 toTerrain = terrain.ToTerrainSpace(m_system.GetReferenceCenter());
        const FVector3 extent = FVector3(clearingDistance, clearingDistance, clearingDistance);
        terrain.scatter.FindInstances(m_plants, toTerrain + player - extent, toTerrain + player + extent);

        for (uint i = 0; i < m_plants.size(); ++i) {
            const int index = FindDefinition(terrain.scatter, m_plants[i]);
            if (index < 0 || Harvest::definitions[uint(index)].clearing <= 0.0f)
                continue;

            const FVector3 position = m_plants[i].position - toTerrain;
            const float distance = (position - player).Length();
            const float radius = Harvest::definitions[uint(index)].clearing;
            if (distance < clearingDistance)
                footprints.Add(position, Items::GetSurfaceRotation(m_plants[i].axisY, 0.0f), radius, radius, distance + 1000.0f, clearingHeight);
        }
    }

    private void UpdateInGame()
    {
        const bool isInGame = Session::IsInGame();
        if (isInGame == m_isInGame)
            return;

        m_isInGame = isInGame;
        m_body = "";
        m_isSubscribed = false;
        /// номера объектов в разных мирах совпадают
        m_damagedIds.clear();
        m_damagedHits.clear();
        m_heatedIds.clear();
        m_heatedSeconds.clear();
        m_heatTime = -1.0;

        Terrain@ terrain = GetTerrain();
        if (terrain !is null && terrain.scatter !is null)
            terrain.scatter.ClearOverrides();
    }

    private void UpdateSubscription()
    {
        /// имя тела - новая строка при каждом запросе: подписка сверяется по самому телу
        CelestialBody@ bodyHandle = m_system is null ? null : m_system.referenceBody.get();
        if (m_isSubscribed && bodyHandle is m_bodyHandle)
            return;

        const String body = GetBodyName();
        if (body.empty())
            return;

        if (m_isSubscribed && body == m_body) {
            @m_bodyHandle = bodyHandle;
            return;
        }

        TerrainObjectsRequest request;
        request.body = body;

        if (!Session::Send(request))
            return;

        m_body = body;
        @m_bodyHandle = bodyHandle;
        m_isSubscribed = true;
    }

    bool Handle(NetworkMessage@ message)
    {
        TerrainObjectsSnapshot@ snapshot = cast<TerrainObjectsSnapshot>(message);
        if (snapshot !is null) {
            /// набор тела, с которого игрок уже улетел, не нужен
            Terrain@ terrain = snapshot.body == m_body ? GetTerrain() : null;
            if (terrain !is null && terrain.scatter !is null) {
                terrain.scatter.ClearOverrides();
                for (uint i = 0; i < snapshot.areas.size(); ++i)
                    ApplyArea(terrain, snapshot.areas[i]);
            }
            return true;
        }

        TerrainObjectsArea@ area = cast<TerrainObjectsArea>(message);
        if (area !is null) {
            Terrain@ terrain = area.body == m_body ? GetTerrain() : null;
            if (terrain !is null && terrain.scatter !is null)
                ApplyArea(terrain, area);
            return true;
        }

        return false;
    }

    /// ------------------------------------------ области ------------------------------------------

    private void ApplyArea(Terrain@ terrain, const TerrainObjectsArea&in area)
    {
        const FVector3 areaMin = GetAreaMin(area.x, area.y, area.z);
        terrain.scatter.SetOverride(areaMin, areaMin + GetAreaExtent(), area.instances);
    }

    private FVector3 GetAreaExtent()
    {
        const float size = TerrainObjectsNetwork::AREA_SIZE;
        return FVector3(size, size, size);
    }

    private FVector3 GetAreaMin(int x, int y, int z)
    {
        const float size = TerrainObjectsNetwork::AREA_SIZE;
        return FVector3(float(x) * size, float(y) * size, float(z) * size);
    }

    private int GetAreaIndex(float coordinate)
    {
        return int(Floor(coordinate / TerrainObjectsNetwork::AREA_SIZE));
    }

    private float Floor(float value)
    {
        const float truncated = float(int(value));
        return truncated > value ? truncated - 1.0f : truncated;
    }

    /// Меняет область объекта target у себя сразу (target убирается, added ставятся); в игре - отправляет изменение
    /// серверу. Объекты added должны лежать в той же области
    private void ChangeArea(Terrain@ terrain, const TerrainScatterInstance&in target, const Vector<TerrainScatterInstance>&in added,
        const String&in harvestLayer, const String&in harvestPrototype, const Vector<FVector3>&in dropPositions, const Vector<FVector3>&in dropUps)
    {
        const int x = GetAreaIndex(target.position.x);
        const int y = GetAreaIndex(target.position.y);
        const int z = GetAreaIndex(target.position.z);
        const FVector3 areaMin = GetAreaMin(x, y, z);
        const FVector3 areaMax = areaMin + GetAreaExtent();

        Vector<TerrainScatterInstance> area;
        terrain.scatter.FindInstances(area, areaMin, areaMax);

        Vector<TerrainScatterInstance> changed;
        for (uint i = 0; i < area.size(); ++i) {
            if (area[i].id != target.id)
                changed.pushBack(area[i]);
        }

        for (uint i = 0; i < added.size(); ++i)
            changed.pushBack(added[i]);

        terrain.scatter.SetOverride(areaMin, areaMax, changed);

        if (!m_isInGame || !m_isSubscribed)
            return;

        TerrainObjectsChange change;
        change.body = m_body;
        change.x = x;
        change.y = y;
        change.z = z;
        change.instances = area;
        change.removed.pushBack(target.id);
        change.added = added;
        change.harvestLayer = harvestLayer;
        change.harvestPrototype = harvestPrototype;
        change.dropPositions = dropPositions;
        change.dropUps = dropUps;

        Session::Send(change);
    }

    /// ------------------------------------------ добыча ------------------------------------------

    private void ClearTarget()
    {
        m_hasTarget = false;
        m_targetDefinition = -1;
        m_hits = 0;
        m_hitTimer = 0.0f;
    }

    private void UpdateHarvest(float dt)
    {
        Input@ input = Input::Instance();
        const bool isPressed = input.GetMouse(MouseCode::MouseLeft);
        if (!isPressed)
            m_isHolding = false;

        Terrain@ terrain = GetTerrain();
        if (!m_isSubscribed || terrain is null || terrain.scatter is null || input.IsKeyboardCaptured() || PlayerItems::IsInventoryOpen()
            || PlayerControl::IsBlocked() || Building::IsActive()) {
            ClearTarget();
            return;
        }

        TerrainScatterInstance@ target = m_candidate;
        int definition = -1;
        if (!FindTarget(terrain, target, definition)) {
            ClearTarget();
            return;
        }

        if (!m_hasTarget || m_target.id != target.id) {
            m_hits = GetDamage(target.id);
            m_hitTimer = 0.0f;
        }

        m_hasTarget = true;
        m_target = target;
        m_targetDefinition = definition;

        if (!isPressed) {
            m_hitTimer = 0.0f;
            return;
        }

        m_isHolding = true;

        const ItemDefinition@ held = GetHeldDefinition();
        const uint total = Harvest::definitions[uint(definition)].GetHits(held, GetHeldToolSpeed(), target.axisY.Length());
        if (total == 0)
            return;

        m_hitTimer -= dt;
        if (m_hitTimer > 0.0f)
            return;

        m_hitTimer = hitInterval;
        ++m_hits;
        SetDamage(target.id, m_hits >= total ? 0 : m_hits);

        if (Harvest::definitions[uint(definition)].IsTool(held))
            PlayerItems::local.UseHeldTool(1);

        Sounds::PlayNext(Harvest::definitions[uint(definition)].sound, 0.8f);
        if (m_hits >= total && !Harvest::definitions[uint(definition)].fallSound.empty())
            Sounds::Play(Harvest::definitions[uint(definition)].fallSound, 0.9f);

        if (m_hits >= total) {
            HarvestObject(terrain, target, Harvest::definitions[uint(definition)]);
            ClearTarget();
        }
    }

    /// Удары по недобитому объекту: взгляд в сторону их не обнуляет
    private uint GetDamage(uint64 id) const
    {
        for (uint i = 0; i < m_damagedIds.size(); ++i) {
            if (m_damagedIds[i] == id)
                return m_damagedHits[i];
        }
        return 0;
    }

    /// hits 0 - объект добыт
    private void SetDamage(uint64 id, uint hits)
    {
        for (uint i = 0; i < m_damagedIds.size(); ++i) {
            if (m_damagedIds[i] == id) {
                m_damagedIds.erase(i);
                m_damagedHits.erase(i);
                break;
            }
        }
        if (hits == 0)
            return;

        if (m_damagedIds.size() >= maxDamaged) {
            m_damagedIds.erase(0);
            m_damagedHits.erase(0);
        }
        m_damagedIds.pushBack(id);
        m_damagedHits.pushBack(hits);
    }

    /// null - руки свободны
    private ItemDefinition@ GetHeldDefinition() const
    {
        return PlayerItems::local !is null ? PlayerItems::local.GetHeldDefinition() : null;
    }

    private float GetHeldToolSpeed() const
    {
        return PlayerItems::local !is null ? PlayerItems::local.GetHeldToolSpeed() : 1.0f;
    }

    /// Ближайший по лучу взгляда ствол добываемого объекта; ствол - отрезок от основания вдоль оси Y объекта
    private bool FindTarget(Terrain@ terrain, TerrainScatterInstance&inout target, int&out definition)
    {
        GameObject@ cameraObject = camera.get();
        if (cameraObject is null)
            return false;

        Transform@ cameraTransform = cameraObject.GetTransform();
        const FVector3 worldOrigin = cameraTransform.GetGlobalTranslation();
        const FVector3 direction = cameraTransform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));

        const uint64 revision = terrain.scatter.GetInstancesRevision();
        if (m_hasSearch && revision == m_searchRevision && m_isSearchFound == m_hasTarget && (worldOrigin - m_searchOrigin).Length() < 0.001f
            && direction.Dot(m_searchDirection) > 0.999999f) {
            if (!m_hasTarget)
                return false;
            target = m_target;
            definition = m_targetDefinition;
            return true;
        }

        m_searchOrigin = worldOrigin;
        m_searchDirection = direction;
        m_searchRevision = revision;
        m_hasSearch = true;
        m_isSearchFound = FindTargetAt(terrain, worldOrigin, direction, target, definition);
        return m_isSearchFound;
    }

    private bool FindTargetAt(Terrain@ terrain, const FVector3&in worldOrigin, const FVector3&in direction,
        TerrainScatterInstance&inout target, int&out definition)
    {
        const FVector3 origin = terrain.ToTerrainSpace(worldOrigin);

        /// за склоном ствол не виден; ствол сам уходит в землю, поэтому запас за точкой попадания
        float limit = reach;
        Optional<RayCastHit>@ hit = RayCast3D::Instance().CastSingle(worldOrigin, direction, reach, m_anyLayers);
        if (hit !is null && hit.hasValue())
            limit = Math::Min(limit, hit.get().distance + 1.0f);

        const float searchSize = reach + 4.0f;
        const FVector3 extent = FVector3(searchSize, searchSize, searchSize);

        terrain.scatter.FindInstances(m_nearby, origin - extent, origin + extent);

        bool isFound = false;
        for (uint i = 0; i < m_nearby.size(); ++i) {
            const int index = FindDefinition(terrain.scatter, m_nearby[i]);
            if (index < 0)
                continue;

            const float scale = m_nearby[i].axisY.Length();
            if (scale <= 0.0f)
                continue;

            const FVector3 up = m_nearby[i].axisY * (1.0f / scale);
            const float along = CastTrunk(origin, direction, limit, m_nearby[i].position, up,
                Harvest::definitions[uint(index)].trunkHeight * scale, Harvest::definitions[uint(index)].trunkRadius * scale);
            if (along < 0.0f)
                continue;

            limit = along;
            target = m_nearby[i];
            definition = index;
            isFound = true;
        }

        return isFound;
    }

    /// -1 - объект не добывается: нет описания или это уже замена добытого
    private int FindDefinition(TerrainScatter@ scatter, const TerrainScatterInstance&in instance)
    {
        /// имена - новые строки при каждом запросе, а прототипов у тела немного
        if (scatter !is m_knownScatter) {
            @m_knownScatter = scatter;
            m_knownPrototypes.clear();
            m_knownDefinitions.clear();
        }
        const int key = instance.layer * 1024 + instance.prototype;
        for (uint i = 0; i < m_knownPrototypes.size(); ++i) {
            if (m_knownPrototypes[i] == key)
                return m_knownDefinitions[i];
        }

        const String prototype = scatter.GetPrototypeName(instance.layer, instance.prototype);
        int index = Harvest::Find(scatter.GetLayerName(instance.layer), prototype);
        if (index >= 0 && prototype == Harvest::definitions[uint(index)].replacement)
            index = -1;
        m_knownPrototypes.pushBack(key);
        m_knownDefinitions.pushBack(index);
        return index;
    }

    /// Расстояние по лучу до ствола (отрезок base..base + up * height толщиной radius), -1 - мимо
    private float CastTrunk(const FVector3&in origin, const FVector3&in direction, float length,
        const FVector3&in base, const FVector3&in up, float height, float radius)
    {
        const FVector3 offset = origin - base;
        const float b = direction.Dot(up);
        const float c = direction.Dot(offset);
        const float f = up.Dot(offset);
        const float denominator = 1.0f - b * b;

        float s = denominator > 0.0001f ? Math::Clamp((b * f - c) / denominator, 0.0f, length) : 0.0f;
        const float t = Math::Clamp(b * s + f, 0.0f, height);
        s = Math::Clamp(t * b - c, 0.0f, length);

        const FVector3 closest = origin + direction * s - (base + up * t);
        return closest.Length() <= radius ? s : -1.0f;
    }

    private void HarvestObject(Terrain@ terrain, const TerrainScatterInstance&in target, const HarvestDefinition&in definition)
    {
        Vector<TerrainScatterInstance> added;
        const int replacement = FindPrototype(terrain.scatter, target.layer, definition.replacement);
        if (replacement >= 0) {
            TerrainScatterInstance instance = terrain.scatter.ChangePrototype(target, replacement);
            instance.id = target.id ^ TerrainObjectsNetwork::REPLACEMENT_ID_SALT;
            added.pushBack(instance);
        }
        if (definition.IsSplit(target.axisY.Length()))
            SplitObject(terrain, target, definition, added);

        Vector<FVector3> dropPositions;
        Vector<FVector3> dropUps;
        FindDropPoints(terrain, target, definition, dropPositions, dropUps);

        const String prototype = terrain.scatter.GetPrototypeName(target.layer, target.prototype);
        ChangeArea(terrain, target, added, definition.layer, prototype, dropPositions, dropUps);
    }

    /// Части встают на землю по кругу вокруг центра объекта, каждая - другим прототипом слоя с тем же id добычи и повёрнута по-своему
    private void SplitObject(Terrain@ terrain, const TerrainScatterInstance&in target, const HarvestDefinition&in definition,
        Vector<TerrainScatterInstance>&inout pieces)
    {
        const FVector3 terrainOrigin = FVector3::Zero() - terrain.ToTerrainSpace(FVector3::Zero());
        const float scale = target.axisY.Length();
        const FVector3 up = target.axisY * (1.0f / scale);
        const FVector3 side = target.axisX.Normalized();
        const FVector3 across = side.Cross(up);

        /// прототипы того же вида добычи: части треснувшего - тоже треснувшие
        Vector<int> family;
        int place = 0;
        const String layer = terrain.scatter.GetLayerName(target.layer);
        for (int prototype = 0; !terrain.scatter.GetPrototypeName(target.layer, prototype).empty(); ++prototype) {
            const int index = Harvest::Find(layer, terrain.scatter.GetPrototypeName(target.layer, prototype));
            if (index < 0 || !(Harvest::definitions[uint(index)].id == definition.id))
                continue;
            if (prototype == target.prototype)
                place = int(family.size());
            family.pushBack(prototype);
        }
        if (family.size() == 0)
            family.pushBack(target.prototype);

        const float margin = 0.05f;
        const FVector3 areaMin = GetAreaMin(GetAreaIndex(target.position.x), GetAreaIndex(target.position.y), GetAreaIndex(target.position.z));
        const FVector3 areaMax = areaMin + GetAreaExtent();

        for (uint i = 0; i < definition.splitPieces; ++i) {
            const float angle = 6.2831853f * float(i) / float(definition.splitPieces);
            const FVector3 offset = (side * Math::Cos(angle) + across * Math::Sin(angle)) * (splitSpread * scale);

            FVector3 position = target.position + offset;
            FVector3 ground;
            FVector3 normal;
            if (PlayerItems::local !is null
                && PlayerItems::local.CastSurface(terrainOrigin + position + up * 3.0f, -up, 6.0f, ground, normal))
                position = terrain.ToTerrainSpace(ground) - up * (splitEmbed * scale);

            TerrainScatterInstance piece = terrain.scatter.ChangePrototype(target, family[uint(place + 1 + int(i)) % family.size()]);
            piece.id = (target.id ^ TerrainObjectsNetwork::REPLACEMENT_ID_SALT) * 0x100000001B3 + uint64(i) + 1;
            piece.position = FVector3(
                Math::Clamp(position.x, areaMin.x + margin, areaMax.x - margin),
                Math::Clamp(position.y, areaMin.y + margin, areaMax.y - margin),
                Math::Clamp(position.z, areaMin.z + margin, areaMax.z - margin));

            const float turn = 1.3f + 2.1f * float(i);
            const FVector3 axisX = target.axisX * Math::Cos(turn) + target.axisZ * Math::Sin(turn);
            const FVector3 axisZ = target.axisZ * Math::Cos(turn) - target.axisX * Math::Sin(turn);
            piece.axisX = axisX * definition.splitRatio;
            piece.axisY = target.axisY * definition.splitRatio;
            piece.axisZ = axisZ * definition.splitRatio;
            pieces.pushBack(piece);
        }
    }

    /// -1 - нет прототипа с таким именем
    private int FindPrototype(TerrainScatter@ scatter, int layer, const String&in name)
    {
        if (name.empty())
            return -1;

        int index = 0;
        String prototype = scatter.GetPrototypeName(layer, index);
        while (!prototype.empty()) {
            if (prototype == name)
                return index;

            ++index;
            prototype = scatter.GetPrototypeName(layer, index);
        }

        return -1;
    }

    /// Точки на земле вокруг ствола со стороны игрока, относительно центра тела (как WorldItem)
    private void FindDropPoints(Terrain@ terrain, const TerrainScatterInstance&in target, const HarvestDefinition&in definition,
        Vector<FVector3>&out positions, Vector<FVector3>&out ups)
    {
        PlayerInventory@ inventory = PlayerItems::local;
        if (m_system is null || inventory is null)
            return;

        const FVector3 terrainOrigin = FVector3::Zero() - terrain.ToTerrainSpace(FVector3::Zero());
        const FVector3 base = terrainOrigin + target.position;
        const float scale = target.axisY.Length();
        const FVector3 up = target.axisY * (1.0f / scale);

        FVector3 side = gameObject.GetTransform().GetGlobalTranslation() - base;
        side = side - up * side.Dot(up);
        if (side.Length() < 0.01f)
            side = target.axisX;
        side = side.Normalized();
        const FVector3 across = up.Cross(side);

        const float distance = definition.trunkRadius * scale + 0.8f;
        const FVector3 bodyCenter = m_system.GetReferenceCenter();

        for (int i = -1; i <= 1; ++i) {
            const FVector3 point = base + (side + across * (float(i) * 0.6f)).Normalized() * distance;

            FVector3 position;
            FVector3 normal;
            if (!inventory.CastSurface(point + up * 3.0f, -up, 6.0f, position, normal))
                continue;

            positions.pushBack(position - bodyCenter);
            ups.pushBack(normal);
        }
    }

    /// ------------------------------------------ тело ------------------------------------------

    private String GetBodyName()
    {
        if (m_system is null)
            return "";

        CelestialBody@ body = m_system.referenceBody.get();
        if (body is null)
            return "";

        return body.GetGameObject().GetName();
    }

    private Terrain@ GetTerrain()
    {
        if (m_system is null)
            return null;

        CelestialBody@ body = m_system.referenceBody.get();
        if (body is null)
            return null;

        GameObject@ surface = body.surface.get();
        if (surface is null)
            return null;

        Terrain@ terrain;
        if (!surface.GetComponent(@terrain))
            return null;

        return terrain;
    }

    /// ------------------------------------------ команды ------------------------------------------

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (command == "objects") {
            output = ExecuteObjects(arguments);
            return true;
        }

        if (command == "objects_hide") {
            output = ExecuteHide(arguments);
            return true;
        }

        if (command == "objects_harvest") {
            output = ExecuteHarvest(arguments);
            return true;
        }

        if (command == "objects_goto") {
            output = ExecuteGoto(arguments);
            return true;
        }

        return false;
    }

    /// -1 - не число
    private float ParseRadius(const String&in arguments)
    {
        if (arguments.empty())
            return 30.0f;

        if (!arguments.IsNumber())
            return -1.0f;

        return Math::Max(arguments.ToFloat(30.0f), 1.0f);
    }

    /// Центр - игрок или точка x y z в координатах террейна: у разных игроков объекты сравниваются в одной области
    private String ExecuteObjects(const String&in arguments)
    {
        const String usage = "usage: objects [radius [x y z]]";

        Vector<String> words = arguments.SplitWords();
        if (words.size() != 0 && words.size() != 1 && words.size() != 4)
            return usage;

        const float radius = ParseRadius(words.size() > 0 ? words[0] : "");
        if (radius < 0.0f)
            return usage;

        Terrain@ terrain = GetTerrain();
        if (terrain is null || terrain.scatter is null)
            return "no terrain with objects under the player";

        const FVector3 player = terrain.ToTerrainSpace(gameObject.GetTransform().GetGlobalTranslation());

        FVector3 center = player;
        if (words.size() == 4) {
            if (!words[1].IsNumber() || !words[2].IsNumber() || !words[3].IsNumber())
                return usage;
            center = FVector3(words[1].ToFloat(0.0f), words[2].ToFloat(0.0f), words[3].ToFloat(0.0f));
        }

        const FVector3 extent = FVector3(radius, radius, radius);

        Vector<TerrainScatterInstance> instances;
        terrain.scatter.FindInstances(instances, center - extent, center + extent);

        uint64 sum = 0;
        uint64 mixed = 0;
        for (uint i = 0; i < instances.size(); ++i) {
            sum += instances[i].id;
            mixed ^= instances[i].id;
        }

        return "objects within " + String::FromFloat(radius, 0) + " m: " + instances.size()
            + ", checksum " + String::ToHex(sum, 16) + "-" + String::ToHex(mixed, 16)
            + "; player at " + String::FromFloat(player.x, 1) + " " + String::FromFloat(player.y, 1) + " " + String::FromFloat(player.z, 1)
            + "; world items " + (PlayerItems::local !is null ? PlayerItems::local.GetWorldItemsCount() : 0);
    }

    private String ExecuteHide(const String&in arguments)
    {
        const float radius = ParseRadius(arguments);
        if (radius < 0.0f)
            return "usage: objects_hide [radius]";

        Terrain@ terrain = GetTerrain();
        if (terrain is null || terrain.scatter is null)
            return "no terrain with objects under the player";

        const FVector3 player = terrain.ToTerrainSpace(gameObject.GetTransform().GetGlobalTranslation());
        const FVector3 searchExtent = FVector3(radius, radius, radius);

        Vector<TerrainScatterInstance> nearby;
        terrain.scatter.FindInstances(nearby, player - searchExtent, player + searchExtent);
        if (nearby.size() == 0)
            return "no objects nearby";

        uint nearest = 0;
        for (uint i = 1; i < nearby.size(); ++i) {
            if ((nearby[i].position - player).Length() < (nearby[nearest].position - player).Length())
                nearest = i;
        }

        Vector<TerrainScatterInstance> added;
        Vector<FVector3> noDrops;
        ChangeArea(terrain, nearby[nearest], added, "", "", noDrops, noDrops);

        const String layer = terrain.scatter.GetLayerName(nearby[nearest].layer);
        return "removed '" + layer + "' " + String::ToHex(nearby[nearest].id, 16) + " at "
            + String::FromFloat((nearby[nearest].position - player).Length(), 1) + " m";
    }

    /// Ближайший к игроку добываемый объект id (пусто - любой) в кубе со стороной 2 * radius
    private bool FindNearestHarvestable(Terrain@ terrain, float radius, const String&in id, TerrainScatterInstance&out target, int&out definition)
    {
        const FVector3 player = terrain.ToTerrainSpace(gameObject.GetTransform().GetGlobalTranslation());
        const FVector3 searchExtent = FVector3(radius, radius, radius);

        Vector<TerrainScatterInstance> nearby;
        terrain.scatter.FindInstances(nearby, player - searchExtent, player + searchExtent);

        int nearest = -1;
        for (uint i = 0; i < nearby.size(); ++i) {
            const int index = FindDefinition(terrain.scatter, nearby[i]);
            if (index < 0 || (!id.empty() && !(Harvest::definitions[uint(index)].id == id)))
                continue;

            if (nearest < 0 || (nearby[i].position - player).Length() < (nearby[uint(nearest)].position - player).Length()) {
                nearest = int(i);
                definition = index;
            }
        }

        if (nearest < 0)
            return false;

        target = nearby[uint(nearest)];
        return true;
    }

    private String ExecuteHarvest(const String&in arguments)
    {
        Vector<String> words = arguments.SplitWords();
        const float radius = ParseRadius(words.size() > 0 ? words[0] : "");
        const String id = words.size() > 1 ? words[1] : "";
        if (radius < 0.0f)
            return "usage: objects_harvest [radius [id]]";

        if (!m_isInGame)
            return "not in a game";

        Terrain@ terrain = GetTerrain();
        if (terrain is null || terrain.scatter is null)
            return "no terrain with objects under the player";

        TerrainScatterInstance target;
        int definition = -1;
        if (!FindNearestHarvestable(terrain, radius, id, target, definition))
            return "nothing to harvest nearby";

        HarvestObject(terrain, target, Harvest::definitions[uint(definition)]);

        const FVector3 player = terrain.ToTerrainSpace(gameObject.GetTransform().GetGlobalTranslation());
        return "harvested '" + Harvest::definitions[uint(definition)].layer + "' " + String::ToHex(target.id, 16) + " at "
            + String::FromFloat((target.position - player).Length(), 1) + " m";
    }

    /// Игрок встает в нескольких метрах от ствола ближайшего добываемого объекта и смотрит на него
    private String ExecuteGoto(const String&in arguments)
    {
        Vector<String> words = arguments.SplitWords();
        const float radius = ParseRadius(words.size() > 0 ? words[0] : "");
        const String id = words.size() > 1 ? words[1] : "";
        if (radius < 0.0f)
            return "usage: objects_goto [radius [id]]";

        Terrain@ terrain = GetTerrain();
        if (terrain is null || terrain.scatter is null)
            return "no terrain with objects under the player";

        TerrainScatterInstance target;
        int definition = -1;
        if (!FindNearestHarvestable(terrain, radius, id, target, definition))
            return "nothing to harvest nearby";

        const float scale = target.axisY.Length();
        const FVector3 up = target.axisY * (1.0f / scale);
        const FVector3 side = target.axisX.Normalized();
        const FVector3 terrainOrigin = FVector3::Zero() - terrain.ToTerrainSpace(FVector3::Zero());
        const float distance = Harvest::definitions[uint(definition)].trunkRadius * scale + 2.0f;

        PlanetPlayer@ player;
        if (!gameObject.GetComponent(@player))
            return "no PlanetPlayer on the player";

        player.PlaceInFlight(terrainOrigin + target.position + side * distance + up * 1.5f, up);
        player.LookAt(terrainOrigin + target.position + up * (Harvest::definitions[uint(definition)].trunkHeight * scale * 0.5f));

        return "moved to '" + Harvest::definitions[uint(definition)].layer + "' " + String::ToHex(target.id, 16);
    }
}
