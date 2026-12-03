-- ============================================================
--  SourceBuiltin.lua
--  Fonte de origem embutida no addon (Data/*.lua, gerados por
--  tools/extract_data.py a partir do QuestieDB e do EG Link Forever).
--  Funciona sem nenhum addon de dados. Mesmo contrato das outras fontes:
--  :Available(), :Lookup(itemID) -> lista de entradas.
--    D.items[id] = "d<npc>[:chance],w<n>,o<objeto>,v<npc>,q<quest>,r<receita>,c<caixa>"
--                  (c = vem dentro de uma caixa: as origens dela, com via = nome da caixa);
--                  (~q = só do Questie, ~e = só do EG);
--    D.npcs[id] = { nome, área, 1 se boss, facção amiga ("A"/"H"/"") };
--    D.quests[id] = { nome, quem recebe,
--    raças, classes, passo anterior (número, {a,b} = todas ou {a,b,any=true} =
--    uma delas), quem inicia }; D.objects, D.recipes[id] =
--    { subclasse (profissão), nome }, D.zones[área] = dungeon, D.l10n (ptBR).
--  Com o Questie ligado e instalado, as origens marcadas ~q ficam de fora
--  (o Questie já as mostra ao vivo); as do EG continuam.
--  Boss numa dungeon vira cartão no planejador (sem retrato: ícone genérico).
--  Vendedores e drops de NPC amigo só da outra facção ficam de fora (até
--  MAX_VENDORS vendedores da facção do jogador por item).
-- ============================================================

local _, ns = ...

local Source = { key = "builtin" }
ns.GearSourceBuiltin = Source

local parsed = {} -- [itemID] = { tokens }
local MAX_VENDORS = 3
local FACTION = { A = "Alliance", H = "Horde" }

--- NPC amigo só da outra facção (vendedor de Ironforge para um jogador da Horda)?
local function OtherFaction(npc)
    local faction = FACTION[npc[4]]
    if not faction then return false end
    local mine = ns.SafeCall(UnitFactionGroup, "player")
    return type(mine) == "string" and mine ~= faction
end

--- O NPC da base é amigo só da outra facção? (treinadores de encantamento, por exemplo)
function Source:IsOtherFaction(npcID)
    local D = ns.GearData
    local npc = type(D) == "table" and type(D.npcs) == "table" and D.npcs[npcID]
    return npc ~= nil and OtherFaction(npc)
end

--- Lugar do NPC (nome da área), para os cartões.
function Source:NpcPlace(npcID)
    local D = ns.GearData
    local npc = type(D) == "table" and type(D.npcs) == "table" and D.npcs[npcID]
    return npc and self:ZoneName(npc[2]) or nil
end

local function Data()
    local d = ns.GearData
    if type(d) == "table" and type(d.items) == "table" then return d end
end

function Source:Available()
    return ns.Config:Get("gear.sourceBuiltin") == true and Data() ~= nil
end

--- Esquece o que foi lido (os dados mudaram ou para os testes).
function Source:Reset() parsed = {} end

local function SkipQuestie()
    return ns.Config:Get("gear.sourceQuestie") == true and ns.GearSourceQuestie:Available()
end

local function Tokens(D, id)
    if parsed[id] then return parsed[id] end
    local list = {}
    local text = D.items[id]
    if type(text) == "string" then
        for token in text:gmatch("[^,]+") do
            local kind, ident, rest = token:match("^(%a)(%d+)(.*)$")
            if kind then
                list[#list + 1] = { kind = kind, id = tonumber(ident), chance = rest:match("^:([%d%.]+)"),
                    tag = rest:match("~(%a)$") }
            end
        end
    end
    parsed[id] = list
    return list
end

-- ----------------------------------------------------------------
-- Nomes (tradução embutida > nome em inglês)
-- ----------------------------------------------------------------

local function Translated(D, kind, id)
    local l10n = type(D.l10n) == "table" and D.l10n[kind]
    return type(l10n) == "table" and l10n[id] or nil
end

function Source:NpcName(id)
    local D = Data()
    local npc = D and D.npcs and D.npcs[id]
    if not npc then return nil end
    return Translated(D, "npcs", id) or npc[1]
end

function Source:QuestName(id)
    local D = Data()
    local quest = D and D.quests and D.quests[id]
    if not quest then return nil end
    return Translated(D, "quests", id) or (quest[1] ~= "" and quest[1] or nil)
end

function Source:ObjectName(id)
    local D = Data()
    local name = D and D.objects and D.objects[id]
    if not name then return nil end
    return Translated(D, "objects", id) or name
end

--- Nome da caixa (item que se abre): o do jogo (cache) > o traduzido > o em inglês.
function Source:ContainerName(id)
    local D = Data()
    local name = D and D.containers and D.containers[id]
    if not name then return nil end
    local item = rawget(_G, "C_Item")
    if type(item) == "table" and type(item.GetItemNameByID) == "function" then
        local cached = ns.SafeCall(item.GetItemNameByID, id)
        if type(cached) == "string" and cached ~= "" then return cached end
    end
    return Translated(D, "containers", id) or (name ~= "" and name or ("#" .. id))
end

--- Nome da área: o do cliente (traduzido) ou o da tabela de dungeons.
function Source:ZoneName(area)
    if type(area) ~= "number" or area <= 0 then return nil end
    local map = rawget(_G, "C_Map")
    if type(map) == "table" and type(map.GetAreaInfo) == "function" then
        local name = ns.SafeCall(map.GetAreaInfo, area)
        if type(name) == "string" and name ~= "" then return name end
    end
    local D = Data()
    return D and D.zones and D.zones[area] or nil
end

--- Nome da profissão da receita (subclasse do item de receita), traduzido pelo cliente.
local function ProfessionName(subClass)
    if type(subClass) ~= "number" or subClass <= 0 then return nil end
    local fn = rawget(_G, "GetItemSubClassInfo")
    local item = rawget(_G, "C_Item")
    if type(fn) ~= "function" and type(item) == "table" then fn = item.GetItemSubClassInfo end
    if type(fn) ~= "function" then return nil end
    local name = ns.SafeCall(fn, 9, subClass) -- 9 = receita
    return type(name) == "string" and name ~= "" and name or nil
end

local function RecipeName(D, id)
    local item = rawget(_G, "C_Item")
    if type(item) == "table" and type(item.GetItemInfo) == "function" then
        local name = ns.SafeCall(item.GetItemInfo, id)
        if type(name) == "string" and name ~= "" then return name end
    end
    local recipe = D.recipes and D.recipes[id]
    return recipe and recipe[2] or nil
end

-- ----------------------------------------------------------------
-- Consulta
-- ----------------------------------------------------------------

local function WithChance(name, chance)
    if not chance then return name end
    return string.format("%s (%s%%)", name, chance)
end

local function Entries(D, id, skip, depth)
    local out, dropZones, vendors = {}, {}, 0
    for _, token in ipairs(Tokens(D, id)) do
        if not (skip and token.tag == "q") then
            local kind, ident = token.kind, token.id
            if kind == "d" then
                local npc = D.npcs[ident]
                if npc and not OtherFaction(npc) then
                    local place = Source:ZoneName(npc[2])
                    if npc[3] == 1 and D.zones and D.zones[npc[2]] and place then
                        out[#out + 1] = { kind = "boss", place = place, who = WithChance(Source:NpcName(ident), token.chance),
                            npcIDs = { ident }, builtin = true }
                    else
                        local key = place or ""
                        local group = dropZones[key]
                        if not group then
                            group = { kind = "drop", place = place, npcs = {} }
                            dropZones[key] = group
                            out[#out + 1] = group
                        end
                        table.insert(group.npcs, { id = ident, name = Source:NpcName(ident), chance = token.chance })
                    end
                end
            elseif kind == "w" then
                out[#out + 1] = { kind = "worldDrop", count = ident }
            elseif kind == "o" then
                local name = Source:ObjectName(ident)
                if name then out[#out + 1] = { kind = "object", who = name } end
            elseif kind == "v" then
                local npc = D.npcs[ident]
                if npc and not OtherFaction(npc) and vendors < MAX_VENDORS then
                    vendors = vendors + 1
                    out[#out + 1] = { kind = "vendor", who = Source:NpcName(ident), place = Source:ZoneName(npc[2]) }
                end
            elseif kind == "q" then
                local quest = D.quests[ident]
                if quest then
                    -- 7º campo: equipamentos que a quest pede ("16691,16694"), para achar o item original
                    local required = {}
                    for item in tostring(quest[7] or ""):gmatch("%d+") do required[#required + 1] = tonumber(item) end
                    out[#out + 1] = { kind = "quest", questID = ident, questName = Source:QuestName(ident),
                        giver = quest[2] ~= 0 and Source:NpcName(quest[2]) or nil,
                        races = quest[3], classes = quest[4], required = required }
                end
            elseif kind == "r" and depth == 0 then
                local recipe = D.recipes and D.recipes[ident]
                out[#out + 1] = { kind = "craft", recipeID = ident, recipeName = RecipeName(D, ident),
                    profession = ProfessionName(recipe and recipe[1]), from = Entries(D, ident, skip, 1) }
            elseif kind == "c" and depth == 0 then
                -- Caixa que entrega o item ao abrir: as origens dela viram origens do item, com "Dentro de"
                local box = Source:ContainerName(ident)
                local inner = Entries(D, ident, skip, 1)
                if #inner == 0 and box then out[#out + 1] = { kind = "object", who = box } end
                for _, entry in ipairs(inner) do
                    entry.via = box
                    out[#out + 1] = entry
                end
            end
        end
    end
    return out
end

function Source:Lookup(id)
    local D = Data()
    if not D or type(id) ~= "number" or not ns.Config:Get("gear.sourceBuiltin") then return {} end
    return Entries(D, id, SkipQuestie(), 0)
end

-- ----------------------------------------------------------------
-- Chain (para GearQuestChain)
-- ----------------------------------------------------------------

--- Passos até questID pela base: { {id, name, giver, follows} } ou nil sem passos anteriores.
--- Campo 5 da quest: número (0 = nenhum), {a,b} = todas antes, {a,b,any=true} = uma delas;
--- no grupo, {{a,x},b} = a (ou a exclusiva x) e b.
function Source:ChainSteps(questID, questName)
    local D = Data()
    local quests = D and D.quests
    local row = quests and quests[questID]
    if not row then return nil end
    local function Giver(quest) return quest[6] and quest[6] ~= 0 and self:NpcName(quest[6]) or nil end
    return ns.GearQuestChain.Build(questID, questName or self:QuestName(questID), {
        prereqs = function(id)
            local quest = quests[id]
            local prev = quest and quest[5]
            -- Só os passos que a base conhece; membro {a,x} do grupo = uma das alternativas
            local ids = {}
            for _, p in ipairs(type(prev) == "table" and prev or { prev }) do
                if type(p) == "number" and p ~= 0 and quests[p] then
                    ids[#ids + 1] = p
                elseif type(p) == "table" then
                    local alts = {}
                    for _, x in ipairs(p) do
                        if type(x) == "number" and quests[x] then alts[#alts + 1] = x end
                    end
                    if #alts == 1 then ids[#ids + 1] = alts[1] elseif #alts > 1 then ids[#ids + 1] = alts end
                end
            end
            if #ids == 0 then return nil end
            if type(prev) == "table" and prev.any then return { any = ids } end
            return { all = ids }
        end,
        step = function(id) return { name = self:QuestName(id), giver = Giver(quests[id]) } end,
        fits = function(id) return ns.GearQuestChain.Fits(quests[id][3], quests[id][4]) end,
    })
end
