/// Предмет в руке: вид выбранного в панели предмета (Items.json: holdable) с его эффектом - дочерний объект anchor
/// в его начале координат. У своего игрока предмет берется из PlayerInventory того же объекта, item реплицируется
/// остальным; у чужого (RemotePlayer.prefab, без PlayerInventory) item приходит по сети.

class HeldItem : ScriptBehaviour
{
    [replicated]
    String item;

    /// объект "рука" без масштаба: вид предмета не масштабируется; пусто - дочерний объект Hand
    EntityRef<GameObject> anchor;

    private PlayerInventory@ m_inventory;
    private GameObject@ m_visual;
    private String m_visualItem;

    void Awake()
    {
        gameObject.GetComponent(@m_inventory);
    }

    void Update(float dt)
    {
        if (m_inventory !is null)
            item = m_inventory.GetHeldItem();

        /// после перезагрузки скриптов хендл вида потерян: прежний вид находится по имени и создается заново
        if (m_visual is null && !m_visualItem.empty()) {
            DestroyStaleVisual();
            m_visualItem = "";
        }

        if (item == m_visualItem)
            return;

        DestroyVisual();
        m_visualItem = item;
        if (item.empty())
            return;

        GameObject@ parent = GetAnchor();
        @m_visual = Items::Instantiate(gameObject.GetScene(), item, parent, true, true);
        if (m_visual is null)
            return;

        m_visual.SetName(GetVisualName());

        Transform@ visualTransform = m_visual.GetTransform();
        visualTransform.SetTranslation(FVector3::Zero());
        visualTransform.SetQuaternion(Quaternion::Identity());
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
