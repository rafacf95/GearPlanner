-- ============================================================
--  GearSlotButton.lua
--  Botão de um espaço do planejador: ícone do item planejado (ou o do
--  espaço vazio), borda na cor da qualidade, item level, marca de "já
--  tenho" e destaque quando selecionado.
--  Ações (delegadas a quem cria, via `actions`):
--    clique esquerdo    -> actions.click(button)  (põe o item do cursor ou seleciona)
--    soltar um item     -> actions.drop(button)
--    clique direito     -> menu: limpar / usar o item equipado
--  Tooltip: o item (SetHyperlink) e onde o jogador o tem.
--  CreateEnchant: o espaço pequeno do encantamento (clique escolhe,
--  direito remove; tooltip com o efeito).
-- ============================================================

local _, ns = ...
local L = ns.L

local SlotButton = {}
ns.GearSlotButton = SlotButton

local SIZE = 38
local EMPTY_ICON = "Interface\\PaperDoll\\UI-Backpack-EmptySlot"
local CHECK_ICON = "Interface\\RaidFrame\\ReadyCheck-Ready"

SlotButton.SIZE = SIZE

local WHERE_TEXT = {
    equipped = L["Equipped"],
    bags = L["In your bags"],
    bank = L["In your bank"],
}

--- Nota do jogador na tooltip (a origem do item fica só na coluna da direita do planejador).
function SlotButton.AddNote(tooltip, note)
    if type(note) == "string" and note ~= "" then
        tooltip:AddLine(string.format(L["Note: %s"], note), 0.6, 0.85, 1, true)
    end
end

local function ShowTooltip(button)
    if not GameTooltip then return end
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    local info = button.info
    if info and (info.link or info.id) then
        if info.link then
            GameTooltip:SetHyperlink(info.link)
        elseif type(GameTooltip.SetItemByID) == "function" then
            GameTooltip:SetItemByID(info.id)
        end
        GameTooltip:AddLine(" ")
        local where = WHERE_TEXT[button.where]
        if where then
            GameTooltip:AddLine(where, 0.2, 1, 0.2)
        else
            GameTooltip:AddLine(L["You do not have this item"], 1, 0.3, 0.3)
            if not ns.GearOwnership:BankKnown() then
                GameTooltip:AddLine(L["Open your bank once to include it."], 0.6, 0.6, 0.6)
            end
        end
        SlotButton.AddNote(GameTooltip, button.note)
        GameTooltip:AddLine(L["Select the slot to see where to get it."], 0.6, 0.6, 0.6)
        GameTooltip:AddLine(L["Right-click for options."], 0.6, 0.6, 0.6)
    else
        GameTooltip:AddLine(button.slot.label, 1, 1, 1)
        GameTooltip:AddLine(L["Drag an item here, or select this slot and Shift+click an item link."], 0.8, 0.8, 0.8, true)
    end
    GameTooltip:Show()
end

local function OpenMenu(button, actions)
    local menu = rawget(_G, "MenuUtil")
    local equipped = ns.SafeCall(GetInventoryItemID, "player", button.slot.id)
    if type(menu) == "table" and type(menu.CreateContextMenu) == "function" then
        pcall(menu.CreateContextMenu, button, function(_, root)
            root:CreateTitle(button.slot.label)
            if button.info then
                root:CreateButton(L["Edit note"], function() actions.note(button) end)
                root:CreateButton(L["Clear slot"], function() actions.clear(button) end)
            end
            if equipped then root:CreateButton(L["Use the equipped item"], function() actions.useEquipped(button) end) end
        end)
    elseif button.info then
        actions.clear(button) -- sem menu no cliente: clique direito limpa
    end
end

--- Cria o botão do espaço `slot` (de GearSlots) em `parent`.
function SlotButton:Create(parent, slot, actions)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(SIZE, SIZE)
    button.slot = slot
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    pcall(button.RegisterForDrag, button, "LeftButton")

    button.border = button:CreateTexture(nil, "BACKGROUND")
    button.border:SetPoint("TOPLEFT", -2, 2)
    button.border:SetPoint("BOTTOMRIGHT", 2, -2)

    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetAllPoints()

    button.ilvl = button:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    button.ilvl:SetPoint("BOTTOMRIGHT", -2, 2)

    button.check = button:CreateTexture(nil, "OVERLAY")
    button.check:SetSize(14, 14)
    button.check:SetPoint("TOPRIGHT", 2, 2)
    button.check:SetTexture(CHECK_ICON)

    button.selected = button:CreateTexture(nil, "OVERLAY")
    button.selected:SetPoint("TOPLEFT", -3, 3)
    button.selected:SetPoint("BOTTOMRIGHT", 3, -3)
    button.selected:SetColorTexture(1, 0.82, 0, 0.35)
    button.selected:Hide()

    local highlight = button:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetColorTexture(1, 1, 1, 0.2)

    button:SetScript("OnClick", function(self, mouse)
        if mouse == "RightButton" then OpenMenu(self, actions) else actions.click(self) end
    end)
    button:SetScript("OnReceiveDrag", function(self) actions.drop(self) end)
    button:SetScript("OnEnter", ShowTooltip)
    button:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

    function button:SetSelected(flag)
        self.isSelected = flag and true or false
        if flag then self.selected:Show() else self.selected:Hide() end
    end

    --- info = GearItems:Info(...) ou nil; where = GearOwnership:Where(...); note = nota do jogador.
    function button:SetItem(info, where, note)
        self.info, self.where, self.note = info, where, note
        if info then
            self.icon:SetTexture(info.icon or EMPTY_ICON)
            self.icon:SetDesaturated(false)
            self.border:SetColorTexture(ns.ItemLevel:QualityColor(info.quality or 1))
            self.ilvl:SetText(info.ilvl and tostring(info.ilvl) or "")
            if where then self.check:Show() else self.check:Hide() end
        else
            self.icon:SetTexture(ns.GearSlots:EmptyIcon(slot.id) or EMPTY_ICON)
            self.border:SetColorTexture(0.25, 0.25, 0.25)
            self.ilvl:SetText("")
            self.check:Hide()
        end
    end

    button:SetItem(nil)
    return button
end

-- ----------------------------------------------------------------
-- Espaço pequeno de encantamento (ao lado do espaço do item)
-- ----------------------------------------------------------------

local ENCHANT_SIZE = 22
SlotButton.ENCHANT_SIZE = ENCHANT_SIZE

local function ShowEnchantTooltip(button)
    if not GameTooltip then return end
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:AddLine(string.format(L["%s enchant"], button.slot.label), 1, 1, 1)
    if not button.hasItem then
        GameTooltip:AddLine(L["Put an item in this slot first."], 0.8, 0.8, 0.8, true)
    elseif button.effect then
        GameTooltip:AddLine(button.effect, 0.2, 1, 0.2, true)
        if button.label then GameTooltip:AddLine(button.label, 0.8, 0.8, 0.8, true) end
        GameTooltip:AddLine(L["Click to choose another enchant. Right-click to remove it."], 0.6, 0.6, 0.6, true)
    else
        GameTooltip:AddLine(L["Click to choose an enchant."], 0.6, 0.6, 0.6, true)
    end
    GameTooltip:Show()
end

--- Botão do encantamento do espaço `slot`. actions.enchant(button) / actions.clearEnchant(button).
function SlotButton:CreateEnchant(parent, slot, actions)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(ENCHANT_SIZE, ENCHANT_SIZE)
    button.slot = slot
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button.border = button:CreateTexture(nil, "BACKGROUND")
    button.border:SetPoint("TOPLEFT", -1, 1)
    button.border:SetPoint("BOTTOMRIGHT", 1, -1)
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetAllPoints()
    button.selected = button:CreateTexture(nil, "OVERLAY")
    button.selected:SetPoint("TOPLEFT", -2, 2)
    button.selected:SetPoint("BOTTOMRIGHT", 2, -2)
    button.selected:SetColorTexture(1, 0.82, 0, 0.35)
    button.selected:Hide()
    local highlight = button:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetColorTexture(1, 1, 1, 0.2)
    button:SetScript("OnClick", function(self, mouse)
        if mouse == "RightButton" then actions.clearEnchant(self) else actions.enchant(self) end
    end)
    button:SetScript("OnEnter", ShowEnchantTooltip)
    button:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

    function button:SetSelected(flag)
        self.isSelected = flag and true or false
        if flag then self.selected:Show() else self.selected:Hide() end
    end

    --- hasItem = há item no espaço; icon/effect/label = encantamento escolhido (nil = nenhum).
    function button:SetEnchant(hasItem, icon, effect, label)
        self.hasItem, self.effect, self.label = hasItem and true or false, effect, label
        if effect then
            self.icon:SetTexture(icon or ns.GearEnchants.DEFAULT_ICON)
            self.icon:SetDesaturated(false)
            self.icon:SetAlpha(1)
            self.border:SetColorTexture(0.1, 0.8, 0.1)
        else
            self.icon:SetTexture(ns.GearEnchants.DEFAULT_ICON)
            self.icon:SetDesaturated(true)
            self.icon:SetAlpha(hasItem and 0.6 or 0.25)
            self.border:SetColorTexture(0.25, 0.25, 0.25)
        end
    end

    button:SetEnchant(false)
    return button
end
