-- ============================================================
--  SourceQuestie.lua
--  Fonte de origem: addon Questie (opcional), lido em tempo de execução
--  via QuestieLoader:ImportModule("QuestieDB") (ver /bis debug gear):
--    QueryItemSingle(id, "npcDrops" | "objectDrops" | "vendors" | "questRewards")
--    QueryNPCSingle(npc, "name" | "zoneID"), QueryObjectSingle(obj, "name"),
--    QueryQuestSingle(q, "name" | "finishedBy" | "requiredRaces" | "requiredClasses")
--  Nada é copiado. Mesmo contrato de SourceJournal.
-- ============================================================

local _, ns = ...

local Source = { key = "questie" }
ns.GearSourceQuestie = Source

local MAX_NPCS = 6 -- acima disso vira "drop do mundo (N criaturas)"

local function DB()
    local loader = rawget(_G, "QuestieLoader")
    if type(loader) ~= "table" or type(loader.ImportModule) ~= "function" then return nil end
    local ok, db = pcall(loader.ImportModule, loader, "QuestieDB")
    if ok and type(db) == "table" and type(db.QueryItemSingle) == "function" then return db end
end

function Source:Available() return DB() ~= nil end

local function Query(db, fn, id, key)
    if type(db[fn]) ~= "function" then return nil end
    local ok, value = pcall(db[fn], id, key)
    if ok then return value end
end

--- Nome da área (zoneID do Questie é o ID de área do jogo).
local function ZoneName(zoneID)
    if type(zoneID) ~= "number" or zoneID <= 0 then return nil end
    local map = rawget(_G, "C_Map")
    if type(map) == "table" and type(map.GetAreaInfo) == "function" then
        local name = ns.SafeCall(map.GetAreaInfo, zoneID)
        if type(name) == "string" and name ~= "" then return name end
    end
end

local function Drops(db, npcs, out)
    if type(npcs) ~= "table" or #npcs == 0 then return end
    if #npcs > MAX_NPCS then
        out[#out + 1] = { kind = "worldDrop", count = #npcs }
        return
    end
    -- Agrupa por zona: "Drop: A, B (Zona)"
    local byZone, order = {}, {}
    for _, npc in ipairs(npcs) do
        local name = Query(db, "QueryNPCSingle", npc, "name")
        if type(name) == "string" then
            local zone = ZoneName(Query(db, "QueryNPCSingle", npc, "zoneID")) or ""
            if not byZone[zone] then
                byZone[zone] = { kind = "drop", place = zone ~= "" and zone or nil, npcs = {} }
                order[#order + 1] = zone
            end
            table.insert(byZone[zone].npcs, { id = npc, name = name })
        end
    end
    for _, zone in ipairs(order) do out[#out + 1] = byZone[zone] end
end

--- Vendedores da facção do jogador (friendlyToFaction "A"/"H" = só de uma; "AH" ou nil = todos), até 3.
local FACTION = { A = "Alliance", H = "Horde" }
local function Vendors(db, npcs, out)
    if type(npcs) ~= "table" then return end
    local mine, shown = ns.SafeCall(UnitFactionGroup, "player"), 0
    for _, npc in ipairs(npcs) do
        if shown >= 3 then break end
        local name = Query(db, "QueryNPCSingle", npc, "name")
        local faction = FACTION[Query(db, "QueryNPCSingle", npc, "friendlyToFaction") or ""]
        if type(name) == "string" and not (faction and type(mine) == "string" and faction ~= mine) then
            shown = shown + 1
            out[#out + 1] = { kind = "vendor", who = name,
                place = ZoneName(Query(db, "QueryNPCSingle", npc, "zoneID")) }
        end
    end
end

local function Objects(db, objects, out)
    if type(objects) ~= "table" then return end
    for i = 1, math.min(#objects, 3) do
        local name = Query(db, "QueryObjectSingle", objects[i], "name")
        if type(name) == "string" then out[#out + 1] = { kind = "object", who = name } end
    end
end

local function Quests(db, quests, out)
    if type(quests) ~= "table" then return end
    for _, quest in ipairs(quests) do
        local name = Query(db, "QueryQuestSingle", quest, "name")
        if type(name) == "string" then
            local finished = Query(db, "QueryQuestSingle", quest, "finishedBy")
            local npc = type(finished) == "table" and type(finished[1]) == "table" and finished[1][1]
            -- Itens que a quest pede: 3º grupo dos objetivos ({ {itemID, texto}, ... })
            local objectives = Query(db, "QueryQuestSingle", quest, "objectives")
            local required = {}
            for _, item in ipairs(type(objectives) == "table" and type(objectives[3]) == "table" and objectives[3] or {}) do
                if type(item) == "table" and type(item[1]) == "number" then required[#required + 1] = item[1] end
            end
            out[#out + 1] = { kind = "quest", questID = quest, questName = name,
                giver = npc and Query(db, "QueryNPCSingle", npc, "name") or nil,
                races = Query(db, "QueryQuestSingle", quest, "requiredRaces"),
                classes = Query(db, "QueryQuestSingle", quest, "requiredClasses"), required = required }
        end
    end
end

function Source:Lookup(id)
    local db = DB()
    if not db then return {} end
    local out = {}
    Drops(db, Query(db, "QueryItemSingle", id, "npcDrops"), out)
    Objects(db, Query(db, "QueryItemSingle", id, "objectDrops"), out)
    Vendors(db, Query(db, "QueryItemSingle", id, "vendors"), out)
    Quests(db, Query(db, "QueryItemSingle", id, "questRewards"), out)
    return out
end
