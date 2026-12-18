/// Луч по миру, который проходит сквозь персонажей: свой и чужие - сетевые объекты

namespace WorldRay
{
    /// сколько персонажей подряд луч проходит
    const int MAX_SKIPPED = 4;
    const float SKIP_GAP = 0.05f;

    /// нативный объект: временный LayerMask() создавался бы в куче на каждый луч
    LayerMask anyLayers;

    /// Первое попадание не в персонажа. false - его нет
    bool Cast(const FVector3&in origin, const FVector3&in direction, float length, FVector3&out position, FVector3&out normal, SceneObject@&out object)
    {
        FVector3 start = origin;
        float remaining = length;
        for (int i = 0; i < MAX_SKIPPED && remaining > 0.0f; ++i) {
            Optional<RayCastHit>@ result = RayCast3D::Instance().CastSingle(start, direction, remaining, anyLayers);
            if (result is null || !result.hasValue())
                return false;

            RayCastHit@ hit = result.get();
            @object = hit.GetSceneObject();
            if (!IsNetworkObject(object)) {
                position = hit.position;
                normal = hit.normal.Normalized();
                return true;
            }

            const float skip = hit.distance + SKIP_GAP;
            start = start + direction * skip;
            remaining -= skip;
        }
        return false;
    }

    bool Cast(const FVector3&in origin, const FVector3&in direction, float length, FVector3&out position, FVector3&out normal)
    {
        SceneObject@ object;
        return Cast(origin, direction, length, position, normal, object);
    }

    bool IsHit(const FVector3&in origin, const FVector3&in direction, float length)
    {
        FVector3 position;
        FVector3 normal;
        return Cast(origin, direction, length, position, normal);
    }

    bool IsNetworkObject(SceneObject@ object)
    {
        if (object is null)
            return false;
        if (object.GetComponent("NetworkObject") !is null)
            return true;

        SceneObject@ root = object.GetRoot();
        return root !is null && root.GetComponent("NetworkObject") !is null;
    }
}
