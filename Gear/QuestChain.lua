-- ============================================================
--  QuestChain.lua
--  Chain de quests até a quest que dá o item (os passos depois dela não
--  interessam para conseguir o item). Duas fontes, na ordem:
--  1. ForeverDungeonJournal: NS.QUEST_PREREQ_CHAINS[questID] = lista
--     ordenada dos passos anteriores { {id, name[, needsDungeon]} };
--     NS.QUEST_PREREQ_DETAILS[id].pickup = quem entrega o passo;
--     NS.QUEST_DONE_BY[id] = quests que contam como feita.
--  2. Questie (quando o diário não tem a quest): volta por
--     preQuestSingle / preQuestGroup até o início.
--  3. Base embutida (Data/Quests.lua): mesmo caminho para trás, pelo
--     passo anterior guardado pelo extrator.
--  Concluída = IsQuestFlaggedCompleted(id) ou uma das equivalentes.
--  A parte fixa (passos) fica em cache; "feito" é calculado na hora.
-- ============================================================

local _, ns = ...

local Chain = {}
ns.GearQuestChain = Chain

local MAX_STEPS = 40
local cache = {} -- [questID] = { steps } | false (sem chain)

function Chain:Reset() cache = {} end

local function JournalNS()
    local t = rawget(_G, "ForeverDungeonJournal_NS")
    return type(t) == "table" and t or nil
end

local function QuestieDB()
    local loader = rawget(_G, "QuestieLoader")
    if type(loader) ~= "table" or type(loader.ImportModule) ~= "function" then return nil end
    local ok, db = pcall(loader.ImportModule, loader, "QuestieDB")
    if ok and type(db) == "table" and type(db.QueryQuestSingle) == "function" then return db end
end

local function Q(db, fn, id, key)
    if type(db[fn]) ~= "function" then return nil end
    local ok, value = pcall(db[fn], id, key)
    if ok then return value end
end

local function FromJournal(questID, questName)
    local t = JournalNS()
    local chains = t and t.QUEST_PREREQ_CHAINS
    local list = type(chains) == "table" and chains[questID]
    if type(list) ~= "table" or #list == 0 then return nil end
    local details = type(t.QUEST_PREREQ_DETAILS) == "table" and t.QUEST_PREREQ_DETAILS or {}
    local steps = {}
    for i = 1, math.min(#list, MAX_STEPS) do
        local step = list[i]
        if type(step) == "table" and type(step.id) == "number" then
            local info = details[step.id]
            steps[#steps + 1] = { id = step.id, name = step.name, needsDungeon = step.needsDungeon == true,
                giver = type(info) == "table" and info.pickup or nil }
        end
    end
    local info = details[questID]
    steps[#steps + 1] = { id = questID, name = questName, giver = type(info) == "table" and info.pickup or nil }
    return steps
end

local function FromQuestie(questID, questName)
    local db = QuestieDB()
    if not db then return nil end
    local function Giver(id)
        local started = Q(db, "QueryQuestSingle", id, "startedBy")
        local npc = type(started) == "table" and type(started[1]) == "table" and started[1][1]
        return npc and Q(db, "QueryNPCSingle", npc, "name") or nil
    end
    local steps, seen, current = {}, { [questID] = true }, questID
    for _ = 1, MAX_STEPS do
        local pre = Q(db, "QueryQuestSingle", current, "preQuestSingle")
        local prev = type(pre) == "table" and pre[1] or nil
        if not prev then
            local group = Q(db, "QueryQuestSingle", current, "preQuestGroup")
            prev = type(group) == "table" and group[1] or nil
        end
        if type(prev) ~= "number" or seen[prev] then break end
        seen[prev] = true
        table.insert(steps, 1, { id = prev, name = Q(db, "QueryQuestSingle", prev, "name"), giver = Giver(prev) })
        current = prev
    end
    if #steps == 0 then return nil end
    steps[#steps + 1] = { id = questID, name = questName or Q(db, "QueryQuestSingle", questID, "name"),
        giver = Giver(questID) }
    return steps
end

--- Passos da chain até questID (nil se a quest não tem passos anteriores conhecidos).
function Chain:Steps(questID, questName)
    if type(questID) ~= "number" then return nil end
    if cache[questID] == nil then
        local steps
        if ns.Config:Get("gear.sourceJournal") then steps = FromJournal(questID, questName) end
        if not steps and ns.Config:Get("gear.sourceQuestie") then steps = FromQuestie(questID, questName) end
        if not steps and ns.Config:Get("gear.sourceBuiltin") then
            local ok, list = pcall(ns.GearSourceBuiltin.ChainSteps, ns.GearSourceBuiltin, questID, questName)
            steps = ok and list or nil
        end
        cache[questID] = steps or false
    end
    return cache[questID] or nil
end

local function Completed(id)
    local log = rawget(_G, "C_QuestLog")
    if type(log) ~= "table" or type(log.IsQuestFlaggedCompleted) ~= "function" then return false end
    return ns.SafeCall(log.IsQuestFlaggedCompleted, id) == true
end

--- O passo conta como feito (ele ou uma quest equivalente do diário)?
function Chain:IsDone(id)
    if Completed(id) then return true end
    local t = JournalNS()
    local others = t and type(t.QUEST_DONE_BY) == "table" and t.QUEST_DONE_BY[id]
    if type(others) == "table" then
        for _, other in ipairs(others) do
            if Completed(other) then return true end
        end
    end
    return false
end

--- Situação da chain: { steps, total, done, nextIndex } com done/next calculados agora.
function Chain:Status(questID, questName)
    local steps = self:Steps(questID, questName)
    if not steps then return nil end
    local done, nextIndex = 0, nil
    for i, step in ipairs(steps) do
        step.done = self:IsDone(step.id)
        if step.done then done = done + 1 elseif not nextIndex then nextIndex = i end
    end
    return { steps = steps, total = #steps, done = done, nextIndex = nextIndex }
end

ns.Bus:Subscribe("CONFIG_CHANGED", function(path)
    if type(path) == "string" and (path == "gear" or path:find("^gear%.source")) then Chain:Reset() end
end)
