/// Постройки у игрока: копии сеток опорного тела с сервера, их вид и столкновения.
/// Постройка - объект под поверхностью тела, внутри - куски CHUNK_CELLS ячеек: у куска одно статическое тело из коробок
/// (chunkPrefab) и по одному мешу на материал (MeshCombiner). Кусок собирается заново целиком, поэтому он небольшой и
/// пересобирается, только когда вид или столкновения его деталей изменились, не больше одного за кадр.
/// Створки с клипом (StructureLeaf) - отдельные объекты куска, они переживают пересборку и открываются анимацией.
/// Игрок, изменивший грунт, проверяет, какие детали рядом остались на земле (BuildGroundReport), а из-за кого постройка
/// обрушилась - куда лягут обломки.
/// Консоль: structures - постройки, углы створок с клипом (leaf <деталь> at <градусы>) и положение игрока.

namespace Structures
{
    const int CHUNK_CELLS = 4;
    /// насколько земля может быть ниже детали, чтобы та на ней стояла, м
    const float GROUND_GAP = 0.15f;
    /// лучи от игрока начинаются сразу за его капсулой (CharacterController: радиус 0.3), м
    const float PLAYER_EDGE = 0.32f;
    /// площадок без травы в шейдере (StructureFootprint.srsl)
    const uint MAX_FOOTPRINTS = 16;

    /// Выставляет StructuresView каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    StructuresView@ local;

    /// false - сообщение не о постройках
    bool Handle(NetworkMessage@ message)
    {
        return local !is null && local.Handle(message);
    }

    /// Свой игрок изменил грунт; position - в координатах террейна опорного тела
    void OnTerrainEdited(const FVector3&in position, float radius)
    {
        if (local !is null)
            local.CheckGround(position, radius);
    }
}

/// Площадки, на которых трава не растёт или ниже, от ближней к дальней: в шейдере их не больше MAX_FOOTPRINTS
class StructureFootprints
{
    private Vector<FVector3> m_centers;
    private Vector<FVector3> m_axesX;
    private Vector<FVector3> m_axesZ;
    private Vector<float> m_distances;
    private Vector<float> m_heights;

    /// center - относительно центра тела, halfX и halfZ - половины сторон, distance - до игрока, height - доля высоты травы
    /// в центре круга, 0 - прямоугольник без травы
    void Add(const FVector3&in center, const Quaternion&in rotation, float halfX, float halfZ, float distance, float height = 0.0f)
    {
        uint place = m_distances.size();
        while (place > 0 && m_distances[place - 1] > distance)
            --place;
        if (place >= Structures::MAX_FOOTPRINTS)
            return;

        m_centers.pushBack(center);
        m_axesX.pushBack(rotation * FVector3(1.0f / halfX, 0.0f, 0.0f));
        m_axesZ.pushBack(rotation * FVector3(0.0f, 0.0f, 1.0f / halfZ));
        m_distances.pushBack(distance);
        m_heights.pushBack(height);
        for (uint i = m_distances.size() - 1; i > place; --i)
            Swap(i, i - 1);

        if (m_distances.size() > Structures::MAX_FOOTPRINTS) {
            m_centers.resize(Structures::MAX_FOOTPRINTS);
            m_axesX.resize(Structures::MAX_FOOTPRINTS);
            m_axesZ.resize(Structures::MAX_FOOTPRINTS);
            m_distances.resize(Structures::MAX_FOOTPRINTS);
            m_heights.resize(Structures::MAX_FOOTPRINTS);
        }
    }

    void Apply() const
    {
        ShaderGlobals@ globals = ShaderGlobals::Instance();
        for (uint i = 0; i < m_centers.size(); ++i) {
            globals.SetArrayElement("footprintCenters", i, m_centers[i].x, m_centers[i].y, m_centers[i].z, m_heights[i]);
            globals.SetArrayElement("footprintAxesX", i, m_axesX[i].x, m_axesX[i].y, m_axesX[i].z, 0.0f);
            globals.SetArrayElement("footprintAxesZ", i, m_axesZ[i].x, m_axesZ[i].y, m_axesZ[i].z, 0.0f);
        }
        globals.SetVector("footprintCount", float(m_centers.size()), 0.0f, 0.0f, 0.0f);
    }

    private void Swap(uint a, uint b)
    {
        const FVector3 center = m_centers[a];
        const FVector3 axisX = m_axesX[a];
        const FVector3 axisZ = m_axesZ[a];
        const float distance = m_distances[a];
        const float height = m_heights[a];
        m_heights[a] = m_heights[b];
        m_heights[b] = height;
        m_centers[a] = m_centers[b];
        m_axesX[a] = m_axesX[b];
        m_axesZ[a] = m_axesZ[b];
        m_distances[a] = m_distances[b];
        m_centers[b] = center;
        m_axesX[b] = axisX;
        m_axesZ[b] = axisZ;
        m_distances[b] = distance;
    }
}

/// Створка с клипом (BuildPartDefinition::leafAnimation): объект Leaf в точке петли, Hinge под ним поворачивает Animator.
/// Клип - открытие, скорость Animator +1 открывает, -1 закрывает с того же места
class StructureLeaf
{
    uint part = 0;
    /// вид детали без состояния двери: другой - створка собирается заново
    int look = 0;
    bool isOpen = false;
    bool isUsed = false;
    GameObject@ object;
    Transform@ hinge;
    Animator@ animator;
}

class StructureChunk
{
    int x = 0;
    int y = 0;
    int z = 0;
    GameObject@ object;
    CollisionShape@ shape;
    Vector<BuildShape@> shapes;
    Vector<StructureLeaf@> leaves;

    /// меш материала materials[i]; counts[i] - сколько в нём моделей
    Vector<String> materials;
    Vector<GameObject@> meshObjects;
    Vector<MeshCombiner@> meshes;
    Vector<uint> counts;
    /// меш и номер модели в нём (MeshCombiner::GetModel) для BuildVisual::index; -1 - ещё не нужны
    Vector<int> visualMeshes;
    Vector<int> visualModels;
    bool isDirty = true;

    /// прямоугольник деталей, закрывающих землю, метры в осях сетки
    bool hasFootprint = false;
    FVector3 footprintMin;
    FVector3 footprintMax;

    void AddFootprint(const BuildShape@ shape)
    {
        const FVector3 low = FVector3(float(shape.minX), float(shape.minY), float(shape.minZ)) * BuildMath::UNIT;
        const FVector3 high = FVector3(float(shape.maxX), float(shape.maxY), float(shape.maxZ)) * BuildMath::UNIT;
        if (!hasFootprint) {
            footprintMin = low;
            footprintMax = high;
            hasFootprint = true;
            return;
        }
        footprintMin = FVector3(Math::Min(footprintMin.x, low.x), Math::Min(footprintMin.y, low.y), Math::Min(footprintMin.z, low.z));
        footprintMax = FVector3(Math::Max(footprintMax.x, high.x), Math::Max(footprintMax.y, high.y), Math::Max(footprintMax.z, high.z));
    }
}

class Structure
{
    BuildGrid@ grid;
    GameObject@ object;
    Vector<StructureChunk@> chunks;

    /// Точка мира в осях сетки, метры
    FVector3 ToGrid(const FVector3&in bodyOrigin, const FVector3&in point) const
    {
        return grid.record.rotation.Inverse() * (point - bodyOrigin - grid.record.position);
    }

    FVector3 ToWorld(const FVector3&in bodyOrigin, const FVector3&in point) const
    {
        return bodyOrigin + grid.record.position + grid.record.rotation * point;
    }
}

class StructuresView : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<GameObject> solarSystem;

    String chunkPrefab = "Voidworks/Prefabs/Building/StructureChunk.prefab";
    /// силуэт того, чего недостроенной детали ещё не хватает
    String unfinishedMaterial = "Voidworks/Materials/Building/GhostUnfinished.mat";
    /// слой кусков террейна: по нему луч отличает землю от всего остального
    String terrainLayer = "OpaqueNoShadow";
    /// тег кусков построек (TagManagerSettings.xml движка)
    String structureTag = "Wall";
    /// Коллизия грунта есть только рядом с игроком и после правки строится заново. Через сколько секунд после правки
    /// проверять опору и через сколько повторять, если земля не нашлась
    float groundCheckDelay = 1.0f;
    float retryDelay = 0.5f;
    /// глубже земля под постройкой не ищется, м
    float groundSearch = 200.0f;
    /// как часто площадки травы вокруг растений сверяются с их набором, секунды
    float footprintsInterval = 0.5f;
    /// дальше стройку не слышно, м
    float workSoundDistance = 25.0f;

    private Vector<Structure@> m_structures;
    /// состояния работающих деталей, огонь печей
    private BlocksView@ m_blocks;
    /// помещение вокруг игрока
    private ShelterView@ m_shelter;
    private uint m_revision = 0;
    private bool m_areChunksDirty = false;
    private String m_body;
    private CelestialBody@ m_bodyHandle;
    private bool m_isSubscribed = false;
    private CelestialSystem@ m_system;

    /// правки грунта, после которых нужно проверить опору
    private Vector<FVector3> m_groundChecks;
    private Vector<float> m_groundRadii;
    private float m_groundTimer = 0.0f;

    /// обломки обрушившихся по вине своего игрока деталей; ups не заполнены
    private BuildDrops m_falling;
    private float m_fallTimer = 0.0f;

    private bool m_areFootprintsDirty = true;
    private FVector3 m_footprintsPlayer;
    /// сколько предметов лежало в мире: площадка есть и у них (ItemDefinition::footprint)
    private uint m_footprintsItems = 0;
    private uint64 m_footprintsPlants = 0;
    private float m_footprintsTimer = 0.0f;

    /// всё, кроме построек: луч, начатый внутри коробки детали, из неё не вышел бы
    private LayerMask m_groundLayers;
    private LayerMask m_anyLayers;

    void Awake()
    {
        GameObject@ systemObject = solarSystem.get();
        if (systemObject !is null)
            systemObject.GetComponent(@m_system);

        @Structures::local = this;
        /// после перезагрузки скриптов хендлы на объекты потеряны: набор запрашивается заново
        m_structures.clear();
        m_isSubscribed = false;
        @m_blocks = BlocksView();
        m_blocks.Init(this);
        @m_shelter = ShelterView();
        m_shelter.Init(this);
        m_groundLayers.ExcludeTag(structureTag);
        ConsoleCommands::Register("structures", "structures", "structures on this body", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
        if (m_blocks !is null)
            m_blocks.Shutdown();
        if (m_shelter !is null)
            m_shelter.Shutdown();
        if (Structures::local is this)
            @Structures::local = null;
    }

    void Update(float dt)
    {
        @Structures::local = this;

        if (!Session::IsInGame()) {
            if (m_isSubscribed) {
                Clear();
                m_isSubscribed = false;
                m_body = "";
                @m_bodyHandle = null;
            }
            return;
        }

        UpdateSubscription();
        UpdateGroundChecks(dt);
        UpdateFalling(dt);
        UpdateFootprints(dt);

        UpdateChunks();
        const FVector3 player = gameObject.GetTransform().GetGlobalTranslation();
        m_blocks.Update(dt, player);
        m_shelter.Update(dt, player);
    }

    private void UpdateChunks()
    {
        if (!m_areChunksDirty)
            return;

        for (uint i = 0; i < m_structures.size(); ++i) {
            for (uint j = 0; j < m_structures[i].chunks.size(); ++j) {
                if (!m_structures[i].chunks[j].isDirty)
                    continue;

                BuildChunk(m_structures[i], m_structures[i].chunks[j]);
                ++m_revision;
                return;
            }
        }
        m_areChunksDirty = false;
    }

    /// ------------------------------------------ сеть ------------------------------------------

    private void UpdateSubscription()
    {
        CelestialBody@ bodyHandle = m_system is null ? null : m_system.referenceBody.get();
        if (m_isSubscribed && bodyHandle is m_bodyHandle)
            return;

        BuildGridsRequest request;
        if (bodyHandle !is null)
            request.body = bodyHandle.GetGameObject().GetName();

        SerializedValue data;
        if (!data.Store(request) || !Session::client.Send(data))
            return;

        Clear();
        m_body = request.body;
        @m_bodyHandle = bodyHandle;
        m_isSubscribed = true;
    }

    bool Handle(NetworkMessage@ message)
    {
        BuildGridsSnapshot@ snapshot = cast<BuildGridsSnapshot>(message);
        if (snapshot !is null) {
            /// набор тела, с которого игрок уже улетел, не нужен
            if (snapshot.body == m_body) {
                OnChanged();
                Clear();
                for (uint i = 0; i < snapshot.grids.size(); ++i)
                    AddStructure(snapshot.grids[i]);
            }
            return true;
        }

        BuildPartUpdate@ update = cast<BuildPartUpdate>(message);
        if (update !is null) {
            if (update.body == m_body)
                ApplyPart(update);
            return true;
        }

        BuildPartsRemoved@ removed = cast<BuildPartsRemoved>(message);
        if (removed !is null) {
            if (removed.body == m_body)
                RemoveParts(removed);
            return true;
        }

        BuildCollapse@ collapse = cast<BuildCollapse>(message);
        if (collapse !is null) {
            for (uint i = 0; collapse.drops.body == m_body && i < collapse.drops.items.size(); ++i) {
                m_falling.items.pushBack(collapse.drops.items[i]);
                m_falling.counts.pushBack(collapse.drops.counts[i]);
                m_falling.data.pushBack(i < collapse.drops.data.size() ? collapse.drops.data[i] : Items::NO_DATA);
                m_falling.positions.pushBack(collapse.drops.positions[i]);
            }
            return true;
        }

        return m_blocks.Handle(message);
    }

    private Structure@ AddStructure(const BuildGridRecord&in record)
    {
        Structure@ structure = Structure();
        @structure.grid = BuildGrid();
        structure.grid.SetRecord(record);
        m_structures.pushBack(structure);

        for (uint i = 0; i < structure.grid.shapes.size(); ++i)
            GetChunk(structure, structure.grid.shapes[i]).shapes.pushBack(structure.grid.shapes[i]);
        return structure;
    }

    private void OnChanged()
    {
        ++m_revision;
        m_areChunksDirty = true;
    }

    private void ApplyPart(BuildPartUpdate@ update)
    {
        OnChanged();
        Structure@ structure = Find(update.grid);
        if (structure is null) {
            BuildGridRecord record;
            record.id = update.grid;
            record.body = update.body;
            record.position = update.position;
            record.rotation = update.rotation;
            @structure = AddStructure(record);
        }

        const int index = structure.grid.FindPart(update.part.id);
        if (index < 0) {
            BuildShape@ shape = structure.grid.Add(update.part);
            StructureChunk@ chunk = GetChunk(structure, shape);
            chunk.shapes.pushBack(shape);
            chunk.isDirty = true;
            return;
        }

        const BuildPart previous = structure.grid.record.parts[uint(index)];
        BuildShape@ shape = structure.grid.Change(update.part);
        if (update.part.installed < shape.definition.total)
            m_blocks.Remove(update.grid, update.part.id);
        if (update.part.installed != previous.installed)
            PlayWork(GetBodyOrigin() + structure.grid.GetBodyPosition(shape));
        if (shape.definition.GetLook(previous.installed, previous.isOpen) != shape.definition.GetLook(update.part.installed, update.part.isOpen)
            || previous.isGrounded != update.part.isGrounded)
            GetChunk(structure, shape).isDirty = true;
    }

    /// Стук работы над деталью, своей и чужой; position - в мире
    private void PlayWork(const FVector3&in position) const
    {
        const float closeness = 1.0f - (position - gameObject.GetTransform().GetGlobalTranslation()).Length() / workSoundDistance;
        if (closeness > 0.0f)
            Sounds::PlayNext("hammer", 0.6f * closeness);
    }

    private void RemoveParts(BuildPartsRemoved@ removed)
    {
        OnChanged();
        Structure@ structure = Find(removed.grid);
        if (structure is null)
            return;

        for (uint i = 0; i < removed.parts.size(); ++i) {
            const int index = structure.grid.FindPart(removed.parts[i]);
            if (index < 0)
                continue;

            BuildShape@ shape = structure.grid.shapes[uint(index)];
            StructureChunk@ chunk = GetChunk(structure, shape);
            for (uint j = 0; j < chunk.shapes.size(); ++j) {
                if (chunk.shapes[j] is shape) {
                    chunk.shapes.erase(j);
                    break;
                }
            }
            chunk.isDirty = true;
            m_blocks.Remove(removed.grid, removed.parts[i]);
            structure.grid.Remove(uint(index));
        }

        if (!structure.grid.IsEmpty())
            return;

        for (uint i = 0; i < m_structures.size(); ++i) {
            if (m_structures[i] is structure) {
                DestroyStructure(structure);
                m_structures.erase(i);
                return;
            }
        }
    }

    private void Clear()
    {
        for (uint i = 0; i < m_structures.size(); ++i)
            DestroyStructure(m_structures[i]);
        m_structures.clear();
        m_shelter.Clear();
        m_groundChecks.clear();
        m_groundRadii.clear();
        m_falling = BuildDrops();
        m_areFootprintsDirty = true;
        ShaderGlobals::Instance().SetVector("footprintCount", 0.0f, 0.0f, 0.0f, 0.0f);
    }

    private void DestroyStructure(Structure@ structure)
    {
        m_blocks.RemoveGrid(structure.grid.record.id);
        if (structure.object !is null)
            structure.object.Destroy();
        @structure.object = null;
        structure.chunks.clear();
        structure.grid.Clear();
    }

    /// ------------------------------------------ запросы ------------------------------------------

    /// Меняется вместе с постройками и их столкновениями
    uint GetRevision() const
    {
        return m_revision;
    }

    uint GetCount() const
    {
        return m_structures.size();
    }

    Structure@ Get(uint index) const
    {
        return m_structures[index];
    }

    Structure@ Find(uint gridId) const
    {
        for (uint i = 0; i < m_structures.size(); ++i) {
            if (m_structures[i].grid.record.id == gridId)
                return m_structures[i];
        }
        return null;
    }

    /// Постройка, в которую попал луч; null - это не постройка
    Structure@ FindByObject(SceneObject@ object) const
    {
        SceneObject@ parent = object !is null ? object.GetParent() : null;
        if (parent is null)
            return null;

        for (uint i = 0; i < m_structures.size(); ++i) {
            if (m_structures[i].object !is null && cast<GameObject>(parent) is m_structures[i].object)
                return m_structures[i];
        }
        return null;
    }

    /// Тело, постройки которого видит игрок
    String GetBody() const
    {
        return m_body;
    }

    /// Центр детали в мире. false - такой детали нет
    bool GetPartPosition(uint gridId, uint partId, FVector3&out position) const
    {
        Structure@ structure = Find(gridId);
        const int index = structure is null ? -1 : structure.grid.FindPart(partId);
        if (index < 0)
            return false;

        position = structure.ToWorld(GetBodyOrigin(), structure.grid.shapes[uint(index)].position);
        return true;
    }

    FVector3 GetBodyOrigin() const
    {
        return m_system is null ? FVector3::Zero() : m_system.GetReferenceCenter();
    }

    /// Первая земля на луче. Постройки, персонажи и предметы не мешают; изнутри грунт луч не останавливает
    bool CastGround(const FVector3&in origin, const FVector3&in direction, float length, FVector3&out position, FVector3&out normal)
    {
        FVector3 start = origin;
        float remaining = length;
        for (int i = 0; i < 12 && remaining > 0.0f; ++i) {
            Optional<RayCastHit>@ result = RayCast3D::Instance().CastSingle(start, direction, remaining, m_groundLayers);
            if (result is null || !result.hasValue())
                return false;

            RayCastHit@ hit = result.get();
            SceneObject@ object = hit.GetSceneObject();
            if (object !is null && object.GetLayer() == terrainLayer) {
                position = hit.position;
                normal = hit.normal.Normalized();
                return true;
            }

            const float skip = hit.distance + 0.02f;
            start = start + direction * skip;
            remaining -= skip;
        }
        return false;
    }

    /// Есть ли между игроком в точке player и точкой source стена или земля: жар и подписи сквозь них не проходят.
    /// part - деталь постройки grid, в которой сама точка source (печь): она не мешает; 0 - такой нет
    bool HasWallBetween(const FVector3&in player, const FVector3&in source, uint grid, uint part) const
    {
        const float distance = (source - player).Length();
        if (distance < 0.5f)
            return false;

        const FVector3 direction = (source - player) / distance;
        FVector3 start = player + direction * Structures::PLAYER_EDGE;
        float remaining = distance - Structures::PLAYER_EDGE;
        for (int i = 0; i < 6 && remaining > 0.05f; ++i) {
            Optional<RayCastHit>@ result = RayCast3D::Instance().CastSingle(start, direction, remaining, m_anyLayers);
            if (result is null || !result.hasValue())
                return false;

            RayCastHit@ hit = result.get();
            SceneObject@ object = hit.GetSceneObject();
            Structure@ structure = FindByObject(object);
            if (structure !is null) {
                const BuildShape@ shape = structure.grid.FindPartAt(structure.ToGrid(GetBodyOrigin(), hit.position + direction * 0.01f));
                return shape is null || structure.grid.record.id != grid || structure.grid.record.parts[shape.index].id != part;
            }
            if (object !is null && object.GetLayer() == terrainLayer)
                return true;

            const float skip = hit.distance + 0.05f;
            start = start + direction * skip;
            remaining -= skip;
        }
        return false;
    }

    /// Стоит ли деталь на земле: земля не ниже её низа больше чем на GROUND_GAP. Лучи идут сверху вниз и начинаются выше
    /// детали: та, что целиком в грунте, тоже стоит на нём
    bool IsGrounded(const FVector3&in position, const Quaternion&in rotation, const BuildShape@ shape)
    {
        const FVector3 origin = GetBodyOrigin() + position;
        const FVector3 up = rotation * FVector3(0.0f, 1.0f, 0.0f);
        const float bottom = float(shape.minY) * BuildMath::UNIT;
        const float rise = float(shape.maxY - shape.minY) * BuildMath::UNIT + 3.0f;

        for (int i = 0; i < 5; ++i) {
            const float alongX = i == 0 ? 0.5f : (i < 3 ? 0.1f : 0.9f);
            const float alongZ = i == 0 ? 0.5f : (i % 2 == 1 ? 0.1f : 0.9f);
            const FVector3 local = FVector3(
                (float(shape.minX) + float(shape.maxX - shape.minX) * alongX) * BuildMath::UNIT, bottom,
                (float(shape.minZ) + float(shape.maxZ - shape.minZ) * alongZ) * BuildMath::UNIT);

            FVector3 ground;
            FVector3 normal;
            if (CastGround(origin + rotation * local + up * rise, -up, rise + Structures::GROUND_GAP, ground, normal))
                return true;
        }
        return false;
    }

    /// ------------------------------------------ грунт и обломки ------------------------------------------

    void CheckGround(const FVector3&in position, float radius)
    {
        if (m_structures.size() == 0)
            return;

        m_groundChecks.pushBack(position);
        m_groundRadii.pushBack(radius);
        m_groundTimer = groundCheckDelay;
    }

    /// Правки идут подряд: проверка одна, когда игрок перестал копать
    private void UpdateGroundChecks(float dt)
    {
        if (m_groundChecks.size() == 0)
            return;

        m_groundTimer -= dt;
        if (m_groundTimer > 0.0f)
            return;

        bool isGroundReady = true;
        for (uint i = 0; i < m_structures.size(); ++i)
            isGroundReady = ReportGround(m_structures[i]) && isGroundReady;

        if (!isGroundReady) {
            m_groundTimer = retryDelay;
            return;
        }
        m_groundChecks.clear();
        m_groundRadii.clear();
    }

    /// false - под какой-то деталью земли не видно совсем: её коллизия ещё строится, такие детали опоры не теряют
    private bool ReportGround(Structure@ structure)
    {
        BuildGroundReport report;
        report.grid = structure.grid.record.id;
        bool isGroundReady = true;

        for (uint i = 0; i < structure.grid.record.parts.size(); ++i) {
            const BuildShape@ shape = structure.grid.shapes[i];
            const FVector3 position = structure.grid.GetBodyPosition(shape);
            if (!IsNearGroundCheck(position))
                continue;

            const bool isGrounded = IsGrounded(structure.grid.record.position, structure.grid.record.rotation, shape);
            if (isGrounded == shape.isGrounded)
                continue;

            if (isGrounded)
                report.grounded.pushBack(structure.grid.record.parts[i].id);
            else if (HasGroundBelow(position))
                report.hanging.pushBack(structure.grid.record.parts[i].id);
            else
                isGroundReady = false;
        }

        SerializedValue data;
        if ((report.grounded.size() > 0 || report.hanging.size() > 0) && data.Store(report))
            Session::client.Send(data);
        return isGroundReady;
    }

    private bool HasGroundBelow(const FVector3&in position)
    {
        const FVector3 up = position.Normalized();
        FVector3 ground;
        FVector3 normal;
        return CastGround(GetBodyOrigin() + position + up * 3.0f, -up, groundSearch, ground, normal);
    }

    private bool IsNearGroundCheck(const FVector3&in position) const
    {
        for (uint i = 0; i < m_groundChecks.size(); ++i) {
            if ((m_groundChecks[i] - position).Length() < m_groundRadii[i] + 2.5f)
                return true;
        }
        return false;
    }

    /// Обломки, под которыми земля пока не видна, ждут её в m_falling
    private void UpdateFalling(float dt)
    {
        if (m_falling.items.size() == 0)
            return;

        m_fallTimer -= dt;
        if (m_fallTimer > 0.0f)
            return;
        m_fallTimer = retryDelay;

        BuildDropsCommand command;
        command.drops.body = m_body;
        const FVector3 origin = GetBodyOrigin();

        for (uint i = m_falling.items.size(); i > 0; --i) {
            const FVector3 position = m_falling.positions[i - 1];
            const FVector3 up = position.Normalized();
            /// стопки одной детали - рядом, а не одна в другой
            const FVector3 side = up.Cross(FVector3(0.3f, 0.2f, 0.93f)).Normalized();
            const FVector3 point = origin + position + side * (0.3f * float(i % 3)) + up.Cross(side) * (0.25f * float(i % 2));

            FVector3 ground;
            FVector3 normal;
            if (!CastGround(point + up, -up, groundSearch, ground, normal))
                continue;

            command.drops.items.pushBack(m_falling.items[i - 1]);
            command.drops.counts.pushBack(m_falling.counts[i - 1]);
            command.drops.data.pushBack(m_falling.data[i - 1]);
            command.drops.positions.pushBack(ground - origin);
            command.drops.ups.pushBack(normal);
            m_falling.items.erase(i - 1);
            m_falling.counts.erase(i - 1);
            m_falling.data.erase(i - 1);
            m_falling.positions.erase(i - 1);
        }

        SerializedValue data;
        if (command.drops.items.size() > 0 && data.Store(command))
            Session::client.Send(data);
    }

    /// ------------------------------------------ вид ------------------------------------------

    private int GetChunkIndex(int min, int max) const
    {
        return BuildMath::FloorDiv((min + max) / 2, BuildMath::CELL * Structures::CHUNK_CELLS);
    }

    /// Кусок, в котором центр детали
    private StructureChunk@ GetChunk(Structure@ structure, const BuildShape@ shape)
    {
        const int x = GetChunkIndex(shape.minX, shape.maxX);
        const int y = GetChunkIndex(shape.minY, shape.maxY);
        const int z = GetChunkIndex(shape.minZ, shape.maxZ);

        for (uint i = 0; i < structure.chunks.size(); ++i) {
            if (structure.chunks[i].x == x && structure.chunks[i].y == y && structure.chunks[i].z == z)
                return structure.chunks[i];
        }

        StructureChunk@ chunk = StructureChunk();
        chunk.x = x;
        chunk.y = y;
        chunk.z = z;
        chunk.visualMeshes.resize(BuildParts::visualsCount);
        chunk.visualModels.resize(BuildParts::visualsCount);
        for (uint i = 0; i < BuildParts::visualsCount; ++i)
            chunk.visualMeshes[i] = -1;
        structure.chunks.pushBack(chunk);
        return chunk;
    }

    private bool CreateObjects(Structure@ structure, StructureChunk@ chunk)
    {
        if (structure.object is null) {
            CelestialBody@ body = m_system is null ? null : m_system.referenceBody.get();
            GameObject@ surface = body is null ? null : body.surface.get();
            if (surface is null)
                return false;

            /// вид, оставшийся от экземпляра скрипта до перезагрузки: хендл на него потерян
            const String name = "Structure " + structure.grid.record.id;
            GameObject@ stale = surface.GetOrCreateChild(name);
            if (stale !is null)
                stale.Destroy();

            @structure.object = surface.CreateChild(name);
            structure.object.GetTransform().SetTranslation(structure.grid.record.position);
            structure.object.GetTransform().SetQuaternion(structure.grid.record.rotation);
        }

        if (chunk.object !is null)
            return true;

        @chunk.object = Items::InstanceChild(gameObject.GetScene(), chunkPrefab, structure.object, "");
        if (chunk.object is null)
            return false;

        chunk.object.SetTag(structureTag);
        return chunk.object.GetComponent(@chunk.shape);
    }

    private void BuildChunk(Structure@ structure, StructureChunk@ chunk)
    {
        chunk.isDirty = false;
        chunk.hasFootprint = false;
        m_areFootprintsDirty = true;
        if (!CreateObjects(structure, chunk))
            return;

        for (uint i = 0; i < chunk.meshes.size(); ++i) {
            chunk.meshes[i].Clear();
            chunk.counts[i] = 0;
        }

        for (uint i = 0; i < chunk.leaves.size(); ++i)
            chunk.leaves[i].isUsed = false;

        Vector<AABB> boxes;
        for (uint i = 0; i < chunk.shapes.size(); ++i) {
            const BuildShape@ shape = chunk.shapes[i];
            for (uint j = 0; j < shape.boxes.size(); ++j)
                boxes.pushBack(shape.boxes[j]);

            if (shape.isGrounded && shape.maxX > shape.minX && shape.maxZ > shape.minZ)
                chunk.AddFootprint(shape);
            AddVisuals(chunk, shape, structure.grid.record.parts[shape.index]);
        }

        for (uint i = chunk.leaves.size(); i > 0; --i) {
            if (chunk.leaves[i - 1].isUsed)
                continue;
            chunk.leaves[i - 1].object.Destroy();
            chunk.leaves.erase(i - 1);
        }

        if (boxes.size() == 0) {
            chunk.object.Destroy();
            @chunk.object = null;
            @chunk.shape = null;
            chunk.leaves.clear();
            chunk.materials.clear();
            chunk.meshes.clear();
            chunk.meshObjects.clear();
            chunk.counts.clear();
            for (uint i = 0; i < chunk.visualMeshes.size(); ++i)
                chunk.visualMeshes[i] = -1;
            return;
        }

        chunk.shape.SetBoxes(boxes);

        for (uint i = 0; i < chunk.meshes.size(); ++i) {
            chunk.meshObjects[i].SetEnabled(chunk.counts[i] > 0);
            if (chunk.counts[i] > 0)
                chunk.meshes[i].Build();
        }
    }

    private void AddVisuals(StructureChunk@ chunk, const BuildShape@ shape, const BuildPart&in part)
    {
        const BuildPartDefinition@ definition = shape.definition;
        const float progress = float(part.installed) / float(definition.total) + 0.001f;
        const bool isAnimated = !definition.leafAnimation.empty();
        bool hasLeaf = false;

        for (uint i = 0; i < definition.visuals.size(); ++i) {
            if (progress < definition.visuals[i].from) {
                const uint ghost = GetMesh(chunk, unfinishedMaterial);
                ++chunk.counts[ghost];
                chunk.meshes[ghost].AddMesh(chunk.meshes[ghost].GetModel(Path(definition.visuals[i].model)), 0, shape.position, shape.orientation);
                continue;
            }

            if (isAnimated && definition.visuals[i].isLeaf) {
                hasLeaf = true;
                continue;
            }

            const uint visual = definition.visuals[i].index;
            if (chunk.visualMeshes[visual] < 0) {
                chunk.visualMeshes[visual] = int(GetMesh(chunk, definition.visuals[i].material));
                chunk.visualModels[visual] = chunk.meshes[uint(chunk.visualMeshes[visual])].GetModel(Path(definition.visuals[i].model));
            }

            const uint mesh = uint(chunk.visualMeshes[visual]);
            ++chunk.counts[mesh];

            if (!part.isOpen || !definition.visuals[i].isLeaf) {
                chunk.meshes[mesh].AddMesh(chunk.visualModels[visual], 0, shape.position, shape.orientation);
                continue;
            }

            /// створка повёрнута на четверть оборота вокруг петли, крышка откинута назад чуть дальше
            const Quaternion turn = definition.hasLid ? Quaternion(0.766f, 0.0f, 0.0f, 0.6428f) : BuildMath::GetQuaternion(3);
            const Quaternion leaf = shape.orientation * turn;
            const FVector3 hinge = GetHinge(definition);
            chunk.meshes[mesh].AddMesh(chunk.visualModels[visual], 0, shape.position + shape.orientation * hinge - leaf * hinge, leaf);
        }

        if (hasLeaf)
            UpdateLeaf(chunk, shape, part, progress);
    }

    private FVector3 GetHinge(const BuildPartDefinition@ definition) const
    {
        return definition.hasLid ? definition.lid : FVector3(definition.hinge, 0.0f, 0.0f);
    }

    private void UpdateLeaf(StructureChunk@ chunk, const BuildShape@ shape, const BuildPart&in part, float progress)
    {
        const int look = shape.definition.GetLook(part.installed, false);
        StructureLeaf@ leaf;
        for (uint i = 0; i < chunk.leaves.size(); ++i) {
            if (chunk.leaves[i].part == part.id) {
                @leaf = chunk.leaves[i];
                break;
            }
        }

        if (leaf !is null && leaf.look != look) {
            leaf.object.Destroy();
            @leaf.object = null;
        }

        if (leaf is null) {
            @leaf = StructureLeaf();
            leaf.part = part.id;
            chunk.leaves.pushBack(leaf);
        }

        leaf.isUsed = true;
        if (leaf.object is null) {
            leaf.look = look;
            leaf.isOpen = part.isOpen;
            CreateLeaf(chunk, shape, leaf, progress);
            return;
        }

        if (leaf.isOpen != part.isOpen) {
            leaf.isOpen = part.isOpen;
            if (leaf.animator !is null)
                leaf.animator.speed = leaf.isOpen ? 1.0f : -1.0f;
        }
    }

    private void CreateLeaf(StructureChunk@ chunk, const BuildShape@ shape, StructureLeaf@ leaf, float progress)
    {
        const BuildPartDefinition@ definition = shape.definition;
        const FVector3 hinge = GetHinge(definition);

        @leaf.object = chunk.object.CreateChild("Leaf");
        leaf.object.GetTransform().SetTranslation(shape.position + shape.orientation * hinge);
        leaf.object.GetTransform().SetQuaternion(shape.orientation);
        GameObject@ pivot = leaf.object.CreateChild("Hinge");
        @leaf.hinge = pivot.GetTransform();

        for (uint i = 0; i < definition.visuals.size(); ++i) {
            if (!definition.visuals[i].isLeaf || progress < definition.visuals[i].from)
                continue;

            GameObject@ visual = pivot.CreateChild("Visual");
            visual.GetTransform().SetTranslation(hinge * -1.0f);
            Mesh3D@ mesh = cast<Mesh3D@>(visual.GetOrCreateComponent("Mesh3D"));
            mesh.meshPath = Path(definition.visuals[i].model);
            mesh.SetMaterial(Path(definition.visuals[i].material));
            mesh.castShadows = true;
        }

        @leaf.animator = cast<Animator@>(leaf.object.GetOrCreateComponent("Animator"));
        if (leaf.animator is null)
            return;
        leaf.animator.SetClip(Path(definition.leafAnimation));
        leaf.animator.SetClipNormalizedTime(leaf.isOpen ? 1.0f : 0.0f);
        leaf.animator.speed = leaf.isOpen ? 1.0f : -1.0f;
    }

    private uint GetMesh(StructureChunk@ chunk, const String&in material)
    {
        for (uint i = 0; i < chunk.materials.size(); ++i) {
            if (chunk.materials[i] == material)
                return i;
        }

        GameObject@ object = chunk.object.CreateChild("Mesh");
        ProceduralMesh@ mesh = cast<ProceduralMesh@>(object.GetOrCreateComponent("ProceduralMesh"));
        mesh.SetMaterial(Path(material));
        mesh.castShadows = !(material == unfinishedMaterial);

        chunk.materials.pushBack(material);
        chunk.counts.pushBack(0);
        chunk.meshObjects.pushBack(object);
        chunk.meshes.pushBack(cast<MeshCombiner@>(object.GetOrCreateComponent("MeshCombiner")));
        return chunk.meshes.size() - 1;
    }

    /// ------------------------------------------ трава под полом ------------------------------------------

    /// Ближайшие к игроку площадки - в шейдер травы: их больше, чем помещается, только в большом посёлке
    private void UpdateFootprints(float dt)
    {
        const uint itemsCount = PlayerItems::local !is null ? PlayerItems::local.GetWorldItemsCount() : 0;
        if (itemsCount != m_footprintsItems) {
            m_footprintsItems = itemsCount;
            m_areFootprintsDirty = true;
        }

        /// на ходу набор растений меняется почти каждый кадр, и чаще всего вдали от игрока
        m_footprintsTimer -= dt;
        if (m_footprintsTimer <= 0.0f) {
            m_footprintsTimer = footprintsInterval;
            const uint64 plants = TerrainObjectsNetwork::local !is null ? TerrainObjectsNetwork::local.GetInstancesRevision() : 0;
            if (plants != m_footprintsPlants) {
                m_footprintsPlants = plants;
                m_areFootprintsDirty = true;
            }
        }

        const FVector3 player = gameObject.GetTransform().GetGlobalTranslation() - GetBodyOrigin();
        if (!m_areFootprintsDirty && (player - m_footprintsPlayer).Length() < 5.0f)
            return;

        m_areFootprintsDirty = false;
        m_footprintsPlayer = player;

        StructureFootprints footprints;
        if (PlayerItems::local !is null)
            PlayerItems::local.CollectFootprints(footprints, player);
        if (TerrainObjectsNetwork::local !is null)
            TerrainObjectsNetwork::local.CollectFootprints(footprints, player);

        for (uint i = 0; i < m_structures.size(); ++i) {
            const BuildGridRecord@ record = m_structures[i].grid.record;
            for (uint j = 0; j < m_structures[i].chunks.size(); ++j) {
                const StructureChunk@ chunk = m_structures[i].chunks[j];
                if (!chunk.hasFootprint)
                    continue;

                const FVector3 center = record.position + record.rotation * ((chunk.footprintMin + chunk.footprintMax) * 0.5f);
                const FVector3 half = (chunk.footprintMax - chunk.footprintMin) * 0.5f;
                footprints.Add(center, record.rotation, half.x, half.z, (center - player).Length());
            }
        }

        footprints.Apply();
    }

    /// ------------------------------------------ консоль ------------------------------------------

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!(command == "structures"))
            return false;

        output = "structures: " + m_structures.size();
        for (uint i = 0; i < m_structures.size(); ++i) {
            BuildGrid@ grid = m_structures[i].grid;
            uint unfinished = 0;
            uint grounded = 0;
            float weakest = 1000.0f;
            for (uint j = 0; j < grid.shapes.size(); ++j) {
                unfinished += grid.record.parts[j].installed < grid.shapes[j].definition.total ? 1 : 0;
                grounded += grid.record.parts[j].isGrounded ? 1 : 0;
                weakest = Math::Min(weakest, grid.shapes[j].support);
            }
            output += "\n" + grid.record.id + ": parts " + grid.record.parts.size() + ", unfinished " + unfinished + ", on the ground " + grounded
                + ", weakest support " + String::FromFloat(weakest, 0);

            for (uint j = 0; j < m_structures[i].chunks.size(); ++j) {
                const StructureChunk@ chunk = m_structures[i].chunks[j];
                for (uint k = 0; k < chunk.leaves.size(); ++k) {
                    const FVector3 angles = chunk.leaves[k].hinge.GetRotation();
                    const float angle = Math::Max(Math::Abs(angles.x), Math::Max(Math::Abs(angles.y), Math::Abs(angles.z)));
                    output += ", leaf " + chunk.leaves[k].part + " at " + String::FromFloat(angle, 0);
                }
            }

            const FVector3 player = m_structures[i].ToGrid(GetBodyOrigin(), gameObject.GetTransform().GetGlobalTranslation());
            output += ", player at " + String::FromFloat(player.x, 2) + " " + String::FromFloat(player.y, 2) + " " + String::FromFloat(player.z, 2);
        }
        return true;
    }
}
