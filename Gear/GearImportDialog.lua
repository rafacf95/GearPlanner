-- ============================================================
--  GearImportDialog.lua
--  Janela "Importar plano": o código (GP1, link/WHML do gear planner do
--  Wowhead ou lista de IDs/links) e o nome do plano novo, juntos.
--  - o nome se preenche sozinho com o sugerido (GearPlanCode:SuggestedName)
--    enquanto o código muda, até o jogador digitar um nome (apagar o nome
--    volta a seguir a sugestão);
--  - Importar só fica ligado com um código válido; senão um aviso curto;
--  - Enter importa, Esc fecha, Tab troca de campo.
--  Quem abre passa a ação (Open(onImport) -> onImport(código, nome)).
-- ============================================================

local _, ns = ...
local L = ns.L

local Dialog = {}
ns.GearImportDialog = Dialog

local NAME = "GearPlannerImportDialog"
local WIDTH, HEIGHT, PAD = 440, 210, 18

local frame, codeBox, nameBox, hint, importButton
local onImport
local nameTyped = false   -- o jogador digitou um nome: a sugestão não o sobrescreve
local filling = false     -- o próprio diálogo está pondo a sugestão no nome

local function Refresh()
    local code = codeBox:GetText()
    local suggested = ns.GearPlanCode:SuggestedName(code)
    importButton:SetEnabled(suggested ~= nil)
    if suggested then
        hint:SetText("")
        if not nameTyped then
            filling = true
            nameBox:SetText(suggested)
            filling = false
        end
    else
        hint:SetText(code:match("%S")
            and L["Paste a plan code, a Wowhead gear planner link or a list of item IDs or links."] or "")
    end
end

local function Import()
    if not importButton:IsEnabled() then return end
    local code, name = codeBox:GetText(), nameBox:GetText()
    frame:Hide()
    if onImport then onImport(code, name) end
end

local function Box(maxLetters, width)
    local box = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    box:SetSize(width, 22)
    box:SetAutoFocus(false)
    box:SetMaxLetters(maxLetters)
    box:SetScript("OnEnterPressed", Import)
    box:SetScript("OnEscapePressed", function() frame:Hide() end)
    return box
end

local function Build()
    frame = ns.Skin.Window(NAME, L["Import plan"], WIDTH, HEIGHT)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    tinsert(UISpecialFrames, NAME) -- Esc fecha

    local codeLabel = ns.Skin.Text(frame, L["Paste a plan code, a Wowhead gear planner link, or item IDs or links separated by spaces:"],
        "GameFontNormal")
    codeLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -34)
    codeLabel:SetWidth(WIDTH - PAD * 2)
    codeLabel:SetJustifyH("LEFT")
    codeBox = Box(4000, WIDTH - PAD * 2 - 8)
    codeBox:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 6, -72)
    codeBox:SetScript("OnTextChanged", Refresh)

    local nameLabel = ns.Skin.Text(frame, L["Name of the new plan:"], "GameFontNormal")
    nameLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -104)
    nameBox = Box(40, 240)
    nameBox:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 6, -122)
    nameBox:SetScript("OnTextChanged", function(self)
        -- Digitado pelo jogador: vale o dele; apagado: volta a seguir a sugestão
        if not filling then nameTyped = self:GetText():match("%S") ~= nil end
    end)
    codeBox:SetScript("OnTabPressed", function() nameBox:SetFocus() end)
    nameBox:SetScript("OnTabPressed", function() codeBox:SetFocus() end)

    hint = ns.Skin.Text(frame, "", "GameFontRedSmall")
    hint:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -152)
    hint:SetWidth(WIDTH - PAD * 2)
    hint:SetJustifyH("LEFT")

    local cancel = ns.Widgets.Button(frame, CANCEL or L["Cancel"], 100, function() frame:Hide() end)
    cancel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, 14)
    importButton = ns.Widgets.Button(frame, L["Import"], 100, Import)
    importButton:SetPoint("RIGHT", cancel, "LEFT", -6, 0)
    frame:Hide()
end

--- Abre a janela vazia. onImport(código, nome) roda ao importar (nome vazio = o sugerido).
function Dialog:Open(fn)
    if not frame then Build() end
    onImport, nameTyped = fn, false
    filling = true
    codeBox:SetText("")
    nameBox:SetText("")
    filling = false
    Refresh()
    frame:Show()
    codeBox:SetFocus()
end

function Dialog:Hide() if frame then frame:Hide() end end
function Dialog:IsShown() return frame ~= nil and frame:IsShown() end

--- Partes (para os testes).
function Dialog:Parts()
    return { frame = frame, code = codeBox, name = nameBox, hint = hint, import = importButton }
end
