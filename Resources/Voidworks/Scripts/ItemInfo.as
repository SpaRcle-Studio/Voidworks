/// Свойства предмета словами для подсказки и окна изготовления: чем работает, сколько прочности, что внутри, чем полезен.
/// Тексты - Game.json: item_info.

namespace ItemInfo
{
    String FormatPercent(float value)
    {
        return "" + int(value * 100.0f + 0.5f);
    }

    String FormatNumber(float value)
    {
        return String::FromFloat(value, Math::Abs(value - float(int(value))) < 0.05f ? 0 : 1);
    }

    /// По одному свойству на строку
    Vector<String> Describe(const String&in id, const ItemData&in data)
    {
        Vector<String> lines;
        const ItemDefinition@ definition = Items::Get(id);
        if (definition is null)
            return lines;

        if (!Items::Exists(id)) {
            lines.pushBack(Localization::Get("item_info.missing", "id", id));
            return lines;
        }
        if (!Knowledge::IsIdentified(definition)) {
            lines.pushBack(Localization::Get("item_info.unidentified"));
            return lines;
        }

        DescribeQuality(lines, definition, data);
        DescribeContent(lines, id, definition, data);
        DescribeUses(lines, definition, data);
        DescribeHeat(lines, definition, data);
        return lines;
    }

    void DescribeQuality(Vector<String>& lines, const ItemDefinition@ definition, const ItemData&in data)
    {
        const int grade = Items::GetGrade(data);
        if (grade > 0)
            lines.pushBack(Localization::Get("item_info.grade", "grade", "" + grade));
        if (!definition.tool.empty())
            lines.pushBack(Localization::Get("item_info.tool", "tool", Items::GetToolNameLink(definition.tool)));
        if (definition.durability > 0) {
            const int64 total = int64(Items::GetDurability(definition, data));
            const int64 left = total - data.GetInteger(ItemKeys::WEAR);
            lines.pushBack(Localization::Get("item_info.durability", "left", "" + (left < 0 ? 0 : left), "total", "" + total));
        }
        if (data.Has(ItemKeys::SHARPNESS))
            lines.pushBack(Localization::Get("item_info.sharpness", "value", "" + data.GetInteger(ItemKeys::SHARPNESS)));
        if (definition.durability == 0 && data.Has(ItemKeys::TOUGHNESS))
            lines.pushBack(Localization::Get("item_info.toughness", "value", "" + data.GetInteger(ItemKeys::TOUGHNESS)));
        if (data.Has(ItemKeys::EVENNESS))
            lines.pushBack(Localization::Get("item_info.vessel", "capacity", String::FromFloat(float(data.GetInteger(ItemKeys::CAPACITY)) / 1000.0f, 1),
                "evenness", "" + data.GetInteger(ItemKeys::EVENNESS)));
        if (definition.isAirDried && PotteryQuality::IsFragile(data))
            lines.pushBack(Localization::Get("item_info.fragile"));
    }

    /// Еда и содержимое посуды
    void DescribeContent(Vector<String>& lines, const String&in id, const ItemDefinition@ definition, const ItemData&in data)
    {
        const ContentDefinition@ content = Contents::Of(data);
        if (content is null && !Contents::IsEmpty(data))
            lines.pushBack(Localization::Get("item_info.missing", "id", data.GetText(ItemKeys::CONTENT)));

        const String pieces = Cooking::DescribePieces(data);
        if (!pieces.empty())
            lines.pushBack(pieces);

        const ItemConsumed serving = Cooking::GetServing(id, data);
        if (serving.food > 0.0f)
            lines.pushBack(Localization::Get("item_info.food", "value", FormatPercent(serving.food)));
        if (serving.water > 0.0f)
            lines.pushBack(Localization::Get("item_info.water", "value", FormatPercent(serving.water)));
        if (serving.warmth > 0.0f)
            lines.pushBack(Localization::Get("item_info.warmth", "value", FormatPercent(serving.warmth)));

        if (Vessels::IsWater(data)) {
            const uint full = Vessels::GetFull(definition, data, content);
            if (full > 1)
                lines.pushBack(Localization::Get("item_info.sips", "count", "" + Vessels::GetLeft(definition, data), "total", "" + full));
            lines.pushBack(Localization::Get("item_info.pours"));
            if (definition.vessel.pieces > 0)
                lines.pushBack(Localization::Get("item_info.cookware"));
        }
        else if (Contents::IsKind(data, Contents::MEAL_KIND))
            lines.pushBack(Localization::Get("item_info.servings", "count", "" + Vessels::GetLeft(definition, data)));
        else if (Cooking::IsRaw(data))
            lines.pushBack(Localization::Get("item_info.cook"));

        if (Vessels::IsLadled(definition, data))
            lines.pushBack(Localization::Get("item_info.ladle"));
        if (Vessels::IsEmptyBowl(definition, data))
            lines.pushBack(Localization::Get("item_info.bowl"));
        if (definition.storage > 0 && Contents::IsEmpty(data))
            lines.pushBack(Localization::Get("item_info.storage", "count", "" + Vessels::GetStorageSize(definition, data)));

        if (definition.cooked > 0.0f)
            lines.pushBack(Localization::Get("item_info.cooked", "value", FormatPercent(definition.cooked)));
        /// о яде кусков сваренное блюдо молчит
        if (definition.cookedSicknessChance > 0.0f)
            lines.pushBack(Localization::Get("item_info.poisonous"));
        else if (definition.sicknessChance > 0.0f)
            lines.pushBack(Localization::Get("item_info.sickness_food"));
        else if (content !is null && content.sicknessChance > 0.0f)
            lines.pushBack(Localization::Get("item_info.sickness"));
        if (Vessels::CanFill(definition, data))
            lines.pushBack(Localization::Get("item_info.fillable"));
    }

    void DescribeUses(Vector<String>& lines, const ItemDefinition@ definition, const ItemData&in data)
    {
        const BuildPartDefinition@ part = definition.part.empty() ? null : BuildParts::Find(definition.part);
        if (part !is null && part.furnace !is null) {
            lines.pushBack(Localization::Get("item_info.heat", "value", FormatNumber(part.furnace.heat)));
            if (part.furnace.startFuel > 0.0f)
                lines.pushBack(Localization::Get("item_info.burn_time", "value", FormatNumber(part.furnace.startFuel / 60.0f)));
        }
        if (definition.isPlaceable && definition.restBonus > 1.0f)
            lines.pushBack(Localization::Get("item_info.rest", "value", FormatNumber(definition.restBonus)));
        if (definition.fillVolume > 0.0f)
            lines.pushBack(Localization::Get("item_info.fill"));
    }

    /// Влажность, температура и то, как предмет от них горит
    void DescribeHeat(Vector<String>& lines, const ItemDefinition@ definition, const ItemData&in data)
    {
        const float moisture = Drying::GetMoisture(data);
        if (moisture > 0.0f)
            lines.pushBack(Localization::Get(definition.isAirDried ? "item_info.moisture_air" : "item_info.moisture", "value", FormatPercent(moisture)));
        const float temperature = Heat::Get(data);
        if (temperature > Furnaces::AMBIENT + 20.0f)
            lines.pushBack(Localization::Get("item_info.temperature", "value", "" + int(temperature)));
        if (definition.fuel > 0.0f)
            lines.pushBack(Localization::Get("item_info.fuel", "value", FormatNumber(definition.GetBurnTime(moisture) / 60.0f), "heat",
                FormatNumber(definition.GetBurnHeat(moisture))));
    }
}
