/// Форма сколотой вещи: многогранник (ConvexMesh) строкой в метаданных предмета (ItemKeys::FORM). Из неё собирается вид
/// вещи в руке (HeldItem.as) и на земле (PlayerInventory.as); иконка у всех одинаковая.
///
/// Оси формы: начало - центр объёма, +Y - рабочий конец, Z - поперёк толщины. Как форма стоит в предмете, задаёт
/// дочерний объект Form его префаба, а form в Items.json - имя объекта, который она заменяет: он виден у вещи без формы.

namespace KnapForms
{
    const String MATERIAL = "Voidworks/Materials/Knapping/Flint.mat";
    const String OBJECT = "Form";

    /// Грань - четыре числа по DIGITS знаков (направление и расстояние) и знак поверхности
    const String ALPHABET = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-_";
    const uint FACE_SIZE = 9;
    const uint MAX_FACES = 96;
    const float MAX_VALUE = 4094.0f;
    /// граней дальше от центра не бывает, м
    const float MAX_DISTANCE = 0.2f;

    ConvexMesh@ CreateMesh(GameObject@ object, const String&in material)
    {
        ProceduralMesh@ mesh;
        object.GetOrCreateComponent(@mesh);
        mesh.SetMaterial(Path(material));

        ConvexMesh@ convex;
        object.GetOrCreateComponent(@convex);
        convex.surfacesCount = 2;
        convex.uvScale = 7.0f;
        convex.concavity = 0.5f;
        return convex;
    }

    String WriteValue(float share)
    {
        const uint value = uint(Math::Clamp(share, 0.0f, 1.0f) * MAX_VALUE + 0.5f);
        return ALPHABET.substring(value / 64, 1) + ALPHABET.substring(value % 64, 1);
    }

    /// -1 - такого знака не бывает
    int ReadDigit(const String&in text, uint index)
    {
        const uint code = text.byteAt(index);
        if (code >= 48 && code <= 57)
            return int(code) - 48;
        if (code >= 65 && code <= 90)
            return int(code) - 65 + 10;
        if (code >= 97 && code <= 122)
            return int(code) - 97 + 36;
        return code == 45 ? 62 : (code == 95 ? 63 : -1);
    }

    /// Меньше нуля - не число
    float ReadValue(const String&in text, uint index)
    {
        const int high = ReadDigit(text, index);
        const int low = ReadDigit(text, index + 1);
        return high < 0 || low < 0 ? -1.0f : float(high * 64 + low) / MAX_VALUE;
    }

    /// isEdgeForward - вперёд смотрит сторона с острыми рёбрами (топор), иначе - острый конец вдоль длины (лезвие)
    String Write(const ConvexMesh@ mesh, bool isEdgeForward)
    {
        const FVector3 center = mesh.GetCenter();
        const FVector3 thin = KnapShapes::GetThinAxis(mesh);
        const FVector3 forward = isEdgeForward ? GetEdgeDirection(mesh, center, thin) : GetTipDirection(mesh, center, thin);
        const FVector3 side = forward.Cross(thin);

        String result;
        for (int face = 0; face < mesh.GetFacesCount() && uint(face) < MAX_FACES; ++face) {
            const FVector3 normal = mesh.GetFaceNormal(face);
            const float distance = mesh.GetFaceDistance(face) - normal.Dot(center);
            result += WriteValue(normal.Dot(side) * 0.5f + 0.5f) + WriteValue(normal.Dot(forward) * 0.5f + 0.5f)
                + WriteValue(normal.Dot(thin) * 0.5f + 0.5f) + WriteValue(distance / MAX_DISTANCE) + (mesh.GetFaceSurface(face) > 0 ? "1" : "0");
        }
        return result;
    }

    /// Центр объёма ближе к толстому концу
    FVector3 GetTipDirection(const ConvexMesh@ mesh, const FVector3&in center, const FVector3&in thin)
    {
        const FVector3 along = KnapShapes::GetLongAxis(mesh, thin);
        float high = 0.0f;
        float low = 0.0f;
        for (int face = 0; face < mesh.GetFacesCount(); ++face) {
            for (int edge = 0; edge < mesh.GetEdgesCount(face); ++edge) {
                const float height = (mesh.GetEdgeStart(face, edge) - center).Dot(along);
                high = Math::Max(high, height);
                low = Math::Min(low, height);
            }
        }
        return high >= -low ? along : -along;
    }

    /// Из четырёх сторон плашмя лежащей вещи - та, к которой ближе всего острые рёбра
    FVector3 GetEdgeDirection(const ConvexMesh@ mesh, const FVector3&in center, const FVector3&in thin)
    {
        FVector3 sharp = FVector3(0.0f, 0.0f, 0.0f);
        for (int face = 0; face < mesh.GetFacesCount(); ++face) {
            for (int edge = 0; edge < mesh.GetEdgesCount(face); ++edge) {
                const int neighbour = mesh.GetNeighbour(face, edge);
                if (neighbour <= face || KnapShapes::GetAngle(mesh, face, neighbour) > KnapShapes::SHARP)
                    continue;

                const FVector3 start = mesh.GetEdgeStart(face, edge);
                const FVector3 end = mesh.GetEdgeEnd(face, edge);
                sharp += ((start + end) * 0.5f - center) * (end - start).Length();
            }
        }

        const FVector3 along = KnapShapes::GetLongAxis(mesh, thin);
        const FVector3 side = thin.Cross(along);
        const float alongShare = sharp.Dot(along);
        const float sideShare = sharp.Dot(side);
        if (Math::Abs(alongShare) >= Math::Abs(sideShare))
            return alongShare >= 0.0f ? along : -along;
        return sideShare >= 0.0f ? side : -side;
    }

    /// false - строка испорчена, форма не изменилась
    bool Read(const String&in text, ConvexMesh@ mesh)
    {
        const uint count = text.size() / FACE_SIZE;
        if (count < 4 || count > MAX_FACES || text.size() != count * FACE_SIZE)
            return false;

        for (uint i = 0; i < text.size(); ++i) {
            if (ReadDigit(text, i) < 0)
                return false;
        }

        mesh.SetBox(FVector3(MAX_DISTANCE, MAX_DISTANCE, MAX_DISTANCE), 0);
        for (uint i = 0; i < count; ++i) {
            const uint begin = i * FACE_SIZE;
            const FVector3 normal = FVector3(ReadValue(text, begin), ReadValue(text, begin + 2), ReadValue(text, begin + 4)) * 2.0f - FVector3(1.0f, 1.0f, 1.0f);
            mesh.Cut(normal.Normalized(), ReadValue(text, begin + 6) * MAX_DISTANCE, ReadDigit(text, begin + 8));
        }
        mesh.Build();
        return true;
    }

    /// object - экземпляр префаба предмета id: образец заменяется формой вещи. Пустая form - вид остаётся из префаба
    void Apply(GameObject@ object, const String&in id, const String&in form)
    {
        if (form.empty())
            return;

        ItemDefinition@ definition = Items::Get(id);
        if (object is null || definition is null || definition.formObject.empty())
            return;

        GameObject@ place = object.GetOrCreateChild(OBJECT);
        if (Read(form, CreateMesh(place, MATERIAL)))
            object.GetOrCreateChild(definition.formObject).Destroy();
        else
            place.Destroy();
    }
}
