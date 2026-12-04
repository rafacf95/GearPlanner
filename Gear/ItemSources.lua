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
                if not (first.required and #first.required > 0) then
                    first.required, first.requiredNames = entry.required, entry.requiredNames
                end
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
            if #left > 0 then
                out[#out + 1] = { kind = "drop", place = entry.place, who = left, people = people, via = entry.via }
            end
        elseif entry.kind == "vendor" then
            -- A base embutida e o Questie podem trazer o mesmo vendedor: um cartão por nome + lugar
            local key = "vendor:" .. tostring(entry.who or ""):lower() .. "|" .. tostring(entry.place or ""):lower()
            if not names[key] then out[#out + 1] = entry end
            names[key] = true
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
--- Nome de um item: o do jogo (cache) > o traduzido da base > o em inglês da base > o do diário.
local function ItemName(id, known)
    local item = rawget(_G, "C_Item")
    if type(item) == "table" and type(item.GetItemNameByID) == "function" then
        local name = ns.SafeCall(item.GetItemNameByID, id)
        if type(name) == "string" and name ~= "" then return name end
    end
    local data = ns.GearData
    if type(data) == "table" then
        local l10n = type(data.l10n) == "table" and type(data.l10n.items) == "table" and data.l10n.items[id]
        if l10n then return l10n end
        if type(data.names) == "table" and data.names[id] then return data.names[id] end
    end
    return type(known) == "table" and known[id] or ("#" .. tostring(id))
end

local Collect -- (id) -> origens juntadas, sem o item original

--- Item original: quest que dá o item e pede um equipamento do mesmo espaço (peça de Tier 0 -> Tier 0.5,
--- e outras melhorias por quest). Devolve entradas { kind = "original", itemID, name, from = origens dele }.
local function Originals(id, list)
    local slot = ns.GearSlots:Candidates((ns.GearItems:Basic(id)))[1]
    if not slot then return {} end
    local out, seen = {}, {}
    for _, entry in ipairs(list) do
        if entry.kind == "quest" and type(entry.required) == "table" then
            for _, other in ipairs(entry.required) do
                if other ~= id and not seen[other]
                    and ns.GearSlots:Candidates((ns.GearItems:Basic(other)))[1] == slot then
                    seen[other] = true
                    out[#out + 1] = { kind = "original", itemID = other, name = ItemName(other, entry.requiredNames),
                        from = Collect(other) }
                end
            end
        end
    end
    return out
end

function Sources:Lookup(id)
    if type(id) ~= "number" then return {} end
    if cache[id] then return cache[id] end
    local list = Collect(id)
    for _, original in ipairs(Originals(id, list)) do list[#list + 1] = original end
    cache[id] = list
    return list
end

Collect = function(id)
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
    return Merge(all)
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

--- Texto de uma origem (nil se não der para montar); a que vem de uma caixa ganha "Dentro de: caixa".
local function Describe(entry)
    local ok, text = pcall(FORMAT[entry.kind] or tostring, entry)
    if not ok or type(text) ~= "string" then return nil end
    if entry.via then text = text .. " — " .. string.format(L["Inside: %s"], entry.via) end
    return text
end

--- Item original (melhorado por quest): "Versão melhorada de: X (origem; outra origem)".
FORMAT.original = function(e)
    local parts = {}
    for _, from in ipairs(e.from or {}) do parts[#parts + 1] = Describe(from) end
    local text = string.format(L["Upgrade of: %s"], e.name or ("#" .. tostring(e.itemID)))
    if #parts > 0 then text = text .. " (" .. table.concat(parts, "; ") .. ")" end
    return text
end

--- Crafting: "Feito (Ferraria): Plans: X — origem da receita; outra origem".
FORMAT.craft = function(e)
    -- Aprendido na janela de profissão: só a profissão (receita de treinador ou de item)
    if not e.recipeID and e.profession then return string.format(L["Crafted (%s)"], e.profession) end
    local name = e.recipeName or ("#" .. tostring(e.recipeID))
    local text = e.profession and string.format(L["Crafted (%s): %s"], e.profession, name)
        or string.format(L["Crafted: %s"], name)
    local parts = {}
    for _, from in ipairs(e.from or {}) do
        if from.kind ~= "craft" then parts[#parts + 1] = Describe(from) end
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
        local text = Describe(entry)
        if text then lines[#lines + 1] = text end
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
---   chains   = { { title, summary, steps = { { index, name, giver, done, next, questID } },
---                  groups = { { key, title, steps, done, hasNext } }, final = último passo } }
---              (groups = caixas por ramo, sem o último passo, que é a quest do item);
---              (quests com chain: um cartão por passo; só com a opção gear.showChains);
---   topics   = { { title, cards = { { name, giver, done, plain, questID } } } }
---              (o resto por tópico, na ordem de TOPICS: um cartão por quest, vendedor, NPC...;
---              questID = cartão de quest, clicável para o link do Wowhead);
---   lines    = o que não tem tópico, em texto.

local function Join(a, b)
    local hasA, hasB = type(a) == "string" and a ~= "", type(b) == "string" and b ~= ""
    if hasA and hasB then return a .. "  ·  " .. b end
    return hasA and a or (hasB and b or nil)
end

--- Tópicos da coluna da direita, na ordem; cada tipo de origem vira cartões { name, giver (linha de baixo), done }.
local TOPICS = {
    { kind = "quest", title = L["Quest"] },
    { kind = "original", title = L["Original item"] },
    { kind = "vendor", title = L["Vendor"] },
    { kind = "drop", title = L["Drop"] },
    { kind = "worldDrop", title = L["World drop"] },
    { kind = "object", title = L["Container"] },
    { kind = "craft", title = L["Crafted"] },
    { kind = "looted", title = L["Looted"] },
}

local CARDS = {
    quest = function(e)
        return { { name = e.questName or ("#" .. tostring(e.questID)), giver = e.giver, done = QuestDone(e.questID),
            questID = type(e.questID) == "number" and e.questID or nil } }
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
            if from.kind ~= "craft" then below[#below + 1] = Describe(from) end
        end
        return { { name = e.recipeName or ("#" .. tostring(e.recipeID)), giver = table.concat(below, "\n") } }
    end,
    looted = function(e) return { { name = e.who, giver = e.place } } end,
    -- Item original: o nome e, embaixo, de onde ele vem (uma linha por origem)
    original = function(e)
        local below = {}
        for _, from in ipairs(e.from or {}) do below[#below + 1] = Describe(from) end
        return { { name = e.name or ("#" .. tostring(e.itemID)), giver = #below > 0 and table.concat(below, "\n") or nil } }
    end,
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
        local text = Describe(entry)
        local status
        if showChains and entry.kind == "quest" then
            local okChain, result = pcall(ns.GearQuestChain.Status, ns.GearQuestChain, entry.questID, entry.questName)
            status = okChain and result or nil
        end
        if status then
            local steps = {}
            for i, step in ipairs(status.steps) do
                steps[i] = { index = i, name = StepName(step), giver = step.giver, done = step.done == true,
                    next = i == status.nextIndex, questID = type(step.id) == "number" and step.id or nil }
            end
            -- Caixas: uma por ramo (começa onde o passo não depende do anterior), com o nome do 1º passo;
            -- a quest do item (o último passo) fica fora das caixas
            local groups = {}
            for i = 1, #steps - 1 do
                local group = groups[#groups]
                if not group or status.steps[i].follows ~= true then
                    group = { key = entry.questID .. ":" .. tostring(status.steps[i].id), title = steps[i].name,
                        steps = {}, done = 0 }
                    groups[#groups + 1] = group
                end
                group.steps[#group.steps + 1] = steps[i]
                if steps[i].done then group.done = group.done + 1 end
                if steps[i].next then group.hasNext = true end
            end
            chains[#chains + 1] = { title = text or entry.questName,
                summary = status.nextIndex and string.format(L["Chain: %d of %d done"], status.done, status.total)
                    or string.format(L["Chain complete (%d steps)"], status.total),
                steps = steps, groups = groups, final = steps[#steps] }
        elseif CARDS[entry.kind] then
            local okCards, cards = pcall(CARDS[entry.kind], entry)
            if okCards and type(cards) == "table" then
                local list = byKind[entry.kind] or {}
                byKind[entry.kind] = list
                for _, card in ipairs(cards) do
                    if card.name then
                        card.plain = true
                        -- Veio de uma caixa: "Dentro de: caixa" na última linha do cartão
                        if entry.via then
                            local inside = string.format(L["Inside: %s"], entry.via)
                            card.giver = card.giver and (card.giver .. "\n" .. inside) or inside
                        end
                        list[#list + 1] = card
                    end
                end
            end
        elseif text then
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
