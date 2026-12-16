/// Копание ландшафта: ЛКМ - вырезать грунт, ПКМ - насыпать, в точке, куда смотрит камера (до reach метров).
/// Копает только инструмент в руке (Items.json: tool dig, digRadius, digStrength, digInterval), каждый взмах изнашивает его.
/// Насыпать можно и руками: кисть fillRadius и fillStrength.
/// Выкопанный мышью грунт - предметы по материалу под кистью (Ground.as) в рюкзак, засыпка тратит грунт из инвентаря
/// (Items.json: fillVolume) - тот, что подходит материалу под кистью (Ground::GetFillItem).
/// Своя правка применяется сразу и уходит серверу командой TerrainEditCommand; сервер (NetworkConsole) запоминает ее
/// и рассылает игрокам, подписанным на то же тело.
/// Игрок подписан на правки своего опорного тела: при входе в игру и смене опорного тела он просит сервер
/// все правки нового тела (TerrainEditsSnapshot), они заменяют то, что было у него для этого тела раньше.
/// Правки остальных тел у игрока остаются с последнего посещения и обновятся при возвращении.
/// Копать можно только после набора правок опорного тела.
/// Террейн - поверхность опорного тела CelestialSystem: включена только она, поэтому луч попадает в нее.
/// Консоль: dig <вперёд> <вправо> <вниз> [радиус] [раз] [fill] - кисть в точке со сдвигом в метрах от камеры по горизонту
/// (как копание мышью, вместе с отправкой серверу, но без выхода грунта, его траты и твёрдости); fill - насыпать.
/// water [м³] [секунды] [<вперёд> <вправо> <вверх>] - налить воду за указанное время в точку со сдвигом в метрах от камеры
/// по горизонту (как у dig, но вверх), а без сдвига - под прицел (до waterReach метров); water stop - перестать.
/// Вода только у этого игрока: по сети она не передаётся.

namespace TerrainEdits
{
    /// Выставляет TerrainDigger каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    TerrainDigger@ digger;

    void Apply(const TerrainEditCommand&in edit)
    {
        if (digger !is null)
            digger.Apply(edit);
    }

    void ApplySnapshot(const TerrainEditsSnapshot&in snapshot)
    {
        if (digger !is null)
            digger.ApplySnapshot(snapshot);
    }

    /// Все правки опорного тела применены
    bool IsSynced()
    {
        return digger !is null && digger.IsSynced();
    }

    /// Поверхность опорного тела, null - её нет
    Terrain@ GetTerrain()
    {
        return digger is null ? null : digger.GetTerrain();
    }

    /// Что сделают кнопки мыши с грунтом под прицелом, пусто - ничего
    String GetPrompt()
    {
        return digger is null ? "" : digger.GetPrompt();
    }
}

class TerrainDigger : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<GameObject> camera;
    EntityRef<GameObject> solarSystem;

    float reach = 5.0f;
    /// кисть консольной команды dig
    float radius = 2.0f;
    /// на сколько метров сдвигается поверхность в центре кисти за одно срабатывание
    float strength = 0.5f;
    /// Засыпка: кисть и секунд между срабатываниями, пока кнопка зажата. Кисть меньше метра (шаг сетки плотности) может не
    /// задеть ни одной её точки
    float fillRadius = 1.2f;
    float fillStrength = 0.15f;
    float fillInterval = 0.5f;
    float promptInterval = 0.25f;
    float waterReach = 50.0f;

    /// тело, на правки которого подписан игрок; пусто - не подписан
    private String m_subscribedBody;
    private CelestialBody@ m_subscribedBodyHandle;
    private bool m_isSynced = false;
    private float m_cooldown = 0.0f;
    private String m_prompt;
    private float m_promptTimer = 0.0f;
    /// в панели выбран грунт для засыпки; верно для PlayerInventory::GetRevision m_selectionRevision
    private bool m_isFillSelected = false;
    private uint m_selectionRevision = 0xffffffff;
    /// команда water: м³ в секунду и сколько секунд ещё лить
    private float m_waterRate = 0.0f;
    private float m_waterTime = 0.0f;
    /// точка команды water в координатах террейна; без неё вода льётся под прицел
    private bool m_hasWaterPoint = false;
    private FVector3 m_waterPoint;
    /// правки, применённые к террейнам с последнего сброса их тела, в порядке применения
    private Vector<TerrainEditCommand> m_appliedEdits;
    /// выкопанное, ещё не отправленное серверу: доли штук предметов m_yieldItems
    private Vector<String> m_yieldItems;
    private Vector<float> m_yieldAmounts;
    /// м³ засыпки, уже оплаченные предметом m_fillItem
    private float m_fillCredit = 0.0f;
    private String m_fillItem;
    /// последняя непустая проба грунта под кистью мыши, в координатах террейна
    private TerrainMaterialSample m_lastSample;
    private FVector3 m_lastSamplePosition;

    /// выключенная вода, которую нужно включить через m_waterResetUpdates обновлений
    private WaterSystem@ m_resetWater;
    private uint m_waterResetUpdates = 0;

    private CelestialSystem@ m_system;
    private LayerMask m_anyLayers;

    void Awake()
    {
        GameObject@ systemObject = solarSystem.get();
        if (systemObject !is null)
            systemObject.GetComponent(@m_system);

        @TerrainEdits::digger = this;
        ConsoleCommands::Register("dig", "dig <forward> <right> <down> [radius] [times] [fill]", "dig or fill terrain at an offset from the camera", this);
        ConsoleCommands::Register("edits", "edits", "number of terrain edits applied to every body", this);
        ConsoleCommands::Register("water", "water [m3] [seconds] [<forward> <right> <up>] | water stop", "pour water at an offset from the camera or at the crosshair, 10 m3 over 1 s by default", this);
        ConsoleCommands::Register("material", "material [radius]", "terrain materials under the crosshair: id and share", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
        @TerrainEdits::digger = null;
    }

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (command == "water")
            return PourCommand(arguments, output);

        if (command == "edits") {
            output = "terrain edits: " + m_appliedEdits.size();
            return true;
        }

        if (command == "material")
            return MaterialCommand(arguments, output);

        if (!(command == "dig"))
            return false;

        Vector<String> words = arguments.SplitWords();
        if (words.size() < 3) {
            output = "usage: dig <forward> <right> <down> [radius] [times] [fill]";
            return true;
        }

        GameObject@ cameraObject = camera.get();
        CelestialBody@ body = m_system !is null ? m_system.referenceBody.get() : null;
        Terrain@ terrain = body !is null ? FindTerrain(body) : null;
        if (cameraObject is null || terrain is null || !m_isSynced) {
            output = "no terrain to dig";
            return true;
        }

        Transform@ cameraTransform = cameraObject.GetTransform();
        const FVector3 origin = cameraTransform.GetGlobalTranslation();
        const FVector3 up = terrain.GetUpDirection(origin);
        FVector3 forward = cameraTransform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));
        forward = forward - up * forward.Dot(up);
        forward = forward / forward.Length();
        const FVector3 right = up.Cross(forward);

        const FVector3 point = origin + forward * words[0].ToFloat(0.0f) + right * words[1].ToFloat(0.0f) - up * words[2].ToFloat(0.0f);
        const float brush = words.size() > 3 ? words[3].ToFloat(radius) : radius;
        const int times = words.size() > 4 ? int(words[4].ToFloat(1.0f)) : 1;
        const bool isAdditive = words.size() > 5 && words[5] == "fill";

        for (int i = 0; i < times; ++i) {
            TerrainEditCommand edit;
            edit.body = body.GetGameObject().GetName();
            edit.position = terrain.ToTerrainSpace(point);
            edit.radius = brush;
            edit.strength = strength;
            edit.isAdditive = isAdditive;

            Apply(edit);

            SerializedValue data;
            if (data.Store(edit))
                Session::client.Send(data);
        }

        const FVector3 local = terrain.ToTerrainSpace(point);
        Structures::OnTerrainEdited(local, brush);
        output = (isAdditive ? "filled" : "dug") + " " + times + "x r " + brush + " at " + String::FromFloat(local.x, 1) + " "
            + String::FromFloat(local.y, 1) + " " + String::FromFloat(local.z, 1);
        return true;
    }

    void Update(float dt)
    {
        @TerrainEdits::digger = this;
        UpdateWaterReset();

        if (!Session::IsInGame()) {
            if (!m_subscribedBody.empty())
                ResetTerrains();

            m_subscribedBody = "";
            @m_subscribedBodyHandle = null;
            m_isSynced = false;
            return;
        }

        UpdateSubscription();
        UpdatePour(dt);

        m_cooldown -= dt;

        Input@ input = Input::Instance();
        if (!m_isSynced || input.IsKeyboardCaptured() || PlayerItems::IsInventoryOpen() || TerrainObjectsNetwork::IsHarvesting()
            || PlayerControl::IsBlocked() || Building::IsActive()) {
            ClearPrompt();
            return;
        }

        ItemDefinition@ tool = GetDigTool();
        UpdatePrompt(tool, dt);
        if (m_cooldown > 0.0f)
            return;

        const bool isDigging = input.GetMouse(MouseCode::MouseLeft);
        const bool isFilling = input.GetMouse(MouseCode::MouseRight);
        if (isDigging == isFilling)
            return;

        if (isDigging && tool is null) {
            FVector3 ground;
            if (input.GetMouseDown(MouseCode::MouseLeft) && FindGround(ground))
                Notify("notice.need_dig_tool");
            return;
        }

        if (Edit(tool, isFilling))
            m_cooldown = isFilling ? fillInterval : tool.digInterval;
    }

    String GetPrompt() const
    {
        return m_prompt;
    }

    /// null - в руке нет копающего инструмента
    private ItemDefinition@ GetDigTool() const
    {
        ItemDefinition@ held = PlayerItems::local !is null ? PlayerItems::local.GetHeldDefinition() : null;
        return held !is null && held.tool == "dig" ? held : null;
    }

    private void ClearPrompt()
    {
        m_promptTimer = 0.0f;
        if (!m_prompt.empty())
            m_prompt = "";
    }

    private void UpdatePrompt(const ItemDefinition@ tool, float dt)
    {
        PlayerInventory@ inventory = PlayerItems::local;
        if (inventory !is null && inventory.GetRevision() != m_selectionRevision) {
            m_selectionRevision = inventory.GetRevision();
            const ItemDefinition@ selected = Items::Get(inventory.GetSlotItem(inventory.GetSelected()));
            m_isFillSelected = selected !is null && selected.fillVolume > 0.0f;
            m_promptTimer = 0.0f;
        }

        if (inventory is null || (tool is null && !m_isFillSelected)) {
            ClearPrompt();
            return;
        }

        m_promptTimer -= dt;
        if (m_promptTimer > 0.0f)
            return;
        m_promptTimer = promptInterval;

        FVector3 ground;
        Terrain@ terrain = GetTerrain();
        if (terrain is null || !FindGround(ground)) {
            ClearPrompt();
            return;
        }

        /// проба пуста, пока чанк перестраивается: подсказка остаётся прежней
        TerrainMaterialSample sample = terrain.SampleMaterial(terrain.ToTerrainSpace(ground), fillRadius);
        if (sample.GetCount() == 0)
            return;

        String text;
        if (tool !is null && Ground::GetHardShare(sample, tool.digPower) <= Ground::HARD_SHARE)
            text = Localization::Get("hud.dig");

        ItemDefinition@ needed;
        const ItemDefinition@ fill = FindFillItem(inventory, sample, needed);
        if (fill !is null)
            text += (text.empty() ? "" : "   ") + Localization::Get("hud.fill", "item", Items::GetNameLink(fill.id));
        m_prompt = text;
    }

    /// Грунт под прицелом. false - его нет или его заслоняет постройка
    private bool FindGround(FVector3&out position) const
    {
        GameObject@ cameraObject = camera.get();
        if (cameraObject is null)
            return false;

        Transform@ cameraTransform = cameraObject.GetTransform();
        const FVector3 direction = cameraTransform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));
        Optional<RayCastHit>@ hit = RayCast3D::Instance().CastSingle(cameraTransform.GetGlobalTranslation(), direction, reach, m_anyLayers);
        if (hit is null || !hit.hasValue())
            return false;
        if (Structures::local !is null && Structures::local.FindByObject(hit.get().GetSceneObject()) !is null)
            return false;

        position = hit.get().position;
        return true;
    }

    bool IsSynced() const
    {
        return m_isSynced;
    }

    Terrain@ GetTerrain()
    {
        CelestialBody@ body = m_system is null ? null : m_system.referenceBody.get();
        return body is null ? null : FindTerrain(body);
    }

    /// Игра закончилась: следующий мир начинается с нетронутого грунта и воды
    private void ResetTerrains()
    {
        Terrain@ reference = FindTerrain(m_subscribedBody);
        if (reference !is null)
            reference.ClearDeformations();

        for (uint i = 0; i < m_appliedEdits.size(); ++i) {
            if (m_appliedEdits[i].body == m_subscribedBody || (i > 0 && m_appliedEdits[i].body == m_appliedEdits[i - 1].body))
                continue;

            Terrain@ terrain = FindTerrain(m_appliedEdits[i].body);
            if (terrain !is null)
                terrain.ClearDeformations();
        }
        m_appliedEdits.clear();
        m_waterTime = 0.0f;

        @m_resetWater = PlanetWater::Find(m_system);
        if (m_resetWater !is null) {
            m_resetWater.SetEnabled(false);
            m_waterResetUpdates = 2;
        }
    }

    /// Выключенная вода забывает симуляцию и уровни водоёмов; выключение применяется не сразу
    private void UpdateWaterReset()
    {
        if (m_resetWater is null)
            return;

        if (m_waterResetUpdates > 0) {
            --m_waterResetUpdates;
            return;
        }

        m_resetWater.SetEnabled(true);
        @m_resetWater = null;
    }

    private bool PourCommand(const String&in arguments, String&out output)
    {
        Vector<String> words = arguments.SplitWords();
        if (words.size() > 0 && words[0] == "stop") {
            m_waterTime = 0.0f;
            output = "water stopped";
            return true;
        }

        const float volume = words.size() > 0 ? words[0].ToFloat(10.0f) : 10.0f;
        const float seconds = words.size() > 1 ? words[1].ToFloat(1.0f) : 1.0f;
        if (volume <= 0.0f || seconds <= 0.0f || (words.size() > 2 && words.size() < 5)) {
            output = "usage: water [m3] [seconds] [<forward> <right> <up>] | water stop";
            return true;
        }

        if (PlanetWater::Find(m_system) is null) {
            output = "no water on this body";
            return true;
        }

        m_hasWaterPoint = words.size() >= 5;
        if (m_hasWaterPoint) {
            GameObject@ cameraObject = camera.get();
            CelestialBody@ body = m_system !is null ? m_system.referenceBody.get() : null;
            Terrain@ terrain = body !is null ? FindTerrain(body) : null;
            if (cameraObject is null || terrain is null) {
                output = "no terrain to pour on";
                return true;
            }

            Transform@ cameraTransform = cameraObject.GetTransform();
            const FVector3 origin = cameraTransform.GetGlobalTranslation();
            const FVector3 up = terrain.GetUpDirection(origin);
            FVector3 forward = cameraTransform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));
            forward = forward - up * forward.Dot(up);
            forward = forward / forward.Length();
            const FVector3 right = up.Cross(forward);

            const FVector3 point = origin + forward * words[2].ToFloat(0.0f) + right * words[3].ToFloat(0.0f) + up * words[4].ToFloat(0.0f);
            m_waterPoint = terrain.ToTerrainSpace(point);
        }

        m_waterRate = volume / seconds;
        m_waterTime = seconds;
        output = "pouring " + volume + " m3 for " + seconds + " s ";
        if (m_hasWaterPoint) {
            output += "at " + String::FromFloat(m_waterPoint.x, 1) + " " + String::FromFloat(m_waterPoint.y, 1) + " " + String::FromFloat(m_waterPoint.z, 1);
        }
        else {
            output += "at the crosshair";
        }
        return true;
    }

    /// Вода льётся в точку команды, а без неё - туда, куда смотрит камера сейчас
    private void UpdatePour(float dt)
    {
        if (m_waterTime <= 0.0f)
            return;

        const float step = dt < m_waterTime ? dt : m_waterTime;
        m_waterTime -= dt;

        WaterSystem@ water = PlanetWater::Find(m_system);
        GameObject@ cameraObject = camera.get();
        CelestialBody@ body = m_system !is null ? m_system.referenceBody.get() : null;
        Terrain@ terrain = body !is null ? FindTerrain(body) : null;
        if (water is null || cameraObject is null || terrain is null)
            return;

        Transform@ cameraTransform = cameraObject.GetTransform();
        const FVector3 origin = cameraTransform.GetGlobalTranslation();
        FVector3 direction = cameraTransform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));
        FVector3 center;

        if (m_hasWaterPoint) {
            /// Координаты террейна - сдвиг мировых: точка переводится обратно по сдвигу у любой мировой точки
            center = m_waterPoint + (origin - terrain.ToTerrainSpace(origin));
        }
        else {
            Optional<RayCastHit>@ hit = RayCast3D::Instance().CastSingle(origin, direction, waterReach, LayerMask());
            if (hit is null || !hit.hasValue())
                return;
            center = hit.get().position + terrain.GetUpDirection(hit.get().position) * 0.5f;
        }

        const FVector3 up = terrain.GetUpDirection(center);
        FVector3 forward = direction - up * direction.Dot(up);
        if (forward.Length() < 0.001f)
            forward = up.Cross(FVector3(1.0f, 0.0f, 0.0f));
        forward = forward / forward.Length();
        const FVector3 right = up.Cross(forward);

        /// Вся вода в одной клетке сжалась бы давлением и ударила фонтаном: она делится между клеткой под прицелом и
        /// четырьмя вокруг
        const float amount = m_waterRate * step / 5.0f;
        water.AddWater(center, amount);
        water.AddWater(center + forward, amount);
        water.AddWater(center - forward, amount);
        water.AddWater(center + right, amount);
        water.AddWater(center - right, amount);
    }

    private void UpdateSubscription()
    {
        if (m_system is null)
            return;

        CelestialBody@ body = m_system.referenceBody.get();
        if (body is null || body is m_subscribedBodyHandle)
            return;

        /// имя тела - новая строка при каждом запросе: подписка сверяется по самому телу
        const String bodyName = body.GetGameObject().GetName();
        if (bodyName == m_subscribedBody) {
            @m_subscribedBodyHandle = body;
            return;
        }

        TerrainEditsRequest request;
        request.body = bodyName;

        SerializedValue data;
        if (!data.Store(request) || !Session::client.Send(data))
            return;

        m_subscribedBody = bodyName;
        @m_subscribedBodyHandle = body;
        m_isSynced = false;
    }

    private bool MaterialCommand(const String&in arguments, String&out output)
    {
        GameObject@ cameraObject = camera.get();
        CelestialBody@ body = m_system !is null ? m_system.referenceBody.get() : null;
        Terrain@ terrain = body !is null ? FindTerrain(body) : null;
        if (cameraObject is null || terrain is null) {
            output = "no terrain";
            return true;
        }

        Transform@ cameraTransform = cameraObject.GetTransform();
        const FVector3 origin = cameraTransform.GetGlobalTranslation();
        const FVector3 direction = cameraTransform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));
        Optional<RayCastHit>@ hit = RayCast3D::Instance().CastSingle(origin, direction, reach, LayerMask());
        if (hit is null || !hit.hasValue()) {
            output = "no ground under the crosshair";
            return true;
        }

        const float sampleRadius = arguments.empty() ? radius : arguments.ToFloat(radius);
        TerrainMaterialSample sample = terrain.SampleMaterial(terrain.ToTerrainSpace(hit.get().position), sampleRadius);
        output = "materials:";
        for (uint i = 0; i < sample.GetCount(); ++i)
            output += " " + sample.GetId(i) + "=" + String::FromFloat(sample.GetWeightAt(i), 2) + " " + Ground::GetName(sample.GetId(i));
        if (sample.GetCount() == 0)
            output += " none";
        return true;
    }

    /// tool нужен только для копания
    private bool Edit(const ItemDefinition@ tool, bool isAdditive)
    {
        CelestialBody@ body = m_system is null ? null : m_system.referenceBody.get();
        Terrain@ terrain = body is null ? null : FindTerrain(body);
        FVector3 ground;
        if (terrain is null || PlayerItems::local is null || !FindGround(ground))
            return false;

        TerrainEditCommand command;
        command.body = body.GetGameObject().GetName();
        command.position = terrain.ToTerrainSpace(ground);
        command.radius = isAdditive ? fillRadius : tool.digRadius;
        command.strength = isAdditive ? fillStrength : tool.digStrength;
        command.isAdditive = isAdditive;

        const float volume = Ground::GetEditVolume(command.radius, command.strength);
        TerrainMaterialSample sample = terrain.SampleMaterial(command.position, command.radius);
        if (sample.GetCount() > 0) {
            m_lastSample = sample;
            m_lastSamplePosition = command.position;
        }
        else {
            /// Чанк под кистью ещё перестраивается после прошлой правки, и проба пуста
            if (m_lastSample.GetCount() == 0 || (m_lastSamplePosition - command.position).Length() > command.radius)
                return false;
            sample = m_lastSample;
        }

        if (isAdditive) {
            ItemDefinition@ needed;
            const ItemDefinition@ fill = FindFillItem(PlayerItems::local, sample, needed);
            if (fill is null || !PayFill(fill, volume)) {
                if (needed !is null && Vitals::local !is null)
                    Vitals::local.Notify(Localization::Get("notice.no_fill", "item", Items::GetNameLink(needed.id)));
                return true;
            }
        }
        else if (Ground::GetHardShare(sample, tool.digPower) > Ground::HARD_SHARE) {
            Notify("notice.ground_too_hard");
            return true;
        }

        Apply(command);
        Structures::OnTerrainEdited(command.position, command.radius);

        SerializedValue data;
        if (data.Store(command))
            Session::client.Send(data);

        Sounds::PlayNext("dig", 0.6f);
        if (isAdditive)
            return true;

        PlayerItems::local.UseHeldTool(1);
        AddYield(sample, volume, ground, terrain.GetUpDirection(ground));
        return true;
    }

    /// Доли штук копятся между срабатываниями: серверу уходят только целые
    private void AddYield(const TerrainMaterialSample&in sample, float volume, const FVector3&in position, const FVector3&in up)
    {
        for (uint i = 0; i < sample.GetCount(); ++i) {
            GroundMaterial@ material = Ground::Find(sample.GetId(i));
            if (material is null)
                continue;

            const float materialVolume = volume * sample.GetWeightAt(i);
            for (uint j = 0; j < material.drops.size(); ++j) {
                const int index = FindYield(material.drops[j].item);
                m_yieldAmounts[uint(index)] += materialVolume / material.drops[j].volume;
            }
        }

        Vector<String> items;
        Vector<uint> counts;
        for (uint i = 0; i < m_yieldItems.size(); ++i) {
            const uint whole = uint(m_yieldAmounts[i]);
            if (whole == 0)
                continue;

            items.pushBack(m_yieldItems[i]);
            counts.pushBack(whole);
            m_yieldAmounts[i] -= float(whole);
        }

        if (items.size() > 0 && PlayerItems::local !is null)
            PlayerItems::local.SendYield(items, counts, position, up);
    }

    private int FindYield(const String&in item)
    {
        for (uint i = 0; i < m_yieldItems.size(); ++i) {
            if (m_yieldItems[i] == item)
                return int(i);
        }

        m_yieldItems.pushBack(item);
        m_yieldAmounts.pushBack(0.0f);
        return int(m_yieldItems.size()) - 1;
    }

    /// Засыпка платит предметом definition; лишнее за последнюю штуку идёт в следующие засыпки им же. Хватает только на
    /// часть - насыпается всё равно
    private bool PayFill(const ItemDefinition@ definition, float volume)
    {
        if (!(m_fillItem == definition.id)) {
            m_fillItem = definition.id;
            m_fillCredit = 0.0f;
        }
        if (m_fillCredit >= volume) {
            m_fillCredit -= volume;
            return true;
        }

        PlayerInventory@ inventory = PlayerItems::local;
        const uint needed = uint(Math::Ceiling((volume - m_fillCredit) / definition.fillVolume));
        const uint available = inventory.CountItem(definition.id);
        const uint count = needed < available ? needed : available;
        if (!inventory.Spend(definition.id, count))
            return false;

        m_fillCredit = Math::Max(m_fillCredit + float(count) * definition.fillVolume - volume, 0.0f);
        return true;
    }

    /// Грунт из инвентаря, подходящий пробе sample: выбранный в панели, иначе для материала, которого в ней больше.
    /// null - такого при себе нет; needed - что нужно главному материалу
    private ItemDefinition@ FindFillItem(PlayerInventory@ inventory, const TerrainMaterialSample&in sample, ItemDefinition@&out needed) const
    {
        const String selected = inventory.GetSlotItem(inventory.GetSelected());
        ItemDefinition@ found;
        float foundWeight = 0.0f;
        float neededWeight = 0.0f;
        for (uint i = 0; i < sample.GetCount(); ++i) {
            ItemDefinition@ definition = Ground::GetFillItem(sample.GetId(i));
            if (definition is null)
                continue;

            const float weight = sample.GetWeightAt(i);
            if (weight > neededWeight) {
                neededWeight = weight;
                @needed = definition;
            }
            if (weight < Ground::FILL_SHARE || inventory.CountItem(definition.id) == 0)
                continue;
            if (definition.id == selected)
                return definition;
            if (weight > foundWeight) {
                foundWeight = weight;
                @found = definition;
            }
        }
        return found;
    }

    private void Notify(const String&in textId)
    {
        if (Vitals::local !is null)
            Vitals::local.Notify(Localization::Get(textId));
    }

    void Apply(const TerrainEditCommand&in edit)
    {
        Terrain@ terrain = FindTerrain(edit.body);
        if (terrain is null)
            return;

        TerrainDeformation deformation;
        deformation.position = edit.position;
        deformation.size = FVector3(edit.radius, edit.radius, edit.radius);
        deformation.strength = edit.strength;
        deformation.shape = TerrainDeformationShape::Sphere;
        deformation.isAdditive = edit.isAdditive;
        terrain.AddLocalDeformation(deformation);

        m_appliedEdits.pushBack(edit);
    }

    /// Правки тела, пришедшие до набора, в нем уже есть: сервер добавляет правку в журнал до того, как разослать,
    /// а набор отправляет в момент подписки
    void ApplySnapshot(const TerrainEditsSnapshot&in snapshot)
    {
        /// Террейн выключенного тела хранит правки: при возвращении применяется только то, чего у него ещё нет
        int applied = CountAppliedPrefix(snapshot);
        if (applied < 0) {
            Terrain@ terrain = FindTerrain(snapshot.body);
            if (terrain !is null)
                terrain.ClearDeformations();

            for (int i = int(m_appliedEdits.size()) - 1; i >= 0; --i) {
                if (m_appliedEdits[i].body == snapshot.body)
                    m_appliedEdits.erase(i);
            }
            applied = 0;
        }

        for (uint i = uint(applied); i < snapshot.edits.size(); ++i)
            Apply(snapshot.edits[i]);

        /// набор тела, с которого игрок уже улетел, не открывает копание на новом
        if (snapshot.body == m_subscribedBody)
            m_isSynced = true;
    }

    /// Сколько первых правок набора уже применено к террейну в том же порядке; -1 - применённое расходится с набором
    /// или не известно: после перезагрузки скриптов список пуст, а правки остались в террейне
    private int CountAppliedPrefix(const TerrainEditsSnapshot&in snapshot)
    {
        uint count = 0;
        for (uint i = 0; i < m_appliedEdits.size(); ++i) {
            if (!(m_appliedEdits[i].body == snapshot.body))
                continue;

            if (count >= snapshot.edits.size() || !IsSameEdit(m_appliedEdits[i], snapshot.edits[count]))
                return -1;

            ++count;
        }

        if (count == 0)
            return -1;
        return int(count);
    }

    private bool IsSameEdit(const TerrainEditCommand&in left, const TerrainEditCommand&in right)
    {
        return left.position.x == right.position.x && left.position.y == right.position.y && left.position.z == right.position.z &&
            left.radius == right.radius && left.strength == right.strength && left.isAdditive == right.isAdditive;
    }

    private Terrain@ FindTerrain(const String&in bodyName)
    {
        if (m_system is null)
            return null;

        CelestialBody@ body = m_system.FindBodyByName(bodyName);
        if (body is null)
            return null;

        return FindTerrain(body);
    }

    private Terrain@ FindTerrain(CelestialBody@ body)
    {
        GameObject@ surface = body.surface.get();
        if (surface is null)
            return null;

        Terrain@ terrain;
        if (!surface.GetComponent(@terrain))
            return null;

        return terrain;
    }
}
