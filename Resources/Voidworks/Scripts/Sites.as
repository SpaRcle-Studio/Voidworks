/// Места, которые есть в мире с начала (стоянки прошлых персонажей): описания из Voidworks/Sites/Sites.json. Место - направление от центра тела, предметы вокруг
/// него - метры по касательной. Сервер не знает рельефа: землю под предметами измеряет первый подошедший игрок, сервер
/// один раз кладёт их в мир обычными предметами (ItemsServer.as), а предметы-детали (Items.json: part) ставит постройками,
/// и помнит, какие стоянки уже есть.
/// Модели и префабы - Tools/build_site_models.py, тексты записей - Journal.json: journal.note.<номер>.
/// Консоль: sites - стоянки и расстояние до них; sites goto <номер> - встать рядом; sites read <номер> - прочитать запись;
/// sites here - направление на игрока для Sites.json.

class SiteObject
{
    String item;
    uint count = 1;
    /// WorldItem::note
    String note;
    /// лежит, а не стоит: можно подобрать
    bool isDropped = false;
    bool isFresh = false;
    float x = 0.0f;
    float z = 0.0f;
    float yaw = 0.0f;
}

class SiteDefinition
{
    String id;
    String body;
    FVector3 direction;
    Vector<SiteObject> objects;
}

/// Игрок измерил землю под предметами стоянки id: положения - как у WorldItem, по порядку SiteDefinition::objects
class SiteMeasured : NetworkMessage
{
    String id;
    Vector<FVector3> positions;
    Vector<FVector3> ups;
}

/// Сервер -> игрок: стоянка id уже в мире
class SitePlaced : NetworkMessage
{
    String id;
}

namespace Sites
{
    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    Vector<SiteDefinition> definitions;
    bool isLoaded = false;

    SitesView@ local;

    void Load()
    {
        isLoaded = true;
        definitions.clear();

        JsonValue json;
        if (!json.LoadLayeredResource("Voidworks/Sites/Sites.json"))
            return;

        JsonValueView@ list = json.View().Get("sites");
        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ entry = list.At(i);

            SiteDefinition site;
            site.id = Json::GetText(entry, "id");
            site.body = Json::GetText(entry, "body");
            site.direction = Json::GetVector(entry, "direction").Normalized();

            JsonValueView@ objects = entry.Get("objects");
            for (uint j = 0; j < objects.GetCount(); ++j) {
                JsonValueView@ objectEntry = objects.At(j);

                SiteObject object;
                object.item = Json::GetText(objectEntry, "item");
                object.count = Json::GetUint(objectEntry, "count", 1);
                object.note = Json::GetText(objectEntry, "note");
                object.isDropped = Json::GetBool(objectEntry, "dropped");
                object.isFresh = Json::GetBool(objectEntry, "fresh");
                object.x = Json::GetFloat(objectEntry, "x");
                object.z = Json::GetFloat(objectEntry, "z");
                object.yaw = Json::GetFloat(objectEntry, "yaw");
                site.objects.pushBack(object);
            }
            definitions.pushBack(site);
        }
    }

    uint GetCount()
    {
        if (!isLoaded)
            Load();
        return definitions.size();
    }

    /// null - нет такой стоянки
    SiteDefinition@ Find(const String&in id)
    {
        for (uint i = 0; i < GetCount(); ++i) {
            if (definitions[i].id == id)
                return definitions[i];
        }
        return null;
    }

    bool Handle(NetworkMessage@ message)
    {
        return local !is null && local.Handle(message);
    }
}

class SitesServer
{
    private Vector<String> m_placed;

    void Clear()
    {
        m_placed.clear();
    }

    void Store(WorldSaveData&inout data) const
    {
        data.sites = m_placed;
    }

    void Restore(const WorldSaveData&in data)
    {
        m_placed = data.sites;
    }

    /// false - сообщение не о стоянках
    bool Handle(NetworkSession@ session, uint player, NetworkMessage@ message, ItemsServer@ items, BuildServer@ building)
    {
        SiteMeasured@ measured = cast<SiteMeasured>(message);
        if (measured is null)
            return false;

        SiteDefinition@ site = Sites::Find(measured.id);
        if (site is null || measured.positions.size() != site.objects.size() || measured.ups.size() != site.objects.size())
            return true;

        if (!IsPlaced(measured.id)) {
            m_placed.pushBack(measured.id);
            for (uint i = 0; i < site.objects.size(); ++i) {
                const ItemDefinition@ definition = Items::Get(site.objects[i].item);
                if (definition !is null && !definition.part.empty() && !site.objects[i].isDropped)
                    building.PlaceSitePart(session, site.body, definition.part, measured.positions[i], measured.ups[i], site.objects[i].yaw);
                else
                    items.PlaceSiteObject(session, site.body, site.objects[i], measured.positions[i], measured.ups[i]);
            }
        }

        SitePlaced placed;
        placed.id = measured.id;

        Session::SendTo(session, player, placed);
        return true;
    }

    private bool IsPlaced(const String&in id) const
    {
        for (uint i = 0; i < m_placed.size(); ++i) {
            if (m_placed[i] == id)
                return true;
        }
        return false;
    }
}

class SitesView : ScriptBehaviour, IConsoleCommandHandler
{
    /// ближе этого у игрока уже есть земля со столкновениями, а предметы ещё не видны за травой
    float distance = 60.0f;
    float interval = 1.0f;
    /// предметы крутого склона легли бы криво: косинус наибольшего наклона
    float minSlope = 0.8f;
    float castHeight = 40.0f;

    /// стоянки, которые сервер уже положил
    private Vector<String> m_placed;
    private float m_timer = 0.0f;

    void Awake()
    {
        @Sites::local = this;
        ConsoleCommands::Register("sites", "sites [goto <id> | read <id> | here]", "places of the previous iterations", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
        if (Sites::local is this)
            @Sites::local = null;
    }

    void Update(float dt)
    {
        @Sites::local = this;
        if (!Session::IsInGame()) {
            m_placed.clear();
            return;
        }

        m_timer -= dt;
        if (m_timer > 0.0f)
            return;
        m_timer = interval;

        if (LocalPlayer::local is null || !LocalPlayer::local.IsSpawned() || PlayerItems::local is null || !TerrainEdits::IsSynced())
            return;

        const String body = LocalPlayer::local.GetBodyName();
        for (uint i = 0; i < Sites::GetCount(); ++i) {
            const SiteDefinition@ site = Sites::definitions[i];
            if (site.body == body && !IsPlaced(site.id) && GetDistance(site) < distance)
                Measure(site);
        }
    }

    bool Handle(NetworkMessage@ message)
    {
        SitePlaced@ placed = cast<SitePlaced>(message);
        if (placed is null)
            return false;

        if (!IsPlaced(placed.id))
            m_placed.pushBack(placed.id);
        return true;
    }

    private bool IsPlaced(const String&in id) const
    {
        for (uint i = 0; i < m_placed.size(); ++i) {
            if (m_placed[i] == id)
                return true;
        }
        return false;
    }

    private FVector3 GetPlayer() const
    {
        return gameObject.GetTransform().GetGlobalTranslation() - PlayerItems::local.GetBodyOrigin();
    }

    /// По поверхности, высота не учитывается
    private float GetDistance(const SiteDefinition@ site) const
    {
        const FVector3 player = GetPlayer();
        return (player - site.direction * player.Length()).Length();
    }

    /// Землю под всеми предметами - серверу; не вышло (её ещё нет) - повторится
    private void Measure(const SiteDefinition@ site)
    {
        SiteMeasured measured;
        measured.id = site.id;

        const FVector3 origin = PlayerItems::local.GetBodyOrigin();
        const float altitude = GetPlayer().Length();
        const FVector3 forward = Items::GetSurfaceTangent(site.direction);
        const FVector3 side = site.direction.Cross(forward);
        for (uint i = 0; i < site.objects.size(); ++i) {
            const FVector3 start = site.direction * (altitude + castHeight) + side * site.objects[i].x + forward * site.objects[i].z;
            FVector3 position;
            FVector3 normal;
            if (!PlayerItems::local.CastSurface(origin + start, -site.direction, castHeight * 2.5f, position, normal) || normal.Dot(site.direction) < minSlope)
                return;

            measured.positions.pushBack(position - origin);
            measured.ups.pushBack(normal);
        }

        Session::Send(measured);
    }

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!(command == "sites"))
            return false;
        if (!Session::IsInGame() || PlayerItems::local is null || LocalPlayer::local is null) {
            output = "not in a game";
            return true;
        }

        const Vector<String> words = arguments.SplitWords();
        if (words.size() == 1 && words[0] == "here") {
            const FVector3 direction = GetPlayer().Normalized();
            output = "\"direction\": [ " + String::FromFloat(direction.x, 8) + ", " + String::FromFloat(direction.y, 8) + ", "
                + String::FromFloat(direction.z, 8) + " ]";
            return true;
        }

        if (words.size() == 2 && words[0] == "goto") {
            const SiteDefinition@ site = Sites::Find(words[1]);
            if (site is null) {
                output = "no site '" + words[1] + "'";
                return true;
            }

            /// с высоты: земля рядом с новым местом строится не сразу
            const FVector3 beside = site.direction * (GetPlayer().Length() + 12.0f) - Items::GetSurfaceTangent(site.direction) * 6.0f;
            gameObject.GetTransform().SetGlobalTranslation(PlayerItems::local.GetBodyOrigin() + beside);
            output = "moved to " + site.id;
            return true;
        }

        if (words.size() == 2 && words[0] == "read") {
            output = PlayerItems::local.ReadNote(words[1]) ? "reading " + words[1] : "no note '" + words[1] + "' on this body";
            return true;
        }

        for (uint i = 0; i < Sites::GetCount(); ++i) {
            output += (i > 0 ? "; " : "") + Sites::definitions[i].id + ": " + String::FromFloat(GetDistance(Sites::definitions[i]), 0) + " m, "
                + (IsPlaced(Sites::definitions[i].id) ? "placed" : "not placed");
        }
        return true;
    }
}
