/// Помещения: ячейки постройки, из которых нельзя выйти наружу. Поиск идёт заливкой от ячейки игрока через грани, не
/// закрытые достроенными деталями (Parts.json: heatLoss) или грунтом. Заливка вышла за границы постройки - помещения нет,
/// зато известна дыра, через которую она вышла.
/// Что помещение теряет, зависит от его граней: heatLoss - тепло сквозь деталь, airLeak - щели, через них тепло выдувает
/// ветер. У открытой двери вместо airLeak - openLeak.
/// Поиск делится на кадры: RoomScan::Advance.

namespace Rooms
{
    /// больше ячеек - не помещение: такой объём всё равно не прогреть
    const uint MAX_CELLS = 600;
    /// грань - 4 x 4 плитки со стороной 2 единицы; закрытых меньше - проход
    const int TILES = 4;
    const int MIN_CLOSED_TILES = 8;
    /// щели грани, у которой не хватает половины
    const float GAP_LEAK = 2.0f;
    const float GROUND_LOSS = 0.1f;
    /// ячейка, из которой по прямой видно столько сторон света и неба, - снаружи
    const int OUTSIDE_VIEWS = 3;

    const int DIRECTIONS = 6;
    const int DOWN = 2;
    const int UP = 3;

    /// 0, 1 - вдоль X, 2, 3 - Y, 4, 5 - Z; чётные - к меньшим координатам
    IVector3 GetDirection(int direction)
    {
        const int sign = direction % 2 == 0 ? -1 : 1;
        const int axis = direction / 2;
        return BuildMath::MakePoint(axis == 0 ? sign : 0, axis == 1 ? sign : 0, axis == 2 ? sign : 0);
    }
}

class Room
{
    uint grid = 0;
    float heatLoss = 0.0f;
    float airLeak = 0.0f;
    uint facesCount = 0;
    bool hasOpenDoor = false;
    /// печи, выходящие в помещение: id деталей
    Vector<uint> furnaces;
    Vector<IVector3> cells;
    private Map<int64, int> m_indices;

    void Add(int64 key, const IVector3&in cell)
    {
        m_indices.set(key, int(cells.size()));
        cells.pushBack(cell);
    }

    bool Contains(int64 key) const
    {
        return m_indices.contains(key);
    }
}

/// Чем закрыта грань ячейки
class RoomFace
{
    int tiles = 0;
    float heatLoss = 0.0f;
    float airLeak = 0.0f;
    /// печь стоит прямо за гранью, стены между ними нет
    uint furnace = 0;
    bool hasOpenDoor = false;

    bool IsClosed() const
    {
        return tiles >= Rooms::MIN_CLOSED_TILES;
    }
}

class RoomScan
{
    private StructuresView@ m_structures;
    private Structure@ m_structure;
    private Room@ m_room = Room();
    private bool m_isFinished = false;

    /// из какой ячейки пришла заливка
    private Vector<int> m_parents;
    private uint m_next = 0;

    /// закрытые грани; за гранью может оказаться то же помещение, поэтому потери считаются в конце
    private Vector<int64> m_faceNeighbors;
    private Vector<float> m_faceLosses;
    private Vector<float> m_faceLeaks;

    private Vector<BuildShape@> m_near;
    private RoomFace m_face;

    /// дыра: ячейка помещения и направление из неё; -1 - нет
    private IVector3 m_holeCell;
    private int m_holeDirection = -1;

    /// cell - ячейка игрока
    void Start(StructuresView@ structures, Structure@ structure, const IVector3&in cell)
    {
        @m_structures = structures;
        @m_structure = structure;
        m_room.grid = structure.grid.record.id;
        AddCell(cell, -1);
    }

    bool IsFinished() const
    {
        return m_isFinished;
    }

    /// null - помещения нет
    Room@ GetRoom() const
    {
        return m_room;
    }

    /// Куда смотрит дыра (Rooms::GetDirection), -1 - её нет или игрок и так снаружи
    int GetHoleDirection() const
    {
        return m_holeDirection;
    }

    /// Центр дыры в осях сетки, метры
    FVector3 GetHolePosition() const
    {
        const IVector3 direction = Rooms::GetDirection(m_holeDirection);
        return (BuildMath::ToVector(m_holeCell) + FVector3(0.5f, 0.5f, 0.5f) + BuildMath::ToVector(direction) * 0.5f) * GetCellSize();
    }

    private float GetCellSize() const
    {
        return float(BuildMath::CELL) * BuildMath::UNIT;
    }

    /// Обойти не больше count ячеек. true - поиск закончен
    bool Advance(uint count)
    {
        for (uint i = 0; i < count && !m_isFinished; ++i) {
            if (m_next >= m_room.cells.size())
                Complete();
            else
                Visit(m_next++);
        }
        return m_isFinished;
    }

    private void AddCell(const IVector3&in cell, int parent)
    {
        m_room.Add(m_structure.grid.GetCellKey(cell.x, cell.y, cell.z), cell);
        m_parents.pushBack(parent);
    }

    private void Visit(uint index)
    {
        const IVector3 cell = m_room.cells[index];
        m_structure.grid.CollectCell(cell.x, cell.y, cell.z, m_near);

        for (int direction = 0; direction < Rooms::DIRECTIONS; ++direction) {
            const IVector3 neighbor = GetNeighbor(cell, direction);
            const int64 key = m_structure.grid.GetCellKey(neighbor.x, neighbor.y, neighbor.z);
            if (m_room.Contains(key))
                continue;

            MeasureFace(cell, direction);
            if (m_face.IsClosed()) {
                AddFace(key, m_face.heatLoss, m_face.airLeak);
                m_room.hasOpenDoor = m_room.hasOpenDoor || m_face.hasOpenDoor;
                if (m_face.furnace != 0)
                    AddFurnace(m_face.furnace);
                continue;
            }

            if (HasGround(cell, direction)) {
                AddFace(key, Rooms::GROUND_LOSS, 0.0f);
                continue;
            }

            AddCell(neighbor, int(index));
            if (!m_structure.grid.IsCellInside(neighbor.x, neighbor.y, neighbor.z) || m_room.cells.size() > Rooms::MAX_CELLS) {
                FindHole(m_room.cells.size() - 1);
                @m_room = null;
                m_isFinished = true;
                return;
            }
        }
    }

    private void Complete()
    {
        m_isFinished = true;
        for (uint i = 0; i < m_faceNeighbors.size(); ++i) {
            if (m_room.Contains(m_faceNeighbors[i]))
                continue;
            ++m_room.facesCount;
            m_room.heatLoss += m_faceLosses[i];
            m_room.airLeak += m_faceLeaks[i];
        }
    }

    private IVector3 GetNeighbor(const IVector3&in cell, int direction) const
    {
        const IVector3 offset = Rooms::GetDirection(direction);
        return BuildMath::MakePoint(cell.x + offset.x, cell.y + offset.y, cell.z + offset.z);
    }

    private void AddFace(int64 neighbor, float heatLoss, float airLeak)
    {
        m_faceNeighbors.pushBack(neighbor);
        m_faceLosses.pushBack(heatLoss);
        m_faceLeaks.pushBack(airLeak);
    }

    private void AddFurnace(uint part)
    {
        for (uint i = 0; i < m_room.furnaces.size(); ++i) {
            if (m_room.furnaces[i] == part)
                return;
        }
        m_room.furnaces.pushBack(part);
    }

    /// Грунт между центрами ячейки и её соседа
    private bool HasGround(const IVector3&in cell, int direction) const
    {
        const FVector3 center = (BuildMath::ToVector(cell) + FVector3(0.5f, 0.5f, 0.5f)) * GetCellSize();
        FVector3 position;
        FVector3 normal;
        return m_structures.CastGround(m_structure.ToWorld(m_structures.GetBodyOrigin(), center),
            m_structure.grid.record.rotation * BuildMath::ToVector(Rooms::GetDirection(direction)), GetCellSize(), position, normal);
    }

    /// ------------------------------------------ грань ------------------------------------------

    /// Грань ячейки cell - в m_face; детали рядом с ней уже собраны в m_near
    private void MeasureFace(const IVector3&in cell, int direction)
    {
        const IVector3 offset = Rooms::GetDirection(direction);
        uint mask = 0;
        float bestLoss = 1000.0f;
        float bestLeak = 1000.0f;
        uint furnace = 0;
        bool hasThin = false;
        m_face.hasOpenDoor = false;

        for (uint i = 0; i < m_near.size(); ++i) {
            const BuildShape@ shape = m_near[i];
            const BuildPartDefinition@ definition = shape.definition;
            if (definition.heatLoss <= 0.0f)
                continue;

            BuildGrid@ grid = m_structure.grid;
            if (grid.record.parts[shape.index].installed < definition.total)
                continue;

            const uint covered = definition.seals.size() > 0 ? GetSealedTiles(shape, grid.record.parts[shape.index].rotation, cell, offset)
                : GetCoveredTiles(shape, cell, offset);
            if (covered == 0)
                continue;

            const bool isOpen = definition.openLeak > 0.0f && grid.record.parts[shape.index].isOpen;
            m_face.hasOpenDoor = m_face.hasOpenDoor || isOpen;
            mask |= covered;
            bestLoss = Math::Min(bestLoss, definition.heatLoss);
            bestLeak = Math::Min(bestLeak, isOpen ? definition.openLeak : definition.airLeak);
            hasThin = hasThin || shape.dimension < 3;
            if (definition.furnace !is null)
                furnace = grid.record.parts[shape.index].id;
        }

        m_face.tiles = 0;
        for (uint i = 0; i < 16; ++i)
            m_face.tiles += ((mask >> i) & 1) == 1 ? 1 : 0;

        m_face.heatLoss = bestLoss;
        m_face.airLeak = bestLeak + Rooms::GAP_LEAK * float(16 - m_face.tiles) / 8.0f;
        m_face.furnace = hasThin ? 0 : furnace;
    }

    /// Наклонная деталь закрывает свою ячейку только с наружных сторон (BuildPartDefinition::seals)
    private uint GetSealedTiles(const BuildShape@ shape, int rotation, const IVector3&in cell, const IVector3&in offset) const
    {
        const IVector3 own = BuildMath::MakePoint(shape.minX >>> 3, shape.minY >>> 3, shape.minZ >>> 3);
        int sign = 0;
        if (own.x == cell.x && own.y == cell.y && own.z == cell.z)
            sign = 1;
        else if (own.x == cell.x + offset.x && own.y == cell.y + offset.y && own.z == cell.z + offset.z)
            sign = -1;
        if (sign == 0)
            return 0;

        for (uint i = 0; i < shape.definition.seals.size(); ++i) {
            const IVector3 side = BuildMath::Rotate(rotation, shape.definition.seals[i]);
            if (side.x == offset.x * sign && side.y == offset.y * sign && side.z == offset.z * sign)
                return 0xFFFF;
        }
        return 0;
    }

    private uint GetCoveredTiles(const BuildShape@ shape, const IVector3&in cell, const IVector3&in offset) const
    {
        const int lowX = cell.x * BuildMath::CELL;
        const int lowY = cell.y * BuildMath::CELL;
        const int lowZ = cell.z * BuildMath::CELL;

        if (offset.x != 0)
            return IsAtPlane(shape.minX, shape.maxX, offset.x > 0 ? lowX + 8 : lowX)
                ? CombineTiles(GetTiles(shape.minY, shape.maxY, lowY), GetTiles(shape.minZ, shape.maxZ, lowZ)) : 0;
        if (offset.y != 0)
            return IsAtPlane(shape.minY, shape.maxY, offset.y > 0 ? lowY + 8 : lowY)
                ? CombineTiles(GetTiles(shape.minX, shape.maxX, lowX), GetTiles(shape.minZ, shape.maxZ, lowZ)) : 0;
        return IsAtPlane(shape.minZ, shape.maxZ, offset.z > 0 ? lowZ + 8 : lowZ)
            ? CombineTiles(GetTiles(shape.minX, shape.maxX, lowX), GetTiles(shape.minY, shape.maxY, lowY)) : 0;
    }

    /// Тонкая лежит в плоскости грани, толстая - не дальше половины ячейки от неё
    private bool IsAtPlane(int min, int max, int plane) const
    {
        return min == max ? min == plane : min < plane + 4 && max > plane - 4;
    }

    private uint GetTiles(int min, int max, int low) const
    {
        uint tiles = 0;
        for (int i = 0; i < Rooms::TILES; ++i) {
            if (min <= low + i * 2 && max >= low + i * 2 + 2)
                tiles |= uint(1) << uint(i);
        }
        return tiles;
    }

    private uint CombineTiles(uint rows, uint columns) const
    {
        uint tiles = 0;
        for (uint i = 0; i < 4; ++i) {
            if (((rows >> i) & 1) == 1)
                tiles |= columns << (i * 4);
        }
        return tiles;
    }

    /// ------------------------------------------ дыра ------------------------------------------

    /// Первая грань на пути наружу, за которой уже видно небо и стороны света
    private void FindHole(uint last)
    {
        Vector<int> path;
        for (int index = int(last); index >= 0; index = m_parents[uint(index)])
            path.pushBack(index);

        if (path.size() < 2 || CountViews(m_room.cells[0]) >= Rooms::OUTSIDE_VIEWS)
            return;

        uint step = path.size() - 2;
        while (step > 0 && CountViews(m_room.cells[uint(path[step])]) < Rooms::OUTSIDE_VIEWS)
            --step;

        m_holeCell = m_room.cells[uint(path[step + 1])];
        const IVector3 next = m_room.cells[uint(path[step])];
        for (int direction = 0; direction < Rooms::DIRECTIONS; ++direction) {
            const IVector3 neighbor = GetNeighbor(m_holeCell, direction);
            if (neighbor.x == next.x && neighbor.y == next.y && neighbor.z == next.z)
                m_holeDirection = direction;
        }
    }

    /// Сколько сторон, кроме низа, видно из ячейки до края постройки
    private int CountViews(const IVector3&in start)
    {
        int count = 0;
        for (int direction = 0; direction < Rooms::DIRECTIONS; ++direction) {
            if (direction == Rooms::DOWN)
                continue;

            IVector3 cell = start;
            bool isOpen = true;
            while (isOpen && m_structure.grid.IsCellInside(cell.x, cell.y, cell.z)) {
                m_structure.grid.CollectCell(cell.x, cell.y, cell.z, m_near);
                MeasureFace(cell, direction);
                isOpen = !m_face.IsClosed();
                cell = GetNeighbor(cell, direction);
            }
            count += isOpen ? 1 : 0;
        }
        return count;
    }
}
