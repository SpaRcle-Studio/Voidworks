/// Шкалы потребностей своего персонажа (PlayerVitals.as) в левом нижнем углу.
/// Разметка - дочерний объект Panel с подложкой Backdrop и строкой состояния Status (PlayerVitals::GetStatus);
/// строки Health, Hunger, Thirst, Rest, Warmth (порядок Vitals) - экземпляры rowPrefab, создаются при первом показе
/// детьми Panel. В строке - Icon, Label, Value и Track с дочерними Trail и Fill; ширина Fill и Trail задается правым
/// якорем (доля шкалы).
/// Резкая потеря оставляет на месте прежнего значения светлый след, который догоняет шкалу через trailDelay;
/// резкое пополнение сразу показывает следом новое значение, и шкала плавно дорастает до него.
/// Панель видна, пока какая-то потребность ниже showBelow, открыт инвентарь или недавно было резкое изменение,
/// иначе плавно гаснет; непустое состояние тоже показывает панель. Ниже criticalLevel шкала и значок пульсируют,
/// тем чаще, чем меньше значение.

class VitalsHudRow
{
    Sprite@ icon;
    TextMesh@ label;
    TextMesh@ value;
    Sprite@ track;
    Sprite@ trail;
    Sprite@ fill;
    TransformRect@ trailRect;
    TransformRect@ fillRect;

    float target = 1.0f;
    float displayed = 1.0f;
    float trailed = 1.0f;
    float trailHold = 0.0f;
    float pulsePhase = 0.0f;

    /// что показано: обновляется только изменившееся, -1 - еще не выставлялось
    float shownFill = -1.0f;
    float shownTrail = -1.0f;
    int shownValue = -1;
    float shownIconOpacity = -1.0f;
    float shownTextOpacity = -1.0f;
    float shownFillOpacity = -1.0f;
}

class VitalsHud : ScriptBehaviour
{
    String rowPrefab = "Voidworks/Prefabs/UI/VitalRow.prefab";
    /// цвет строки - материал <имя строки>.mat отсюда, им красятся Icon и Fill
    String materialsFolder = "Voidworks/Materials/UI/Vitals/";
    float rowSpacing = 28.0f;
    /// сдвиг столбца строк от центра Panel вниз: сверху место под Status
    float rowsOffset = -12.0f;

    float showBelow = 0.75f;
    float showAfterChange = 4.0f;
    float criticalLevel = 0.25f;
    /// изменение за кадр не меньше этого считается резким
    float suddenChange = 0.01f;

    float fadeSpeed = 2.5f;
    float fillSpeed = 8.0f;
    float trailDelay = 0.6f;
    float trailSpeed = 0.35f;
    float pulseSpeed = 5.0f;
    float pulseDepth = 0.6f;
    float labelOpacity = 0.65f;

    private GameObject@ m_panel;
    private Sprite@ m_backdrop;
    private TextMesh@ m_status;
    private Vector<VitalsHudRow@> m_rows;
    private String m_shownStatus = "-";
    private float m_shownStatusOpacity = -1.0f;
    /// нативный объект: локальная переменная создавалась бы в куче при каждом сдвиге шкалы
    private RectAnchors m_anchors;

    private float m_opacity = 0.0f;
    private float m_shownOpacity = -1.0f;
    private float m_showTimer = 0.0f;
    /// -1 - еще не выставлялось
    private int m_isPanelShown = -1;

    void Awake()
    {
        /// хендлы на нативные объекты после перезагрузки скриптов null - разметка находится заново по именам
        @m_panel = null;
        m_rows.clear();
    }

    void Update(float dt)
    {
        PlayerVitals@ vitals = Vitals::local;
        const bool isInGame = vitals !is null && Session::IsInGame();

        if (!EnsureLayout())
            return;

        if (!isInGame) {
            m_opacity = 0.0f;
            m_showTimer = 0.0f;
            SetPanelShown(false);
            return;
        }

        bool isWanted = PlayerItems::IsInventoryOpen();
        for (uint i = 0; i < m_rows.size(); ++i) {
            const float value = vitals.Get(i);
            if (value < showBelow)
                isWanted = true;
            UpdateRow(m_rows[i], value, dt);
        }

        m_showTimer = Math::Max(m_showTimer - dt, 0.0f);
        if (m_showTimer > 0.0f)
            isWanted = true;

        const String status = vitals.GetStatus();
        if (!status.empty())
            isWanted = true;

        const float step = fadeSpeed * dt;
        m_opacity = isWanted ? Math::Min(m_opacity + step, 1.0f) : Math::Max(m_opacity - step, 0.0f);

        SetPanelShown(isWanted || m_opacity > 0.0f);
        SetStatus(status);
        ApplyOpacity();
    }

    private void SetStatus(const String&in text)
    {
        if (text == m_shownStatus || m_status is null)
            return;

        m_shownStatus = text;
        m_status.text = text;
    }

    /// ------------------------------------------ строки ------------------------------------------

    private void UpdateRow(VitalsHudRow@ row, float value, float dt)
    {
        const float change = value - row.target;
        if (Math::Abs(change) >= suddenChange)
            m_showTimer = showAfterChange;

        if (value >= row.trailed) {
            row.trailed = value;
            row.trailHold = 0.0f;
        }
        else if (-change >= suddenChange)
            row.trailHold = trailDelay;

        row.target = value;
        row.displayed += (value - row.displayed) * Math::Min(dt * fillSpeed, 1.0f);

        if (row.trailHold > 0.0f)
            row.trailHold -= dt;
        else
            row.trailed = Math::Max(row.trailed - trailSpeed * dt, Math::Max(row.displayed, value));

        row.shownFill = SetAmount(row.fillRect, row.displayed, row.shownFill);
        row.shownTrail = SetAmount(row.trailRect, row.trailed, row.shownTrail);

        const int percent = int(value * 100.0f + 0.5f);
        if (percent != row.shownValue && row.value !is null) {
            row.shownValue = percent;
            row.value.text = "" + percent;
        }

        if (value < criticalLevel) {
            const float urgency = 1.0f + (criticalLevel - value) / criticalLevel;
            row.pulsePhase += dt * pulseSpeed * urgency;
            if (row.pulsePhase > 6.2831853f)
                row.pulsePhase -= 6.2831853f;
        }
        else
            row.pulsePhase = 0.0f;
    }

    /// Возвращает, что теперь показано
    private float SetAmount(TransformRect@ rect, float amount, float shown)
    {
        if (rect is null || Math::Abs(amount - shown) < 0.0005f)
            return shown;

        m_anchors.min = FVector2(0.0f, 0.0f);
        m_anchors.max = FVector2(amount, 1.0f);
        rect.anchors = m_anchors;
        return amount;
    }

    /// ------------------------------------------ прозрачность ------------------------------------------

    /// SetSubtreeOpacity задает прозрачность всему поддереву, поэтому Track (родитель Trail и Fill) выставляется
    /// при смене общей прозрачности раньше детей, а дети после этого выставляются заново
    private void ApplyOpacity()
    {
        const bool isPanelChanged = Math::Abs(m_opacity - m_shownOpacity) >= 0.004f;
        if (!isPanelChanged && m_isPanelShown == 0)
            return;

        if (isPanelChanged) {
            m_shownOpacity = m_opacity;
            if (m_backdrop !is null)
                m_backdrop.SetSubtreeOpacity(m_opacity);
        }

        m_shownStatusOpacity = SetOpacity(m_status, m_opacity, m_shownStatusOpacity);

        for (uint i = 0; i < m_rows.size(); ++i) {
            VitalsHudRow@ row = m_rows[i];
            const bool isCritical = row.target < criticalLevel;
            const float pulse = isCritical ? 1.0f - pulseDepth * (0.5f + 0.5f * Math::Sin(row.pulsePhase)) : 1.0f;
            const float textOpacity = m_opacity * (isCritical ? 1.0f : labelOpacity);

            if (isPanelChanged) {
                if (row.track !is null)
                    row.track.SetSubtreeOpacity(m_opacity);
                row.shownFillOpacity = -1.0f;
            }

            row.shownIconOpacity = SetOpacity(row.icon, m_opacity * pulse, row.shownIconOpacity);
            row.shownFillOpacity = SetOpacity(row.fill, m_opacity * pulse, row.shownFillOpacity);

            if (Math::Abs(textOpacity - row.shownTextOpacity) >= 0.004f) {
                row.shownTextOpacity = textOpacity;
                if (row.label !is null)
                    row.label.SetSubtreeOpacity(textOpacity);
                if (row.value !is null)
                    row.value.SetSubtreeOpacity(textOpacity);
            }
        }
    }

    /// Возвращает, что теперь показано
    private float SetOpacity(UIRenderComponent@ component, float opacity, float shown)
    {
        if (component is null || Math::Abs(opacity - shown) < 0.004f)
            return shown;

        component.SetSubtreeOpacity(opacity);
        return opacity;
    }

    private void SetPanelShown(bool isShown)
    {
        const int state = isShown ? 1 : 0;
        if (state == m_isPanelShown || m_panel is null)
            return;

        m_isPanelShown = state;
        m_panel.SetEnabled(isShown);
    }

    /// ------------------------------------------ разметка ------------------------------------------

    private bool EnsureLayout()
    {
        if (m_panel !is null && m_rows.size() == Vitals::COUNT)
            return true;

        @m_panel = gameObject.GetOrCreateChild("Panel");
        if (m_panel is null)
            return false;

        m_isPanelShown = -1;
        m_shownOpacity = -1.0f;

        @m_backdrop = null;
        GameObject@ backdrop = m_panel.GetOrCreateChild("Backdrop");
        if (backdrop !is null)
            backdrop.GetComponent(@m_backdrop);

        @m_status = null;
        m_shownStatus = "-";
        m_shownStatusOpacity = -1.0f;
        GameObject@ status = m_panel.GetOrCreateChild("Status");
        if (status !is null)
            status.GetComponent(@m_status);

        m_rows.clear();
        for (uint i = 0; i < Vitals::COUNT; ++i) {
            const FVector2 position = FVector2(0.0f, rowsOffset + rowSpacing * (float(Vitals::COUNT - 1) * 0.5f - float(i)));
            VitalsHudRow@ row = CreateRow(GetRowObject(GetRowName(i), position), i);
            if (row is null) {
                m_rows.clear();
                return false;
            }
            m_rows.pushBack(row);
        }

        return true;
    }

    private String GetRowName(uint vital)
    {
        if (vital == Vitals::HEALTH) return "Health";
        if (vital == Vitals::HUNGER) return "Hunger";
        if (vital == Vitals::THIRST) return "Thirst";
        if (vital == Vitals::REST) return "Rest";
        return "Warmth";
    }

    private String GetCaption(uint vital)
    {
        if (vital == Vitals::HEALTH) return "HEALTH";
        if (vital == Vitals::HUNGER) return "FOOD";
        if (vital == Vitals::THIRST) return "WATER";
        if (vital == Vitals::REST) return "REST";
        return "WARMTH";
    }

    /// Строка, созданная прежним экземпляром скрипта, находится по имени; иначе создается из префаба
    private GameObject@ GetRowObject(const String&in name, const FVector2&in position)
    {
        GameObject@ object = m_panel.GetOrCreateChild(name);
        if (object !is null) {
            GameObject@ track = object.GetOrCreateChild("Track");
            Sprite@ sprite;
            if (!(track !is null && track.GetComponent(@sprite))) {
                /// GetOrCreateChild создал пустые объекты
                object.Destroy();
                @object = null;
            }
        }

        if (object is null) {
            @object = cast<GameObject>(gameObject.GetScene().InstanceFromFile(Path(rowPrefab)));
            if (object is null)
                return null;

            object.SetName(name);
            object.SetLayer("UI");
            if (!object.MoveToTree(m_panel)) {
                object.Destroy();
                return null;
            }
        }

        TransformRect@ rect = cast<TransformRect>(object.GetTransform());
        if (rect !is null) {
            rect.SetAnchoredPosition(position);
            rect.localPriority = 1;
        }

        return object;
    }

    private VitalsHudRow@ CreateRow(GameObject@ object, uint vital)
    {
        if (object is null)
            return null;

        GameObject@ trackObject = object.GetOrCreateChild("Track");
        if (trackObject is null)
            return null;

        GameObject@ trailObject = trackObject.GetOrCreateChild("Trail");
        GameObject@ fillObject = trackObject.GetOrCreateChild("Fill");
        if (trailObject is null || fillObject is null)
            return null;

        VitalsHudRow@ row = VitalsHudRow();
        trackObject.GetComponent(@row.track);
        trailObject.GetComponent(@row.trail);
        fillObject.GetComponent(@row.fill);
        @row.trailRect = cast<TransformRect>(trailObject.GetTransform());
        @row.fillRect = cast<TransformRect>(fillObject.GetTransform());

        GameObject@ iconObject = object.GetOrCreateChild("Icon");
        if (iconObject !is null)
            iconObject.GetComponent(@row.icon);

        GameObject@ labelObject = object.GetOrCreateChild("Label");
        if (labelObject !is null)
            labelObject.GetComponent(@row.label);

        GameObject@ valueObject = object.GetOrCreateChild("Value");
        if (valueObject !is null)
            valueObject.GetComponent(@row.value);

        const Path material = Path(materialsFolder + GetRowName(vital) + ".mat");
        if (row.icon !is null)
            row.icon.SetMaterial(material);
        if (row.fill !is null)
            row.fill.SetMaterial(material);
        if (row.label !is null)
            row.label.text = GetCaption(vital);

        return row;
    }
}
