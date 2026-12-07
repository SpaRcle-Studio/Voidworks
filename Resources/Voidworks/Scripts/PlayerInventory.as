/// Предметы у игрока: копия своего инвентаря, выбранная ячейка панели, предметы мира на опорном теле и их вид.
/// Инвентарь и предметы мира главные на сервере (ItemsServer.as): перекладывание игрок применяет сразу и отправляет
/// командой, подбор и выброс - только запросом, результат приходит снимком инвентаря и изменениями предметов мира.
/// Управление: 1-9 - ячейка панели, E - подобрать, Q - выбросить один предмет (Ctrl+Q - стопку),
/// R - использовать выбранный предмет (съесть или поставить в мир), Tab - рюкзак (курсор свободен; перекладывание
/// мышью - InventoryHud.as, изготовление - CraftingHud.as). Пока игрок спит или мертв (PlayerVitals), действий нет.
/// Консоль: give <предмет> [число].

namespace PlayerItems
{
    /// Выставляет PlayerInventory каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    PlayerInventory@ local;

    bool IsInventoryOpen()
    {
        return local !is null && local.IsOpen();
    }

    bool Handle(NetworkMessage@ message)
    {
        return local !is null && local.Handle(message);
    }
}

class PlayerInventory : ScriptBehaviour, IConsoleCommandHandler
{
    EntityRef<GameObject> camera;
    EntityRef<GameObject> solarSystem;

    /// дальность подбора и выброса, м
    float reach = 3.0f;
    /// на сколько луч взгляда может пройти мимо предмета, чтобы его подобрать, м
    float pickRadius = 0.3f;
    /// Взгляд не упирается в поверхность: предмет падает из точки на этой доле reach впереди, луч вниз до dropDepth
    float dropForward = 0.6f;
    float dropDepth = 4.0f;
    /// круче этого (косинус угла с "вверх" игрока) предмет не лежит и падает к подножию
    float minDropSlope = 0.6f;

    private Inventory m_inventory;
    private uint m_selected = 0;
    private bool m_isOpen = false;
    private bool m_isInGame = false;

    /// тело, на предметы которого подписан игрок; m_isSubscribed - запрос отправлен
    private String m_body;
    private bool m_isSubscribed = false;
    private Vector<WorldItem> m_worldItems;
    /// индекс в m_worldItems предмета, на который смотрит игрок; -1 - нет
    private int m_target = -1;

    /// Вид предметов мира - дети контейнера с именами GetVisualName. Контейнер стоит в центре опорного тела
    private GameObject@ m_container;
    private CelestialSystem@ m_system;

    void Awake()
    {
        GameObject@ systemObject = solarSystem.get();
        if (systemObject !is null)
            systemObject.GetComponent(@m_system);

        /// после перезагрузки скриптов хендл потерян: вид предметов строится заново в новом контейнере
        @m_container = null;
        @PlayerItems::local = this;

        ConsoleCommands::Register("give", "give <item> [count]", "put items into the inventory", this);
        ConsoleCommands::Register("craft", "craft <recipe>", "craft an item from the inventory", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);

        if (PlayerItems::local is this)
            @PlayerItems::local = null;
    }

    /// ------------------------------------------ для InventoryHud ------------------------------------------

    bool IsOpen() const
    {
        return m_isOpen;
    }

    uint GetSelected() const
    {
        return m_selected;
    }

    uint GetWorldItemsCount() const
    {
        return m_worldItems.size();
    }

    uint GetSlotsCount() const
    {
        return m_inventory.slots.size();
    }

    String GetSlotItem(uint slot) const
    {
        if (!m_inventory.IsValidSlot(slot))
            return "";
        return m_inventory.slots[slot].item;
    }

    uint GetSlotCount(uint slot) const
    {
        if (!m_inventory.IsValidSlot(slot))
            return 0;
        return m_inventory.slots[slot].count;
    }

    /// Подсказка под прицелом, пусто - нет
    String GetPrompt() const
    {
        if (m_target < 0)
            return "";

        const WorldItem item = m_worldItems[uint(m_target)];
        String text = "[E] " + Items::GetName(item.item);
        if (item.count > 1)
            text += " x" + item.count;
        return text;
    }

    /// count 0 - вся стопка
    void Move(uint from, uint to, uint count)
    {
        if (!m_inventory.Move(from, to, count))
            return;

        InventoryMoveCommand command;
        command.from = from;
        command.to = to;
        command.count = count;

        SerializedValue data;
        if (data.Store(command))
            Session::client.Send(data);
    }

    /// Подсказка использования выбранного предмета, пусто - его нельзя использовать
    String GetUsePrompt() const
    {
        if (m_isOpen || !m_inventory.IsValidSlot(m_selected) || m_inventory.slots[m_selected].IsEmpty())
            return "";

        const String item = m_inventory.slots[m_selected].item;
        ItemDefinition@ definition = Items::Get(item);
        if (definition is null)
            return "";

        if (definition.IsEdible())
            return "[R] Eat " + definition.name;
        if (definition.isPlaceable)
            return "[R] Place " + definition.name;
        return "";
    }

    /// Съедобный предмет съедается (результат приходит от сервера), ставящийся - выбрасывается под прицел
    void Use(uint slot)
    {
        if (!m_inventory.IsValidSlot(slot) || m_inventory.slots[slot].IsEmpty())
            return;

        ItemDefinition@ definition = Items::Get(m_inventory.slots[slot].item);
        if (definition is null)
            return;

        if (definition.isPlaceable) {
            Drop(slot, 1);
            return;
        }

        if (!definition.IsEdible())
            return;

        ItemUseRequest request;
        request.slot = slot;

        SerializedValue data;
        if (data.Store(request))
            Session::client.Send(data);
    }

    bool CanCraft(const Recipe@ recipe) const
    {
        return recipe !is null && recipe.CanCraft(m_inventory);
    }

    void RequestCraft(const String&in recipe)
    {
        CraftRequest request;
        request.recipe = recipe;

        SerializedValue data;
        if (data.Store(request))
            Session::client.Send(data);
    }

    /// Весь инвентарь ложится на землю вокруг игрока (смерть). Точки - по спирали, каждая опущена лучом на поверхность
    void DropAll()
    {
        if (!m_isSubscribed)
            return;

        uint stacks = 0;
        for (uint i = 0; i < m_inventory.slots.size(); ++i) {
            if (!m_inventory.slots[i].IsEmpty())
                ++stacks;
        }
        if (stacks == 0)
            return;

        Transform@ transform = gameObject.GetTransform();
        const FVector3 center = transform.GetGlobalTranslation();
        const FVector3 up = transform.TransformDirection(FVector3(0.0f, 1.0f, 0.0f));
        const FVector3 right = transform.TransformDirection(FVector3(1.0f, 0.0f, 0.0f));
        const FVector3 forward = transform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));
        const FVector3 bodyOrigin = GetBodyOrigin();

        InventoryDropAllRequest request;
        request.body = m_body;

        for (uint i = 0; i < stacks; ++i) {
            /// золотой угол: соседние стопки не ложатся друг на друга
            const float angle = float(i) * 2.3999632f;
            const float radius = 0.6f + 0.35f * Math::Sqrt(float(i));
            const FVector3 point = center + (right * Math::Cos(angle) + forward * Math::Sin(angle)) * radius;

            FVector3 position;
            FVector3 normal;
            if (!CastSurface(point + up * 1.5f, -up, dropDepth + 1.5f, position, normal))
                continue;

            request.positions.pushBack(position - bodyOrigin);
            request.ups.pushBack(normal);
        }

        if (request.positions.size() == 0) {
            request.positions.pushBack(center - bodyOrigin);
            request.ups.pushBack(up);
        }

        SerializedValue data;
        if (data.Store(request))
            Session::client.Send(data);
    }

    /// Сколько градусов добавляют греющие предметы мира (Items.json: heat, heatRadius) в точке
    float GetHeatAt(const FVector3&in position)
    {
        const FVector3 bodyOrigin = GetBodyOrigin();
        float heat = 0.0f;

        for (uint i = 0; i < m_worldItems.size(); ++i) {
            ItemDefinition@ definition = Items::Get(m_worldItems[i].item);
            if (definition is null || definition.heat <= 0.0f || definition.heatRadius <= 0.0f)
                continue;

            const float distance = (bodyOrigin + m_worldItems[i].position - position).Length();
            const float closeness = 1.0f - distance / definition.heatRadius;
            if (closeness > 0.0f)
                heat += definition.heat * closeness * closeness * (3.0f - 2.0f * closeness);
        }

        return heat;
    }

    /// Во сколько раз быстрее восстанавливается бодрость во сне в точке (Items.json: restBonus, restRadius)
    float GetRestBonusAt(const FVector3&in position)
    {
        const FVector3 bodyOrigin = GetBodyOrigin();
        float bonus = 1.0f;

        for (uint i = 0; i < m_worldItems.size(); ++i) {
            ItemDefinition@ definition = Items::Get(m_worldItems[i].item);
            if (definition is null || definition.restBonus <= bonus)
                continue;

            if ((bodyOrigin + m_worldItems[i].position - position).Length() <= definition.restRadius)
                bonus = definition.restBonus;
        }

        return bonus;
    }

    /// count 0 - вся стопка
    void Drop(uint slot, uint count)
    {
        if (!m_isSubscribed || !m_inventory.IsValidSlot(slot) || m_inventory.slots[slot].IsEmpty())
            return;

        FVector3 position;
        FVector3 up;
        if (!FindDropPoint(position, up))
            return;

        ItemDropRequest request;
        request.slot = slot;
        request.count = count;
        request.body = m_body;
        request.position = position - GetBodyOrigin();
        request.up = up;

        SerializedValue data;
        if (data.Store(request))
            Session::client.Send(data);
    }

    /// ------------------------------------------ обновление ------------------------------------------

    void Update(float dt)
    {
        @PlayerItems::local = this;

        if (!UpdateInGame())
            return;

        UpdateSubscription();
        UpdateContainer();

        Input@ input = Input::Instance();
        if (input.IsKeyboardCaptured() || Vitals::IsIncapacitated()) {
            m_isOpen = m_isOpen && !Vitals::IsIncapacitated();
            m_target = -1;
            return;
        }

        if (input.GetKeyDown(KeyCode::Tab))
            m_isOpen = !m_isOpen;
        else if (m_isOpen && input.GetKeyDown(KeyCode::Escape))
            m_isOpen = false;

        /// Ctrl+цифра - телепорт (PlanetPlayer)
        if (!input.GetKey(KeyCode::LCtrl))
            SelectByKeys(input);

        if (m_isOpen) {
            m_target = -1;
            return;
        }

        UpdateTarget();

        if (input.GetKeyDown(KeyCode::E) && m_target >= 0)
            RequestPickup(m_worldItems[uint(m_target)].id);

        if (input.GetKeyDown(KeyCode::Q))
            Drop(m_selected, input.GetKey(KeyCode::LCtrl) ? 0 : 1);

        if (input.GetKeyDown(KeyCode::R))
            Use(m_selected);
    }

    /// Вне игры инвентаря нет: при входе он запрашивается заново
    private bool UpdateInGame()
    {
        const bool isInGame = Session::IsInGame();
        if (isInGame == m_isInGame)
            return isInGame;

        m_isInGame = isInGame;
        m_isOpen = false;
        m_selected = 0;
        m_inventory.Reset();
        ClearWorldItems();
        m_body = "";
        m_isSubscribed = false;

        if (isInGame) {
            InventoryRequest request;
            SerializedValue data;
            if (data.Store(request))
                Session::client.Send(data);
        }

        return isInGame;
    }

    private void SelectByKeys(Input@ input)
    {
        for (uint i = 0; i < Items::HOTBAR_SIZE; ++i) {
            if (input.GetKeyDown(KeyCode(int(KeyCode::_1) + int(i))))
                m_selected = i;
        }
    }

    /// ------------------------------------------ предметы мира ------------------------------------------

    /// Без небесных тел (тестовая сцена) - пустая строка, положения мировые
    private String GetBodyName()
    {
        if (m_system is null)
            return "";

        CelestialBody@ body = m_system.referenceBody.get();
        if (body is null)
            return "";

        return body.GetGameObject().GetName();
    }

    /// Опорное тело в сцене не вращается: его оси - оси сцены, остается только сдвиг
    private FVector3 GetBodyOrigin()
    {
        if (m_system is null)
            return FVector3::Zero();
        return m_system.GetReferenceCenter();
    }

    private void UpdateSubscription()
    {
        const String body = GetBodyName();
        if (m_isSubscribed && body == m_body)
            return;

        WorldItemsRequest request;
        request.body = body;

        SerializedValue data;
        if (!data.Store(request) || !Session::client.Send(data))
            return;

        ClearWorldItems();
        m_body = body;
        m_isSubscribed = true;
    }

    bool Handle(NetworkMessage@ message)
    {
        InventorySnapshot@ inventory = cast<InventorySnapshot>(message);
        if (inventory !is null) {
            m_inventory.slots = inventory.slots;
            return true;
        }

        WorldItemsSnapshot@ snapshot = cast<WorldItemsSnapshot>(message);
        if (snapshot !is null) {
            /// набор тела, с которого игрок уже улетел, не нужен
            if (snapshot.body == m_body) {
                ClearWorldItems();
                for (uint i = 0; i < snapshot.items.size(); ++i)
                    AddWorldItem(snapshot.items[i]);
            }
            return true;
        }

        WorldItemUpdate@ update = cast<WorldItemUpdate>(message);
        if (update !is null) {
            if (update.item.body == m_body)
                ApplyWorldItem(update.item);
            return true;
        }

        return false;
    }

    private int FindWorldItem(uint id) const
    {
        for (uint i = 0; i < m_worldItems.size(); ++i) {
            if (m_worldItems[i].id == id)
                return int(i);
        }
        return -1;
    }

    private void ApplyWorldItem(const WorldItem&in item)
    {
        const int index = FindWorldItem(item.id);
        if (index < 0) {
            if (item.count > 0)
                AddWorldItem(item);
            return;
        }

        if (item.count > 0) {
            m_worldItems[uint(index)].count = item.count;
            return;
        }

        DestroyVisual(item.id);
        m_worldItems.erase(uint(index));
        m_target = -1;
    }

    private void AddWorldItem(const WorldItem&in item)
    {
        m_worldItems.pushBack(item);
        SpawnVisual(item);
    }

    private void ClearWorldItems()
    {
        for (uint i = 0; i < m_worldItems.size(); ++i)
            DestroyVisual(m_worldItems[i].id);

        m_worldItems.clear();
        m_target = -1;
    }

    private void RequestPickup(uint id)
    {
        ItemPickupRequest request;
        request.id = id;

        SerializedValue data;
        if (data.Store(request))
            Session::client.Send(data);
    }

    /// Предмет за стеной или в земле не выбирается: дальше поверхности под прицелом - только на pickRadius
    private void UpdateTarget()
    {
        m_target = -1;
        if (m_worldItems.size() == 0)
            return;

        GameObject@ cameraObject = camera.get();
        if (cameraObject is null)
            return;

        Transform@ cameraTransform = cameraObject.GetTransform();
        const FVector3 origin = cameraTransform.GetGlobalTranslation();
        const FVector3 direction = cameraTransform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));

        float limit = reach;
        Optional<RayCastHit>@ hit = RayCast3D::Instance().CastSingle(origin, direction, reach, LayerMask());
        if (hit !is null && hit.hasValue())
            limit = Math::Min(limit, hit.get().distance + pickRadius);

        const FVector3 bodyOrigin = GetBodyOrigin();
        for (uint i = 0; i < m_worldItems.size(); ++i) {
            const FVector3 offset = bodyOrigin + m_worldItems[i].position - origin;
            const float along = offset.Dot(direction);
            if (along <= 0.0f || along > limit)
                continue;

            if ((offset - direction * along).Length() > pickRadius)
                continue;

            limit = along;
            m_target = int(i);
        }
    }

    private bool FindDropPoint(FVector3&out position, FVector3&out up)
    {
        GameObject@ cameraObject = camera.get();
        if (cameraObject is null)
            return false;

        Transform@ cameraTransform = cameraObject.GetTransform();
        const FVector3 origin = cameraTransform.GetGlobalTranslation();
        const FVector3 direction = cameraTransform.TransformDirection(FVector3(0.0f, 0.0f, 1.0f));
        const FVector3 playerUp = gameObject.GetTransform().TransformDirection(FVector3(0.0f, 1.0f, 0.0f));

        FVector3 hitPosition;
        FVector3 hitNormal;
        if (CastSurface(origin, direction, reach, hitPosition, hitNormal)) {
            if (hitNormal.Dot(playerUp) >= minDropSlope) {
                position = hitPosition;
                up = hitNormal;
                return true;
            }

            /// в стену - к ее подножию
            return CastSurface(hitPosition - direction * pickRadius, -playerUp, dropDepth, position, up);
        }

        return CastSurface(origin + direction * (reach * dropForward), -playerUp, dropDepth, position, up);
    }

    /// Первое попадание не в сетевой объект: свой и чужие персонажи - сетевые объекты
    bool CastSurface(const FVector3&in origin, const FVector3&in direction, float length, FVector3&out position, FVector3&out normal)
    {
        FVector3 start = origin;
        float remaining = length;

        for (int i = 0; i < 4 && remaining > 0.0f; ++i) {
            Optional<RayCastHit>@ result = RayCast3D::Instance().CastSingle(start, direction, remaining, LayerMask());
            if (result is null || !result.hasValue())
                return false;

            RayCastHit@ hit = result.get();
            if (!IsNetworkObject(hit.GetSceneObject())) {
                position = hit.position;
                normal = hit.normal.Normalized();
                if (normal.Length() < 0.5f)
                    normal = -direction;
                return true;
            }

            const float skip = hit.distance + 0.05f;
            start = start + direction * skip;
            remaining -= skip;
        }

        return false;
    }

    private bool IsNetworkObject(SceneObject@ object)
    {
        if (object is null)
            return false;

        if (object.GetComponent("NetworkObject") !is null)
            return true;

        SceneObject@ root = object.GetRoot();
        return root !is null && root.GetComponent("NetworkObject") !is null;
    }

    /// ------------------------------------------ вид предметов мира ------------------------------------------

    private String GetVisualName(uint id) const
    {
        return "Item " + id;
    }

    private void UpdateContainer()
    {
        if (m_container is null)
            CreateContainer();

        if (m_container !is null)
            m_container.GetTransform().SetGlobalTranslation(GetBodyOrigin());
    }

    private void CreateContainer()
    {
        Scene@ scene = gameObject.GetScene();
        if (scene is null)
            return;

        /// контейнер прежнего экземпляра скрипта (до перезагрузки): его детей уже не найти по хендлам
        GameObject@ stale = scene.FindOrInstanceGameObject("World Items");
        if (stale !is null)
            stale.Destroy();

        @m_container = scene.InstanceGameObject("World Items");
        if (m_container is null)
            return;

        m_container.GetTransform().SetGlobalTranslation(GetBodyOrigin());

        for (uint i = 0; i < m_worldItems.size(); ++i)
            SpawnVisual(m_worldItems[i]);
    }

    private void SpawnVisual(const WorldItem&in item)
    {
        if (m_container is null)
            return;

        const String prefab = Items::GetPrefab(item.item);
        if (prefab.empty())
            return;

        GameObject@ object = cast<GameObject>(gameObject.GetScene().InstanceFromFile(Path(prefab)));
        if (object is null)
            return;

        object.SetName(GetVisualName(item.id));
        if (!object.MoveToTree(m_container)) {
            object.Destroy();
            return;
        }

        Transform@ transform = object.GetTransform();
        transform.SetTranslation(item.position);
        transform.SetQuaternion(GetSurfaceRotation(item.up, item.yaw));

        SpawnEffect(object, item.item);
    }

    /// Эффект - дочерний объект вида предмета и удаляется вместе с ним
    private void SpawnEffect(GameObject@ visual, const String&in item)
    {
        ItemDefinition@ definition = Items::Get(item);
        if (definition is null || definition.effect.empty())
            return;

        GameObject@ effect = cast<GameObject>(gameObject.GetScene().InstanceFromFile(Path(definition.effect)));
        if (effect is null)
            return;

        /// слой корня экземпляра не берется из префаба, а прозрачные частицы видны только на этом слое
        effect.SetLayer("Particles");
        if (!effect.MoveToTree(visual)) {
            effect.Destroy();
            return;
        }

        Transform@ transform = effect.GetTransform();
        transform.SetTranslation(FVector3::Zero());
        transform.SetQuaternion(Quaternion::Identity());
    }

    private void DestroyVisual(uint id)
    {
        if (m_container is null)
            return;

        GameObject@ object = m_container.GetOrCreateChild(GetVisualName(id));
        if (object !is null)
            object.Destroy();
    }

    /// Ось Y - по нормали, поворот вокруг нее на yaw градусов
    private Quaternion GetSurfaceRotation(const FVector3&in normal, float yaw) const
    {
        FVector3 up = normal.Normalized();
        if (up.Length() < 0.5f)
            up = FVector3(0.0f, 1.0f, 0.0f);

        const FVector3 helper = Math::Abs(up.y) < 0.9f ? FVector3(0.0f, 1.0f, 0.0f) : FVector3(1.0f, 0.0f, 0.0f);
        const FVector3 tangent = (helper - up * helper.Dot(up)).Normalized();

        const float angle = yaw * 0.0174532925f;
        const FVector3 forward = tangent * Math::Cos(angle) + up.Cross(tangent) * Math::Sin(angle);
        return Quaternion::FromBasis(up.Cross(forward), up, forward);
    }

    /// ------------------------------------------ консоль ------------------------------------------

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (command == "craft") {
            output = ExecuteCraft(arguments.ToLower());
            return true;
        }

        if (!(command == "give"))
            return false;

        Vector<String> words = arguments.SplitWords();
        if (words.size() == 0 || words.size() > 2) {
            output = "usage: give <item> [count]; items: " + Items::GetIds();
            return true;
        }

        const String item = words[0].ToLower();
        if (!Items::Exists(item)) {
            output = "unknown item '" + words[0] + "'; items: " + Items::GetIds();
            return true;
        }

        uint count = 1;
        if (words.size() == 2) {
            if (!words[1].IsInteger() || words[1].ToInt(0) <= 0) {
                output = "usage: give <item> [count]";
                return true;
            }
            count = uint(words[1].ToInt(1));
        }

        if (!Session::IsInGame()) {
            output = "not in a game";
            return true;
        }

        ItemGiveCommand give;
        give.item = item;
        give.count = count;

        SerializedValue data;
        if (!data.Store(give) || !Session::client.Send(data)) {
            output = "not connected";
            return true;
        }

        output = "given " + count + " " + Items::GetName(item);
        return true;
    }

    private String ExecuteCraft(const String&in id)
    {
        Recipe@ recipe = Recipes::Find(id);
        if (recipe is null) {
            String ids;
            for (uint i = 0; i < Recipes::GetCount(); ++i)
                ids += (i > 0 ? ", " : "") + Recipes::Get(i).id;
            return "usage: craft <recipe>; recipes: " + ids;
        }

        if (!Session::IsInGame())
            return "not in a game";

        if (!recipe.CanCraft(m_inventory))
            return "not enough items: " + recipe.DescribeIngredients();

        RequestCraft(recipe.id);
        return "crafting " + Items::GetName(recipe.result);
    }
}
