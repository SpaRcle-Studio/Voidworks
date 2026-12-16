/// Модель детали постройки без столкновений (Builder.as): силуэт новой детали или подсветка недостроенной.
/// Вид look - материалы Materials/Building: Ghost<look> - обычный силуэт, если hasSolid, Xray<look> - то, что закрыто
/// землёй и стенами.

class PartGhost
{
    /// имя объекта на сцене: по нему находится вид, оставшийся от экземпляра скрипта до перезагрузки
    String name;
    bool hasSolid = false;
    /// чью деталь показывает: выбирает владелец
    uint grid = 0;
    uint part = 0;
    bool isUsed = false;

    private GameObject@ m_object;
    private Vector<Mesh3D@> m_solid;
    private Vector<Mesh3D@> m_hidden;
    private String m_type;
    private String m_look;
    private bool m_isShown = false;

    /// position - центр детали в мире
    void Show(Scene@ scene, const BuildPartDefinition@ definition, const String&in look, const FVector3&in position, const Quaternion&in rotation)
    {
        if (m_object is null || !(m_type == definition.id))
            Create(scene, definition);
        if (m_object is null)
            return;

        if (!(m_look == look)) {
            m_look = look;
            for (uint i = 0; i < m_solid.size(); ++i)
                m_solid[i].SetMaterial(Path("Voidworks/Materials/Building/Ghost" + look + ".mat"));
            for (uint i = 0; i < m_hidden.size(); ++i)
                m_hidden[i].SetMaterial(Path("Voidworks/Materials/Building/Xray" + look + ".mat"));
        }

        if (!m_isShown) {
            m_isShown = true;
            m_object.SetEnabled(true);
        }

        Transform@ transform = m_object.GetTransform();
        transform.SetGlobalTranslation(position);
        transform.SetQuaternion(rotation);
    }

    void Hide()
    {
        if (m_isShown && m_object !is null)
            m_object.SetEnabled(false);
        m_isShown = false;
    }

    private void Create(Scene@ scene, const BuildPartDefinition@ definition)
    {
        if (m_object !is null)
            m_object.Destroy();
        m_solid.clear();
        m_hidden.clear();
        m_type = definition.id;
        m_look = "";
        m_isShown = true;

        GameObject@ stale = scene.FindOrInstanceGameObject(name);
        if (stale !is null)
            stale.Destroy();

        @m_object = scene.InstanceGameObject(name);
        if (m_object is null)
            return;

        for (uint i = 0; i < definition.visuals.size(); ++i) {
            if (hasSolid)
                m_solid.pushBack(CreateMesh(definition.visuals[i].model, ""));
            m_hidden.pushBack(CreateMesh(definition.visuals[i].model, "Particles"));
        }
    }

    private Mesh3D@ CreateMesh(const String&in model, const String&in layer)
    {
        GameObject@ object = m_object.CreateChild("Visual");
        if (!layer.empty())
            object.SetLayer(layer);

        Mesh3D@ mesh = cast<Mesh3D@>(object.GetOrCreateComponent("Mesh3D"));
        mesh.meshPath = Path(model);
        mesh.castShadows = false;
        return mesh;
    }
}
