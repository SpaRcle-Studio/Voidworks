/// Вид экземпляра предмета в руке и на земле: в префаб предмета добавляется то, чем этот экземпляр отличается от других, -
/// форма, которую ему дали руки (KnapForms.as, PotteryForms.as), и содержимое посуды (Contents.as).

namespace ItemVisuals
{
    /// object - экземпляр префаба предмета id. form пуста - вид из префаба, content пусто - посуда пуста
    void Apply(GameObject@ object, const String&in id, const String&in form, const String&in content)
    {
        const ItemDefinition@ definition = Items::Get(id);
        if (object is null || definition is null)
            return;

        float height = definition.vessel.fillHeight;
        float radius = definition.vessel.fillRadius;
        if (!form.empty() && !definition.vessel.wall.empty())
            PotteryForms::Apply(object, definition.vessel, form, height, radius);
        else if (!form.empty() && !definition.formObject.empty())
            KnapForms::Apply(object, definition.formObject, form);

        const ContentDefinition@ filling = content.empty() || definition.vessel.fillRadius <= 0.0f ? null : Contents::Get(content);
        if (filling is null)
            return;

        GameObject@ surface = Items::InstanceChild(object.GetScene(), filling.prefab, object, "");
        if (surface is null)
            return;

        const float scale = radius / Contents::PREFAB_RADIUS;
        Transform@ transform = surface.GetTransform();
        transform.SetScale(FVector3(scale, scale, scale));
        transform.SetTranslation(FVector3(0.0f, height, 0.0f));
    }
}
