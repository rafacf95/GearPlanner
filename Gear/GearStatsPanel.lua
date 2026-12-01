-- ============================================================
--  GearStatsPanel.lua
--  Soma dos atributos do plano e a diferença para o equipado (verde = o
--  plano ganha, vermelho = perde), mais o dano por segundo das armas.
--  Mostrado na coluna da direita do planejador, no lugar dos detalhes do
--  espaço (o botão "Atributos" alterna). Os números vêm de GearStats.
-- ============================================================

local _, ns = ...
local L = ns.L

local Panel = {}
ns.GearStatsPanel = Panel

local ROW_HEIGHT, MAX_ROWS = 15, 14
local panel, title, rows, footer = nil, nil, {}, nil

local function Number(value, decimals)
    if decimals then return string.format("%." .. decimals .. "f", value) end
    return tostring(math.floor(value + 0.5))
end

local function Delta(value, decimals)
    local rounded = decimals and tonumber(string.format("%." .. decimals .. "f", value)) or math.floor(value + 0.5)
    if rounded == 0 then return "" end
    local text = (rounded > 0 and "+" or "") .. Number(rounded, decimals)
    if rounded > 0 then return "|cff40d040(" .. text .. ")|r" end
    return "|cffff5050(" .. text .. ")|r"
end

local function Row(index)
    if rows[index] then return rows[index] end
    local row = {}
    row.label = ns.Skin.Text(panel, "", "GameFontNormalSmall")
    row.label:SetPoint("TOPLEFT", 0, -22 - (index - 1) * ROW_HEIGHT)
    row.label:SetJustifyH("LEFT")
    row.value = ns.Skin.Text(panel, "", "GameFontHighlightSmall")
    row.value:SetPoint("TOPRIGHT", 0, -22 - (index - 1) * ROW_HEIGHT)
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
    footer = ns.Skin.Text(panel, L["Item stats only: no enchants or set bonuses. In brackets: difference to what you have equipped."], "GameFontDisableSmall")
    footer:SetPoint("BOTTOMLEFT", 0, 0)
    footer:SetPoint("RIGHT", panel, "RIGHT", 0, 0)
    footer:SetJustifyH("LEFT")
    panel:Hide()
end

function Panel:Refresh()
    if not (panel and panel:IsShown()) then return end
    local list, dps = ns.GearStats:Rows()
    local index = 0
    for _, entry in ipairs(list) do
        if index >= MAX_ROWS then break end
        index = index + 1
        local row = Row(index)
        row.label:SetText(entry.label)
        row.value:SetText(Number(entry.plan) .. " " .. Delta(entry.delta))
    end
    if dps.plan > 0 or dps.equipped > 0 then
        index = index + 1
        local row = Row(index)
        row.label:SetText(L["Weapon damage per second"])
        row.value:SetText(Number(dps.plan, 1) .. " " .. Delta(dps.delta, 1))
    end
    if index == 0 then
        index = 1
        local row = Row(1)
        row.label:SetText(L["No items in the plan."])
        row.value:SetText("")
    end
    for i = index + 1, #rows do rows[i].label:SetText(""); rows[i].value:SetText("") end
end

--- Mostra/esconde o painel dentro de `area` (montado na primeira vez).
function Panel:Toggle(area)
    if not panel then Build(area) end
    if panel:IsShown() then panel:Hide() else panel:Show(); self:Refresh() end
end

function Panel:IsShown() return panel ~= nil and panel:IsShown() end
function Panel:Hide() if panel then panel:Hide() end end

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
