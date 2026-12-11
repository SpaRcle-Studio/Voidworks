/// Сохранённые миры на диске. Мир - слот группы GROUP (SaveSystem движка: проверка целостности, прошлая запись
/// остаётся, пока не готова новая), автосохранение - соседний слот с суффиксом AUTO_SUFFIX.
/// Поля WorldSaveData хранятся по именам: у поля, которого в старом файле нет, остаётся значение по умолчанию.

class WaterSave
{
    String body;
    String state;
}

class WorldSaveData
{
    int version = 0;
    String name;
    /// GameClock, секунды
    double gameTime = 0.0;
    /// сколько реального времени мир был запущен, секунды
    double playTime = 0.0;

    Vector<PlayerRecord> players;

    Vector<WorldItem> items;
    uint nextItemId = 1;

    Vector<TerrainEditCommand> terrainEdits;

    Vector<TerrainObjectsArea> objectAreas;
    Vector<TerrainObjectsRegrowth> objectRegrowths;

    Vector<BuildGridRecord> grids;
    uint nextGridId = 1;

    Vector<WaterSave> water;
}

/// Строка списка сохранений: читается из метаданных слота, без самого мира
class WorldSaveEntry
{
    String slot;
    String name;
    String date;
    double playTime = 0.0;
    int64 sequence = 0;
    bool isAuto = false;
}

namespace WorldSaves
{
    const String GROUP = "worlds";
    const String FILE = "world.json";
    const String AUTO_SUFFIX = "_auto";
    const int VERSION = 1;

    /// От последнего сохранения к первому
    Vector<WorldSaveEntry> Enumerate()
    {
        Vector<WorldSaveEntry> entries;

        JsonValue@ list = SaveSystem::Instance().EnumerateSlotPreviews(GROUP);
        for (uint i = 0; i < list.View().GetCount(); ++i) {
            JsonValueView@ record = list.View().At(i);
            if (!record.Has("name") || !record.Has("sequence") || !record.Has("playTime") || !record.Has("isAuto"))
                continue;

            WorldSaveEntry entry;
            entry.slot = String(record.Get("slotId").GetString());
            entry.name = String(record.Get("name").GetString());
            entry.date = String(record.Get("displayTime").GetString());
            entry.playTime = record.Get("playTime").GetNumber();
            entry.sequence = record.Get("sequence").GetInt();
            entry.isAuto = record.Get("isAuto").GetBool();

            entries.pushBack(entry);
            for (uint place = entries.size() - 1; place > 0 && entries[place - 1].sequence < entries[place].sequence; --place) {
                const WorldSaveEntry older = entries[place - 1];
                entries[place - 1] = entries[place];
                entries[place] = older;
            }
        }

        return entries;
    }

    /// Слот мира без суффикса автосохранения
    String GetWorldSlot(const String&in slot)
    {
        if (!IsAuto(slot))
            return slot;
        return slot.substring(0, slot.size() - AUTO_SUFFIX.size());
    }

    bool IsAuto(const String&in slot)
    {
        return slot.size() > AUTO_SUFFIX.size() && slot.ends_with(AUTO_SUFFIX);
    }

    String FindFreeSlot()
    {
        const Vector<WorldSaveEntry> entries = Enumerate();
        uint number = 1;
        while (HasWorld(entries, "world_" + number))
            ++number;
        return "world_" + number;
    }

    bool HasWorld(const Vector<WorldSaveEntry>&in entries, const String&in worldSlot)
    {
        for (uint i = 0; i < entries.size(); ++i) {
            if (GetWorldSlot(entries[i].slot) == worldSlot)
                return true;
        }
        return false;
    }

    /// Пустая строка - прочитано, иначе причина ошибки
    String Read(const String&in slotName, WorldSaveData&inout data)
    {
        SaveSlot@ slot = SaveSystem::Instance().OpenSlot(GROUP, slotName);
        if (slot is null)
            return "can't read the save: " + SaveSystem::Instance().GetError();

        const bool hasFile = slot.HasFile(FILE);
        const String text = slot.GetFile(FILE);
        SaveSystem::Instance().CloseSlot(GROUP, slotName);

        if (!hasFile)
            return "there is no save '" + slotName + "'";

        if (!DeserializeScriptValue(text, data))
            return "the save is corrupted";

        if (data.version > VERSION)
            return "the save was made by a newer version of the game";

        return "";
    }

    /// Пустая строка - записано, иначе причина ошибки
    String Write(const String&in slotName, const WorldSaveData&in data)
    {
        int64 sequence = 1;
        const Vector<WorldSaveEntry> entries = Enumerate();
        if (entries.size() > 0)
            sequence = entries[0].sequence + 1;

        SaveSlot@ slot = SaveSystem::Instance().OpenSlot(GROUP, slotName);
        if (slot is null)
            return "can't open the save: " + SaveSystem::Instance().GetError();

        JsonValue metadata;
        metadata.MakeObject();

        JsonValue value;
        value.SetString(data.name);
        metadata.Set("name", value);
        value.SetNumber(data.playTime);
        metadata.Set("playTime", value);
        value.SetInt(sequence);
        metadata.Set("sequence", value);
        value.SetBool(IsAuto(slotName));
        metadata.Set("isAuto", value);
        slot.SetMetadata(metadata);

        String error;
        if (!slot.SetFile(FILE, SerializeScriptValue(data)))
            error = "can't save: " + slot.GetError();
        else if (!SaveSystem::Instance().FlushSlot(GROUP, slotName))
            error = "can't save: " + SaveSystem::Instance().GetError();

        /// открытый слот держал бы весь мир в памяти
        SaveSystem::Instance().CloseSlot(GROUP, slotName);
        return error;
    }

    /// Удаляет только выбранную запись: автосохранение и ручное - разные слоты
    bool Delete(const String&in slotName)
    {
        return SaveSystem::Instance().DeleteSlot(GROUP, slotName);
    }

    String FormatPlayTime(double seconds)
    {
        const int minutes = int(seconds / 60.0);
        if (minutes < 60)
            return "" + minutes + " min";
        return "" + (minutes / 60) + " h " + (minutes % 60) + " min";
    }
}
