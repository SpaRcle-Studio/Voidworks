/// Дочерние объекты из префабов

namespace Prefabs
{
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
            Debug::Instance().Error("Prefabs::Instance() : no prefab '" + prefab + "' of '" + name + "'");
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
