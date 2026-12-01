-- ============================================================
--  DebugGear.lua
--  /bis debug gear                 relatório
--  /bis debug gear <id|link> ...   inclui esses itens na amostra
--  /bis debug gear q<questID>      examina a chain dessa quest
--  Diagnóstico para o futuro planejador de equipamento: o que o cliente
--  oferece para saber de onde vem um item. O Forever NÃO tem Diário de
--  Aventura (informado pelo usuário), então o relatório procura outras
--  fontes: lista de dungeons/raids do Localizador de Grupos (LFG),
--  coleção de aparências, tooltip do item, quests e questlines, busca de
--  APIs/globais por nome, dados de item, boneco 3D, addons de dados e o
--  Questie (lido em tempo de execução via QuestieLoader:ImportModule;
--  nenhum dado é copiado: drops, vendedores, quest anterior e seguinte).
--  ForeverDungeonJournal (addon externo com bosses, drops e trash): acha o
--  addon, descreve ForeverDungeonJournal_NS (funções, dados, DB por dungeon)
--  e procura os IDs dos itens da amostra nele, com os campos dos
--  ancestrais (loot -> boss -> dungeon). Não chama as funções dele.
--  Coleta enquanto o jogador joga (base da origem "aprendida"):
--  - janela de quest do NPC (QUEST_DETAIL/QUEST_COMPLETE): ID e recompensas;
--  - janela de saque (LOOT_OPENED): itens, criatura e instância;
--  - ENCOUNTER_START/ENCOUNTER_END: ID e nome do boss.
--  Só lê. Exceção sem efeito visível: cria um boneco 3D oculto.
--  Report monta as linhas (testável sem o jogo).
-- ============================================================

local _, ns = ...

local Gear = {}
ns.DebugGear = Gear

local Show = ns.Debug.Show

local MAX_DUNGEON_ID = 3000 -- IDs do LFG percorridos
local MAX_DUNGEONS = 120    -- linhas mostradas
local MAX_QUESTS = 8
local MAX_SNAPSHOTS = 5
local MAX_MATCHES = 80
local DEFAULT_SLOTS = { { 1, "head" }, { 5, "chest" }, { 11, "ring" }, { 13, "trinket" }, { 16, "main hand" } }
local SEARCH_TERMS = { "loot", "dungeon", "source", "drop", "encounter", "bestinslot", "bis" }

local API_CHECKS = {
    -- Dungeons e instância atual
    "GetLFGDungeonInfo", "GetNumRandomDungeons", "GetLFGRandomDungeonInfo", "GetLFDChoiceOrder",
    "GetLFGDungeonEncounterInfo", "GetLFGDungeonNumEncounters", "GetLFGDungeonRewards",
    "GetInstanceInfo", "GetSavedInstanceInfo", "GetNumSavedInstances", "C_LFGInfo.GetAllEntriesForCategory",
    -- Saque
    "GetNumLootItems", "GetLootSlotLink", "GetLootSlotInfo", "GetLootSourceInfo", "C_Loot.GetLootSlotInfo",
    -- Coleção de aparências
    "C_TransmogCollection.GetItemInfo", "C_TransmogCollection.GetSourceInfo",
    "C_TransmogCollection.GetAppearanceSourceDrops", "C_TransmogCollection.GetAppearanceSources",
    "C_TransmogCollection.GetAllAppearanceSources", "C_TransmogCollection.GetAppearanceInfoBySource",
    -- Quests
    "C_QuestLog.IsQuestFlaggedCompleted", "C_QuestLog.GetAllCompletedQuestIDs", "GetQuestsCompleted",
    "C_QuestLog.GetNumQuestLogEntries", "C_QuestLog.GetInfo", "C_QuestLog.GetTitleForQuestID",
    "C_QuestLog.RequestLoadQuestByID", "C_QuestLog.GetQuestTagInfo", "C_QuestLine.GetQuestLineInfo",
    "C_QuestLine.GetQuestLineQuests", "C_QuestLine.GetAvailableQuestLines", "C_QuestLine.RequestQuestLinesForMap",
    "C_CampaignInfo.GetCampaignInfo", "GetQuestID", "GetTitleText", "GetNumQuestChoices", "GetNumQuestRewards",
    "GetQuestItemLink", "GetQuestItemInfo", "GetNumQuestLogRewards", "GetNumQuestLogChoices",
    "GetQuestLogItemLink", "GetQuestLogRewardInfo", "GetQuestLogChoiceInfo", "C_QuestLog.GetQuestRewardItems",
    -- Itens
    "C_Item.GetItemInfo", "C_Item.GetItemInfoInstant", "C_Item.GetItemNameByID", "C_Item.DoesItemExistByID",
    "C_Item.RequestLoadItemDataByID", "C_Item.IsItemDataCachedByID", "C_Item.GetItemStats", "GetItemStats",
    "C_Item.IsEquippableItem", "C_Item.GetDetailedItemLevelInfo", "C_TooltipInfo.GetHyperlink",
    "C_TooltipInfo.GetItemByID", "Item.CreateFromItemID",
    -- Boneco, cursor e links
    "DressUpItemLink", "DressUpVisual", "DressUpLink", "GetCursorInfo", "ClearCursor", "CursorHasItem",
    "HandleModifiedItemClick", "ChatEdit_InsertLink", "ChatEdit_GetActiveWindow", "IsModifiedClick",
    "C_AddOns.IsAddOnLoaded", "C_AddOns.GetAddOnInfo", "C_Map.GetBestMapForUnit",
}

local EVENTS = {
    "QUEST_DETAIL", "QUEST_COMPLETE", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE",
    "LOOT_READY", "LOOT_OPENED", "ENCOUNTER_START", "ENCOUNTER_END", "BOSS_KILL",
    "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT", "QUEST_DATA_LOAD_RESULT",
    "TRANSMOG_COLLECTION_ITEM_UPDATE", "LFG_UPDATE_RANDOM_INFO",
}

local ADDONS = { "Questie", "AtlasLoot", "AtlasLootClassic" }
local ADDON_GLOBALS = { "QuestieLoader", "Questie", "QuestieDB", "AtlasLoot" }
local FRAMES = { "CharacterFrame", "PaperDollFrame", "PaperDollItemsFrame", "CharacterModelScene",
    "CharacterModelFrame", "CharacterHeadSlot", "DressUpFrame", "LFDParentFrame", "LootFrame" }
local MODEL_METHODS = { "SetUnit", "Undress", "TryOn", "Dress", "SetItemTransmogInfo",
    "GetItemTransmogInfoList", "SetAutoDress", "SetRotation", "SetPosition" }

local seen = {}       -- [evento] = { valid, err, count, last }
local quests = {}     -- janelas de quest vistas no NPC
local loots = {}      -- janelas de saque vistas
local encounters = {} -- ENCOUNTER_START/END vistos
local probes = {}     -- itens pedidos em /bis debug gear <id|link>
local questProbes = {} -- quests pedidas em /bis debug gear q<id>
local model           -- boneco 3D oculto (criado uma vez)

local function Resolve(path)
    local value = _G
    for key in path:gmatch("[^%.]+") do
        if type(value) ~= "table" then return nil end
        value = rawget(value, key)
    end
    return value
end

--- Chama sem converter segredos: "ok", valores ou "error", mensagem ou "missing".
local function Raw(path, ...)
    local fn = type(path) == "function" and path or Resolve(path)
    if type(fn) ~= "function" then return "missing" end
    local r = { pcall(fn, ...) }
    if not r[1] then return "error", tostring(r[2]):sub(1, 120) end
    return "ok", unpack(r, 2, 17)
end

--- Só os valores (nil se faltar ou falhar).
local function Call(path, ...)
    local r = { Raw(path, ...) }
    if r[1] ~= "ok" then return nil end
    return unpack(r, 2, 17)
end

local function Values(n, ...)
    local parts = {}
    for i = 1, n do parts[i] = Show((select(i, ...))) end
    return table.concat(parts, " | ")
end

--- Descreve uma tabela devolvida por uma API: "{k=v, k=v}" (chaves ordenadas).
local function Fields(t, max)
    if type(t) ~= "table" then return Show(t) end
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for i = 1, math.min(#keys, max or 20) do
        local v = t[keys[i]]
        parts[#parts + 1] = tostring(keys[i]) .. "=" .. (type(v) == "table" and "{table}" or Show(v))
    end
    if #keys > (max or 20) then parts[#parts + 1] = "..." end
    return "{" .. table.concat(parts, ", ") .. "}"
end

local function Count(t)
    local n = 0
    if type(t) == "table" then for _ in pairs(t) do n = n + 1 end end
    return n
end

local function Keep(list, entry)
    list[#list + 1] = entry
    if #list > MAX_SNAPSHOTS then table.remove(list, 1) end
end

--- NPC ID do GUID "Creature-0-...-<npcID>-...".
local function NpcID(guid)
    if type(guid) ~= "string" or ns.IsSecret(guid) then return nil end
    return tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)"))
end

-- ----------------------------------------------------------------
-- Coleta enquanto joga
-- ----------------------------------------------------------------

local function QuestWindow(event)
    local snap = { event = event, questID = Call("GetQuestID"), title = Call("GetTitleText"), items = {} }
    for _, kind in ipairs({ "choice", "reward" }) do
        local n = Call(kind == "choice" and "GetNumQuestChoices" or "GetNumQuestRewards")
        for i = 1, math.min(type(n) == "number" and n or 0, 6) do
            snap.items[#snap.items + 1] = kind .. " " .. i .. ": " .. Show(Call("GetQuestItemLink", kind, i))
        end
    end
    Keep(quests, snap)
end

local function LootWindow(event)
    local name, instanceType, difficultyID, difficultyName, _, _, _, instanceID = Call("GetInstanceInfo")
    local guid = Call("UnitGUID", "target")
    local snap = {
        where = string.format("%s | %s | difficulty %s %s | instance #%s", Show(name), Show(instanceType),
            Show(difficultyID), Show(difficultyName), Show(instanceID)),
        target = string.format("%s (npc %s, %s)", Show(Call("UnitName", "target")), Show(NpcID(guid)),
            Show(Call("UnitClassification", "target"))),
        items = {},
    }
    local n = Call("GetNumLootItems")
    for i = 1, math.min(type(n) == "number" and n or 0, 8) do
        local link = Call("GetLootSlotLink", i)
        if link then
            local sourceGUID = Call("GetLootSourceInfo", i)
            snap.items[#snap.items + 1] = string.format("slot %d: %s | source npc %s", i, Show(link), Show(NpcID(sourceGUID)))
        end
    end
    snap.event = event
    Keep(loots, snap)
end

local function OnEvent(_, event, ...)
    local entry = seen[event]
    if not entry then return end
    entry.count = entry.count + 1
    local parts = {}
    for i = 1, math.min(select("#", ...), 5) do parts[#parts + 1] = Show((select(i, ...))) end
    entry.last = table.concat(parts, ", ")
    if event == "QUEST_DETAIL" or event == "QUEST_COMPLETE" then
        pcall(QuestWindow, event)
    elseif event == "LOOT_OPENED" then
        pcall(LootWindow, event)
    elseif event == "ENCOUNTER_START" or event == "ENCOUNTER_END" or event == "BOSS_KILL" then
        local zone = Call("GetInstanceInfo")
        Keep(encounters, event .. " (" .. entry.last .. ") in " .. Show(zone))
    end
end

do
    local listener = CreateFrame("Frame")
    for _, event in ipairs(EVENTS) do
        local ok, err = pcall(listener.RegisterEvent, listener, event)
        seen[event] = { valid = ok, err = not ok and tostring(err):sub(1, 100) or nil, count = 0 }
    end
    listener:SetScript("OnEvent", OnEvent)
end

-- ----------------------------------------------------------------
-- Seções
-- ----------------------------------------------------------------

local function Environment(add)
    local version, build, _, toc = ns.SafeCall(GetBuildInfo)
    add(string.format("Game version: %s (build %s, interface %s)", Show(version), Show(build), Show(toc)))
    local _, class = ns.SafeCall(UnitClass, "player")
    add(string.format("Class %s | level %s | faction %s", Show(class), Show((ns.SafeCall(UnitLevel, "player"))),
        Show((ns.SafeCall(UnitFactionGroup, "player")))))
    add(string.format("Expansion: GetExpansionLevel %s | GetServerExpansionLevel %s | GetClassicExpansionLevel %s | LE_EXPANSION_LEVEL_CURRENT %s",
        Show(Call("GetExpansionLevel")), Show(Call("GetServerExpansionLevel")), Show(Call("GetClassicExpansionLevel")),
        Show(rawget(_G, "LE_EXPANSION_LEVEL_CURRENT"))))
    add(string.format("Max level: GetMaxLevelForPlayerExpansion %s | GetMaxPlayerLevel %s | MAX_PLAYER_LEVEL %s",
        Show(Call("GetMaxLevelForPlayerExpansion")), Show(Call("GetMaxPlayerLevel")), Show(rawget(_G, "MAX_PLAYER_LEVEL"))))
    add("Encounter Journal (EJ_GetNumTiers): " .. (type(rawget(_G, "EJ_GetNumTiers")) == "function" and "present" or "absent"))
    add("Tips: before the report, open a quest with item rewards at an NPC (and turn one in), and loot a creature")
    add("      (a dungeon boss if you can). /bis debug gear <item id or shift-clicked link> probes that item.")
end

local function ApiPresence(add)
    add("")
    add("== API presence ==")
    local missing = {}
    for _, path in ipairs(API_CHECKS) do
        if type(Resolve(path)) == "function" then add("  " .. path) else missing[#missing + 1] = path end
    end
    add("  MISSING: " .. (#missing > 0 and table.concat(missing, ", ") or "(none)"))
end

local function Matches(name)
    if type(name) ~= "string" then return false end
    local lower = name:lower()
    for _, term in ipairs(SEARCH_TERMS) do
        if lower:find(term, 1, true) then return true end
    end
    return false
end

local function Search(add)
    add("")
    add("== Search: names with " .. table.concat(SEARCH_TERMS, " / ") .. " ==")
    local apis, globals = {}, {}
    pcall(function()
        for key, value in pairs(_G) do
            if type(key) == "string" and key:find("^C_") and type(value) == "table" then
                for name, fn in pairs(value) do
                    if Matches(name) or Matches(key) then apis[#apis + 1] = key .. "." .. tostring(name) end
                end
            elseif type(value) == "function" and Matches(key) then
                globals[#globals + 1] = tostring(key)
            end
        end
    end)
    table.sort(apis)
    table.sort(globals)
    add(string.format("C_ API functions (%d):", #apis))
    for i = 1, math.min(#apis, MAX_MATCHES) do add("  " .. apis[i]) end
    if #apis > MAX_MATCHES then add("  ... +" .. (#apis - MAX_MATCHES)) end
    add(string.format("Global functions (%d):", #globals))
    for i = 1, math.min(#globals, MAX_MATCHES) do add("  " .. globals[i]) end
    if #globals > MAX_MATCHES then add("  ... +" .. (#globals - MAX_MATCHES)) end
end

local function Addons(add)
    add("")
    add("== Data addons ==")
    for _, name in ipairs(ADDONS) do
        local _, title, _, loadable, reason = Call("C_AddOns.GetAddOnInfo", name)
        add(string.format("  %-18s installed %s | loadable %s (%s) | loaded %s", name, Show(title ~= nil),
            Show(loadable), Show(reason), Show(Call("C_AddOns.IsAddOnLoaded", name))))
    end
    for _, name in ipairs(ADDON_GLOBALS) do
        local value = rawget(_G, name)
        add(string.format("  global %-14s %s", name, value == nil and "nil" or (type(value) .. " (" .. Count(value) .. " keys)")))
    end
end

local function Dungeons(add)
    add("")
    add("== Dungeons and raids (Group Finder, GetLFGDungeonInfo) ==")
    if type(rawget(_G, "GetLFGDungeonInfo")) ~= "function" then add("  GetLFGDungeonInfo unavailable") return end
    local found = 0
    for id = 1, MAX_DUNGEON_ID do
        local name, typeID, subtypeID, minLevel, maxLevel, _, _, _, expansion, _, _, difficulty, maxPlayers =
            Call("GetLFGDungeonInfo", id)
        if name then
            found = found + 1
            if found <= MAX_DUNGEONS then
                local bosses = Call("GetLFGDungeonNumEncounters", id)
                add(string.format("  #%d %s | type %s/%s | levels %s-%s | expansion %s | difficulty %s | players %s | bosses %s",
                    id, Show(name), Show(typeID), Show(subtypeID), Show(minLevel), Show(maxLevel), Show(expansion),
                    Show(difficulty), Show(maxPlayers), Show(bosses)))
            end
        end
    end
    if found > MAX_DUNGEONS then add("  ... +" .. (found - MAX_DUNGEONS)) end
    add(string.format("  total entries: %d (ids 1-%d) | random dungeons: %s", found, MAX_DUNGEON_ID,
        Show(Call("GetNumRandomDungeons"))))
    add("  current instance: " .. Values(9, Call("GetInstanceInfo")))
end

local function TooltipLines(link)
    local data = Call("C_TooltipInfo.GetHyperlink", link)
    if type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
    local lines = {}
    for i, line in ipairs(data.lines) do
        if i > 1 and type(line) == "table" then
            local left, right = line.leftText, line.rightText
            lines[#lines + 1] = Show(left) .. ((right and right ~= "") and (" | " .. Show(right)) or "")
        end
    end
    return lines
end

local function ProbeItem(add, label, item)
    local name, link, quality, ilvl, _, _, _, _, equipLoc, _, _, classID, subClassID, bindType =
        Call("C_Item.GetItemInfo", item)
    add(string.format("  %s: %s | quality %s | ilvl %s | %s | class %s/%s | bind %s", label, Show(link or name),
        Show(quality), Show(ilvl), Show(equipLoc), Show(classID), Show(subClassID), Show(bindType)))
    if not name then
        add(string.format("    not cached: GetItemNameByID %s | DoesItemExistByID %s | IsItemDataCachedByID %s",
            Show(Call("C_Item.GetItemNameByID", item)), Show(Call("C_Item.DoesItemExistByID", item)),
            Show(Call("C_Item.IsItemDataCachedByID", item))))
    end
    local stats = Call("C_Item.GetItemStats", link or item) or Call("GetItemStats", link or item)
    add("    stats: " .. Fields(stats, 12))
    local appearanceID, sourceID = Call("C_TransmogCollection.GetItemInfo", link or item)
    add(string.format("    transmog: appearance %s | source %s", Show(appearanceID), Show(sourceID)))
    if sourceID then
        add("    source info: " .. Fields(Call("C_TransmogCollection.GetSourceInfo", sourceID), 16))
        local drops = Call("C_TransmogCollection.GetAppearanceSourceDrops", sourceID)
        add("    drops: " .. (type(drops) == "table" and (#drops .. " entries") or Show(drops)))
        if type(drops) == "table" then
            for i = 1, math.min(#drops, 5) do add("      " .. Fields(drops[i], 8)) end
        end
    end
    local tip = link and TooltipLines(link)
    if tip then
        add("    tooltip: " .. (#tip > 0 and table.concat(tip, " // ") or "(only the name)"))
    else
        add("    tooltip: C_TooltipInfo.GetHyperlink unavailable")
    end
end

local function Items(add)
    add("")
    add("== Item probes ==")
    local names = {}
    for i = 1, 12 do
        local text = rawget(_G, "TRANSMOG_SOURCE_" .. i)
        if text then names[#names + 1] = i .. "=" .. Show(text) end
    end
    add("  TRANSMOG_SOURCE_n: " .. (#names > 0 and table.concat(names, ", ") or "(none)"))
    for _, slot in ipairs(DEFAULT_SLOTS) do
        local link = ns.SafeCall(GetInventoryItemLink, "player", slot[1])
        if link then ProbeItem(add, "slot " .. slot[1] .. " (" .. slot[2] .. ")", link)
        else add(string.format("  slot %d (%s): empty", slot[1], slot[2])) end
    end
    for _, item in ipairs(probes) do ProbeItem(add, "probe " .. tostring(item), item) end
    if #probes == 0 then add("  (no extra probes: /bis debug gear <item id or link>)") end
end

local function Quests(add)
    add("")
    add("== Quests ==")
    local completed = Call("C_QuestLog.GetAllCompletedQuestIDs")
    local legacy = type(completed) ~= "table" and Call("GetQuestsCompleted")
    add(string.format("  completed quests: %s", Show(type(completed) == "table" and #completed
        or (type(legacy) == "table" and Count(legacy)) or nil)))
    local mapID = Call("C_Map.GetBestMapForUnit", "player")
    local lines = Call("C_QuestLine.GetAvailableQuestLines", mapID)
    add(string.format("  map %s | available quest lines: %s", Show(mapID),
        type(lines) == "table" and #lines or Show(lines)))
    if type(lines) == "table" then
        for i = 1, math.min(#lines, 3) do add("    " .. Fields(lines[i], 12)) end
    end
    local numEntries = Call("C_QuestLog.GetNumQuestLogEntries")
    add("  quest log entries: " .. Show(numEntries))
    local shown = 0
    for i = 1, type(numEntries) == "number" and numEntries or 0 do
        local info = Call("C_QuestLog.GetInfo", i)
        if type(info) == "table" and not info.isHeader and info.questID then
            shown = shown + 1
            local id = info.questID
            add(string.format("    quest #%s %s (level %s)", Show(id), Show(info.title), Show(info.level)))
            local line = Call("C_QuestLine.GetQuestLineInfo", id, mapID)
            add("      quest line: " .. Fields(line, 10))
            if type(line) == "table" and line.questLineID then
                local list = Call("C_QuestLine.GetQuestLineQuests", line.questLineID)
                add("      quests in line: " .. (type(list) == "table" and table.concat(list, ", ") or Show(list)))
            end
            local rewards, choices = Call("GetNumQuestLogRewards", id), Call("GetNumQuestLogChoices", id, true)
            add(string.format("      rewards %s | choices %s", Show(rewards), Show(choices)))
            for _, kind in ipairs({ { "reward", rewards, "GetQuestLogRewardInfo" }, { "choice", choices, "GetQuestLogChoiceInfo" } }) do
                for r = 1, math.min(type(kind[2]) == "number" and kind[2] or 0, 6) do
                    add(string.format("        %s %d: %s | link %s", kind[1], r, Values(7, Call(kind[3], r, id)),
                        Show(Call("GetQuestLogItemLink", kind[1], r, id))))
                end
            end
            if shown >= MAX_QUESTS then break end
        end
    end
end

-- ----------------------------------------------------------------
-- Questie (leitura em tempo de execução; nada é copiado)
-- ----------------------------------------------------------------

local QUESTIE_FUNCTIONS = { "QueryItemSingle", "QueryQuestSingle", "QueryNPCSingle", "QueryObjectSingle",
    "QueryItem", "QueryQuest", "GetItem", "GetQuest", "GetNPC", "IsComplete", "IsDoable" }

--- Valor do Questie em texto curto (tabelas aninhadas viram {a, b, {c}}).
local function Flat(v, depth)
    depth = depth or 0
    if type(v) ~= "table" then return Show(v) end
    if depth >= 3 then return "{...}" end
    local parts, n = {}, 0
    for k, item in pairs(v) do
        n = n + 1
        if n > 10 then parts[#parts + 1] = "..." break end
        local key = type(k) == "number" and "" or (tostring(k) .. "=")
        parts[#parts + 1] = key .. Flat(item, depth + 1)
    end
    return "{" .. table.concat(parts, ", ") .. "}"
end

--- Nomes dos campos de QuestieDB.<x>Keys, na ordem do índice.
local function KeyNames(keys)
    if type(keys) ~= "table" then return {} end
    local list = {}
    for name, index in pairs(keys) do list[#list + 1] = { name = tostring(name), index = index } end
    table.sort(list, function(a, b)
        if type(a.index) == "number" and type(b.index) == "number" then return a.index < b.index end
        return a.name < b.name
    end)
    local names = {}
    for _, entry in ipairs(list) do names[#names + 1] = entry.name end
    return names
end

local function QuestieDB()
    local loader = rawget(_G, "QuestieLoader")
    if type(loader) ~= "table" or type(loader.ImportModule) ~= "function" then return nil, "QuestieLoader.ImportModule missing" end
    local ok, db = pcall(loader.ImportModule, loader, "QuestieDB")
    if not ok or type(db) ~= "table" then return nil, "ImportModule(QuestieDB) error: " .. Show(db) end
    return db
end

--- Todos os campos de um registro do Questie numa linha ("name=..., npcDrops={...}").
local function QuestieRecord(db, fn, keys, id)
    if type(db[fn]) ~= "function" then return fn .. " missing" end
    local parts = {}
    for _, key in ipairs(keys) do
        local ok, value = pcall(db[fn], id, key)
        if not ok then return "error: " .. tostring(value):sub(1, 120) end
        if value ~= nil then parts[#parts + 1] = key .. "=" .. Flat(value) end
    end
    return #parts > 0 and table.concat(parts, "; ") or "(not in Questie)"
end

local function ItemIDs()
    local ids = {}
    for _, slot in ipairs(DEFAULT_SLOTS) do
        local link = ns.SafeCall(GetInventoryItemLink, "player", slot[1])
        local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
        if id then ids[#ids + 1] = id end
    end
    for _, item in ipairs(probes) do
        local id = type(item) == "number" and item or tonumber(tostring(item):match("item:(%d+)"))
        if id then ids[#ids + 1] = id end
    end
    return ids
end

local function Questie(add)
    add("")
    add("== Questie ==")
    local db, err = QuestieDB()
    if not db then add("  " .. Show(err)) return end
    local fns = {}
    for _, name in ipairs(QUESTIE_FUNCTIONS) do fns[#fns + 1] = name .. (type(db[name]) == "function" and "" or " MISSING") end
    add("  QuestieDB functions: " .. table.concat(fns, ", "))
    local itemKeys, questKeys, npcKeys = KeyNames(db.itemKeys), KeyNames(db.questKeys), KeyNames(db.npcKeys)
    add("  itemKeys: " .. table.concat(itemKeys, ", "))
    add("  questKeys: " .. table.concat(questKeys, ", "))
    add("  npcKeys: " .. table.concat(npcKeys, ", "))
    for _, id in ipairs(ItemIDs()) do
        add(string.format("  item %d: %s", id, QuestieRecord(db, "QueryItemSingle", itemKeys, id)))
        local ok, drops = pcall(db.QueryItemSingle or function() end, id, "npcDrops")
        if ok and type(drops) == "table" then
            for i = 1, math.min(#drops, 4) do
                local npc = drops[i]
                add(string.format("    npc %s: name %s | zone %s", Show(npc),
                    Flat(select(2, pcall(db.QueryNPCSingle or function() end, npc, "name"))),
                    Flat(select(2, pcall(db.QueryNPCSingle or function() end, npc, "zoneID")))))
            end
        end
    end
    local numEntries = Call("C_QuestLog.GetNumQuestLogEntries")
    local shown = 0
    for i = 1, type(numEntries) == "number" and numEntries or 0 do
        local info = Call("C_QuestLog.GetInfo", i)
        if type(info) == "table" and not info.isHeader and info.questID then
            shown = shown + 1
            add(string.format("  quest %s: %s", Show(info.questID), QuestieRecord(db, "QueryQuestSingle", questKeys, info.questID)))
            if shown >= MAX_QUESTS then break end
        end
    end
end

-- ----------------------------------------------------------------
-- ForeverDungeonJournal (addon externo: bosses, drops e trash das dungeons)
-- ----------------------------------------------------------------

local FDJ_PREFIXES = { "foreverdungeonjournal", "fdj", "foreverdj", "fdungeonjournal" }
local FDJ_MAX_NODES = 200000 -- teto da busca pelos IDs de item
local FDJ_MAX_HITS = 3

local function IsFrame(value)
    return type(value) == "table" and type(rawget(value, 0)) == "userdata"
end

local function FdjName(name)
    if type(name) ~= "string" then return false end
    local lower = name:lower()
    for _, prefix in ipairs(FDJ_PREFIXES) do
        if lower:sub(1, #prefix) == prefix then return true end
    end
    return false
end

--- Procura um ID (como valor ou chave numérica) dentro das tabelas; devolve os caminhos
--- e os ancestrais de cada achado (para ver os campos do boss/quest/dungeon).
local function FindID(roots, id)
    local hits, seen, nodes = {}, {}, 0
    local function Walk(value, path, depth, stack)
        if #hits >= FDJ_MAX_HITS or nodes > FDJ_MAX_NODES or depth > 8 or seen[value] then return end
        seen[value] = true
        stack[#stack + 1] = { key = path, value = value }
        for k, v in pairs(value) do
            nodes = nodes + 1
            local here = path .. "[" .. tostring(k) .. "]"
            if k == id or v == id then
                local copy = {}
                for i, entry in ipairs(stack) do copy[i] = entry end
                hits[#hits + 1] = { path = here, parent = value, stack = copy }
                if #hits >= FDJ_MAX_HITS then break end
            end
            if type(v) == "table" and not IsFrame(v) then Walk(v, here, depth + 1, stack) end
        end
        stack[#stack] = nil
    end
    for _, root in ipairs(roots) do pcall(Walk, root.value, root.name, 1, {}) end
    return hits, nodes
end

--- Campos simples (texto, número, booleano) de uma tabela e as chaves das subtabelas.
local function Scalars(t)
    local parts, subs = {}, {}
    for k, v in pairs(t) do
        if type(v) == "table" then
            if #subs < 10 then subs[#subs + 1] = tostring(k) .. "(" .. Count(v) .. ")" end
        elseif type(v) ~= "function" and #parts < 12 then
            parts[#parts + 1] = tostring(k) .. "=" .. Show(v)
        end
    end
    table.sort(parts)
    table.sort(subs)
    return table.concat(parts, ", ") .. (#subs > 0 and (" | tables: " .. table.concat(subs, ", ")) or "")
end

local function NamesOf(t, wantFunctions, max)
    local names = {}
    for k, v in pairs(t) do
        if (type(v) == "function") == wantFunctions then names[#names + 1] = tostring(k) end
    end
    table.sort(names)
    local total = #names
    while #names > max do table.remove(names) end
    return names, total
end

local function JournalDungeon(add, db, name)
    local dungeon = db[name]
    if type(dungeon) ~= "table" then return end
    add(string.format("  dungeon %q: %s", name, Scalars(dungeon)))
    for key, value in pairs(dungeon) do
        if type(value) == "table" then
            local first = value[1]
            add(string.format("    [%s] %d entries; [1] = %s", tostring(key), Count(value),
                type(first) == "table" and Scalars(first) or Show(first)))
            if type(first) == "table" then
                for subKey, sub in pairs(first) do
                    if type(sub) == "table" and type(sub[1]) ~= "nil" then
                        add(string.format("      [1][%s][1] = %s", tostring(subKey), Flat(sub[1])))
                    end
                end
            end
        end
    end
end

local function ForeverJournal(add)
    add("")
    add("== ForeverDungeonJournal (external addon) ==")
    local count = Call("C_AddOns.GetNumAddOns")
    for i = 1, type(count) == "number" and count or 0 do
        local name, title = Call("C_AddOns.GetAddOnInfo", i)
        local text = (tostring(name) .. " " .. tostring(title)):lower()
        if text:find("dungeon", 1, true) and (text:find("journal", 1, true) or text:find("forever", 1, true)) then
            add(string.format("  addon #%d %s (%s) | loaded %s | version %s", i, Show(name), Show(title),
                Show(Call("C_AddOns.IsAddOnLoaded", name)), Show(Call("C_AddOns.GetAddOnMetadata", name, "Version"))))
        end
    end
    local functions = {}
    pcall(function()
        for key, value in pairs(_G) do
            if FdjName(key) and type(value) == "function" then functions[#functions + 1] = tostring(key) end
        end
    end)
    table.sort(functions)
    add("  global functions: " .. (#functions > 0 and table.concat(functions, ", ") or "(none)"))

    local nsTable = rawget(_G, "ForeverDungeonJournal_NS")
    if type(nsTable) ~= "table" then add("  ForeverDungeonJournal_NS: missing") return end
    local fnNames, fnTotal = NamesOf(nsTable, true, 1000)
    add(string.format("  NS functions (%d): %s", fnTotal, table.concat(fnNames, ", ")))
    local dataNames, dataTotal = NamesOf(nsTable, false, 400)
    local described = {}
    for _, key in ipairs(dataNames) do
        local value = nsTable[key]
        described[#described + 1] = key .. (type(value) == "table" and ("(" .. Count(value) .. ")") or ("=" .. Show(value)))
    end
    add(string.format("  NS data (%d): %s", dataTotal, table.concat(described, ", ")))

    local db = nsTable.DB
    if type(db) == "table" then
        local dungeons = {}
        for name in pairs(db) do dungeons[#dungeons + 1] = tostring(name) end
        table.sort(dungeons)
        add(string.format("  DB dungeons (%d): %s", #dungeons, table.concat(dungeons, ", ")))
        for _, name in ipairs({ "Scholomance", "Upper Blackrock Spire", "Tier 0.5" }) do pcall(JournalDungeon, add, db, name) end
    else
        add("  NS.DB: missing")
    end
    local prereq = nsTable.QUEST_PREREQ_DETAILS
    if type(prereq) == "table" then
        local id, entry = next(prereq)
        add(string.format("  QUEST_PREREQ_DETAILS: %d entries; [%s] = %s", Count(prereq), Show(id), Flat(entry)))
    end

    local roots = { { name = "NS", value = nsTable } }
    for _, id in ipairs(ItemIDs()) do
        local hits, nodes = FindID(roots, id)
        add(string.format("  item %d: %d hit(s) in %d nodes", id, #hits, nodes))
        for _, hit in ipairs(hits) do
            add("    " .. hit.path .. " in " .. Flat(hit.parent))
            -- Ancestrais (do mais próximo ao mais distante, sem a raiz): campos do loot/boss/quest/dungeon
            for i = #hit.stack, 3, -1 do
                add("      up " .. (#hit.stack - i + 1) .. ": " .. Scalars(hit.stack[i].value))
            end
        end
    end
end

-- ----------------------------------------------------------------
-- Chains de quest (fase 4 do planejador): formato das tabelas do
-- ForeverDungeonJournal e chain montada pelo Questie
-- ----------------------------------------------------------------

local MAX_CHAIN = 15

local function QuestDone(questID)
    local log = rawget(_G, "C_QuestLog")
    if type(log) ~= "table" or type(log.IsQuestFlaggedCompleted) ~= "function" then return nil end
    return ns.SafeCall(log.IsQuestFlaggedCompleted, questID)
end

--- Quests ligadas aos itens da amostra (recompensas no diário e no Questie) e as pedidas com q<ID>.
local function ChainQuestIDs()
    local ids, seen = {}, {}
    local function Add(id)
        if type(id) == "number" and id > 0 and not seen[id] then seen[id] = true; ids[#ids + 1] = id end
    end
    for _, id in ipairs(questProbes) do Add(id) end
    local db = QuestieDB()
    for _, item in ipairs(ItemIDs()) do
        for _, entry in ipairs(ns.GearSourceJournal and ns.GearSourceJournal:Lookup(item) or {}) do
            if entry.kind == "quest" then Add(entry.questID) end
        end
        if db and type(db.QueryItemSingle) == "function" then
            local ok, list = pcall(db.QueryItemSingle, item, "questRewards")
            if ok and type(list) == "table" then for _, q in ipairs(list) do Add(q) end end
        end
    end
    return ids
end

local function JournalTables(add, nsTable)
    for _, name in ipairs({ "QUEST_PREREQ_CHAINS", "QUEST_GUIDE_CHAINS", "QUEST_BREADCRUMBS", "QUEST_DONE_BY", "TIER05_LAST" }) do
        local t = nsTable[name]
        if type(t) == "table" then
            local keys = {}
            for k in pairs(t) do keys[#keys + 1] = k end
            table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
            add(string.format("  NS.%s: %d entries", name, #keys))
            for i = 1, math.min(#keys, 3) do
                add(string.format("    [%s] = %s", tostring(keys[i]), Flat(t[keys[i]])))
            end
        else
            add("  NS." .. name .. ": " .. Show(t))
        end
    end
end

--- Chain pelo Questie: anda para trás (preQuestSingle/preQuestGroup) e para frente (nextQuestInChain).
local function QuestieChain(db, questID)
    local function Q(id, key)
        local ok, value = pcall(db.QueryQuestSingle, id, key)
        if ok then return value end
    end
    local back, seen, current = {}, { [questID] = true }, questID
    for _ = 1, MAX_CHAIN do
        local pre = Q(current, "preQuestSingle")
        local prev = type(pre) == "table" and pre[1] or nil
        if not prev then
            local group = Q(current, "preQuestGroup")
            prev = type(group) == "table" and group[1] or nil
        end
        if type(prev) ~= "number" or seen[prev] then break end
        seen[prev] = true
        table.insert(back, 1, prev)
        current = prev
    end
    local chain = back
    chain[#chain + 1] = questID
    current = questID
    for _ = 1, MAX_CHAIN do
        local nextID = Q(current, "nextQuestInChain")
        if type(nextID) ~= "number" or nextID <= 0 or seen[nextID] then break end
        seen[nextID] = true
        chain[#chain + 1] = nextID
        current = nextID
    end
    local parts = {}
    for i, id in ipairs(chain) do
        parts[#parts + 1] = string.format("%d. %s #%d%s%s", i, Show(Q(id, "name")), id,
            QuestDone(id) and " [done]" or "", id == questID and " <" or "")
    end
    return parts, Q(questID, "breadcrumbs"), Q(questID, "preQuestGroup")
end

local function Chains(add)
    add("")
    add("== Quest chains ==")
    local nsTable = rawget(_G, "ForeverDungeonJournal_NS")
    if type(nsTable) == "table" then pcall(JournalTables, add, nsTable) else add("  ForeverDungeonJournal_NS: missing") end
    local db = QuestieDB()
    local ids = ChainQuestIDs()
    if #ids == 0 then add("  (no quests: probe a quest reward item, or /bis debug gear q<questID>)") end
    for _, questID in ipairs(ids) do
        add(string.format("  quest #%d (done %s)", questID, Show(QuestDone(questID))))
        if type(nsTable) == "table" then
            for _, name in ipairs({ "QUEST_PREREQ_CHAINS", "QUEST_PREREQ_DETAILS", "QUEST_BREADCRUMBS", "QUEST_DONE_BY" }) do
                local t = nsTable[name]
                if type(t) == "table" and t[questID] ~= nil then
                    add(string.format("    FDJ %s[%d] = %s", name, questID, Flat(t[questID])))
                end
            end
            -- Onde mais o ID aparece nas tabelas de chain (como valor)
            local roots = {}
            for _, name in ipairs({ "QUEST_PREREQ_CHAINS", "QUEST_GUIDE_CHAINS" }) do
                if type(nsTable[name]) == "table" then roots[#roots + 1] = { name = name, value = nsTable[name] } end
            end
            local hits = FindID(roots, questID)
            for _, hit in ipairs(hits) do add("    FDJ in " .. hit.path .. " = " .. Flat(hit.parent)) end
        end
        if db and type(db.QueryQuestSingle) == "function" then
            local parts, crumbs, group = QuestieChain(db, questID)
            add("    Questie chain: " .. table.concat(parts, " > "))
            if crumbs ~= nil then add("    Questie breadcrumbs: " .. Flat(crumbs)) end
            if group ~= nil then add("    Questie preQuestGroup: " .. Flat(group)) end
        else
            add("    Questie: unavailable")
        end
    end
end

-- ----------------------------------------------------------------
-- Retratos dos bosses e abrir o diário num boss (planejador: cartão do boss
-- com retrato e nível; clicar abre o ForeverDungeonJournal nele)
-- ----------------------------------------------------------------

local PORTRAIT_TABLES = { "BAKED_PORTRAITS", "BOSS_LEVELS", "STATIC_DISPLAY_IDS", "TRASH_MOB_DISPLAY_IDS",
    "FOREVER_DUNGEONS", "INSTANCE_ID_TO_DUNGEON", "ORDER", "DUNGEON_SEARCH_ALIASES" }
-- Funções que, pelo nome, só consultam dados: chamadas com o boss/dungeon/item da amostra
local PURE_CALLS = { "BakedPortraitPath", "DungeonLevelRange", "GetItemSource", "BossDropSource", "BossDropText",
    "FinalBossOf", "GetBossSharedLoot", "GetAuthoritativeItemQuality", "CurrentDungeon", "GetSelectedDungeon" }

local function Sample(add, name, t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    add(string.format("  NS.%s: %d entries", name, #keys))
    for i = 1, math.min(#keys, 4) do add(string.format("    [%s] = %s", tostring(keys[i]), Flat(t[keys[i]]))) end
end

--- Primeiro boss (não trash) que dropa um item da amostra: página, boss.
local function SampleBoss(db)
    for _, id in ipairs(ItemIDs()) do
        for page, data in pairs(db) do
            if type(data) == "table" and type(data.bosses) == "table" then
                for _, boss in ipairs(data.bosses) do
                    if type(boss) == "table" and boss.npcID and type(boss.loot) == "table" then
                        for _, loot in ipairs(boss.loot) do
                            if type(loot) == "table" and loot[1] == id then return page, boss, id end
                        end
                    end
                end
            end
        end
    end
end

local function TryCall(add, nsTable, name, ...)
    local fn = nsTable[name]
    if type(fn) ~= "function" then add("    " .. name .. ": missing") return end
    local args = { ... }
    local labels = {}
    for i, a in ipairs(args) do labels[i] = Show(a) end
    local r = { pcall(fn, ...) }
    if r[1] then
        local values = {}
        for i = 2, math.min(#r, 5) do values[#values + 1] = Flat(r[i]) end
        add(string.format("    %s(%s) -> %s", name, table.concat(labels, ", "), #values > 0 and table.concat(values, " | ") or "nil"))
    else
        add(string.format("    %s(%s) -> error %s", name, table.concat(labels, ", "), tostring(r[2]):sub(1, 100)))
    end
end

local function JournalPortraits(add)
    add("")
    add("== ForeverDungeonJournal portraits and navigation ==")
    local nsTable = rawget(_G, "ForeverDungeonJournal_NS")
    if type(nsTable) ~= "table" then add("  ForeverDungeonJournal_NS: missing") return end
    for _, name in ipairs(PORTRAIT_TABLES) do
        if type(nsTable[name]) == "table" then Sample(add, name, nsTable[name]) else add("  NS." .. name .. ": " .. Show(nsTable[name])) end
    end
    local db = type(nsTable.DB) == "table" and nsTable.DB or {}
    local page, boss, itemID = SampleBoss(db)
    add(string.format("  sample: page %s | boss %s | item %s", Show(page), Show(boss and boss.name), Show(itemID)))
    if boss then
        add("    boss fields: " .. Scalars(boss))
        local data = db[page]
        add("    page fields: " .. Scalars(data))
        if type(data.entrance) == "table" then add("    page entrance: " .. Flat(data.entrance)) end
    end
    add("  read-only calls:")
    for _, name in ipairs(PURE_CALLS) do
        if name == "BakedPortraitPath" and boss then
            TryCall(add, nsTable, name, boss.npcID)
            TryCall(add, nsTable, name, boss.name)
        elseif (name == "DungeonLevelRange" or name == "FinalBossOf") and page then
            TryCall(add, nsTable, name, page)
        elseif (name == "GetItemSource" or name == "BossDropSource" or name == "BossDropText"
                or name == "GetAuthoritativeItemQuality") and itemID then
            TryCall(add, nsTable, name, itemID)
        elseif name == "GetBossSharedLoot" and boss then
            TryCall(add, nsTable, name, boss)
        elseif name == "CurrentDungeon" or name == "GetSelectedDungeon" then
            TryCall(add, nsTable, name)
        end
    end
    -- Funções da janela do diário (para abrir numa dungeon/boss)
    local frame = rawget(_G, "ForeverDungeonJournalFrame")
    if type(frame) == "table" then
        local fns = {}
        for k, v in pairs(frame) do if type(v) == "function" then fns[#fns + 1] = tostring(k) end end
        table.sort(fns)
        add(string.format("  ForeverDungeonJournalFrame functions (%d): %s", #fns, table.concat(fns, ", ")))
        add("  ForeverDungeonJournalFrame data: " .. Scalars(frame))
    end
    local nav = {}
    for k, v in pairs(nsTable) do
        if type(v) == "function" then
            local lower = tostring(k):lower()
            if lower:find("select", 1, true) or lower:find("open", 1, true) or lower:find("show", 1, true)
                or lower:find("focus", 1, true) or lower:find("goto", 1, true) or lower:find("navigate", 1, true)
                or lower:find("page", 1, true) or lower:find("portrait", 1, true) then
                nav[#nav + 1] = tostring(k)
            end
        end
    end
    table.sort(nav)
    add(string.format("  NS navigation/portrait functions (%d): %s", #nav, table.concat(nav, ", ")))
end

local function Collected(add)
    add("")
    add("== Seen while playing (since load) ==")
    add("  quest windows at NPCs (QUEST_DETAIL / QUEST_COMPLETE):")
    if #quests == 0 then add("    (none yet)") end
    for _, snap in ipairs(quests) do
        add(string.format("    %s quest #%s %s", snap.event, Show(snap.questID), Show(snap.title)))
        for _, item in ipairs(snap.items) do add("      " .. item) end
        if #snap.items == 0 then add("      (no item rewards)") end
    end
    add("  loot windows (LOOT_OPENED):")
    if #loots == 0 then add("    (none yet)") end
    for _, snap in ipairs(loots) do
        add("    in " .. snap.where .. " | target " .. snap.target)
        for _, item in ipairs(snap.items) do add("      " .. item) end
        if #snap.items == 0 then add("      (no items)") end
    end
    add("  boss encounters (ENCOUNTER_START / ENCOUNTER_END / BOSS_KILL):")
    if #encounters == 0 then add("    (none yet)") end
    for _, text in ipairs(encounters) do add("    " .. text) end
end

local function Model(add)
    add("")
    add("== 3D model and windows ==")
    for _, name in ipairs(FRAMES) do
        local frame = rawget(_G, name)
        add(string.format("  %-22s %s", name, frame == nil and "nil"
            or (type(frame) == "table" and frame.GetObjectType and Show(ns.SafeCall(frame.GetObjectType, frame))) or type(frame)))
    end
    if model == nil then
        local ok, frame = pcall(CreateFrame, "DressUpModel", nil, UIParent)
        model = ok and frame or false
        if model then model:Hide() end
        if not ok then add("  CreateFrame DressUpModel error: " .. Show(frame)) end
    end
    if model then
        local methods = {}
        for _, name in ipairs(MODEL_METHODS) do
            methods[#methods + 1] = name .. (type(model[name]) == "function" and "" or " MISSING")
        end
        add("  DressUpModel methods: " .. table.concat(methods, ", "))
    end
    add("  GetCursorInfo now: " .. Values(3, Call("GetCursorInfo")))
end

local function Events(add)
    add("")
    add("== Events (since load: count | last args) ==")
    for _, event in ipairs(EVENTS) do
        local e = seen[event]
        if e.valid then
            add(string.format("  %-32s %d | %s", event, e.count, Show(e.last)))
        else
            add(string.format("  %-32s could not register: %s", event, Show(e.err)))
        end
    end
end

--- Monta o relatório como lista de linhas.
function Gear:Report()
    local lines = {}
    local function add(text) lines[#lines + 1] = text end
    add("Gear Planner debug (read-only)")
    for _, section in ipairs({ Environment, ApiPresence, Search, Addons, Dungeons, Items, Quests, Questie, ForeverJournal, JournalPortraits, Chains, Collected, Model, Events }) do
        local ok, err = pcall(section, add)
        if not ok then add("  (section error: " .. tostring(err) .. ")") end
    end
    return lines
end

--- Itens de "/bis debug gear 19019 |Hitem:...|h": IDs e links, sem repetir.
function Gear:SetProbes(arg)
    wipe(probes)
    wipe(questProbes)
    local text = type(arg) == "string" and arg or ""
    -- "q97414": quest para a seção de chains
    for id in text:gmatch("%f[%w][qQ](%d+)") do questProbes[#questProbes + 1] = tonumber(id) end
    text = text:gsub("%f[%w][qQ]%d+", "")
    for link in text:gmatch("|H(item:[^|]+)|h") do probes[#probes + 1] = link end
    -- Cor do link: "|cffxxxxxx" ou, no Forever, "|cnIQ3:" (o "3" não é ID de item)
    text = text:gsub("|H.-|h.-|h", ""):gsub("|c[^|]*", ""):gsub("|r", "")
    for id in text:gmatch("%d+") do probes[#probes + 1] = tonumber(id) end
end

ns.Debug:Register("gear", function(arg)
    if type(arg) == "string" and arg ~= "" then Gear:SetProbes(arg) end
    local ok, lines = pcall(Gear.Report, Gear)
    if not ok then lines = { "Gear Planner gear debug failed: " .. tostring(lines) } end
    ns.Debug:Output("Gear Planner debug — gear", lines)
end)
