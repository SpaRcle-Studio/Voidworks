/// Содержимое мира из модов: Voidworks/World/World.json всех модов, сложенный по порядку загрузки (JsonValue::LoadLayeredResource).
/// start - где появляется новый персонаж: тело, направление от его центра, примерная высота над радиусом; iteration - номер
/// первого персонажа мира.
/// bodies - небесные тела: id - имя тела в мире, в сохранениях и командах; prefab - CelestialBody в корне, поверхность - дочерним
/// объектом (выключенным, её включает CelestialSystem); parent - вокруг чего обращается, пусто - звезда; view - откуда смотрит
/// телепорт (высота в метрах и в радиусах).
/// objects - прочие префабы мода: parent пусто - в мире, player - дочерний объект своего персонажа, ui - интерфейса.

class WorldStartPlace
{
    /// пусто - начать негде: ни один мод не добавил мир
    String body;
    FVector3 direction = FVector3(0.0f, 1.0f, 0.0f);
    float altitude = 0.0f;
    uint iteration = 1;
}

class WorldBody
{
    String id;
    String prefab;
    String parent;
    float viewAltitude = 0.0f;
    float viewRadii = 0.0f;
}

class WorldObject
{
    String id;
    String prefab;
    String parent;
    String layer;
}

namespace WorldContent
{
    const String PLAYER = "player";
    const String UI = "ui";

    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    WorldStartPlace start;
    Vector<WorldBody> bodies;
    Vector<WorldObject> objects;
    bool isLoaded = false;

    /// Выставляет WorldView в Awake; null - сцена без небесных тел
    WorldView@ view;

    void Load()
    {
        if (isLoaded)
            return;

        isLoaded = true;
        bodies.clear();
        objects.clear();

        JsonValue json;
        if (!json.LoadLayeredResource("Voidworks/World/World.json"))
            return;

        JsonValueView@ root = json.View();
        if (root.Has("start")) {
            JsonValueView@ place = root.Get("start");
            start.body = ReadString(place, "body");
            start.altitude = Items::GetFloat(place, "altitude", start.altitude);
            start.iteration = uint(Items::GetFloat(place, "iteration", float(start.iteration)));
            if (place.Has("direction")) {
                JsonValueView@ direction = place.Get("direction");
                start.direction = FVector3(float(direction.At(0).GetNumber()), float(direction.At(1).GetNumber()), float(direction.At(2).GetNumber()));
            }
        }

        if (root.Has("bodies")) {
            JsonValueView@ list = root.Get("bodies");
            for (uint i = 0; i < list.GetCount(); ++i) {
                JsonValueView@ entry = list.At(i);

                WorldBody body;
                body.id = ReadString(entry, "id");
                body.prefab = ReadString(entry, "prefab");
                body.parent = ReadString(entry, "parent");
                if (entry.Has("view")) {
                    body.viewAltitude = Items::GetFloat(entry.Get("view"), "altitude", 0.0f);
                    body.viewRadii = Items::GetFloat(entry.Get("view"), "radii", 0.0f);
                }
                bodies.pushBack(body);
            }
        }

        if (root.Has("objects")) {
            JsonValueView@ list = root.Get("objects");
            for (uint i = 0; i < list.GetCount(); ++i) {
                JsonValueView@ entry = list.At(i);

                WorldObject object;
                object.id = ReadString(entry, "id");
                object.prefab = ReadString(entry, "prefab");
                object.parent = ReadString(entry, "parent");
                object.layer = ReadString(entry, "layer");
                objects.pushBack(object);
            }
        }
    }

    String ReadString(JsonValueView@ entry, const String&in key)
    {
        return entry.Has(key) ? String(entry.Get(key).GetString()) : "";
    }

    const WorldStartPlace& GetStart()
    {
        Load();
        return start;
    }

    /// Регистр имени не важен. null - нет такого тела
    WorldBody@ FindBody(const String&in name)
    {
        Load();
        const String searched = name.ToLower();
        for (uint i = 0; i < bodies.size(); ++i) {
            if (bodies[i].id.ToLower() == searched)
                return bodies[i];
        }
        return null;
    }

    String GetBodyNames()
    {
        Load();
        String result;
        for (uint i = 0; i < bodies.size(); ++i)
            result += (i > 0 ? ", " : "") + bodies[i].id.ToLower();
        return result;
    }

    /// Дочерний объект name из prefab. Созданный до перезагрузки скриптов узнаётся по компоненту component
    GameObject@ GetOrInstance(GameObject@ parent, const String&in prefab, const String&in name, const String&in layer, const String&in component)
    {
        GameObject@ object = parent.GetOrCreateChild(name);
        if (object !is null && object.GetComponent(component) !is null)
            return object;

        /// GetOrCreateChild создал пустой объект
        if (object !is null)
            object.Destroy();

        @object = Instance(parent, prefab, name, layer);
        return object;
    }

    /// Трансформ корня - из префаба. null - префаба нет
    GameObject@ Instance(GameObject@ parent, const String&in prefab, const String&in name, const String&in layer)
    {
        GameObject@ object = cast<GameObject>(parent.GetScene().InstanceFromFile(Path(prefab)));
        if (object is null) {
            Debug::Instance().Error("WorldContent::Instance() : no prefab '" + prefab + "' of '" + name + "'");
            return null;
        }

        object.SetName(name);
        /// слой корня экземпляра не берется из префаба
        if (!layer.empty())
            object.SetLayer(layer);
        if (!object.MoveToTree(parent)) {
            object.Destroy();
            return null;
        }
        return object;
    }
}

/// Создаёт небесные тела и объекты мира, стоит рядом с CelestialSystem. Работает и в редакторе
class WorldView : ScriptBehaviour
{
    /// пустой корневой объект сцены: его дети создаются здесь и со сценой не сохраняются
    EntityRef<GameObject> root;

    private CelestialSystem@ m_system;

    bool ExecuteInEditMode() const
    {
        return true;
    }

    void Awake()
    {
        @WorldContent::view = this;
        gameObject.GetComponent(@m_system);
        Spawn();
    }

    void OnDestroy()
    {
        if (WorldContent::view is this)
            @WorldContent::view = null;
    }

    CelestialSystem@ GetSystem() const
    {
        return m_system;
    }

    private void Spawn()
    {
        GameObject@ parent = root.get();
        if (parent is null || m_system is null)
            return;

        parent.SetChildrenTransient(true);
        /// скрипты перезагрузились: объекты уже на месте
        if (parent.GetHierarchyObjectCount() > 1)
            return;

        WorldContent::Load();
        Vector<CelestialBody@> spawned;
        for (uint i = 0; i < WorldContent::bodies.size(); ++i) {
            GameObject@ object = WorldContent::Instance(parent, WorldContent::bodies[i].prefab, WorldContent::bodies[i].id, "");
            CelestialBody@ body;
            if (object !is null && !object.GetComponent(@body))
                Debug::Instance().Error("WorldView::Spawn() : no CelestialBody in the root of '" + WorldContent::bodies[i].prefab + "'");
            spawned.pushBack(body);
        }

        for (uint i = 0; i < spawned.size(); ++i) {
            if (spawned[i] is null)
                continue;

            for (uint j = 0; j < spawned.size(); ++j) {
                if (spawned[j] !is null && WorldContent::bodies[j].id == WorldContent::bodies[i].parent)
                    spawned[i].SetParentBody(spawned[j]);
            }
            if (WorldContent::bodies[i].id == WorldContent::start.body) {
                m_system.SetReferenceBody(spawned[i]);
                /// в редакторе CelestialSystem поверхности не переключает
                GameObject@ surface = spawned[i].surface.get();
                if (surface !is null)
                    surface.SetEnabled(true);
            }
        }

        for (uint i = 0; i < WorldContent::objects.size(); ++i) {
            const WorldObject@ object = WorldContent::objects[i];
            if (object.parent.empty())
                WorldContent::Instance(parent, object.prefab, object.id, object.layer);
        }
    }
}

/// Создаёт объекты модов у персонажа и в интерфейсе: только в игре
class WorldExtensions : ScriptBehaviour
{
    EntityRef<GameObject> player;
    EntityRef<GameObject> ui;

    void Awake()
    {
        WorldContent::Load();
        for (uint i = 0; i < WorldContent::objects.size(); ++i) {
            const WorldObject@ object = WorldContent::objects[i];
            GameObject@ parent = null;
            if (object.parent == WorldContent::PLAYER)
                @parent = player.get();
            else if (object.parent == WorldContent::UI)
                @parent = ui.get();

            if (parent !is null)
                WorldContent::GetOrInstance(parent, object.prefab, object.id, object.layer, "Behaviour");
        }
    }
}
