/// Иконка предмета в интерфейсе, собранная из слоёв: картинка предмета (Items.json: icon), содержимое посуды и передняя часть
/// посуды поверх него, значки содержимого (Contents.json: badges), значки состояний (ItemStates.as). Картинок нужно
/// столько, сколько предметов, содержимых и состояний, а не сколько их сочетаний.
/// Нижний слой - Sprite самого объекта, остальные создаются детьми его объекта Layers. Приоритет отрисовки слоёв растёт от
/// приоритета иконки: тексты поверх неё должны быть выше MAX_LAYERS.

class ItemIcon
{
    private GameObject@ m_object;
    private Sprite@ m_base;
    private GameObject@ m_layersRoot;
    private Vector<Sprite@> m_layers;
    private Vector<String> m_layerTextures;
    /// нативный объект: временный создавался бы в куче на каждый слой
    private RectAnchors m_anchors;

    private String m_shownItem;
    private String m_shownContent;
    private uint m_shownStates = 0;
    private uint m_layersCount = 0;
    private bool m_isShown = false;

    /// Иконка - дочерний объект Icon с компонентом Sprite. false - такого нет
    bool Initialize(GameObject@ parent)
    {
        @m_object = parent is null ? null : parent.GetOrCreateChild("Icon");
        if (m_object is null || !m_object.GetComponent(@m_base)) {
            @m_object = null;
            return false;
        }

        /// слои прежнего экземпляра скрипта: их хендлы потеряны
        GameObject@ stale = m_object.GetOrCreateChild("Layers");
        if (stale !is null)
            stale.Destroy();
        @m_layersRoot = null;
        m_layers.clear();
        m_layerTextures.clear();

        m_shownItem = "";
        m_shownContent = "";
        m_shownStates = 0;
        m_isShown = false;
        m_object.SetEnabled(false);
        return true;
    }

    bool IsInitialized() const
    {
        return m_object !is null;
    }

    /// false - картинки нет
    bool Show(const String&in item, const ItemData&in data)
    {
        const String content = data.GetText(ItemKeys::CONTENT);
        const uint states = ItemStates::GetMask(data);
        if (m_shownItem == item && m_shownContent == content && m_shownStates == states)
            return m_isShown;

        m_shownItem = item;
        m_shownContent = content;
        m_shownStates = states;

        const ItemDefinition@ definition = Items::Get(item);
        if (!Begin(definition is null ? "" : definition.icon))
            return false;

        const ContentDefinition@ filling = Contents::Of(data);
        if (filling !is null) {
            if (definition.vessel.iconFill.z > 0.0f) {
                AddLayer(filling.icon, definition.vessel.iconFill);
                AddLayer(definition.vessel.iconFront, Icons::FULL);
            }
            AddBadges(filling);
        }
        else if (!content.empty())
            AddLayer(Items::missing.icon, Icons::CORNER);
        for (uint i = 0; i < ItemStates::GetCount(); ++i) {
            if ((states & ItemStates::states[i].bit) != 0)
                AddLayer(ItemStates::states[i].badge, Icons::FULL);
        }
        End();
        return true;
    }

    bool Show(const String&in item)
    {
        return Show(item, Items::NO_DATA);
    }

    /// Содержимое посуды само по себе (запись журнала)
    bool ShowContent(const String&in id)
    {
        if (m_shownItem.empty() && m_shownContent == id)
            return m_isShown;

        m_shownItem = "";
        m_shownContent = id;
        m_shownStates = 0;

        const ContentDefinition@ content = Contents::Get(id);
        if (!Begin(content is null ? "" : content.icon))
            return false;

        AddBadges(content);
        End();
        return true;
    }

    private bool Begin(const String&in texture)
    {
        m_layersCount = 0;
        m_isShown = !texture.empty() && m_base.SetTexturePath(Path(texture));
        if (m_object.IsEnabled() != m_isShown)
            m_object.SetEnabled(m_isShown);
        return m_isShown;
    }

    private void AddBadges(const ContentDefinition@ content)
    {
        for (uint i = 0; i < content.badges.size(); ++i)
            AddLayer(content.badges[i], Icons::FULL);
    }

    /// place - середина слоя и его сторона, доли иконки
    private void AddLayer(const String&in texture, const FVector3&in place)
    {
        Sprite@ layer = texture.empty() ? null : GetLayer(m_layersCount);
        if (layer is null)
            return;

        if (!(m_layerTextures[m_layersCount] == texture)) {
            if (!layer.SetTexturePath(Path(texture)))
                return;
            m_layerTextures[m_layersCount] = texture;
        }
        ++m_layersCount;

        const float extent = place.z * 0.5f;
        m_anchors.min = FVector2(place.x - extent, place.y - extent);
        m_anchors.max = FVector2(place.x + extent, place.y + extent);
        GameObject@ object = layer.GetGameObject();
        cast<TransformRect>(object.GetTransform()).anchors = m_anchors;
        object.SetEnabled(true);
    }

    private void End()
    {
        for (uint i = m_layersCount; i < m_layers.size(); ++i)
            m_layers[i].GetGameObject().SetEnabled(false);
    }

    /// Слои создаются по мере надобности; null - префаб не загрузился или слоёв уже MAX_LAYERS
    private Sprite@ GetLayer(uint index)
    {
        if (index >= Icons::MAX_LAYERS)
            return null;
        if (index < m_layers.size())
            return m_layers[index];

        if (m_layersRoot is null)
            @m_layersRoot = Prefabs::Instance(m_object, Icons::LAYERS_PREFAB, "Layers", "UI");

        Sprite@ sprite;
        GameObject@ object = m_layersRoot is null ? null : Prefabs::Instance(m_layersRoot, Icons::LAYER_PREFAB, "Layer " + index, "UI");
        if (object is null || !object.GetComponent(@sprite))
            return null;

        cast<TransformRect>(object.GetTransform()).localPriority = int(index) + 1;
        m_layers.pushBack(sprite);
        m_layerTextures.pushBack("");
        return sprite;
    }
}

namespace Icons
{
    const String LAYERS_PREFAB = "Voidworks/Prefabs/UI/ItemLayers.prefab";
    const String LAYER_PREFAB = "Voidworks/Prefabs/UI/ItemLayer.prefab";
    /// Wear и Count ячейки (InventorySlot.prefab) и Count взятой стопки (HeldStack.prefab) - выше
    const uint MAX_LAYERS = 8;
    /// слой во всю иконку
    const FVector3 FULL = FVector3(0.5f, 0.5f, 1.0f);
    const FVector3 CORNER = FVector3(0.76f, 0.26f, 0.5f);
}
