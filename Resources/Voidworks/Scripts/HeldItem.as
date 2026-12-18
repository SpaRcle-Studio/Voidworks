/// Предмет в руке: вид выбранного в панели предмета (Items.json: holdable) с его эффектом - дочерний объект anchor
/// в его начале координат. У своего игрока предмет берется из PlayerInventory того же объекта, item, form и content реплицируются
/// остальным; у чужого (RemotePlayer.prefab, без PlayerInventory) они приходят по сети.

class HeldItem : ScriptBehaviour
{
    [replicated]
    String item;
    /// предмет горит (факел не под водой): с эффектом огня
    [replicated]
    bool isLit = true;
    /// форма сделанной руками вещи, пусто - вид из префаба, и содержимое посуды, пусто - нет (ItemVisuals.as)
    [replicated]
    String form;
    [replicated]
    String content;

    /// объект "рука" без масштаба: вид предмета не масштабируется; пусто - дочерний объект Hand
    EntityRef<GameObject> anchor;

    private PlayerInventory@ m_inventory;
    private GameObject@ m_visual;
    private String m_visualItem;
    private String m_visualForm;
    private String m_visualContent;
    private bool m_isVisualLit = false;
    /// PlayerInventory::GetRevision, при которой взяты form и content: копия строки аллоцирует
    private uint m_dataRevision = 0;

    void Awake()
    {
        gameObject.GetComponent(@m_inventory);
    }

    /// Мировое положение руки: по нему PlayerInventory проверяет, не под водой ли предмет
    FVector3 GetHandPosition()
    {
        return GetAnchor().GetTransform().GetGlobalTranslation();
    }

    void Update(float dt)
    {
        if (m_inventory !is null) {
            ItemDefinition@ held = m_inventory.GetHeldDefinition();
            const bool isChanged = held is null ? !item.empty() : !(item == held.id);
            if (isChanged)
                item = held is null ? "" : held.id;
            if (isChanged || m_dataRevision != m_inventory.GetRevision()) {
                m_dataRevision = m_inventory.GetRevision();
                form = m_inventory.GetHeldForm();
                content = m_inventory.GetHeldContent();
            }
            isLit = m_inventory.IsHeldLit();
        }

        /// после перезагрузки скриптов хендл вида потерян: прежний вид находится по имени и создается заново
        if (m_visual is null && !m_visualItem.empty()) {
            DestroyStaleVisual();
            m_visualItem = "";
        }

        if (item == m_visualItem && isLit == m_isVisualLit && form == m_visualForm && content == m_visualContent)
            return;

        DestroyVisual();
        m_visualItem = item;
        m_visualForm = form;
        m_visualContent = content;
        m_isVisualLit = isLit;
        if (item.empty())
            return;

        GameObject@ parent = GetAnchor();
        @m_visual = Items::Instantiate(gameObject.GetScene(), item, parent, true, isLit);
        if (m_visual is null)
            return;

        m_visual.SetName(GetVisualName());
        ItemVisuals::Apply(m_visual, item, form, content);

        Transform@ visualTransform = m_visual.GetTransform();
        visualTransform.SetTranslation(FVector3::Zero());
        visualTransform.SetQuaternion(Quaternion::Identity());

        const ItemDefinition@ definition = m_inventory is null ? null : Items::Get(item);
        if (definition !is null) {
            visualTransform.SetTranslation(definition.holdPosition);
            visualTransform.SetQuaternion(definition.holdRotation);
        }
    }

    private GameObject@ GetAnchor()
    {
        GameObject@ object = anchor.get();
        return object !is null ? object : gameObject.GetOrCreateChild("Hand");
    }

    private String GetVisualName() const
    {
        return "Held Item";
    }

    private void DestroyVisual()
    {
        if (m_visual !is null)
            m_visual.Destroy();

        @m_visual = null;
        m_visualItem = "";
    }

    private void DestroyStaleVisual()
    {
        GameObject@ stale = GetAnchor().GetOrCreateChild(GetVisualName());
        if (stale !is null)
            stale.Destroy();
    }
}
