-- ============================================================
--  Migration.lua
--  Traz os dados do planejador que vivia dentro do WowUtilities
--  (WowUtilitiesDB, carregado antes por OptionalDeps) para o GearPlannerDB,
--  uma vez só, no READY (antes dos outros módulos: este arquivo vem logo
--  depois do Config no .toc).
--    - gearPlans: por personagem. Sem plano com itens aqui, o registro do
--      WowUtilities entra inteiro; senão os planos dele são acrescentados
--      (iguais são pulados; nome repetido ganha " (WowUtilities)");
--    - gearBank e gearLearned: só o que ainda não existe aqui;
--    - opções de origem e chains (gear.source*, gear.showChains) e a
--      posição da janela. gear.enabled e gear.characterButton não vêm:
--      no WowUtilities o planejador pode ter sido desligado justamente
--      para usar este addon.
--  Nada é apagado do WowUtilities. Sem o WowUtilities carregado não marca
--  como feito (tenta de novo quando ele estiver ativo).
-- ============================================================

local _, ns = ...
local L = ns.L

local Migration = {}
ns.Migration = Migration

local SOURCE = "WowUtilities"
local OPTIONS = { "sourceJournal", "sourceQuestie", "sourceLearned", "showChains" }

local function DeepCopy(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for k, v in pairs(value) do copy[k] = DeepCopy(v) end
    return copy
end

local function HasItems(plan)
    return type(plan) == "table" and type(plan.items) == "table" and next(plan.items) ~= nil
end

local function AnyItems(record)
    if type(record) ~= "table" or type(record.plans) ~= "table" then return false end
    for _, plan in ipairs(record.plans) do
        if HasItems(plan) then return true end
    end
    return false
end

--- Assinatura dos itens (espaço=id) para reconhecer um plano igual.
local function Signature(plan)
    local parts = {}
    for slot, entry in pairs(type(plan.items) == "table" and plan.items or {}) do
        parts[#parts + 1] = tostring(slot) .. "=" .. tostring(type(entry) == "table" and entry.id or "")
    end
    table.sort(parts)
    return table.concat(parts, ";")
end

--- Acrescenta os planos de `from` ao registro `into`. Devolve quantos entraram.
local function AppendPlans(into, from)
    local names, signatures = {}, {}
    for _, plan in ipairs(into.plans) do
        names[plan.name or ""] = true
        signatures[(plan.name or "") .. "|" .. Signature(plan)] = true
    end
    local added = 0
    for _, plan in ipairs(from.plans) do
        local name = plan.name or ""
        if HasItems(plan) and not signatures[name .. "|" .. Signature(plan)] then
            local copy = DeepCopy(plan)
            if names[name] then copy.name = name .. " (" .. SOURCE .. ")" end
            into.plans[#into.plans + 1] = copy
            names[copy.name] = true
            added = added + 1
        end
    end
    return added
end

local function MigratePlans(db, old)
    if type(old.gearPlans) ~= "table" then return 0 end
    db.gearPlans = type(db.gearPlans) == "table" and db.gearPlans or {}
    local count = 0
    for character, record in pairs(old.gearPlans) do
        if type(record) == "table" and type(record.plans) == "table" and AnyItems(record) then
            local mine = db.gearPlans[character]
            if not AnyItems(mine) then
                db.gearPlans[character] = DeepCopy(record)
                for _, plan in ipairs(record.plans) do
                    if HasItems(plan) then count = count + 1 end
                end
            else
                count = count + AppendPlans(mine, record)
            end
        end
    end
    return count
end

local function FillMissing(db, old, key)
    if type(old[key]) ~= "table" then return end
    db[key] = type(db[key]) == "table" and db[key] or {}
    for k, v in pairs(old[key]) do
        if db[key][k] == nil then db[key][k] = DeepCopy(v) end
    end
end

--- Faz a migração se ainda não foi feita. Devolve o número de planos trazidos, ou nil.
function Migration:Run()
    local db = ns.db
    if type(db) ~= "table" or db.migratedFrom then return nil end
    local old = rawget(_G, "WowUtilitiesDB")
    if type(old) ~= "table" then return nil end

    local plans = MigratePlans(db, old)
    FillMissing(db, old, "gearBank")
    FillMissing(db, old, "gearLearned")
    if type(old.gear) == "table" then
        for _, option in ipairs(OPTIONS) do
            if type(old.gear[option]) == "boolean" then db.gear[option] = old.gear[option] end
        end
    end
    local window = type(old.ui) == "table" and old.ui.gearWindow
    if type(window) == "table" and db.ui and not db.ui.gearWindow then db.ui.gearWindow = DeepCopy(window) end

    db.migratedFrom = SOURCE
    if plans > 0 then
        print("|cff66ccffGear Planner|r: " .. string.format(L["Brought %d plan(s) from the WowUtilities gear planner."], plans))
    end
    return plans
end

ns.Bus:Subscribe("READY", function() Migration:Run() end)
