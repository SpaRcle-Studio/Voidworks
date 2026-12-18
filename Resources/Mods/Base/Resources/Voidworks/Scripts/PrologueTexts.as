/// Строки пролога: порядок и время - Voidworks/Prologue/Prologue.json, сами тексты - Localization/<язык>/Prologue.json.
/// Подстановки: {iteration}, {previous}, {cause} и {conclusion} прошлого персонажа.

class PrologueLine
{
    /// секунды от начала этапа; у журнала - не задано, строки идут одна за другой с паузой pause
    float at = 0.0f;
    float duration = 0.0f;
    float pause = 1.0f;
    /// отметка времени или id сообщения с ней
    String time;
    /// id сообщения
    String textId;
}

namespace PrologueTexts
{
    /// Глобальные переменные сбрасываются при перезагрузке скриптов: строки загружаются заново при первом обращении
    JsonValue json;
    bool isLoaded = false;

    JsonValueView@ GetRoot()
    {
        if (!isLoaded) {
            isLoaded = true;
            json.LoadLayeredResource("Voidworks/Prologue/Prologue.json");
        }
        return json.View();
    }

    Vector<PrologueLine> ReadLines(JsonValueView@ parent, const String&in key)
    {
        Vector<PrologueLine> lines;
        if (!parent.Has(key))
            return lines;

        JsonValueView@ list = parent.Get(key);
        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ entry = list.At(i);

            PrologueLine line;
            line.at = Json::GetFloat(entry, "at");
            line.duration = Json::GetFloat(entry, "duration");
            line.pause = Json::GetFloat(entry, "pause", 1.0f);
            line.time = Json::GetText(entry, "time");
            line.textId = Json::GetText(entry, "text");
            lines.pushBack(line);
        }
        return lines;
    }

    /// journal - полный пролог, record - запись о смерти
    Vector<PrologueLine> GetJournal(const String&in key)
    {
        return ReadLines(GetRoot(), key);
    }

    Vector<PrologueLine> GetSpeech(const String&in phase)
    {
        return ReadLines(GetRoot().Get("speech"), phase);
    }

    Vector<PrologueLine> GetTelemetry(const String&in phase)
    {
        return ReadLines(GetRoot().Get("telemetry"), phase);
    }

    String GetText(const String&in id)
    {
        String cause = Vitals::local !is null ? Vitals::local.GetDeathCause() : "";
        if (!Localization::Has("prologue.cause." + cause))
            cause = "unknown";

        return Localization::Get(id, "iteration", "" + Session::iteration, "previous", "" + Session::lostIteration,
            "cause", "@prologue.cause." + cause, "conclusion", "@prologue.lesson." + cause);
    }

    String GetTime(const PrologueLine&in line)
    {
        return Localization::Has(line.time) ? Localization::Get(line.time) : line.time;
    }
}
