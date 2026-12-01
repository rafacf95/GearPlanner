-- ============================================================
--  GearOwnership.lua
--  Onde o jogador já tem um item: equipado, nas bolsas ou no banco.
--  O banco só pode ser lido aberto, então o conteúdo das abas do
--  personagem (bolsas 6..14 no Forever, ver /bis debug bank) é lembrado
--  da última vez que o banco foi aberto, por personagem, em
--  ns.db.gearBank[personagem] = { [itemID] = true }.
--  Avisa mudanças no Bus (GEAR_OWNERSHIP_CHANGED). Só lê.
-- ============================================================

local _, ns = ...

local Ownership = {}
ns.GearOwnership = Ownership

local BAG_FIRST, BAG_LAST = 0, 5    -- mochila, bolsas e a de reagentes
local BANK_FIRST, BANK_LAST = 6, 14 -- abas do banco do personagem
local INVENTORY_LAST = 19
local COALESCE_SECONDS = 0.2

local bankOpen, queued = false, false

local function Container(name)
    local api = rawget(_G, "C_Container")
    return type(api) == "table" and type(api[name]) == "function" and api[name] or nil
end

local function SlotItemID(bag, slot)
    local getID = Container("GetContainerItemID")
    if getID then
        local id = ns.SafeCall(getID, bag, slot)
        if id then return id end
    end
    local getInfo = Container("GetContainerItemInfo")
    local info = getInfo and ns.SafeCall(getInfo, bag, slot)
    if type(info) == "table" and info.itemID then return info.itemID end
    local getLink = Container("GetContainerItemLink")
    return getLink and ns.GearItems.IDFromLink(ns.SafeCall(getLink, bag, slot)) or nil
end

--- { [itemID] = true } das bolsas de first a last.
local function ScanBags(first, last)
    local found = {}
    local numSlots = Container("GetContainerNumSlots")
    if not numSlots then return found end
    for bag = first, last do
        local count = ns.SafeCall(numSlots, bag)
        for slot = 1, type(count) == "number" and count or 0 do
            local id = SlotItemID(bag, slot)
            if id then found[id] = true end
        end
    end
    return found
end

--- Banco lembrado do personagem, ou nil se ainda não foi visto (não cria nada).
local function BankStore()
    local all = ns.db and ns.db.gearBank
    return type(all) == "table" and all[ns.GearPlan.CharacterKey()] or nil
end

function Ownership:IsEquipped(id)
    for slot = 1, INVENTORY_LAST do
        local equipped = ns.SafeCall(GetInventoryItemID, "player", slot)
        if equipped == id then return true end
    end
    return false
end

function Ownership:InBags(id)
    return ScanBags(BAG_FIRST, BAG_LAST)[id] == true
end

function Ownership:InBank(id)
    local store = BankStore()
    return store ~= nil and store[id] == true
end

--- "equipped" | "bags" | "bank" | nil.
function Ownership:Where(id)
    if type(id) ~= "number" then return nil end
    if self:IsEquipped(id) then return "equipped" end
    if self:InBags(id) then return "bags" end
    if self:InBank(id) then return "bank" end
    return nil
end

--- O banco já foi visto neste personagem?
function Ownership:BankKnown()
    return ns.db ~= nil and type(ns.db.gearBank) == "table" and ns.db.gearBank[ns.GearPlan.CharacterKey()] ~= nil
end

--- Relê as abas do banco (só com ele aberto).
function Ownership:RememberBank()
    if not bankOpen or not ns.db then return false end
    ns.db.gearBank = ns.db.gearBank or {}
    ns.db.gearBank[ns.GearPlan.CharacterKey()] = ScanBags(BANK_FIRST, BANK_LAST)
    return true
end

local function Notify()
    queued = false
    if bankOpen then Ownership:RememberBank() end
    ns.Bus:Fire("GEAR_OWNERSHIP_CHANGED")
end

local function Queue()
    if queued then return end
    queued = true
    if C_Timer and C_Timer.After then C_Timer.After(COALESCE_SECONDS, Notify) else Notify() end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
    if event == "BANKFRAME_OPENED" then
        bankOpen = true
    elseif event == "BANKFRAME_CLOSED" then
        -- Não relê ao fechar: o conteúdo pode já ter sumido e apagaria o que foi lembrado
        bankOpen = false
        return
    end
    Queue()
end)

ns.Bus:Subscribe("READY", function()
    for _, event in ipairs({ "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED",
        "BANK_TABS_CHANGED", "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED" }) do
        pcall(events.RegisterEvent, events, event)
    end
end)
