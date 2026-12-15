/// Список изготовления (CraftingHud.as): рецепты одного предмета собраны в одну запись, записи отбираются по разделу
/// (Items.json: categories), поиску и доступности. Поиск идёт по названиям результата, ингредиентов и инструмента.

class CraftEntry
{
    /// что получается
    String item;
    uint category = 0;
    /// варианты - номера в Recipes
    Vector<uint> recipes;
    /// на сколько изготовлений хватит предметов у каждого варианта; 0 - и когда нет инструмента
    Vector<uint> crafts;

    /// в нижнем регистре: название и всё, по чему запись находится
    String searchName;
    String searchText;

    bool IsAvailable() const
    {
        for (uint i = 0; i < crafts.size(); ++i) {
            if (crafts[i] > 0)
                return true;
        }
        return false;
    }

    /// Первый вариант, на который всего хватает, иначе первый
    uint GetBestVariant() const
    {
        for (uint i = 0; i < crafts.size(); ++i) {
            if (crafts[i] > 0)
                return i;
        }
        return 0;
    }
}

namespace Search
{
    const String UPPER = "A B C D E F G H I J K L M N O P Q R S T U V W X Y Z А Б В Г Д Е Ж З И Й К Л М Н О П Р С Т У Ф Х Ц Ч Ш Щ Ъ Ы Ь Э Ю Я Ё ё";
    const String LOWER = "a b c d e f g h i j k l m n o p q r s t u v w x y z а б в г д е ж з и й к л м н о п р с т у ф х ц ч ш щ ъ ы ь э ю я е е";

    /// Нижний регистр латиницы и кириллицы, ё - как е. String::ToLower зависит от локали системы и портит байты UTF-8
    String Normalize(const String&in text)
    {
        const Vector<String> upper = UPPER.Split(" ");
        const Vector<String> lower = LOWER.Split(" ");
        String result = text;
        for (uint i = 0; i < upper.size(); ++i) {
            if (result.contains(upper[i]))
                result = result.Replace(upper[i], lower[i]);
        }
        return result;
    }
}

class CraftCatalog
{
    private Vector<CraftEntry@> m_entries;
    /// сколько записей в каждом разделе
    private Vector<uint> m_categoryCounts;
    /// сколько каждого предмета у игрока, по индексам Items::Find
    private Vector<uint> m_counts;
    /// названия предметов для поиска, по тем же индексам; пусто - ещё не нужно было
    private Vector<String> m_searchNames;
    private uint m_availableCount = 0;

    uint GetCount() const
    {
        return m_entries.size();
    }

    /// null - нет такой записи
    CraftEntry@ Get(uint index)
    {
        if (index >= m_entries.size())
            return null;
        return m_entries[index];
    }

    /// Запись, которая даёт предмет item, -1 - его не изготовить
    int Find(const String&in item) const
    {
        for (uint i = 0; i < m_entries.size(); ++i) {
            if (m_entries[i].item == item)
                return int(i);
        }
        return -1;
    }

    /// Запись, которая даёт инструмент вида tool, -1 - такой нет
    int FindTool(const String&in tool) const
    {
        for (uint i = 0; i < m_entries.size(); ++i) {
            ItemDefinition@ definition = Items::Get(m_entries[i].item);
            if (definition !is null && definition.tool == tool)
                return int(i);
        }
        return -1;
    }

    uint GetCategoryCount(uint category) const
    {
        return category < m_categoryCounts.size() ? m_categoryCounts[category] : 0;
    }

    /// Сколько записей сейчас можно изготовить
    uint GetAvailableCount() const
    {
        return m_availableCount;
    }

    /// index - Items::Find
    uint GetItemCount(int index) const
    {
        return index < 0 || uint(index) >= m_counts.size() ? 0 : m_counts[uint(index)];
    }

    /// Только известные игроку рецепты (Knowledge.as). Вызывается и при смене языка: тексты поиска - на языке игрока
    void Build()
    {
        m_searchNames.clear();
        m_searchNames.resize(Items::GetCount());
        m_entries.clear();
        m_categoryCounts.clear();
        for (uint i = 0; i < Items::categories.size(); ++i)
            m_categoryCounts.pushBack(0);

        for (uint i = 0; i < Recipes::GetCount(); ++i) {
            Recipe@ recipe = Recipes::Get(i);
            if (!Knowledge::IsRecipeKnown(recipe))
                continue;

            const int found = Find(recipe.result);
            CraftEntry@ entry = found < 0 ? CreateEntry(recipe.result) : m_entries[uint(found)];

            entry.recipes.pushBack(i);
            entry.crafts.pushBack(0);
            for (uint j = 0; j < recipe.ingredients.size(); ++j)
                entry.searchText += " " + GetSearchName(recipe.ingredients[j].item);
            if (!recipe.tool.empty())
                entry.searchText += " " + Search::Normalize(Localization::Get("tool." + recipe.tool));
        }
    }

    private CraftEntry@ CreateEntry(const String&in item)
    {
        CraftEntry@ entry = CraftEntry();
        entry.item = item;
        ItemDefinition@ definition = Items::Get(item);
        if (definition !is null)
            entry.category = definition.category;
        if (entry.category < m_categoryCounts.size())
            ++m_categoryCounts[entry.category];

        entry.searchName = GetSearchName(item);
        entry.searchText = entry.searchName;
        m_entries.pushBack(entry);
        return entry;
    }

    private String GetSearchName(const String&in item)
    {
        const int index = Items::Find(item);
        if (index < 0)
            return "";
        if (m_searchNames[uint(index)].empty())
            m_searchNames[uint(index)] = Search::Normalize(Localization::Get(Items::GetNameId(item)));
        return m_searchNames[uint(index)];
    }

    /// Пересчёт доступности после изменения инвентаря
    void Refresh(const PlayerInventory@ inventory)
    {
        inventory.CollectCounts(m_counts);

        Vector<String> tools;
        for (uint i = 0; i < Items::GetCount(); ++i) {
            ItemDefinition@ definition = Items::GetAt(int(i));
            if (m_counts[i] > 0 && !definition.tool.empty())
                tools.pushBack(definition.tool);
        }

        m_availableCount = 0;
        for (uint i = 0; i < m_entries.size(); ++i) {
            CraftEntry@ entry = m_entries[i];
            for (uint j = 0; j < entry.recipes.size(); ++j) {
                Recipe@ recipe = Recipes::Get(entry.recipes[j]);
                entry.crafts[j] = recipe.tool.empty() || Contains(tools, recipe.tool) ? recipe.GetMaxCrafts(m_counts) : 0;
            }
            if (entry.IsAvailable())
                ++m_availableCount;
        }
    }

    bool HasTool(const String&in tool) const
    {
        for (uint i = 0; i < m_counts.size(); ++i) {
            if (m_counts[i] > 0 && Items::GetAt(int(i)).tool == tool)
                return true;
        }
        return false;
    }

    private bool Contains(const Vector<String>&in values, const String&in value) const
    {
        for (uint i = 0; i < values.size(); ++i) {
            if (values[i] == value)
                return true;
        }
        return false;
    }

    /// Номера подходящих записей: доступные впереди, среди них - сначала найденные по своему названию, затем порядок
    /// Recipes.json. category -1 - все разделы; в query должны найтись все слова
    void Filter(int category, const String&in query, bool isOnlyAvailable, Vector<uint>& result) const
    {
        result.clear();
        const Vector<String> words = Search::Normalize(query).SplitWords();

        for (int rank = 0; rank < 4; ++rank) {
            for (uint i = 0; i < m_entries.size(); ++i) {
                const CraftEntry@ entry = m_entries[i];
                if (category >= 0 && entry.category != uint(category))
                    continue;

                const bool isAvailable = entry.IsAvailable();
                if (isOnlyAvailable && !isAvailable)
                    continue;
                if ((isAvailable ? 0 : 2) + (HasAll(entry.searchName, words) ? 0 : 1) == rank && HasAll(entry.searchText, words))
                    result.pushBack(i);
            }
        }
    }

    private bool HasAll(const String&in text, const Vector<String>&in words) const
    {
        for (uint i = 0; i < words.size(); ++i) {
            if (!text.contains(words[i]))
                return false;
        }
        return true;
    }
}
