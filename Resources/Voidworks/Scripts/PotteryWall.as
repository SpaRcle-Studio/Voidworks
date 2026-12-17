/// Форма сосуда из глины (Pottery.as): круглое дно и стенка из колец. У кольца на каждой стороне свой радиус до середины
/// стенки, своя доля высоты и свой шов. Вид - сетка точек (GridMesh): столбец - сечение под одной стороной, от середины дна
/// снаружи через край и внутри обратно. Переписываются только сечения, где что-то изменилось.

namespace PotteryGrid
{
    /// строк сетки: дно снаружи с нижней границей стенки; дно внутри с нею же
    const int BOTTOM_ROWS = 7;
    const int FLOOR_ROWS = 3;
    /// строк на скругление края дна
    const int EDGES = 4;
    /// толщина стенки между жгутами, доля полной
    const float NECK = 0.25f;
    /// повторов текстуры вокруг: целое, иначе на стыке первой и последней стороны виден шов
    const float UV_TURNS = 3.0f;
}

class PotteryRing
{
    Vector<float> radii;
    /// доля высоты кольца: 0 - кольца здесь ещё нет
    Vector<float> fills;
    /// 1 - жгут выпуклый и отделён от соседних, 0 - стенка гладкая
    Vector<float> seams;
    /// сечение кольца под этой стороной ждёт записи
    Vector<int> marks;
}

class PotteryWall
{
    /// менять до Create
    int sides = 64;
    /// строк на кольцо с каждой стороны стенки, чётное: середина кольца попадает на строку
    int steps = 6;
    /// м
    float ringHeight = 0.026f;
    float thickness = 0.016f;
    float uvScale = 4.0f;

    private GameObject@ m_object;
    private GridMesh@ m_mesh;
    private Vector<FVector3> m_directions;
    private Vector<PotteryRing@> m_rings;
    private float m_bottomRadius = 0.0f;
    private float m_bottomThickness = 0.0f;
    /// сумма швов всех сторон всех колец
    private float m_seamSum = 0.0f;
    private bool m_isDirty = false;
    /// ждут записи: номер кольца * sides + сторона
    private Vector<int> m_changed;

    void Create(GameObject@ parent, const String&in name, const String&in material)
    {
        @m_object = parent.CreateChild(name);
        m_object.GetTransform().SetTranslation(FVector3::Zero());

        ProceduralMesh@ mesh;
        m_object.GetOrCreateComponent(@mesh);
        mesh.SetMaterial(Path(material));
        m_object.GetOrCreateComponent(@m_mesh);
        m_mesh.isClosed = true;

        m_rings.clear();
        m_changed.clear();
        m_directions.clear();
        for (int i = 0; i < sides; ++i)
            m_directions.pushBack(Pottery::GetDirection(Pottery::TURN * float(i) / float(sides)));
    }

    GameObject@ GetObject() const
    {
        return m_object;
    }

    void Clear()
    {
        @m_object = null;
        @m_mesh = null;
        m_rings.clear();
        m_changed.clear();
    }

    /// Убирает кольца и задаёт дно, м
    void SetBottom(float radius, float bottomThickness)
    {
        m_rings.clear();
        m_changed.clear();
        m_seamSum = 0.0f;
        m_bottomRadius = radius;
        m_bottomThickness = bottomThickness;
        m_mesh.SetSize(PotteryGrid::BOTTOM_ROWS + PotteryGrid::FLOOR_ROWS, sides + 1);
        for (int i = 0; i < sides; ++i)
            WriteBottom(i);
        m_isDirty = true;
    }

    float GetBottomThickness() const
    {
        return m_bottomThickness;
    }

    float GetBottomRadius() const
    {
        return m_bottomRadius;
    }

    void SetSeam(int ring, float seam)
    {
        PotteryRing@ target = m_rings[uint(ring)];
        for (int i = 0; i < sides; ++i) {
            m_seamSum += seam - target.seams[uint(i)];
            target.seams[uint(i)] = seam;
            MarkAround(ring, i);
        }
    }

    /// Средний шов кольца, 0..1
    float GetRingSeam(int ring) const
    {
        const PotteryRing@ source = m_rings[uint(ring)];
        float sum = 0.0f;
        for (uint i = 0; i < source.seams.size(); ++i)
            sum += source.seams[i];
        return sum / float(sides);
    }

    int GetRingsCount() const
    {
        return int(m_rings.size());
    }

    /// Пустое кольцо поверх последнего
    void AddRing()
    {
        PotteryRing@ ring = PotteryRing();
        for (int i = 0; i < sides; ++i) {
            ring.radii.pushBack(GetSideRadius(GetRingsCount() - 1, i));
            ring.fills.pushBack(0.0f);
            ring.seams.pushBack(1.0f);
            ring.marks.pushBack(0);
        }

        /// обе стороны стенки начинаются с края: пустое кольцо целиком лежит на нём
        const int top = GetRingsCount() * steps;
        m_mesh.InsertRows(GetInnerRow(top), steps);
        m_mesh.InsertRows(GetOuterRow(top), steps);
        m_rings.pushBack(ring);
        m_seamSum += float(sides);
        m_isDirty = true;
    }

    void RemoveRing()
    {
        const int ring = GetRingsCount() - 1;
        if (ring < 0)
            return;

        for (int i = 0; i < sides; ++i) {
            m_seamSum -= m_rings[uint(ring)].seams[uint(i)];
            SetSide(ring, i, m_rings[uint(ring)].radii[uint(i)], 0.0f);
        }
        Flush();
        const int top = ring * steps;
        m_mesh.RemoveRows(GetInnerRow(top + steps), steps);
        m_mesh.RemoveRows(GetOuterRow(top + 1), steps);
        m_rings.erase(uint(ring));
        m_isDirty = true;
    }

    void SetSide(int ring, int side, float radius, float fill)
    {
        PotteryRing@ target = m_rings[uint(ring)];
        const uint index = uint(side);
        const float share = Math::Clamp(fill, 0.0f, 1.0f);
        if (Math::Abs(target.radii[index] - radius) < 0.000001f && Math::Abs(target.fills[index] - share) < 0.000001f)
            return;
        target.radii[index] = radius;
        target.fills[index] = share;
        MarkAround(ring, side);
    }

    /// Радиус стороны кольца, -1 - дна
    float GetSideRadius(int ring, int side) const
    {
        return ring < 0 ? m_bottomRadius : m_rings[uint(ring)].radii[uint(side)];
    }

    /// Радиус под углом angle (радианы)
    float GetRadius(int ring, float angle) const
    {
        if (ring < 0)
            return m_bottomRadius;

        const float position = angle / Pottery::TURN * float(sides) + float(sides) * 2.0f;
        const int first = int(position);
        return Math::Lerp(GetSideRadius(ring, first % sides), GetSideRadius(ring, (first + 1) % sides), position - float(first));
    }

    /// Скачок радиуса между стороной side и предыдущей растягивается на span сторон в обе стороны
    void Blend(int ring, int side, int span)
    {
        const float half = (GetSideRadius(ring, WrapSide(side)) - GetSideRadius(ring, WrapSide(side - 1))) * 0.5f;
        for (int i = 0; i < span; ++i) {
            const float shift = half * (1.0f - float(i) / float(span));
            const int right = WrapSide(side + i);
            const int left = WrapSide(side - 1 - i);
            SetSide(ring, right, GetSideRadius(ring, right) - shift, 1.0f);
            SetSide(ring, left, GetSideRadius(ring, left) + shift, 1.0f);
        }
    }

    /// Убирает швы и мелкие неровности вокруг точки стенки под углом angle на высоте height, до angleSize и heightSize от неё;
    /// amount - доля за раз в самой точке
    void Smooth(float angle, float height, float angleSize, float heightSize, float amount)
    {
        const float sideAngle = Pottery::TURN / float(sides);
        const int middle = int(Math::Round(angle / sideAngle));
        const int reach = int(Math::Min(angleSize / sideAngle, float(sides / 2 - 1)));

        for (int i = 0; i < GetRingsCount(); ++i) {
            const float heightShare = 1.0f - Math::Abs(m_bottomThickness + (float(i) + 0.5f) * ringHeight - height) / heightSize;
            if (heightShare <= 0.0f)
                continue;

            PotteryRing@ ring = m_rings[uint(i)];
            float before = GetSideRadius(i, WrapSide(middle - reach - 1));
            for (int j = -reach; j <= reach; ++j) {
                const int side = WrapSide(middle + j);
                const uint index = uint(side);
                const float radius = ring.radii[index];
                const float share = Math::Min((1.0f - Math::Abs(float(j)) * sideAngle / angleSize) * heightShare * amount, 1.0f);
                if (ring.fills[index] >= 1.0f && share > 0.0f) {
                    const float removed = Math::Min(ring.seams[index], share);
                    ring.seams[index] -= removed;
                    m_seamSum -= removed;
                    ring.radii[index] = Math::Lerp(radius, (before + ring.radii[uint(WrapSide(side + 1))]) * 0.5f, share);
                    MarkAround(i, side);
                }
                before = radius;
            }
        }
    }

    /// Средний радиус кольца
    float GetRingRadius(int ring) const
    {
        const PotteryRing@ source = m_rings[uint(ring)];
        float sum = 0.0f;
        for (uint i = 0; i < source.radii.size(); ++i)
            sum += source.radii[i];
        return sum / float(sides);
    }

    /// Среднеквадратичное отличие кольца от круга среднего радиуса вокруг оси
    float GetRingDeviation(int ring) const
    {
        const PotteryRing@ source = m_rings[uint(ring)];
        const float average = GetRingRadius(ring);
        float sum = 0.0f;
        for (uint i = 0; i < source.radii.size(); ++i)
            sum += (source.radii[i] - average) * (source.radii[i] - average);
        return Math::Sqrt(sum / float(sides));
    }

    /// Объём внутри целого кольца, м3
    float GetRingCapacity(int ring) const
    {
        const PotteryRing@ source = m_rings[uint(ring)];
        float sum = 0.0f;
        for (uint i = 0; i < source.radii.size(); ++i) {
            const float radius = Math::Max(source.radii[i] - thickness * 0.5f, 0.0f);
            sum += radius * radius;
        }
        return sum / float(sides) * Pottery::TURN * 0.5f * ringHeight;
    }

    /// Средний шов колец, 0..1
    float GetSeam() const
    {
        return m_rings.size() > 0 ? m_seamSum / float(GetRingsCount() * sides) : 1.0f;
    }

    /// Записывает изменившееся в меш
    void Build()
    {
        Flush();
        if (!m_isDirty)
            return;
        m_isDirty = false;
        m_mesh.Build();
    }

    /// ------------------------------------------ сетка ------------------------------------------

    private int WrapSide(int side) const
    {
        return ((side % sides) + sides) % sides;
    }

    /// Строка стенки снаружи: step - сколько строк от дна вверх
    private int GetOuterRow(int step) const
    {
        return PotteryGrid::BOTTOM_ROWS - 1 + step;
    }

    private int GetInnerRow(int step) const
    {
        return PotteryGrid::BOTTOM_ROWS + GetRingsCount() * steps * 2 - step;
    }

    /// Граница с соседним кольцом общая: меняются и их сечения
    private void MarkAround(int ring, int side)
    {
        m_isDirty = true;
        for (int i = ring - 1; i <= ring + 1; ++i) {
            if (i < 0 || i >= GetRingsCount() || m_rings[uint(i)].marks[uint(side)] != 0)
                continue;
            m_rings[uint(i)].marks[uint(side)] = 1;
            m_changed.pushBack(i * sides + side);
        }
    }

    private void Flush()
    {
        for (uint i = 0; i < m_changed.size(); ++i) {
            const int ring = m_changed[i] / sides;
            const int side = m_changed[i] % sides;
            m_rings[uint(ring)].marks[uint(side)] = 0;
            WriteRing(ring, side);
        }
        m_changed.clear();
    }

    /// Первый столбец повторяется последним
    private void Write(int row, int side, float radius, float height, float v)
    {
        const FVector3 point = m_directions[uint(side)] * radius + FVector3(0.0f, height, 0.0f);
        m_mesh.SetPoint(row, side, point, FVector2(PotteryGrid::UV_TURNS * float(side) / float(sides), v));
        if (side == 0)
            m_mesh.SetPoint(row, sides, point, FVector2(PotteryGrid::UV_TURNS, v));
    }

    /// Круги дна текстурируются сверху: развёртка стенки сошлась бы в середине в точку
    private void WriteDisk(int row, int side, float radius, float height)
    {
        const FVector3 point = m_directions[uint(side)] * radius + FVector3(0.0f, height, 0.0f);
        const FVector2 uv = FVector2(point.x * uvScale, point.z * uvScale);
        m_mesh.SetPoint(row, side, point, uv);
        if (side == 0)
            m_mesh.SetPoint(row, sides, point, uv);
    }

    private void WriteBottom(int side)
    {
        const float half = thickness * 0.5f;
        WriteDisk(0, side, 0.0f, 0.0f);
        WriteDisk(1, side, m_bottomRadius + half * PotteryGrid::NECK, 0.0f);
        for (int i = 0; i < PotteryGrid::EDGES; ++i) {
            const float angle = 3.1415927f * float(i) / float(PotteryGrid::EDGES);
            Write(2 + i, side, m_bottomRadius + half * Math::Lerp(PotteryGrid::NECK, 1.0f, Math::Sin(angle)), m_bottomThickness * (0.5f - 0.5f * Math::Cos(angle)), 0.02f * float(i));
        }
        Write(GetOuterRow(0), side, m_bottomRadius + half * PotteryGrid::NECK, m_bottomThickness, 0.08f);
        WriteFloor(side, m_bottomRadius - half * PotteryGrid::NECK);
    }

    private void WriteFloor(int side, float radius)
    {
        Write(GetInnerRow(0), side, radius, m_bottomThickness, 0.5f);
        WriteDisk(GetInnerRow(0) + 1, side, radius, m_bottomThickness);
        WriteDisk(GetInnerRow(0) + 2, side, 0.0f, m_bottomThickness);
    }

    /// Граница под кольцом index: x - середина стенки, y - половина её толщины. Кольца, которого здесь ещё нет, не видно:
    /// все его точки лежат на краю нижнего
    private FVector2 GetBorder(int index, int side) const
    {
        const float low = GetSideRadius(index - 1, side);
        const float half = thickness * 0.5f;
        if (index >= GetRingsCount())
            return FVector2(low, half * PotteryGrid::NECK);

        const PotteryRing@ ring = m_rings[uint(index)];
        const float fill = ring.fills[uint(side)];
        const float seam = ring.seams[uint(side)];
        const float lowSeam = index > 0 ? m_rings[uint(index - 1)].seams[uint(side)] : seam;
        return FVector2(Math::Lerp(low, (low + ring.radii[uint(side)]) * 0.5f, fill),
            half * Math::Lerp(1.0f, PotteryGrid::NECK, Math::Lerp(1.0f, (seam + lowSeam) * 0.5f, fill)));
    }

    private void WriteRing(int index, int side)
    {
        const float radius = m_rings[uint(index)].radii[uint(side)];
        const float fill = m_rings[uint(index)].fills[uint(side)];
        const FVector2 low = GetBorder(index, side);
        const FVector2 high = GetBorder(index + 1, side);
        const float base = m_bottomThickness + float(index) * ringHeight;
        const int outer = GetOuterRow(index * steps);
        const int inner = GetInnerRow(index * steps);

        for (int i = 0; i <= steps; ++i) {
            const float share = float(i) / float(steps);
            const float side01 = Math::Abs(share * 2.0f - 1.0f);
            const float bulge = Math::Sqrt(Math::Max(1.0f - side01 * side01, 0.0f));
            const bool isLow = i * 2 < steps;

            const float middle = Math::Lerp(low.x, Math::Lerp(radius, isLow ? low.x : high.x, side01), fill);
            const float half = Math::Lerp(low.y, Math::Lerp(isLow ? low.y : high.y, thickness * 0.5f, bulge), fill);
            const float height = base + ringHeight * fill * share;
            const float v = 0.08f + (float(index) + share) * ringHeight * uvScale;
            Write(outer + i, side, middle + half, height, v);
            Write(inner - i, side, Math::Max(middle - half, 0.0f), height, v + 0.5f);
        }

        if (index == 0)
            WriteFloor(side, low.x - low.y);
    }
}
