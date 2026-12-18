/// Знания игрока: что он держал в руках, что опознал, какие записи прочитал. Хранит сервер в записи игрока
/// (PlayersServer.as), смерть персонажа их не отнимает. У каждого игрока они свои.
/// Предмет вспоминается, попав в инвентарь. Рецепт - когда знакомы все его ингредиенты или сам результат: показать
/// рецепт другому игроку можно, дав ему готовую вещь.
/// Предмет с unidentified (Items.json) называется по описанию (Content.json: unknown.<id>), пока его не применили:
/// не съели или не изготовили что-то из него.
/// О вещи, которая впервые попала в руки, персонаж может подумать (Journal.json: thought.<id>) - это намёк, что с ней делать.

class KnowledgeEntry
{
    /// Knowledge::ITEM, CONTENT, USE или NOTE
    String kind;
    /// предмет, содержимое посуды (Contents.as) или запись
    String id;
    /// игровое время (GameClock) и номер персонажа, который это узнал
    double time = 0.0;
    uint iteration = 0;
}

/// Сервер -> игрок: новые знания; isAll - все, какие есть, при входе
class KnowledgeUpdate : NetworkMessage
{
    Vector<KnowledgeEntry> entries;
    bool isAll = false;
}

namespace Knowledge
{
    const String ITEM = "item";
    const String CONTENT = "content";
    const String USE = "use";
    const String NOTE = "note";

    /// Выставляет JournalHud каждый кадр: глобальные переменные сбрасываются при перезагрузке скриптов
    PlayerKnowledge@ local;

    bool Has(const Vector<KnowledgeEntry>&in entries, const String&in kind, const String&in id)
    {
        for (uint i = 0; i < entries.size(); ++i) {
            if (entries[i].id == id && entries[i].kind == kind)
                return true;
        }
        return false;
    }

    bool Handle(NetworkMessage@ message)
    {
        return local !is null && local.Handle(message);
    }

    /// Названия зависят и от языка, и от того, что опознано: тексты, собранные раньше, сверяются по этому числу
    uint GetTextRevision()
    {
        return Localization::GetRevision() + (local is null ? 0 : local.GetRevision());
    }

    /// Игрок знает, что это: неизвестное называется описанием
    bool IsIdentified(const ItemDefinition@ definition)
    {
        return definition is null || !definition.isUnidentified || local is null || local.Has(USE, definition.id);
    }

    bool IsRecipeKnown(const Recipe@ recipe)
    {
        if (local is null || local.Has(ITEM, recipe.result))
            return true;

        for (uint i = 0; i < recipe.ingredients.size(); ++i) {
            if (!local.Has(ITEM, recipe.ingredients[i].item))
                return false;
        }
        return true;
    }
}

/// Знания игрока этого процесса
class PlayerKnowledge
{
    /// в порядке открытия
    Vector<KnowledgeEntry> entries;
    /// записи, которых игрок ещё не видел в журнале
    uint unread = 0;

    private uint m_revision = 0;

    uint GetRevision() const
    {
        return m_revision;
    }

    bool Has(const String&in kind, const String&in id) const
    {
        return Knowledge::Has(entries, kind, id);
    }

    void Clear()
    {
        if (entries.size() == 0)
            return;

        entries.clear();
        unread = 0;
        ++m_revision;
    }

    bool Handle(NetworkMessage@ message)
    {
        KnowledgeUpdate@ update = cast<KnowledgeUpdate>(message);
        if (update is null)
            return false;

        if (update.isAll) {
            entries = update.entries;
            unread = 0;
            ++m_revision;
            return true;
        }

        Vector<bool> wereKnown;
        for (uint i = 0; i < Recipes::GetCount(); ++i)
            wereKnown.pushBack(Knowledge::IsRecipeKnown(Recipes::Get(i)));

        for (uint i = 0; i < update.entries.size(); ++i)
            entries.pushBack(update.entries[i]);
        unread += update.entries.size();
        ++m_revision;

        for (uint i = 0; i < update.entries.size(); ++i) {
            if (update.entries[i].kind == Knowledge::USE)
                Loot::AddText(Localization::Get("journal.identified", "item", Items::GetNameLink(update.entries[i].id)));
            /// мысль о вещи, которая впервые в руках: что с ней можно сделать
            const String thought = "journal.thought." + update.entries[i].id;
            if (update.entries[i].kind == Knowledge::ITEM && Localization::Has(thought))
                Loot::AddText(Localization::Get("journal.thought_line", "text", Localization::Get(thought)));
        }
        ShowRecipes(wereKnown);
        return true;
    }

    /// Вещь, которую дают несколько рецептов, называется один раз
    private void ShowRecipes(const Vector<bool>&in wereKnown) const
    {
        bool isRecalled = false;
        for (uint i = 0; i < Recipes::GetCount(); ++i) {
            const Recipe@ recipe = Recipes::Get(i);
            if (wereKnown[i] || !Knowledge::IsRecipeKnown(recipe) || Has(Knowledge::ITEM, recipe.result))
                continue;

            bool isRepeated = false;
            for (uint j = 0; j < Recipes::GetCount(); ++j)
                isRepeated = isRepeated || (Recipes::Get(j).result == recipe.result && (wereKnown[j] || (j < i && Knowledge::IsRecipeKnown(Recipes::Get(j)))));
            if (!isRepeated)
                Loot::AddText(Localization::Get("journal.recalled", "item", Items::GetNameLink(recipe.result)));
            isRecalled = true;
        }
        if (isRecalled)
            Sounds::Play("recall", 0.5f);
    }
}
