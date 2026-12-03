-- ============================================================
--  QuestChain.lua
--  Chain de quests até a quest que dá o item (os passos depois dela não
--  interessam para conseguir o item). Duas fontes, na ordem:
--  1. ForeverDungeonJournal: NS.QUEST_PREREQ_CHAINS[questID] = lista
--     ordenada dos passos anteriores { {id, name[, needsDungeon]} };
--     NS.QUEST_PREREQ_DETAILS[id].pickup = quem entrega o passo;
--     NS.QUEST_DONE_BY[id] = quests que contam como feita.
--  2. Questie (quando o diário não tem a quest): volta por
--     preQuestGroup (todas) / preQuestSingle (uma delas) até o início.
--  3. Base embutida (Data/Quests.lua): mesmo caminho para trás, pelos
--     passos anteriores guardados pelo extrator.
--  Questie e base usam Chain.Build: cada ramo inteiro antes da quest que
--  depende dele (passo compartilhado só uma vez); "uma delas" segue a já
--  feita, senão a da raça/classe do jogador, senão a primeira. Cada passo
--  diz se depende do anterior na lista (follows): onde não depende,
--  começa um ramo novo (as caixas do painel).
--  Concluída = IsQuestFlaggedCompleted(id) ou uma das equivalentes.
--  A parte fixa (passos) fica em cache; "feito" é calculado na hora.
-- ============================================================

local _, ns = ...

local Chain = {}
ns.GearQuestChain = Chain

local MAX_STEPS = 40
local MAX_VISITS = 400 -- segurança contra árvores enormes
local cache = {} -- [questID] = { steps } | false (sem chain)

function Chain:Reset() cache = {} end

local function HasBit(mask, bit)
    if type(mask) ~= "number" or mask <= 0 or type(bit) ~= "number" or bit < 1 then return true end
    return math.floor(mask / 2 ^ (bit - 1)) % 2 == 1
end

--- A quest serve para a raça e a classe do jogador (máscaras; 0 = todas)?
function Chain.Fits(races, classes)
    local raceFn = rawget(_G, "UnitRace")
    local raceID = type(raceFn) == "function" and select(3, ns.SafeCall(raceFn, "player")) or nil
    local classID = select(3, ns.SafeCall(UnitClass, "player"))
    return HasBit(races, raceID) and HasBit(classes, classID)
end

--- Passos até questID a partir de uma fonte:
---   source.prereqs(id) -> { all = {membros} } | { any = {IDs} } | nil
---                         (membro de "all" = ID ou {IDs} alternativos: uma delas, ex. exclusiveTo)
---   source.step(id)    -> { name, giver }
---   source.fits(id)    -> a quest serve para o jogador? (escolha em "uma delas")
--- Devolve a lista { id, name, giver, follows } (a quest por último) ou nil sem passos anteriores.
function Chain.Build(questID, questName, source)
    local order, placed, visiting, before, visits = {}, {}, {}, {}, 0
    local function Choose(ids)
        for _, id in ipairs(ids) do if Chain:IsDone(id) then return id end end
        for _, id in ipairs(ids) do if source.fits(id) then return id end end
        return ids[1]
    end
    local function Visit(id)
        if placed[id] or visiting[id] or visits >= MAX_VISITS then return end
        visits = visits + 1
        visiting[id] = true
        local pre = source.prereqs(id)
        local list = {}
        if pre and pre.all then
            for _, member in ipairs(pre.all) do
                if type(member) == "table" then
                    if #member > 0 then list[#list + 1] = Choose(member) end
                else
                    list[#list + 1] = member
                end
            end
        elseif pre and pre.any and #pre.any > 0 then
            list = { Choose(pre.any) }
        end
        before[id] = {}
        for _, p in ipairs(list) do
            if type(p) == "number" and p ~= id then
                before[id][p] = true
                Visit(p)
            end
        end
        visiting[id] = nil
        placed[id] = true
        order[#order + 1] = id
    end
    Visit(questID)
    if #order < 2 or order[#order] ~= questID then return nil end
    -- Longa demais: ficam os passos mais perto do item
    local first = math.max(1, #order - MAX_STEPS + 1)
    local steps = {}
    for i = first, #order do
        local id = order[i]
        local info = source.step(id) or {}
        local prev = steps[#steps]
        steps[#steps + 1] = { id = id, name = (id == questID and questName) or info.name, giver = info.giver,
            follows = prev ~= nil and before[id][prev.id] == true }
    end
    return steps
end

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
                giver = type(info) == "table" and info.pickup or nil, follows = #steps > 0 }
        end
    end
    local info = details[questID]
    steps[#steps + 1] = { id = questID, name = questName, giver = type(info) == "table" and info.pickup or nil,
        follows = true }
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
    local function List(id, key)
        local value = Q(db, "QueryQuestSingle", id, key)
        return (type(value) == "table" and #value > 0) and value or nil
    end
    return Chain.Build(questID, questName or Q(db, "QueryQuestSingle", questID, "name"), {
        prereqs = function(id)
            -- Como o Questie (IsPreQuestGroupFulfilled): ID negativo = aquela quest, obrigatória;
            -- membro com exclusiveTo vale feito por qualquer das exclusivas (uma delas)
            local group = List(id, "preQuestGroup")
            if group then
                local members = {}
                for _, p in ipairs(group) do
                    if type(p) == "number" and p < 0 then
                        members[#members + 1] = -p
                    elseif type(p) == "number" then
                        local exclusive = List(p, "exclusiveTo")
                        if exclusive then
                            local alts = { p }
                            for _, x in ipairs(exclusive) do
                                if type(x) == "number" and x > 0 and x ~= p then alts[#alts + 1] = x end
                            end
                            members[#members + 1] = #alts > 1 and alts or p
                        else
                            members[#members + 1] = p
                        end
                    end
                end
                return { all = members }
            end
            local single = List(id, "preQuestSingle")
            if not single then return nil end
            local ids = {}
            for _, p in ipairs(single) do
                if type(p) == "number" then ids[#ids + 1] = math.abs(p) end
            end
            return { any = ids }
        end,
        step = function(id) return { name = Q(db, "QueryQuestSingle", id, "name"), giver = Giver(id) } end,
        fits = function(id)
            return Chain.Fits(Q(db, "QueryQuestSingle", id, "requiredRaces"),
                Q(db, "QueryQuestSingle", id, "requiredClasses"))
        end,
    })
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
