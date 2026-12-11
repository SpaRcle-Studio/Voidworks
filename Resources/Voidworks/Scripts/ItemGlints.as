/// Блики над лежащими предметами: в траве предмет легко потерять. Эффектов немного, они достаются ближайшим к игроку
/// предметам. Принадлежит PlayerInventory.

class ItemGlint
{
    Transform@ transform;
    ParticleSystem@ particles;
    /// id предмета, 0 - свободен
    uint item = 0;
}

class ItemGlints
{
    String prefab = "Voidworks/Prefabs/Effects/ItemGlint.prefab";
    uint capacity = 12;
    float distance = 18.0f;
    /// над предметом, м: выше травы
    float height = 0.3f;
    float interval = 0.4f;

    private Vector<ItemGlint@> m_glints;
    private float m_timer = 0.0f;

    /// Ближайшие предметы, от ближнего к дальнему
    private Vector<uint> m_near;
    private Vector<float> m_nearDistances;

    void Initialize(Scene@ scene, GameObject@ container)
    {
        m_glints.clear();
        for (uint i = 0; i < capacity; ++i) {
            GameObject@ object = Items::InstanceChild(scene, prefab, container, "Particles");
            ItemGlint@ glint = ItemGlint();
            if (object is null || !object.GetComponent(@glint.particles))
                return;

            object.SetName("Glint " + i);
            @glint.transform = object.GetTransform();
            glint.particles.SetEmissionScale(0.0f);
            m_glints.pushBack(glint);
        }
    }

    /// id предмета по близости к игроку, 0 - столько их рядом нет
    uint GetItem(uint index) const
    {
        return index < m_glints.size() ? m_glints[index].item : 0;
    }

    /// player - относительно центра тела, как и положения предметов
    void Update(const Vector<WorldItem>&in items, const FVector3&in player, float dt)
    {
        m_timer -= dt;
        if (m_timer > 0.0f)
            return;
        m_timer = interval;

        FindNear(items, player);
        for (uint i = 0; i < m_glints.size(); ++i) {
            ItemGlint@ glint = m_glints[i];
            if (i >= m_near.size()) {
                if (glint.item != 0)
                    glint.particles.SetEmissionScale(0.0f);
                glint.item = 0;
                continue;
            }

            const uint index = m_near[i];
            if (glint.item == items[index].id)
                continue;

            if (glint.item == 0)
                glint.particles.SetEmissionScale(1.0f);
            glint.item = items[index].id;
            glint.transform.SetTranslation(items[index].position + items[index].up * height);
            glint.transform.SetQuaternion(Items::GetSurfaceRotation(items[index].up, 0.0f));
        }
    }

    private void FindNear(const Vector<WorldItem>&in items, const FVector3&in player)
    {
        m_near.resize(0);
        m_nearDistances.resize(0);
        for (uint i = 0; i < items.size(); ++i) {
            if (items[i].isPlaced)
                continue;

            const float itemDistance = (items[i].position - player).Length();
            if (itemDistance > distance)
                continue;

            uint place = m_near.size();
            while (place > 0 && m_nearDistances[place - 1] > itemDistance)
                --place;
            if (place >= capacity)
                continue;

            m_near.pushBack(i);
            m_nearDistances.pushBack(itemDistance);
            for (uint j = m_near.size() - 1; j > place; --j) {
                m_near[j] = m_near[j - 1];
                m_nearDistances[j] = m_nearDistances[j - 1];
            }
            m_near[place] = i;
            m_nearDistances[place] = itemDistance;

            if (m_near.size() > capacity) {
                m_near.resize(capacity);
                m_nearDistances.resize(capacity);
            }
        }
    }
}
