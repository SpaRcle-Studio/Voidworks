/// Окно открытого работающего блока (BlocksView.as) над рюкзаком: Storage - ячейки хранилища, Furnace - печь: шкалы огня,
/// стенок и топлива, топка, камера и заслонка. Кнопки вызывают методы через события в префабе UI, предметы перекладывает
/// InventoryHand. Строка Hint говорит, что мешает делу.

namespace Blocks
{
    /// ячейка топки: принимает топливо, но ничего не хранит
    const uint FIRE_SLOT = 2000;

    /// Выставляет BlockHud каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    BlockHud@ hud;
}

class BlockGauge
{
    TextMesh@ value;
    TransformRect@ fill;
    String shownValue = "-";
    float shownAmount = -1.0f;
}

class BlockHud : ScriptBehaviour
{
    uint columns = 9;
    /// положение топки и первой ячейки камеры в окне печи
    float fireX = -14.0f;
    float chamberX = 71.0f;
    float slotsY = 18.0f;
    /// верх шкалы температуры
    float maxTemperature = 1200.0f;
    float refreshInterval = 0.25f;

    private GameObject@ m_storage;
    private GameObject@ m_furnace;
    private SlotsView m_storageSlots;
    private bool m_isArranged = false;
    private uint m_arrangedCount = 0;
    /// ячейка 0 - топка, остальные - камера
    private SlotsView m_furnaceSlots;
    private Vector<BlockGauge@> m_gauges;
    private Vector<GameObject@> m_draftMarks;
    private Vector<GameObject@> m_draftButtons;
    private GameObject@ m_draftLabel;
    private RectAnchors m_anchors;

    /// -1 - еще не выставлялось
    private int m_isStorageShown = -1;
    private int m_isFurnaceShown = -1;
    private uint m_shownRevision = 0;
    private uint m_shownHand = 0;
    private bool m_isShown = false;
    private float m_timer = 0.0f;

    void Awake()
    {
        /// хендлы на нативные объекты после перезагрузки скриптов null - разметка находится заново по именам
        @m_storage = null;
        m_isShown = false;
        m_isArranged = false;
    }

    void OnDestroy()
    {
        if (Blocks::hud is this)
            @Blocks::hud = null;
    }

    void Update(float dt)
    {
        @Blocks::hud = this;
        if (!EnsureLayout())
            return;

        BuildPartDefinition@ definition = Blocks::local !is null ? Blocks::local.GetOpenDefinition() : null;
        const BlockRecord@ record = Blocks::local !is null ? Blocks::local.GetOpenRecord() : null;
        const bool isOpen = definition !is null && record !is null && PlayerItems::IsInventoryOpen();
        m_isStorageShown = SetShown(m_storage, isOpen && definition.furnace is null, m_isStorageShown);
        m_isFurnaceShown = SetShown(m_furnace, isOpen && definition.furnace !is null, m_isFurnaceShown);
        if (!isOpen) {
            m_isShown = false;
            return;
        }

        m_timer -= dt;
        const bool isChanged = !m_isShown || Blocks::local.GetRevision() != m_shownRevision || InventoryPick::GetRevision() != m_shownHand;
        if (!isChanged && (definition.furnace is null || m_timer > 0.0f))
            return;

        if (!m_isShown)
            Menu::SetText(definition.furnace is null ? m_storage : m_furnace, "Title", Localization::Get(definition.GetNameId()));

        m_isShown = true;
        m_timer = refreshInterval;
        m_shownRevision = Blocks::local.GetRevision();
        m_shownHand = InventoryPick::GetRevision();
        if (definition.furnace is null)
            ShowStorage(record);
        else
            ShowFurnace(record, definition.furnace);
    }

    /// Ячейка в этом состоянии (SlotsView::Find): Blocks::FIRST_SLOT + номер, Blocks::FIRE_SLOT или -1
    int FindSlot(UIControlState state) const
    {
        if (m_isStorageShown == 1) {
            const int slot = m_storageSlots.Find(state);
            return slot < 0 ? -1 : int(Blocks::FIRST_SLOT) + slot;
        }
        if (m_isFurnaceShown == 1) {
            const int slot = m_furnaceSlots.Find(state);
            return slot < 0 ? -1 : (slot == 0 ? int(Blocks::FIRE_SLOT) : int(Blocks::FIRST_SLOT) + slot - 1);
        }
        return -1;
    }

    /// Ячейка Blocks::FIRST_SLOT + номер на экране; null - её нет
    SlotView@ GetSlot(int slot)
    {
        if (slot < int(Blocks::FIRST_SLOT) || slot == int(Blocks::FIRE_SLOT))
            return null;
        const uint index = uint(slot) - Blocks::FIRST_SLOT;
        return m_isFurnaceShown == 1 ? m_furnaceSlots.Get(index + 1) : m_storageSlots.Get(index);
    }

    private int SetShown(GameObject@ object, bool isShown, int wasShown)
    {
        const int state = isShown ? 1 : 0;
        if (state != wasShown)
            object.SetEnabled(isShown);
        return state;
    }

    /// ------------------------------------------ хранилище ------------------------------------------

    private void ShowStorage(const BlockRecord@ record)
    {
        const uint count = record.content.slots.size();
        if (!m_isArranged || m_arrangedCount != count) {
            m_isArranged = true;
            m_arrangedCount = count;
            m_storageSlots.Arrange(m_storage.GetOrCreateChild("Slots"), count, columns);
        }

        for (uint i = 0; i < count && i < m_storageSlots.GetCount(); ++i)
            m_storageSlots.ShowStack(i, int(Blocks::FIRST_SLOT + i), record.content.slots[i], false);
    }

    /// ------------------------------------------ печь ------------------------------------------

    private void ShowFurnace(const BlockRecord@ record, const FurnaceDefinition@ definition)
    {
        if (m_furnaceSlots.GetCount() == 0)
            m_furnaceSlots.Add(m_furnace, "Fire", FVector2(fireX, slotsY));
        for (uint i = m_furnaceSlots.GetCount(); i > 0 && i <= definition.chamber; ++i)
            m_furnaceSlots.Add(m_furnace, "Slot " + (i - 1), FVector2(chamberX + Slots::STEP * float(i - 1), slotsY));
        for (uint i = 1; i < m_furnaceSlots.GetCount(); ++i)
            m_furnaceSlots.Get(i).SetShown(i <= definition.chamber);

        const FurnaceState state = record.furnace;
        ShowGauge(0, Localization::Get("block.degrees", "value", "" + int(state.fire + 0.5f)), state.fire / maxTemperature);
        ShowGauge(1, Localization::Get("block.degrees", "value", "" + int(state.walls + 0.5f)), state.walls / maxTemperature);

        const FurnaceDraft draft = definition.drafts[state.draft < definition.drafts.size() ? state.draft : 0];
        ShowGauge(2, Localization::Get("block.minutes", "value", "" + int(state.fuel / draft.rate / 60.0f + 0.5f)), state.fuel / definition.capacity);

        if (m_furnaceSlots.GetCount() > 0)
            m_furnaceSlots.Get(0).Show("", Items::NO_DATA, "", 1.0f, state.isLit);
        for (uint i = 0; i < definition.chamber && i + 1 < m_furnaceSlots.GetCount(); ++i) {
            const ItemStack stack = record.GetStack(i);
            const ProcessDefinition@ process = Processes::Find(stack);
            String note;
            if (process !is null && record.progress[i] > 0.0f)
                note = "" + int(record.progress[i] / process.time * 100.0f) + "%";
            else if (!stack.IsEmpty() && record.temperatures[i] > Heat::HOT)
                note = Localization::Get("block.degrees", "value", "" + int(record.temperatures[i]));
            m_furnaceSlots.ShowStack(i + 1, int(Blocks::FIRST_SLOT + i), stack, false, note);
        }

        const bool hasDraft = definition.drafts.size() > 1;
        if (m_draftLabel !is null && m_draftLabel.IsEnabled() != hasDraft)
            m_draftLabel.SetEnabled(hasDraft);
        for (uint i = 0; i < m_draftMarks.size(); ++i) {
            const bool isButtonShown = hasDraft && i < definition.drafts.size();
            if (m_draftButtons[i] !is null && m_draftButtons[i].IsEnabled() != isButtonShown)
                m_draftButtons[i].SetEnabled(isButtonShown);
            if (m_draftMarks[i] !is null && m_draftMarks[i].IsEnabled() != (i == state.draft))
                m_draftMarks[i].SetEnabled(i == state.draft);
        }
        Menu::SetInteractable(m_furnace, "LightButton", !state.isLit);
        Menu::SetText(m_furnace, "Hint", GetHint(record, definition));
    }

    /// Самое важное из того, что происходит с печью
    private String GetHint(const BlockRecord@ record, const FurnaceDefinition@ definition) const
    {
        const FurnaceState state = record.furnace;
        for (uint i = 0; i < record.content.slots.size(); ++i) {
            const ItemStack stack = record.content.slots[i];
            const ProcessDefinition@ process = Processes::Find(stack);
            if (process is null)
                continue;

            const String item = Items::GetNameLink(stack.item, stack.data);
            if (!process.wetOutput.empty() && Drying::GetMoisture(record.content.slots[i].data) > Heat::CRACK_MOISTURE)
                return Localization::Get("furnace.wet_clay", "item", item, "max", "" + int(Heat::CRACK_TEMPERATURE));
            const float gap = record.GetHeatGap(i);
            /// кривому сосуду совет сделать огонь жарче - только когда он прогрелся от этого
            const float limit = record.GetFireLimit(definition, state.draft);
            if (state.isLit && limit < process.minTemperature && (gap <= 0.0f || state.fire - record.temperatures[i] < 60.0f)) {
                const bool isDraftEnough = record.GetFireLimit(definition, definition.drafts.size() - 1) >= process.minTemperature;
                return Localization::Get("furnace.too_cold", "item", item, "min", "" + int(process.minTemperature), "limit", "" + int(limit),
                    "advice", isDraftEnough ? "draft" : "fuel");
            }
            if (gap > 0.0f && record.temperatures[i] < process.minTemperature * 0.8f)
                return Localization::Get(gap > 1.0f ? "furnace.cracking" : "furnace.crooked_clay", "item", item,
                    "gap", "" + int(Math::Max(state.fire - record.temperatures[i], 0.0f)), "max", "" + int(PotteryQuality::GetHeatGap(record.content.slots[i].data)));
            if (process.maxTemperature > 0.0f && state.fire > process.maxTemperature)
                return Localization::Get("furnace.too_hot", "item", item, "max", "" + int(process.maxTemperature));
            if (state.isLit && record.temperatures[i] < process.minTemperature)
                return Localization::Get("furnace.warming", "item", item, "value", "" + int(record.temperatures[i]), "min", "" + int(process.minTemperature));
            if (state.isLit || state.fire >= process.minTemperature) {
                const bool isRange = process.maxTemperature > 0.0f;
                const String heat = "" + int(process.minTemperature) + (isRange ? "–" + int(process.maxTemperature) : "");
                return Localization::Get(isRange ? "furnace.process" : "furnace.process_from", "item", item, "result", Processes::GetResultLink(process, stack),
                    "heat", heat, "left", Furnaces::FormatTime(process.time - record.progress[i]));
            }
        }

        const bool hasDraft = definition.drafts.size() > 1;
        if (state.isLit)
            return Localization::Get(state.fuel < definition.capacity * 0.1f ? "furnace.low_fuel" : (hasDraft ? "furnace.burning" : "furnace.burning_open"));
        if (hasDraft && state.walls > 60.0f && state.draft > 0)
            return Localization::Get("furnace.close_draft");
        return Localization::Get(state.fuel > 0.0f ? "furnace.unlit" : "furnace.empty");
    }

    private void ShowGauge(uint index, const String&in value, float amount)
    {
        BlockGauge@ gauge = m_gauges[index];
        if (!(gauge.shownValue == value) && gauge.value !is null) {
            gauge.shownValue = value;
            gauge.value.text = value;
        }

        amount = Math::Clamp(amount, 0.0f, 1.0f);
        if (gauge.fill is null || Math::Abs(amount - gauge.shownAmount) < 0.002f)
            return;
        gauge.shownAmount = amount;
        m_anchors.min = FVector2(0.0f, 0.0f);
        m_anchors.max = FVector2(amount, 1.0f);
        gauge.fill.anchors = m_anchors;
    }

    /// ------------------------------------------ кнопки ------------------------------------------

    void OnDraft0() { SetDraft(0); }
    void OnDraft1() { SetDraft(1); }
    void OnDraft2() { SetDraft(2); }
    void OnDraft3() { SetDraft(3); }

    private void SetDraft(uint draft)
    {
        if (Blocks::local !is null)
            Blocks::local.SetDraft(draft);
    }

    void OnLight()
    {
        if (Blocks::local !is null)
            Blocks::local.Light();
    }

    /// ------------------------------------------ разметка ------------------------------------------

    private bool EnsureLayout()
    {
        if (m_storage !is null)
            return true;

        @m_storage = gameObject.GetOrCreateChild("Storage");
        @m_furnace = gameObject.GetOrCreateChild("Furnace");
        if (m_storage is null || m_furnace is null)
            return false;

        m_isStorageShown = -1;
        m_isFurnaceShown = -1;
        m_storageSlots.Clear();
        m_furnaceSlots.Clear();

        m_gauges.clear();
        AddGauge("FireGauge");
        AddGauge("WallsGauge");
        AddGauge("FuelGauge");

        @m_draftLabel = m_furnace.GetOrCreateChild("DraftLabel");
        m_draftButtons.clear();
        m_draftMarks.clear();
        for (int i = 0; i < 4; ++i) {
            GameObject@ button = m_furnace.GetOrCreateChild("Draft" + i);
            m_draftButtons.pushBack(button);
            m_draftMarks.pushBack(button !is null ? button.GetOrCreateChild("Selected") : null);
        }
        return true;
    }

    private void AddGauge(const String&in name)
    {
        BlockGauge@ gauge = BlockGauge();
        GameObject@ object = m_furnace.GetOrCreateChild(name);
        if (object !is null) {
            @gauge.value = Menu::FindText(object, "Value");
            GameObject@ track = object.GetOrCreateChild("Track");
            GameObject@ fill = track !is null ? track.GetOrCreateChild("Fill") : null;
            @gauge.fill = fill !is null ? cast<TransformRect>(fill.GetTransform()) : null;
        }
        m_gauges.pushBack(gauge);
    }
}
