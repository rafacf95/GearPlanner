-- ============================================================
--  SourceJournal.lua
--  Fonte de origem: addon externo ForeverDungeonJournal (opcional).
--  Lê ForeverDungeonJournal_NS.DB em tempo de execução, sem copiar
--  dados (ver /bis debug gear):
--    DB[página].bosses[i] = { name, npcID, loot = { {itemID, nome, ...} } }
--      (entrada com trash = true / "Trash Drops": loot[5] = mobs)
--    DB[página].quests[i] = { id, name, faction, classOnly, pickup, turnin,
--                             rewardItems = { {itemID, ...} }, additionalRewardItems }
--  Monta um índice itemID -> origens na primeira consulta.
--  Contrato das fontes: :Available(), :Lookup(itemID) -> lista de
--  { kind, place, who, npcIDs, mobs, questID, questName, giver, faction, classOnly }.
--  Boss e trash guardam também bossIndex e bossRef (a entrada do diário), para o
--  cartão do planejador: retrato (NS.SetBossPortrait), nível (NS.BOSS_LEVELS),
--  RARE (boss.rare/rareLabel) e abrir o diário (NS.ToggleJournal + NS.OpenBossPage).
--  Funções lidas do código do addon (Core/Journal.lua, Systems/ItemSource.lua).
-- ============================================================

local _, ns = ...
local L = ns.L

local Source = { key = "journal" }
ns.GearSourceJournal = Source

local index -- [itemID] = { origens }

local function NS()
    local t = rawget(_G, "ForeverDungeonJournal_NS")
    if type(t) == "table" and type(t.DB) == "table" then return t end
end

function Source:Available() return NS() ~= nil end

local function Add(id, entry)
    if type(id) ~= "number" then return end
    index[id] = index[id] or {}
    table.insert(index[id], entry)
end

local function IsTrash(boss)
    if boss.trash then return true end
    local name = type(boss.name) == "string" and boss.name:lower() or ""
    return boss.npcID == nil and name:find("trash", 1, true) ~= nil
end

local function IndexBosses(page, bosses)
    for index, boss in ipairs(bosses) do
        if type(boss) == "table" and type(boss.loot) == "table" then
            local trash = IsTrash(boss)
            for _, loot in ipairs(boss.loot) do
                if type(loot) == "table" then
                    if trash then
                        Add(loot[1], { kind = "trash", place = page, bossIndex = index, bossRef = boss,
                            mobs = type(loot[5]) == "string" and loot[5] or nil })
                    else
                        Add(loot[1], { kind = "boss", place = page, who = boss.name, npcIDs = { boss.npcID },
                            bossIndex = index, bossRef = boss })
                    end
                end
            end
        end
    end
end

--- Itens que a quest pede (requiredItems = { {itemID, nome, ...} }): IDs e nomes.
local function Required(quest)
    local ids, names = {}, {}
    if type(quest.requiredItems) == "table" then
        for _, item in ipairs(quest.requiredItems) do
            if type(item) == "table" and type(item[1]) == "number" then
                ids[#ids + 1] = item[1]
                if type(item[2]) == "string" then names[item[1]] = item[2] end
            end
        end
    end
    return ids, names
end

local function IndexQuests(page, quests)
    for _, quest in ipairs(quests) do
        if type(quest) == "table" then
            local required, requiredNames = Required(quest)
            for _, list in ipairs({ quest.rewardItems, quest.additionalRewardItems }) do
                if type(list) == "table" then
                    for _, reward in ipairs(list) do
                        if type(reward) == "table" then
                            Add(reward[1], { kind = "quest", place = page, questID = quest.id, questName = quest.name,
                                giver = quest.turnin or quest.pickup, faction = quest.faction,
                                classOnly = quest.classOnly, required = required, requiredNames = requiredNames })
                        end
                    end
                end
            end
        end
    end
end

local function Build()
    index = {}
    local t = NS()
    if not t then return end
    -- Páginas em ordem alfabética: a mesma ordem de linhas em toda consulta
    local pages = {}
    for page in pairs(t.DB) do
        if type(page) == "string" then pages[#pages + 1] = page end
    end
    table.sort(pages)
    for _, page in ipairs(pages) do
        local data = t.DB[page]
        if type(data) == "table" then
            if type(data.bosses) == "table" then pcall(IndexBosses, page, data.bosses) end
            if type(data.quests) == "table" then pcall(IndexQuests, page, data.quests) end
        end
    end
end

function Source:Lookup(id)
    if not self:Available() then return {} end
    if not index then Build() end
    return index[id] or {}
end

--- Esquece o índice (os dados do addon mudaram ou para os testes).
function Source:Reset() index = nil end

-- ----------------------------------------------------------------
-- Cartão do boss (planejador)
-- ----------------------------------------------------------------

--- Nível e lugar da página ("58-60", "Western Plaguelands").
function Source:PageInfo(page)
    local t = NS()
    local data = t and t.DB[page]
    if type(data) ~= "table" then return nil end
    return data.level, data.location
end

--- Nível do boss (texto do diário, ex.: 58).
function Source:BossLevel(page, boss)
    local t = NS()
    local levels = t and type(t.BOSS_LEVELS) == "table" and t.BOSS_LEVELS[(boss and boss.fdjDungeon) or page]
    return type(levels) == "table" and type(boss) == "table" and levels[boss.name] or nil
end

--- Rótulo RARE do boss (nil se não for raro).
function Source:RareLabel(boss)
    if type(boss) ~= "table" or boss.rare ~= true then return nil end
    local t = NS()
    if boss.rareLabel and t and type(t.RareLabelText) == "function" then
        local ok, text = pcall(t.RareLabelText, boss.rareLabel)
        if ok and type(text) == "string" then return text end
    end
    return boss.rareLabel or L["RARE"]
end

--- Põe o retrato do boss (ou o ícone de trash) na textura, como na lista do diário.
function Source:SetPortrait(texture, page, boss)
    local t = NS()
    if not t or type(t.SetBossPortrait) ~= "function" then return false end
    local ok, shown = pcall(t.SetBossPortrait, texture, page, boss)
    return ok and shown == true
end

--- Abre o diário na página e no boss (ou no trash) indicados.
function Source:Open(page, bossIndex)
    local t = NS()
    if not t or type(t.OpenBossPage) ~= "function" then return false end
    local journal = rawget(_G, "ForeverDungeonJournalFrame")
    if type(journal) == "table" and not journal:IsShown() and type(t.ToggleJournal) == "function" then
        pcall(t.ToggleJournal)
    end
    return (pcall(t.OpenBossPage, page, bossIndex))
end
