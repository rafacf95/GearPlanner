-- ============================================================
--  Config.lua
--  Configuração persistente (SavedVariables GearPlannerDB) com valores
--  padrão e notificação de mudanças (Observer, via ns.Bus).
--  Responsabilidade única: ler/gravar configuração. Não conhece UI.
--  As opções ficam em "gear.*" (mesmos caminhos do WowUtilities, de onde
--  o planejador veio).
-- ============================================================

local _, ns = ...

local Config = {}
ns.Config = Config

local DEFAULTS = {
    gear = {
        enabled         = true, -- planejador ligado
        characterButton = true, -- aba "Planejador" na janela de personagem (sem ela: janela própria)
        sourceJournal   = true, -- origem pelo addon ForeverDungeonJournal (se instalado)
        sourceQuestie   = true, -- origem pelo Questie (se instalado)
        sourceBuiltin   = true, -- origem pela base embutida (Data/: QuestieDB + EG Link Forever)
        sourceLearned   = true, -- origem aprendida jogando (saques e quests)
        showChains      = true, -- chain de quests até a quest que dá o item
    },
    ui = {}, -- ui.gearWindow: posição da janela própria
    -- Planos (gearPlans), banco lembrado (gearBank) e origens aprendidas (gearLearned) ficam
    -- fora de DEFAULTS: restaurar o padrão não os apaga
}

local function DeepCopy(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for k, v in pairs(value) do copy[k] = DeepCopy(v) end
    return copy
end

--- Completa `target` com o que faltar de `defaults` (sem sobrescrever).
local function FillDefaults(target, defaults)
    for k, v in pairs(defaults) do
        if target[k] == nil then
            target[k] = DeepCopy(v)
        elseif type(v) == "table" and type(target[k]) == "table" then
            FillDefaults(target[k], v)
        end
    end
end

local function Walk(root, path)
    local node = root
    for key in path:gmatch("[^%.]+") do
        if type(node) ~= "table" then return nil end
        node = node[key]
    end
    return node
end

function Config:Init()
    GearPlannerDB = GearPlannerDB or {}
    ns.db = GearPlannerDB
    FillDefaults(ns.db, DEFAULTS)
end

--- Valor padrão de um caminho ("gear.enabled").
function Config:Default(path)
    return DeepCopy(Walk(DEFAULTS, path))
end

--- Valor atual; antes do Init devolve o padrão.
function Config:Get(path)
    local value = ns.db and Walk(ns.db, path)
    if value == nil then value = Walk(DEFAULTS, path) end
    return value
end

function Config:Set(path, value)
    if not ns.db then return end
    local node = ns.db
    local keys = {}
    for key in path:gmatch("[^%.]+") do keys[#keys + 1] = key end
    local last = table.remove(keys)
    for _, key in ipairs(keys) do
        if type(node[key]) ~= "table" then node[key] = {} end
        node = node[key]
    end
    if node[last] == value then return end
    node[last] = value
    ns.Bus:Fire("CONFIG_CHANGED", path, value)
end

--- Restaura uma seção inteira ("gear") para o padrão.
function Config:ResetSection(section)
    if not ns.db or DEFAULTS[section] == nil then return end
    ns.db[section] = DeepCopy(DEFAULTS[section])
    ns.Bus:Fire("CONFIG_CHANGED", section, nil)
end
