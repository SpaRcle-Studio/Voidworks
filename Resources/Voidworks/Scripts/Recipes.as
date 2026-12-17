/// Рецепты изготовления из Voidworks/Items/Recipes.json: одинаковы у всех процессов, по сети рецепт передается id.
/// Изготовление проверяет и применяет сервер (ItemsServer.as), игрок по тем же описаниям показывает доступность.

class RecipeIngredient
{
    String item;
    uint count = 1;
    /// Items::Find, -1 - такого предмета нет
    int index = -1;
    /// лезвие или головка, всегда одна: результат берёт её качество и форму (ItemKeys::SHARPNESS, TOUGHNESS, FORM)
    bool isWorkingPart = false;
    /// качество результата, если у самой рабочей части его нет, %
    int64 sharpness = 100;
    int64 toughness = 100;
}

class Recipe
{
    String id;
    String result;
    uint count = 1;
    /// результат мокрый: с полной влажностью (Drying.as)
    bool isFresh = false;
    Vector<RecipeIngredient> ingredients;
    /// вид инструмента (Items.json: tool), который должен быть в инвентаре: не тратится, изнашивается на одно применение;
    /// пусто - не нужен
    String tool;

    bool CanCraft(const Inventory&in inventory) const
    {
        if (!tool.empty() && inventory.FindTool(tool) < 0)
            return false;

        for (uint i = 0; i < ingredients.size(); ++i) {
            if (inventory.Count(ingredients[i].item) < ingredients[i].count)
                return false;
        }
        return true;
    }

    /// На сколько изготовлений хватит ингредиентов, инструмент не учитывается. counts - PlayerInventory::CollectCounts
    uint GetMaxCrafts(const Vector<uint>&in counts) const
    {
        uint result = ingredients.size() == 0 ? 1 : 0xffffffff;
        for (uint i = 0; i < ingredients.size(); ++i) {
            const uint stored = ingredients[i].index < 0 || uint(ingredients[i].index) >= counts.size() ? 0 : counts[uint(ingredients[i].index)];
            result = Items::Min(result, stored / ingredients[i].count);
        }
        return result;
    }

    /// Все или ничего: без ингредиентов или места под результат инвентарь не меняется
    bool Craft(Inventory& inventory) const
    {
        if (!CanCraft(inventory))
            return false;

        const Vector<ItemStack> before = inventory.slots;
        ItemData data = GetQuality(inventory);
        for (uint i = 0; i < ingredients.size(); ++i) {
            if (ingredients[i].isWorkingPart)
                inventory.Take(uint(FindWorkingPart(inventory, ingredients[i].item)), 1);
            else
                inventory.Remove(ingredients[i].item, ingredients[i].count);
        }

        if (isFresh)
            data.SetInteger(ItemKeys::MOISTURE, Drying::FULL);
        if (inventory.Add(result, count, data) > 0) {
            inventory.slots = before;
            return false;
        }

        const int toolSlot = tool.empty() ? -1 : inventory.FindTool(tool);
        if (toolSlot >= 0)
            inventory.Wear(uint(toolSlot), 1);

        return true;
    }

    /// Качество результата до того, как известна сама рабочая часть
    ItemData GetQuality() const
    {
        ItemData data;
        for (uint i = 0; i < ingredients.size(); ++i) {
            if (ingredients[i].sharpness != 100)
                data.SetInteger(ItemKeys::SHARPNESS, ingredients[i].sharpness);
            if (ingredients[i].toughness != 100)
                data.SetInteger(ItemKeys::TOUGHNESS, ingredients[i].toughness);
        }
        return data;
    }

    /// Качество с рабочими частями, которые пойдут в дело из этого инвентаря
    ItemData GetQuality(const Inventory&in inventory) const
    {
        ItemData data = GetQuality();
        for (uint i = 0; i < ingredients.size(); ++i) {
            const int slot = ingredients[i].isWorkingPart ? FindWorkingPart(inventory, ingredients[i].item) : -1;
            if (slot >= 0)
                CopyQuality(inventory.slots[uint(slot)].data, data);
        }
        return data;
    }

    /// Ячейка лучшей части: острота и крепость вместе, из равных - первая. -1 - нет
    private int FindWorkingPart(const Inventory&in inventory, const String&in item) const
    {
        int result = -1;
        int64 best = -1;
        for (uint i = 0; i < inventory.slots.size(); ++i) {
            if (!(inventory.slots[i].item == item) || inventory.slots[i].IsEmpty())
                continue;

            const int64 quality = inventory.slots[i].data.GetInteger(ItemKeys::SHARPNESS, 100) + inventory.slots[i].data.GetInteger(ItemKeys::TOUGHNESS, 100);
            if (quality > best) {
                best = quality;
                result = int(i);
            }
        }
        return result;
    }

    private void CopyQuality(const ItemData&in part, ItemData& data) const
    {
        if (part.Has(ItemKeys::SHARPNESS))
            data.SetInteger(ItemKeys::SHARPNESS, part.GetInteger(ItemKeys::SHARPNESS));
        if (part.Has(ItemKeys::TOUGHNESS))
            data.SetInteger(ItemKeys::TOUGHNESS, part.GetInteger(ItemKeys::TOUGHNESS));
        if (part.Has(ItemKeys::FORM))
            data.SetText(ItemKeys::FORM, part.GetText(ItemKeys::FORM));
    }

    /// "4 камня, 3 палки", с инструментом - "2 палки  —  инструмент: нож"
    String DescribeIngredients() const
    {
        String text;
        for (uint i = 0; i < ingredients.size(); ++i) {
            if (i > 0)
                text += ", ";
            text += Items::DescribeCount(ingredients[i].item, ingredients[i].count);
        }

        if (!tool.empty())
            text += Localization::Get("hud.recipe_tool", "tool", Items::GetToolNameLink(tool));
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
        if (!json.LoadLayeredResource("Voidworks/Items/Recipes.json"))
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
            recipe.isFresh = entry.Has("fresh") && entry.Get("fresh").GetBool();
            if (entry.Has("tool"))
                recipe.tool = String(entry.Get("tool").GetString());

            JsonValueView@ ingredients = entry.Get("ingredients");
            for (uint j = 0; ingredients !is null && j < ingredients.GetCount(); ++j) {
                JsonValueView@ ingredientEntry = ingredients.At(j);

                RecipeIngredient ingredient;
                ingredient.item = String(ingredientEntry.Get("item").GetString());
                ingredient.index = Items::Find(ingredient.item);
                ingredient.isWorkingPart = ingredientEntry.Has("workingPart") && ingredientEntry.Get("workingPart").GetBool();
                if (ingredientEntry.Has("sharpness"))
                    ingredient.sharpness = ingredientEntry.Get("sharpness").GetInt();
                if (ingredientEntry.Has("toughness"))
                    ingredient.toughness = ingredientEntry.Get("toughness").GetInt();
                if (ingredientEntry.Has("count") && !ingredient.isWorkingPart)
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
