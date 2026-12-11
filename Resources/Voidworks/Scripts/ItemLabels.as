/// Подписи над лежащими предметами рядом с игроком: мелкий предмет в траве не разглядеть. Подпись стоит над предметом на
/// экране, вдали бледнеет, за стеной и землёй не видна. Подписаны capacity ближайших предметов, строки - дочерние объекты
/// Label 0, Label 1...

class ItemLabel
{
    GameObject@ object;
    TransformRect@ rect;
    TextMesh@ text;

    uint item = 0;
    uint count = 0;
    bool isVisible = false;
    float opacity = 0.0f;
    /// место на экране, доли ширины и высоты от левого нижнего угла
    FVector2 point;
}

class ItemLabels : ScriptBehaviour
{
    uint capacity = 8;
    float distance = 7.0f;
    /// ближе этого подпись в полную силу
    float clearDistance = 4.0f;
    /// высота подписи над предметом, м: выше травы
    float height = 0.55f;
    /// ближе друг к другу подписи не стоят, единицы интерфейса
    FVector2 spacing = FVector2(120.0f, 19.0f);
    /// раз в столько секунд проверяется, не заслонён ли предмет
    float checkInterval = 0.3f;

    private Vector<ItemLabel@> m_labels;
    private Camera@ m_camera;
    private TransformRect@ m_rect;
    private uint m_shownTexts = 0;
    private float m_checkTimer = 0.0f;
    /// нативный объект: локальная переменная создавалась бы в куче каждый кадр
    private RectAnchors m_anchors;

    void Awake()
    {
        /// хендлы на нативные объекты после перезагрузки скриптов null
        m_labels.clear();
        @m_camera = null;
        @m_rect = null;
    }

    void Update(float dt)
    {
        PlayerInventory@ inventory = PlayerItems::local;
        if (inventory is null || !Find(inventory))
            return;

        const bool isShown = Session::IsInGame() && !inventory.IsOpen() && !Menu::IsOpen() && !Building::IsMenuOpen()
            && !Vitals::IsIncapacitated() && !Prologue::IsActive();

        if (m_shownTexts != Localization::GetRevision()) {
            m_shownTexts = Localization::GetRevision();
            for (uint i = 0; i < m_labels.size(); ++i)
                m_labels[i].count = 0;
        }

        m_checkTimer -= dt;
        const bool isChecked = m_checkTimer <= 0.0f;
        if (isChecked)
            m_checkTimer = checkInterval;

        for (uint i = 0; i < m_labels.size(); ++i) {
            const uint item = isShown ? inventory.GetNearItem(i) : 0;
            if (item == 0 || !Show(m_labels[i], inventory, item, isChecked))
                Hide(m_labels[i]);
        }
    }

    /// false - предмета уже нет, он далеко, заслонён или вне экрана
    private bool Show(ItemLabel@ label, PlayerInventory@ inventory, uint item, bool isChecked)
    {
        FVector3 position;
        FVector3 up;
        uint count = 0;
        if (!inventory.GetWorldItem(item, position, up, count))
            return false;

        Transform@ view = m_camera.GetGameObject().GetTransform();
        const FVector3 eye = view.GetGlobalTranslation();
        const FVector3 offset = position + up * height - eye;
        const float length = offset.Length();
        if (length > distance)
            return false;

        const float depth = offset.Dot(view.TransformDirection(FVector3(0.0f, 0.0f, 1.0f)));
        if (depth < 0.2f)
            return false;

        if (isChecked || label.item != item)
            label.isVisible = Structures::local is null || !Structures::local.HasWallBetween(eye, position + up * 0.25f, 0, 0);
        if (label.item != item || label.count != count) {
            label.item = item;
            label.count = count;
            label.text.text = inventory.DescribeWorldItem(item);
        }
        if (!label.isVisible)
            return false;

        /// пустой, пока интерфейс не разложен
        const FRect area = m_rect.layoutRect;
        if (area.w < 1.0f || area.h < 1.0f)
            return false;

        const float halfHeight = depth * Math::Tan(m_camera.FOV * 0.5f * 0.0174532925f);
        const float halfWidth = halfHeight * area.w / area.h;
        label.point = FVector2(0.5f + 0.5f * offset.Dot(view.TransformDirection(FVector3(1.0f, 0.0f, 0.0f))) / halfWidth,
            0.5f + 0.5f * offset.Dot(view.TransformDirection(FVector3(0.0f, 1.0f, 0.0f))) / halfHeight);
        Spread(label, spacing.x / area.w, spacing.y / area.h);
        m_anchors.min = label.point;
        m_anchors.max = label.point;
        label.rect.anchors = m_anchors;

        const float opacity = Math::Clamp((distance - length) / (distance - clearDistance), 0.0f, 1.0f);
        if (Math::Abs(opacity - label.opacity) > 0.02f) {
            label.opacity = opacity;
            label.text.SetSubtreeOpacity(opacity);
        }
        return true;
    }

    /// Подпись поднимается над уже показанными подписями более близких предметов, если налезает на них
    private void Spread(ItemLabel@ label, float width, float lineHeight)
    {
        bool isMoved = true;
        for (uint pass = 0; isMoved && pass < m_labels.size(); ++pass) {
            isMoved = false;
            for (uint i = 0; i < m_labels.size() && m_labels[i] !is label; ++i) {
                if (m_labels[i].opacity <= 0.0f || Math::Abs(m_labels[i].point.x - label.point.x) >= width
                    || Math::Abs(m_labels[i].point.y - label.point.y) >= lineHeight * 0.98f)
                    continue;
                label.point.y = m_labels[i].point.y + lineHeight;
                isMoved = true;
            }
        }
    }

    private void Hide(ItemLabel@ label)
    {
        if (label.opacity <= 0.0f)
            return;

        label.opacity = 0.0f;
        label.text.SetSubtreeOpacity(0.0f);
    }

    private bool Find(PlayerInventory@ inventory)
    {
        if (m_camera !is null && m_rect !is null && m_labels.size() > 0)
            return true;

        GameObject@ cameraObject = inventory.camera.get();
        if (cameraObject is null || !cameraObject.GetComponent(@m_camera))
            return false;

        @m_rect = cast<TransformRect>(gameObject.GetTransform());
        m_labels.clear();
        for (uint i = 0; i < capacity; ++i) {
            ItemLabel@ label = ItemLabel();
            @label.object = gameObject.GetOrCreateChild("Label " + i);
            if (label.object is null || !label.object.GetComponent(@label.text))
                continue;

            @label.rect = cast<TransformRect>(label.object.GetTransform());
            label.text.text = "";
            label.text.SetSubtreeOpacity(0.0f);
            /// прячется прозрачностью: текст, изменённый у выключенного объекта, после включения не виден
            label.object.SetEnabled(true);
            m_labels.pushBack(label);
        }
        return m_rect !is null && m_labels.size() > 0;
    }
}
