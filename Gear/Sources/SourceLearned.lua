-- ============================================================
--  SourceLearned.lua
--  Fonte de origem aprendida enquanto o jogador joga (funciona sem
--  addons de dados e cobre itens que eles não conhecem):
--  - janela de saque (LOOT_OPENED): item -> criatura e lugar;
--  - janela de quest no NPC (QUEST_DETAIL/QUEST_COMPLETE): recompensas;
--  - registro de quests (QUEST_LOG_UPDATE, agrupado): recompensas de
--    cada quest, lidas por GetQuestLogRewardInfo/ChoiceInfo(i, questID).
--  Só guarda equipamento (o que cabe num espaço do planejador), na conta
--  toda: ns.db.gearLearned[itemID] = { loot = { [chave] = { who, place } },
--  quests = { [questID] = nome } }. Opção gear.sourceLearned.
-- ============================================================

local _, ns = ...

local Source = { key = "learned" }
ns.GearSourceLearned = Source

local MAX_ENTRIES = 5      -- origens guardadas por item e por tipo
local SCAN_DELAY = 2       -- segundos para agrupar QUEST_LOG_UPDATE
local scanQueued = false

local function Enabled() return ns.Config:Get("gear.sourceLearned") == true end

function Source:Available() return Enabled() end

local function Store(id)
    if not ns.db then return nil end
    ns.db.gearLearned = ns.db.gearLearned or {}
    ns.db.gearLearned[id] = ns.db.gearLearned[id] or { loot = {}, quests = {} }
    return ns.db.gearLearned[id]
end

local function Count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function Changed() ns.Bus:Fire("GEAR_SOURCES_CHANGED") end

--- Só equipamento planejável entra.
local function IsGear(item)
    local equipLoc = ns.GearItems:Basic(item)
    return #ns.GearSlots:Candidates(equipLoc) > 0
end

function Source:RememberQuest(id, questID, questName)
    if type(id) ~= "number" or type(questID) ~= "number" or questID <= 0 or not IsGear(id) then return false end
    local store = Store(id)
    if not store or store.quests[questID] or Count(store.quests) >= MAX_ENTRIES then return false end
    store.quests[questID] = type(questName) == "string" and questName or ""
    Changed()
    return true
end

function Source:RememberLoot(id, who, place)
    if type(id) ~= "number" or type(who) ~= "string" or who == "" or not IsGear(id) then return false end
    local store = Store(id)
    local key = who .. "|" .. tostring(place or "")
    if not store or store.loot[key] or Count(store.loot) >= MAX_ENTRIES then return false end
    store.loot[key] = { who = who, place = place }
    Changed()
    return true
end

function Source:Lookup(id)
    if not Enabled() then return {} end
    local store = ns.db and ns.db.gearLearned and ns.db.gearLearned[id]
    if not store then return {} end
    local out = {}
    for questID, name in pairs(store.quests or {}) do
        out[#out + 1] = { kind = "quest", questID = questID, questName = name ~= "" and name or nil }
    end
    for _, loot in pairs(store.loot or {}) do
        out[#out + 1] = { kind = "looted", who = loot.who, place = loot.place }
    end
    table.sort(out, function(a, b) return tostring(a.questID or a.who) < tostring(b.questID or b.who) end)
    return out
end

-- ----------------------------------------------------------------
-- Coleta
-- ----------------------------------------------------------------

local function Call(name, ...)
    local fn = rawget(_G, name)
    if type(fn) ~= "function" then return nil end
    return ns.SafeCall(fn, ...)
end

--- Lugar do saque: nome da instância dentro de uma; senão a zona.
local function Place()
    local name, instanceType = Call("GetInstanceInfo")
    if instanceType and instanceType ~= "none" and type(name) == "string" then return name end
    local zone = Call("GetRealZoneText") or Call("GetZoneText")
    return type(zone) == "string" and zone ~= "" and zone or nil
end

local function OnLoot()
    local count = Call("GetNumLootItems")
    if type(count) ~= "number" then return end
    local who, target = Call("UnitName", "target"), Call("UnitGUID", "target")
    local place = Place()
    for slot = 1, count do
        local id = ns.GearItems.IDFromLink(Call("GetLootSlotLink", slot))
        -- Só atribui à criatura do alvo quando o saque vem dela (mesmo GUID)
        local sourceGUID = Call("GetLootSourceInfo", slot)
        if id and who and target and sourceGUID == target then Source:RememberLoot(id, who, place) end
    end
end

local function OnQuestWindow()
    local questID = Call("GetQuestID")
    local title = Call("GetTitleText")
    for _, kind in ipairs({ "choice", "reward" }) do
        local n = Call(kind == "choice" and "GetNumQuestChoices" or "GetNumQuestRewards")
        for i = 1, type(n) == "number" and n or 0 do
            local id = ns.GearItems.IDFromLink(Call("GetQuestItemLink", kind, i))
            if id then Source:RememberQuest(id, questID, title) end
        end
    end
end

--- Recompensas das quests do registro (o 6º valor de Reward/ChoiceInfo é o itemID).
function Source:ScanQuestLog()
    scanQueued = false
    if not Enabled() then return end
    local log = rawget(_G, "C_QuestLog")
    if type(log) ~= "table" or type(log.GetNumQuestLogEntries) ~= "function" then return end
    local entries = ns.SafeCall(log.GetNumQuestLogEntries)
    for i = 1, type(entries) == "number" and entries or 0 do
        local info = ns.SafeCall(log.GetInfo, i)
        if type(info) == "table" and not info.isHeader and info.questID then
            local qid = info.questID
            for _, kind in ipairs({ { "GetNumQuestLogRewards", "GetQuestLogRewardInfo" },
                                    { "GetNumQuestLogChoices", "GetQuestLogChoiceInfo" } }) do
                local n = Call(kind[1], qid, true)
                for r = 1, type(n) == "number" and n or 0 do
                    local itemID = select(6, Call(kind[2], r, qid))
                    if type(itemID) == "number" then self:RememberQuest(itemID, qid, info.title) end
                end
            end
        end
    end
end

local function QueueScan()
    if scanQueued then return end
    scanQueued = true
    if C_Timer and C_Timer.After then
        C_Timer.After(SCAN_DELAY, function() Source:ScanQuestLog() end)
    else
        Source:ScanQuestLog()
    end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
    if not Enabled() then return end
    if event == "LOOT_OPENED" then pcall(OnLoot)
    elseif event == "QUEST_DETAIL" or event == "QUEST_COMPLETE" then pcall(OnQuestWindow)
    elseif event == "QUEST_LOG_UPDATE" then QueueScan() end
end)

ns.Bus:Subscribe("READY", function()
    for _, event in ipairs({ "LOOT_OPENED", "QUEST_DETAIL", "QUEST_COMPLETE", "QUEST_LOG_UPDATE" }) do
        pcall(events.RegisterEvent, events, event)
    end
end)
