-- ============================================================
--  GearTab.lua
--  Aba "Planejador" na janela de personagem do Forever: uma 7ª aba
--  lateral (mesmo visual das outras: atlas common-sidetab, máscara,
--  moldura de selecionada e brilho), abaixo da última aba visível, e um
--  espaço que cobre a janela (abaixo da borda) onde o conteúdo do
--  planejador é mostrado. Ver /bis debug charframe.
--  Troca de abas: ao abrir, o painel ativo (activeSubframe) e as peças da
--  aba de personagem ficam transparentes (SetAlpha) e as outras abas são
--  desmarcadas; ganchos em ShowSubFrame/OnModeTabClicked e no OnHide da
--  janela fecham o planejador e devolvem a opacidade.
--  Taint: o addon NUNCA abre a janela de personagem nem chama Show/Hide nos
--  painéis da Blizzard (rodaria os scripts deles em contexto contaminado, e
--  eles comparam valores secretos: erro "attempt to compare a secret number
--  value (execution tainted by ...)", visto no jogo com /bis).
--  Não altera CHARACTERFRAME_SUBFRAMES nem funções da janela (só ganchos).
-- ============================================================

local _, ns = ...
local L = ns.L

local Tab = {}
ns.GearTab = Tab

local ICON = "Interface\\Icons\\INV_Chest_Plate04"
-- Nível do espaço do planejador: acima dos painéis e do fundo da janela (níveis 2..110),
-- abaixo do retrato da classe (PortraitContainer, nível 400) e da borda (500).
local HOST_LEVEL = 300
local TAB_SIZE = 55

-- Peças da janela que só pertencem à aba de personagem e apareceriam por trás do
-- planejador (o fundo das áreas esquerda/direita é o mesmo das outras abas).
local PAPERDOLL_ONLY = { "CharacterStatsPaneScrollBox", "CharacterStatsPanePetScrollBox", "CharacterStatsPane",
    "PaperDollSidebarTabs", "CharacterFrameRightPaneToggleButton" }

local host, tab, open, previous
local savedTitle -- título da janela antes de abrir o planejador
local faded = {} -- [frame] = { alpha, mouse }: o que ficou transparente ao abrir (volta ao fechar)

local function CharacterFrame() return rawget(_G, "CharacterFrame") end

local function ModeTabs()
    local frame = CharacterFrame()
    local container = type(frame) == "table" and rawget(frame, "ModeTabs") or rawget(_G, "CharacterFrameModeTabs")
    if type(container) == "table" and type(rawget(container, "Tabs")) == "table" then return container end
end

--- A janela tem as abas laterais do Forever?
function Tab:Available() return ModeTabs() ~= nil end

function Tab:IsOpen() return open == true end
function Tab:Host() return host end
function Tab:Button() return tab end

local function Atlas(parent, layer, atlas, w, h)
    local texture = parent:CreateTexture(nil, layer)
    if ns.Skin.HasAtlas(atlas) then
        texture:SetAtlas(atlas)
    else
        texture:SetColorTexture(0.2, 0.2, 0.22, layer == "BACKGROUND" and 0.9 or 0.35)
    end
    texture:SetSize(w, h)
    texture:SetPoint("CENTER")
    return texture
end

--- Última aba visível das outras (a nossa fica logo abaixo).
local function LastTab()
    local last
    for _, other in ipairs(ModeTabs().Tabs) do
        if other ~= tab and type(other.IsShown) == "function" and other:IsShown() then last = other end
    end
    return last
end

local function Anchor()
    if not tab then return end
    local last = LastTab()
    tab:ClearAllPoints()
    if last then
        tab:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, -2)
    else
        tab:SetPoint("TOPLEFT", ModeTabs(), "TOPLEFT", 0, 0)
    end
end

local function SetChecked(other, flag)
    if type(other) == "table" and type(other.SetChecked) == "function" then pcall(other.SetChecked, other, flag) end
end

local function TabOf(frameName)
    for _, other in ipairs(ModeTabs() and ModeTabs().Tabs or {}) do
        if rawget(other, "frameName") == frameName then return other end
    end
end

--- Deixa um frame da Blizzard transparente (sem Hide: não roda os scripts dele).
--- noMouse = também deixa de receber cliques (para o que fica acima do planejador).
local function Fade(frame, noMouse)
    if type(frame) ~= "table" or faded[frame] or type(frame.SetAlpha) ~= "function" then return end
    local entry = { alpha = ns.SafeCall(frame.GetAlpha, frame) or 1 }
    if noMouse and type(frame.EnableMouse) == "function" then
        entry.mouse = ns.SafeCall(frame.IsMouseEnabled, frame)
        pcall(frame.EnableMouse, frame, false)
    end
    pcall(frame.SetAlpha, frame, 0)
    faded[frame] = entry
end

--- Texto do título da janela (só o FontString: nenhuma função da janela é chamada).
local function TitleText()
    local frame = CharacterFrame()
    local container = type(frame) == "table" and rawget(frame, "TitleContainer")
    local text = type(container) == "table" and rawget(container, "TitleText")
    if type(text) ~= "table" then text = rawget(_G, "CharacterFrameTitleText") end
    if type(text) == "table" and type(text.SetText) == "function" then return text end
end

local function SetTitle()
    local text = TitleText()
    if not text then return end
    savedTitle = text:GetText()
    text:SetText(L["Gear planner"])
end

local function RestoreTitle()
    local text = TitleText()
    if text and savedTitle then text:SetText(savedTitle) end
    savedTitle = nil
end

local function Unfade()
    for frame, entry in pairs(faded) do
        pcall(frame.SetAlpha, frame, entry.alpha)
        if entry.mouse ~= nil then pcall(frame.EnableMouse, frame, entry.mouse) end
    end
    wipe(faded)
end

--- Fecha o planejador. restore = marcar de novo a aba do painel que estava aberto.
function Tab:Close(restore)
    if not open then return end
    open = false
    host:Hide()
    tab.SelectedTexture:Hide()
    Unfade()
    -- Fechando sem trocar de aba: devolve o título. Trocando de aba, a janela já pôs o
    -- título dela antes deste gancho rodar (não pode ser sobrescrito).
    if restore then RestoreTitle() else savedTitle = nil end
    if restore and previous then SetChecked(TabOf(previous), true) end
    ns.Bus:Fire("GEAR_TAB_CLOSED")
end

--- Abre o planejador na janela de personagem, que já precisa estar aberta
--- (abri-la daqui contaminaria o código dela; ver o cabeçalho).
function Tab:Open()
    if not host then return false end
    local frame = CharacterFrame()
    if not frame:IsShown() then return false end
    if open then return true end
    previous = rawget(frame, "activeSubframe")
    Fade(type(previous) == "string" and rawget(_G, previous) or nil)
    for _, name in ipairs(PAPERDOLL_ONLY) do
        local piece = rawget(_G, name)
        if type(piece) == "table" and type(piece.IsShown) == "function" and piece:IsShown() then
            Fade(piece, name == "CharacterFrameRightPaneToggleButton") -- o botão fica acima do planejador
        end
    end
    for _, other in ipairs(ModeTabs().Tabs) do SetChecked(other, false) end
    open = true
    tab.SelectedTexture:Show()
    SetTitle()
    host:Show()
    ns.Bus:Fire("GEAR_TAB_OPENED")
    return true
end

--- Logo abaixo do retrato (o fundo do planejador não pode cobri-lo).
local function HostLevel(frame)
    local portrait = rawget(frame, "PortraitContainer")
    local ok, level = false, nil
    if type(portrait) == "table" and type(portrait.GetFrameLevel) == "function" then
        ok, level = pcall(portrait.GetFrameLevel, portrait)
    end
    if ok and type(level) == "number" and level > 150 then return level - 10 end
    return HOST_LEVEL
end

local function BuildHost()
    local frame = CharacterFrame()
    host = CreateFrame("Frame", "GearPlannerTabHost", frame)
    host:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -20)
    host:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    host:SetFrameLevel(HostLevel(frame))
    host:EnableMouse(true) -- não deixa o clique passar para o painel de baixo
    -- Sem fundo próprio: aparece o fundo das áreas da janela, o mesmo das outras abas
    host:Hide()
end

local function BuildTab()
    tab = CreateFrame("Button", "GearPlannerModeTab", ModeTabs())
    tab:SetSize(TAB_SIZE, TAB_SIZE)
    tab.Background = Atlas(tab, "BACKGROUND", "common-sidetab", TAB_SIZE, 60)
    tab.Icon = tab:CreateTexture(nil, "ARTWORK")
    tab.Icon:SetSize(50, 50)
    tab.Icon:SetPoint("CENTER", -4, 0)
    tab.Icon:SetTexture(ICON)
    if ns.Skin.HasAtlas("common-sidetab-mask") and type(tab.CreateMaskTexture) == "function" then
        local ok, mask = pcall(tab.CreateMaskTexture, tab)
        if ok and mask then
            mask:SetAtlas("common-sidetab-mask")
            mask:SetSize(TAB_SIZE, 60)
            mask:SetPoint("CENTER")
            pcall(tab.Icon.AddMaskTexture, tab.Icon, mask)
        end
    end
    tab.SelectedTexture = Atlas(tab, "OVERLAY", "common-sidetab-selected", TAB_SIZE, 60)
    tab.SelectedTexture:Hide()
    tab.HighlightTexture = Atlas(tab, "HIGHLIGHT", "common-sidetab-hover", TAB_SIZE, 60)
    tab:SetScript("OnClick", function() ns.GearWindow:Show() end)
    tab:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(L["Gear planner"], 1, 1, 1)
        GameTooltip:AddLine(L["Plan your best in slot gear."], 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    tab:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    Anchor()
end

--- Outra aba foi pedida: fecha o planejador (a janela mostra o painel pedido com o
--- código dela; o painel que estava por baixo só volta a ficar opaco).
local function OnOtherTab(frameName)
    if not open then return end
    Tab:Close(false)
    SetChecked(TabOf(frameName), true)
end

local function InstallHooks()
    local frame = CharacterFrame()
    if type(frame.ShowSubFrame) == "function" then
        hooksecurefunc(frame, "ShowSubFrame", function(_, frameName) OnOtherTab(frameName) end)
    end
    if type(frame.OnModeTabClicked) == "function" then
        hooksecurefunc(frame, "OnModeTabClicked", function(_, clicked)
            OnOtherTab(type(clicked) == "table" and rawget(clicked, "frameName") or nil)
        end)
    end
    if type(frame.UpdateTabLayout) == "function" then hooksecurefunc(frame, "UpdateTabLayout", Anchor) end
    frame:HookScript("OnHide", function() Tab:Close(true) end)
    frame:HookScript("OnShow", Anchor)
end

--- Mostra/esconde a aba conforme as opções.
function Tab:UpdateVisibility()
    if not tab then return end
    local shown = ns.Config:Get("gear.enabled") == true and ns.Config:Get("gear.characterButton") == true
    if shown then tab:Show() else tab:Hide(); self:Close(true) end
end

--- Cria a aba e o espaço (uma vez), se a janela tiver as abas laterais.
function Tab:Install()
    if tab or not self:Available() then return tab ~= nil end
    BuildHost()
    BuildTab()
    InstallHooks()
    self:UpdateVisibility()
    return true
end

ns.Bus:Subscribe("READY", function() Tab:Install() end)
ns.Bus:Subscribe("CONFIG_CHANGED", function(path)
    if type(path) == "string" and (path == "gear" or path:find("^gear%.")) then Tab:UpdateVisibility() end
end)
