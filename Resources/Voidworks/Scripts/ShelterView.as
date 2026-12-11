/// Укрытие своего игрока: помещение, в котором он стоит (Rooms.as), воздух в нём и защита от ветра. Принадлежит
/// StructuresView, пользуется им PlayerVitals.
/// Воздух помещения теплее улицы настолько, насколько печи и костры внутри перекрывают потери стен и щелей. Он
/// пересчитывается заново по состоянию постройки, печей и погоды, поэтому одинаков у всех игроков, не передаётся и не
/// сохраняется. Инерцию дают стенки печи (Blocks.as).
/// Вне помещения ветер ослабляют преграды вокруг: стены, скалы, капсула.
/// Консоль: shelter.

namespace Shelter
{
    /// Выставляет StructuresView каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    ShelterView@ local;

    bool IsIndoors()
    {
        return local !is null && local.IsIndoors();
    }

    /// На сколько градусов воздух вокруг игрока теплее улицы
    float GetWarmth()
    {
        return local !is null ? local.GetWarmth() : 0.0f;
    }

    /// Какая доля ветра доходит до игрока
    float GetWindShare()
    {
        return local !is null ? local.GetWindShare() : 1.0f;
    }

    /// Строка для строителя, пусто - игрок снаружи
    String GetDescription()
    {
        return local !is null ? local.GetDescription() : "";
    }
}

class ShelterView : IConsoleCommandHandler
{
    /// ячеек за кадр: поиск в большом доме длится несколько кадров
    uint cellsPerFrame = 12;
    /// секунды: пересчёт воздуха и ветра; повторный поиск, потому что грунт и дом рядом могли измениться
    float updateInterval = 0.5f;
    float searchInterval = 6.0f;

    /// единиц потерь, которые покрывает градус жара предмета или печи (heat)
    float heatPower = 27.0f;
    /// сам игрок тоже греет
    float bodyPower = 40.0f;
    /// щели: потери на единицу airLeak в безветрие и при каком ветре (м/с) к ним добавляется единица
    float calmDraft = 0.4f;
    float windDraft = 6.0f;
    /// к этому теплу (градусы) помещение приближается, сколько ни топи
    float maxWarmth = 40.0f;

    /// ветер внутри: доля на единицу airLeak, не больше maxIndoorWind
    float windPerLeak = 0.025f;
    float maxIndoorWind = 0.6f;
    /// дальше преграда от ветра не спасает, м
    float windbreakDistance = 5.0f;
    /// реже о входе в дом не сообщается, с
    float noticeInterval = 30.0f;

    private StructuresView@ m_structures;
    private RoomScan@ m_scan;
    private Room@ m_room;
    /// ячейка, из которой начат последний поиск, и постройки на тот момент
    private int64 m_scanKey = 0;
    private uint m_scanGrid = 0;
    private uint m_scanRevision = 0;
    private float m_searchTimer = 0.0f;
    /// где дыра, если поиск вышел наружу
    private bool m_hasHole = false;
    private int m_holeDirection = -1;
    private FVector3 m_holePosition;

    private float m_updateTimer = 0.0f;
    private float m_warmth = 0.0f;
    private float m_windShare = 1.0f;
    private String m_description;
    private float m_noticeTimer = 0.0f;

    private LayerMask m_anyLayers;

    void Init(StructuresView@ structures)
    {
        @m_structures = structures;
        @Shelter::local = this;
        ConsoleCommands::Register("shelter", "shelter", "the room around the player: cells, losses, warmth, wind", this);
    }

    void Shutdown()
    {
        ConsoleCommands::Unregister(this);
        Clear();
        @m_structures = null;
        if (Shelter::local is this)
            @Shelter::local = null;
    }

    void Clear()
    {
        @m_scan = null;
        @m_room = null;
        m_scanGrid = 0;
        m_hasHole = false;
        m_warmth = 0.0f;
        m_windShare = 1.0f;
        m_description = "";
    }

    bool IsIndoors() const
    {
        return m_room !is null;
    }

    float GetWarmth() const
    {
        return m_warmth;
    }

    float GetWindShare() const
    {
        return m_windShare;
    }

    String GetDescription() const
    {
        return m_description;
    }

    void Update(float dt, const FVector3&in player)
    {
        @Shelter::local = this;

        m_searchTimer -= dt;
        m_updateTimer -= dt;
        m_noticeTimer -= dt;

        const bool wasIndoors = m_room !is null;
        Search(player, cellsPerFrame);
        const bool isEntered = !wasIndoors && m_room !is null;

        if (m_updateTimer > 0.0f && wasIndoors == (m_room !is null))
            return;

        m_updateTimer = updateInterval;
        UpdateAir(player);
        if (isEntered)
            NotifyEntered();
    }

    /// ------------------------------------------ помещение ------------------------------------------

    private IVector3 GetCell(const FVector3&in point) const
    {
        const float size = float(BuildMath::CELL) * BuildMath::UNIT;
        return BuildMath::MakePoint(int(Math::Round(point.x / size - 0.5f)), int(Math::Round(point.y / size - 0.5f)), int(Math::Round(point.z / size - 0.5f)));
    }

    /// Постройка, в границах которой стоит игрок; null - он снаружи
    private Structure@ FindStructure(const FVector3&in player, IVector3&out cell) const
    {
        const FVector3 origin = m_structures.GetBodyOrigin();
        for (uint i = 0; i < m_structures.GetCount(); ++i) {
            Structure@ structure = m_structures.Get(i);
            if (structure.grid.IsEmpty())
                continue;

            cell = GetCell(structure.ToGrid(origin, player));
            if (structure.grid.IsCellInside(cell.x, cell.y, cell.z))
                return structure;
        }
        return null;
    }

    private void Search(const FVector3&in player, uint count)
    {
        IVector3 cell;
        Structure@ structure = FindStructure(player, cell);
        if (structure is null) {
            @m_scan = null;
            @m_room = null;
            m_scanGrid = 0;
            m_hasHole = false;
            return;
        }

        const uint grid = structure.grid.record.id;
        const int64 key = structure.grid.GetCellKey(cell.x, cell.y, cell.z);
        const bool isInRoom = m_room !is null && m_room.grid == grid && m_room.Contains(key);
        if (!isInRoom)
            @m_room = null;

        const bool isMoved = !isInRoom && (m_scanGrid != grid || m_scanKey != key);
        if (isMoved || m_scanRevision != m_structures.GetRevision() || m_searchTimer <= 0.0f) {
            @m_scan = RoomScan();
            m_scan.Start(m_structures, structure, cell);
            m_scanGrid = grid;
            m_scanKey = key;
            m_scanRevision = m_structures.GetRevision();
            m_searchTimer = searchInterval;
        }

        if (m_scan is null || !m_scan.Advance(count))
            return;

        @m_room = m_scan.GetRoom();
        m_hasHole = m_scan.GetHoleDirection() >= 0;
        if (m_hasHole) {
            m_holeDirection = m_scan.GetHoleDirection();
            m_holePosition = m_scan.GetHolePosition();
        }
        @m_scan = null;
    }

    /// ------------------------------------------ воздух ------------------------------------------

    private void UpdateAir(const FVector3&in player)
    {
        m_warmth = m_room !is null ? CountWarmth() : 0.0f;
        m_windShare = m_room !is null ? Math::Min(m_room.airLeak * windPerLeak, maxIndoorWind) : CountWindShare(player);
        m_description = Describe(player);
    }

    private float GetDraftLoss() const
    {
        return m_room.airLeak * (calmDraft + (LocalWeather::isValid ? LocalWeather::wind / windDraft : 0.0f));
    }

    private float GetRoomHeat() const
    {
        Structure@ structure = m_structures.Find(m_room.grid);
        float heat = Blocks::local !is null ? Blocks::local.GetRoomHeat(m_room) : 0.0f;
        if (PlayerItems::local !is null && structure !is null)
            heat += PlayerItems::local.GetRoomHeat(this, structure);
        return heat;
    }

    private float CountWarmth() const
    {
        const float warmth = (GetRoomHeat() * heatPower + bodyPower) / Math::Max(m_room.heatLoss + GetDraftLoss(), 1.0f);
        const float share = warmth / maxWarmth;
        return warmth / Math::Sqrt(1.0f + share * share);
    }

    /// Точка мира в помещении игрока; structure - его постройка
    bool IsInRoom(const Structure@ structure, const FVector3&in point) const
    {
        if (m_room is null)
            return false;
        const IVector3 cell = GetCell(structure.ToGrid(m_structures.GetBodyOrigin(), point));
        return m_room.Contains(structure.grid.GetCellKey(cell.x, cell.y, cell.z));
    }

    /// Доля сторон, с которых ветру ничто не мешает
    private float CountWindShare(const FVector3&in player) const
    {
        Transform@ transform = m_structures.gameObject.GetTransform();
        const FVector3 right = transform.TransformDirection(FVector3(1.0f, 0.0f, 0.0f));
        const FVector3 forward = transform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));

        const int count = 8;
        int open = 0;
        for (int i = 0; i < count; ++i) {
            const float angle = 6.2831853f * float(i) / float(count);
            if (!IsWindBlocked(player, right * Math::Cos(angle) + forward * Math::Sin(angle)))
                ++open;
        }
        return float(open) / float(count);
    }

    private bool IsWindBlocked(const FVector3&in player, const FVector3&in direction) const
    {
        /// луч начинается у края капсулы игрока
        FVector3 start = player + direction * Structures::PLAYER_EDGE;
        float remaining = windbreakDistance;
        for (int i = 0; i < 4 && remaining > 0.0f; ++i) {
            Optional<RayCastHit>@ result = RayCast3D::Instance().CastSingle(start, direction, remaining, m_anyLayers);
            if (result is null || !result.hasValue())
                return false;

            RayCastHit@ hit = result.get();
            SceneObject@ object = hit.GetSceneObject();
            SceneObject@ root = object !is null ? object.GetRoot() : null;
            if (object is null || (object.GetComponent("NetworkObject") is null && (root is null || root.GetComponent("NetworkObject") is null)))
                return true;

            const float skip = hit.distance + 0.05f;
            start = start + direction * skip;
            remaining -= skip;
        }
        return false;
    }

    /// ------------------------------------------ тексты ------------------------------------------

    /// open - открыта дверь, tight - держит тепло, thin - стены тонкие, drafty - сквозит
    private String GetQuality() const
    {
        if (m_room.hasOpenDoor)
            return "open";
        const float draft = GetDraftLoss();
        if (draft > m_room.heatLoss * 0.7f)
            return "drafty";
        return m_room.heatLoss / Math::Max(float(m_room.facesCount), 1.0f) < 0.4f ? "tight" : "thin";
    }

    private void NotifyEntered()
    {
        if (m_noticeTimer > 0.0f || Vitals::local is null || !LocalWeather::isValid)
            return;

        m_noticeTimer = noticeInterval;
        Vitals::local.Notify(Localization::Get("notice.indoors", "value", "" + int(Math::Round(LocalWeather::temperature + m_warmth)), "quality", GetQuality()));
    }

    private String Describe(const FVector3&in player) const
    {
        if (m_room !is null)
            return Localization::Get("build.room", "cells", "" + m_room.cells.size(), "quality", GetQuality());
        return m_hasHole ? Localization::Get("build.hole", "place", GetHolePlace(), "side", GetHoleSide(player)) : "";
    }

    private String GetHolePlace() const
    {
        if (m_holeDirection == Rooms::UP)
            return "roof";
        return m_holeDirection == Rooms::DOWN ? "floor" : "wall";
    }

    /// С какой стороны от взгляда игрока дыра
    private String GetHoleSide(const FVector3&in player) const
    {
        Structure@ structure = m_structures.Find(m_scanGrid);
        if (structure is null)
            return "near";

        Transform@ transform = m_structures.gameObject.GetTransform();
        const FVector3 offset = structure.ToWorld(m_structures.GetBodyOrigin(), m_holePosition) - player;
        const float right = offset.Dot(transform.TransformDirection(FVector3(1.0f, 0.0f, 0.0f)));
        const float forward = offset.Dot(transform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f)));
        if (Math::Max(Math::Abs(right), Math::Abs(forward)) < 0.6f)
            return "near";
        if (Math::Abs(forward) >= Math::Abs(right))
            return forward > 0.0f ? "ahead" : "behind";
        return right > 0.0f ? "right" : "left";
    }

    /// ------------------------------------------ консоль ------------------------------------------

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!(command == "shelter"))
            return false;

        const FVector3 player = m_structures.gameObject.GetTransform().GetGlobalTranslation();
        m_searchTimer = 0.0f;
        Search(player, Rooms::MAX_CELLS * 2);
        UpdateAir(player);

        if (m_room !is null)
            output = "room: cells " + m_room.cells.size() + ", loss " + String::FromFloat(m_room.heatLoss, 1) + ", leak " + String::FromFloat(m_room.airLeak, 1)
                + ", draft loss " + String::FromFloat(GetDraftLoss(), 1) + ", heat " + String::FromFloat(GetRoomHeat(), 1) + ", furnaces "
                + m_room.furnaces.size() + ", quality " + GetQuality();
        else
            output = m_hasHole ? "open: hole in the " + GetHolePlace() + ", " + GetHoleSide(player) : "outside";

        output += ", warmth +" + String::FromFloat(m_warmth, 1) + ", wind " + int(m_windShare * 100.0f + 0.5f) + "%";
        return true;
    }
}
