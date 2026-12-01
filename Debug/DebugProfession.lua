-- ============================================================
--  DebugProfession.lua
--  /bis debug profession   (com a janela de uma profissão aberta)
--  Diagnóstico para aprender as receitas do treinador: o que o cliente
--  do Forever oferece na janela de profissão — API antiga
--  (GetNumTradeSkills / GetTradeSkillInfo / GetTradeSkillItemLink), a de
--  encantamento (GetNumCrafts / GetCraftInfo) e a nova (C_TradeSkillUI),
--  frames da janela, profissões do jogador e eventos vistos desde a carga.
--  Mostra as primeiras receitas da janela aberta. Só lê.
-- ============================================================

local _, ns = ...

local Profession = {}
ns.DebugProfession = Profession

local Show = ns.Debug.Show
local MAX_RECIPES = 15

local EVENTS = { "TRADE_SKILL_SHOW", "TRADE_SKILL_UPDATE", "TRADE_SKILL_CLOSE", "TRADE_SKILL_LIST_UPDATE",
                 "TRADE_SKILL_DATA_SOURCE_CHANGED", "NEW_RECIPE_LEARNED", "CRAFT_SHOW", "CRAFT_UPDATE",
                 "CRAFT_CLOSE", "SKILL_LINES_CHANGED" }

local APIS = {
    "GetNumTradeSkills", "GetTradeSkillInfo", "GetTradeSkillItemLink", "GetTradeSkillRecipeLink",
    "GetTradeSkillLine", "GetTradeSkillNumMade", "GetTradeSkillNumReagents", "GetTradeSkillReagentItemLink",
    "GetTradeSkillTools", "GetFirstTradeSkill", "GetTradeSkillSelectionIndex",
    "GetNumCrafts", "GetCraftInfo", "GetCraftItemLink", "GetCraftRecipeLink", "GetCraftDisplaySkillLine",
    "GetCraftName", "GetProfessions", "GetProfessionInfo", "GetNumSkillLines", "GetSkillLineInfo",
    "C_TradeSkillUI.GetAllRecipeIDs", "C_TradeSkillUI.GetRecipeInfo", "C_TradeSkillUI.GetRecipeOutputItemData",
    "C_TradeSkillUI.GetRecipeItemLink", "C_TradeSkillUI.GetTradeSkillLine", "C_TradeSkillUI.GetBaseProfessionInfo",
    "C_TradeSkillUI.GetChildProfessionInfo", "C_TradeSkillUI.IsTradeSkillReady", "C_TradeSkillUI.GetRecipeSchematic",
    "C_TradeSkillUI.OpenTradeSkill", "C_Spell.GetSpellInfo", "GetSpellInfo", "IsPlayerSpell",
}

local FRAMES = { "TradeSkillFrame", "CraftFrame", "ProfessionsFrame", "ClassTrainerFrame" }

local seen = {}

local function Resolve(path)
    local value = _G
    for key in path:gmatch("[^%.]+") do
        if type(value) ~= "table" then return nil end
        value = rawget(value, key)
    end
    return value
end

local function Values(...)
    local parts = {}
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if type(v) == "table" then
            local keys = {}
            for k, x in pairs(v) do
                keys[#keys + 1] = tostring(k) .. "=" .. (type(x) == "table" and "{...}" or Show(x))
                if #keys >= 12 then break end
            end
            table.sort(keys)
            parts[i] = "{" .. table.concat(keys, ", ") .. "}"
        else
            parts[i] = Show(v)
        end
    end
    return table.concat(parts, " | ")
end

local function Try(path, ...)
    local fn = Resolve(path)
    if type(fn) ~= "function" then return "missing" end
    local r = { pcall(fn, ...) }
    if not r[1] then return "error: " .. Show(r[2]):sub(1, 120) end
    return Values(unpack(r, 2, 12))
end

local listener = CreateFrame("Frame")
listener:SetScript("OnEvent", function(_, event, ...)
    local e = seen[event]
    if e then
        e.count = e.count + 1
        e.last = Values(...)
    end
end)
for _, event in ipairs(EVENTS) do
    local ok, err = pcall(listener.RegisterEvent, listener, event)
    seen[event] = { valid = ok, err = err, count = 0 }
end

local function Apis(add)
    add("== APIs ==")
    for _, path in ipairs(APIS) do
        add(string.format("  %-40s %s", path, type(Resolve(path)) == "function" and "yes" or "MISSING"))
    end
end

local function Frames(add)
    add("")
    add("== Frames ==")
    for _, name in ipairs(FRAMES) do
        local frame = rawget(_G, name)
        if type(frame) == "table" and type(frame.IsShown) == "function" then
            add(string.format("  %-20s exists, shown=%s", name, Show(frame:IsShown())))
        else
            add(string.format("  %-20s missing", name))
        end
    end
end

local function Player(add)
    add("")
    add("== Player professions ==")
    add("  GetProfessions: " .. Try("GetProfessions"))
    local ok, count = pcall(Resolve("GetNumSkillLines") or error)
    for i = 1, math.min(ok and type(count) == "number" and count or 0, 30) do
        add(string.format("  skill %d: %s", i, Try("GetSkillLineInfo", i)))
    end
end

local function OldApi(add)
    add("")
    add("== Open window: GetTradeSkill* ==")
    add("  GetTradeSkillLine: " .. Try("GetTradeSkillLine"))
    local fn = Resolve("GetNumTradeSkills")
    local ok, count = pcall(fn or error)
    add("  GetNumTradeSkills: " .. (ok and Show(count) or "missing/error"))
    if not ok or type(count) ~= "number" then return end
    for i = 1, math.min(count, MAX_RECIPES) do
        add(string.format("  %d info: %s", i, Try("GetTradeSkillInfo", i)))
        add(string.format("  %d item: %s | recipe: %s | made: %s", i, Try("GetTradeSkillItemLink", i),
            Try("GetTradeSkillRecipeLink", i), Try("GetTradeSkillNumMade", i)))
    end
end

local function CraftApi(add)
    add("")
    add("== Open window: GetCraft* (enchanting) ==")
    add("  GetCraftDisplaySkillLine: " .. Try("GetCraftDisplaySkillLine"))
    local fn = Resolve("GetNumCrafts")
    local ok, count = pcall(fn or error)
    add("  GetNumCrafts: " .. (ok and Show(count) or "missing/error"))
    if not ok or type(count) ~= "number" then return end
    for i = 1, math.min(count, 5) do
        add(string.format("  %d info: %s | item: %s", i, Try("GetCraftInfo", i), Try("GetCraftItemLink", i)))
    end
end

local function NewApi(add)
    add("")
    add("== Open window: C_TradeSkillUI ==")
    add("  IsTradeSkillReady: " .. Try("C_TradeSkillUI.IsTradeSkillReady"))
    add("  GetBaseProfessionInfo: " .. Try("C_TradeSkillUI.GetBaseProfessionInfo"))
    add("  GetTradeSkillLine: " .. Try("C_TradeSkillUI.GetTradeSkillLine"))
    local fn = Resolve("C_TradeSkillUI.GetAllRecipeIDs")
    local ok, ids = pcall(fn or error)
    add("  GetAllRecipeIDs: " .. (ok and type(ids) == "table" and (#ids .. " ids") or "missing/error"))
    if not ok or type(ids) ~= "table" then return end
    for i = 1, math.min(#ids, MAX_RECIPES) do
        local id = ids[i]
        add(string.format("  %s info: %s", Show(id), Try("C_TradeSkillUI.GetRecipeInfo", id)))
        add(string.format("  %s output: %s | link: %s", Show(id), Try("C_TradeSkillUI.GetRecipeOutputItemData", id),
            Try("C_TradeSkillUI.GetRecipeItemLink", id)))
    end
end

local function Events(add)
    add("")
    add("== Events (since load: count | last args) ==")
    for _, event in ipairs(EVENTS) do
        local e = seen[event]
        if e.valid then
            add(string.format("  %-32s %d | %s", event, e.count, Show(e.last)))
        else
            add(string.format("  %-32s could not register: %s", event, Show(e.err)))
        end
    end
end

function Profession:Report()
    local lines = {}
    local function add(text) lines[#lines + 1] = text end
    add("Gear Planner debug — profession (read-only; open a profession window first)")
    for _, section in ipairs({ Apis, Frames, Player, OldApi, CraftApi, NewApi, Events }) do
        local ok, err = pcall(section, add)
        if not ok then add("  (section error: " .. tostring(err) .. ")") end
    end
    return lines
end

ns.Debug:Register("profession", function()
    local ok, lines = pcall(Profession.Report, Profession)
    if not ok then lines = { "Gear Planner profession debug failed: " .. tostring(lines) } end
    ns.Debug:Output("Gear Planner debug — profession", lines)
end)
