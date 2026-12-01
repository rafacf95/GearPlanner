-- ============================================================
--  GearPlan.lua
--  Planos de equipamento, por personagem: vários planos com nome, cada
--  um com um item por espaço. Guardados em ns.db.gearPlans[personagem]
--  (fora das opções, para restaurar o padrão nunca apagar um plano).
--    { active = 1, plans = { { name = "BiS", items = { [slot] = { id, link, equipLoc, note,
--      enchant (nº do encantamento), enchantSpell (feitiço escolhido, para a origem) } } } } }
--  Place() aplica a regra de encaixe (GearSlots) e a das duas mãos.
--  Avisa as mudanças no Bus (GEAR_PLAN_CHANGED). Não conhece a janela.
-- ============================================================

local _, ns = ...
local L = ns.L

local Plan = {}
ns.GearPlan = Plan

local Slots = ns.GearSlots

--- "Nome-Reino" do personagem atual.
function Plan.CharacterKey()
    local name, realm = ns.SafeCall(UnitFullName, "player")
    if not realm or realm == "" then
        local fn = rawget(_G, "GetRealmName")
        realm = type(fn) == "function" and ns.SafeCall(fn) or nil
    end
    return tostring(name or "?") .. "-" .. tostring(realm or "?")
end

local function NewPlan(name)
    return { name = name, items = {} }
end

local function Changed()
    ns.Bus:Fire("GEAR_PLAN_CHANGED")
end

--- Registro do personagem (criado com o plano "BiS" na primeira vez).
function Plan:Character()
    if not ns.db then return nil end
    ns.db.gearPlans = ns.db.gearPlans or {}
    local key = Plan.CharacterKey()
    local record = ns.db.gearPlans[key]
    if type(record) ~= "table" or type(record.plans) ~= "table" or #record.plans == 0 then
        record = { active = 1, plans = { NewPlan(L["BiS"]) } }
        ns.db.gearPlans[key] = record
    end
    if type(record.active) ~= "number" or not record.plans[record.active] then record.active = 1 end
    return record
end

function Plan:Plans()
    local record = self:Character()
    return record and record.plans or {}
end

function Plan:ActiveIndex()
    local record = self:Character()
    return record and record.active or 1
end

function Plan:Active()
    local record = self:Character()
    return record and record.plans[record.active]
end

function Plan:Select(index)
    local record = self:Character()
    if not record or not record.plans[index] or record.active == index then return false end
    record.active = index
    Changed()
    return true
end

local function CleanName(name)
    name = type(name) == "string" and name:match("^%s*(.-)%s*$") or ""
    if name == "" then return nil end
    return name:sub(1, 40)
end

--- Cria um plano vazio e o seleciona. Devolve o índice (nil se o nome for vazio).
function Plan:Create(name)
    local record = self:Character()
    name = CleanName(name)
    if not record or not name then return nil end
    record.plans[#record.plans + 1] = NewPlan(name)
    record.active = #record.plans
    Changed()
    return record.active
end

function Plan:Rename(index, name)
    local record = self:Character()
    name = CleanName(name)
    local plan = record and record.plans[index]
    if not plan or not name then return false end
    plan.name = name
    Changed()
    return true
end

--- Apaga um plano; o último nunca é apagado (sobra pelo menos um).
function Plan:Delete(index)
    local record = self:Character()
    if not record or not record.plans[index] or #record.plans <= 1 then return false end
    table.remove(record.plans, index)
    if record.active > #record.plans then record.active = #record.plans end
    if record.active > index then record.active = record.active - 1 end
    Changed()
    return true
end

function Plan:Get(slotID)
    local plan = self:Active()
    return plan and plan.items[slotID]
end

function Plan:Clear(slotID)
    local plan = self:Active()
    if not plan or plan.items[slotID] == nil then return false end
    plan.items[slotID] = nil
    Changed()
    return true
end

--- Nota do jogador no espaço (texto livre; vazio apaga). Só em espaço com item.
function Plan:SetNote(slotID, text)
    local entry = self:Get(slotID)
    if not entry then return false end
    text = type(text) == "string" and text:match("^%s*(.-)%s*$") or ""
    entry.note = text ~= "" and text:sub(1, 200) or nil
    Changed()
    return true
end

--- Encantamento do espaço (nº do encantamento e o feitiço escolhido; nil apaga). Só em espaço com item.
function Plan:SetEnchant(slotID, enchantID, spellID)
    local entry = self:Get(slotID)
    if not entry then return false end
    entry.enchant = type(enchantID) == "number" and enchantID or nil
    entry.enchantSpell = entry.enchant and type(spellID) == "number" and spellID or nil
    Changed()
    return true
end

--- Espaço para o item: o pedido (se couber) ou o primeiro livre entre os aceitos.
--- Devolve slotID ou nil, motivo ("notEquipment" | "wrongSlot").
function Plan:ChooseSlot(equipLoc, preferred)
    local candidates = Slots:Candidates(equipLoc)
    if #candidates == 0 then return nil, "notEquipment" end
    if preferred then
        if Slots:Fits(equipLoc, preferred) then return preferred end
        return nil, "wrongSlot"
    end
    local plan = self:Active()
    for _, id in ipairs(candidates) do
        if not (plan and plan.items[id]) then return id end
    end
    return candidates[1]
end

--- Põe o item no plano ativo. item = { id, link, equipLoc }.
--- Arma de duas mãos limpa a mão secundária; algo na secundária tira a de duas mãos.
--- Devolve slotID ou nil, motivo.
function Plan:Place(item, preferred)
    local plan = self:Active()
    if not plan or type(item) ~= "table" or type(item.id) ~= "number" then return nil, "notFound" end
    local slot, reason = self:ChooseSlot(item.equipLoc, preferred)
    if not slot then return nil, reason end
    -- Trocar o item do espaço mantém o encantamento escolhido
    local old = plan.items[slot]
    plan.items[slot] = { id = item.id, link = item.link, equipLoc = item.equipLoc,
        enchant = old and old.enchant, enchantSpell = old and old.enchantSpell }
    if slot == Slots.MAIN_HAND and Slots:IsTwoHand(item.equipLoc) then
        plan.items[Slots.OFF_HAND] = nil
    elseif slot == Slots.OFF_HAND then
        local main = plan.items[Slots.MAIN_HAND]
        if main and Slots:IsTwoHand(main.equipLoc) then plan.items[Slots.MAIN_HAND] = nil end
    end
    Changed()
    return slot
end
