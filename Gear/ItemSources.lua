-- ============================================================
--  ItemSources.lua
--  De onde vem um item: junta as fontes (Strategy), na ordem de
--  confiança: ForeverDungeonJournal, Questie, a base embutida (Data/) e o
--  que foi aprendido jogando. Cada uma liga/desliga por opção (gear.source*).
--  Regras ao juntar:
--  - quests de outra facção/classe ficam de fora;
--  - bosses da mesma página viram uma linha ("Dungeon — A, B, C");
--  - a mesma quest (ID) e a mesma criatura (ID ou nome) aparecem uma vez:
--    a primeira fonte vence (as seguintes só completam o que faltar).
--  Lines(itemID) devolve o texto pronto para tooltip e janela; a marca de
--  quest concluída é calculada na hora (não fica no cache).
-- ============================================================

local _, ns = ...
local L = ns.L

local Sources = {}
ns.GearItemSources = Sources

local MAX_LINES = 6
local DONE_ICON = "|TInterface\\RaidFrame\\ReadyCheck-Ready:0|t"

-- Ordem = prioridade
local PROVIDERS = {
    { option = "gear.sourceJournal", source = ns.GearSourceJournal },
    { option = "gear.sourceQuestie", source = ns.GearSourceQuestie },
    { option = "gear.sourceBuiltin", source = ns.GearSourceBuiltin },
    { option = "gear.sourceLearned", source = ns.GearSourceLearned },
}

local cache = {}

function Sources:Reset() cache = {} end

-- ----------------------------------------------------------------
-- Filtro por facção e classe
-- ----------------------------------------------------------------

local function HasBit(mask, bit)
    if type(mask) ~= "number" or mask <= 0 or type(bit) ~= "number" or bit < 1 then return true end
    return math.floor(mask / 2 ^ (bit - 1)) % 2 == 1
end

local function Allowed(entry)
    local faction = ns.SafeCall(UnitFactionGroup, "player")
    if entry.faction and entry.faction ~= "Both" and faction and entry.faction ~= faction then return false end
    local _, classFile, classID = ns.SafeCall(UnitClass, "player")
    if entry.classOnly and classFile and entry.classOnly ~= classFile then return false end
    local raceFn = rawget(_G, "UnitRace")
    local raceID = type(raceFn) == "function" and select(3, ns.SafeCall(raceFn, "player")) or nil
    if not HasBit(entry.races, raceID) then return false end
    if not HasBit(entry.classes, classID) then return false end
    return true
end

-- ----------------------------------------------------------------
-- Junção
-- ----------------------------------------------------------------

local function Merge(list)
    local out, quests, npcIDs, names, bosses = {}, {}, {}, {}, {}
    local crafted = false -- a receita (base) vence o "feito por" aprendido na janela de profissão
    local function Cover(id, name)
        if id then npcIDs[id] = true end
        if type(name) == "string" then names[name:lower()] = true end
    end
    local function Covered(id, name)
        return (id and npcIDs[id]) or (type(name) == "string" and names[name:lower()])
    end
    for _, entry in ipairs(list) do
        if entry.kind == "boss" then
            local npcID = entry.npcIDs and entry.npcIDs[1]
            -- Boss já coberto por outra fonte: nem cria a dungeon (senão sobra uma linha só com o lugar)
            if not (entry.who and Covered(npcID, entry.who)) then
                local group = bosses[entry.place]
                if not group then
                    group = { kind = "boss", place = entry.place, who = {}, rows = {} }
                    bosses[entry.place] = group
                    out[#out + 1] = group
                end
                if entry.who then
                    table.insert(group.who, entry.who)
                    if entry.bossRef or entry.builtin then
                        table.insert(group.rows, { name = entry.who, index = entry.bossIndex, ref = entry.bossRef,
                            builtin = entry.builtin })
                    end
                end
            end
            Cover(npcID, entry.who)
        elseif entry.kind == "trash" then
            out[#out + 1] = entry
            for mob in tostring(entry.mobs or ""):gmatch("[^/]+") do Cover(nil, mob:match("^%s*(.-)%s*$")) end
        elseif entry.kind == "quest" then
            local first = quests[entry.questID]
            if first then
                first.giver = first.giver or entry.giver
                first.questName = first.questName or entry.questName
            else
                quests[entry.questID] = entry
                out[#out + 1] = entry
            end
        elseif entry.kind == "drop" then
            -- who = nomes para o texto ("X (12%)"); people = nome e chance separados (cartões)
            local left, people = {}, {}
            for _, npc in ipairs(entry.npcs or {}) do
                if not Covered(npc.id, npc.name) then
                    left[#left + 1] = npc.chance and string.format("%s (%s%%)", npc.name, npc.chance) or npc.name
                    people[#people + 1] = { name = npc.name, chance = npc.chance }
                end
                Cover(npc.id, npc.name)
            end
            if #left > 0 then out[#out + 1] = { kind = "drop", place = entry.place, who = left, people = people } end
        elseif entry.kind == "craft" then
            if not (entry.learned and crafted) then out[#out + 1] = entry end
            crafted = true
        elseif entry.kind == "looted" then
            if not Covered(nil, entry.who) then out[#out + 1] = entry end
            Cover(nil, entry.who)
        else
            out[#out + 1] = entry
        end
    end
    return out
end

--- Origens do item (lista de entradas já filtradas e juntadas), com cache.
function Sources:Lookup(id)
    if type(id) ~= "number" then return {} end
    if cache[id] then return cache[id] end
    local all = {}
    for _, provider in ipairs(PROVIDERS) do
        if ns.Config:Get(provider.option) and provider.source:Available() then
            local ok, list = pcall(provider.source.Lookup, provider.source, id)
            if ok and type(list) == "table" then
                for _, entry in ipairs(list) do
                    if Allowed(entry) then
                        -- Crafting: a origem da receita passa pelas mesmas regras
                        if entry.kind == "craft" then
                            local from = {}
                            for _, sub in ipairs(entry.from or {}) do
                                if Allowed(sub) then from[#from + 1] = sub end
                            end
                            entry.from = Merge(from)
                        end
                        all[#all + 1] = entry
                    end
                end
            end
        end
    end
    cache[id] = Merge(all)
    return cache[id]
end

-- ----------------------------------------------------------------
-- Texto
-- ----------------------------------------------------------------

local function With(text, place)
    if type(place) == "string" and place ~= "" then return text .. " (" .. place .. ")" end
    return text
end

local function QuestDone(questID)
    local log = rawget(_G, "C_QuestLog")
    if type(log) ~= "table" or type(log.IsQuestFlaggedCompleted) ~= "function" then return false end
    return ns.SafeCall(log.IsQuestFlaggedCompleted, questID) == true
end

local FORMAT = {
    boss = function(e)
        if #e.who == 0 then return e.place end
        return string.format(L["%s — %s"], e.place, table.concat(e.who, ", "))
    end,
    trash = function(e)
        if e.mobs then return string.format(L["%s — trash (%s)"], e.place, e.mobs) end
        return string.format(L["%s — trash"], e.place)
    end,
    quest = function(e)
        local text = With(string.format(L["Quest: %s"], e.questName or ("#" .. tostring(e.questID))), e.giver)
        if QuestDone(e.questID) then text = text .. " " .. DONE_ICON end
        return text
    end,
    drop = function(e) return With(string.format(L["Drop: %s"], table.concat(e.who, ", ")), e.place) end,
    worldDrop = function(e) return string.format(L["World drop (%d creatures)"], e.count) end,
    vendor = function(e) return With(string.format(L["Vendor: %s"], e.who), e.place) end,
    object = function(e) return string.format(L["Container: %s"], e.who) end,
    looted = function(e) return With(string.format(L["Looted from %s"], e.who), e.place) end,
}

--- Crafting: "Feito (Ferraria): Plans: X — origem da receita; outra origem".
FORMAT.craft = function(e)
    -- Aprendido na janela de profissão: só a profissão (receita de treinador ou de item)
    if not e.recipeID and e.profession then return string.format(L["Crafted (%s)"], e.profession) end
    local name = e.recipeName or ("#" .. tostring(e.recipeID))
    local text = e.profession and string.format(L["Crafted (%s): %s"], e.profession, name)
        or string.format(L["Crafted: %s"], name)
    local parts = {}
    for _, from in ipairs(e.from or {}) do
        local format = FORMAT[from.kind]
        local ok, line = pcall(format or tostring, from)
        if ok and type(line) == "string" and from.kind ~= "craft" then parts[#parts + 1] = line end
    end
    if #parts > 0 then text = text .. " — " .. table.concat(parts, "; ") end
    return text
end

local function StepName(step)
    return (step.name or ("#" .. tostring(step.id))) .. (step.needsDungeon and L[" (dungeon)"] or "")
end

--- Resumo da chain: "Chain: 1 de 3 feitos — próximo: X (quem entrega)".
local function ChainSummary(status)
    if not status.nextIndex then return "   " .. string.format(L["Chain complete (%d steps)"], status.total) end
    local nextStep = status.steps[status.nextIndex]
    local text = string.format(L["Chain: %d of %d done — next: %s"], status.done, status.total, StepName(nextStep))
    return "   " .. With(text, nextStep.giver)
end

--- Chain inteira numa linha: feitos em verde com a marca, o próximo em dourado.
local function ChainFull(status)
    local parts = {}
    for i, step in ipairs(status.steps) do
        local text = i .. ". " .. StepName(step)
        if step.done then
            text = DONE_ICON .. "|cff40d040" .. text .. "|r"
        elseif i == status.nextIndex then
            text = "|cffffd100" .. text .. "|r"
        else
            text = "|cffb0b0b0" .. text .. "|r"
        end
        parts[#parts + 1] = text
    end
    return "   " .. L["Chain:"] .. " " .. table.concat(parts, "  ")
end

--- Linhas de texto da origem (vazia se nenhuma fonte souber).
--- opts.fullChain = chain inteira em vez do resumo (detalhes do espaço selecionado).
function Sources:Lines(id, opts)
    local lines = {}
    local list = self:Lookup(id)
    local showChains = ns.Config:Get("gear.showChains") == true
    for i, entry in ipairs(list) do
        if i > MAX_LINES then
            lines[#lines + 1] = string.format(L["... and %d more."], #list - MAX_LINES)
            break
        end
        local format = FORMAT[entry.kind]
        local ok, text = pcall(format or tostring, entry)
        if ok and type(text) == "string" then lines[#lines + 1] = text end
        if showChains and entry.kind == "quest" then
            local okChain, status = pcall(ns.GearQuestChain.Status, ns.GearQuestChain, entry.questID, entry.questName)
            if okChain and status then
                lines[#lines + 1] = (opts and opts.fullChain) and ChainFull(status) or ChainSummary(status)
            end
        end
    end
    return lines
end

--- Origem para a coluna da direita do planejador:
---   dungeons = { { place, level, location, rows = { { kind, name, index, ref, level, rare, mobs, builtin } } } }
---              (bosses e trash do ForeverDungeonJournal, viram cartões clicáveis; bosses da
---              base embutida viram cartões sem retrato, com builtin = true);
---   chains   = { { title, summary, steps = { { index, name, giver, done, next } } } }
---              (quests com chain: um cartão por passo; só com a opção gear.showChains);
---   topics   = { { title, cards = { { name, giver, done, plain } } } }
---              (o resto por tópico, na ordem de TOPICS: um cartão por quest, vendedor, NPC...);
---   lines    = o que não tem tópico, em texto.

local function Join(a, b)
    local hasA, hasB = type(a) == "string" and a ~= "", type(b) == "string" and b ~= ""
    if hasA and hasB then return a .. "  ·  " .. b end
    return hasA and a or (hasB and b or nil)
end

--- Tópicos da coluna da direita, na ordem; cada tipo de origem vira cartões { name, giver (linha de baixo), done }.
local TOPICS = {
    { kind = "quest", title = L["Quest"] },
    { kind = "vendor", title = L["Vendor"] },
    { kind = "drop", title = L["Drop"] },
    { kind = "worldDrop", title = L["World drop"] },
    { kind = "object", title = L["Container"] },
    { kind = "craft", title = L["Crafted"] },
    { kind = "looted", title = L["Looted"] },
}

local CARDS = {
    quest = function(e)
        return { { name = e.questName or ("#" .. tostring(e.questID)), giver = e.giver, done = QuestDone(e.questID) } }
    end,
    vendor = function(e) return { { name = e.who, giver = e.place } } end,
    drop = function(e)
        local out = {}
        for _, person in ipairs(e.people or {}) do
            out[#out + 1] = { name = person.name, giver = Join(e.place, person.chance and (person.chance .. "%")) }
        end
        return out
    end,
    worldDrop = function(e) return { { name = string.format(L["%d creatures"], e.count) } } end,
    object = function(e) return { { name = e.who } } end,
    craft = function(e)
        -- Aprendido na janela de profissão: só a profissão; da base: a receita, a profissão e a origem dela
        if not e.recipeID then return { { name = e.profession or "?" } } end
        local below = { e.profession }
        for _, from in ipairs(e.from or {}) do
            local format = FORMAT[from.kind]
            local ok, line = pcall(format or tostring, from)
            if ok and type(line) == "string" and from.kind ~= "craft" then below[#below + 1] = line end
        end
        return { { name = e.recipeName or ("#" .. tostring(e.recipeID)), giver = table.concat(below, "\n") } }
    end,
    looted = function(e) return { { name = e.who, giver = e.place } } end,
}

function Sources:Detail(id)
    local journal = ns.GearSourceJournal
    local dungeons, byPlace, rest = {}, {}, {}
    local function Dungeon(place)
        local group = byPlace[place]
        if not group then
            local level, location = journal:PageInfo(place)
            group = { place = place, level = level, location = location, rows = {} }
            byPlace[place] = group
            dungeons[#dungeons + 1] = group
        end
        return group
    end
    for _, entry in ipairs(self:Lookup(id)) do
        if entry.kind == "boss" and entry.rows and #entry.rows > 0 then
            local group = Dungeon(entry.place)
            for _, row in ipairs(entry.rows) do
                if row.builtin then
                    -- Boss da base embutida: sem retrato, nível nem página no diário
                    group.rows[#group.rows + 1] = { kind = "boss", name = row.name, builtin = true }
                else
                    group.rows[#group.rows + 1] = { kind = "boss", name = row.name, index = row.index, ref = row.ref,
                        level = journal:BossLevel(entry.place, row.ref), rare = journal:RareLabel(row.ref) }
                end
            end
        elseif entry.kind == "trash" and entry.bossIndex then
            local group = Dungeon(entry.place)
            group.rows[#group.rows + 1] = { kind = "trash", name = L["Trash"], index = entry.bossIndex,
                ref = entry.bossRef, mobs = entry.mobs }
        else
            rest[#rest + 1] = entry
        end
    end
    -- Quest com chain vira bloco de cartões (um por passo); o resto vai por tópico (ou texto, sem tópico)
    local lines, chains, byKind = {}, {}, {}
    local showChains = ns.Config:Get("gear.showChains") == true
    for _, entry in ipairs(rest) do
        local format = FORMAT[entry.kind]
        local ok, text = pcall(format or tostring, entry)
        local status
        if showChains and entry.kind == "quest" then
            local okChain, result = pcall(ns.GearQuestChain.Status, ns.GearQuestChain, entry.questID, entry.questName)
            status = okChain and result or nil
        end
        if status then
            local steps = {}
            for i, step in ipairs(status.steps) do
                steps[i] = { index = i, name = StepName(step), giver = step.giver, done = step.done == true,
                    next = i == status.nextIndex }
            end
            chains[#chains + 1] = { title = ok and type(text) == "string" and text or entry.questName,
                summary = status.nextIndex and string.format(L["Chain: %d of %d done"], status.done, status.total)
                    or string.format(L["Chain complete (%d steps)"], status.total),
                steps = steps }
        elseif CARDS[entry.kind] then
            local okCards, cards = pcall(CARDS[entry.kind], entry)
            if okCards and type(cards) == "table" then
                local list = byKind[entry.kind] or {}
                byKind[entry.kind] = list
                for _, card in ipairs(cards) do
                    if card.name then
                        card.plain = true
                        list[#list + 1] = card
                    end
                end
            end
        elseif ok and type(text) == "string" then
            lines[#lines + 1] = text
        end
    end
    local topics = {}
    for _, topic in ipairs(TOPICS) do
        local cards = byKind[topic.kind]
        if cards and #cards > 0 then topics[#topics + 1] = { title = topic.title, cards = cards } end
    end
    -- Há um addon de dados ligado? E a base embutida? (sem nada, a coluna explica como ter as origens)
    local external = (ns.Config:Get("gear.sourceJournal") and journal:Available())
        or (ns.Config:Get("gear.sourceQuestie") and ns.GearSourceQuestie:Available())
    return { dungeons = dungeons, chains = chains, topics = topics, lines = lines,
        external = external and true or false,
        builtin = ns.GearSourceBuiltin:Available() and true or false }
end

--- Situação das fontes, para a página de opções.
function Sources:JournalDetected() return ns.GearSourceJournal:Available() end
function Sources:QuestieDetected() return ns.GearSourceQuestie:Available() end
function Sources:BuiltinVersion()
    local data = ns.GearData
    return type(data) == "table" and type(data.version) == "string" and data.version or nil
end

ns.Bus:Subscribe("GEAR_SOURCES_CHANGED", function() Sources:Reset() end)
ns.Bus:Subscribe("CONFIG_CHANGED", function(path)
    if type(path) == "string" and (path == "gear" or path:find("^gear%.source")) then Sources:Reset() end
end)
