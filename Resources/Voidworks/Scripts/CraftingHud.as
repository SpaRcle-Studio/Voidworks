/// Изготовление в открытом рюкзаке (PlayerInventory::IsOpen): панель Panel над рюкзаком, строки - экземпляры
/// rowPrefab по одной на рецепт (Recipes.as), создаются при первом показе детьми Panel. В строке - название
/// результата и ингредиенты; рецепт без нужных предметов приглушен. ЛКМ по строке - запрос изготовления серверу.

class CraftingHudRow
{
    String recipe;
    UIButton@ button;
    Sprite@ background;
    bool isAvailable = true;
    /// -1 - еще не выставлялось
    int shownAvailable = -1;
}

class CraftingHud : ScriptBehaviour
{
    String rowPrefab = "Voidworks/Prefabs/UI/CraftRow.prefab";
    float firstRowY = 77.0f;
    float rowStep = 42.0f;
    float unavailableOpacity = 0.4f;

    private GameObject@ m_panel;
    private Vector<CraftingHudRow@> m_rows;
    /// -1 - еще не выставлялось
    private int m_isShown = -1;
    /// Localization::GetRevision, с которой собраны строки
    private uint m_shownTexts = 0;

    void Awake()
    {
        /// хендлы на нативные объекты после перезагрузки скриптов null - строки находятся заново по именам
        @m_panel = null;
        m_rows.clear();
    }

    void Update(float dt)
    {
        PlayerInventory@ inventory = PlayerItems::local;
        const bool isShown = inventory !is null && Session::IsInGame() && inventory.IsOpen() && !Blocks::IsOpen();

        if (!EnsureRows())
            return;

        const int state = isShown ? 1 : 0;
        if (state != m_isShown) {
            m_isShown = state;
            m_panel.SetEnabled(isShown);
        }

        if (!isShown)
            return;

        for (uint i = 0; i < m_rows.size(); ++i)
            ShowAvailability(m_rows[i], inventory.CanCraft(Recipes::Find(m_rows[i].recipe)));

        if (!Input::Instance().GetMouseDown(MouseCode::MouseLeft))
            return;

        for (uint i = 0; i < m_rows.size(); ++i) {
            const UIControlState buttonState = m_rows[i].button.GetState();
            if (buttonState != UIControlState::Hovered && buttonState != UIControlState::Pressed)
                continue;

            if (m_rows[i].isAvailable)
                inventory.RequestCraft(m_rows[i].recipe);
            return;
        }
    }

    private void ShowAvailability(CraftingHudRow@ row, bool isAvailable)
    {
        row.isAvailable = isAvailable;

        const int state = isAvailable ? 1 : 0;
        if (state == row.shownAvailable || row.background is null)
            return;

        row.shownAvailable = state;
        row.background.SetSubtreeOpacity(isAvailable ? 1.0f : unavailableOpacity);
    }

    /// ------------------------------------------ строки ------------------------------------------

    private bool EnsureRows()
    {
        if (m_panel !is null && m_rows.size() == Recipes::GetCount() && m_shownTexts == Localization::GetRevision())
            return true;

        m_shownTexts = Localization::GetRevision();
        @m_panel = gameObject.GetOrCreateChild("Panel");
        if (m_panel is null)
            return false;

        m_rows.clear();
        for (uint i = 0; i < Recipes::GetCount(); ++i) {
            Recipe@ recipe = Recipes::Get(i);
            GameObject@ object = HudRows::Get(m_panel, rowPrefab, "Recipe " + recipe.id, FVector2(0.0f, firstRowY - rowStep * float(i)));
            if (object is null) {
                m_rows.clear();
                return false;
            }

            CraftingHudRow@ row = CraftingHudRow();
            row.recipe = recipe.id;
            object.GetComponent(@row.button);
            object.GetComponent(@row.background);
            if (row.button is null) {
                m_rows.clear();
                return false;
            }

            HudRows::SetText(object, "Name", Localization::Get("hud.stack", "item", Items::GetNameLink(recipe.result), "count", "" + recipe.count));
            HudRows::SetText(object, "Cost", recipe.DescribeIngredients());
            m_rows.pushBack(row);
        }

        m_isShown = -1;
        return true;
    }

}

/// Строки списков, которые создаются из префаба детьми панели (изготовление, детали построек)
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
