-- ============================================================
--  GearSearchPopup.lua
--  Janela pequena com os resultados da pesquisa pelo nome (GearSearch),
--  ao lado do planejador, na altura da caixa de ID/link. Cada linha:
--  ícone, nome na cor da qualidade e o nível do item (ou, para os
--  encantamentos: result.color, result.right e result.tooltip próprios). ROWS linhas por vez;
--  a roda do mouse e as setas rolam. Clique (ou Enter na caixa) escolhe;
--  passar o mouse mostra a tooltip do item.
--  A qualidade só existe com o item no cache: para as linhas visíveis sem
--  ela, pede os dados ao servidor e redesenha em GET_ITEM_INFO_RECEIVED.
-- ============================================================

local _, ns = ...
local L = ns.L

local Popup = {}
ns.GearSearchPopup = Popup

local ROWS, ROW_HEIGHT, WIDTH, PAD, ICON = 10, 20, 280, 6, 16

local frame, rows, footer
local results, offset, cursor, onPick = {}, 0, 1, nil

local function Quality(id)
    local item = rawget(_G, "C_Item")
    if type(item) ~= "table" or type(item.GetItemQualityByID) ~= "function" then return nil end
    return ns.SafeCall(item.GetItemQualityByID, id)
end

local function Redraw()
    if not frame then return end
    for i, row in ipairs(rows) do
        local index = offset + i
        local result = results[index]
        row.index = index
        if result then
            row.icon:SetTexture(result.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
            row.name:SetText(result.name or ("#" .. result.id))
            -- Cor própria (encantamentos) ou a da qualidade do item (pedida ao servidor se faltar)
            local quality = not result.color and Quality(result.id)
            if result.color then
                row.name:SetTextColor(result.color[1], result.color[2], result.color[3])
            elseif quality then
                row.name:SetTextColor(ns.ItemLevel:QualityColor(quality))
            else
                row.name:SetTextColor(1, 1, 1)
                ns.GearItems:Request(result.id)
            end
            row.level:SetText(result.right or (result.level and tostring(result.level)) or "")
            if index == cursor then row.selected:Show() else row.selected:Hide() end
            row:Show()
        else
            row:Hide()
        end
    end
    local shown = math.min(#results, ROWS)
    if #results == 0 then
        footer:SetText(L["No items found."])
    elseif Popup.more then
        footer:SetText(string.format(L["First %d results. Type more to narrow it down."], #results))
    else
        footer:SetText(string.format(L["%d result(s)"], #results))
    end
    footer:ClearAllPoints()
    footer:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -(PAD + shown * ROW_HEIGHT + 4))
    frame:SetHeight(PAD * 2 + shown * ROW_HEIGHT + 18)
end

local function Scroll(delta)
    local maxOffset = math.max(0, #results - ROWS)
    offset = math.min(maxOffset, math.max(0, offset - delta))
    Redraw()
end

local function OnRowEnter(row)
    local result = results[row.index]
    if not (result and GameTooltip) then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    if result.tooltip then
        pcall(result.tooltip, GameTooltip)
    elseif type(GameTooltip.SetItemByID) == "function" then
        pcall(GameTooltip.SetItemByID, GameTooltip, result.id)
    else
        pcall(GameTooltip.SetHyperlink, GameTooltip, "item:" .. result.id)
    end
    GameTooltip:Show()
end

local function Build()
    frame = ns.Widgets.NewFrame(UIParent, "GearPlannerSearchPopup")
    frame:SetFrameStrata("DIALOG")
    frame:SetWidth(WIDTH)
    frame:SetClampedToScreen(true)
    ns.Widgets.Backdrop(frame, { 0.05, 0.05, 0.05, 0.95 }, { 0.6, 0.6, 0.6, 0.9 })
    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", function(_, delta) Scroll(delta) end)
    rows = {}
    for i = 1, ROWS do
        local row = CreateFrame("Button", nil, frame)
        row:SetHeight(ROW_HEIGHT)
        row:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -(PAD + (i - 1) * ROW_HEIGHT))
        row:SetPoint("RIGHT", frame, "RIGHT", -PAD, 0)
        row.selected = row:CreateTexture(nil, "BACKGROUND")
        row.selected:SetAllPoints()
        row.selected:SetColorTexture(1, 0.82, 0, 0.18)
        local highlight = row:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints()
        highlight:SetColorTexture(1, 1, 1, 0.1)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(ICON, ICON)
        row.icon:SetPoint("LEFT", 2, 0)
        row.level = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        row.level:SetPoint("RIGHT", -4, 0)
        row.level:SetJustifyH("RIGHT")
        row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.name:SetPoint("RIGHT", row.level, "LEFT", -6, 0)
        row.name:SetJustifyH("LEFT")
        row.name:SetWordWrap(false)
        row:SetScript("OnClick", function(self) Popup:Pick(self.index) end)
        row:SetScript("OnEnter", OnRowEnter)
        row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
        rows[i] = row
    end
    footer = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    footer:SetJustifyH("LEFT")
    frame:SetScript("OnEvent", function(_, _, id)
        -- Chegaram os dados de um item visível: redesenha (cor da qualidade)
        for _, row in ipairs(rows) do
            local result = results[row.index]
            if row:IsShown() and result and result.id == id then Redraw() return end
        end
    end)
    pcall(frame.RegisterEvent, frame, "GET_ITEM_INFO_RECEIVED")
    frame:Hide()
end

--- Mostra `list` (de GearSearch:Find) com o canto de cima à esquerda em `anchor` (ponto, frame, ponto, x, y).
--- pick(id) é chamado ao escolher um resultado.
function Popup:Show(list, more, anchor, pick)
    if not frame then Build() end
    results, self.more, offset, cursor, onPick = list or {}, more == true, 0, 1, pick
    frame:ClearAllPoints()
    frame:SetPoint(anchor[1], anchor[2], anchor[3], anchor[4] or 0, anchor[5] or 0)
    Redraw()
    frame:Show()
end

function Popup:Hide() if frame then frame:Hide() end end
function Popup:IsShown() return frame ~= nil and frame:IsShown() end

--- Setas: move a escolha (rola quando ela sai da parte visível).
function Popup:Move(step)
    if not self:IsShown() or #results == 0 then return end
    cursor = math.min(#results, math.max(1, cursor + step))
    if cursor <= offset then offset = cursor - 1 end
    if cursor > offset + ROWS then offset = cursor - ROWS end
    Redraw()
end

--- Escolhe o resultado `index` (padrão: o marcado). Devolve true se havia um.
function Popup:Pick(index)
    local result = results[index or cursor]
    if not result then return false end
    self:Hide()
    if onPick then onPick(result.id) end
    return true
end

--- Partes (para os testes).
function Popup:Parts() return { frame = frame, rows = rows, footer = footer, offset = offset, cursor = cursor } end
