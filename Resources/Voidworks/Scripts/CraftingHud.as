/// Изготовление в открытом рюкзаке (PlayerInventory::IsOpen), разметка - Prefabs/UI/Crafting.prefab. Слева разделы, в
/// середине поиск и сетка предметов (CraftCatalog.as), справа выбранный предмет: чем полезен, что нужно и сколько этого есть.
/// Ячеек столько, сколько видно: число рецептов на кадр не влияет. Чего не хватает, то приглушено.
/// ЛКМ - выбрать, двойной щелчок - изготовить, Shift+ЛКМ - изготовить всё, колесо - листать; щелчок по ингредиенту -
/// показать, как его изготовить.
/// Консоль: craft_menu [предмет] - выбрать предмет и показать состояние списка.

class CraftIngredientRow
{
    GameObject@ object;
    UIButton@ button;
    Sprite@ icon;
    String shownItem;
    /// запись списка, которая его даёт; -1 - не изготавливается
    int entry = -1;
}

class CraftCategoryButton
{
    UIButton@ button;
    /// номер в Items::categories, -1 - все разделы
    int category = -1;
}

class CraftingHud : ScriptBehaviour, IConsoleCommandHandler
{
    String ingredientPrefab = "Voidworks/Prefabs/UI/CraftIngredient.prefab";
    String categoryPrefab = "Voidworks/Prefabs/UI/CraftCategory.prefab";
    uint columns = 7;
    uint minRows = 3;
    uint maxRows = 8;
    /// низ окна над низом экрана и зазор над ним
    float bottom = 290.0f;
    float topGap = 8.0f;
    /// отступы сетки от верха и низа окна
    float gridTop = 92.0f;
    float gridBottom = 16.0f;
    float categoryStep = 36.0f;
    float ingredientStep = 33.0f;
    float unavailableOpacity = 0.4f;
    float doubleClickTime = 0.35f;
    /// сколько свойств предмета помещается рядом с его картинкой
    uint maxProperties = 4;

    private GameObject@ m_panel;
    private TransformRect@ m_root;
    private TransformRect@ m_panelRect;
    private UIInputField@ m_search;
    private UIButton@ m_onlyAvailableButton;
    private GameObject@ m_grid;
    private UIScrollBar@ m_scrollBar;
    private GameObject@ m_details;
    private Sprite@ m_detailsIcon;
    private UIButton@ m_craftButton;
    private UIButton@ m_craftAllButton;
    private UIButton@ m_previousButton;
    private UIButton@ m_nextButton;
    private SlotsView m_cells;
    private Vector<CraftCategoryButton@> m_categories;
    private Vector<CraftIngredientRow@> m_ingredients;

    private CraftCatalog m_catalog;
    private Vector<uint> m_visible;
    private String m_query;
    private int m_category = -1;
    private bool m_isOnlyAvailable = false;

    /// выбранная запись и её вариант
    private int m_selected = -1;
    private uint m_variant = 0;

    private uint m_rows = 0;
    private uint m_firstRow = 0;
    private float m_scrollValue = 0.0f;

    /// -1 - еще не выставлялось
    private int m_isShown = -1;
    private bool m_isFilterDirty = true;
    private bool m_isViewDirty = true;
    private bool m_isClosing = false;
    /// Knowledge::GetTextRevision, с которой собран список
    private uint m_shownTexts = 0;
    private bool m_isCatalogBuilt = false;
    private PlayerInventory@ m_shownInventory;
    private uint m_shownRevision = 0;

    private int m_clickedEntry = -1;
    private float m_clickTimer = 0.0f;
    private int m_tipEntry = -1;
    private String m_tipTitle;
    private String m_tipText;

    void Awake()
    {
        /// хендлы на нативные объекты после перезагрузки скриптов null - разметка находится заново по именам
        @m_panel = null;
        ConsoleCommands::Register("craft_menu", "craft_menu [item]", "select an item in the crafting window and describe the list", this);
    }

    void OnDestroy()
    {
        ConsoleCommands::Unregister(this);
    }

    void Update(float dt)
    {
        PlayerInventory@ inventory = PlayerItems::local;
        const bool isShown = inventory !is null && Session::IsInGame() && inventory.IsOpen() && !Blocks::IsOpen() && !Journal::IsOpen();
        if (!EnsureLayout())
            return;

        const int state = isShown ? 1 : 0;
        if (state != m_isShown) {
            m_isShown = state;
            m_panel.SetEnabled(isShown);
            if (isShown) {
                m_search.SetText("");
                m_firstRow = 0;
                m_isFilterDirty = true;
            }
        }
        if (!isShown) {
            m_isClosing = false;
            return;
        }

        m_clickTimer -= dt;
        FitHeight();
        RefreshAvailability(inventory);

        if (!(m_search.GetText() == m_query)) {
            m_query = m_search.GetText();
            m_firstRow = 0;
            m_isFilterDirty = true;
        }

        HandleInput(inventory);
        if (m_isFilterDirty)
            ApplyFilter();
        UpdateScroll();

        if (m_isViewDirty) {
            m_isViewDirty = false;
            ShowCells();
            ShowDetails();
        }
    }

    private void RefreshAvailability(PlayerInventory@ inventory)
    {
        if (inventory is m_shownInventory && inventory.GetRevision() == m_shownRevision)
            return;

        @m_shownInventory = inventory;
        m_shownRevision = inventory.GetRevision();

        const uint available = m_catalog.GetAvailableCount();
        m_catalog.Refresh(inventory);
        m_isViewDirty = true;
        m_tipEntry = -1;
        /// ставшее недоступным остаётся на месте до следующего отбора: ячейки не прыгают под курсором во время изготовления
        if (m_isOnlyAvailable && m_catalog.GetAvailableCount() > available)
            m_isFilterDirty = true;
    }

    private void ApplyFilter()
    {
        m_isFilterDirty = false;
        m_isViewDirty = true;
        m_catalog.Filter(m_category, m_query, m_isOnlyAvailable, m_visible);

        bool isSelectedVisible = false;
        for (uint i = 0; i < m_visible.size(); ++i)
            isSelectedVisible = isSelectedVisible || int(m_visible[i]) == m_selected;
        if (!isSelectedVisible)
            Select(m_visible.size() > 0 ? int(m_visible[0]) : -1);

        Menu::SetText(m_panel, "Empty", m_visible.size() > 0 ? ""
            : Localization::Get(m_catalog.GetCount() > 0 ? "craft.nothing" : "craft.nothing_known"));
        Menu::SetEnabled(m_onlyAvailableButton.GetGameObject(), "Selected", m_isOnlyAvailable);
        for (uint i = 0; i < m_categories.size(); ++i)
            Menu::SetEnabled(m_categories[i].button.GetGameObject(), "Selected", m_categories[i].category == m_category);
    }

    private void Select(int entry)
    {
        m_selected = entry;
        m_isViewDirty = true;
        CraftEntry@ selected = entry < 0 ? null : m_catalog.Get(uint(entry));
        m_variant = selected is null ? 0 : selected.GetBestVariant();
    }

    /// Запись, которой может не быть в отобранном: отбор сбрасывается
    private void Reveal(int entry)
    {
        bool isVisible = false;
        for (uint i = 0; i < m_visible.size(); ++i)
            isVisible = isVisible || int(m_visible[i]) == entry;

        if (!isVisible) {
            m_category = -1;
            m_isOnlyAvailable = false;
            m_search.SetText("");
            m_query = "";
            ApplyFilter();
        }

        Select(entry);
        for (uint i = 0; i < m_visible.size(); ++i) {
            const uint row = i / columns;
            if (int(m_visible[i]) == entry && (row < m_firstRow || row >= m_firstRow + m_rows))
                m_firstRow = row;
        }
    }

    /// ------------------------------------------ мышь ------------------------------------------

    private void HandleInput(PlayerInventory@ inventory)
    {
        Input@ input = Input::Instance();

        /// поле поиска держит клавиатуру: рюкзак закрывается отсюда, на следующем кадре, если его уже не закрыл PlayerInventory
        if (m_isClosing) {
            m_isClosing = false;
            inventory.SetOpen(false);
            return;
        }
        if (m_search.IsEditing() && input.GetKeyDownRaw(KeyCode::Tab)) {
            m_search.DeactivateInput();
            m_isClosing = true;
            return;
        }

        const float scroll = input.GetMouseScroll().y;
        if (scroll > 0.0f && m_firstRow > 0)
            ScrollTo(m_firstRow - 1);
        else if (scroll < 0.0f && m_firstRow < GetMaxFirstRow())
            ScrollTo(m_firstRow + 1);

        if (InventoryPick::hand !is null && InventoryPick::hand.HasStack())
            return;

        const int cell = FindHoveredCell();
        ShowTip(cell);
        if (!input.GetMouseDown(MouseCode::MouseLeft))
            return;

        if (cell >= 0) {
            ClickEntry(inventory, int(m_visible[uint(cell)]), input.GetKeyRaw(KeyCode::LShift));
            return;
        }

        for (uint i = 0; i < m_categories.size(); ++i) {
            if (HudRows::IsHovered(m_categories[i].button)) {
                m_category = m_categories[i].category;
                m_firstRow = 0;
                m_isFilterDirty = true;
                return;
            }
        }

        if (HudRows::IsHovered(m_onlyAvailableButton)) {
            m_isOnlyAvailable = !m_isOnlyAvailable;
            m_firstRow = 0;
            m_isFilterDirty = true;
            return;
        }

        HandleDetailsClick(inventory);
    }

    private void HandleDetailsClick(PlayerInventory@ inventory)
    {
        CraftEntry@ entry = m_selected < 0 ? null : m_catalog.Get(uint(m_selected));
        if (entry is null)
            return;

        if (HudRows::IsHovered(m_craftButton))
            Craft(inventory, entry, 1);
        else if (HudRows::IsHovered(m_craftAllButton))
            Craft(inventory, entry, entry.crafts[m_variant]);
        else if (HudRows::IsHovered(m_previousButton) || HudRows::IsHovered(m_nextButton)) {
            const uint count = entry.recipes.size();
            m_variant = (m_variant + (HudRows::IsHovered(m_nextButton) ? 1 : count - 1)) % count;
            m_isViewDirty = true;
        }

        for (uint i = 0; i < m_ingredients.size(); ++i) {
            if (m_ingredients[i].object.IsEnabled() && m_ingredients[i].entry >= 0 && HudRows::IsHovered(m_ingredients[i].button)) {
                Reveal(m_ingredients[i].entry);
                return;
            }
        }
    }

    private void ClickEntry(PlayerInventory@ inventory, int index, bool isAll)
    {
        const bool isRepeated = index == m_clickedEntry && m_clickTimer > 0.0f;
        m_clickedEntry = index;
        m_clickTimer = doubleClickTime;
        if (index != m_selected)
            Select(index);

        CraftEntry@ entry = m_catalog.Get(uint(index));
        if (isAll)
            Craft(inventory, entry, entry.crafts[m_variant]);
        else if (isRepeated)
            Craft(inventory, entry, 1);
    }

    private void Craft(PlayerInventory@ inventory, CraftEntry@ entry, uint count)
    {
        if (count > 0 && entry.crafts[m_variant] > 0)
            inventory.RequestCraft(Recipes::Get(entry.recipes[m_variant]).id, count);
    }

    /// Номер в m_visible, -1 - курсор не над сеткой
    private int FindHoveredCell() const
    {
        int cell = m_cells.Find(UIControlState::Hovered);
        if (cell < 0)
            cell = m_cells.Find(UIControlState::Pressed);

        const int index = int(m_firstRow * columns) + cell;
        return cell < 0 || cell >= int(m_rows * columns) || index >= int(m_visible.size()) ? -1 : index;
    }

    private void ShowTip(int cell)
    {
        if (cell < 0)
            return;

        const int index = int(m_visible[uint(cell)]);
        CraftEntry@ entry = m_catalog.Get(uint(index));
        if (index != m_tipEntry) {
            m_tipEntry = index;
            m_tipTitle = Localization::Get(Items::GetNameId(entry.item));
            m_tipText = Recipes::Get(entry.recipes[entry.GetBestVariant()]).DescribeIngredients();
            if (entry.IsAvailable())
                m_tipText += "\n" + Localization::Get("craft.tip");
        }
        Tooltip::Show(m_cells.Get(uint(cell) - m_firstRow * columns).GetRect(), m_tipTitle, m_tipText);
    }

    /// ------------------------------------------ прокрутка ------------------------------------------

    private uint GetMaxFirstRow() const
    {
        const uint total = (m_visible.size() + columns - 1) / columns;
        return total > m_rows ? total - m_rows : 0;
    }

    private void ScrollTo(uint row)
    {
        m_firstRow = row;
        m_isViewDirty = true;
    }

    /// Полосу двигают и мышью: её значение, отличное от выставленного здесь, выбирает строку
    private void UpdateScroll()
    {
        const uint last = GetMaxFirstRow();
        GameObject@ bar = m_scrollBar.GetGameObject();
        if (bar.IsEnabled() != (last > 0))
            bar.SetEnabled(last > 0);

        if (last > 0 && Math::Abs(m_scrollBar.GetValue() - m_scrollValue) > 0.001f) {
            m_scrollValue = m_scrollBar.GetValue();
            const uint row = uint(m_scrollValue * float(last) + 0.5f);
            if (row != m_firstRow)
                ScrollTo(row);
            return;
        }

        if (m_firstRow > last)
            ScrollTo(last);
        if (!m_isViewDirty || last == 0)
            return;

        if (uint(m_scrollValue * float(last) + 0.5f) != m_firstRow) {
            m_scrollValue = float(m_firstRow) / float(last);
            m_scrollBar.SetValue(m_scrollValue);
        }
        m_scrollBar.SetSize(float(m_rows) / float(last + m_rows));
    }

    /// Окно занимает место над рюкзаком: на высоком экране строк больше
    private void FitHeight()
    {
        const float space = m_root.GetLayoutSize().y - bottom - topGap - gridTop - gridBottom;
        uint rows = space < Slots::STEP ? 1 : uint((space + 6.0f) / Slots::STEP);
        rows = rows < minRows ? minRows : Items::Min(rows, maxRows);
        if (rows != m_rows) {
            m_rows = rows;
            m_isViewDirty = true;

            const float height = gridTop + gridBottom + float(rows) * Slots::STEP - 6.0f;
            m_panelRect.SetSize(FVector2(m_panelRect.GetSizeDelta().x, height));
            m_panelRect.SetAnchoredPosition(FVector2(0.0f, bottom + height * 0.5f));
        }

        for (uint i = m_cells.GetCount(); i < rows * columns; ++i) {
            const FVector2 position(Slots::STEP * (float(i % columns) + 0.5f) - 3.0f, 3.0f - Slots::STEP * (float(i / columns) + 0.5f));
            if (!m_cells.Add(m_grid, "Cell " + i, position))
                return;
        }
    }

    /// ------------------------------------------ отображение ------------------------------------------

    private void ShowCells()
    {
        for (uint i = 0; i < m_cells.GetCount(); ++i) {
            SlotView@ cell = m_cells.Get(i);
            const uint index = m_firstRow * columns + i;
            const bool isUsed = i < m_rows * columns && index < m_visible.size();
            cell.SetShown(isUsed);
            if (!isUsed)
                continue;

            CraftEntry@ entry = m_catalog.Get(m_visible[index]);
            const uint count = Recipes::Get(entry.recipes[entry.GetBestVariant()]).count;
            cell.Show(entry.item, Slots::DescribeCount(count), 1.0f, int(m_visible[index]) == m_selected);
            cell.SetOpacity(entry.IsAvailable() ? 1.0f : unavailableOpacity);
        }
    }

    private void ShowDetails()
    {
        CraftEntry@ entry = m_selected < 0 ? null : m_catalog.Get(uint(m_selected));
        if (m_details.IsEnabled() != (entry !is null))
            m_details.SetEnabled(entry !is null);
        if (entry is null)
            return;

        Recipe@ recipe = Recipes::Get(entry.recipes[m_variant]);
        const uint crafts = entry.crafts[m_variant];

        ItemDefinition@ definition = Items::Get(entry.item);
        const bool hasIcon = !definition.icon.empty() && m_detailsIcon.SetTexturePath(Path(definition.icon));
        m_detailsIcon.GetGameObject().SetEnabled(hasIcon);
        Menu::SetText(m_details, "Name", Localization::Get(Items::GetNameId(entry.item)));

        Vector<String> properties = Items::DescribeProperties(entry.item,
            PlayerItems::local is null ? recipe.GetQuality() : PlayerItems::local.GetCraftQuality(recipe));
        if (properties.size() > maxProperties)
            properties.resize(maxProperties);
        Menu::SetText(m_details, "Info", String::Join(properties, "\n"));

        uint row = 0;
        for (uint i = 0; i < recipe.ingredients.size(); ++i) {
            const RecipeIngredient@ ingredient = recipe.ingredients[i];
            const uint stored = m_catalog.GetItemCount(ingredient.index);
            ShowIngredient(row++, ingredient.item, Localization::Get(Items::GetNameId(ingredient.item)), "" + stored + " / " + ingredient.count,
                stored >= ingredient.count, m_catalog.Find(ingredient.item));
        }
        if (!recipe.tool.empty()) {
            const bool hasTool = m_catalog.HasTool(recipe.tool);
            const int source = m_catalog.FindTool(recipe.tool);
            ShowIngredient(row++, source < 0 ? "" : m_catalog.Get(uint(source)).item,
                Localization::Get("item_info.tool", "tool", Items::GetToolNameLink(recipe.tool)),
                Localization::Get(hasTool ? "craft.has_tool" : "craft.no_tool"), hasTool, source);
        }
        for (; row < m_ingredients.size(); ++row) {
            if (m_ingredients[row].object.IsEnabled())
                m_ingredients[row].object.SetEnabled(false);
        }

        const bool hasVariants = entry.recipes.size() > 1;
        Menu::SetEnabled(m_details, "Previous", hasVariants);
        Menu::SetEnabled(m_details, "Next", hasVariants);
        Menu::SetText(m_details, "Variant", !hasVariants ? ""
            : Localization::Get("craft.variant", "index", "" + (m_variant + 1), "total", "" + entry.recipes.size()));

        Menu::SetText(m_craftButton.GetGameObject(), "Label", Localization::Get("craft.make", "count", "" + recipe.count));
        Menu::SetText(m_craftAllButton.GetGameObject(), "Label", Localization::Get("craft.make_all", "count", "" + crafts * recipe.count));
        Menu::SetInteractable(m_details, "Craft", crafts > 0);
        Menu::SetInteractable(m_details, "CraftAll", crafts > 1);
    }

    private void ShowIngredient(uint index, const String&in item, const String&in name, const String&in count, bool isEnough, int entry)
    {
        CraftIngredientRow@ row = GetIngredientRow(index);
        if (row is null)
            return;

        row.entry = entry;
        if (!row.object.IsEnabled())
            row.object.SetEnabled(true);
        if (!(row.shownItem == item)) {
            row.shownItem = item;
            ItemDefinition@ definition = Items::Get(item);
            const bool hasIcon = definition !is null && !definition.icon.empty() && row.icon.SetTexturePath(Path(definition.icon));
            row.icon.GetGameObject().SetEnabled(hasIcon);
        }

        HudRows::SetText(row.object, "Name", name);
        HudRows::SetText(row.object, "Count", (isEnough ? "<color=#9BD86A>" : "<color=#F0826E>") + count + "</color>");
    }

    /// Строки создаются по мере надобности; null - префаб не загрузился
    private CraftIngredientRow@ GetIngredientRow(uint index)
    {
        while (m_ingredients.size() <= index) {
            const uint created = m_ingredients.size();
            CraftIngredientRow@ row = CraftIngredientRow();
            @row.object = HudRows::Get(m_details.GetOrCreateChild("Ingredients"), ingredientPrefab, "Row " + created,
                FVector2(0.0f, -ingredientStep * float(created)));
            if (row.object is null || !row.object.GetComponent(@row.button) || !row.object.GetOrCreateChild("Icon").GetComponent(@row.icon))
                return null;

            row.icon.GetGameObject().SetEnabled(false);
            m_ingredients.pushBack(row);
        }
        return m_ingredients[index];
    }

    /// ------------------------------------------ разметка ------------------------------------------

    private bool EnsureLayout()
    {
        if (m_panel is null && !FindLayout())
            return false;
        if (m_shownTexts == Knowledge::GetTextRevision() && m_isCatalogBuilt)
            return true;

        const CraftEntry@ selected = m_selected < 0 ? null : m_catalog.Get(uint(m_selected));
        const String item = selected is null ? "" : selected.item;

        m_shownTexts = Knowledge::GetTextRevision();
        m_isCatalogBuilt = true;
        m_catalog.Build();
        m_selected = item.empty() ? -1 : m_catalog.Find(item);
        m_variant = 0;
        @m_shownInventory = null;
        m_isFilterDirty = true;
        m_tipEntry = -1;
        BuildCategories();
        return true;
    }

    private bool FindLayout()
    {
        GameObject@ panel = gameObject.GetOrCreateChild("Panel");
        if (panel is null)
            return false;

        @m_root = cast<TransformRect>(gameObject.GetTransform());
        @m_panelRect = cast<TransformRect>(panel.GetTransform());
        @m_grid = panel.GetOrCreateChild("Grid");
        @m_details = panel.GetOrCreateChild("Details");
        panel.GetOrCreateChild("Search").GetComponent(@m_search);
        panel.GetOrCreateChild("ScrollBar").GetComponent(@m_scrollBar);
        m_details.GetOrCreateChild("Icon").GetComponent(@m_detailsIcon);
        @m_onlyAvailableButton = Menu::FindButton(panel, "OnlyAvailable");
        @m_craftButton = Menu::FindButton(m_details, "Craft");
        @m_craftAllButton = Menu::FindButton(m_details, "CraftAll");
        @m_previousButton = Menu::FindButton(m_details, "Previous");
        @m_nextButton = Menu::FindButton(m_details, "Next");
        if (m_root is null || m_panelRect is null || m_search is null || m_scrollBar is null || m_detailsIcon is null || m_onlyAvailableButton is null
            || m_craftButton is null || m_craftAllButton is null || m_previousButton is null || m_nextButton is null)
            return false;

        m_cells.Clear();
        m_ingredients.clear();
        m_rows = 0;
        m_isShown = -1;
        m_isCatalogBuilt = false;
        m_catalog = CraftCatalog();
        @m_panel = panel;
        return true;
    }

    /// Разделы без рецептов не показываются
    private void BuildCategories()
    {
        for (uint i = 0; i < m_categories.size(); ++i) {
            /// перезагрузка скриптов обнуляет хендлы на кнопки
            if (m_categories[i].button !is null)
                m_categories[i].button.GetGameObject().SetEnabled(false);
        }

        m_categories.clear();
        AddCategory(-1, "all", m_catalog.GetCount());
        for (uint i = 0; i < Items::categories.size(); ++i) {
            if (m_catalog.GetCategoryCount(i) > 0)
                AddCategory(int(i), Items::categories[i], m_catalog.GetCategoryCount(i));
        }
    }

    private void AddCategory(int category, const String&in id, uint count)
    {
        const FVector2 position(0.0f, -categoryStep * float(m_categories.size()));
        GameObject@ object = HudRows::Get(m_panel.GetOrCreateChild("Categories"), categoryPrefab, "Category " + id, position);

        CraftCategoryButton@ button = CraftCategoryButton();
        if (object is null || !object.GetComponent(@button.button))
            return;

        /// раздел, в котором появился первый рецепт, сдвигает следующие за ним
        cast<TransformRect>(object.GetTransform()).SetAnchoredPosition(position);
        object.SetEnabled(true);
        button.category = category;
        HudRows::SetTextId(object, "Label", "category." + id);
        HudRows::SetText(object, "Count", "" + count);
        m_categories.pushBack(button);
    }

    /// ------------------------------------------ консоль ------------------------------------------

    bool OnConsoleCommand(const String&in command, const String&in arguments, String&out output)
    {
        if (!(command == "craft_menu"))
            return false;
        if (m_isShown != 1) {
            output = "the crafting window is closed";
            return true;
        }

        const String item = arguments.Trim();
        if (!item.empty()) {
            const int index = m_catalog.Find(item);
            if (index < 0) {
                output = "no recipe of '" + item + "'";
                return true;
            }
            Reveal(index);
        }

        const CraftEntry@ entry = m_selected < 0 ? null : m_catalog.Get(uint(m_selected));
        output = entry is null ? "selected nothing" : "selected " + entry.item + ", crafts " + entry.crafts[m_variant];
        output += "; row " + m_firstRow + " of " + GetMaxFirstRow() + "; visible " + m_visible.size() + ":";
        for (uint i = 0; i < m_visible.size(); ++i)
            output += " " + m_catalog.Get(m_visible[i]).item;
        return true;
    }
}

/// Строки списков, которые создаются из префаба детьми панели (изготовление, детали построек), и ячейки предметов
namespace HudRows
{
    /// Строка, созданная прежним экземпляром скрипта, находится по имени; иначе создается из prefab
    GameObject@ Get(GameObject@ panel, const String&in prefab, const String&in name, const FVector2&in position)
    {
        GameObject@ object = panel.GetOrCreateChild(name);
        UIButton@ button;
        if (object !is null && object.GetComponent(@button))
            return object;

        /// GetOrCreateChild создал пустой объект
        if (object !is null)
            object.Destroy();

        @object = cast<GameObject>(panel.GetScene().InstanceFromFile(Path(prefab)));
        if (object is null)
            return null;

        object.SetName(name);
        object.SetLayer("UI");
        if (!object.MoveToTree(panel)) {
            object.Destroy();
            return null;
        }

        TransformRect@ rect = cast<TransformRect>(object.GetTransform());
        if (rect !is null) {
            rect.SetAnchoredPosition(position);
            rect.localPriority = 1;
        }

        return object;
    }

    bool IsHovered(const UIButton@ button)
    {
        const UIControlState state = button.GetState();
        return state == UIControlState::Hovered || state == UIControlState::Pressed;
    }

    void SetText(GameObject@ row, const String&in name, const String&in text)
    {
        GameObject@ child = row.GetOrCreateChild(name);
        TextMesh@ mesh;
        if (child !is null && child.GetComponent(@mesh))
            mesh.text = text;
    }

    /// Сообщение локализации: текст сам меняется вместе с языком
    void SetTextId(GameObject@ row, const String&in name, const String&in id)
    {
        GameObject@ child = row.GetOrCreateChild(name);
        TextMesh@ mesh;
        if (child !is null && child.GetComponent(@mesh))
            mesh.SetTextId(id);
    }
}
