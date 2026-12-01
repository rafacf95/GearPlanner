-- ============================================================
--  GearEnchants.lua
--  Encantamentos do planejador, da base embutida (Data/Enchants.lua, das
--  tabelas do cliente do Forever; ver tools/enchants.py):
--    D.enchants[nº] = { efeito, "ITEM_MOD_*=valor,..." }
--    D.enchantOptions = { { feitiço, nº, "espaços", nome, "origens" } }
--      origens: p<profissão>[:<nível>], t<treinador>, f<receita>, u<item que aplica>, q<quest>
--    D.enchantItems[itemID] = nome; D.l10n.enchants / enchantItems (ptBR).
--  Espaços com encantamento: cabeça, pescoço, capa, peito, pulsos, mãos,
--  pernas, pés, mão principal, mão secundária (arma, escudo, item
--  de mão secundária) e longo alcance (miras). Cada opção guarda a classe e
--  as máscaras de inventário/subclasse do item que aceita: a lista mostra só
--  o que serve para o item planejado. Sem interface: lista, busca, atributos e a
--  origem (no formato de GearItemSources:Detail, para GearSourceView).
-- ============================================================

local _, ns = ...
local L = ns.L

local Enchants = {}
ns.GearEnchants = Enchants

-- Cintura (6) sem encantamento (pedido do usuário; os "Tinker" de Engenharia ficam de fora)
local SLOTS = { [1] = true, [2] = true, [3] = true, [15] = true, [5] = true, [9] = true, [10] = true, [7] = true,
                [8] = true, [16] = true, [17] = true, [18] = true }
-- Tipo de equipamento -> bit da máscara de inventário das tabelas do cliente
local INVTYPE = { INVTYPE_HEAD = 1, INVTYPE_NECK = 2, INVTYPE_SHOULDER = 3, INVTYPE_BODY = 4, INVTYPE_CHEST = 5,
    INVTYPE_WAIST = 6, INVTYPE_LEGS = 7, INVTYPE_FEET = 8, INVTYPE_WRIST = 9, INVTYPE_HAND = 10, INVTYPE_FINGER = 11,
    INVTYPE_TRINKET = 12, INVTYPE_WEAPON = 13, INVTYPE_SHIELD = 14, INVTYPE_RANGED = 15, INVTYPE_CLOAK = 16,
    INVTYPE_2HWEAPON = 17, INVTYPE_TABARD = 19, INVTYPE_ROBE = 20, INVTYPE_WEAPONMAINHAND = 21,
    INVTYPE_WEAPONOFFHAND = 22, INVTYPE_HOLDABLE = 23, INVTYPE_THROWN = 25, INVTYPE_RANGEDRIGHT = 26 }

local function HasBit(mask, bit)
    return math.floor(mask / 2 ^ bit) % 2 == 1
end

--- A opção serve para o item? (classe, tipo de inventário e subclasse; item desconhecido = serve)
local function Fits(option, itemID)
    if not itemID or not option.class or option.class < 0 then return true end
    local equipLoc, _, classID, subClassID = ns.GearItems:Basic(itemID)
    if type(classID) ~= "number" then return true end
    if classID ~= option.class then return false end
    local inv = INVTYPE[equipLoc]
    if option.inv > 0 and inv and not HasBit(option.inv, inv) then return false end
    if option.sub > 0 and type(subClassID) == "number" and not HasBit(option.sub, subClassID) then return false end
    return true
end
local DEFAULT_ICON = "Interface\\Icons\\Trade_Engraving"
local PROFESSIONS = { [333] = L["Enchanting"], [202] = L["Engineering"], [165] = L["Leatherworking"],
                      [164] = L["Blacksmithing"], [197] = L["Tailoring"] }

local bySlot -- [espaço] = { opções }

local function Data()
    local d = ns.GearData
    if type(d) == "table" and type(d.enchantOptions) == "table" and type(d.enchants) == "table" then return d end
end

--- O espaço aceita encantamento?
function Enchants:HasSlot(slotID) return SLOTS[slotID] == true end

--- Esquece o índice (a base mudou ou para os testes).
function Enchants:Reset() bySlot = nil end

local function Build()
    bySlot = {}
    local D = Data()
    if not D then return end
    for _, row in ipairs(D.enchantOptions) do
        local option = { spell = row[1], enchant = row[2], label = row[4], sources = {},
            class = row[6], inv = row[7] or 0, sub = row[8] or 0 }
        for token in tostring(row[5] or ""):gmatch("[^,]+") do option.sources[#option.sources + 1] = token end
        for slot in tostring(row[3] or ""):gmatch("%d+") do
            slot = tonumber(slot)
            bySlot[slot] = bySlot[slot] or {}
            table.insert(bySlot[slot], option)
        end
    end
end

local function Translated(kind, id)
    local D = Data()
    local l10n = D and type(D.l10n) == "table" and D.l10n[kind]
    return type(l10n) == "table" and l10n[id] or nil
end

--- Efeito do encantamento ("Agilidade +7").
function Enchants:Effect(enchantID)
    local D = Data()
    local row = D and D.enchants[enchantID]
    return Translated("enchants", enchantID) or (row and row[1]) or ("#" .. tostring(enchantID))
end

--- Atributos do encantamento: { [ITEM_MOD_*] = valor }.
function Enchants:Stats(enchantID)
    local D = Data()
    local row = D and D.enchants[enchantID]
    local stats = {}
    for key, value in tostring(row and row[2] or ""):gmatch("([%w_]+)=(%-?%d+)") do stats[key] = tonumber(value) end
    return stats
end

local function SpellApi(name, ...)
    local spell = rawget(_G, "C_Spell")
    if type(spell) ~= "table" or type(spell[name]) ~= "function" then return nil end
    return ns.SafeCall(spell[name], ...)
end

--- Nome da opção: o do feitiço no jogo (traduzido) ou o da base.
function Enchants:Label(option)
    local name = SpellApi("GetSpellName", option.spell)
    return type(name) == "string" and name ~= "" and name or option.label
end

function Enchants:Icon(option)
    local icon = SpellApi("GetSpellTexture", option.spell)
    return icon or DEFAULT_ICON
end

--- Opções do espaço, ordenadas pelo efeito (itemID = só as que servem para esse item).
function Enchants:Options(slotID, itemID)
    if not bySlot then Build() end
    local list = {}
    for _, option in ipairs(bySlot[slotID] or {}) do
        if Fits(option, itemID) then list[#list + 1] = option end
    end
    table.sort(list, function(a, b)
        local ea, eb = self:Effect(a.enchant), self:Effect(b.enchant)
        if ea ~= eb then return ea < eb end
        return a.spell < b.spell
    end)
    return list
end

--- Opções do espaço (que servem para itemID) com todas as palavras de `text` no efeito ou no nome
--- (vazio = todas).
function Enchants:Find(slotID, text, itemID)
    local words = {}
    for word in ns.GearSearch.Normalize(text or ""):gmatch("%S+") do words[#words + 1] = word end
    local out = {}
    for _, option in ipairs(self:Options(slotID, itemID)) do
        local haystack = ns.GearSearch.Normalize(self:Effect(option.enchant) .. " " .. self:Label(option)
            .. " " .. (option.label or ""))
        local ok = true
        for _, word in ipairs(words) do
            if not haystack:find(word, 1, true) then ok = false break end
        end
        if ok then out[#out + 1] = option end
    end
    return out
end

--- Feitiço de uma opção do espaço com esse encantamento (para planos importados).
function Enchants:SpellFor(slotID, enchantID)
    for _, option in ipairs(self:Options(slotID)) do
        if option.enchant == enchantID then return option.spell end
    end
end

--- A opção do espaço que usa o feitiço (planos importados do Wowhead guardam o feitiço).
function Enchants:BySpell(slotID, spellID)
    for _, option in ipairs(self:Options(slotID)) do
        if option.spell == spellID then return option end
    end
end

--- A opção escolhida (pelo feitiço; senão a primeira com o encantamento).
function Enchants:Option(slotID, enchantID, spellID)
    local fallback
    for _, option in ipairs(self:Options(slotID)) do
        if option.enchant == enchantID then
            if option.spell == spellID then return option end
            fallback = fallback or option
        end
    end
    return fallback
end

-- ----------------------------------------------------------------
-- Origem (para a coluna da direita)
-- ----------------------------------------------------------------

function Enchants:ProfessionName(skillLine)
    local ui = rawget(_G, "C_TradeSkillUI")
    if type(ui) == "table" and type(ui.GetTradeSkillDisplayName) == "function" then
        local name = ns.SafeCall(ui.GetTradeSkillDisplayName, skillLine)
        if type(name) == "string" and name ~= "" then return name end
    end
    return PROFESSIONS[skillLine] or ("#" .. tostring(skillLine))
end

local function ItemName(id)
    local item = rawget(_G, "C_Item")
    if type(item) == "table" and type(item.GetItemNameByID) == "function" then
        local name = ns.SafeCall(item.GetItemNameByID, id)
        if type(name) == "string" and name ~= "" then return name end
    end
    local D = Data()
    return Translated("enchantItems", id) or (D and D.enchantItems and D.enchantItems[id]) or ("#" .. id)
end

--- De onde vem: { dungeons = {}, chains = {}, topics = { { title, cards } }, lines = {} } (GearSourceView).
function Enchants:Detail(slotID, enchantID, spellID)
    local option = self:Option(slotID, enchantID, spellID)
    local detail = { dungeons = {}, chains = {}, topics = {}, lines = {}, external = true, builtin = true }
    if not option then return detail end
    local builtin = ns.GearSourceBuiltin
    local groups, order = {}, {}
    local function Card(title, card)
        if not groups[title] then
            groups[title] = {}
            order[#order + 1] = title
        end
        card.plain = true
        table.insert(groups[title], card)
    end
    local function Origins(itemID)
        local lines = ns.GearItemSources:Lines(itemID)
        return #lines > 0 and table.concat(lines, "\n") or nil
    end
    for _, token in ipairs(option.sources) do
        local kind, rest = token:sub(1, 1), token:sub(2)
        if kind == "p" then
            local skill, rank = rest:match("^(%d+):?(%d*)$")
            Card(L["Profession"], { name = self:ProfessionName(tonumber(skill)),
                giver = rank ~= "" and string.format(L["Skill %d"], tonumber(rank)) or nil })
        elseif kind == "t" then
            local npc = tonumber(rest)
            if not builtin:IsOtherFaction(npc) and builtin:NpcName(npc) then
                Card(L["Trainer"], { name = builtin:NpcName(npc), giver = builtin:NpcPlace(npc) })
            end
        elseif kind == "f" then
            Card(L["Formula"], { name = ItemName(tonumber(rest)), giver = Origins(tonumber(rest)) })
        elseif kind == "u" then
            Card(L["Item"], { name = ItemName(tonumber(rest)), giver = Origins(tonumber(rest)) })
        elseif kind == "q" then
            local quest = tonumber(rest)
            local D = Data()
            local row = D and D.quests and D.quests[quest]
            Card(L["Quest"], { name = builtin:QuestName(quest) or ("#" .. quest),
                giver = row and row[2] ~= 0 and builtin:NpcName(row[2]) or nil })
        end
    end
    for _, title in ipairs(order) do detail.topics[#detail.topics + 1] = { title = title, cards = groups[title] } end
    return detail
end

Enchants.DEFAULT_ICON = DEFAULT_ICON
