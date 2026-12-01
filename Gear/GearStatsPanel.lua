-- ============================================================
--  GearStatsPanel.lua
--  Soma dos atributos do plano e a diferença para o equipado (verde = o
--  plano ganha, vermelho = perde), mais o dano por segundo das armas.
--  Mostrado na coluna da direita do planejador, no lugar dos detalhes do
--  espaço (o botão "Atributos" alterna). Os números vêm de GearStats.
--  Título fixo no topo; as linhas e o rodapé ficam numa área com rolagem
--  (antes o rodapé, preso no fundo, ficava por cima das últimas linhas).
-- ============================================================

local _, ns = ...
local L = ns.L

local Panel = {}
ns.GearStatsPanel = Panel

local ROW_HEIGHT, TITLE_HEIGHT, SCROLLBAR, FOOTER_GAP = 15, 22, 18, 8
local DEFAULT_WIDTH = 200
local panel, title, rows, footer, scroll, content = nil, nil, {}, nil, nil, nil

-- Porcentagens: até uma casa decimal, sem ",0" ("2%", "1.5%")
local function Percent(value)
    local text = string.format("%.1f", value):gsub("%.0$", "")
    return text .. "%"
end

local function Number(value, decimals, percent)
    if percent then return Percent(value) end
    if decimals then return string.format("%." .. decimals .. "f", value) end
    return tostring(math.floor(value + 0.5))
end

local function Delta(value, decimals, percent)
    if percent then decimals = 1 end
    local rounded = decimals and tonumber(string.format("%." .. decimals .. "f", value)) or math.floor(value + 0.5)
    if rounded == 0 then return "" end
    local text = (rounded > 0 and "+" or "") .. Number(rounded, decimals, percent)
    if rounded > 0 then return "|cff40d040(" .. text .. ")|r" end
    return "|cffff5050(" .. text .. ")|r"
end

local function Row(index)
    if rows[index] then return rows[index] end
    local row = {}
    row.label = ns.Skin.Text(content, "", "GameFontNormalSmall")
    row.label:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
    row.label:SetJustifyH("LEFT")
    row.value = ns.Skin.Text(content, "", "GameFontHighlightSmall")
    row.value:SetPoint("TOPRIGHT", 0, -(index - 1) * ROW_HEIGHT)
    row.value:SetJustifyH("RIGHT")
    rows[index] = row
    return row
end

--- Monta o painel ocupando `area` (a coluna da direita do planejador).
local function Build(area)
    panel = CreateFrame("Frame", "GearPlannerStatsPanel", area)
    panel:SetAllPoints(area)
    title = ns.Skin.Text(panel, L["Plan stats"], "GameFontNormal")
    title:SetPoint("TOPLEFT", 0, 0)
    local width = ns.SafeCall(area.GetWidth, area)
    width = (type(width) == "number" and width > SCROLLBAR) and (width - SCROLLBAR) or DEFAULT_WIDTH
    scroll, content = ns.Skin.Scroll(panel, width)
    scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -TITLE_HEIGHT)
    scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -SCROLLBAR, 0)
    footer = ns.Skin.Text(content, L["Item stats and enchants (no set bonuses). In brackets: difference to what you have equipped."], "GameFontDisableSmall")
    footer:SetJustifyH("LEFT")
    panel:Hide()
end

function Panel:Refresh()
    if not (panel and panel:IsShown()) then return end
    -- Largura real da rolagem (a janela já tem tamanho quando o painel aparece)
    local width = ns.SafeCall(scroll.GetWidth, scroll)
    if type(width) == "number" and width > 0 then content:SetWidth(width) end
    local list, dps = ns.GearStats:Rows()
    local index = 0
    for _, entry in ipairs(list) do
        index = index + 1
        local row = Row(index)
        row.label:SetText(entry.label)
        row.value:SetText(Number(entry.plan, nil, entry.percent) .. " " .. Delta(entry.delta, nil, entry.percent))
    end
    if dps.plan > 0 or dps.equipped > 0 then
        index = index + 1
        local row = Row(index)
        row.label:SetText(L["Weapon DPS"])
        row.value:SetText(Number(dps.plan, 1) .. " " .. Delta(dps.delta, 1))
    end
    if index == 0 then
        index = 1
        local row = Row(1)
        row.label:SetText(L["No items in the plan."])
        row.value:SetText("")
    end
    for i = index + 1, #rows do rows[i].label:SetText(""); rows[i].value:SetText("") end
    -- Rodapé logo depois da última linha, dentro da rolagem
    local footerY = index * ROW_HEIGHT + FOOTER_GAP
    footer:ClearAllPoints()
    footer:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -footerY)
    footer:SetWidth(ns.SafeCall(content.GetWidth, content) or DEFAULT_WIDTH)
    local footerHeight = ns.SafeCall(footer.GetStringHeight, footer)
    content:SetHeight(footerY + ((type(footerHeight) == "number" and footerHeight > 0) and footerHeight or 28) + 4)
end

--- Mostra/esconde o painel dentro de `area` (montado na primeira vez).
function Panel:Toggle(area)
    if not panel then Build(area) end
    if panel:IsShown() then panel:Hide() else panel:Show(); self:Refresh() end
end

function Panel:IsShown() return panel ~= nil and panel:IsShown() end
function Panel:Hide() if panel then panel:Hide() end end

--- Partes (para os testes).
function Panel:Parts() return { scroll = scroll, content = content, footer = footer, rows = rows } end

--- Linhas visíveis (para os testes): { { label, value } }.
function Panel:Lines()
    local out = {}
    for _, row in ipairs(rows) do
        if row.label:GetText() ~= "" then out[#out + 1] = { label = row.label:GetText(), value = row.value:GetText() } end
    end
    return out
end

local function Queue()
    if not Panel:IsShown() then return end
    if C_Timer and C_Timer.After then C_Timer.After(0.1, function() Panel:Refresh() end) else Panel:Refresh() end
end

ns.Bus:Subscribe("GEAR_PLAN_CHANGED", Queue)
ns.Bus:Subscribe("GEAR_OWNERSHIP_CHANGED", Queue)
