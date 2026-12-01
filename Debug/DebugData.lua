-- ============================================================
--  DebugData.lua
--  /bis debug data                 base embutida e fontes ativas
--  /bis debug data <id|link> ...   também a origem desses itens: o texto
--                                  bruto da base, o que cada fonte devolve
--                                  e as linhas que o planejador mostra
--  Só lê. Report monta as linhas (testável sem o jogo).
-- ============================================================

local _, ns = ...

local Data = {}
ns.DebugData = Data

local Show = ns.Debug.Show
local MAX_ITEMS = 20

local function Count(t)
    local n = 0
    if type(t) == "table" then for _ in pairs(t) do n = n + 1 end end
    return n
end

local SOURCES = {
    { "journal", "gear.sourceJournal", function() return ns.GearSourceJournal end },
    { "questie", "gear.sourceQuestie", function() return ns.GearSourceQuestie end },
    { "builtin", "gear.sourceBuiltin", function() return ns.GearSourceBuiltin end },
    { "learned", "gear.sourceLearned", function() return ns.GearSourceLearned end },
}

local function Base(add)
    add("== Built-in data ==")
    local D = ns.GearData
    if type(D) ~= "table" then
        add("  ns.GearData: missing")
        return
    end
    add("  version: " .. Show(D.version) .. " | QuestieDB " .. Show(D.questie) .. " | EG Link " .. Show(D.eglink))
    add(string.format("  items %d | npcs %d | quests %d | objects %d | recipes %d | dungeons %d",
        Count(D.items), Count(D.npcs), Count(D.quests), Count(D.objects), Count(D.recipes), Count(D.zones)))
    local l10n = type(D.l10n) == "table" and D.l10n or {}
    add(string.format("  locale %s | translated: npcs %d, quests %d, objects %d", Show(GetLocale and GetLocale()),
        Count(l10n.npcs), Count(l10n.quests), Count(l10n.objects)))
end

local function Sources(add)
    add("")
    add("== Sources (option | available) ==")
    for _, s in ipairs(SOURCES) do
        local source = s[3]()
        local ok, available = pcall(source.Available, source)
        add(string.format("  %-8s %s | %s", s[1], Show(ns.Config:Get(s[2])), ok and Show(available) or ("error: " .. Show(available))))
    end
    add("  showChains " .. Show(ns.Config:Get("gear.showChains")))
end

local function Describe(entry)
    local parts = { Show(entry.kind) }
    for _, key in ipairs({ "place", "who", "questID", "questName", "giver", "count", "recipeID", "recipeName",
                           "profession", "races", "classes", "mobs" }) do
        if entry[key] ~= nil then
            local value = entry[key]
            if type(value) == "table" then value = table.concat(value, ", ") end
            parts[#parts + 1] = key .. "=" .. Show(value)
        end
    end
    if type(entry.npcs) == "table" then
        local names = {}
        for _, npc in ipairs(entry.npcs) do names[#names + 1] = Show(npc.name) .. "#" .. Show(npc.id) end
        parts[#parts + 1] = "npcs=" .. table.concat(names, ", ")
    end
    if type(entry.from) == "table" then parts[#parts + 1] = "from=" .. #entry.from end
    if entry.builtin then parts[#parts + 1] = "builtin" end
    return table.concat(parts, " ")
end

local function Item(add, id)
    add("")
    local name = ns.SafeCall(C_Item and C_Item.GetItemInfo, id)
    add(string.format("== Item %d (%s) ==", id, Show(name)))
    local D = ns.GearData
    add("  built-in raw: " .. Show(type(D) == "table" and D.items and D.items[id]))
    for _, s in ipairs(SOURCES) do
        local source = s[3]()
        local ok, list = pcall(source.Lookup, source, id)
        if not ok then
            add("  " .. s[1] .. ": error " .. Show(list))
        elseif type(list) == "table" and #list > 0 then
            for _, entry in ipairs(list) do add("  " .. s[1] .. ": " .. Describe(entry)) end
        end
    end
    ns.GearItemSources:Reset()
    local ok, lines = pcall(ns.GearItemSources.Lines, ns.GearItemSources, id, { fullChain = true })
    if not ok then
        add("  lines: error " .. Show(lines))
    elseif #lines == 0 then
        add("  lines: (none)")
    else
        for _, line in ipairs(lines) do add("  > " .. line:gsub("|T.-|t", "[done]"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    end
end

--- IDs de "/bis debug data 19019 |Hitem:...|h" (sem repetir).
function Data:Parse(arg)
    local ids, seen = {}, {}
    local text = type(arg) == "string" and arg or ""
    local function Add(id)
        id = tonumber(id)
        if id and not seen[id] and #ids < MAX_ITEMS then
            seen[id] = true
            ids[#ids + 1] = id
        end
    end
    for id in text:gmatch("|Hitem:(%d+)") do Add(id) end
    text = text:gsub("|H.-|h.-|h", ""):gsub("|c[^|]*", ""):gsub("|r", "")
    for id in text:gmatch("%d+") do Add(id) end
    return ids
end

function Data:Report(ids)
    local lines = {}
    local function add(text) lines[#lines + 1] = text end
    add("Gear Planner debug — data (read-only)")
    for _, section in ipairs({ Base, Sources }) do
        local ok, err = pcall(section, add)
        if not ok then add("  (section error: " .. tostring(err) .. ")") end
    end
    for _, id in ipairs(ids or {}) do
        local ok, err = pcall(Item, add, id)
        if not ok then add("  (item error: " .. tostring(err) .. ")") end
    end
    if not ids or #ids == 0 then
        add("")
        add("Tip: /bis debug data <item ids or links> shows where those items come from.")
    end
    return lines
end

ns.Debug:Register("data", function(arg)
    local ok, lines = pcall(Data.Report, Data, Data:Parse(arg))
    if not ok then lines = { "Gear Planner data debug failed: " .. tostring(lines) } end
    ns.Debug:Output("Gear Planner debug — data", lines)
end)
