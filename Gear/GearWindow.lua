-- ============================================================
--  GearWindow.lua
--  Conteúdo do planejador de equipamento, montado num quadro de 631x464
--  com a disposição da janela de personagem:
--    esquerda (398 px): espaços em duas colunas, boneco 3D no meio, armas
--                       embaixo e o resumo (item level médio, quantos tem);
--    direita (233 px):  plano (seletor, novo, renomear, excluir), caixa
--                       "ID ou link do item", mensagens, detalhes do espaço
--                       selecionado (origem, chain, nota) ou os atributos,
--                       e os botões Atributos / Exportar / Importar.
--  Onde aparece: na aba "Planejador" da janela de personagem (GearTab); com
--  a opção da aba desligada, ou num cliente sem as abas laterais, numa
--  janela própria (reserva).
--  Como pôr um item: arrastar para o espaço; selecionar o espaço e dar
--  Shift+clique num link; digitar o ID / colar o link na caixa; ou digitar
--  o nome (ou parte) e escolher na janela de resultados ao lado (GearSearch).
--  Dados e regras ficam em GearPlan/GearSlots/GearItems/GearOwnership;
--  aqui só exibição e entrada do jogador. Redesenho coalescido.
-- ============================================================

local _, ns = ...
local L = ns.L

local Window = {}
ns.GearWindow = Window

local W, Skin = ns.Widgets, ns.Skin
local Slots, Plan, Items, Ownership = ns.GearSlots, ns.GearPlan, ns.GearItems, ns.GearOwnership
local Popup = ns.GearSearchPopup

local CONTENT_W, CONTENT_H = 631, 464
local LEFT_W = 398             -- largura da parte esquerda (como a da janela de personagem)
local RIGHT_X, RIGHT_W = 408, 213 -- coluna da direita (margem interna de 10)
-- Espaços como na aba de personagem: 8 posições por coluna, 43 px entre elas; a coluna
-- esquerda deixa vazias as posições da camisa e do tabardo (6 e 7), então os pulsos ficam
-- na mesma altura de lá. O topo fica abaixo do retrato da janela.
local PAD, TOP = 20, -48 -- 20 px da borda, como na aba de personagem
local SLOT = ns.GearSlotButton.SIZE
local STEP = 43
local COLUMN_HEIGHT = 7 * STEP + SLOT
local LEFT_POSITIONS = { 1, 2, 3, 4, 5, 8 } -- cabeça, pescoço, ombros, costas, peito, pulsos
local MODEL_GAP = 2      -- folga entre o boneco e as colunas
local MODEL_ZOOM = 0.85  -- câmera um pouco mais perto (boneco maior; só no DressUpModel)
-- Cena 3D da janela de personagem (/bis debug charframe): o ator gira por SetYaw, sem a
-- animação de virar o corpo que o DressUpModel faz no Forever.
local CHARACTER_SCENE_ID = 595
local SCENE_TEMPLATE = "NonInteractableModelSceneMixinTemplate"
local REDRESS_SECONDS = 0.3 -- o modelo carrega depois de SetModelByUnit: veste de novo um instante depois
local SCENE_ZOOM = 0.78       -- câmera a 78% da distância da janela de personagem (boneco ~28% maior)
local ACTOR_SCALE = 1.25      -- reserva, se a câmera não aceitar zoom: aumenta o próprio ator
local ROTATE_SPEED = 0.01
local COALESCE_SECONDS = 0.1
local NAME_POPUP, DELETE_POPUP = "WOWUTILITIES_GEAR_PLAN_NAME", "WOWUTILITIES_GEAR_PLAN_DELETE"
local NOTE_POPUP = "WOWUTILITIES_GEAR_NOTE"
local IMPORT_POPUP = "WOWUTILITIES_GEAR_IMPORT"
local ITEM_EVENTS = { "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT" }

local content, window -- quadro do conteúdo; janela própria (reserva)
local model, scene, actor -- boneco: cena com ator (como a janela de personagem) ou DressUpModel (reserva)
local dropdown, input, status, summary, detailsScroll, detailsChild, statsArea
local buttons = {}   -- [slotID] = botão
local enchantButtons = {} -- [slotID] = espaço pequeno do encantamento
local selected       -- slotID selecionado (ou nil)
local selectedEnchant = false -- o selecionado é o encantamento do espaço (não o item)
local modelView -- frame do boneco (cena ou DressUpModel): os espaços pequenos ficam acima dele
local RaiseEnchants -- (definida perto de BuildSlots)
local Enchants = ns.GearEnchants
local queued = false

local function Enabled() return ns.Config:Get("gear.enabled") == true end

local function Visible() return content ~= nil and content:IsVisible() end

local function Say(text)
    print("|cff66ccffGear Planner|r: " .. text)
end

local function SetStatus(text, isError)
    if not status then return end
    status:SetText(text or "")
    if isError then status:SetTextColor(1, 0.35, 0.35) else status:SetTextColor(0.6, 1, 0.6) end
end

-- ----------------------------------------------------------------
-- Seleção e entrada de itens
-- ----------------------------------------------------------------

--- Origem do item do espaço selecionado na coluna da direita: dungeons com os
--- cartões dos bosses (clicáveis) e o resto em texto (GearSourceView).
--- Sem seleção: as instruções de uso.
local function UpdateDetails()
    if not detailsChild then return end
    local entry = selected and Plan:Get(selected)
    local height
    if entry and selectedEnchant then
        -- Encantamento selecionado: de onde ele vem (ou como escolher um)
        if entry.enchant then
            height = ns.GearSourceView:Render(detailsChild, RIGHT_W - 22, Enchants:Effect(entry.enchant),
                Enchants:Detail(selected, entry.enchant, entry.enchantSpell))
        else
            height = ns.GearSourceView:Render(detailsChild, RIGHT_W - 22, nil, nil, nil,
                L["Choose an enchant from the list next to the planner, or type to filter it."])
        end
    elseif not entry then
        height = ns.GearSourceView:Render(detailsChild, RIGHT_W - 22, nil, nil, nil,
            L["Drag items onto the slots, or select a slot and Shift+click an item link. Right-click a slot for options."])
    else
        local info = Items:Info(entry.id, entry.link)
        height = ns.GearSourceView:Render(detailsChild, RIGHT_W - 22, info.name or ("#" .. entry.id),
            ns.GearItemSources:Detail(entry.id), entry.note)
    end
    -- Altura do conteúdo da rolagem acompanha o que foi desenhado
    detailsChild:SetHeight(math.max((type(height) == "number" and height or 0) + 8, 20))
end

--- Seleciona o espaço (enchant = o espaço pequeno do encantamento) ou nada (nil).
local function Select(slotID, enchant)
    selected = slotID
    selectedEnchant = slotID ~= nil and enchant == true
    for id, button in pairs(buttons) do button:SetSelected(id == slotID and not selectedEnchant) end
    for id, button in pairs(enchantButtons) do button:SetSelected(id == slotID and selectedEnchant) end
    UpdateDetails()
end

local REASONS = {
    notEquipment = function() return L["This item cannot be equipped."] end,
    notFound = function() return L["Item not found."] end,
    wrongSlot = function(slotID)
        local slot = Slots:Get(slotID)
        return string.format(L["This item does not fit the %s slot."], slot and slot.label or "?")
    end,
}

-- ----------------------------------------------------------------
-- Pesquisa pelo nome (GearSearch + GearSearchPopup)
-- ----------------------------------------------------------------

local SEARCH_DELAY = 0.2 -- segundos depois da última tecla
local searchToken = 0

local ENCHANT_COLOR = { 0.2, 1, 0.2 }

--- Lista de encantamentos do espaço selecionado (filtrada por `text`), na janela ao lado.
function Window:ShowEnchants(text)
    if not (selected and selectedEnchant) then return end
    local slotID = selected
    -- Só os encantamentos que servem para o item planejado (ex.: "2H Weapon" só em arma de duas mãos)
    local entry = Plan:Get(slotID)
    local options = Enchants:Find(slotID, text, entry and entry.id)
    local list = {}
    for i, option in ipairs(options) do
        local effect, label = Enchants:Effect(option.enchant), Enchants:Label(option)
        list[i] = { id = i, name = effect .. "  |cff9d9d9d" .. label .. "|r", icon = Enchants:Icon(option),
            color = ENCHANT_COLOR, tooltip = function(tip)
                tip:AddLine(effect, ENCHANT_COLOR[1], ENCHANT_COLOR[2], ENCHANT_COLOR[3])
                tip:AddLine(label, 1, 1, 1)
            end }
    end
    Popup:Show(list, false, { "TOPLEFT", content, "TOPRIGHT", 6, -104 }, function(index)
        local option = options[index]
        if not option then return end
        Plan:SetEnchant(slotID, option.enchant, option.spell)
        if input then input:SetText("") end
        SetStatus(string.format(L["%s enchant: %s."], Slots:Get(slotID).label, Enchants:Effect(option.enchant)))
    end)
end

function Window:Search()
    local text = input and input:GetText() or ""
    -- Com o encantamento selecionado, a caixa filtra a lista de encantamentos
    if selected and selectedEnchant then
        self:ShowEnchants(text)
        return
    end
    if not ns.GearSearch:IsQuery(text) then
        Popup:Hide()
        return
    end
    local list, more = ns.GearSearch:Find(text, selected)
    -- Ao lado do planejador, na altura da caixa
    Popup:Show(list, more, { "TOPLEFT", content, "TOPRIGHT", 6, -104 }, function(id) Window:AddItem(id, selected) end)
end

local function QueueSearch()
    searchToken = searchToken + 1
    local token = searchToken
    if C_Timer and C_Timer.After then
        C_Timer.After(SEARCH_DELAY, function() if token == searchToken then Window:Search() end end)
    else
        Window:Search()
    end
end

--- Põe no plano o item de `text` (ID ou link), no espaço `slotID` ou no escolhido pelo tipo.
--- Devolve o espaço usado ou nil (e mostra o motivo).
function Window:AddItem(text, slotID)
    local id, link = Items:Parse(text)
    if not id then
        SetStatus(L["Type an item ID or paste an item link."], true)
        return nil
    end
    local equipLoc = Items:Basic(link or id)
    if not equipLoc and not Items:Exists(id) then
        SetStatus(L["Item not found."], true)
        return nil
    end
    local slot, reason = Plan:Place({ id = id, link = link, equipLoc = equipLoc }, slotID)
    if not slot then
        SetStatus((REASONS[reason] or REASONS.notFound)(slotID), true)
        return nil
    end
    Items:Request(id)
    local info = Items:Info(id, link)
    SetStatus(string.format(L["%s added to %s."], info.name or ("#" .. id), Slots:Get(slot).label))
    if input then input:SetText("") end
    Popup:Hide()
    Select(nil)
    return slot
end

--- Item que está no cursor (arrastado das bolsas/banco), ou nil.
local function CursorItem()
    local fn = rawget(_G, "GetCursorInfo")
    if type(fn) ~= "function" then return nil end
    local kind, id, link = ns.SafeCall(fn)
    if kind ~= "item" or type(id) ~= "number" then return nil end
    return link or id
end

local function DropCursor(button)
    local item = CursorItem()
    if not item then return false end
    local fn = rawget(_G, "ClearCursor")
    if type(fn) == "function" then pcall(fn) end
    Window:AddItem(item, button.slot.id)
    return true
end

local ACTIONS = {
    click = function(button)
        if DropCursor(button) then return end
        Popup:Hide()
        if selected == button.slot.id and not selectedEnchant then Select(nil) else Select(button.slot.id) end
        if selected then SetStatus(string.format(L["%s selected: Shift+click an item link or type its ID."], button.slot.label)) end
    end,
    drop = function(button) DropCursor(button) end,
    clear = function(button) Plan:Clear(button.slot.id) end,
    note = function(button) Window:EditNote(button.slot.id) end,
    useEquipped = function(button)
        local link = ns.SafeCall(GetInventoryItemLink, "player", button.slot.id)
        if link then Window:AddItem(link, button.slot.id) end
    end,
}

--- Espaço pequeno do encantamento: clique seleciona e abre a lista; direito remove.
local ENCHANT_ACTIONS = {
    enchant = function(button)
        local id = button.slot.id
        if not Plan:Get(id) then
            SetStatus(L["Put an item in this slot first."], true)
            return
        end
        if selected == id and selectedEnchant then
            Select(nil)
            Popup:Hide()
            return
        end
        Select(id, true)
        if input then input:SetText("") end
        SetStatus(string.format(L["%s enchant selected: choose one in the list or type to filter it."], button.slot.label))
        Window:ShowEnchants("")
    end,
    clearEnchant = function(button) Plan:SetEnchant(button.slot.id, nil) end,
}

--- Shift+clique num link com o planejador visível: vai para a caixa (se ela tem o foco)
--- ou direto para o espaço selecionado.
local function OnInsertLink(link)
    if not Visible() or type(link) ~= "string" or not link:find("|Hitem:", 1, true) then return end
    if input and input:HasFocus() then
        input:SetText(link)
    elseif selected then
        Window:AddItem(link, selected)
    end
end

-- ----------------------------------------------------------------
-- Desenho
-- ----------------------------------------------------------------

--- Itens do plano para vestir ("item:<id>" quando não há link).
local function PlanLinks()
    local links, plan = {}, Plan:Active()
    for _, slot in ipairs(Slots:All()) do
        local entry = plan and plan.items[slot.id]
        if entry then links[#links + 1] = entry.link or ("item:" .. entry.id) end
    end
    return links
end

local function WearOn(target)
    pcall(target.Undress, target)
    for _, link in ipairs(PlanLinks()) do pcall(target.TryOn, target, link) end
end

--- Veste o plano no boneco. reload = carregar o personagem de novo (só ao abrir:
--- nas mudanças do plano só troca a roupa, sem desfazer o giro).
local baseZoom -- distância original da câmera (o zoom não acumula a cada abertura)

--- Aproxima a câmera da cena; sem a API de zoom, aumenta o ator.
local function ApplyZoom()
    if not (scene and actor) then return end
    local camera = rawget(scene, "activeCamera")
    if type(camera) ~= "table" and type(scene.GetActiveCamera) == "function" then camera = ns.SafeCall(scene.GetActiveCamera, scene) end
    if type(camera) == "table" and type(camera.GetZoomDistance) == "function" and type(camera.SetZoomDistance) == "function" then
        baseZoom = baseZoom or ns.SafeCall(camera.GetZoomDistance, camera)
        if type(baseZoom) == "number" and baseZoom > 0 then
            if type(camera.SetMinZoomDistance) == "function" then pcall(camera.SetMinZoomDistance, camera, baseZoom * SCENE_ZOOM * 0.5) end
            pcall(camera.SetZoomDistance, camera, baseZoom * SCENE_ZOOM)
            if type(camera.SnapToTargetInterpolationZoom) == "function" then pcall(camera.SnapToTargetInterpolationZoom, camera) end
            return
        end
    end
    if type(actor.SetScale) == "function" then pcall(actor.SetScale, actor, ACTOR_SCALE) end
end

local function TryOnPlan(reload)
    if actor then
        if reload then
            pcall(actor.SetModelByUnit, actor, "player", false, false)
            if type(actor.SetSheathed) == "function" then pcall(actor.SetSheathed, actor, false) end
            ApplyZoom()
        end
        WearOn(actor)
        if C_Timer and C_Timer.After then C_Timer.After(REDRESS_SECONDS, function() if actor then WearOn(actor) end end) end
    elseif model then
        pcall(model.SetUnit, model, "player")
        WearOn(model)
    end
end

local function Summary(plan)
    local total, count, planned, owned = 0, 0, 0, 0
    for _, slot in ipairs(Slots:All()) do
        local entry = plan and plan.items[slot.id]
        if entry then
            planned = planned + 1
            local info = Items:Info(entry.id, entry.link)
            if type(info.ilvl) == "number" then
                -- Arma de duas mãos conta pelos dois espaços (como no jogo)
                local weight = (slot.id == Slots.MAIN_HAND and Slots:IsTwoHand(entry.equipLoc)
                    and not plan.items[Slots.OFF_HAND]) and 2 or 1
                total, count = total + info.ilvl * weight, count + weight
            end
            if Ownership:Where(entry.id) then owned = owned + 1 end
        end
    end
    local average = count > 0 and string.format("%.1f", total / count) or "-"
    return string.format(L["Average item level: %s  |  Owned: %d of %d planned"], average, owned, planned)
end

function Window:Refresh()
    queued = false
    if not content then return end
    local plan = Plan:Active()
    for _, slot in ipairs(Slots:All()) do
        local entry = plan and plan.items[slot.id]
        local info = entry and Items:Info(entry.id, entry.link)
        buttons[slot.id]:SetItem(info, entry and Ownership:Where(entry.id), entry and entry.note)
        local enchantButton = enchantButtons[slot.id]
        if enchantButton then
            local option = entry and entry.enchant and Enchants:Option(slot.id, entry.enchant, entry.enchantSpell)
            enchantButton:SetEnchant(entry ~= nil, option and Enchants:Icon(option),
                entry and entry.enchant and Enchants:Effect(entry.enchant), option and Enchants:Label(option))
        end
    end
    UpdateDetails()
    if dropdown and dropdown.Refresh then dropdown:Refresh() end
    if summary then summary:SetText(Summary(plan)) end
    ns.GearStatsPanel:Refresh()
end

local function Queue()
    if queued or not Visible() then return end
    queued = true
    if C_Timer and C_Timer.After then C_Timer.After(COALESCE_SECONDS, function() Window:Refresh() end) else Window:Refresh() end
end

-- ----------------------------------------------------------------
-- Popups (nome do plano, nota, importar, excluir)
-- ----------------------------------------------------------------

local function EditBoxOf(dialog)
    if type(dialog) ~= "table" then return nil end
    if type(dialog.GetEditBox) == "function" then
        local ok, box = pcall(dialog.GetEditBox, dialog)
        if ok and type(box) == "table" then return box end
    end
    return type(dialog.editBox) == "table" and dialog.editBox or (type(dialog.EditBox) == "table" and dialog.EditBox or nil)
end

local function AcceptName(dialog, data)
    local box = EditBoxOf(dialog)
    if box and data and data.onAccept then data.onAccept(box:GetText()) end
end

local function TextPopup(button1, maxLetters)
    return {
        text = "%s", button1 = button1, button2 = CANCEL or "Cancel",
        hasEditBox = 1, maxLetters = maxLetters,
        OnShow = function(dialog, data)
            local box = EditBoxOf(dialog)
            if box then box:SetText(data and data.initial or ""); box:SetFocus() end
        end,
        OnAccept = AcceptName,
        EditBoxOnEnterPressed = function(box)
            local dialog = box:GetParent()
            AcceptName(dialog, dialog.data)
            dialog:Hide()
        end,
        EditBoxOnEscapePressed = function(box) box:GetParent():Hide() end,
        timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
end

local function RegisterPopups()
    if type(StaticPopupDialogs) ~= "table" or StaticPopupDialogs[NAME_POPUP] then return end
    StaticPopupDialogs[NAME_POPUP] = TextPopup(OKAY or "OK", 40)
    StaticPopupDialogs[NOTE_POPUP] = TextPopup(OKAY or "OK", 200)
    StaticPopupDialogs[IMPORT_POPUP] = TextPopup(L["Import"], 4000)
    StaticPopupDialogs[DELETE_POPUP] = {
        text = L["Delete the plan \"%s\"?"], button1 = L["Delete"], button2 = CANCEL or "Cancel",
        OnAccept = function(_, data) if data and data.onAccept then data.onAccept() end end,
        timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
end

local function AskText(which, title, initial, onAccept)
    RegisterPopups()
    if type(StaticPopup_Show) ~= "function" then return end
    StaticPopup_Show(which, title, nil, { initial = initial, onAccept = onAccept })
end

function Window:NewPlan()
    AskText(NAME_POPUP, L["Name of the new plan:"], "", function(name)
        if not Plan:Create(name) then SetStatus(L["Type a name for the plan."], true) end
    end)
end

function Window:RenamePlan()
    local plan = Plan:Active()
    AskText(NAME_POPUP, L["New name of the plan:"], plan and plan.name or "", function(name)
        if not Plan:Rename(Plan:ActiveIndex(), name) then SetStatus(L["Type a name for the plan."], true) end
    end)
end

--- Nota do jogador no espaço (vazia apaga).
function Window:EditNote(slotID)
    local entry = Plan:Get(slotID)
    if not entry then return end
    local slot = Slots:Get(slotID)
    AskText(NOTE_POPUP, string.format(L["Note for %s (empty deletes):"], slot and slot.label or "?"), entry.note or "",
        function(text) Plan:SetNote(slotID, text) end)
end

--- Código do plano ativo numa caixa de texto já selecionada (Ctrl+C).
function Window:ExportPlan()
    local code = ns.GearPlanCode:Export()
    if not code then return end
    ns.TextWindow:Show(L["Gear plan code"], code)
end

--- Cria um plano novo a partir de um código ou de uma lista de IDs/links.
--- Importa `text` como plano novo chamado `name` (vazio = o nome sugerido).
function Window:ImportText(text, name)
    local added, skipped, name, missingEnchants = ns.GearPlanCode:Import(text, name)
    if not added then
        SetStatus(L["Paste a plan code, a Wowhead gear planner link or a list of item IDs or links."], true)
        return nil
    end
    local message = string.format(L["Plan \"%s\" created: %d item(s) added, %d skipped."], name, added, skipped)
    if missingEnchants and missingEnchants > 0 then
        message = message .. " " .. string.format(L["%d enchant(s) not found."], missingEnchants)
    end
    SetStatus(message, skipped > 0 or (missingEnchants or 0) > 0)
    return added
end

function Window:ImportPlan()
    -- Duas etapas: o código e depois o nome do plano novo (já com o sugerido)
    AskText(IMPORT_POPUP, L["Paste a plan code, a Wowhead gear planner link, or item IDs or links separated by spaces:"], "",
        function(text)
            local suggested = ns.GearPlanCode:SuggestedName(text)
            if not suggested then
                SetStatus(L["Paste a plan code, a Wowhead gear planner link or a list of item IDs or links."], true)
                return
            end
            AskText(NAME_POPUP, L["Name of the imported plan:"], suggested, function(name) Window:ImportText(text, name) end)
        end)
end

function Window:DeletePlan()
    if #Plan:Plans() <= 1 then
        SetStatus(L["You need at least one plan."], true)
        return
    end
    RegisterPopups()
    local plan, index = Plan:Active(), Plan:ActiveIndex()
    if type(StaticPopup_Show) ~= "function" then return end
    StaticPopup_Show(DELETE_POPUP, plan.name, nil, { onAccept = function() Plan:Delete(index) end })
end

--- Alterna a coluna da direita entre os detalhes do espaço e a soma de atributos.
function Window:ToggleStats()
    if not statsArea then return end
    ns.GearStatsPanel:Toggle(statsArea)
    local showing = ns.GearStatsPanel:IsShown()
    if showing then detailsScroll:Hide() else detailsScroll:Show() end
end

-- ----------------------------------------------------------------
-- Montagem do conteúdo
-- ----------------------------------------------------------------

local function PlanItems()
    local list = {}
    for i, plan in ipairs(Plan:Plans()) do list[#list + 1] = { id = i, label = plan.name } end
    return list
end

--- Cena igual à da janela de personagem, com o ator do jogador (nil se o cliente não tiver).
local function CreateScene()
    local ok, created = pcall(CreateFrame, "ModelScene", nil, content, SCENE_TEMPLATE)
    if not ok or type(created) ~= "table" or type(created.TransitionToModelSceneID) ~= "function" then return nil end
    pcall(created.TransitionToModelSceneID, created, CHARACTER_SCENE_ID,
        rawget(_G, "CAMERA_TRANSITION_TYPE_IMMEDIATE") or 1, rawget(_G, "CAMERA_MODIFICATION_TYPE_DISCARD") or 1, true)
    local player = ns.SafeCall(created.GetPlayerActor, created)
    if type(player) ~= "table" or type(player.TryOn) ~= "function" or type(player.SetYaw) ~= "function" then
        created:Hide()
        return nil
    end
    return created, player
end

local function BuildModel()
    scene, actor = CreateScene()
    local view = scene
    if not view then
        local ok, created = pcall(CreateFrame, "DressUpModel", nil, content)
        if not ok or type(created) ~= "table" then return end
        model, view = created, created
        if type(model.SetCamDistanceScale) == "function" then pcall(model.SetCamDistanceScale, model, MODEL_ZOOM) end
    end
    modelView = view
    -- Ocupa todo o espaço entre as colunas, do alto da janela até as armas
    view:SetPoint("TOPLEFT", content, "TOPLEFT", PAD + SLOT + MODEL_GAP, -4)
    view:SetPoint("BOTTOMRIGHT", content, "TOPLEFT", LEFT_W - PAD - SLOT - MODEL_GAP, TOP - COLUMN_HEIGHT)
    -- Girar arrastando com o mouse (na cena só muda o ângulo do ator, sem animação)
    local rotation, lastX = 0, nil
    view:EnableMouse(true)
    view:SetScript("OnMouseDown", function() lastX = ns.SafeCall(GetCursorPosition) end)
    view:SetScript("OnMouseUp", function() lastX = nil end)
    view:SetScript("OnUpdate", function(self)
        if not lastX then return end
        local x = ns.SafeCall(GetCursorPosition)
        if type(x) ~= "number" then return end
        local delta = (x - lastX) * ROTATE_SPEED
        lastX = x
        if actor then
            local yaw = ns.SafeCall(actor.GetYaw, actor)
            pcall(actor.SetYaw, actor, (type(yaw) == "number" and yaw or 0) + delta)
        else
            rotation = rotation + delta
            pcall(self.SetRotation, self, rotation)
        end
    end)
end

--- Espaços pequenos acima do boneco (a cena ocupa a área entre as colunas e pegaria o clique).
--- Refeito a cada abertura: trocar de pai (aba / janela própria) pode mudar os níveis.
RaiseEnchants = function()
    local level = modelView and ns.SafeCall(modelView.GetFrameLevel, modelView)
    if type(level) ~= "number" then return end
    for _, button in pairs(enchantButtons) do
        local own = ns.SafeCall(button.GetFrameLevel, button)
        if type(own) ~= "number" or own <= level then button:SetFrameLevel(level + 5) end
    end
end

local function BuildSlots()
    local left, right, bottom = Slots:Column("left"), Slots:Column("right"), Slots:Column("bottom")
    -- Espaço pequeno do encantamento do lado de dentro (voltado para o boneco; armas: em cima).
    -- Fica num nível acima do boneco: a cena ocupa a área entre as colunas e pegaria o clique.
    local function Enchant(b, slot, side)
        if not Enchants:HasSlot(slot.id) then return end
        local e = ns.GearSlotButton:CreateEnchant(content, slot, ENCHANT_ACTIONS)
        if side == "left" then
            e:SetPoint("LEFT", b, "RIGHT", 5, 0)
        elseif side == "right" then
            e:SetPoint("RIGHT", b, "LEFT", -5, 0)
        else
            e:SetPoint("BOTTOM", b, "TOP", 0, 5)
        end
        enchantButtons[slot.id] = e
        RaiseEnchants()
    end
    for i, slot in ipairs(left) do
        local b = ns.GearSlotButton:Create(content, slot, ACTIONS)
        local position = LEFT_POSITIONS[i] or i
        b:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, TOP - (position - 1) * STEP)
        buttons[slot.id] = b
        Enchant(b, slot, "left")
    end
    for i, slot in ipairs(right) do
        local b = ns.GearSlotButton:Create(content, slot, ACTIONS)
        b:SetPoint("TOPLEFT", content, "TOPLEFT", LEFT_W - PAD - SLOT, TOP - (i - 1) * STEP)
        buttons[slot.id] = b
        Enchant(b, slot, "right")
    end
    local spacing = SLOT + 6
    local startX = LEFT_W / 2 - SLOT / 2 - ((#bottom - 1) * spacing) / 2
    for i, slot in ipairs(bottom) do
        local b = ns.GearSlotButton:Create(content, slot, ACTIONS)
        b:SetPoint("TOPLEFT", content, "TOPLEFT", startX + (i - 1) * spacing, TOP - COLUMN_HEIGHT - 8)
        buttons[slot.id] = b
        Enchant(b, slot, "top")
    end
    summary = Skin.Text(content, "", "GameFontHighlightSmall")
    summary:SetPoint("BOTTOM", content, "BOTTOMLEFT", LEFT_W / 2, 6)
end

--- Botões em fileira ocupando a largura da coluna da direita.
local function Row(specs, y)
    local width = math.floor((RIGHT_W - 3 * (#specs - 1)) / #specs)
    for i, spec in ipairs(specs) do
        local b = W.Button(content, spec[1], width, spec[2])
        b:SetPoint("TOPLEFT", content, "TOPLEFT", RIGHT_X + (i - 1) * (width + 3), y)
    end
end

local function BuildRight()
    local label = Skin.Text(content, L["Plan:"], "GameFontNormal")
    label:SetPoint("TOPLEFT", content, "TOPLEFT", RIGHT_X, -12)
    dropdown = Skin.Dropdown(content, PlanItems, function() return Plan:ActiveIndex() end,
        function(index) Plan:Select(index) end, RIGHT_W)
    dropdown:SetPoint("TOPLEFT", content, "TOPLEFT", RIGHT_X, -30)
    Row({ { L["New"], function() Window:NewPlan() end },
          { L["Rename"], function() Window:RenamePlan() end },
          { L["Delete"], function() Window:DeletePlan() end } }, -60)

    local itemLabel = Skin.Text(content, L["Item name, ID or link:"], "GameFontNormal")
    itemLabel:SetPoint("TOPLEFT", content, "TOPLEFT", RIGHT_X, -94)
    input = CreateFrame("EditBox", "GearPlannerItemInput", content, "InputBoxTemplate")
    input:SetSize(RIGHT_W - 78, 22)
    input:SetAutoFocus(false)
    input:SetPoint("TOPLEFT", content, "TOPLEFT", RIGHT_X + 6, -110)
    -- Nome (ou parte): resultados na janela ao lado; Enter escolhe o marcado, setas andam, Esc fecha
    input:SetScript("OnTextChanged", function(_, userInput) if userInput then QueueSearch() end end)
    input:SetScript("OnArrowPressed", function(_, key)
        if key == "UP" then Popup:Move(-1) elseif key == "DOWN" then Popup:Move(1) end
    end)
    input:SetScript("OnEnterPressed", function(self)
        if Popup:IsShown() and Popup:Pick() then return end
        Window:AddItem(self:GetText(), selected)
    end)
    input:SetScript("OnEscapePressed", function(self)
        if Popup:IsShown() then Popup:Hide() else self:ClearFocus() end
    end)
    local add = W.Button(content, L["Add"], 70, function() Window:AddItem(input:GetText(), selected) end)
    add:SetPoint("TOPLEFT", content, "TOPLEFT", RIGHT_X + RIGHT_W - 70, -110)

    status = Skin.Text(content, "", "GameFontHighlightSmall")
    status:SetPoint("TOPLEFT", content, "TOPLEFT", RIGHT_X, -138)
    status:SetWidth(RIGHT_W)
    status:SetJustifyH("LEFT")

    -- Área de detalhes (com rolagem) e, no mesmo lugar, a soma de atributos
    statsArea = CreateFrame("Frame", nil, content)
    statsArea:SetPoint("TOPLEFT", content, "TOPLEFT", RIGHT_X, -172)
    statsArea:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -10, 44)
    detailsScroll, detailsChild = Skin.Scroll(content, RIGHT_W - 18)
    detailsScroll:SetPoint("TOPLEFT", statsArea, "TOPLEFT", 0, 0)
    detailsScroll:SetPoint("BOTTOMRIGHT", statsArea, "BOTTOMRIGHT", -18, 0)

    Row({ { L["Stats"], function() Window:ToggleStats() end },
          { L["Export"], function() Window:ExportPlan() end },
          { L["Import"], function() Window:ImportPlan() end } }, -(CONTENT_H - 36))
end

local function BuildContent()
    content = CreateFrame("Frame", "GearPlannerContent", UIParent)
    content:SetSize(CONTENT_W, CONTENT_H)
    content:Hide()
    BuildModel()
    BuildSlots()
    BuildRight()
    -- O Questie leva alguns segundos para preparar os dados após o login: a cada abertura
    -- as origens são consultadas de novo (nada fica preso a uma consulta feita cedo demais)
    content:SetScript("OnShow", function()
        ns.GearItemSources:Reset()
        ns.GearQuestChain:Reset()
        RaiseEnchants()
        TryOnPlan(true)
        Window:Refresh()
    end)
    content:SetScript("OnHide", function() Select(nil); SetStatus(""); Popup:Hide() end)
end

-- ----------------------------------------------------------------
-- Onde o conteúdo aparece: aba da janela de personagem ou janela própria
-- ----------------------------------------------------------------

--- A aba só é usada com a janela de personagem já aberta: abrir a janela a partir do
--- addon (/bis) contamina o código dela (erro de valor secreto, ver GearTab).
--- Fechada, o planejador abre na janela própria.
local function UseTab()
    local character = rawget(_G, "CharacterFrame")
    return ns.Config:Get("gear.characterButton") == true and ns.GearTab:Install() and ns.GearTab:Host() ~= nil
        and type(character) == "table" and character:IsShown()
end

local function Attach(parent)
    content:SetParent(parent)
    content:ClearAllPoints()
    if parent == window then
        content:SetPoint("TOPLEFT", window, "TOPLEFT", 4, -28)
    else
        content:SetAllPoints(parent)
    end
    content:Show()
end

local function SavePosition()
    if not (ns.db and ns.db.ui) then return end
    local point, _, relPoint, x, y = window:GetPoint(1)
    if point then ns.db.ui.gearWindow = { point = point, relPoint = relPoint, x = x, y = y } end
end

local function BuildWindow()
    window = Skin.Window("GearPlannerWindow", L["Gear planner"], CONTENT_W + 8, CONTENT_H + 34)
    window:SetFrameStrata("HIGH")
    window:SetMovable(true)
    window:SetClampedToScreen(true)
    window:EnableMouse(true)
    window:RegisterForDrag("LeftButton")
    window:SetScript("OnDragStart", window.StartMoving)
    window:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); SavePosition() end)
    local saved = ns.db and ns.db.ui and ns.db.ui.gearWindow
    if saved and saved.point then
        window:SetPoint(saved.point, UIParent, saved.relPoint or saved.point, saved.x or 0, saved.y or 0)
    else
        window:SetPoint("CENTER")
    end
    window:Hide()
    tinsert(UISpecialFrames, "GearPlannerWindow") -- ESC fecha
end

function Window:Show()
    if not Enabled() then
        Say(L["The gear planner is turned off. Turn it on in Options > AddOns > Gear Planner."])
        return
    end
    if not content then BuildContent() end
    if UseTab() then
        if window then window:Hide() end
        Attach(ns.GearTab:Host())
        ns.GearTab:Open()
    else
        if not window then BuildWindow() end
        Attach(window)
        window:Show()
    end
end

function Window:Hide()
    if ns.GearTab:IsOpen() then ns.GearTab:Close(true) end
    if window then window:Hide() end
end

function Window:IsShown() return Visible() end
function Window:Toggle() if self:IsShown() then self:Hide() else self:Show() end end

--- Partes do planejador para os testes (nil antes de abrir).
function Window:Parts()
    return { frame = content, window = window, model = model, scene = scene, actor = actor, input = input,
             status = status, summary = summary,
             buttons = buttons, enchantButtons = enchantButtons, selected = selected,
             selectedEnchant = selectedEnchant, statsArea = statsArea }
end

-- ----------------------------------------------------------------
-- Ligações
-- ----------------------------------------------------------------

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Queue)

ns.Bus:Subscribe("READY", function()
    for _, event in ipairs(ITEM_EVENTS) do pcall(events.RegisterEvent, events, event) end
    -- O Shift+clique passa por ChatEdit_InsertLink ou, em clientes mais novos, por
    -- ChatFrameUtil.InsertLink (que podem chamar um ao outro): o mesmo link no mesmo
    -- instante só conta uma vez.
    local lastLink, lastTime
    local function Hooked(link)
        local now = ns.SafeCall(GetTime)
        if link == lastLink and now == lastTime then return end
        lastLink, lastTime = link, now
        pcall(OnInsertLink, link)
    end
    if type(rawget(_G, "ChatEdit_InsertLink")) == "function" then
        hooksecurefunc("ChatEdit_InsertLink", Hooked)
    end
    local util = rawget(_G, "ChatFrameUtil")
    if type(util) == "table" and type(util.InsertLink) == "function" then
        hooksecurefunc(util, "InsertLink", Hooked)
    end
end)

ns.Bus:Subscribe("GEAR_PLAN_CHANGED", function()
    if Visible() then TryOnPlan() end -- veste de novo com o plano atualizado
    Queue()
end)
ns.Bus:Subscribe("GEAR_OWNERSHIP_CHANGED", Queue)
ns.Bus:Subscribe("GEAR_SOURCES_CHANGED", Queue)
-- Fechar a aba (outra aba escolhida ou janela fechada) esconde o conteúdo
ns.Bus:Subscribe("GEAR_TAB_CLOSED", function()
    if content and content:GetParent() == ns.GearTab:Host() then content:Hide() end
end)
ns.Bus:Subscribe("CONFIG_CHANGED", function(path)
    if type(path) ~= "string" or not (path == "gear" or path:find("^gear%.")) then return end
    if not Enabled() then Window:Hide() end
end)

-- /bis (ou /gearplanner) sem argumentos abre e fecha o planejador
ns.Commands:SetDefault(function() Window:Toggle() end)
