/// Моды (ModManager движка) в консоли: список в порядке загрузки - следующий переопределяет предыдущих, - включение и
/// приоритет. Изменения сохраняются сразу, действуют после перезапуска игры.
/// Консоль: mods; mods enable|disable <id>; mods priority <id> <число> - больше - позже.

namespace Mods
{
    const String USAGE = "usage: mods [enable <id> | disable <id> | priority <id> <number>]";

    String Execute(const String&in arguments)
    {
        const Vector<String> words = arguments.SplitWords();
        if (words.size() == 0)
            return Describe();

        ModManager@ manager = ModManager::Instance();
        const int index = words.size() > 1 ? manager.Find(words[1]) : -1;
        if (words.size() > 1 && index < 0)
            return "no mod '" + words[1] + "'";

        if (words.size() == 2 && (words[0] == "enable" || words[0] == "disable"))
            manager.SetEnabled(uint(index), words[0] == "enable");
        else if (words.size() == 3 && words[0] == "priority" && words[2].IsInteger())
            manager.SetPriority(uint(index), words[2].ToInt(0));
        else
            return USAGE;

        return manager.SaveSettings() ? "saved, restart the game to apply" : "can't save the settings of the mods";
    }

    String Describe()
    {
        ModManager@ manager = ModManager::Instance();
        String result = "mods: " + manager.GetCount();
        if (!manager.IsLoadingAllowed())
            result += ", all disabled by --no-mods";
        for (uint i = 0; i < manager.GetCount(); ++i) {
            result += "\n  " + manager.GetId(i) + " " + manager.GetVersion(i) + " - " + manager.GetName(i) + ", priority " + manager.GetPriority(i);
            if (!manager.GetError(i).empty())
                result += ", NOT LOADED: " + manager.GetError(i);
            else if (manager.IsLoadingAllowed() && manager.IsActive(i) != manager.IsEnabled(i))
                result += manager.IsEnabled(i) ? ", enabled after a restart" : ", disabled after a restart";
            else if (!manager.IsActive(i))
                result += ", disabled";
        }
        return result;
    }
}
