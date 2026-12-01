-- ============================================================
--  GearSlots.lua
--  Espaços do planejador de equipamento (os da janela de personagem,
--  sem camisa e tabardo) e a regra de encaixe: em que espaços cada tipo
--  de item (equipLoc) pode entrar.
--  Responsabilidade única: dados e regras dos espaços. Não guarda planos
--  nem conhece a janela.
-- ============================================================

local _, ns = ...
local L = ns.L

local Slots = {}
ns.GearSlots = Slots

-- id = slot de inventário; frame = nome usado por GetInventorySlotInfo (ícone vazio)
local LIST = {
    { id = 1,  column = "left",   frame = "HeadSlot",          label = L["Head"] },
    { id = 2,  column = "left",   frame = "NeckSlot",          label = L["Neck"] },
    { id = 3,  column = "left",   frame = "ShoulderSlot",      label = L["Shoulders"] },
    { id = 15, column = "left",   frame = "BackSlot",          label = L["Back"] },
    { id = 5,  column = "left",   frame = "ChestSlot",         label = L["Chest"] },
    { id = 9,  column = "left",   frame = "WristSlot",         label = L["Wrists"] },
    { id = 10, column = "right",  frame = "HandsSlot",         label = L["Hands"] },
    { id = 6,  column = "right",  frame = "WaistSlot",         label = L["Waist"] },
    { id = 7,  column = "right",  frame = "LegsSlot",          label = L["Legs"] },
    { id = 8,  column = "right",  frame = "FeetSlot",          label = L["Feet"] },
    { id = 11, column = "right",  frame = "Finger0Slot",       label = L["Ring 1"] },
    { id = 12, column = "right",  frame = "Finger1Slot",       label = L["Ring 2"] },
    { id = 13, column = "right",  frame = "Trinket0Slot",      label = L["Trinket 1"] },
    { id = 14, column = "right",  frame = "Trinket1Slot",      label = L["Trinket 2"] },
    { id = 16, column = "bottom", frame = "MainHandSlot",      label = L["Main hand"] },
    { id = 17, column = "bottom", frame = "SecondaryHandSlot", label = L["Off hand"] },
    { id = 18, column = "bottom", frame = "RangedSlot",        label = L["Ranged"] },
}

local BY_ID = {}
for _, slot in ipairs(LIST) do BY_ID[slot.id] = slot end

Slots.MAIN_HAND, Slots.OFF_HAND = 16, 17

-- Tipo de item -> espaços aceitos, na ordem de preferência
local FITS = {
    INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CLOAK = { 15 },
    INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 },
    INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 },
    INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 },
    INVTYPE_WEAPON = { 16, 17 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 },
    INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 }, INVTYPE_HOLDABLE = { 17 },
    INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 }, INVTYPE_RELIC = { 18 },
}

--- Todos os espaços, na ordem da janela.
function Slots:All() return LIST end

--- Espaços de uma coluna ("left", "right", "bottom").
function Slots:Column(column)
    local out = {}
    for _, slot in ipairs(LIST) do
        if slot.column == column then out[#out + 1] = slot end
    end
    return out
end

function Slots:Get(id) return BY_ID[id] end

--- Espaços em que o tipo de item cabe (lista vazia = não é equipamento planejável).
function Slots:Candidates(equipLoc)
    return FITS[equipLoc] or {}
end

function Slots:Fits(equipLoc, slotID)
    for _, id in ipairs(self:Candidates(equipLoc)) do
        if id == slotID then return true end
    end
    return false
end

function Slots:IsTwoHand(equipLoc)
    return equipLoc == "INVTYPE_2HWEAPON"
end

--- Textura do espaço vazio (a mesma da janela de personagem), se o jogo informar.
function Slots:EmptyIcon(slotID)
    local slot = BY_ID[slotID]
    local fn = rawget(_G, "GetInventorySlotInfo")
    if not slot or type(fn) ~= "function" then return nil end
    local ok, _, texture = pcall(fn, slot.frame)
    return ok and texture or nil
end
