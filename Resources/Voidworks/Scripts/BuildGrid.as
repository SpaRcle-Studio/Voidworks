/// Сетка одной постройки: детали, занятость, связи и опора. Одна и та же логика у сервера, который решает, и у игрока,
/// который по своей копии показывает, куда деталь встанет. Геометрии мира сетка не знает: касается ли деталь земли,
/// сообщает игрок (isGrounded).
///
/// Опора: у детали на земле запас прочности strength, остальным он передаётся от соседей с потерей lossUp (сосед снизу),
/// lossSide (сбоку) или lossHang (деталь висит под соседом). Запас не больше strength детали, у недостроенной - вдвое
/// меньше. Деталь с запасом 0 не держится.
/// Соседи - детали, касающиеся так, чтобы связь была не слабее, чем у них есть: блоки - гранью, стены и полы - ребром,
/// балки - концом.
///
/// Производительность: соседи детали хранятся у неё самой, изменение пересчитывает опору только у тех, кто держался за
/// изменившуюся деталь. Цена правки не зависит от размера постройки; вся сетка считается только при загрузке.

class BuildPart
{
    uint id = 0;
    /// BuildPartDefinition::id
    String type;
    /// центр в единицах сетки
    int x = 0;
    int y = 0;
    int z = 0;
    int rotation = 0;
    /// сколько штук материалов вложено, с первой деталь видна как каркас
    uint installed = 0;
    bool isGrounded = false;
    bool isOpen = false;
    /// игровое время (GameClock), когда деталь поставили: столько сохли её материалы (Drying.as)
    double builtTime = 0.0;
}

/// Постройка для сохранения и сети. Положение - относительно центра тела body в его осях
class BuildGridRecord
{
    uint id = 0;
    String body;
    FVector3 position;
    Quaternion rotation;
    uint nextPartId = 1;
    Vector<BuildPart> parts;
}

/// Место детали на сетке: границы в единицах. min == max - деталь по этой оси тонкая
class BuildShape
{
    BuildPartDefinition@ definition;
    int minX = 0;
    int minY = 0;
    int minZ = 0;
    int maxX = 0;
    int maxY = 0;
    int maxZ = 0;
    /// 3 - блок, 2 - стена или пол, 1 - балка
    int dimension = 0;
    float strength = 0.0f;
    float support = 0.0f;

    /// номер детали в BuildGridRecord::parts; остальное ниже - только у деталей сетки, не у примерки
    uint index = 0;
    bool isGrounded = false;
    Vector<BuildShape@> contacts;
    /// деталь уже попала в поиск с этим номером
    uint search = 0;
    bool isAffected = false;

    /// центр и поворот в осях сетки, метры; коробки столкновений там же
    FVector3 position;
    Quaternion orientation;
    Vector<AABB> boxes;

    void SetBounds(BuildPartDefinition@ partDefinition, const IVector3&in extents, int x, int y, int z, uint installed)
    {
        @definition = partDefinition;
        minX = x - extents.x / 2;
        maxX = minX + extents.x;
        minY = y - extents.y / 2;
        maxY = minY + extents.y;
        minZ = z - extents.z / 2;
        maxZ = minZ + extents.z;
        dimension = (extents.x > 0 ? 1 : 0) + (extents.y > 0 ? 1 : 0) + (extents.z > 0 ? 1 : 0);
        strength = installed >= definition.total ? definition.strength : definition.strength * 0.5f;
    }

    void Set(BuildPartDefinition@ partDefinition, const BuildPart&in part)
    {
        SetBounds(partDefinition, partDefinition.GetExtents(part.rotation), part.x, part.y, part.z, part.installed);
    }

    /// Тонкие делят ось, только совпав; тонкая на границе толстой ей не мешает
    private bool IsAxisShared(int min, int max, int otherMin, int otherMax) const
    {
        if (min == max && otherMin == otherMax)
            return min == otherMin;
        return max > otherMin && otherMax > min;
    }

    bool IsConflict(const BuildShape@ other) const
    {
        return IsAxisShared(minX, maxX, other.minX, other.maxX) && IsAxisShared(minY, maxY, other.minY, other.maxY)
            && IsAxisShared(minZ, maxZ, other.minZ, other.maxZ);
    }

    bool IsContact(const BuildShape@ other) const
    {
        if (minX > other.maxX || other.minX > maxX || minY > other.maxY || other.minY > maxY || minZ > other.maxZ || other.minZ > maxZ)
            return false;

        const int shared = (GetOverlap(minX, maxX, other.minX, other.maxX) > 0 ? 1 : 0) + (GetOverlap(minY, maxY, other.minY, other.maxY) > 0 ? 1 : 0)
            + (GetOverlap(minZ, maxZ, other.minZ, other.maxZ) > 0 ? 1 : 0);
        return shared >= (dimension < other.dimension ? dimension : other.dimension) - 1;
    }

    private int GetOverlap(int min, int max, int otherMin, int otherMax) const
    {
        return (max < otherMax ? max : otherMax) - (min > otherMin ? min : otherMin);
    }

    /// Запас, который деталь получает от соседа from с его запасом
    float GetSupportFrom(const BuildShape@ from) const
    {
        const int offset = (minY + maxY) - (from.minY + from.maxY);
        float loss = definition.lossSide;
        if (offset > 0 && from.maxY <= minY)
            loss = definition.lossUp;
        else if (offset < 0 && from.minY >= maxY)
            loss = definition.lossHang;

        const float received = from.support - loss;
        return received < strength ? received : strength;
    }
}

class BuildGrid
{
    BuildGridRecord record;
    /// место детали record.parts[i]
    Vector<BuildShape@> shapes;

    /// id детали - номер в record.parts
    private Map<int64, int> m_indices;

    /// Детали по ячейкам: первый узел списка ячейки, у узла - деталь и следующий узел (-1 - конец)
    private Map<int64, int> m_cells;
    private Vector<BuildShape@> m_nodeShapes;
    private Vector<int> m_nodeNext;
    private Vector<int> m_freeNodes;

    private uint m_search = 0;
    private Vector<BuildShape@> m_found;
    private BuildShape@ m_cellProbe = BuildShape();
    private Vector<BuildShape@> m_queue;

    /// границы всей постройки, единицы; после удаления деталей могут быть шире нужного
    private int m_minX = 0;
    private int m_minY = 0;
    private int m_minZ = 0;
    private int m_maxX = 0;
    private int m_maxY = 0;
    private int m_maxZ = 0;

    void SetRecord(const BuildGridRecord&in value)
    {
        Clear();
        record = value;
        for (uint i = record.parts.size(); i > 0; --i) {
            if (BuildParts::Find(record.parts[i - 1].type) is null)
                record.parts.erase(i - 1);
        }

        for (uint i = 0; i < record.parts.size(); ++i)
            AddShape(i);

        m_queue.resize(0);
        for (uint i = 0; i < shapes.size(); ++i) {
            shapes[i].support = shapes[i].isGrounded ? shapes[i].strength : 0.0f;
            if (shapes[i].isGrounded)
                m_queue.pushBack(shapes[i]);
        }
        Spread();
    }

    /// Соседи ссылаются друг на друга: без разрыва ссылок детали не освободились бы
    void Clear()
    {
        for (uint i = 0; i < shapes.size(); ++i)
            shapes[i].contacts.clear();

        record.parts.clear();
        shapes.clear();
        m_indices.clear();
        m_cells.clear();
        m_nodeShapes.clear();
        m_nodeNext.clear();
        m_freeNodes.clear();
        m_found.clear();
        m_queue.clear();
    }

    /// ------------------------------------------ ячейки ------------------------------------------

    /// Ячейка - координата, сдвинутая на 3 бита (BuildMath::CELL): деление с округлением вниз
    int64 GetCellKey(int x, int y, int z) const
    {
        return ((int64(x) + 0x80000) << 40) | ((int64(y) + 0x80000) << 20) | (int64(z) + 0x80000);
    }

    /// Есть ли ячейка в границах постройки
    bool IsCellInside(int x, int y, int z) const
    {
        return x >= (m_minX >>> 3) && x <= ((m_maxX - 1) >>> 3) && y >= (m_minY >>> 3) && y <= ((m_maxY - 1) >>> 3) && z >= (m_minZ >>> 3)
            && z <= ((m_maxZ - 1) >>> 3);
    }

    /// Детали внутри ячейки и на её гранях
    void CollectCell(int x, int y, int z, Vector<BuildShape@>&inout result)
    {
        m_cellProbe.minX = x * BuildMath::CELL;
        m_cellProbe.minY = y * BuildMath::CELL;
        m_cellProbe.minZ = z * BuildMath::CELL;
        m_cellProbe.maxX = m_cellProbe.minX + BuildMath::CELL;
        m_cellProbe.maxY = m_cellProbe.minY + BuildMath::CELL;
        m_cellProbe.maxZ = m_cellProbe.minZ + BuildMath::CELL;
        FindNear(m_cellProbe);
        result = m_found;
    }

    private void AddShape(uint index)
    {
        const BuildPart part = record.parts[index];
        BuildShape@ shape = BuildShape();
        shape.Set(BuildParts::Find(part.type), part);
        shape.index = index;
        shape.isGrounded = part.isGrounded;
        shape.position = GetPartPosition(part);
        shape.orientation = BuildMath::GetQuaternion(part.rotation);
        UpdateBoxes(shape, part);
        shapes.pushBack(shape);
        m_indices.set(int64(part.id), int(index));

        FindNear(shape);
        for (uint i = 0; i < m_found.size(); ++i) {
            if (!shape.IsContact(m_found[i]))
                continue;
            shape.contacts.pushBack(m_found[i]);
            m_found[i].contacts.pushBack(shape);
        }

        for (int x = shape.minX >>> 3; x <= shape.maxX >>> 3; ++x) {
            for (int y = shape.minY >>> 3; y <= shape.maxY >>> 3; ++y) {
                for (int z = shape.minZ >>> 3; z <= shape.maxZ >>> 3; ++z)
                    AddNode(GetCellKey(x, y, z), shape);
            }
        }

        const bool isFirst = shapes.size() == 1;
        m_minX = isFirst || shape.minX < m_minX ? shape.minX : m_minX;
        m_minY = isFirst || shape.minY < m_minY ? shape.minY : m_minY;
        m_minZ = isFirst || shape.minZ < m_minZ ? shape.minZ : m_minZ;
        m_maxX = isFirst || shape.maxX > m_maxX ? shape.maxX : m_maxX;
        m_maxY = isFirst || shape.maxY > m_maxY ? shape.maxY : m_maxY;
        m_maxZ = isFirst || shape.maxZ > m_maxZ ? shape.maxZ : m_maxZ;
    }

    private void AddNode(int64 key, BuildShape@ shape)
    {
        int node = int(m_nodeShapes.size());
        if (m_freeNodes.size() > 0) {
            node = m_freeNodes[m_freeNodes.size() - 1];
            m_freeNodes.resize(m_freeNodes.size() - 1);
        }
        else {
            m_nodeShapes.pushBack(shape);
            m_nodeNext.pushBack(-1);
        }

        @m_nodeShapes[uint(node)] = shape;
        m_nodeNext[uint(node)] = m_cells.contains(key) ? m_cells.at(key) : -1;
        m_cells.set(key, node);
    }

    private void RemoveNode(int64 key, BuildShape@ shape)
    {
        int previous = -1;
        for (int node = m_cells.at(key); node >= 0; node = m_nodeNext[uint(node)]) {
            if (m_nodeShapes[uint(node)] !is shape) {
                previous = node;
                continue;
            }

            const int next = m_nodeNext[uint(node)];
            if (previous >= 0)
                m_nodeNext[uint(previous)] = next;
            else if (next >= 0)
                m_cells.set(key, next);
            else
                m_cells.erase(key);

            @m_nodeShapes[uint(node)] = null;
            m_freeNodes.pushBack(node);
            return;
        }
    }

    /// Детали, у которых с shape есть общая ячейка, - в m_found
    private void FindNear(const BuildShape@ shape)
    {
        ++m_search;
        m_found.resize(0);

        const int lastX = shape.maxX >>> 3;
        const int lastY = shape.maxY >>> 3;
        const int lastZ = shape.maxZ >>> 3;
        for (int x = shape.minX >>> 3; x <= lastX; ++x) {
            for (int y = shape.minY >>> 3; y <= lastY; ++y) {
                const int64 column = ((int64(x) + 0x80000) << 40) | ((int64(y) + 0x80000) << 20);
                for (int z = shape.minZ >>> 3; z <= lastZ; ++z) {
                    const int64 key = column | (int64(z) + 0x80000);
                    if (!m_cells.contains(key))
                        continue;

                    for (int node = m_cells.at(key); node >= 0; node = m_nodeNext[uint(node)]) {
                        BuildShape@ other = m_nodeShapes[uint(node)];
                        if (other.search == m_search)
                            continue;
                        other.search = m_search;
                        m_found.pushBack(other);
                    }
                }
            }
        }
    }

    /// ------------------------------------------ запросы ------------------------------------------

    bool IsEmpty() const
    {
        return record.parts.size() == 0;
    }

    int FindPart(uint id) const
    {
        return m_indices.contains(int64(id)) ? m_indices.at(int64(id)) : -1;
    }

    /// Может ли shape касаться постройки: дешёвая проверка до поиска по ячейкам
    bool IsNear(const BuildShape@ shape) const
    {
        return shape.maxX >= m_minX && shape.minX <= m_maxX && shape.maxY >= m_minY && shape.minY <= m_maxY && shape.maxZ >= m_minZ
            && shape.minZ <= m_maxZ;
    }

    /// Расстояние от точки (метры в осях сетки) до границ постройки, 0 - внутри
    float GetDistance(const FVector3&in point) const
    {
        const float unit = 1.0f / BuildMath::UNIT;
        const FVector3 outside = FVector3(
            Math::Max(Math::Max(float(m_minX) - point.x * unit, point.x * unit - float(m_maxX)), 0.0f),
            Math::Max(Math::Max(float(m_minY) - point.y * unit, point.y * unit - float(m_maxY)), 0.0f),
            Math::Max(Math::Max(float(m_minZ) - point.z * unit, point.z * unit - float(m_maxZ)), 0.0f));
        return outside.Length() * BuildMath::UNIT;
    }

    /// Место новой детали. false - занято. support - запас прочности от соседей: 0 и меньше - не за что держаться,
    /// -1000 - соседей нет
    bool CheckPlace(const BuildShape@ shape, float&out support)
    {
        support = -1000.0f;
        if (!IsNear(shape))
            return true;

        FindNear(shape);
        for (uint i = 0; i < m_found.size(); ++i) {
            const BuildShape@ other = m_found[i];
            if (!shape.IsContact(other))
                continue;
            if (shape.IsConflict(other))
                return false;

            const float received = shape.GetSupportFrom(other);
            if (received > support)
                support = received;
        }
        return true;
    }

    /// Деталь, в столкновения которой попадает точка point (метры в осях сетки); null - нет
    BuildShape@ FindPartAt(const FVector3&in point)
    {
        const float unit = 1.0f / BuildMath::UNIT;
        BuildShape@ probe = BuildShape();
        probe.minX = int(Math::Round(point.x * unit)) - 2;
        probe.maxX = probe.minX + 4;
        probe.minY = int(Math::Round(point.y * unit)) - 2;
        probe.maxY = probe.minY + 4;
        probe.minZ = int(Math::Round(point.z * unit)) - 2;
        probe.maxZ = probe.minZ + 4;
        FindNear(probe);

        BuildShape@ nearest;
        float nearestDistance = 0.08f;
        for (uint i = 0; i < m_found.size(); ++i) {
            BuildShape@ shape = m_found[i];
            for (uint j = 0; j < shape.boxes.size(); ++j) {
                const FVector3 low = shape.boxes[j].min - point;
                const FVector3 high = point - shape.boxes[j].max;
                const float distance = Math::Max(Math::Max(Math::Max(low.x, high.x), Math::Max(low.y, high.y)), Math::Max(low.z, high.z));
                if (distance < nearestDistance) {
                    nearestDistance = distance;
                    @nearest = shape;
                }
            }
        }
        return nearest;
    }

    /// Центр детали, метры в осях сетки
    FVector3 GetPartPosition(const BuildPart&in part) const
    {
        return FVector3(float(part.x), float(part.y), float(part.z)) * BuildMath::UNIT;
    }

    /// Центр детали относительно центра тела
    FVector3 GetBodyPosition(const BuildShape@ shape) const
    {
        return record.position + record.rotation * shape.position;
    }

    /// ------------------------------------------ столкновения ------------------------------------------

    private void UpdateBoxes(BuildShape@ shape, const BuildPart&in part)
    {
        shape.boxes.resize(0);
        AddPartBoxes(shape.definition, part, shape.boxes);
    }

    void AddPartBoxes(const BuildPartDefinition@ definition, const BuildPart&in part, Vector<AABB>&inout boxes) const
    {
        AddRotatedBoxes(definition.boxes, part, boxes);
        if (part.installed >= definition.total)
            AddRotatedBoxes(part.isOpen ? definition.openBoxes : definition.closedBoxes, part, boxes);
    }

    private void AddRotatedBoxes(const Vector<AABB>&in source, const BuildPart&in part, Vector<AABB>&inout boxes) const
    {
        if (source.size() == 0)
            return;

        const FVector3 axisX = BuildMath::ToVector(BuildMath::Rotate(part.rotation, BuildMath::MakePoint(1, 0, 0)));
        const FVector3 axisY = BuildMath::ToVector(BuildMath::Rotate(part.rotation, BuildMath::MakePoint(0, 1, 0)));
        const FVector3 axisZ = BuildMath::ToVector(BuildMath::Rotate(part.rotation, BuildMath::MakePoint(0, 0, 1)));
        const FVector3 center = GetPartPosition(part);

        for (uint i = 0; i < source.size(); ++i) {
            const FVector3 a = axisX * source[i].min.x + axisY * source[i].min.y + axisZ * source[i].min.z;
            const FVector3 b = axisX * source[i].max.x + axisY * source[i].max.y + axisZ * source[i].max.z;
            AABB box;
            box.min = center + FVector3(Math::Min(a.x, b.x), Math::Min(a.y, b.y), Math::Min(a.z, b.z));
            box.max = center + FVector3(Math::Max(a.x, b.x), Math::Max(a.y, b.y), Math::Max(a.z, b.z));
            boxes.pushBack(box);
        }
    }

    /// ------------------------------------------ изменения ------------------------------------------

    BuildShape@ Add(const BuildPart&in part)
    {
        record.parts.pushBack(part);
        AddShape(record.parts.size() - 1);

        BuildShape@ shape = shapes[shapes.size() - 1];
        m_queue.resize(0);
        RestoreSupport(shape);
        Spread();
        return shape;
    }

    /// Деталь с тем же id стала part. null - такой нет
    BuildShape@ Change(const BuildPart&in part)
    {
        const int found = FindPart(part.id);
        if (found < 0)
            return null;

        const uint index = uint(found);
        BuildShape@ shape = shapes[index];
        const bool wasFinished = record.parts[index].installed >= shape.definition.total;
        const bool isFinished = part.installed >= shape.definition.total;
        const bool isOpenChanged = record.parts[index].isOpen != part.isOpen;
        const bool isGroundLost = shape.isGrounded && !part.isGrounded;
        const bool isGroundFound = !shape.isGrounded && part.isGrounded;
        record.parts[index] = part;

        if (wasFinished != isFinished || isOpenChanged)
            UpdateBoxes(shape, part);

        if (wasFinished == isFinished && !isGroundLost && !isGroundFound)
            return shape;

        const bool isWeaker = isGroundLost || (wasFinished && !isFinished);
        if (isWeaker)
            CollectAffected(shape);

        shape.isGrounded = part.isGrounded;
        shape.strength = isFinished ? shape.definition.strength : shape.definition.strength * 0.5f;

        if (isWeaker) {
            RestoreAffected();
            return shape;
        }
        m_queue.resize(0);
        RestoreSupport(shape);
        Spread();
        return shape;
    }

    void SetGrounded(uint index, bool isGrounded)
    {
        BuildPart part = record.parts[index];
        part.isGrounded = isGrounded;
        Change(part);
    }

    /// Номер удалённой детали переходит к последней
    void Remove(uint index)
    {
        BuildShape@ shape = shapes[index];
        CollectAffected(shape);

        for (uint i = 0; i < shape.contacts.size(); ++i) {
            BuildShape@ neighbor = shape.contacts[i];
            for (uint j = 0; j < neighbor.contacts.size(); ++j) {
                if (neighbor.contacts[j] is shape) {
                    neighbor.contacts.erase(j);
                    break;
                }
            }
        }
        shape.contacts.clear();

        for (int x = shape.minX >>> 3; x <= shape.maxX >>> 3; ++x) {
            for (int y = shape.minY >>> 3; y <= shape.maxY >>> 3; ++y) {
                for (int z = shape.minZ >>> 3; z <= shape.maxZ >>> 3; ++z)
                    RemoveNode(GetCellKey(x, y, z), shape);
            }
        }

        m_indices.erase(int64(record.parts[index].id));
        const uint last = shapes.size() - 1;
        if (index != last) {
            record.parts[index] = record.parts[last];
            @shapes[index] = shapes[last];
            shapes[index].index = index;
            m_indices.set(int64(record.parts[index].id), int(index));
        }
        record.parts.erase(last);
        shapes.resize(last);

        /// первая в очереди - сама удалённая
        m_queue.erase(0);
        RestoreAffected();
    }

    void RemoveParts(const Vector<uint>&in ids)
    {
        for (uint i = 0; i < ids.size(); ++i) {
            const int index = FindPart(ids[i]);
            if (index >= 0)
                Remove(uint(index));
        }
    }

    /// ------------------------------------------ опора ------------------------------------------

    /// Запас только растёт: деталь возвращается в очередь m_queue, пока её соседям есть что передать
    private void Spread()
    {
        for (uint next = 0; next < m_queue.size(); ++next) {
            BuildShape@ shape = m_queue[next];
            for (uint i = 0; i < shape.contacts.size(); ++i) {
                BuildShape@ other = shape.contacts[i];
                const float received = other.GetSupportFrom(shape);
                if (received <= other.support + 0.01f)
                    continue;

                other.support = received;
                m_queue.pushBack(other);
            }
        }
        m_queue.resize(0);
    }

    /// Запас детали от земли и соседей; если он есть, деталь встаёт в очередь m_queue
    private void RestoreSupport(BuildShape@ shape)
    {
        shape.support = shape.isGrounded ? shape.strength : 0.0f;
        for (uint i = 0; i < shape.contacts.size(); ++i) {
            const BuildShape@ other = shape.contacts[i];
            const float received = other.isAffected ? 0.0f : shape.GetSupportFrom(other);
            if (received > shape.support)
                shape.support = received;
        }
        if (shape.support > 0.0f)
            m_queue.pushBack(shape);
    }

    /// Деталь start слабеет: она и все, чей запас мог прийти через неё, - в m_queue. Вызывается, пока запасы прежние
    private void CollectAffected(BuildShape@ start)
    {
        m_queue.resize(0);
        m_queue.pushBack(start);
        start.isAffected = true;

        for (uint next = 0; next < m_queue.size(); ++next) {
            BuildShape@ shape = m_queue[next];
            for (uint i = 0; i < shape.contacts.size(); ++i) {
                BuildShape@ other = shape.contacts[i];
                if (other.isAffected || other.isGrounded || other.support <= 0.0f || other.GetSupportFrom(shape) < other.support - 0.01f)
                    continue;

                other.isAffected = true;
                m_queue.pushBack(other);
            }
        }
    }

    /// Запас собранных CollectAffected деталей заново: сначала от соседей, которых ослабление не коснулось
    private void RestoreAffected()
    {
        const Vector<BuildShape@> affected = m_queue;
        m_queue.resize(0);
        for (uint i = 0; i < affected.size(); ++i)
            RestoreSupport(affected[i]);
        for (uint i = 0; i < affected.size(); ++i)
            affected[i].isAffected = false;
        Spread();
    }

    /// Номера деталей, которые не держатся
    void FindFalling(Vector<uint>&inout parts) const
    {
        for (uint i = 0; i < shapes.size(); ++i) {
            if (shapes[i].support <= 0.0f)
                parts.pushBack(i);
        }
    }
}
