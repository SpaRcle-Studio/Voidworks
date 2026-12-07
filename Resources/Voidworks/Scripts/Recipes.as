/// Рецепты изготовления из Voidworks/Items/Recipes.json: одинаковы у всех процессов, по сети рецепт передается id.
/// Изготовление проверяет и применяет сервер (ItemsServer.as), игрок по тем же описаниям показывает доступность.

class RecipeIngredient
{
    String item;
    uint count = 1;
}

class Recipe
{
    String id;
    String result;
    uint count = 1;
    Vector<RecipeIngredient> ingredients;

    bool CanCraft(const Inventory&in inventory) const
    {
        for (uint i = 0; i < ingredients.size(); ++i) {
            if (inventory.Count(ingredients[i].item) < ingredients[i].count)
                return false;
        }
        return true;
    }

    /// Все или ничего: без ингредиентов или места под результат инвентарь не меняется
    bool Craft(Inventory& inventory) const
    {
        if (!CanCraft(inventory))
            return false;

        const Vector<ItemStack> before = inventory.slots;
        for (uint i = 0; i < ingredients.size(); ++i)
            inventory.Remove(ingredients[i].item, ingredients[i].count);

        if (inventory.Add(result, count) > 0) {
            inventory.slots = before;
            return false;
        }

        return true;
    }

    /// "4 Stone, 3 Stick"
    String DescribeIngredients() const
    {
        String text;
        for (uint i = 0; i < ingredients.size(); ++i) {
            if (i > 0)
                text += ", ";
            text += ingredients[i].count + " " + Items::GetName(ingredients[i].item);
        }
        return text;
    }
}

namespace Recipes
{
    /// Глобальные переменные сбрасываются при перезагрузке скриптов: описания загружаются заново при первом обращении
    Vector<Recipe> recipes;
    bool isLoaded = false;

    uint ReadCount(JsonValueView@ entry)
    {
        const int64 count = entry.Get("count").GetInt();
        return count < 1 ? 1 : uint(count);
    }

    void Load()
    {
        isLoaded = true;
        recipes.clear();

        JsonValue json;
        if (!json.LoadResource("Voidworks/Items/Recipes.json"))
            return;

        JsonValueView@ list = json.View().Get("recipes");
        if (list is null || !list.IsValid())
            return;

        for (uint i = 0; i < list.GetCount(); ++i) {
            JsonValueView@ entry = list.At(i);

            Recipe recipe;
            recipe.id = String(entry.Get("id").GetString());
            recipe.result = String(entry.Get("result").GetString());
            if (entry.Has("count"))
                recipe.count = ReadCount(entry);

            JsonValueView@ ingredients = entry.Get("ingredients");
            for (uint j = 0; ingredients !is null && j < ingredients.GetCount(); ++j) {
                JsonValueView@ ingredientEntry = ingredients.At(j);

                RecipeIngredient ingredient;
                ingredient.item = String(ingredientEntry.Get("item").GetString());
                if (ingredientEntry.Has("count"))
                    ingredient.count = ReadCount(ingredientEntry);
                recipe.ingredients.pushBack(ingredient);
            }

            if (!recipe.id.empty() && Items::Exists(recipe.result))
                recipes.pushBack(recipe);
        }
    }

    uint GetCount()
    {
        if (!isLoaded)
            Load();
        return recipes.size();
    }

    /// null - нет такого рецепта
    Recipe@ Get(uint index)
    {
        if (index >= GetCount())
            return null;
        return recipes[index];
    }

    /// null - нет такого рецепта
    Recipe@ Find(const String&in id)
    {
        for (uint i = 0; i < GetCount(); ++i) {
            if (recipes[i].id == id)
                return recipes[i];
        }
        return null;
    }
}
