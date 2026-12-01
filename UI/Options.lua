-- ============================================================
--  Options.lua
--  Página do addon no painel de Opções do jogo (Esc > Opções > AddOns >
--  Gear Planner), descrita como dados: cada linha é um título, uma caixa
--  de seleção (caminho em ns.Config), um texto ou um botão.
--  Também registra /bis options.
-- ============================================================

local _, ns = ...
local L = ns.L

local Options = {}
ns.Options = Options

local W = ns.Widgets
local WIDTH, LEFT, INDENT = 600, 16, 24

local function Detected(fn)
    return function() return fn() and L["Detected."] or L["Not installed."] end
end

local ROWS = {
    { header = L["Gear planner"] },
    { checkbox = "gear.enabled", label = L["Enable the gear planner"] },
    { checkbox = "gear.characterButton", label = L["Planner tab on the character window"], indent = 1 },
    { text = L["Plan your best in slot gear: one plan or more per character, with the item level and what you already have."] .. " "
             .. L["Open it with /bis or with the Planner tab on the character window (without the tab, it opens in its own window)."] },
    { button = L["Open the gear planner"], width = 200, onClick = function() ns.GearWindow:Show() end },
    { header = L["Where items come from"] },
    { checkbox = "gear.sourceJournal", label = L["Use the ForeverDungeonJournal addon"] },
    { text = Detected(function() return ns.GearItemSources:JournalDetected() end), indent = 1 },
    { checkbox = "gear.sourceQuestie", label = L["Use the Questie addon"] },
    { text = Detected(function() return ns.GearItemSources:QuestieDetected() end), indent = 1 },
    { checkbox = "gear.sourceBuiltin", label = L["Use the built-in data (works without other addons)"] },
    { text = function()
        local version = ns.GearItemSources:BuiltinVersion()
        return version and string.format(L["Data from QuestieDB and EG Link Forever (%s)."], version)
            or L["Not installed."]
    end, indent = 1 },
    { checkbox = "gear.sourceLearned", label = L["Learn sources while playing (loot, quests and profession windows)"] },
    { checkbox = "gear.showChains", label = L["Show quest chains (steps done and the next one)"] },
    { text = L["Sources show in the planner, for the selected slot. Quests for another faction or class are hidden."] },
}

local panel, category, controls = nil, nil, {}

local function Refresh()
    for _, control in ipairs(controls) do control:Refresh() end
end

local function Build()
    panel = CreateFrame("Frame", "GearPlannerOptionsPanel")
    panel.name = "Gear Planner"
    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", LEFT, -16)
    title:SetText("Gear Planner")

    local y = -48
    for _, row in ipairs(ROWS) do
        local x = LEFT + (row.indent or 0) * INDENT
        if row.header then
            local fs = W.Label(panel, row.header, "GameFontNormal")
            fs:SetPoint("TOPLEFT", x, y - 6)
            y = y - 30
        elseif row.checkbox then
            local path = row.checkbox
            local box = W.Checkbox(panel, row.label,
                function() return ns.Config:Get(path) end,
                function(value) ns.Config:Set(path, value); Refresh() end)
            box:SetPoint("TOPLEFT", x, y)
            if path ~= "gear.enabled" then
                local refresh = box.Refresh
                function box:Refresh()
                    refresh(self)
                    self:SetLocked(not ns.Config:Get("gear.enabled"))
                end
            end
            controls[#controls + 1] = box
            y = y - 28
        elseif row.text then
            local fs = W.Label(panel, "", "GameFontDisableSmall")
            fs:SetPoint("TOPLEFT", x + 4, y)
            fs:SetWidth(WIDTH - x)
            fs:SetJustifyH("LEFT")
            local source = row.text
            local control = { Refresh = function()
                fs:SetText(type(source) == "function" and source() or source)
            end }
            control.Refresh()
            controls[#controls + 1] = control
            local height = ns.SafeCall(fs.GetStringHeight, fs)
            y = y - math.max(type(height) == "number" and height or 0, 12) - 10
        elseif row.button then
            local button = W.Button(panel, row.button, row.width, row.onClick)
            button:SetPoint("TOPLEFT", x, y)
            y = y - 34
        end
    end
    panel:SetScript("OnShow", Refresh)
end

--- Abre a página do addon nas Opções do jogo.
function Options:Open()
    local settings = rawget(_G, "Settings")
    if category and type(settings) == "table" and type(settings.OpenToCategory) == "function" then
        local id = type(category.GetID) == "function" and category:GetID() or category.ID
        pcall(settings.OpenToCategory, id)
    elseif panel and type(rawget(_G, "InterfaceOptionsFrame_OpenToCategory")) == "function" then
        pcall(InterfaceOptionsFrame_OpenToCategory, panel)
    end
end

function Options:Panel() return panel end

ns.Bus:Subscribe("READY", function()
    Build()
    local settings = rawget(_G, "Settings")
    if type(settings) == "table" and type(settings.RegisterCanvasLayoutCategory) == "function" then
        local ok, result = pcall(settings.RegisterCanvasLayoutCategory, panel, panel.name)
        if ok and result then
            category = result
            pcall(settings.RegisterAddOnCategory, category)
        end
    elseif type(rawget(_G, "InterfaceOptions_AddCategory")) == "function" then
        pcall(InterfaceOptions_AddCategory, panel)
    end
end)

ns.Bus:Subscribe("CONFIG_CHANGED", function()
    if panel and panel:IsShown() then Refresh() end
end)

ns.Commands:Register("options", function() Options:Open() end, L["opens the options"])
