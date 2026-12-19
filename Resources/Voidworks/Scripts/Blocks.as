/// Работающие блоки - готовые детали построек с состоянием: хранилище (Parts.json: storage - число ячеек) и печь (furnace).
/// Состояние BlockRecord хранит сервер (BlocksServer.as), игрок держит копию (BlocksView.as). Ход времени у обоих считает
/// один и тот же код: между изменениями печь по сети не передаётся, каждый сам доводит её до текущего игрового времени.
///
/// Печь. Топливо горит в топке (fire - её температура), топка греет стенки (walls), стенки отдают тепло дому. Жар зависит
/// от топлива (Items.json: fuelHeat), заслонки (drafts) и прогрева стенок: холодная печь полного жара не даёт. Открытой
/// заслонке нужно много топлива: если его мало, холодный воздух отнимает жар. Когда огонь погас, открытая заслонка
/// выпускает тепло.
/// Камера греет предметы (Heat.as) и обрабатывает их (Processes.json): пока температура предмета в пределах процесса, он
/// идёт, выше - предмет сгорает.

namespace Blocks
{
    /// Ячейка блока i в командах перекладывания - FIRST_SLOT + i, ячейки инвентаря - с нуля
    const uint FIRST_SLOT = 1000;
    /// куда поместится
    const uint ANY_SLOT = 3000;
    /// вместо номера постройки: блок - предмет, стоящий на земле (Vessels.as), номер детали - WorldItem::id
    const uint WORLD_GRID = 0;
}

class FurnaceDraft
{
    /// сколько секунд топлива сгорает за секунду
    float rate = 1.0f;
    /// доля жара топлива
    float heat = 1.0f;
    /// при какой доле полной топки заслонка даёт весь свой жар
    float need = 0.2f;
    /// во сколько раз быстрее остывают стенки без огня
    float leak = 1.0f;
}

class FurnaceDefinition
{
    /// сколько секунд горения помещается в топку
    float capacity = 3600.0f;
    /// ячеек в камере, в каждой один предмет
    uint chamber = 4;
    /// за сколько секунд топка, стенки от топки и стенки в воздухе проходят большую часть пути до равновесия
    float fireTime = 25.0f;
    float wallHeating = 360.0f;
    float wallCooling = 2400.0f;
    /// градусы, которые добавляют стенки, прогретые до heatTemperature; к heatRadius метрам спадают до нуля
    float heat = 24.0f;
    float heatRadius = 6.0f;
    float heatTemperature = 400.0f;
    /// чем разжигают: striker остаётся, tinder расходуется. Горящий предмет в руке (Items.json: igniter) заменяет оба
    String striker;
    String tinder;
    /// префаб огня: дети Light, Fire, Smoke; начало префаба - в effectOffset от центра детали, в её осях
    String effect;
    FVector3 effectOffset;
    Vector<FurnaceDraft> drafts;
    /// достроенный блок сразу с топливом: секунды горения и жар; isStartLit - и горит
    float startFuel = 0.0f;
    float startHeat = 700.0f;
    bool isStartLit = false;
    /// топливо не подбрасывается
    bool isSealed = false;
    /// прогоревший исчезает вместе с деталью
    bool burnsAway = false;
    /// R с посудой на горящем: кипячение и варка сразу, за boilFuel секунд топлива; 0 - только в камере
    float boilFuel = 0.0f;

    void Load(JsonValueView@ entry)
    {
        capacity = Json::GetFloat(entry, "capacity", capacity);
        chamber = Json::GetUint(entry, "chamber", chamber);
        fireTime = Json::GetFloat(entry, "fireTime", fireTime);
        wallHeating = Json::GetFloat(entry, "wallHeating", wallHeating);
        wallCooling = Json::GetFloat(entry, "wallCooling", wallCooling);
        heat = Json::GetFloat(entry, "heat", heat);
        heatRadius = Json::GetFloat(entry, "heatRadius", heatRadius);
        heatTemperature = Json::GetFloat(entry, "heatTemperature", heatTemperature);
        striker = Json::GetText(entry, "striker");
        tinder = Json::GetText(entry, "tinder");
        effect = Json::GetText(entry, "effect");
        effectOffset = Json::GetVector(entry, "effectOffset");
        startFuel = Json::GetFloat(entry, "startFuel");
        startHeat = Json::GetFloat(entry, "startHeat", startHeat);
        isStartLit = Json::GetBool(entry, "startLit");
        isSealed = Json::GetBool(entry, "sealed");
        burnsAway = Json::GetBool(entry, "burnsAway");
        boilFuel = Json::GetFloat(entry, "boilFuel");

        JsonValueView@ list = entry.Get("drafts");
        for (uint i = 0; i < list.GetCount(); ++i) {
            FurnaceDraft draft;
            draft.rate = Json::GetFloat(list.At(i), "rate", draft.rate);
            draft.heat = Json::GetFloat(list.At(i), "heat", draft.heat);
            draft.need = Json::GetFloat(list.At(i), "need", draft.need);
            draft.leak = Json::GetFloat(list.At(i), "leak", draft.leak);
            drafts.pushBack(draft);
        }
        if (drafts.size() == 0)
            drafts.pushBack(FurnaceDraft());
    }
}

/// ------------------------------------------ процессы камеры ------------------------------------------

class ProcessDefinition
{
    /// Предмет и то, чем он становится. С content - посуда с таким содержимым (пустой input - любая): она остаётся собой, а
    /// содержимое варится (Cooking::Heat)
    String input;
    String content;
    String output;
    uint count = 1;
    /// чем становится сырой глиняный предмет, нагретый раньше, чем высох (Heat::CRACK_TEMPERATURE); пусто - не трескается
    String wetOutput;
    /// чем становится перегретый; пусто - сгорает без следа
    String burntOutput;
    /// температура предмета, при которой процесс идёт; maxTemperature 0 - верхней границы нет
    float minTemperature = 100.0f;
    float maxTemperature = 0.0f;
    /// секунды игрового времени
    float time = 60.0f;
    /// сколько секунд выше maxTemperature предмет выдерживает
    float endurance = 30.0f;
}

namespace Processes
{
    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    Vector<ProcessDefinition@> definitions;
    bool isLoaded = false;

    void Load()
    {
        isLoaded = true;
        definitions.clear();

        JsonValue json;
        if (!json.LoadLayeredResource("Voidworks/Items/Processes.json"))
            return;

        JsonValueView@ list = json.View().Get("processes");
        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ entry = list.At(i);

            ProcessDefinition@ definition = ProcessDefinition();
            definition.input = Json::GetText(entry, "input");
            definition.content = Json::GetText(entry, "content");
            definition.output = Json::GetText(entry, "output");
            definition.wetOutput = Json::GetText(entry, "wetOutput");
            definition.burntOutput = Json::GetText(entry, "burntOutput");
            definition.count = Json::GetUint(entry, "count", definition.count);
            definition.minTemperature = Json::GetFloat(entry, "minTemperature", definition.minTemperature);
            definition.maxTemperature = Json::GetFloat(entry, "maxTemperature", definition.maxTemperature);
            definition.time = Json::GetFloat(entry, "time", definition.time);
            definition.endurance = Json::GetFloat(entry, "endurance", definition.endurance);

            const bool isValid = definition.content.empty() ? Items::Exists(definition.input) && Items::Exists(definition.output)
                : Contents::Get(definition.content) !is null && (definition.input.empty() || Items::Exists(definition.input));
            if (isValid)
                definitions.pushBack(definition);
        }
    }

    /// Первый подходящий. null - предмет в камере не меняется
    ProcessDefinition@ Find(const String&in item, const ItemData&in data)
    {
        if (!isLoaded)
            Load();

        const String content = data.GetText(ItemKeys::CONTENT);
        for (uint i = 0; i < definitions.size(); ++i) {
            if (definitions[i].content == content && (definitions[i].input == item || (definitions[i].input.empty() && !content.empty())))
                return definitions[i];
        }
        return null;
    }

    ProcessDefinition@ Find(const ItemStack&in stack)
    {
        return stack.IsEmpty() ? null : Find(stack.item, stack.data);
    }

    /// Что выйдет из stack, значением подстановки
    String GetResultLink(const ProcessDefinition@ process, const ItemStack&in stack)
    {
        if (process.content.empty())
            return Items::GetNameLink(process.output);
        const ContentDefinition@ heated = Cooking::GetHeated(stack.data);
        return Items::GetFilledNameLink(stack.item, Contents::GetNameLink(heated is null ? process.content : heated.id));
    }
}

/// ------------------------------------------ состояние ------------------------------------------

class FurnaceState
{
    /// игровое время, до которого состояние посчитано; 0 - печь ещё не топили
    double time = 0.0;
    bool isLit = false;
    /// секунды горения и средний жар топлива в топке
    float fuel = 0.0f;
    float fuelHeat = 0.0f;
    /// номер положения заслонки в FurnaceDefinition::drafts
    uint draft = 1;
    float fire = Furnaces::AMBIENT;
    float walls = Furnaces::AMBIENT;
}

namespace Furnaces
{
    const float AMBIENT = 10.0f;
    /// топливо, попавшее в такую топку, загорается само
    const float IGNITION = 300.0f;
    /// топливо с жаром ниже этого не разжечь: сырые дрова
    const float MIN_LIGHT_HEAT = 620.0f;
    /// с такой температуры топки предметы камеры сохнут
    const float DRYING = 60.0f;
    /// за сколько секунд предмет камеры проходит большую часть пути до температуры топки
    const float ITEM_HEATING = 45.0f;
    /// шаг счёта не больше, секунды
    const double STEP = 2.0;
    const double MAX_STEPS = 2000.0;

    /// Доля пути к равновесию с постоянной времени duration за dt: при любом dt устойчиво
    float Approach(float dt, float duration)
    {
        return dt / (dt + duration);
    }

    /// Минуты и секунды: 3:05
    String FormatTime(float seconds)
    {
        const int left = int(Math::Max(Math::Ceiling(seconds), 0.0f));
        return "" + left / 60 + (left % 60 < 10 ? ":0" : ":") + left % 60;
    }
}

/// Горящий блок для сушки (Drying.as): положение - как у WorldItem
class FireSpot
{
    String body;
    FVector3 position;
    float dryingRadius = 0.0f;
}

class BlockRecord
{
    uint grid = 0;
    uint part = 0;
    /// ячейки хранилища или камеры печи
    Inventory content;
    /// секунды процесса и перегрева предметов камеры
    Vector<float> progress;
    Vector<float> overheat;
    /// градусы предметов камеры; у хранилища пусто: там остывают сами (ItemKeys::HEAT)
    Vector<float> temperatures;
    FurnaceState furnace;

    void Reset(const BuildPartDefinition@ definition, uint gridId, uint partId)
    {
        grid = gridId;
        part = partId;
        const uint size = definition.furnace !is null ? definition.furnace.chamber : definition.storage;
        content.SetSize(size);
        progress.clear();
        overheat.clear();
        temperatures.clear();
        for (uint i = 0; i < size; ++i) {
            progress.pushBack(0.0f);
            overheat.pushBack(0.0f);
            if (definition.furnace !is null)
                temperatures.pushBack(Furnaces::AMBIENT);
        }
    }

    /// Стопка ячейки, как её забирают: предмет камеры - со своей температурой
    ItemStack GetStack(uint slot) const
    {
        ItemStack stack = content.slots[slot];
        if (!stack.IsEmpty() && slot < temperatures.size())
            Heat::Set(stack.data, temperatures[slot], GameClock::Instance().GetTime());
        return stack;
    }

    /// ------------------------------------------ перекладывание ------------------------------------------

    private bool CanAccept(const BuildPartDefinition@ definition, const String&in item, const ItemData&in data) const
    {
        return definition.furnace is null ? definition.IsAccepted(item) : Processes::Find(item, data) !is null;
    }

    private uint GetLimit(const BuildPartDefinition@ definition, const String&in item) const
    {
        return definition.furnace is null ? Items::GetMaxStack(item) : 1;
    }

    private void Put(uint slot, const String&in item, uint count, const ItemData&in data)
    {
        content.slots[slot].item = item;
        content.slots[slot].count = count;
        content.slots[slot].data = data;
        progress[slot] = 0.0f;
        overheat[slot] = 0.0f;
        if (slot < temperatures.size()) {
            temperatures[slot] = Heat::Get(data);
            content.slots[slot].data.Remove(ItemKeys::HEAT);
        }
    }

    /// Предмет камеры стал другим, температура осталась; item пусто - исчез. isBroken - от прежней вещи ничего не осталось
    private void Turn(uint slot, const String&in item, uint count, bool isBroken)
    {
        if (item.empty()) {
            TakeFrom(slot, 0);
            return;
        }

        ItemData data;
        if (!isBroken) {
            data = content.slots[slot].data;
            data.KeepOwn();
        }
        const float temperature = temperatures[slot];
        Put(slot, item, count, data);
        temperatures[slot] = temperature;
    }

    private void TakeFrom(uint slot, uint count)
    {
        content.Take(slot, count);
        progress[slot] = 0.0f;
        overheat[slot] = 0.0f;
    }

    /// Между инвентарём игрока и блоком (Blocks::FIRST_SLOT, ANY_SLOT). count 0 - вся стопка; на чужой предмет вся стопка
    /// меняется местами. Одно и то же выполняют сервер и игрок. false - ничего не изменилось
    bool Transfer(const BuildPartDefinition@ definition, Inventory& inventory, uint from, uint to, uint count)
    {
        const bool isFromBlock = from >= Blocks::FIRST_SLOT;
        const uint source = isFromBlock ? from - Blocks::FIRST_SLOT : from;
        if (isFromBlock ? !content.IsValidSlot(source) : !inventory.IsValidSlot(source))
            return false;

        const ItemStack stack = isFromBlock ? GetStack(source) : inventory.slots[source];
        if (stack.IsEmpty())
            return false;
        if (count == 0 || count > stack.count)
            count = stack.count;

        if (to == Blocks::ANY_SLOT) {
            if (isFromBlock) {
                const uint left = inventory.Add(stack.item, count, stack.data);
                if (left == count)
                    return false;
                TakeFrom(source, count - left);
                return true;
            }

            const uint stored = AddToBlock(definition, stack.item, count, stack.data);
            if (stored > 0)
                inventory.Take(source, stored);
            return stored > 0;
        }

        const bool isToBlock = to >= Blocks::FIRST_SLOT;
        const uint target = isToBlock ? to - Blocks::FIRST_SLOT : to;
        if ((isToBlock ? !content.IsValidSlot(target) : !inventory.IsValidSlot(target)) || (isFromBlock == isToBlock && source == target))
            return false;
        if (isToBlock && !CanAccept(definition, stack.item, stack.data))
            return false;

        const ItemStack present = isToBlock ? GetStack(target) : inventory.slots[target];
        const uint limit = isToBlock ? GetLimit(definition, stack.item) : Items::GetMaxStack(stack.item);

        if (present.IsEmpty() || (present.item == stack.item && present.data.CanMerge(stack.data))) {
            const uint moved = present.count >= limit ? 0 : Items::Min(count, limit - present.count);
            if (moved == 0)
                return false;

            ItemData merged = present.data;
            merged.Merge(present.count, stack.data, moved);
            if (isToBlock)
                Put(target, stack.item, present.count + moved, merged);
            else {
                inventory.slots[target].item = stack.item;
                inventory.slots[target].count = present.count + moved;
                inventory.slots[target].data = merged;
            }

            if (isFromBlock)
                TakeFrom(source, moved);
            else
                inventory.Take(source, moved);
            return true;
        }

        /// обмен: обе стопки целиком и обе помещаются
        if (count < stack.count || count > limit)
            return false;
        if (isFromBlock && (!CanAccept(definition, present.item, present.data) || present.count > GetLimit(definition, present.item)))
            return false;

        if (isToBlock)
            Put(target, stack.item, stack.count, stack.data);
        else
            inventory.slots[target] = stack;
        if (isFromBlock)
            Put(source, present.item, present.count, present.data);
        else
            inventory.slots[source] = present;
        return true;
    }

    /// Сколько поместилось
    private uint AddToBlock(const BuildPartDefinition@ definition, const String&in item, uint count, const ItemData&in data)
    {
        if (!CanAccept(definition, item, data))
            return 0;

        const uint limit = GetLimit(definition, item);
        uint left = count;
        for (int pass = 0; pass < 2; ++pass) {
            for (uint i = 0; i < content.slots.size() && left > 0; ++i) {
                const bool isStarted = !content.slots[i].IsEmpty();
                if (isStarted != (pass == 0)
                    || (isStarted && (!(content.slots[i].item == item) || content.slots[i].count >= limit || !content.slots[i].data.CanMerge(data))))
                    continue;

                const uint stored = isStarted ? content.slots[i].count : 0;
                const uint added = Items::Min(left, limit - stored);
                ItemData merged = content.slots[i].data;
                merged.Merge(stored, data, added);
                Put(i, item, stored + added, merged);
                left -= added;
            }
        }
        return count - left;
    }

    /// ------------------------------------------ огонь ------------------------------------------

    /// Сколько штук топлива ещё поместится в топку
    uint GetFuelRoom(const FurnaceDefinition@ definition, const ItemDefinition@ fuel) const
    {
        const float room = definition.capacity - furnace.fuel;
        return definition.isSealed || fuel is null || fuel.fuel <= 0.0f || room <= 0.0f ? 0 : uint(room / fuel.fuel + 0.02f);
    }

    /// Блок только что достроен: топливо, с которым он ставится (FurnaceDefinition::startFuel)
    void Start(const FurnaceDefinition@ definition, double now)
    {
        furnace.time = now;
        if (definition.startFuel <= 0.0f)
            return;

        furnace.fuel = Math::Min(definition.startFuel, definition.capacity);
        furnace.fuelHeat = definition.startHeat;
        furnace.isLit = definition.isStartLit;
    }

    /// Хватит ли горящему топлива на одно кипячение (FurnaceDefinition::boilFuel)
    bool CanBoil(const FurnaceDefinition@ definition) const
    {
        return definition.boilFuel > 0.0f && furnace.isLit && furnace.fuel >= definition.boilFuel;
    }

    /// Прогорел блок с burnsAway: его деталь пора убрать
    bool IsBurnedAway(const FurnaceDefinition@ definition) const
    {
        return definition.burnsAway && !furnace.isLit && furnace.fuel <= 0.0f && furnace.time > 0.0;
    }

    /// Холодное топливо сбивает жар, а в горячей топке загорается само. moisture - его влажность, 0..1
    void AddFuel(const FurnaceDefinition@ definition, const ItemDefinition@ fuel, uint count, float moisture)
    {
        const float added = fuel.GetBurnTime(moisture) * float(count);
        furnace.fuelHeat = (furnace.fuelHeat * furnace.fuel + fuel.GetBurnHeat(moisture) * added) / (furnace.fuel + added);
        furnace.fuel += added;
        furnace.isLit = furnace.isLit || furnace.fire >= Furnaces::IGNITION;
        furnace.fire -= (furnace.fire - Furnaces::AMBIENT) * 0.3f * Math::Min(added / definition.capacity, 1.0f);
    }

    /// Довести печь до игрового времени now
    void Advance(const FurnaceDefinition@ definition, double now)
    {
        const double left = now - furnace.time;
        const bool isCold = !furnace.isLit && furnace.walls < Furnaces::AMBIENT + 0.5f && furnace.fire < Furnaces::AMBIENT + 0.5f;
        if (furnace.time <= 0.0 || left <= 0.0 || isCold) {
            furnace.time = now;
            return;
        }

        double step = Furnaces::STEP;
        if (left > step * Furnaces::MAX_STEPS)
            step = left / Furnaces::MAX_STEPS;

        for (double passed = 0.0; passed < left; passed += step)
            Step(definition, float(left - passed < step ? left - passed : step));
        furnace.time = now;
    }

    private void Step(const FurnaceDefinition@ definition, float dt)
    {
        const FurnaceDraft@ draft = definition.drafts[furnace.draft < definition.drafts.size() ? furnace.draft : 0];

        float target = furnace.walls;
        if (furnace.isLit) {
            furnace.fuel -= draft.rate * dt;
            if (furnace.fuel <= 0.0f) {
                furnace.fuel = 0.0f;
                furnace.isLit = false;
            }
            else
                target = GetFlame(definition, draft);
        }

        furnace.fire += (target - furnace.fire) * Furnaces::Approach(dt, definition.fireTime);
        const float cooling = definition.wallCooling / (furnace.isLit ? 1.0f : draft.leak);
        furnace.walls += (furnace.fire - furnace.walls) * Furnaces::Approach(dt, definition.wallHeating)
            - (furnace.walls - Furnaces::AMBIENT) * Furnaces::Approach(dt, cooling);

        for (uint i = 0; i < content.slots.size(); ++i) {
            if (!content.slots[i].IsEmpty())
                StepProcess(i, dt);
        }
    }

    /// Температура, к которой идёт топка с огнём
    private float GetFlame(const FurnaceDefinition@ definition, const FurnaceDraft@ draft) const
    {
        const float heat = furnace.fuelHeat - Furnaces::AMBIENT;
        return GetFlame(definition, draft, Math::Clamp((furnace.walls - Furnaces::AMBIENT) / (heat * 0.55f), 0.0f, 1.0f));
    }

    /// warmth - насколько прогреты стенки, 0..1
    private float GetFlame(const FurnaceDefinition@ definition, const FurnaceDraft@ draft, float warmth) const
    {
        const float heat = furnace.fuelHeat - Furnaces::AMBIENT;
        const float filling = Math::Min(furnace.fuel / (definition.capacity * draft.need), 1.0f);
        return Furnaces::AMBIENT + heat * draft.heat * (0.55f + 0.45f * filling) * (0.6f + 0.4f * warmth);
    }

    /// Выше этой температуры топку не прогреют дрова, которые сейчас в ней, с заслонкой draft
    float GetFireLimit(const FurnaceDefinition@ definition, uint draft) const
    {
        return GetFlame(definition, definition.drafts[draft < definition.drafts.size() ? draft : 0], 1.0f);
    }

    /// Разница жара топки и необожжённой глины в ячейке, доля той, которую выдержат её кривые стенки: больше 1 - расколется.
    /// 0 - это не она или стенки ровные
    float GetHeatGap(uint slot) const
    {
        const ProcessDefinition@ process = Processes::Find(content.slots[slot]);
        if (process is null || process.wetOutput.empty() || !PotteryQuality::IsFragile(content.slots[slot].data))
            return 0.0f;
        return Math::Max(furnace.fire - temperatures[slot], 0.0f) / PotteryQuality::GetHeatGap(content.slots[slot].data);
    }

    /// Предмет греется от топки. Сырое сначала высыхает, а глина, если не успела, трескается
    private void StepProcess(uint slot, float dt)
    {
        const float temperature = temperatures[slot] + (furnace.fire - temperatures[slot]) * Furnaces::Approach(dt, Furnaces::ITEM_HEATING);
        temperatures[slot] = temperature;

        const ProcessDefinition@ process = Processes::Find(content.slots[slot]);
        if (process !is null && !process.wetOutput.empty() && temperature > Heat::CRACK_TEMPERATURE
            && Drying::GetMoisture(content.slots[slot].data) > Heat::CRACK_MOISTURE) {
            Turn(slot, process.wetOutput, 1, true);
            return;
        }
        if (GetHeatGap(slot) > 1.0f) {
            overheat[slot] += dt;
            if (overheat[slot] >= PotteryQuality::ENDURANCE) {
                Turn(slot, process.wetOutput, 1, true);
                return;
            }
        }

        if (furnace.fire >= Furnaces::DRYING && Drying::Dry(content.slots[slot].item, content.slots[slot].data, dt * Drying::CHAMBER_SPEED))
            return;
        if (process is null || temperature < process.minTemperature)
            return;

        if (process.maxTemperature > 0.0f && temperature > process.maxTemperature) {
            overheat[slot] += dt;
            if (overheat[slot] >= process.endurance)
                Turn(slot, process.burntOutput, 1, true);
            return;
        }

        progress[slot] += dt;
        if (progress[slot] < process.time)
            return;

        if (!process.content.empty()) {
            Cooking::Heat(content.slots[slot].data);
            progress[slot] = 0.0f;
            overheat[slot] = 0.0f;
        }
        else
            Turn(slot, process.output, process.count, false);
    }

    /// Сколько градусов печь добавляет на расстоянии distance: греют стенки, поэтому и после огня
    float GetHeatAt(const FurnaceDefinition@ definition, float distance) const
    {
        const float closeness = 1.0f - distance / definition.heatRadius;
        if (closeness <= 0.0f)
            return 0.0f;

        return GetHeat(definition) * closeness * closeness * (3.0f - 2.0f * closeness);
    }

    /// Жар стенок: heat у прогретых до heatTemperature
    float GetHeat(const FurnaceDefinition@ definition) const
    {
        return definition.heat * Math::Clamp((furnace.walls - Furnaces::AMBIENT) / (definition.heatTemperature - Furnaces::AMBIENT), 0.0f, 1.0f);
    }
}
