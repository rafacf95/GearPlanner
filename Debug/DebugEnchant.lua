-- ============================================================
--  DebugEnchant.lua
--  /bis debug enchant
--  Diagnóstico para os encantamentos no planejador: o que o cliente do
--  Forever diz sobre feitiços de encantamento e sobre itens encantados.
--  - APIs de feitiço, tooltip e item que podem servir;
--  - equipamento do jogador: o ID do encantamento de cada espaço (no link)
--    e a linha que a tooltip mostra para ele (o efeito: "+7 Agility");
--  - o mesmo item com outros IDs de encantamento conhecidos: a tooltip e
--    a soma de atributos (GetItemStats) com e sem o encantamento;
--  - feitiços de encantamento conhecidos (treinador): nome e descrição,
--    sem pedir ao servidor;
--  - itens que encantam ou ensinam (Formula, Arcanum, Libram, kit de
--    armadura): o feitiço do item (GetItemSpell) e a descrição.
--  Só lê (tooltip de varredura própria, oculta).
-- ============================================================

local _, ns = ...

local Enchant = {}
ns.DebugEnchant = Enchant

local Show = ns.Debug.Show

local APIS = {
    "C_Spell.GetSpellInfo", "C_Spell.GetSpellName", "C_Spell.GetSpellDescription", "C_Spell.IsSpellDataCached",
    "C_Spell.RequestLoadSpellData", "C_Spell.GetSpellLink", "C_Item.GetItemSpell", "C_Item.GetItemStats",
    "C_Item.GetItemInfo", "C_TooltipInfo.GetHyperlink", "C_TooltipInfo.GetItemByID", "C_TooltipInfo.GetSpellByID",
    "C_TooltipInfo.GetInventoryItem", "GetInventoryItemLink", "GetSpellDescription", "GetItemSpell",
    "GetEnchantInfo", "C_Item.GetItemEnchantInfo", "C_ItemSocketInfo.GetCurrUIType",
}

-- Feitiços de encantamento do treinador/receitas (IDs do Classic)
local SPELLS = { 7420, 7457, 13890, 20023, 20025, 20011, 25080, 20015, 23802, 20008, 13931, 20020 }
-- Itens: Formulas, Arcanum/Libram, idolos de ZG, kits de armadura
local ITEMS = { 16251, 16220, 11225, 18330, 18329, 11643, 11647, 19782, 19787, 15564, 18251, 20076 }
-- IDs de encantamento (SpellItemEnchantment) do Classic para testar no link
local ENCHANT_IDS = { 911, 929, 1883, 1887, 1891, 2584, 2585, 2543, 2504, 1888 }
local INVENTORY = { { 1, "head" }, { 2, "neck" }, { 15, "back" }, { 5, "chest" }, { 9, "wrist" }, { 10, "hands" },
                    { 6, "waist" }, { 7, "legs" }, { 8, "feet" }, { 16, "main hand" }, { 17, "off hand" } }

local scanner

local function Resolve(path)
    local value = _G
    for key in path:gmatch("[^%.]+") do
        if type(value) ~= "table" then return nil end
        value = rawget(value, key)
    end
    return value
end

local function Call(path, ...)
    local fn = type(path) == "function" and path or Resolve(path)
    if type(fn) ~= "function" then return "missing" end
    local r = { pcall(fn, ...) }
    if not r[1] then return "error: " .. Show(r[2]):sub(1, 100) end
    return unpack(r, 2, 9)
end

local function Values(...)
    local parts = {}
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        parts[i] = type(v) == "table" and "{table}" or Show(v)
    end
    return table.concat(parts, " | ")
end

--- Linhas da tooltip de um link: C_TooltipInfo, se houver; senão uma GameTooltip oculta própria.
local function TooltipLines(link)
    local info = Call("C_TooltipInfo.GetHyperlink", link)
    local out = {}
    if type(info) == "table" and type(info.lines) == "table" then
        for _, line in ipairs(info.lines) do
            local c = line.leftColor
            local color = type(c) == "table" and string.format("%.2f,%.2f,%.2f", c.r or 0, c.g or 0, c.b or 0) or "?"
            out[#out + 1] = Show(line.leftText) .. " [" .. color .. "]"
        end
        return out, "C_TooltipInfo"
    end
    if not scanner then
        local ok, frame = pcall(CreateFrame, "GameTooltip", "GearPlannerEnchantScanTooltip", nil, "GameTooltipTemplate")
        scanner = ok and frame or false
    end
    if not scanner then return out, "no tooltip" end
    scanner:SetOwner(UIParent, "ANCHOR_NONE")
    pcall(scanner.SetHyperlink, scanner, link)
    for i = 1, (scanner.NumLines and scanner:NumLines() or 0) do
        local fs = rawget(_G, "GearPlannerEnchantScanTooltipTextLeft" .. i)
        if fs then
            local r, g, b = fs:GetTextColor()
            out[#out + 1] = Show(fs:GetText()) .. string.format(" [%.2f,%.2f,%.2f]", r or 0, g or 0, b or 0)
        end
    end
    scanner:Hide()
    return out, "GameTooltip"
end

local function Stats(link)
    local stats = Call("C_Item.GetItemStats", link)
    if type(stats) ~= "table" then return Show(stats) end
    local keys = {}
    for k, v in pairs(stats) do keys[#keys + 1] = tostring(k) .. "=" .. Show(v) end
    table.sort(keys)
    return "{" .. table.concat(keys, ", ") .. "}"
end

local function Apis(add)
    add("== APIs ==")
    for _, path in ipairs(APIS) do
        add(string.format("  %-34s %s", path, type(Resolve(path)) == "function" and "yes" or "MISSING"))
    end
end

local function Equipped(add)
    add("")
    add("== Your equipment: enchant ID in the link and the tooltip lines ==")
    for _, slot in ipairs(INVENTORY) do
        local link = Call("GetInventoryItemLink", "player", slot[1])
        if type(link) == "string" and link:find("item:", 1, true) then
            local enchant = link:match("item:%d+:(%d*)")
            add(string.format("  %s (%d): enchant %s | %s", slot[2], slot[1], Show(enchant), (link:gsub("|", "||"))))
            if enchant and enchant ~= "" and enchant ~= "0" then
                local lines, via = TooltipLines(link)
                add("    tooltip (" .. via .. "):")
                for i = 2, math.min(#lines, 14) do add("      " .. lines[i]) end
                add("    stats: " .. Stats(link))
            end
        else
            add(string.format("  %s (%d): empty", slot[2], slot[1]))
        end
    end
end

local function TestLinks(add)
    add("")
    add("== Known enchant IDs on your chest item (or on item 12640) ==")
    local base = Call("GetInventoryItemLink", "player", 5)
    local id = type(base) == "string" and tonumber(base:match("item:(%d+)")) or 12640
    add("  base: item " .. id .. " | stats without enchant: " .. Stats("item:" .. id))
    -- Linhas que só aparecem com o encantamento = o efeito dele
    local baseLines = {}
    for _, line in ipairs((TooltipLines("item:" .. id))) do baseLines[line] = true end
    for _, enchant in ipairs(ENCHANT_IDS) do
        local link = "item:" .. id .. ":" .. enchant
        local lines, via = TooltipLines(link)
        local found = {}
        for _, line in ipairs(lines) do
            if not baseLines[line] then found[#found + 1] = line end
        end
        add(string.format("  %d (%s): %s | stats %s", enchant, via,
            #found > 0 and table.concat(found, " / ") or "(no new line)", Stats(link)))
    end
end

local function Spells(add)
    add("")
    add("== Enchanting spells (name | description, without asking the server) ==")
    for _, spell in ipairs(SPELLS) do
        local info = Call("C_Spell.GetSpellInfo", spell)
        local name = type(info) == "table" and info.name or Call("C_Spell.GetSpellName", spell)
        local cached = Call("C_Spell.IsSpellDataCached", spell)
        add(string.format("  %d: %s | cached %s | %s", spell, Show(name), Show(cached),
            Show(Call("C_Spell.GetSpellDescription", spell))))
    end
    add("  spell tooltip 20023: " .. (function()
        local info = Call("C_TooltipInfo.GetSpellByID", 20023)
        if type(info) ~= "table" or type(info.lines) ~= "table" then return Show(info) end
        local t = {}
        for _, line in ipairs(info.lines) do t[#t + 1] = Show(line.leftText) end
        return table.concat(t, " / ")
    end)())
end

local function Items(add)
    add("")
    add("== Items that enchant or teach (GetItemSpell | description) ==")
    for _, item in ipairs(ITEMS) do
        local name = Call("C_Item.GetItemNameByID", item)
        local spellName, spellID = Call("C_Item.GetItemSpell", item)
        add(string.format("  %d %s: spell %s #%s | %s", item, Show(name), Show(spellName), Show(spellID),
            type(spellID) == "number" and Show(Call("C_Spell.GetSpellDescription", spellID)) or "-"))
    end
end

function Enchant:Report()
    local lines = {}
    local function add(text) lines[#lines + 1] = text end
    add("Gear Planner debug — enchant (read-only)")
    for _, section in ipairs({ Apis, Equipped, TestLinks, Spells, Items }) do
        local ok, err = pcall(section, add)
        if not ok then add("  (section error: " .. tostring(err) .. ")") end
    end
    return lines
end

ns.Debug:Register("enchant", function()
    local ok, lines = pcall(Enchant.Report, Enchant)
    if not ok then lines = { "Gear Planner enchant debug failed: " .. tostring(lines) } end
    ns.Debug:Output("Gear Planner debug — enchant", lines)
end)
