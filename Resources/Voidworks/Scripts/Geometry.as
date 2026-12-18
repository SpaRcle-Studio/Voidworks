namespace Geometry
{
    /// Поворот вектора вокруг единичной оси на угол в градусах (Родриг)
    FVector3 RotateAround(const FVector3&in value, const FVector3&in axis, float degrees)
    {
        const float angle = degrees * 0.0174532925f;
        const float c = Math::Cos(angle);
        const float s = Math::Sin(angle);
        return value * c + axis.Cross(value) * s + axis * (axis.Dot(value) * (1.0f - c));
    }
}
