-- ============================================================
--  GearStats.lua
--  Soma dos atributos dos itens do plano e comparação com o que o
--  jogador tem equipado (C_Item.GetItemStats; GetItemStats não existe no
--  Forever). O GetItemStats ignora encantamentos: os do plano (escolhidos
--  nos espaços pequenos) e os do equipado (nº no link do item) entram pela
--  base embutida (GearEnchants:Stats). Bônus de conjunto não entram (o
--  jogo não informa os valores). O dano por segundo da arma não
--  entra na soma: aparece à parte (mão principal + secundária).
--  Sem interface: Rows() devolve as linhas prontas para o painel.
-- ============================================================

local _, ns = ...

local Stats = {}
ns.GearStats = Stats

local DPS_KEY = "ITEM_MOD_DAMAGE_PER_SECOND_SHORT"

-- Ordem de exibição (o que não estiver aqui vem depois, em ordem alfabética)
local ORDER = {
    "ITEM_MOD_STRENGTH_SHORT", "ITEM_MOD_AGILITY_SHORT", "ITEM_MOD_STAMINA_SHORT", "ITEM_MOD_INTELLECT_SHORT",
    "ITEM_MOD_SPIRIT_SHORT", "RESISTANCE0_NAME", "ITEM_MOD_ATTACK_POWER_SHORT", "ITEM_MOD_SPELL_POWER_SHORT",
    "ITEM_MOD_HIT_RATING_SHORT", "ITEM_MOD_CRIT_RATING_SHORT", "ITEM_MOD_MANA_REGENERATION_SHORT",
    "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT", "ITEM_MOD_DODGE_RATING_SHORT", "ITEM_MOD_PARRY_RATING_SHORT",
    "ITEM_MOD_BLOCK_RATING_SHORT", "ITEM_MOD_BLOCK_VALUE_SHORT",
}
-- Atributos que o tooltip mostra em porcentagem ("Aumenta em 1% a chance de acerto crítico"). O
-- GetItemStats do Forever devolve o índice (rating), com conversão fixa (não depende do nível; tooltips do
-- stat_scan do EG Link: Frost Tiger Blade 14 = 1,0% de crítico, Twin Blades 200 = 20% de acerto, Smotts'
-- Compass 12 = 1% de esquiva, Fletcher's Gloves 15 = 1% de aparo, Steel Breastplate 10 = 2% de bloqueio,
-- Dwarven Tree Chopper 6 = 0,6% de perícia). Os encantamentos da base embutida já vêm em porcentagem
-- (1% = 1): entram na soma convertidos para índice. As chaves mágicas só aparecem nos encantamentos (o
-- Forever não tem índice mágico separado): 1 = 1%.
local RATING_PER_PERCENT = {
    ITEM_MOD_CRIT_RATING_SHORT = 14, ITEM_MOD_HIT_RATING_SHORT = 10, ITEM_MOD_DODGE_RATING_SHORT = 12,
    ITEM_MOD_PARRY_RATING_SHORT = 15, ITEM_MOD_BLOCK_RATING_SHORT = 5, ITEM_MOD_EXPERTISE_RATING_SHORT = 10,
    ITEM_MOD_SPELL_CRIT_RATING_SHORT = 1, ITEM_MOD_SPELL_HIT_RATING_SHORT = 1,
}
local RANK = {}
for i, key in ipairs(ORDER) do RANK[key] = i end

local function StatsOf(item)
    local api = rawget(_G, "C_Item")
    local fn = type(api) == "table" and api.GetItemStats or rawget(_G, "GetItemStats")
    if type(fn) ~= "function" or item == nil then return nil end
    local stats = ns.SafeCall(fn, item)
    return type(stats) == "table" and stats or nil
end

--- Atributos de um item pelo ID (sem encantamento).
function Stats:Of(id)
    if type(id) ~= "number" then return nil end
    return StatsOf("item:" .. id)
end

--- Soma de uma lista de itemIDs (+ encantamentos): { [chave] = valor }, dps (mão principal + secundária).
local function Sum(ids, weaponIDs, enchantIDs)
    local totals = {}
    for _, enchant in ipairs(enchantIDs or {}) do
        for key, value in pairs(ns.GearEnchants:Stats(enchant)) do
            totals[key] = (totals[key] or 0) + value * (RATING_PER_PERCENT[key] or 1)
        end
    end
    for _, id in ipairs(ids) do
        for key, value in pairs(Stats:Of(id) or {}) do
            if key ~= DPS_KEY and type(value) == "number" then totals[key] = (totals[key] or 0) + value end
        end
    end
    local dps = 0
    for _, id in ipairs(weaponIDs) do
        local value = (Stats:Of(id) or {})[DPS_KEY]
        if type(value) == "number" then dps = dps + value end
    end
    return totals, dps
end

local function IsWeaponSlot(slotID) return slotID == ns.GearSlots.MAIN_HAND or slotID == ns.GearSlots.OFF_HAND end

--- Totais do plano (ativo, se não for passado).
function Stats:PlanTotals(plan)
    plan = plan or ns.GearPlan:Active()
    local ids, weapons, enchants = {}, {}, {}
    for _, slot in ipairs(ns.GearSlots:All()) do
        local entry = plan and plan.items[slot.id]
        if entry then
            ids[#ids + 1] = entry.id
            if IsWeaponSlot(slot.id) then weapons[#weapons + 1] = entry.id end
            if entry.enchant then enchants[#enchants + 1] = entry.enchant end
        end
    end
    return Sum(ids, weapons, enchants)
end

--- Totais do que está equipado agora, nos mesmos espaços do planejador.
function Stats:EquippedTotals()
    local ids, weapons, enchants = {}, {}, {}
    for _, slot in ipairs(ns.GearSlots:All()) do
        local id = ns.SafeCall(GetInventoryItemID, "player", slot.id)
        if type(id) == "number" then
            ids[#ids + 1] = id
            if IsWeaponSlot(slot.id) then weapons[#weapons + 1] = id end
            -- Encantamento do item equipado: 2º campo do link ("item:<id>:<encantamento>")
            local link = ns.SafeCall(GetInventoryItemLink, "player", slot.id)
            local enchant = type(link) == "string" and tonumber(link:match("item:%d+:(%d+)"))
            if enchant and enchant > 0 then enchants[#enchants + 1] = enchant end
        end
    end
    return Sum(ids, weapons, enchants)
end

--- Nome do atributo no idioma do jogo (as chaves são as strings globais do cliente).
function Stats.Label(key)
    local text = rawget(_G, key)
    if type(text) == "string" and text ~= "" then return text end
    return (key:gsub("^ITEM_MOD_", ""):gsub("_SHORT$", ""):gsub("_", " "):lower())
end

--- O atributo é uma porcentagem (crítico, acerto, esquiva, aparo, bloqueio)?
function Stats.IsPercent(key) return RATING_PER_PERCENT[key] ~= nil end

--- Índice (como o jogo dá) -> porcentagem do tooltip; outros atributos ficam como estão.
function Stats.Display(key, value) return value / (RATING_PER_PERCENT[key] or 1) end

--- Linhas para o painel: { { key, label, plan, equipped, delta, percent } } (porcentagens já convertidas), mais dps do plano e do equipado.
function Stats:Rows(plan)
    local planTotals, planDPS = self:PlanTotals(plan)
    local equipped, equippedDPS = self:EquippedTotals()
    local keys, seen = {}, {}
    for _, source in ipairs({ planTotals, equipped }) do
        for key in pairs(source) do
            if not seen[key] then seen[key] = true; keys[#keys + 1] = key end
        end
    end
    table.sort(keys, function(a, b)
        local ra, rb = RANK[a] or 1000, RANK[b] or 1000
        if ra ~= rb then return ra < rb end
        return Stats.Label(a) < Stats.Label(b)
    end)
    local rows = {}
    for _, key in ipairs(keys) do
        local p, e = Stats.Display(key, planTotals[key] or 0), Stats.Display(key, equipped[key] or 0)
        rows[#rows + 1] = { key = key, label = Stats.Label(key), plan = p, equipped = e, delta = p - e,
                           percent = Stats.IsPercent(key) }
    end
    return rows, { plan = planDPS, equipped = equippedDPS, delta = planDPS - equippedDPS }
end
