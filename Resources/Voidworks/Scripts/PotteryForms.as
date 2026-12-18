/// Вылепленный сосуд как предмет: форма строкой в метаданных (ItemKeys::FORM), ровность и объём (ItemKeys::EVENNESS,
/// CAPACITY). Они остаются с сосудом, когда его обжигают, наполняют, варят в нём и опустошают (ItemData::KeepOwn).

namespace PotteryForms
{
    /// Сторон в сохранённом кольце, в лепке их вдвое больше. Дно - радиус и толщина, кольцо - средний радиус,
    /// отклонение каждой стороны от него и шов; числа - знаками KnapForms::ALPHABET
    const int SIDES = 32;
    const uint BOTTOM_SIZE = 4;
    const uint RING_SIZE = 35;
    const uint MAX_RINGS = 24;
    const float MAX_RADIUS = 0.25f;
    /// дальше от среднего радиуса кольцо не отходит, м
    const float MAX_SHIFT = 0.02f;

    /// докуда налито, доля высоты сосуда
    const float FILL_SHARE = 0.75f;

    String WriteDigit(float share)
    {
        return KnapForms::ALPHABET.substring(uint(Math::Clamp(share, 0.0f, 1.0f) * 63.0f + 0.5f), 1);
    }

    float ReadDigit(const String&in text, uint index)
    {
        return float(KnapForms::ReadDigit(text, index)) / 63.0f;
    }

    String Write(const PotteryWall@ wall)
    {
        String result = KnapForms::WriteValue(wall.GetBottomRadius() / MAX_RADIUS) + KnapForms::WriteValue(wall.GetBottomThickness() / MAX_RADIUS);
        for (int ring = 0; ring < wall.GetRingsCount(); ++ring) {
            const float radius = wall.GetRingRadius(ring);
            result += KnapForms::WriteValue(radius / MAX_RADIUS);
            for (int side = 0; side < SIDES; ++side)
                result += WriteDigit((wall.GetSideRadius(ring, side * wall.sides / SIDES) - radius) / MAX_SHIFT * 0.5f + 0.5f);
            result += WriteDigit(wall.GetRingSeam(ring));
        }
        return result;
    }

    bool IsValid(const String&in text)
    {
        if (text.size() < BOTTOM_SIZE + RING_SIZE || (text.size() - BOTTOM_SIZE) % RING_SIZE != 0 || (text.size() - BOTTOM_SIZE) / RING_SIZE > MAX_RINGS)
            return false;

        for (uint i = 0; i < text.size(); ++i) {
            if (KnapForms::ReadDigit(text, i) < 0)
                return false;
        }
        return true;
    }

    /// wall.sides равно SIDES
    void Read(const String&in text, PotteryWall@ wall)
    {
        wall.SetBottom(KnapForms::ReadValue(text, 0) * MAX_RADIUS, KnapForms::ReadValue(text, 2) * MAX_RADIUS);
        const uint rings = (text.size() - BOTTOM_SIZE) / RING_SIZE;
        for (uint ring = 0; ring < rings; ++ring) {
            const uint begin = BOTTOM_SIZE + ring * RING_SIZE;
            const float radius = KnapForms::ReadValue(text, begin) * MAX_RADIUS;
            wall.AddRing();
            for (int side = 0; side < SIDES; ++side)
                wall.SetSide(int(ring), side, radius + (ReadDigit(text, begin + 2 + uint(side)) * 2.0f - 1.0f) * MAX_SHIFT, 1.0f);
            wall.SetSeam(int(ring), ReadDigit(text, begin + RING_SIZE - 1));
        }
    }

    /// object - экземпляр префаба предмета. Испорченная form - вид остаётся из префаба. fillHeight и fillRadius - докуда
    /// налито в сосуд этой формы, м
    void Apply(GameObject@ object, const VesselDefinition&in vessel, const String&in form, float& fillHeight, float& fillRadius)
    {
        if (!IsValid(form))
            return;

        PotteryWall wall;
        wall.sides = SIDES;
        wall.steps = 4;
        wall.Create(object, "Form", vessel.material);
        Read(form, wall);
        wall.Build();

        object.GetOrCreateChild(vessel.wall).Destroy();

        const float share = float(wall.GetRingsCount()) * FILL_SHARE;
        fillHeight = wall.GetBottomThickness() + share * wall.ringHeight;
        /// край поверхности прячется в толще стенки
        fillRadius = wall.GetRingRadius(int(share)) - 0.002f;
    }
}
