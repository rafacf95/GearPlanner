-- ============================================================
--  harness.lua — WoW simulado + testes do Gear Planner.
--  Rodado por tests/run.py (lupa, Lua 5.1), uma vez por variação.
--  Entradas (globais definidas pelo run.py):
--    HARNESS_ROOT    pasta do addon
--    HARNESS_FILES   arquivos na ordem do .toc
--    HARNESS_VARIANT { name, locale, noTemplates }
--  Devolve { fail = n, pass = n, lines = { ... } }.
--
--  Organização:
--    1. Núcleo do simulador (H): tempo, eventos, erros, prints.
--    2. Widgets (frames, texturas, textos) com geometria simples.
--    3. APIs do jogo (unidades, itens, bolsas, voo, tooltip...).
--    4. Variação (locale, LibEditMode, LibSharedMedia, banco legado...).
--    5. Carga do addon na ordem do .toc e boot (ADDON_LOADED).
--    6. Testes, um bloco por módulo.
--  Os testes compartilham o estado do jogo e rodam em ordem.
-- ============================================================

local VARIANT = HARNESS_VARIANT
local unpack = unpack or table.unpack

-- ================================================================
-- 1. Núcleo do simulador
-- ================================================================

local H = { now = 1000, timers = {}, errors = {}, printed = {}, all = {}, eventFrames = {} }

local originals = {} -- set(nome, valor) guarda o valor original UMA vez (restore() volta a ele)

--- Troca uma global durante um teste; restore() devolve todas ao valor original.
local function set(name, value)
    if originals[name] == nil then originals[name] = { value = rawget(_G, name) } end
    rawset(_G, name, value)
end

local function restore()
    for name, saved in pairs(originals) do rawset(_G, name, saved.value) end
    originals = {}
end

function GetTime() return H.now end
time = os.time
date = os.date

C_Timer = {
    After = function(delay, fn)
        H.timers[#H.timers + 1] = { at = H.now + (delay or 0), fn = fn, seq = #H.timers + 1 }
    end,
}

--- Avança o relógio, roda os timers vencidos (inclusive os criados por eles) e,
--- no fim, um OnUpdate dos frames visíveis (no jogo ele roda a cada quadro).
function H.advance(seconds)
    H.runTimers(seconds)
    local elapsed = seconds or 0
    for _, obj in ipairs(H.all) do
        local s = rawget(obj, "__h")
        if s.scripts and s.scripts.OnUpdate and obj:IsVisible() then H.script(obj, "OnUpdate", elapsed) end
    end
end

function H.runTimers(seconds)
    local target = H.now + (seconds or 0)
    while true do
        local best, index
        for i, timer in ipairs(H.timers) do
            if timer.at <= target and (not best or timer.at < best.at) then best, index = timer, i end
        end
        if not best then break end
        table.remove(H.timers, index)
        if best.at > H.now then H.now = best.at end
        local ok, err = pcall(best.fn)
        if not ok then H.errors[#H.errors + 1] = err end
    end
    H.now = target
end

local function ErrorHandler(err) H.errors[#H.errors + 1] = tostring(err) end
function geterrorhandler() return ErrorHandler end
function seterrorhandler() end

print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    H.printed[#H.printed + 1] = table.concat(parts, " ")
end

--- Última mensagem impressa que contém `text` (busca literal), ou nil.
function H.printedWith(text, since)
    for i = #H.printed, (since or 0) + 1, -1 do
        if H.printed[i]:find(text, 1, true) then return H.printed[i] end
    end
end

-- Utilitários globais do WoW
tinsert, tremove, tContains = table.insert, table.remove, function(t, v)
    for _, x in pairs(t) do if x == v then return true end end
    return false
end
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
strsplit = function(sep, text, limit)
    local out, pos = {}, 1
    while true do
        if limit and #out == limit - 1 then break end
        local s, e = text:find(sep, pos, true)
        if not s then break end
        out[#out + 1] = text:sub(pos, s - 1)
        pos = e + 1
    end
    out[#out + 1] = text:sub(pos)
    return unpack(out)
end
strjoin = function(sep, ...) return table.concat({ ... }, sep) end
strlower, strupper, strfind, strsub, strlen, strmatch, gsub, format =
    string.lower, string.upper, string.find, string.sub, string.len, string.match, string.gsub, string.format
floor, ceil, abs, max, min, mod = math.floor, math.ceil, math.abs, math.max, math.min, math.fmod
debugstack = function() return "" end

function hooksecurefunc(a, b, c)
    local tbl, name, fn = a, b, c
    if type(a) == "string" then tbl, name, fn = _G, a, b end
    local original = tbl[name]
    assert(type(original) == "function", "hooksecurefunc: " .. tostring(name) .. " nao e funcao")
    tbl[name] = function(...)
        local r = { original(...) }
        fn(...)
        return unpack(r)
    end
end

-- ================================================================
-- 2. Widgets
-- ================================================================

local SCREEN_W, SCREEN_H = 1920, 1080
local Classes = {}

local function Class(name, parent)
    local methods = setmetatable({}, parent and { __index = Classes[parent].methods } or nil)
    Classes[name] = { methods = methods, meta = { __index = methods }, parent = parent }
    return methods
end

local function S(obj) return rawget(obj, "__h") end

local function New(kind, name, parent)
    local obj = setmetatable({ __h = {
        kind = kind, name = name, parent = parent, shown = true, points = {}, scripts = {},
        width = 0, height = 0, scale = 1, alpha = 1, level = 1, events = {}, children = {}, id = 0,
    } }, Classes[kind].meta)
    if parent and S(parent) then local kids = S(parent).children; kids[#kids + 1] = obj end
    if type(name) == "string" then rawset(_G, name, obj) end
    H.all[#H.all + 1] = obj
    return obj
end

--- Chama o script `name` do objeto (sem erro se não houver).
function H.script(obj, name, ...)
    local fn = S(obj).scripts[name]
    if fn then
        local ok, err = pcall(fn, obj, ...)
        if not ok then H.errors[#H.errors + 1] = err end
    end
end

-- ----- Region (base de tudo) -----
local Region = Class("Region")

function Region:GetName() return S(self).name end
function Region:GetObjectType() return S(self).kind end
function Region:IsObjectType(kind)
    local class = S(self).kind
    while class do
        if class == kind then return true end
        class = Classes[class].parent
    end
    return false
end
function Region:GetParent() return S(self).parent end
function Region:SetParent(parent) S(self).parent = parent end
function Region:IsShown() return S(self).shown end
function Region:IsVisible()
    local obj = self
    while obj do
        if not S(obj) or not S(obj).shown then return false end
        obj = S(obj).parent
    end
    return true
end
function Region:Show()
    local s = S(self)
    if s.shown then return end
    s.shown = true
    H.script(self, "OnShow")
end
function Region:Hide()
    local s = S(self)
    if not s.shown then return end
    s.shown = false
    H.script(self, "OnHide")
end
function Region:SetShown(flag) if flag then self:Show() else self:Hide() end end

local function Resolve(rel) if type(rel) == "string" then return rawget(_G, rel) end return rel end

function Region:SetPoint(point, rel, relPoint, x, y)
    local s = S(self)
    if type(rel) == "number" then -- SetPoint("TOPLEFT", 10, -5)
        rel, relPoint, x, y = nil, nil, rel, relPoint
    elseif type(relPoint) == "number" then -- SetPoint("TOPLEFT", frame, 10, -5)
        relPoint, x, y = nil, relPoint, x
    end
    rel = Resolve(rel) or s.parent or UIParent
    assert(type(point) == "string", "SetPoint: ponto invalido")
    for i, p in ipairs(s.points) do
        if p.point == point then table.remove(s.points, i) break end
    end
    s.points[#s.points + 1] = { point = point, rel = rel, relPoint = relPoint or point, x = x or 0, y = y or 0 }
end
function Region:SetAllPoints(rel)
    rel = Resolve(rel) or S(self).parent or UIParent
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", rel, "TOPLEFT", 0, 0)
    self:SetPoint("BOTTOMRIGHT", rel, "BOTTOMRIGHT", 0, 0)
end
function Region:ClearAllPoints() S(self).points = {} end
function Region:GetNumPoints() return #S(self).points end
function Region:GetPoint(i)
    local p = S(self).points[i or 1]
    if p then return p.point, p.rel, p.relPoint, p.x, p.y end
end
function Region:SetWidth(w) S(self).width = w end
function Region:SetHeight(h) S(self).height = h end
function Region:SetSize(w, h) S(self).width, S(self).height = w, h or w end

local function AnchorXY(rect, point)
    local x = point:find("LEFT") and rect.l or (point:find("RIGHT") and rect.r) or (rect.l + rect.r) / 2
    local y = point:find("TOP") and rect.t or (point:find("BOTTOM") and rect.b) or (rect.b + rect.t) / 2
    return x, y
end

--- Retângulo na tela { l, b, r, t } (sem considerar escala), ou nil sem pontos.
function H.rect(obj, depth)
    depth = depth or 0
    if obj == UIParent then return { l = 0, b = 0, r = SCREEN_W, t = SCREEN_H } end
    local s = S(obj)
    if not s or #s.points == 0 or depth > 30 then return nil end
    local w, h = s.width, s.height
    local left, right, top, bottom, cx, cy
    for _, p in ipairs(s.points) do
        local rr = H.rect(p.rel, depth + 1)
        if not rr then return nil end
        local ax, ay = AnchorXY(rr, p.relPoint)
        ax, ay = ax + p.x, ay + p.y
        if p.point:find("LEFT") then left = ax elseif p.point:find("RIGHT") then right = ax else cx = ax end
        if p.point:find("TOP") then top = ay elseif p.point:find("BOTTOM") then bottom = ay else cy = ay end
    end
    if left and right then w = right - left end
    if top and bottom then h = top - bottom end
    local l = left or (right and right - w) or (cx - w / 2)
    local b = bottom or (top and top - h) or (cy - h / 2)
    return { l = l, b = b, r = l + w, t = b + h }
end

function Region:GetWidth()
    local s = S(self)
    if #s.points > 1 then local r = H.rect(self); if r then return r.r - r.l end end
    return s.width
end
function Region:GetHeight()
    local s = S(self)
    if #s.points > 1 then local r = H.rect(self); if r then return r.t - r.b end end
    return s.height
end
function Region:GetSize() return self:GetWidth(), self:GetHeight() end
function Region:GetLeft() local r = H.rect(self) return r and r.l end
function Region:GetRight() local r = H.rect(self) return r and r.r end
function Region:GetTop() local r = H.rect(self) return r and r.t end
function Region:GetBottom() local r = H.rect(self) return r and r.b end
function Region:GetCenter()
    local r = H.rect(self)
    if r then return (r.l + r.r) / 2, (r.b + r.t) / 2 end
end
function Region:SetAlpha(a) S(self).alpha = a end
function Region:GetAlpha() return S(self).alpha end
function Region:SetScale(scale) S(self).scale = scale end
function Region:GetScale() return S(self).scale end
function Region:GetEffectiveScale()
    local scale, obj = 1, self
    while obj and S(obj) do scale = scale * S(obj).scale; obj = S(obj).parent end
    return scale
end
function Region:SetDrawLayer() end
function Region:IsMouseOver() return H.mouseOver == self end

-- ----- Texture -----
local Texture = Class("Texture", "Region")
function Texture:SetTexture(path) S(self).texture = path end
function Texture:GetTexture() return S(self).texture end
function Texture:SetColorTexture(r, g, b, a) S(self).color = { r, g, b, a } end
function Texture:SetVertexColor(r, g, b, a) S(self).vertex = { r, g, b, a } end
function Texture:GetVertexColor() local c = S(self).vertex or { 1, 1, 1, 1 } return unpack(c) end
function Texture:SetBlendMode() end
function Texture:SetTexCoord() end
function Texture:SetDesaturated() end
function Texture:SetAtlas(atlas) S(self).texture = atlas end

-- ----- FontString -----
local FontString = Class("FontString", "Region")
function FontString:SetText(text) S(self).text = text end
function FontString:GetText() return S(self).text end
function FontString:SetFormattedText(fmt, ...) S(self).text = string.format(fmt, ...) end
function FontString:SetFont(path, size, flags) S(self).font = { path, size, flags } return true end
function FontString:GetFont() local f = S(self).font or { "Fonts\\FRIZQT__.TTF", 12, "" } return unpack(f) end
function FontString:SetFontObject(obj) S(self).fontObject = obj end
function FontString:SetTextColor(r, g, b, a) S(self).textColor = { r, g, b, a } end
function FontString:GetTextColor() local c = S(self).textColor or { 1, 1, 1, 1 } return unpack(c) end
function FontString:SetJustifyH(v) S(self).justifyH = v end
function FontString:SetJustifyV() end
function FontString:SetWordWrap() end
function FontString:SetNonSpaceWrap() end
function FontString:SetMaxLines() end
function FontString:SetShadowOffset() end
function FontString:GetStringWidth() return #(S(self).text or "") * 6 end
function FontString:GetStringHeight()
    -- Simula a quebra de linha: ~7 px por letra, 14 px por linha (largura definida antes de medir)
    local width, text = S(self).width, tostring(S(self).text or "")
    if not width or width <= 0 then return 14 end
    return math.max(1, math.ceil(#text * 7 / width)) * 14
end

-- ----- Frame -----
local Frame = Class("Frame", "Region")
function Frame:SetScript(name, fn) S(self).scripts[name] = fn end
function Frame:GetScript(name) return S(self).scripts[name] end
function Frame:HasScript() return true end
function Frame:HookScript(name, fn)
    local old = S(self).scripts[name]
    if old then
        S(self).scripts[name] = function(...) old(...); fn(...) end
    else
        S(self).scripts[name] = fn
    end
end
function Frame:RegisterEvent(event)
    local s = S(self)
    if not s.events[event] then
        s.events[event] = true
        -- Uma entrada por frame (como no jogo, cada evento chega uma vez a cada frame)
        if not s.listed then
            s.listed = true
            H.eventFrames[#H.eventFrames + 1] = self
        end
    end
end
function Frame:UnregisterEvent(event) S(self).events[event] = nil end
function Frame:UnregisterAllEvents() S(self).events = {} end
function Frame:IsEventRegistered(event) return S(self).events[event] == true end
function Frame:CreateTexture(name, layer) return New("Texture", name, self) end
function Frame:CreateFontString(name, layer, template) return New("FontString", name, self) end
function Frame:SetFrameStrata(v) S(self).strata = v end
function Frame:GetFrameStrata() return S(self).strata or "MEDIUM" end
function Frame:SetFrameLevel(v) S(self).level = v end
function Frame:GetFrameLevel() return S(self).level end
function Frame:SetClampedToScreen() end
function Frame:SetMovable(v) S(self).movable = v end
function Frame:IsMovable() return S(self).movable == true end
function Frame:EnableMouse(v) S(self).mouse = v end
function Frame:IsMouseEnabled() return S(self).mouse == true end
function Frame:EnableMouseWheel() end
function Frame:EnableKeyboard() end
function Frame:RegisterForDrag() end
function Frame:RegisterForClicks() end
function Frame:StartMoving() end
function Frame:StopMovingOrSizing() end
function Frame:SetID(id) S(self).id = id end
function Frame:GetID() return S(self).id end
function Frame:GetChildren() return unpack(S(self).children) end
function Frame:GetNumChildren() return #S(self).children end
function Frame:SetToplevel() end
function Frame:Raise() end
function Frame:SetHitRectInsets() end

local BackdropMethods = {
    SetBackdrop = function(self, info) S(self).backdrop = info end,
    GetBackdrop = function(self) return S(self).backdrop end,
    SetBackdropColor = function(self, r, g, b, a) S(self).backdropColor = { r, g, b, a } end,
    SetBackdropBorderColor = function(self, r, g, b, a) S(self).borderColor = { r, g, b, a } end,
}

-- ----- Button / CheckButton -----
local Button = Class("Button", "Frame")
function Button:SetText(text) S(self).text = text end
function Button:GetText() return S(self).text end
function Button:Click(button)
    if S(self).enabled == false then return end
    H.script(self, "OnClick", button or "LeftButton", false)
end
function Button:Enable() S(self).enabled = true end
function Button:Disable() S(self).enabled = false end
function Button:SetEnabled(flag) S(self).enabled = flag and true or false end
function Button:IsEnabled() return S(self).enabled ~= false end
function Button:SetNormalFontObject() end
function Button:SetHighlightFontObject() end
function Button:SetDisabledFontObject() end
function Button:SetNormalTexture() end
function Button:SetPushedTexture() end
function Button:SetHighlightTexture() end
function Button:GetFontString() return nil end

local CheckButton = Class("CheckButton", "Button")
function CheckButton:SetChecked(v) S(self).checked = v and true or false end
function CheckButton:GetChecked() return S(self).checked == true end
function CheckButton:SetCheckedTexture(t) S(self).checkedTexture = t end
function CheckButton:SetDisabledCheckedTexture(t) S(self).disabledCheckedTexture = t end
function CheckButton:Click(button)
    if S(self).enabled == false then return end
    S(self).checked = not S(self).checked
    H.script(self, "OnClick", button or "LeftButton", false)
end

Class("DropdownButton", "Button")
local Dropdown = Classes.DropdownButton.methods
function Dropdown:SetupMenu(generator) S(self).generator = generator; self:GenerateMenu() end
function Dropdown:GenerateMenu()
    local root = { radios = {} }
    function root:CreateRadio(label, isSelected, onSelect)
        local description = { label = label, isSelected = isSelected, onSelect = onSelect, initializers = {} }
        function description:AddInitializer(fn) self.initializers[#self.initializers + 1] = fn end
        self.radios[#self.radios + 1] = description
        return description
    end
    function root:SetScrollMode(extent) self.scrollExtent = extent end
    S(self).generator(self, root)
    S(self).menu = root
end

-- ----- StatusBar / Slider -----
local StatusBar = Class("StatusBar", "Frame")
function StatusBar:SetMinMaxValues(a, b) S(self).min, S(self).max = a, b end
function StatusBar:GetMinMaxValues() return S(self).min, S(self).max end
function StatusBar:SetValue(v) S(self).value = v end
function StatusBar:GetValue() return S(self).value end
function StatusBar:SetStatusBarTexture(path) S(self).barTexture = path end
function StatusBar:GetStatusBarTexture() return S(self).barTexture end
function StatusBar:SetStatusBarColor(r, g, b) S(self).barColor = { r, g, b } end
function StatusBar:GetStatusBarColor() return unpack(S(self).barColor or { 1, 1, 1 }) end

local Slider = Class("Slider", "Frame")
function Slider:SetMinMaxValues(a, b) S(self).min, S(self).max = a, b end
function Slider:GetMinMaxValues() return S(self).min, S(self).max end
function Slider:SetValueStep(v) S(self).step = v end
function Slider:SetObeyStepOnDrag() end
function Slider:SetOrientation() end
function Slider:SetThumbTexture(path)
    S(self).thumb = S(self).thumb or New("Texture", nil, self)
    S(self).thumb:SetTexture(path)
end
function Slider:GetThumbTexture() return S(self).thumb end
function Slider:GetValue() return S(self).value end
local function SetSliderValue(self, v, userInput)
    local s = S(self)
    if s.min then v = math.max(s.min, math.min(s.max, v)) end
    if s.value == v then return end
    s.value = v
    H.script(self, "OnValueChanged", v, userInput)
end
function Slider:SetValue(v) SetSliderValue(self, v, false) end
--- Simula o jogador arrastando o slider.
function H.slide(slider, v) SetSliderValue(slider, v, true) end

-- ----- EditBox / ScrollFrame / Cooldown -----
local EditBox = Class("EditBox", "Frame")
function EditBox:SetText(text)
    S(self).text = text
    H.script(self, "OnTextChanged", false)
end
function EditBox:GetText() return S(self).text or "" end
function EditBox:SetMultiLine() end
function EditBox:SetAutoFocus() end
function EditBox:SetFontObject() end
function EditBox:SetFocus() S(self).focus = true end
function EditBox:ClearFocus() S(self).focus = false end
function EditBox:HasFocus() return S(self).focus == true end
function EditBox:HighlightText() S(self).highlighted = true end
function EditBox:SetMaxLetters() end
function EditBox:SetTextInsets() end
function EditBox:Insert(text) self:SetText((S(self).text or "") .. text) end

local ScrollFrame = Class("ScrollFrame", "Frame")
function ScrollFrame:SetScrollChild(child) S(self).child = child end
function ScrollFrame:GetScrollChild() return S(self).child end
function ScrollFrame:SetVerticalScroll() end

local Cooldown = Class("Cooldown", "Frame")
function Cooldown:SetCooldown(start, duration) S(self).cooldown = { start, duration } end
function Cooldown:Clear() S(self).cooldown = nil end
function Cooldown:SetDrawEdge() end
function Cooldown:SetHideCountdownNumbers() end

-- ----- GameTooltip -----
-- Boneco 3D (só o que o diagnóstico do planejador de equipamento consulta)
local DressUpModel = Class("DressUpModel", "Frame")
for _, method in ipairs({ "SetUnit", "Dress", "SetAutoDress", "SetRotation", "SetPosition" }) do
    DressUpModel[method] = function() end
end
-- Guarda o que foi vestido (planejador de equipamento)
function DressUpModel:Undress() S(self).worn = {} end
function DressUpModel:TryOn(item) S(self).worn = S(self).worn or {}; table.insert(S(self).worn, item) end
function DressUpModel:Worn() return S(self).worn or {} end
-- Cena 3D com o ator do jogador (como a janela de personagem; ver /bis debug charframe)
local ModelScene = Class("ModelScene", "Frame")
function ModelScene:TransitionToModelSceneID(id)
    S(self).sceneID = id
    local camera = { zoom = 10 }
    function camera:GetZoomDistance() return self.zoom end
    function camera:SetZoomDistance(d) self.zoom = d end
    rawset(self, "activeCamera", camera)
end
function ModelScene:GetPlayerActor()
    if not S(self).sceneID then return nil end
    if not S(self).actor then
        local actor = { worn = {}, yaw = 0, animations = 0 }
        function actor:SetModelByUnit(unit) self.unit = unit end
        function actor:Undress() self.worn = {} end
        function actor:TryOn(item) table.insert(self.worn, item) end
        function actor:SetYaw(yaw) self.yaw = yaw end
        function actor:GetYaw() return self.yaw end
        function actor:SetSheathed(flag) self.sheathed = flag end
        function actor:SetAnimation() self.animations = self.animations + 1 end
        function actor:Worn() return self.worn end
        S(self).actor = actor
    end
    return S(self).actor
end

local Tooltip = Class("GameTooltip", "Frame")
function Tooltip:SetOwner(owner) S(self).owner = owner; S(self).lines = {} end
function Tooltip:ClearLines() S(self).lines = {} end
local function SyncLines(self)
    local name = S(self).name
    if not name then return end
    for i, text in ipairs(S(self).lines) do
        local region = rawget(_G, name .. "TextLeft" .. i) or New("FontString", name .. "TextLeft" .. i, self)
        region:SetText(text)
    end
end
function Tooltip:AddLine(text) local l = S(self).lines; l[#l + 1] = text; SyncLines(self) end
function Tooltip:AddDoubleLine(a) self:AddLine(a) end
function Tooltip:NumLines() return #(S(self).lines or {}) end
function Tooltip:SetHyperlink(link) S(self).hyperlink = link end
function Tooltip:SetInventoryItem(unit, slot)
    S(self).lines = {}
    for _, text in ipairs(H.inventoryTooltip(slot, unit) or {}) do self:AddLine(text) end
end
function Tooltip:GetUnit()
    local unit = H.tooltipUnit
    local data = unit and H.units[unit]
    return data and data.name, unit
end
function Tooltip:SetUnit(unit) H.tooltipUnit = unit end

-- ----- CreateFrame -----
function CreateFrame(kind, name, parent, template)
    if not Classes[kind] or kind == "Region" or kind == "Texture" or kind == "FontString" then
        error("CreateFrame: tipo desconhecido " .. tostring(kind), 2)
    end
    local obj = New(kind, name, parent)
    if type(template) == "string" and template:find("BackdropTemplate") then
        for key, fn in pairs(BackdropMethods) do rawset(obj, key, fn) end
    end
    if type(template) == "string" and not VARIANT.noTemplates then
        for each in template:gmatch("[^,%s]+") do
            if H.templates[each] then H.templates[each](obj) end
        end
    end
    return obj
end

-- Templates da Blizzard simulados (só as peças que o addon usa; ver /bis debug ui).
-- Variações com noTemplates ficam sem eles para testar os fallbacks do Skin.
H.templates = {
    SettingsFrameTemplate = function(obj)
        obj.NineSlice = New("Frame", nil, obj)
        obj.NineSlice.Text = New("FontString", nil, obj.NineSlice)
        obj.Bg = New("Frame", nil, obj)
        obj.ClosePanelButton = New("Button", nil, obj)
    end,
    TooltipBackdropTemplate = function(obj) obj.NineSlice = New("Frame", nil, obj) end,
    ScrollFrameTemplate = function(obj) obj.ScrollBar = New("Frame", nil, obj) end,
    ColorSwatchTemplate = function(obj)
        obj.Color = New("Texture", nil, obj)
        obj.SwatchBg = New("Texture", nil, obj)
        obj.InnerBorder = New("Texture", nil, obj)
    end,
    MinimalSliderWithSteppersTemplate = function(obj)
        obj.Slider = New("Slider", nil, obj)
        obj.RightText = New("FontString", nil, obj)
        local callbacks = {}
        function obj:Init(value, minValue, maxValue, steps, formatters)
            self.formatters = formatters
            self.Slider:SetMinMaxValues(minValue, maxValue)
            self.Slider:SetValue(value)
        end
        function obj:RegisterCallback(event, fn, owner) callbacks[#callbacks + 1] = { fn = fn, owner = owner } end
        function obj:SetValue(v) self.Slider:SetValue(v) end
        function obj:GetValue() return self.Slider:GetValue() end
        function obj:SetEnabled(flag) self.enabled = flag end
        obj.Slider:SetScript("OnValueChanged", function(_, value)
            local format = obj.formatters and obj.formatters[MinimalSliderWithSteppersMixin.Label.Right]
            if format then obj.RightText:SetText(format(value)) end
            for _, c in ipairs(callbacks) do c.fn(c.owner, value) end
        end)
    end,
}
if not VARIANT.noTemplates then
    MinimalSliderWithSteppersMixin = { Event = { OnValueChanged = "OnValueChanged" }, Label = { Right = "Right" } }
    C_Texture = { GetAtlasInfo = function(name) return { width = 16, height = 16, file = name } end }
end

--- Procura o primeiro objeto criado que satisfaz `pred`.
function H.find(pred)
    for _, obj in ipairs(H.all) do
        local ok, hit = pcall(pred, obj)
        if ok and hit then return obj end
    end
end

--- FontString com exatamente esse texto (opcionalmente dentro de `ancestor`).
function H.findText(text, kind)
    return H.find(function(o) return S(o).kind == (kind or "FontString") and S(o).text == text end)
end

-- ================================================================
-- 3. APIs do jogo
-- ================================================================

UIParent = New("Frame", "UIParent")
UIParent:SetSize(SCREEN_W, SCREEN_H)
WorldFrame = New("Frame", "WorldFrame")
UISpecialFrames = {}
SlashCmdList = {}
BackdropTemplateMixin = {}
CANCEL = "Cancel"
UNKNOWNOBJECT = "Unknown"
FACTION_HORDE, FACTION_ALLIANCE = "Horde", "Alliance"
ENCHANTED_TOOLTIP_LINE = "Enchanted: %s"
DELETE_ITEM_CONFIRM_STRING = "DELETE"
NUM_BAG_SLOTS = 4
ITEM_QUALITY_COLORS = {
    [0] = { r = 0.62, g = 0.62, b = 0.62 }, [1] = { r = 1, g = 1, b = 1 },
    [2] = { r = 0.12, g = 1, b = 0 }, [3] = { r = 0, g = 0.44, b = 0.87 },
    [4] = { r = 0.64, g = 0.21, b = 0.93 }, [5] = { r = 1, g = 0.5, b = 0 },
}

local function FontObject(size)
    return { GetFont = function() return "Fonts\\FRIZQT__.TTF", size, "" end }
end
for _, name in ipairs({ "GameFontNormal", "GameFontNormalLarge", "GameFontHighlight", "GameFontHighlightSmall",
                        "GameFontDisableSmall", "GameFontNormalSmall", "NumberFontNormal",
                        "NumberFontNormalSmall", "ChatFontNormal" }) do
    _G[name] = FontObject(12)
end

function CreateColor(r, g, b, a)
    return { r = r, g = g, b = b, a = a or 1, GetRGB = function(c) return c.r, c.g, c.b end }
end

Enum = {
    TooltipDataType = { Item = 0, Unit = 2 },
    TransmogCollectionType = { Head = 1, Shoulder = 2, Back = 3, Chest = 4, Shirt = 5, Tabard = 6,
                               Wrist = 7, Hands = 8, Waist = 9, Legs = 10, Feet = 11, Wand = 12 },
    ItemClass = { Weapon = 2, Armor = 4 },
    PowerType = { Mana = 0, Rage = 1, Focus = 2, Energy = 3, ComboPoints = 4 },
    StatusBarInterpolation = { Immediate = 0, ExponentialEaseOut = 1 },
}

H.postCalls = {}
TooltipDataProcessor = {
    AddTooltipPostCall = function(kind, fn)
        H.postCalls[kind] = H.postCalls[kind] or {}
        table.insert(H.postCalls[kind], fn)
    end,
}

GameTooltip = CreateFrame("GameTooltip", "GameTooltip", UIParent)
GameTooltip.NineSlice = { SetBorderColor = function(self, r, g, b, a) self.color = { r, g, b, a } end }

--- Monta a tooltip de unidade com essas linhas e roda os post-calls (como o jogo).
function H.showUnitTooltip(unit, lines)
    H.tooltipUnit = unit
    GameTooltip:SetOwner(UIParent)
    for _, text in ipairs(lines) do GameTooltip:AddLine(text) end
    for _, fn in ipairs(H.postCalls[Enum.TooltipDataType.Unit] or {}) do
        local ok, err = pcall(fn, GameTooltip, {})
        if not ok then H.errors[#H.errors + 1] = err end
    end
end

-- ----- Unidades -----
H.units = {
    player = { name = "Tester", guid = "Player-1-0001", class = "Warrior", classFile = "WARRIOR",
               faction = "Horde", factionName = "Horde", isPlayer = true, classification = "normal" },
    mouseover = { name = "Thrall", guid = "Player-1-0002", class = "Shaman", classFile = "SHAMAN",
                  faction = "Horde", factionName = "Horde", isPlayer = true, pvpName = "Warchief Thrall",
                  classification = "normal" },
}
local function U(unit) return H.units[unit] end
function UnitExists(unit) return U(unit) ~= nil end
function UnitName(unit) local u = U(unit) if u then return u.name, u.realm end end
function UnitFullName(unit) local u = U(unit) if u then return u.name, u.realm end end
function UnitPVPName(unit) local u = U(unit) return u and u.pvpName end
function GetUnitName(unit) local u = U(unit) return u and u.name end
function UnitGUID(unit) local u = U(unit) return u and u.guid end
function GetPlayerInfoByGUID(guid)
    for _, u in pairs(H.units) do
        if u.guid == guid then return u.class, u.classFile, "Orc", "Orc", 2, u.name, u.realm end
    end
end
function UnitFactionGroup(unit) local u = U(unit) if u then return u.faction, u.factionName end end
function UnitIsVisible(unit) return U(unit) ~= nil end
function UnitIsPlayer(unit) local u = U(unit) return u ~= nil and u.isPlayer == true end
function UnitClass(unit) local u = U(unit) if u then return u.class, u.classFile end end
function UnitClassification(unit) local u = U(unit) return u and u.classification end
function UnitLevel() return 60 end
function UnitOnTaxi() return H.onTaxi == true end
function InCombatLockdown() return H.combat == true end
function GetLocale() return VARIANT.locale end

-- ----- Itens -----
H.items = {
    [1001] = { name = "Helm of Testing", equipLoc = "INVTYPE_HEAD", ilvl = 200, quality = 4, classID = 4, subClassID = 4 },
    [1002] = { name = "Healing Potion", equipLoc = "INVTYPE_NON_EQUIP_IGNORE", ilvl = 5, quality = 1, classID = 0, subClassID = 1 },
    [1003] = { name = "Chestguard", equipLoc = "INVTYPE_CHEST", ilvl = 210, quality = 3, classID = 4, subClassID = 4 },
    [1004] = { name = "Trinket A", equipLoc = "INVTYPE_TRINKET", ilvl = 180, quality = 3, classID = 4, subClassID = 0 },
    [1005] = { name = "Trinket B", equipLoc = "INVTYPE_TRINKET", ilvl = 190, quality = 4, classID = 4, subClassID = 0 },
    [1006] = { name = "Trinket C", equipLoc = "INVTYPE_TRINKET", ilvl = 170, quality = 2, classID = 4, subClassID = 0 },
    [1007] = { name = "Band", equipLoc = "INVTYPE_FINGER", ilvl = 150, quality = 2, classID = 4, subClassID = 0 },
    [1008] = { name = "Cloth Robe", equipLoc = "INVTYPE_ROBE", ilvl = 100, quality = 2, classID = 4, subClassID = 1 },
    [1009] = { name = "Leather Vest", equipLoc = "INVTYPE_CHEST", ilvl = 100, quality = 2, classID = 4, subClassID = 2 },
    [1010] = { name = "Great Hammer", equipLoc = "INVTYPE_2HWEAPON", ilvl = 220, quality = 4, classID = 2, subClassID = 5 },
    [1011] = { name = "Tower Shield", equipLoc = "INVTYPE_SHIELD", ilvl = 205, quality = 3, classID = 4, subClassID = 6 },
    [1012] = { name = "Short Sword", equipLoc = "INVTYPE_WEAPON", ilvl = 200, quality = 3, classID = 2, subClassID = 7 },
}
H.enchantNames = { [1888] = "+4 All Stats" }

function H.link(id, enchant)
    local item = H.items[id]
    return string.format("|cffffffff|Hitem:%d:%d::::::::60:::::|h[%s]|h|r", id, enchant or 0, item.name)
end
local function ItemOf(link)
    if type(link) == "number" then return H.items[link], link end
    local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
    return id and H.items[id], id
end

C_Item = {
    GetItemInfoInstant = function(link)
        local item, id = ItemOf(link)
        if not item then return nil end
        return id, "Armor", "Misc", item.equipLoc, "icon" .. id, item.classID, item.subClassID
    end,
    GetDetailedItemLevelInfo = function(link)
        local item = ItemOf(link)
        return item and item.ilvl
    end,
    GetItemInfo = function(link)
        local item = ItemOf(link)
        if item then return item.name, link, item.quality, item.ilvl end
    end,
    EquipItemByName = function(link, slot)
        for bag, slots in pairs(H.bags) do
            for i, entry in pairs(slots) do
                if H.link(entry.id, entry.enchant) == link then
                    slots[i] = H.inv[slot]
                    H.inv[slot] = entry
                    return
                end
            end
        end
    end,
}

-- Bolsas: H.bags[bag][slot] = { id, enchant }; inventário: H.inv[slot] = { id, enchant }
H.bags = { [0] = { [1] = { id = 1001 }, [2] = { id = 1002 }, [3] = { id = 1004 }, [4] = { id = 1005 } } }
H.inv = { [1] = { id = 1001 }, [5] = { id = 1003, enchant = 1888 }, [11] = { id = 1007 }, [13] = { id = 1006 } }

local function BagEntry(bag, slot) return H.bags[bag] and H.bags[bag][slot] end
C_Container = {
    GetContainerNumSlots = function(bag) return H.bags[bag] and 16 or 0 end,
    GetContainerItemLink = function(bag, slot)
        local e = BagEntry(bag, slot)
        return e and H.link(e.id, e.enchant)
    end,
    GetContainerItemInfo = function(bag, slot)
        local e = BagEntry(bag, slot)
        if e then return { itemID = e.id, quality = H.items[e.id].quality, hyperlink = H.link(e.id, e.enchant) } end
    end,
    GetContainerItemCooldown = function() return 0, 0, 1 end,
    PickupContainerItem = function() end,
}
-- Inventário de outra unidade (inspeção): H.unitInv[unit]; sem entrada, usa o do jogador.
H.unitInv = {}
local function Inv(unit) return (unit and unit ~= "player" and H.unitInv[unit]) or H.inv end
function GetInventoryItemLink(unit, slot) local e = Inv(unit)[slot] return e and H.link(e.id, e.enchant) end
function GetInventoryItemQuality(unit, slot) local e = Inv(unit)[slot] return e and H.items[e.id].quality end
function GetInventoryItemTexture(unit, slot) local e = Inv(unit)[slot] return e and ("icon" .. e.id) end
function GetInventoryItemCooldown() return 0, 0, 1 end
function GetInventoryItemID(unit, slot) local e = Inv(unit)[slot] return e and e.id end
function PickupInventoryItem() end
function CursorHasItem() return false end
H.cursor = nil -- { id, link }: item "no cursor" (arrastado)
function GetCursorInfo() if H.cursor then return "item", H.cursor.id, H.cursor.link end end
function ChatEdit_InsertLink() return false end
CharacterFrame = CreateFrame("Frame", "CharacterFrame", UIParent)
-- Aba de personagem: o boneco 3D fica num nível acima do painel (como no jogo)
PaperDollFrame = CreateFrame("Frame", "PaperDollFrame", CharacterFrame)
CharacterModelScene = CreateFrame("Frame", "CharacterModelScene", PaperDollFrame)
CharacterModelScene:SetFrameLevel(50)
-- Abas laterais do Forever (ver /bis debug charframe): ModeTabs.Tabs, frameName, SetChecked,
-- ShowSubFrame / OnModeTabClicked trocam o painel e marcam a aba.
ReputationFrame = CreateFrame("Frame", "ReputationFrame", CharacterFrame)
ReputationFrame:Hide()
-- Como no jogo (/fstack): a lista da aba Estatisticas fica na camada HIGH, acima da janela (MEDIUM)
StatisticsFrame = CreateFrame("Frame", "StatisticsFrame", CharacterFrame)
StatisticsFrame.ScrollBox = CreateFrame("Frame", nil, StatisticsFrame)
StatisticsFrame.ScrollBox:SetFrameStrata("HIGH")
StatisticsFrame:Hide()
CharacterFrameRightPaneToggleButton = CreateFrame("Button", "CharacterFrameRightPaneToggleButton", CharacterFrame)
CharacterFrameRightPaneToggleButton:EnableMouse(true)
CharacterStatsPaneScrollBox = CreateFrame("Frame", "CharacterStatsPaneScrollBox", CharacterFrame)
PaperDollSidebarTabs = CreateFrame("Frame", "PaperDollSidebarTabs", CharacterFrame)
do
    local container = CreateFrame("Frame", "CharacterFrameModeTabs", CharacterFrame)
    container.Tabs = {}
    local panels = { "PaperDollFrame", "ReputationFrame", "TokenFrame", "PVPRankFrame", "SkillsFrame", "StatisticsFrame" }
    for i, name in ipairs(panels) do
        local tab = CreateFrame("Frame", "CharacterFrameModeTab" .. i, container)
        tab.frameName = name
        function tab:SetChecked(flag) S(self).checked = flag end
        function tab:IsChecked() return S(self).checked == true end
        if i == 1 then tab:SetPoint("TOPLEFT", container, "TOPLEFT", 0, 0)
        else tab:SetPoint("TOPLEFT", container.Tabs[i - 1], "BOTTOMLEFT", 0, -2) end
        container.Tabs[i] = tab
    end
    container.Tabs[1]:SetChecked(true)
    CharacterFrame.ModeTabs = container
    CharacterFrame.TitleContainer = CreateFrame("Frame", nil, CharacterFrame)
    CharacterFrame.TitleContainer.TitleText = CharacterFrame.TitleContainer:CreateFontString(nil, "OVERLAY")
    CharacterFrame.TitleContainer.TitleText:SetText("Tester")
    CharacterFrame.PortraitContainer = CreateFrame("Frame", nil, CharacterFrame)
    CharacterFrame.PortraitContainer:SetFrameLevel(400)
    CharacterFrame.activeSubframe = "PaperDollFrame"
    function CharacterFrame:ShowSubFrame(name)
        for _, panel in ipairs(panels) do
            local frame = rawget(_G, panel)
            if frame then if panel == name then frame:Show() else frame:Hide() end end
        end
        for _, tab in ipairs(container.Tabs) do tab:SetChecked(tab.frameName == name) end
        -- Como o jogo: a lista de atributos e os icones do painel direito so na aba de personagem
        for _, piece in ipairs({ CharacterStatsPaneScrollBox, PaperDollSidebarTabs, CharacterFrameRightPaneToggleButton }) do
            if name == "PaperDollFrame" then piece:Show() else piece:Hide() end
        end
        -- Como o jogo: o titulo muda para o do painel
        if self.TitleContainer then self.TitleContainer.TitleText:SetText(name == "PaperDollFrame" and "Tester" or name) end
        self.activeSubframe = name
    end
    function CharacterFrame:OnModeTabClicked(tab) self:ShowSubFrame(tab.frameName) end
    function CharacterFrame:UpdateTabLayout() end
end
function ToggleCharacter() if CharacterFrame:IsShown() then CharacterFrame:Hide() else CharacterFrame:Show() end end
function ClearCursor() H.cursor = nil end

function H.inventoryTooltip(slot, unit)
    local e = Inv(unit)[slot]
    if not e then return nil end
    local lines = { H.items[e.id].name }
    if e.enchant and e.enchant ~= 0 then lines[#lines + 1] = ENCHANTED_TOOLTIP_LINE:format(H.enchantNames[e.enchant]) end
    return lines
end
C_TooltipInfo = {
    GetInventoryItem = function(unit, slot)
        local lines = {}
        for _, text in ipairs(H.inventoryTooltip(slot, unit) or {}) do lines[#lines + 1] = { leftText = text } end
        return { lines = lines }
    end,
}

H.professions = {} -- índices; GetProfessionInfo devolve skillLine 333 para o índice 7
function GetProfessions() return unpack(H.professions) end
function GetProfessionInfo(index)
    if index == 7 then return "Enchanting", 1, 300, 300, 0, 0, 333 end
    return "Mining", 1, 300, 300, 0, 0, 186
end

-- ----- Recursos (barra de recurso) -----
-- No jogo o valor atual é secreto; aqui é um número comum (a barra não faz contas com ele).
H.power = { type = 1, token = "RAGE", values = { [1] = 40 }, max = { [1] = 100, [4] = 5 } }
function UnitPowerType() return H.power.type, H.power.token end
function UnitPower(_, t) return H.power.values[t or H.power.type] or 0 end
function UnitPowerMax(_, t) return H.power.max[t or H.power.type] or 0 end
function UnitPowerPercent(_, t, _, curve)
    local max = UnitPowerMax("player", t)
    local fraction = max > 0 and UnitPower("player", t) / max or 0
    return curve and fraction * 100 or fraction
end
CurveConstants = { ScaleTo100 = {} }
PowerBarColor = {
    MANA = { r = 0, g = 0, b = 1 }, RAGE = { r = 1, g = 0, b = 0 }, ENERGY = { r = 1, g = 1, b = 0 },
    [0] = { r = 0, g = 0, b = 1 }, [1] = { r = 1, g = 0, b = 0 }, [3] = { r = 1, g = 1, b = 0 },
}
function UnitAffectingCombat() return H.combat == true end
function UnitCanAttack(_, unit) local u = H.units[unit] return u ~= nil and u.hostile == true end
function UnitIsDead() return false end

-- ----- Dinheiro / vendedor -----
H.money = 10000
function GetMoney() return H.money end
function RepairAllItems() end
if VARIANT.coin then
    C_CurrencyInfo = { GetCoinTextureString = function(copper) return "COIN(" .. copper .. ")" end }
end

-- ----- Voo -----
H.taxi = {
    nodes = {
        { name = "Orgrimmar, Durotar", type = "CURRENT", x = 0.5, y = 0.5 },
        { name = "Crossroads, The Barrens", type = "REACHABLE", x = 0.5, y = 0.8 },
        { name = "Booty Bay, Stranglethorn", type = "REACHABLE", x = 0.5, y = 1.2 },
    },
    routes = { [2] = { { 1, 2 } }, [3] = { { 1, 2 }, { 2, 3 } } },
}
function NumTaxiNodes() return #H.taxi.nodes end
function TaxiNodeName(i) return H.taxi.nodes[i] and H.taxi.nodes[i].name end
function TaxiNodeGetType(i) return H.taxi.nodes[i] and H.taxi.nodes[i].type end
function TaxiNodePosition(i) local n = H.taxi.nodes[i] if n then return n.x, n.y end end
function GetNumRoutes(i) return #(H.taxi.routes[i] or {}) end
function TaxiGetNodeSlot(dest, hop, isSource)
    local leg = H.taxi.routes[dest] and H.taxi.routes[dest][hop]
    if leg then return isSource and leg[1] or leg[2] end
end
function TakeTaxiNode() end
function TaxiRequestEarlyLanding() end
function TaxiNodeOnButtonEnter() end

-- ----- Popups / metadados / addons -----
StaticPopupDialogs = {}
function StaticPopup_Show(which, a1, a2, data)
    local info = StaticPopupDialogs[which]
    if not info then return nil end
    local dialog = CreateFrame("Frame", nil, UIParent)
    dialog.which, dialog.data = which, data
    dialog.editBox = CreateFrame("EditBox", nil, dialog)
    dialog.button1 = CreateFrame("Button", nil, dialog)
    if info.OnShow then info.OnShow(dialog, data) end
    dialog.editBox:SetScript("OnTextChanged", function(box) if info.EditBoxOnTextChanged then info.EditBoxOnTextChanged(box) end end)
    H.popup = dialog
    return dialog
end

C_AddOns = {
    IsAddOnLoaded = function() return false end,
    GetAddOnMetadata = function(addon, field)
        if field == "Version" then return "@project-version@" end
        if field == "Author" then return "rafacf95" end
    end,
}

-- ----- Seletor de cor -----
H.pickerColor = { 0.2, 0.4, 0.6 }
ColorPickerFrame = CreateFrame("Frame", "ColorPickerFrame", UIParent)
ColorPickerFrame:Hide()
function ColorPickerFrame:GetColorRGB() return unpack(H.pickerColor) end
if VARIANT.oldPicker then
    function ColorPickerFrame:SetColorRGB(r, g, b) H.pickerColor = { r, g, b } end
else
    function ColorPickerFrame:SetupColorPickerAndShow(info) self.info = info; self:Show() end
end

--- Simula o jogador escolhendo uma cor no seletor aberto.
function H.pickColor(r, g, b)
    H.pickerColor = { r, g, b }
    if ColorPickerFrame.info then ColorPickerFrame.info.swatchFunc() else ColorPickerFrame.func() end
end

-- ----- Janelas da Blizzard usadas como alvo de âncora e pelos itens -----
PlayerFrame = CreateFrame("Frame", "PlayerFrame", UIParent)
PlayerFrame:SetSize(232, 100)
PlayerFrame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 100, -100)
MainActionBar = CreateFrame("Frame", "MainActionBar", UIParent)
MainActionBar:SetSize(500, 45)
MainActionBar:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 20)
EditModeManagerFrame = { registeredSystemFrames = { PlayerFrame, MainActionBar } }

-- Janela de personagem
PaperDollItemsFrame = CreateFrame("Frame", "PaperDollItemsFrame", UIParent)
local SLOT_IDS = {
    Head = 1, Neck = 2, Shoulder = 3, Back = 15, Chest = 5, Shirt = 4, Tabard = 19, Wrist = 9, Hands = 10,
    Waist = 6, Legs = 7, Feet = 8, Finger0 = 11, Finger1 = 12, Trinket0 = 13, Trinket1 = 14,
    MainHand = 16, SecondaryHand = 17, Ranged = 18,
}
for name, id in pairs(SLOT_IDS) do
    local button = CreateFrame("Button", "Character" .. name .. "Slot", PaperDollItemsFrame)
    button:SetID(id)
end
function PaperDollItemSlotButton_Update(button) end

-- Bolsas (ContainerFrame1 aberta, com 4 botões do bag 0)
local bagFrame = CreateFrame("Frame", "ContainerFrame1", UIParent)
bagFrame.buttons = {}
for slot = 1, 4 do
    local button = CreateFrame("Button", nil, bagFrame)
    button:SetID(slot)
    function button:GetBagID() return 0 end
    bagFrame.buttons[slot] = button
end
function bagFrame:EnumerateValidItems()
    local i = 0
    return function()
        i = i + 1
        if self.buttons[i] then return i, self.buttons[i] end
    end
end
function bagFrame:UpdateItems() end
local closedBag = CreateFrame("Frame", "ContainerFrame2", UIParent)
closedBag:Hide()
function ContainerFrame_GenerateFrame() end

-- Coleção de aparências (criada sob demanda; ver testes de Wardrobe)
C_TransmogCollection = {
    GetAppearanceSources = function(visualID)
        local map = { [1] = 1008, [2] = 1009, [3] = 1001 }
        if map[visualID] then return { { itemID = map[visualID], isCollected = true } } end
        return {}
    end,
}

-- Painel de Opções do jogo (Settings): guarda o que o addon registra e abre
H.settings = {}
Settings = {
    RegisterCanvasLayoutCategory = function(frame, name)
        H.settings.registered = { frame = frame, name = name }
        return { GetID = function() return "category-id" end }
    end,
    RegisterAddOnCategory = function(category) H.settings.addon = category end,
    OpenToCategory = function(id) H.settings.opened = id end,
}

-- ================================================================
-- 4. Variação
-- ================================================================

H.libs = {}

if VARIANT.editmode then
    local lib = { SettingType = { Dropdown = 0, Checkbox = 1, Slider = 2, ColorPicker = 3, Divider = 4 },
                  frameSelections = {}, frames = {}, settings = {}, callbacks = {}, refreshes = 0, layout = "Modern" }
    function lib:AddFrame(frame, callback, default, name)
        self.frames[frame] = { callback = callback, default = default, name = name }
        self.frameSelections[frame] = CreateFrame("Frame", nil, frame)
    end
    function lib:AddFrameSettings(frame, list) self.settings[frame] = list end
    function lib:RefreshFrameSettings() self.refreshes = self.refreshes + 1 end
    function lib:RegisterCallback(event, fn)
        self.callbacks[event] = self.callbacks[event] or {}
        table.insert(self.callbacks[event], fn)
    end
    function lib:GetActiveLayoutName() return self.layout end
    function lib:Fire(event, ...)
        for _, fn in ipairs(self.callbacks[event] or {}) do fn(...) end
    end
    --- Opção do Edit Mode de `frame` cujo nome é `name`.
    function lib:Setting(frame, name)
        for _, setting in ipairs(self.settings[frame] or {}) do
            if setting.name == name then return setting end
        end
    end
    H.libs.LibEditMode = lib
    H.lem = lib
end

if VARIANT.lsm then
    H.libs["LibSharedMedia-3.0"] = {
        List = function(_, kind) return kind == "statusbar" and { "Smooth" } or {} end,
        Fetch = function(_, kind, name) return "Interface\\LSM\\" .. name end,
    }
end

if next(H.libs) then
    LibStub = setmetatable({}, { __call = function(_, name, silent)
        local lib = H.libs[name]
        if not lib and not silent then error("Cannot find a library instance of " .. tostring(name)) end
        return lib
    end })
end


-- ================================================================
-- 5. Carga do addon
-- ================================================================

local results = { fail = 0, pass = 0, lines = {} }

local function test(name, fn)
    local before = #H.errors
    local ok, err = pcall(fn)
    restore()
    if ok and #H.errors > before then
        ok, err = false, "erro capturado pelo geterrorhandler: " .. tostring(H.errors[before + 1])
    end
    if ok then
        results.pass = results.pass + 1
        results.lines[#results.lines + 1] = "ok " .. name
    else
        results.fail = results.fail + 1
        results.lines[#results.lines + 1] = "FALHOU " .. name .. ": " .. tostring(err)
    end
end

local function eq(actual, expected, what)
    if actual ~= expected then
        error(string.format("%s: esperado %q, veio %q", what or "valor", tostring(expected), tostring(actual)), 2)
    end
end
local function near(actual, expected, what, tolerance)
    if type(actual) ~= "number" or math.abs(actual - expected) > (tolerance or 0.01) then
        error(string.format("%s: esperado ~%s, veio %s", what or "valor", tostring(expected), tostring(actual)), 2)
    end
end
local function check(value, what)
    if not value then error((what or "condicao") .. " falsa", 2) end
end
local function has(text, piece, what)
    if type(text) ~= "string" or not text:find(piece, 1, true) then
        error(string.format("%s: %q nao contem %q", what or "texto", tostring(text), tostring(piece)), 2)
    end
end

--- Dispara um evento do jogo para os frames registrados.
function H.fire(event, ...)
    for _, frame in ipairs(H.eventFrames) do
        if S(frame).events[event] then H.script(frame, "OnEvent", event, ...) end
    end
end

local ns = {}
local loadOk = true
test("carga: arquivos do .toc", function()
    for i = 1, #HARNESS_FILES do
        local file = HARNESS_FILES[i]
        local chunk, err = loadfile(HARNESS_ROOT .. "/" .. file)
        if not chunk then loadOk = false; error("sintaxe em " .. file .. ": " .. tostring(err)) end
        local ok, runErr = pcall(chunk, "GearPlanner", ns)
        if not ok then loadOk = false; error("erro ao carregar " .. file .. ": " .. tostring(runErr)) end
    end
end)
if not loadOk then return results end

test("boot: ADDON_LOADED inicializa a configuracao e dispara READY", function()
    local ready = false
    ns.Bus:Subscribe("READY", function() ready = true end)
    H.fire("ADDON_LOADED", "OutroAddon")
    check(not ready, "READY com outro addon")
    H.fire("ADDON_LOADED", "GearPlanner")
    check(ready, "READY disparado")
    check(ns.db == GearPlannerDB, "ns.db e o SavedVariables")
    H.fire("PLAYER_LOGIN")
    H.fire("PLAYER_ENTERING_WORLD")
    H.advance(1)
end)

local L = ns.L

-- ================================================================
-- 6. Testes
-- ================================================================

-- ----- Núcleo -----

test("core: SafeCall devolve todos os retornos e engole erros", function()
    local a, b, c = ns.SafeCall(function() return 1, 2, 3 end)
    eq(a + b + c, 6, "retornos")
    eq(ns.SafeCall(function() error("x") end), nil, "erro engolido")
end)

test("core: Bus isola erro de um assinante", function()
    local got = 0
    ns.Bus:Subscribe("T_EVENT", function() error("boom") end)
    ns.Bus:Subscribe("T_EVENT", function() got = got + 1 end)
    local before = #H.errors
    ns.Bus:Fire("T_EVENT")
    eq(got, 1, "segundo assinante rodou")
    eq(#H.errors, before + 1, "erro reportado")
    table.remove(H.errors)
end)

test("config: padroes, Set dispara CONFIG_CHANGED uma vez, ResetSection", function()
    eq(ns.Config:Get("gear.enabled"), true, "padrao")
    local fired = 0
    ns.Bus:Subscribe("CONFIG_CHANGED", function(path) if path == "gear.showChains" then fired = fired + 1 end end)
    ns.Config:Set("gear.showChains", false)
    ns.Config:Set("gear.showChains", false)
    eq(fired, 1, "uma vez so")
    ns.Config:ResetSection("gear")
    eq(ns.Config:Get("gear.showChains"), true, "restaurado")
    check(type(ns.db.ui) == "table", "tabela da posicao da janela")
end)

test("locale: traducao conforme o idioma do cliente", function()
    if VARIANT.locale == "ptBR" then
        eq(L["Gear planner"], "Planejador de equipamento", "ptBR")
    else
        eq(L["Gear planner"], "Gear planner", "cai no ingles")
    end
end)

test("comandos: /bis sem argumento abre, desconhecido mostra a ajuda", function()
    eq(SLASH_GEARPLANNER1, "/gearplanner", "comando longo")
    eq(SLASH_GEARPLANNER2, "/bis", "/bis")
    local mark = #H.printed
    SlashCmdList.GEARPLANNER("nada")
    check(H.printedWith(L["Gear Planner — commands:"], mark), "ajuda")
    check(H.printedWith("/bis debug", mark), "debug na ajuda")
end)

test("exportar: GP1 com o nome escapado; outro prefixo nao e codigo", function()
    eq(ns.GearPlanCode:Parse("WU1:Old:1=1001"), nil, "WU1 (nunca publicado) nao e aceito")
    local parsed
    parsed = ns.GearPlanCode:Parse("GP1:New%3A:1=1001;5=1002")
    eq(parsed and parsed.name, "New:", "aceita GP1 com o nome escapado")
    eq(parsed and #parsed.items, 2, "itens do GP1")
end)

--- Monta um código do gear planner do Wowhead (para os testes de importação).
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local function WowheadValue(value)
    local extra, offset, size = 0, 0, 32
    while value >= offset + size do
        offset, extra = offset + size, extra + 1
        size = 2 ^ (5 + 5 * extra)
    end
    local payload = value - offset
    local digits = {}
    for i = extra, 1, -1 do
        digits[i + 1] = payload % 64
        payload = math.floor(payload / 64)
    end
    local prefix = 64 - 2 ^ (6 - extra) -- `extra` bits 1 no início
    digits[1] = prefix + payload
    local out = {}
    for i = 1, extra + 1 do out[i] = B64:sub(digits[i] + 1, digits[i] + 1) end
    return table.concat(out)
end
local function WowheadCode(items, header)
    local parts = {}
    for _, v in ipairs(header or { 5, 16, 1, 60, 0, 0, 0, 0, 0 }) do parts[#parts + 1] = WowheadValue(v) end
    parts[#parts + 1] = WowheadValue(#items)
    for _, item in ipairs(items) do
        parts[#parts + 1] = WowheadValue(item[3] and 1 or 0) .. WowheadValue(item[1]) .. WowheadValue(item[2])
            .. (item[3] and WowheadValue(item[3]) or "")
    end
    return table.concat(parts)
end

test("importar: gear planner do Wowhead (exports reais, link e WHML)", function()
    local Code = ns.GearPlanCode
    -- Os quatro exports do usuario (Forever, paladino morto-vivo)
    local link = "https://www.wowhead.com/forever/gear-planner/paladin/undead/"
    local helm = Code:Parse(link .. "FQBgcAAAAABABy1A")
    eq(helm and helm.kind, "wowhead", "link do gear planner")
    eq(#helm.items, 1, "um item")
    check(helm.items[1].slot == 1 and helm.items[1].id == 12640 and not helm.items[1].enchantSpell, "Lionheart Helm na cabeca")
    local enchanted = Code:Parse(link .. "FQBgcAAAAABBBy1A1UY").items[1]
    eq(enchanted.enchantSpell, 22840, "com Arcanum of Rapidity (feitico)")
    local spaulders = Code:Parse(link .. "FQBgcAAAAABAD4vJ5").items[1]
    check(spaulders.slot == 3 and spaulders.id == 226969, "Soulforge Spaulders (ID de 4 caracteres)")
    local full = Code:Parse("[gear-planner=paladin/undead/FQBgcAAAAAQBBy1A1UYBCzgT8AosBAD4vJ5BF4vJ90oZAG4vJ7BH41ae1UYBI4vJ-0oXBJ4vJ68AhvwBK4vJ_8AgCWAL0ddAM46P2ANzJtAO1MRBP46P78AhfjBQpn0oiAS1aD]")
    eq(full and #full.items, 16, "WHML: os 16 itens")
    local slots, ids, enchants = {}, {}, {}
    for _, item in ipairs(full.items) do
        slots[#slots + 1], ids[#ids + 1] = item.slot, item.id
        if item.enchantSpell then enchants[#enchants + 1] = item.enchantSpell end
    end
    eq(table.concat(slots, ","), "1,2,3,5,6,7,8,9,10,11,12,13,14,15,16,18", "espacos")
    eq(table.concat(ids, ","), "12640,15411,226969,226973,226971,252606,226974,226970,226975,19325,272406,13965,22321,272411,647,23203", "itens")
    eq(table.concat(enchants, ","), "22840,1249057,20025,22840,20023,1220624,1213622,1219587,20034", "feiticos dos encantamentos")
    -- O codificador dos testes reproduz o do Wowhead
    eq(WowheadCode({ { 1, 12640, 22840 } }), "FQBgcAAAAABBBy1A1UY", "codificador igual ao do Wowhead")
    -- Cabecalho diferente (talentos...): acha a lista que fecha no fim
    local other = Code:Parse(link .. WowheadCode({ { 1, 12640 }, { 3, 226969 } }, { 5, 16, 1, 60, 3, 7, 2 }))
    eq(other and #other.items, 2, "cabecalho de outro tamanho")
    -- Encantamento aleatorio (flag 128 + numero do sufixo): export real com o Drakeclaw Band no anel 2
    local random = Code:Parse("https://www.wowhead.com/forever/gear-planner/paladin/dwarf/FQBgcAAAAARBB47JHzf9BC47D48AosBBDzS41QnBFzUA0oaAGzT8BHzT_zf9BIzT90oUBJ40638Aol5BKzT-13YAL46P5hgMyYL2GnAN0pHAO46QYBP0Qf8AhfjBQ1Mc1jYBRy0azFZAS46QT")
    eq(random and #random.items, 17, "sufixo aleatorio: os 17 itens")
    local band
    for _, item in ipairs(random and random.items or {}) do if item.slot == 12 then band = item end end
    check(band and band.id == 10795 and not band.enchantSpell, "Drakeclaw Band sem encantamento (sufixo ignorado)")
    eq(random and random.items[#random.items].id, 272435, "segue lendo depois do sufixo")
    -- Invalidos
    eq(Code:Parse(link .. "FQBgcAAAAABABy1"), nil, "codigo cortado")
    eq(Code:Parse(link .. "FQBgcAAAAABEBy1A"), nil, "flag desconhecida")
    eq(Code:Parse(link .. "FQBgcAAAAABAB$1A"), nil, "caractere fora do alfabeto")
end)

-- ----- Planejador -----

local GearPlan, GearWindow, GearSlots = ns.GearPlan, ns.GearWindow, ns.GearSlots

local function ResetGear()
    ns.db.gearPlans, ns.db.gearBank = nil, nil
    H.cursor = nil
    GearWindow:Hide()
end

test("gear: espacos e regra de encaixe", function()
    eq(#GearSlots:All(), 17, "17 espacos (sem camisa e tabardo)")
    eq(#GearSlots:Column("left"), 6, "coluna esquerda")
    eq(#GearSlots:Column("right"), 8, "coluna direita")
    eq(#GearSlots:Column("bottom"), 3, "armas embaixo")
    check(GearSlots:Fits("INVTYPE_ROBE", 5), "manto no peito")
    check(GearSlots:Fits("INVTYPE_WEAPON", 17), "arma de uma mao na secundaria")
    check(not GearSlots:Fits("INVTYPE_2HWEAPON", 17), "duas maos so na principal")
    eq(#GearSlots:Candidates("INVTYPE_NON_EQUIP_IGNORE"), 0, "pocao nao entra")
end)

test("gear: ID e link digitados", function()
    eq((ns.GearItems:Parse("16727")), 16727, "ID")
    eq((ns.GearItems:Parse("  42 ")), 42, "ID com espacos")
    local id, link = ns.GearItems:Parse("|cnIQ3:|Hitem:1005::::::::60:::::|h[Trinket B]|h|r")
    eq(id, 1005, "ID do link do Forever (cor |cnIQ3:)")
    has(link, "|Hitem:1005:", "link guardado")
    eq(ns.GearItems:Parse("abc"), nil, "texto invalido")
    eq(ns.GearItems:Parse("0"), nil, "zero invalido")
end)

test("gear: planos por personagem (criar, renomear, selecionar, excluir)", function()
    ResetGear()
    local plans = GearPlan:Plans()
    eq(#plans, 1, "comeca com um plano")
    eq(plans[1].name, L["BiS"], "plano padrao")
    eq(GearPlan:Create("  Phase 1  "), 2, "novo plano")
    eq(GearPlan:Active().name, "Phase 1", "nome sem espacos e selecionado")
    eq(GearPlan:Create("   "), nil, "nome vazio recusado")
    check(GearPlan:Rename(2, "Raid"), "renomeado")
    check(GearPlan:Select(1), "volta ao primeiro")
    check(GearPlan:Delete(2), "excluido")
    eq(#GearPlan:Plans(), 1, "sobrou um")
    check(not GearPlan:Delete(1), "o ultimo nao e excluido")
    check(ns.db.gearPlans[GearPlan.CharacterKey()], "guardado pelo personagem")
    -- Outro personagem tem planos proprios
    GearPlan:Place({ id = 1001, equipLoc = "INVTYPE_HEAD" })
    local name = H.units.player.name
    H.units.player.name = "Alt"
    eq(#GearPlan:Plans(), 1, "outro personagem")
    eq(GearPlan:Get(1), nil, "sem itens do outro")
    H.units.player.name = name
    eq(GearPlan:Get(1).id, 1001, "itens do primeiro mantidos")
    -- Defaults da pagina nao apagam planos
    ns.Config:ResetSection("gear")
    eq(GearPlan:Get(1).id, 1001, "planos fora das opcoes")
end)

test("gear: duas maos, escudo e aneis no espaco certo", function()
    ResetGear()
    eq(GearPlan:Place({ id = 1012, equipLoc = "INVTYPE_WEAPON" }), 16, "uma mao vai para a principal")
    eq(GearPlan:Place({ id = 1011, equipLoc = "INVTYPE_SHIELD" }), 17, "escudo na secundaria")
    eq(GearPlan:Place({ id = 1010, equipLoc = "INVTYPE_2HWEAPON" }), 16, "duas maos")
    eq(GearPlan:Get(17), nil, "duas maos limpa a secundaria")
    eq(GearPlan:Place({ id = 1011, equipLoc = "INVTYPE_SHIELD" }), 17, "escudo de novo")
    eq(GearPlan:Get(16), nil, "secundaria tira a de duas maos")
    eq(GearPlan:Place({ id = 1007, equipLoc = "INVTYPE_FINGER" }), 11, "primeiro anel")
    eq(GearPlan:Place({ id = 1007, equipLoc = "INVTYPE_FINGER" }), 12, "segundo anel no espaco livre")
    local slot, reason = GearPlan:Place({ id = 1001, equipLoc = "INVTYPE_HEAD" }, 5)
    eq(slot, nil, "capacete no peito recusado")
    eq(reason, "wrongSlot", "motivo")
    slot, reason = GearPlan:Place({ id = 1002, equipLoc = "INVTYPE_NON_EQUIP_IGNORE" })
    eq(reason, "notEquipment", "pocao recusada")
end)

test("gear: janela abre, adiciona por ID, link, arrastar e Shift+clique", function()
    ResetGear()
    SlashCmdList.GEARPLANNER("")
    check(GearWindow:IsShown(), "/bis abre")
    local parts = GearWindow:Parts()
    -- Por ID na caixa (Enter)
    parts.input:SetText("1001")
    H.script(parts.input, "OnEnterPressed")
    eq(GearPlan:Get(1).id, 1001, "capacete pelo ID")
    has(parts.status:GetText(), string.format(L["%s added to %s."], "Helm of Testing", L["Head"]), "mensagem")
    eq(parts.input:GetText(), "", "caixa limpa")
    -- ID que nao existe e item que nao se equipa
    eq(GearWindow:AddItem("999999"), nil, "inexistente")
    has(parts.status:GetText(), L["Item not found."], "aviso de inexistente")
    eq(GearWindow:AddItem("1002"), nil, "pocao")
    has(parts.status:GetText(), L["This item cannot be equipped."], "aviso de nao equipavel")
    -- Espaco selecionado + ID que nao cabe nele
    H.script(parts.buttons[5], "OnClick", "LeftButton")
    eq(GearWindow:Parts().selected, 5, "peito selecionado")
    eq(GearWindow:AddItem("1001", GearWindow:Parts().selected), nil, "capacete nao cabe no peito")
    has(parts.status:GetText(), string.format(L["This item does not fit the %s slot."], L["Chest"]), "aviso do espaco")
    -- Shift+clique num link com o espaco selecionado
    ChatEdit_InsertLink(H.link(1003))
    eq(GearPlan:Get(5).id, 1003, "peito pelo Shift+clique")
    eq(GearWindow:Parts().selected, nil, "selecao limpa")
    -- Shift+clique com a caixa em foco: o link vai para a caixa
    parts.input:SetFocus()
    ChatEdit_InsertLink(H.link(1005))
    eq(parts.input:GetText(), H.link(1005), "link na caixa")
    parts.input:ClearFocus()
    -- Arrastar das bolsas
    H.cursor = { id = 1004, link = H.link(1004) }
    H.script(parts.buttons[14], "OnReceiveDrag")
    eq(GearPlan:Get(14).id, 1004, "berloque arrastado")
    eq(H.cursor, nil, "cursor limpo")
    -- Clique com item no cursor tambem poe o item
    H.cursor = { id = 1007, link = H.link(1007) }
    H.script(parts.buttons[11], "OnClick", "LeftButton")
    eq(GearPlan:Get(11).id, 1007, "anel pelo clique com cursor")
    -- Desenho: icone, nivel e boneco vestido
    GearWindow:Refresh()
    eq(parts.buttons[1].ilvl:GetText(), "200", "nivel do capacete")
    eq(parts.buttons[1].info.id, 1001, "item no botao")
    has(table.concat(parts.actor:Worn(), " "), "item:1004", "boneco veste o plano")
    eq(parts.scene:GetFrameLevel() ~= nil, true, "cena criada")
    eq(S(parts.scene).sceneID, 595, "mesma cena da janela de personagem")
    eq(parts.actor.unit, "player", "ator e o jogador")
    eq(parts.actor.sheathed, false, "armas a mostra")
    eq(parts.scene.activeCamera.zoom, 10 * 0.78, "camera mais perto (boneco maior)")
    GearWindow:Hide(); GearWindow:Show()
    eq(parts.scene.activeCamera.zoom, 10 * 0.78, "zoom nao acumula ao reabrir")
    -- Girar arrastando: muda so o angulo do ator, sem animacao
    local cursorX = 100
    set("GetCursorPosition", function() return cursorX, 0 end)
    H.script(parts.scene, "OnMouseDown")
    cursorX = 150
    H.script(parts.scene, "OnUpdate")
    H.script(parts.scene, "OnMouseUp")
    eq(parts.actor:GetYaw(), 0.5, "girou pelo angulo")
    eq(parts.actor.animations, 0, "sem animacao de virar")
    eq(parts.buttons[2].info, nil, "espaco vazio")
    GearWindow:Hide()
end)

test("gear: ja tenho (equipado, bolsas e banco lembrado)", function()
    ResetGear()
    local own = ns.GearOwnership
    eq(own:Where(1001), "equipped", "capacete equipado")
    eq(own:Where(1002), "bags", "pocao nas bolsas")
    eq(own:Where(1009), nil, "nao tem")
    check(not own:BankKnown(), "banco ainda nao visto")
    H.bags[6] = { [1] = { id = 1009 } }
    H.fire("BANKFRAME_OPENED")
    H.advance(0.3)
    eq(own:Where(1009), "bank", "no banco")
    H.bags[6] = nil
    H.fire("BANKFRAME_CLOSED")
    H.fire("BAG_UPDATE_DELAYED")
    H.advance(0.3)
    eq(own:Where(1009), "bank", "lembrado depois de fechar")
    -- Resumo conta o que ja tem (duas maos conta pelos dois espacos)
    GearPlan:Place({ id = 1001, equipLoc = "INVTYPE_HEAD" })
    GearPlan:Place({ id = 1010, equipLoc = "INVTYPE_2HWEAPON" })
    GearWindow:Show()
    GearWindow:Refresh()
    has(GearWindow:Parts().summary:GetText(),
        string.format(L["Average item level: %s  |  Owned: %d of %d planned"], "213.3", 1, 2), "resumo com media e posse")
    check(GearWindow:Parts().buttons[1].check:IsShown(), "marca de ja tenho")
    check(not GearWindow:Parts().buttons[16].check:IsShown(), "sem marca")
    GearWindow:Hide()
end)

test("gear: novo plano, renomear e excluir pela janela (popups)", function()
    ResetGear()
    GearWindow:Show()
    GearWindow:NewPlan()
    H.popup.editBox:SetText("Phase 2")
    StaticPopupDialogs[H.popup.which].OnAccept(H.popup, H.popup.data)
    eq(GearPlan:Active().name, "Phase 2", "criado pelo popup")
    GearWindow:RenamePlan()
    eq(H.popup.editBox:GetText(), "Phase 2", "nome atual no popup")
    H.popup.editBox:SetText("Raid")
    StaticPopupDialogs[H.popup.which].OnAccept(H.popup, H.popup.data)
    eq(GearPlan:Active().name, "Raid", "renomeado")
    GearWindow:DeletePlan()
    StaticPopupDialogs[H.popup.which].OnAccept(H.popup, H.popup.data)
    eq(#GearPlan:Plans(), 1, "excluido")
    GearWindow:DeletePlan()
    has(GearWindow:Parts().status:GetText(), L["You need at least one plan."], "nao exclui o ultimo")
    GearWindow:Hide()
end)

test("gear: aba Planejador na janela de personagem (abrir, trocar de aba, fechar)", function()
    ResetGear()
    CharacterFrame:Show()
    CharacterFrame:ShowSubFrame("PaperDollFrame")
    -- Nenhum Show/Hide do addon nos paineis da Blizzard nem abrir a janela (taint)
    local blizzardCalls = {}
    for _, frame in ipairs({ PaperDollFrame, ReputationFrame, CharacterStatsPaneScrollBox, PaperDollSidebarTabs,
                             CharacterFrameRightPaneToggleButton }) do
        local show, hide = frame.Show, frame.Hide
        rawset(frame, "Show", function(self, ...) blizzardCalls[#blizzardCalls + 1] = "Show"; return show(self, ...) end)
        rawset(frame, "Hide", function(self, ...) blizzardCalls[#blizzardCalls + 1] = "Hide"; return hide(self, ...) end)
    end
    local toggled = 0
    set("ToggleCharacter", function() toggled = toggled + 1 end)
    local tab = ns.GearTab:Button()
    check(tab, "aba criada")
    eq(tab:GetParent(), CharacterFrameModeTabs, "junto das abas laterais")
    local point, relativeTo, relPoint, x, y = tab:GetPoint(1)
    eq(relativeTo, CharacterFrameModeTab6, "abaixo da Statistics")
    eq(relPoint, "BOTTOMLEFT", "ancora embaixo")
    eq(y, -2, "mesmo espaco das outras")
    check(tab:IsShown(), "aba visivel")
    -- Abrir pela aba: painel ativo e pecas da aba de personagem ficam transparentes
    H.script(tab, "OnClick")
    check(ns.GearTab:IsOpen(), "planejador aberto")
    check(GearWindow:IsShown(), "conteudo visivel")
    eq(GearWindow:Parts().frame:GetParent(), ns.GearTab:Host(), "conteudo dentro da janela de personagem")
    check(ns.GearTab:Host():GetFrameLevel() < CharacterFrame.PortraitContainer:GetFrameLevel(), "abaixo do retrato da classe")
    check(ns.GearTab:Host():GetFrameLevel() > CharacterModelScene:GetFrameLevel(), "acima dos paineis")
    eq(PaperDollFrame:GetAlpha(), 0, "painel de personagem transparente")
    eq(CharacterStatsPaneScrollBox:GetAlpha(), 0, "lista de atributos transparente")
    eq(PaperDollSidebarTabs:GetAlpha(), 0, "icones do painel direito transparentes")
    eq(CharacterFrameRightPaneToggleButton:GetAlpha(), 0, "botao de recolher transparente")
    check(not CharacterFrameRightPaneToggleButton:IsMouseEnabled(), "botao de recolher sem clique")
    check(not CharacterFrameModeTab1:IsChecked(), "outras abas desmarcadas")
    check(tab.SelectedTexture:IsShown(), "nossa aba marcada")
    eq(CharacterFrame.TitleContainer.TitleText:GetText(), L["Gear planner"], "titulo do planejador")
    -- Disposicao como na aba de personagem: 43 px entre espacos; pulsos na 8a posicao
    local function Y(slotID) return select(5, GearWindow:Parts().buttons[slotID]:GetPoint(1)) end
    eq(Y(1), -48, "cabeca no topo")
    eq(Y(2) - Y(1), -43, "espacos proximos")
    eq(Y(9), -48 - 7 * 43, "pulsos na mesma altura da aba de personagem")
    eq(Y(14), Y(9), "berloque 2 alinhado com os pulsos")
    check(Y(16) < Y(9) - 38, "armas abaixo das colunas")
    eq(#blizzardCalls, 0, "abrir nao chama Show/Hide nos paineis da Blizzard")
    -- Outra aba: a janela troca o painel; o planejador fecha e devolve a opacidade
    CharacterFrame:OnModeTabClicked(CharacterFrameModeTab2)
    check(not ns.GearTab:IsOpen(), "fechou ao trocar de aba")
    check(not GearWindow:IsShown(), "conteudo escondido")
    check(ReputationFrame:IsShown(), "reputacao aberta")
    check(CharacterFrameModeTab2:IsChecked(), "aba de reputacao marcada")
    eq(CharacterFrame.TitleContainer.TitleText:GetText(), "ReputationFrame", "titulo da reputacao mantido")
    check(not tab.SelectedTexture:IsShown(), "nossa aba desmarcada")
    eq(PaperDollFrame:GetAlpha(), 1, "opacidade devolvida")
    check(CharacterFrameRightPaneToggleButton:IsMouseEnabled(), "clique do botao devolvido")
    -- Voltar para o painel que estava "ativo" por baixo: so a opacidade volta
    CharacterFrame:ShowSubFrame("PaperDollFrame")
    H.script(tab, "OnClick")
    CharacterFrame:OnModeTabClicked(CharacterFrameModeTab1)
    check(PaperDollFrame:IsShown() and PaperDollFrame:GetAlpha() == 1, "personagem de volta, opaco")
    eq(ns.GearTab:Host():GetFrameStrata(), "MEDIUM", "vindo do personagem: camada da janela")
    -- Vindo da aba Estatisticas (lista na camada HIGH): o planejador sobe para HIGH, senao as
    -- linhas invisiveis ficam por cima dos espacos e pegam os cliques
    CharacterFrame:OnModeTabClicked(CharacterFrameModeTab6)
    H.script(tab, "OnClick")
    eq(ns.GearTab:Host():GetFrameStrata(), "HIGH", "acima da lista de estatisticas")
    check(ns.GearTab:Host():GetFrameLevel() < CharacterFrame.PortraitContainer:GetFrameLevel(), "nivel mantido")
    CharacterFrame:OnModeTabClicked(CharacterFrameModeTab1)
    H.script(tab, "OnClick")
    eq(ns.GearTab:Host():GetFrameStrata(), "MEDIUM", "de volta a camada da janela")
    CharacterFrame:OnModeTabClicked(CharacterFrameModeTab1)
    -- Fechar a janela de personagem fecha o planejador
    H.script(tab, "OnClick")
    CharacterFrame:Hide()
    check(not ns.GearTab:IsOpen(), "fechou com a janela")
    eq(PaperDollFrame:GetAlpha(), 1, "personagem opaco ao reabrir")
    eq(CharacterFrame.TitleContainer.TitleText:GetText(), "Tester", "titulo devolvido")
    check(CharacterFrameModeTab1:IsChecked(), "aba de personagem marcada de novo")
    -- /bis: com a janela aberta, alternam a aba; fechada, abrem a janela propria
    -- (o addon nunca abre a janela de personagem)
    SlashCmdList.GEARPLANNER("")
    eq(toggled, 0, "nao abriu a janela de personagem")
    check(not ns.GearTab:IsOpen(), "sem a janela de personagem, sem a aba")
    check(GearWindow:Parts().window:IsShown(), "abriu a janela propria")
    SlashCmdList.GEARPLANNER("")
    check(not GearWindow:IsShown(), "/bis de novo fecha")
    eq(SLASH_GEARPLANNER2, "/bis", "comando /bis registrado")
    CharacterFrame:Show()
    SlashCmdList.GEARPLANNER("")
    check(ns.GearTab:IsOpen(), "/bis com a janela aberta abre a aba")
    check(not GearWindow:Parts().window:IsShown(), "janela propria fechada")
    SlashCmdList.GEARPLANNER("")
    check(not ns.GearTab:IsOpen(), "/bis de novo fecha")
    eq(toggled, 0, "em nenhum momento abriu a janela de personagem")
    for _, frame in ipairs({ PaperDollFrame, ReputationFrame, CharacterStatsPaneScrollBox, PaperDollSidebarTabs,
                             CharacterFrameRightPaneToggleButton }) do
        rawset(frame, "Show", nil); rawset(frame, "Hide", nil)
    end
end)

test("gear: opcoes da aba e do planejador (sem aba abre em janela propria)", function()
    ResetGear()
    local tab = ns.GearTab:Button()
    ns.Config:Set("gear.characterButton", false)
    check(not tab:IsShown(), "aba escondida pela opcao")
    GearWindow:Show()
    check(GearWindow:IsShown(), "abriu mesmo sem a aba")
    check(GearWindow:Parts().window and GearWindow:Parts().window:IsShown(), "em janela propria")
    eq(GearWindow:Parts().frame:GetParent(), GearWindow:Parts().window, "conteudo na janela propria")
    GearWindow:Hide()
    ns.Config:Set("gear.characterButton", true)
    check(tab:IsShown(), "aba de volta")
    GearWindow:Show()
    check(ns.GearTab:IsOpen(), "volta a abrir na aba")
    ns.Config:Set("gear.enabled", false)
    check(not GearWindow:IsShown(), "desligar fecha o planejador")
    check(not tab:IsShown(), "desligar esconde a aba")
    local mark = #H.printed
    GearWindow:Show()
    check(not GearWindow:IsShown(), "desligado nao abre")
    check(H.printedWith(L["The gear planner is turned off. Turn it on in Options > AddOns > Gear Planner."], mark), "aviso")
    ns.Config:Set("gear.enabled", true)
end)

test("gear: pagina nas Opcoes do jogo (caixas gravam, travam desligado e /bis options abre)", function()
    eq(H.settings.registered and H.settings.registered.name, "Gear Planner", "pagina registrada")
    check(H.settings.addon, "categoria de addon")
    local panel = ns.Options:Panel()
    panel:Show()
    local boxes = {}
    H.find(function(o)
        if S(o).kind == "CheckButton" and S(o).parent == panel then boxes[#boxes + 1] = o end
        return false
    end)
    eq(#boxes, 7, "sete opcoes (com a base embutida)")
    check(boxes[1]:GetChecked(), "ligado marcado")
    boxes[1]:SetChecked(false)
    H.script(boxes[1], "OnClick")
    eq(ns.Config:Get("gear.enabled"), false, "caixa grava")
    check(not boxes[2]:IsEnabled(), "aba travada com o planejador desligado")
    boxes[1]:SetChecked(true)
    H.script(boxes[1], "OnClick")
    check(boxes[2]:IsEnabled(), "destrava")
    panel:Hide()
    SlashCmdList.GEARPLANNER("options")
    eq(H.settings.opened, "category-id", "abre a categoria")
end)

-- ----- Planejador: de onde vem cada item -----
local Sources = ns.GearItemSources

-- Base embutida: os testes de origem usam uma base vazia (os IDs de teste podem existir na real);
-- os testes da base trocam por uma falsa ou pela real e voltam para a vazia.
local RealData = ns.GearData
local EmptyData = { items = {}, npcs = {}, quests = {}, objects = {}, recipes = {}, zones = {}, l10n = {} }
local function UseData(data)
    ns.GearData = data
    ns.GearSourceBuiltin:Reset()
    ns.GearQuestChain:Reset()
    Sources:Reset()
end
UseData(EmptyData)

--- Addons de dados falsos: ForeverDungeonJournal e Questie.
local function FakeDataAddons()
    set("ForeverDungeonJournal_NS", { DB = {
        Scholomance = {
            bosses = {
                { name = "Darkmaster Gandling", npcID = 1853, loot = { { 1001, "Helm of Testing", "Head, Plate", 4 } } },
                { name = "Trash Drops", trash = true,
                  loot = { { 1003, "Chestguard", "Chest, Plate", 3, "Risen Warrior / Risen Protector" } } },
            },
            quests = {
                { id = 4974, name = "For The Horde!", faction = "Horde", turnin = "Thrall, Orgrimmar",
                  rewardItems = { { 1004, "Trinket A", 3 } } },
                { id = 5102, name = "General Drakkisath's Demise", faction = "Alliance",
                  rewardItems = { { 1004, "Trinket A", 3 } } },
                { id = 84198, name = "Saving the Best for Last", faction = "Both", classOnly = "PALADIN",
                  rewardItems = { { 1005, "Trinket B", 4 } } },
            },
        },
        ["Upper Blackrock Spire"] = {
            bosses = { { name = "Guard A", npcID = 1, loot = { { 1001 } } }, { name = "Guard B", npcID = 2, loot = { { 1001 } } } },
        },
    } })
    local npcs = {
        [1853] = { name = "Darkmaster Gandling", zoneID = 2057 },
        [10486] = { name = "Risen Warrior", zoneID = 2057 },
        [10408] = { name = "Rockwing Gargoyle", zoneID = 2017 },
        [500] = { name = "Quartermaster Zigris", zoneID = 2017 },
        [9000] = { name = "Thrall" },
    }
    local items = {
        [1001] = { npcDrops = { 1853 } },
        [1003] = { npcDrops = { 10486, 10408 } },
        [1004] = { questRewards = { 4974 } },
        [1006] = { npcDrops = { 1, 2, 3, 4, 5, 6, 7 } },
        [1007] = { vendors = { 500 } },
        [1012] = { questRewards = { 7000 } },
    }
    local quests = {
        [4974] = { name = "For The Horde!", finishedBy = { { 9000 } } },
        [7000] = { name = "Alliance Only", requiredRaces = 77 }, -- 77 = raças da Aliança
    }
    local db = {
        QueryItemSingle = function(id, key) return items[id] and items[id][key] end,
        QueryNPCSingle = function(id, key) return npcs[id] and npcs[id][key] end,
        QueryQuestSingle = function(id, key) return quests[id] and quests[id][key] end,
        QueryObjectSingle = function() end,
    }
    set("QuestieLoader", { ImportModule = function(_, name) if name == "QuestieDB" then return db end end })
    set("C_Map", { GetAreaInfo = function(id) return ({ [2057] = "Scholomance", [2017] = "Stratholme" })[id] end })
    set("UnitRace", function() return "Orc", "Orc", 2 end) -- Orc: bit 2 (Horda)
    ns.GearSourceJournal:Reset()
    Sources:Reset()
end

local function Joined(id) return table.concat(Sources:Lines(id), " | ") end

test("gear: origem pelo ForeverDungeonJournal e pelo Questie, sem repetir", function()
    FakeDataAddons()
    eq(Joined(1001), string.format(L["%s — %s"], "Scholomance", "Darkmaster Gandling") .. " | "
        .. string.format(L["%s — %s"], "Upper Blackrock Spire", "Guard A, Guard B"), "bosses juntos por dungeon, Questie nao repete")
    eq(Joined(1003), string.format(L["%s — trash (%s)"], "Scholomance", "Risen Warrior / Risen Protector") .. " | "
        .. string.format(L["Drop: %s"], "Rockwing Gargoyle") .. " (Stratholme)", "trash e drop de outra zona")
    eq(Joined(1004), string.format(L["Quest: %s"], "For The Horde!") .. " (Thrall, Orgrimmar)", "so a quest da Horda, sem repetir")
    eq(Joined(1005), "", "quest de outra classe oculta")
    eq(Joined(1006), string.format(L["World drop (%d creatures)"], 7), "drop do mundo resumido")
    eq(Joined(1007), string.format(L["Vendor: %s"], "Quartermaster Zigris") .. " (Stratholme)", "vendedor com zona")
    eq(Joined(1012), "", "quest so da Alianca pelo Questie oculta")
    -- Quest concluida ganha a marca
    set("C_QuestLog", { IsQuestFlaggedCompleted = function(id) return id == 4974 end })
    has(Joined(1004), "ReadyCheck-Ready", "marca de concluida")
    -- Desligar o diario: o Questie assume
    ns.Config:Set("gear.sourceJournal", false)
    eq(Joined(1001), string.format(L["Drop: %s"], "Darkmaster Gandling") .. " (Scholomance)", "so o Questie")
    ns.Config:Set("gear.sourceJournal", true)
    -- Sem os addons: nada e sem erro
    set("ForeverDungeonJournal_NS", nil)
    set("QuestieLoader", nil)
    ns.GearSourceJournal:Reset()
    Sources:Reset()
    eq(Joined(1001), "", "sem fontes externas")
    check(not Sources:JournalDetected() and not Sources:QuestieDetected(), "nao detectados")
    ns.GearSourceJournal:Reset()
    Sources:Reset()
end)

test("gear: origem aprendida jogando (saque e registro de quests)", function()
    ns.db.gearLearned = nil
    Sources:Reset()
    -- Saque de uma criatura alvo numa instancia
    H.units.target = { name = "Ragged Ghoul", guid = "Creature-0-1-2-3-555-0001", classification = "normal" }
    set("GetInstanceInfo", function() return "Stratholme", "party" end)
    set("GetNumLootItems", function() return 2 end)
    set("GetLootSlotLink", function(slot) return slot == 1 and H.link(1009) or H.link(1002) end)
    set("GetLootSourceInfo", function() return "Creature-0-1-2-3-555-0001", 1 end)
    H.fire("LOOT_OPENED")
    eq(Joined(1009), string.format(L["Looted from %s"], "Ragged Ghoul") .. " (Stratholme)", "saque aprendido")
    eq(ns.db.gearLearned[1002], nil, "pocao nao e guardada")
    -- Saque de outro corpo (GUID diferente do alvo): nao atribui
    set("GetLootSourceInfo", function() return "Creature-0-1-2-3-999-0002", 1 end)
    set("GetLootSlotLink", function() return H.link(1008) end)
    H.fire("LOOT_OPENED")
    eq(ns.db.gearLearned[1008], nil, "sem atribuir ao alvo errado")
    H.units.target = nil
    -- Registro de quests
    set("C_QuestLog", {
        GetNumQuestLogEntries = function() return 1 end,
        GetInfo = function() return { questID = 55, title = "Red Silk Bandanas" } end,
    })
    set("GetNumQuestLogRewards", function() return 1 end)
    set("GetNumQuestLogChoices", function() return 0 end)
    set("GetQuestLogRewardInfo", function(i, qid) if qid == 55 then return nil, nil, 1, 0, nil, 1012 end end)
    H.fire("QUEST_LOG_UPDATE")
    H.advance(2.1)
    eq(Joined(1012), string.format(L["Quest: %s"], "Red Silk Bandanas"), "quest aprendida do registro")
    -- Desligar o aprendizado esconde e para de coletar
    ns.Config:Set("gear.sourceLearned", false)
    eq(Joined(1009), "", "aprendido desligado")
    ns.Config:Set("gear.sourceLearned", true)
    ns.db.gearLearned = nil
    Sources:Reset()
end)

test("gear: chain de quests pelo diario, com passo do Forever e quest equivalente", function()
    FakeDataAddons()
    local journal = rawget(_G, "ForeverDungeonJournal_NS")
    journal.QUEST_PREREQ_CHAINS = { [4974] = {
        { id = 98325, name = "Blood and Thunder" },
        { id = 4903, name = "Warlord's Command", needsDungeon = true },
    } }
    journal.QUEST_PREREQ_DETAILS = { [4903] = { pickup = "Rexxar, Desolace" } }
    journal.QUEST_DONE_BY = { [98325] = { 98326 } }
    local done = { [98326] = true }
    set("C_QuestLog", { IsQuestFlaggedCompleted = function(id) return done[id] == true end })
    ns.GearQuestChain:Reset()
    Sources:Reset()
    local lines = Sources:Lines(1004)
    eq(#lines, 2, "quest + resumo da chain")
    eq(lines[2], "   " .. string.format(L["Chain: %d of %d done — next: %s"], 1, 3, "Warlord's Command" .. L[" (dungeon)"])
        .. " (Rexxar, Desolace)", "resumo: feito pela equivalente, proximo com quem entrega")
    local full = Sources:Lines(1004, { fullChain = true })[2]
    has(full, L["Chain:"], "chain inteira")
    has(full, "ReadyCheck-Ready:0|t|cff40d0401. Blood and Thunder|r", "passo feito")
    has(full, "|cffffd1002. Warlord's Command", "proximo em destaque")
    has(full, "3. For The Horde!", "ultimo passo e a quest do item")
    -- Tudo feito
    done[4903], done[4974] = true, true
    eq(Sources:Lines(1004)[2], "   " .. string.format(L["Chain complete (%d steps)"], 3), "chain completa")
    -- Opcao desligada: so a linha da quest
    ns.Config:Set("gear.showChains", false)
    eq(#Sources:Lines(1004), 1, "sem chain com a opcao desligada")
    ns.Config:Set("gear.showChains", true)
    ns.GearQuestChain:Reset()
    ns.GearSourceJournal:Reset()
    Sources:Reset()
end)

test("gear: chain pelo Questie quando o diario nao tem a quest", function()
    FakeDataAddons()
    -- Questie: 6000 <- 5999 (iniciada por Thrall); item 1011 vem da 6000
    local loader = rawget(_G, "QuestieLoader")
    local db = loader:ImportModule("QuestieDB")
    local items, quests = db.QueryItemSingle, db.QueryQuestSingle
    db.QueryItemSingle = function(id, key)
        if id == 1011 and key == "questRewards" then return { 6000 } end
        return items(id, key)
    end
    db.QueryQuestSingle = function(id, key)
        local extra = {
            [6000] = { name = "Final Step", preQuestSingle = { 5999 } },
            [5999] = { name = "First Step", startedBy = { { 9000 } } },
        }
        if extra[id] then return extra[id][key] end
        return quests(id, key)
    end
    set("C_QuestLog", { IsQuestFlaggedCompleted = function() return false end })
    ns.GearQuestChain:Reset()
    Sources:Reset()
    local lines = Sources:Lines(1011)
    eq(lines[1], string.format(L["Quest: %s"], "Final Step"), "quest pelo Questie")
    eq(lines[2], "   " .. string.format(L["Chain: %d of %d done — next: %s"], 0, 2, "First Step") .. " (Thrall)",
        "chain montada pelo Questie")
    -- Quest sem passos anteriores: sem linha de chain
    eq(#Sources:Lines(1007), 1, "vendedor sem chain")
    ns.GearQuestChain:Reset()
    ns.GearSourceJournal:Reset()
    Sources:Reset()
end)

test("gear: origem so na coluna da direita: dungeon em destaque e cartoes dos bosses", function()
    ns.db.gearPlans = nil
    FakeDataAddons()
    -- Diario: nivel/lugar da dungeon, nivel e RARE do boss, retrato e abrir no boss
    local journalNS = rawget(_G, "ForeverDungeonJournal_NS")
    journalNS.DB.Scholomance.level, journalNS.DB.Scholomance.location = "58-60", "Western Plaguelands"
    journalNS.DB.Scholomance.bosses[1].rare = true
    journalNS.BOSS_LEVELS = { Scholomance = { ["Darkmaster Gandling"] = 61 } }
    function journalNS.SetBossPortrait(texture, page, boss)
        texture:SetTexture(boss.trash and "trash-icon" or ("portrait:" .. boss.name))
        return true
    end
    local opened
    function journalNS.OpenBossPage(page, index) opened = { page = page, index = index } end
    local journal = CreateFrame("Frame", "ForeverDungeonJournalFrame", UIParent)
    set("ForeverDungeonJournalFrame", journal)
    journal:Hide()
    function journalNS.ToggleJournal() journal:Show() end
    ns.GearSourceJournal:Reset()
    Sources:Reset()

    GearWindow:Show()
    GearWindow:AddItem("1001")
    GearWindow:AddItem("1004")
    H.advance(0.2) -- redesenho agrupado
    local parts = GearWindow:Parts()
    -- Tooltip do espaco: sem a origem
    H.script(parts.buttons[1], "OnEnter")
    local lines = table.concat(S(GameTooltip).lines, "\n")
    check(not lines:find("Darkmaster Gandling", 1, true), "origem fora da tooltip")
    has(lines, L["Select the slot to see where to get it."], "dica de selecionar")
    -- Selecionado: dungeon em destaque, cartao do boss com retrato, nivel e RARE
    H.script(parts.buttons[1], "OnClick", "LeftButton")
    local View = ns.GearSourceView
    local header = View:Headers()[1]
    eq(header.name:GetText(), "Scholomance", "dungeon em destaque")
    -- O titulo e medido depois de receber a largura (texto que quebra em 2 linhas nao fica por baixo)
    local _, _, _, _, titleY = header.name:GetPoint(1)
    check(titleY <= -(28 + 8), "dungeon abaixo do titulo de duas linhas")
    eq(header.info:GetText(), "LV 58-60  ·  Western Plaguelands", "nivel e lugar da dungeon")
    local rows = View:Rows()
    eq(#rows, 3, "Gandling e os dois guardas da outra dungeon")
    eq(View:Headers()[2].name:GetText(), "Upper Blackrock Spire", "segunda dungeon em destaque")
    eq(rows[1].name:GetText(), "Darkmaster Gandling", "nome do boss")
    eq(rows[1].level:GetText(), "61", "nivel do boss")
    eq(rows[1].rare:GetText(), L["RARE"], "boss raro")
    eq(rows[1].portrait:GetTexture(), "portrait:Darkmaster Gandling", "retrato do diario")
    -- Clicar abre o diario no boss
    H.script(rows[1], "OnClick")
    check(journal:IsShown(), "diario aberto")
    eq(opened and opened.page, "Scholomance", "na dungeon")
    eq(opened and opened.index, 1, "no boss")
    -- Trash: cartao com o icone de trash e os mobs
    GearWindow:AddItem("1003")
    H.advance(0.2)
    H.script(parts.buttons[5], "OnClick", "LeftButton")
    rows = View:Rows()
    eq(rows[1].name:GetText(), L["Trash"], "cartao de trash")
    eq(rows[1].portrait:GetTexture(), "trash-icon", "icone de trash")
    H.script(rows[1], "OnClick")
    eq(opened.index, 2, "abre no trash")
    -- Quest sem chain: topico "Quest" com um cartao (sem cartao de boss)
    H.script(parts.buttons[13], "OnClick", "LeftButton")
    eq(#View:Rows(), 0, "quest nao vira cartao de boss")
    eq(View:ChainHeads()[1].title:GetText(), L["Quest"], "topico Quest")
    eq(View:Steps()[1].name:GetText(), "For The Horde!", "cartao da quest")
    eq(View:Steps()[1].giver:GetText(), "Thrall, Orgrimmar", "quem entrega embaixo")
    check(not View:WowheadButton():IsShown(), "sem botao do Wowhead com origem")
    -- Nota pelo popup: aparece na tooltip e na coluna
    GearWindow:EditNote(13)
    H.popup.editBox:SetText("  Ask the guild  ")
    StaticPopupDialogs[H.popup.which].OnAccept(H.popup, H.popup.data)
    eq(GearPlan:Get(13).note, "Ask the guild", "nota guardada")
    H.advance(0.2)
    has(View:Text(), "Ask the guild", "nota na coluna")
    H.script(parts.buttons[13], "OnEnter")
    has(table.concat(S(GameTooltip).lines, "\n"), string.format(L["Note: %s"], "Ask the guild"), "nota na tooltip")
    GearPlan:SetNote(13, "   ")
    eq(GearPlan:Get(13).note, nil, "nota apagada")
    -- Item sem origem conhecida
    GearWindow:AddItem("1009")
    H.advance(0.2)
    H.script(parts.buttons[5], "OnClick", "LeftButton")
    has(View:Text(), L["Unknown source."], "origem desconhecida")
    -- Botão "Consultar no Wowhead": abre o link do item, selecionado e só de leitura
    local wowhead = View:WowheadButton()
    check(wowhead:IsShown(), "botao do Wowhead sem origem")
    H.popup = nil
    H.script(wowhead, "OnClick", "LeftButton")
    check(H.popup ~= nil, "popup do link aberto")
    eq(H.popup.editBox:GetText(), "https://www.wowhead.com/forever/item=1009", "link do item")
    check(S(H.popup.editBox).highlighted, "link selecionado")
    H.popup.editBox:SetText("abc")
    H.script(H.popup.editBox, "OnTextChanged", true)
    eq(H.popup.editBox:GetText(), "https://www.wowhead.com/forever/item=1009", "link so de leitura")
    -- Sem addon de dados: explica como ter as origens
    set("ForeverDungeonJournal_NS", nil)
    set("QuestieLoader", nil)
    ns.GearSourceJournal:Reset()
    Sources:Reset()
    GearWindow:Refresh()
    has(View:Text(), L["Unknown source. The ForeverDungeonJournal addon may know it (raids and Forever dungeons)."],
        "so com a base embutida: sugere o diario")
    ns.Config:Set("gear.sourceBuiltin", false)
    GearWindow:Refresh()
    has(View:Text(), L["Install the Dungeon Journal or Questie addon to see where items come from. Items you loot or get from quests will also show here as you play."], "dica sem addons")
    check(View:WowheadButton():IsShown(), "botao do Wowhead sem addons")
    ns.Config:Set("gear.sourceBuiltin", true)
    GearWindow:Hide()
    ns.GearSourceJournal:Reset()
    Sources:Reset()
end)

--- Base embutida falsa (mesmo formato de Data/*.lua).
local function FakeBuiltin()
    UseData({
        items = {
            [1001] = "d1853:12.5,v500",
            [1003] = "d10486,d10408~e",
            [1005] = "q7000",
            [1006] = "w9",
            [1007] = "v500,o70~e",
            [1011] = "q6000~q",
            [1012] = "r2000",
            [2000] = "d1853~q,v500",
        },
        npcs = {
            [1853] = { "Darkmaster Gandling", 2057, 1 },
            [10486] = { "Risen Warrior", 2057, 0 },
            [10408] = { "Rockwing Gargoyle", 2017, 0 },
            [500] = { "Quartermaster Zigris", 2017, 0 },
            [9000] = { "Thrall", 0, 0 },
            [9001] = { "Rexxar", 0, 0 },
        },
        quests = {
            [6000] = { "Final Step", 9000, 0, 0, 5999, 9001 },
            [5999] = { "First Step", 0, 0, 0, 0, 9001 },
            [7000] = { "Alliance Only", 0, 77, 0, 0, 0 },
        },
        objects = { [70] = "Old Chest" },
        recipes = { [2000] = { 4, "Plans: Short Sword" } },
        zones = { [2057] = "Scholomance" },
        l10n = { npcs = { [1853] = "Mestre Gandling" } },
    })
end

test("gear: origem pela base embutida, sem addons de dados", function()
    FakeDataAddons() -- C_Map, raça e os addons falsos...
    set("ForeverDungeonJournal_NS", nil) -- ...mas sem os addons
    set("QuestieLoader", nil)
    set("GetItemSubClassInfo", function(class, sub) if class == 9 and sub == 4 then return "Blacksmithing" end end)
    set("C_QuestLog", { IsQuestFlaggedCompleted = function() return false end })
    ns.GearSourceJournal:Reset()
    FakeBuiltin()
    local gandling = string.format(L["%s — %s"], "Scholomance", "Mestre Gandling (12.5%)")
    local zigris = string.format(L["Vendor: %s"], "Quartermaster Zigris") .. " (Stratholme)"
    eq(Joined(1001), gandling .. " | " .. zigris, "boss na dungeon com chance e nome traduzido, vendedor com zona")
    eq(Joined(1003), string.format(L["Drop: %s"], "Risen Warrior") .. " (Scholomance) | "
        .. string.format(L["Drop: %s"], "Rockwing Gargoyle") .. " (Stratholme)", "drop comum agrupado por zona")
    eq(Joined(1005), "", "quest de outra faccao oculta")
    eq(Joined(1006), string.format(L["World drop (%d creatures)"], 9), "drop do mundo")
    eq(Joined(1007), zigris .. " | " .. string.format(L["Container: %s"], "Old Chest"), "vendedor e objeto")
    eq(Joined(1011), string.format(L["Quest: %s"], "Final Step") .. " (Thrall) |    "
        .. string.format(L["Chain: %d of %d done — next: %s"], 0, 2, "First Step") .. " (Rexxar)", "quest e chain pela base")
    eq(Joined(1012), string.format(L["Crafted (%s): %s"], "Blacksmithing", "Plans: Short Sword") .. " — "
        .. gandling:gsub(" %(12%.5%%%)", "") .. "; " .. zigris, "crafting com a origem da receita")
    -- Cartao de boss sem retrato do diario, sem nivel e sem clique
    local detail = Sources:Detail(1001)
    eq(#detail.dungeons, 1, "uma dungeon")
    eq(detail.dungeons[1].place, "Scholomance", "dungeon da base")
    local row = detail.dungeons[1].rows[1]
    check(row and row.builtin and row.name == "Mestre Gandling (12.5%)", "linha do boss da base")
    local parent = CreateFrame("Frame", nil, UIParent)
    ns.GearSourceView:Render(parent, 220, "Helm of Testing", detail)
    local card = ns.GearSourceView:Rows()[1]
    eq(card.portrait:GetTexture(), "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01", "icone generico")
    eq(card.level:GetText(), "", "sem nivel")
    H.script(card, "OnClick") -- nao abre nada nem da erro
    H.script(card, "OnEnter")
    check(not table.concat(S(GameTooltip).lines, "\n"):find(L["Click to open it in the Dungeon Journal."], 1, true),
        "sem a dica de abrir o diario")
    -- Opcao desligada
    ns.Config:Set("gear.sourceBuiltin", false)
    eq(Joined(1001), "", "base desligada")
    eq(#Sources:Lines(1011), 0, "sem quest nem chain pela base")
    ns.Config:Set("gear.sourceBuiltin", true)
    UseData(EmptyData)
end)

test("gear: base embutida com os addons: diario e Questie primeiro, sem repetir", function()
    FakeDataAddons()
    FakeBuiltin()
    local text = Joined(1001)
    local _, count = text:gsub("Gandling", "")
    eq(count, 1, "Gandling uma vez so (o diario cobre o boss da base)")
    has(text, string.format(L["%s — %s"], "Scholomance", "Darkmaster Gandling"), "o do diario")
    has(text, string.format(L["Vendor: %s"], "Quartermaster Zigris"), "o vendedor que so a base tem")
    eq(#Sources:Detail(1001).dungeons[1].rows, 1, "um cartao (o do diario)")
    -- Questie instalado: a base pula o que e so do Questie (~q) e mantem o resto
    eq(Joined(1011), "", "quest so do Questie fica com o Questie")
    eq(Joined(1007), string.format(L["Vendor: %s"], "Quartermaster Zigris") .. " (Stratholme) | "
        .. string.format(L["Container: %s"], "Old Chest"), "vendedor uma vez so (Questie e base) e o objeto que so o EG tem")
    eq(#Sources:Detail(1007).topics[1].cards, 1, "um cartao de vendedor")
    UseData(EmptyData)
    ns.GearSourceJournal:Reset()
end)

test("gear: base embutida real (Data/) carrega e responde", function()
    FakeDataAddons()
    set("ForeverDungeonJournal_NS", nil)
    set("QuestieLoader", nil)
    set("C_Map", nil)
    ns.GearSourceJournal:Reset()
    UseData(RealData)
    check(type(RealData) == "table" and type(RealData.version) == "string", "cabecalho da base")
    has(Joined(5191), string.format(L["%s — %s"], "The Deadmines", "Edwin VanCleef"), "Cruel Barb: boss das Minas Mortas")
    has(Joined(12640), "Plans: Lionheart Helm", "Lionheart Helm: feito pela receita")
    check(#ns.GearSourceView:Rows() >= 0 and Sources:Detail(5191).dungeons[1] ~= nil, "cartao do boss real")
    UseData(EmptyData)
end)

-- ----- Planejador: atributos e exportar/importar -----
local function FakeStats()
    local stats = {
        [1001] = { ITEM_MOD_STRENGTH_SHORT = 10 },
        [1003] = { ITEM_MOD_STRENGTH_SHORT = 5, ITEM_MOD_STAMINA_SHORT = 8 },
        [1009] = { ITEM_MOD_STRENGTH_SHORT = 12, ITEM_MOD_STAMINA_SHORT = 3, RESISTANCE0_NAME = 100 },
        [1007] = { ITEM_MOD_INTELLECT_SHORT = 4 },
        [1010] = { ITEM_MOD_STRENGTH_SHORT = 20, ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 50.5 },
        -- Lionheart Helm no Forever: +2% de crítico e +2% de acerto (o jogo dá o índice)
        [12640] = { ITEM_MOD_STRENGTH_SHORT = 18, ITEM_MOD_CRIT_RATING_SHORT = 28, ITEM_MOD_HIT_RATING_SHORT = 20 },
    }
    local item = C_Item
    set("C_Item", setmetatable({ GetItemStats = function(link)
        local id = tonumber(tostring(link):match("item:(%d+)"))
        return stats[id] or {}
    end }, { __index = item }))
    set("ITEM_MOD_STRENGTH_SHORT", "Strength")
    set("ITEM_MOD_STAMINA_SHORT", "Stamina")
    set("ITEM_MOD_INTELLECT_SHORT", "Intellect")
    set("RESISTANCE0_NAME", "Armor")
end

test("gear: soma dos atributos do plano e diferenca para o equipado", function()
    ns.db.gearPlans = nil
    FakeStats()
    -- Equipado (mock): 1001 cabeca, 1003 peito, 1007 anel, 1006 berloque
    GearPlan:Place({ id = 1001, equipLoc = "INVTYPE_HEAD" })
    GearPlan:Place({ id = 1009, equipLoc = "INVTYPE_CHEST" })
    GearPlan:Place({ id = 1010, equipLoc = "INVTYPE_2HWEAPON" })
    local rows, dps = ns.GearStats:Rows()
    eq(rows[1].label, "Strength", "forca primeiro, nome do jogo")
    eq(rows[1].plan, 42, "forca do plano")
    eq(rows[1].delta, 27, "forca a mais que o equipado")
    eq(rows[2].label, "Stamina", "vigor")
    eq(rows[2].delta, -5, "vigor a menos")
    eq(rows[3].label, "Intellect", "intelecto so no equipado")
    eq(rows[3].plan, 0, "intelecto fora do plano")
    eq(rows[4].label, "Armor", "armadura")
    eq(dps.plan, 50.5, "dps da arma a parte")
    for _, row in ipairs(rows) do check(row.key ~= "ITEM_MOD_DAMAGE_PER_SECOND_SHORT", "dps fora da soma") end
    -- Painel
    GearWindow:Show()
    GearWindow:ToggleStats()
    check(ns.GearStatsPanel:IsShown(), "painel aberto")
    local lines = ns.GearStatsPanel:Lines()
    eq(lines[1].label, "Strength", "linha da forca")
    eq(lines[1].value, "42 |cff40d040(+27)|r", "valor e diferenca em verde")
    eq(lines[2].value, "3 |cffff5050(-5)|r", "perda em vermelho")
    eq(lines[#lines].label, L["Weapon DPS"], "dps no fim")
    eq(lines[#lines].value, "50.5 |cff40d040(+50.5)|r", "dps com uma casa")
    -- Linhas e rodape dentro da rolagem; o rodape fica depois da ultima linha (nao por cima)
    local parts = ns.GearStatsPanel:Parts()
    eq(S(parts.scroll).kind, "ScrollFrame", "painel com rolagem")
    local lastRow = parts.rows[#lines]
    eq(S(lastRow.label).parent, parts.content, "linha dentro da rolagem")
    eq(S(parts.footer).parent, parts.content, "rodape dentro da rolagem")
    local _, _, _, _, rowY = lastRow.label:GetPoint(1)
    local _, _, _, _, footerY = parts.footer:GetPoint(1)
    check(footerY < rowY - 14, "rodape abaixo da ultima linha")
    check(parts.content:GetHeight() > -footerY, "altura da rolagem inclui o rodape")
    -- Muitos atributos: todos entram (a rolagem cuida da altura)
    local many = {}
    for i = 1, 25 do many[i] = { label = "Stat " .. i, plan = i, delta = 0 } end
    local rowsFn = ns.GearStats.Rows
    ns.GearStats.Rows = function() return many, { plan = 0, equipped = 0, delta = 0 } end
    ns.GearStatsPanel:Refresh()
    eq(#ns.GearStatsPanel:Lines(), 25, "sem corte de linhas")
    -- Critico e acerto: o jogo da o indice (14 = 1% de critico, 10 = 1% de acerto); o painel mostra a porcentagem
    check(ns.GearStats.IsPercent("ITEM_MOD_CRIT_RATING_SHORT") and ns.GearStats.IsPercent("ITEM_MOD_SPELL_HIT_RATING_SHORT")
        and not ns.GearStats.IsPercent("ITEM_MOD_DEFENSE_SKILL_RATING_SHORT"), "critico e acerto em porcentagem; defesa nao")
    ns.GearStats.Rows = function()
        return { { label = "Crit", plan = 2, delta = 1, percent = true },
                 { label = "Hit", plan = 1.5, delta = -0.5, percent = true },
                 { label = "Dodge", plan = 0, delta = -1, percent = true } }, { plan = 0, equipped = 0, delta = 0 }
    end
    ns.GearStatsPanel:Refresh()
    lines = ns.GearStatsPanel:Lines()
    eq(lines[1].value, "2% |cff40d040(+1%)|r", "critico somado em porcentagem")
    eq(lines[2].value, "1.5% |cffff5050(-0.5%)|r", "meio por cento com uma casa")
    eq(lines[3].value, "0% |cffff5050(-1%)|r", "zero por cento")
    ns.GearStats.Rows = rowsFn
    -- Indice -> porcentagem, com o encantamento (base embutida em porcentagem: 1 = 1%) somado
    eq(ns.GearStats.Display("ITEM_MOD_CRIT_RATING_SHORT", 112), 8, "112 de indice = 8% de critico")
    eq(ns.GearStats.Display("ITEM_MOD_HIT_RATING_SHORT", 60), 6, "60 de indice = 6% de acerto")
    eq(ns.GearStats.Display("ITEM_MOD_STRENGTH_SHORT", 18), 18, "forca nao muda")
    UseData({ items = {}, quests = {}, objects = {}, recipes = {}, zones = {}, l10n = {}, npcs = {},
        enchants = { [2717] = { "Attack Power +26 and +1% Critical Strike",
                                "ITEM_MOD_ATTACK_POWER_SHORT=26,ITEM_MOD_CRIT_RATING_SHORT=1" } },
        enchantOptions = {}, enchantItems = {} })
    ns.GearEnchants:Reset()
    GearPlan:Place({ id = 12640, equipLoc = "INVTYPE_HEAD" })
    GearPlan:Active().items[1].enchant = 2717
    local byKey = {}
    for _, row in ipairs(ns.GearStats:Rows()) do byKey[row.key] = row end
    eq(byKey.ITEM_MOD_CRIT_RATING_SHORT.plan, 3, "2% do elmo + 1% do encantamento")
    eq(byKey.ITEM_MOD_HIT_RATING_SHORT.plan, 2, "2% de acerto do elmo")
    check(byKey.ITEM_MOD_CRIT_RATING_SHORT.percent and not byKey.ITEM_MOD_STRENGTH_SHORT.percent, "so critico/acerto em %")
    UseData(EmptyData)
    ns.GearEnchants:Reset()
    ns.GearStats.Rows = rowsFn
    ns.GearStatsPanel:Refresh()
    -- Plano vazio
    GearPlan:Clear(1); GearPlan:Clear(5); GearPlan:Clear(16)
    ns.GearStatsPanel:Refresh()
    eq(ns.GearStatsPanel:Lines()[1].value, "0 |cffff5050(-15)|r", "plano vazio mostra a perda")
    GearWindow:ToggleStats()
    check(not ns.GearStatsPanel:IsShown(), "painel fechado")
    GearWindow:Hide()
end)

test("gear: exportar e importar planos (codigo e lista de itens)", function()
    ns.db.gearPlans = nil
    local Code = ns.GearPlanCode
    GearPlan:Place({ id = 1001, equipLoc = "INVTYPE_HEAD" })
    GearPlan:Place({ id = 1009, equipLoc = "INVTYPE_CHEST" })
    GearPlan:Place({ id = 1010, equipLoc = "INVTYPE_2HWEAPON" })
    local code = Code:Export()
    eq(code, "GP1:" .. L["BiS"] .. ":1=1001;5=1009;16=1010", "codigo do plano")
    -- Ida e volta: cria um plano novo com nome livre
    local added, skipped, name = Code:Import(code)
    eq(added, 3, "itens importados")
    eq(skipped, 0, "nada pulado")
    eq(name, L["BiS"] .. " (2)", "nome sem repetir")
    eq(#GearPlan:Plans(), 2, "plano novo")
    eq(GearPlan:Active().name, name, "plano novo selecionado")
    eq(GearPlan:Get(16).id, 1010, "arma no espaco certo")
    -- Nome com caracteres do formato
    GearPlan:Rename(GearPlan:ActiveIndex(), "A:B;50%")
    code = Code:Export()
    has(code, "GP1:A%3AB%3B50%25:", "nome escapado")
    eq(Code:Parse(code).name, "A:B;50%", "nome de volta")
    -- Lista de IDs e links: cada item no espaco do seu tipo
    added, skipped, name = Code:Import("1004, 1005 " .. H.link(1007) .. " 999999 1002")
    eq(added, 3, "berloques e anel")
    eq(skipped, 2, "inexistente e pocao pulados")
    eq(name, L["Imported"], "nome padrao")
    eq(GearPlan:Get(13).id, 1004, "primeiro berloque")
    eq(GearPlan:Get(14).id, 1005, "segundo berloque")
    eq(GearPlan:Get(11).id, 1007, "anel pelo link")
    -- Texto invalido
    eq(Code:Import("hello there"), nil, "texto invalido")
    eq(#GearPlan:Plans(), 3, "nenhum plano criado pelo invalido")
    -- Pela janela: exportar abre a caixa de texto; importar mostra o resultado
    GearWindow:Show()
    GearWindow:ExportPlan()
    local edit = H.find(function(o) return S(o).kind == "EditBox" and S(o).parent == GearPlannerTextWindowScroll end)
    has(edit:GetText(), "GP1:", "codigo na caixa de texto")
    -- Importar pela janela: codigo e nome juntos (o nome segue a sugestao ate o jogador digitar)
    local Dialog = ns.GearImportDialog
    GearWindow:ImportPlan()
    local d = Dialog:Parts()
    check(Dialog:IsShown(), "janela aberta")
    check(not d.import:IsEnabled(), "importar desligado sem codigo")
    eq(d.hint:GetText(), "", "sem aviso com a caixa vazia")
    d.code:SetText("nada")
    check(not d.import:IsEnabled(), "codigo invalido: importar desligado")
    has(d.hint:GetText(), L["Paste a plan code, a Wowhead gear planner link or a list of item IDs or links."], "aviso do invalido")
    d.code:SetText("1003")
    check(d.import:IsEnabled(), "codigo valido: importar ligado")
    eq(d.hint:GetText(), "", "sem aviso")
    eq(d.name:GetText(), L["Imported"] .. " (2)", "nome sugerido, livre")
    H.script(d.code, "OnEnterPressed") -- Enter importa
    check(not Dialog:IsShown(), "fecha ao importar")
    has(GearWindow:Parts().status:GetText(), string.format(L["Plan \"%s\" created: %d item(s) added, %d skipped."],
        L["Imported"] .. " (2)", 1, 0), "mensagem da importacao")
    -- Nome digitado nao e sobrescrito pela sugestao
    GearWindow:ImportPlan()
    d.name:SetText("  My Import  ")
    d.code:SetText("1003")
    eq(d.name:GetText(), "  My Import  ", "nome digitado mantido")
    H.script(d.import, "OnClick")
    eq(GearPlan:Active().name, "My Import", "nome escolhido")
    eq(select(3, Code:Import("1003", "My Import")), "My Import (2)", "nome escolhido repetido ganha (2)")
    eq(select(3, Code:Import("1003", "   ")), L["Imported"] .. " (3)", "nome vazio usa o sugerido")
    -- Nome apagado volta a seguir a sugestao; Esc fecha sem importar; reabrir comeca vazio
    local plans = #GearPlan:Plans()
    GearWindow:ImportPlan()
    d.name:SetText("temp")
    d.name:SetText("")
    d.code:SetText("1003")
    eq(d.name:GetText(), L["Imported"] .. " (4)", "apagado: volta a sugestao")
    H.script(d.name, "OnEscapePressed")
    check(not Dialog:IsShown(), "Esc fecha")
    eq(#GearPlan:Plans(), plans, "nenhum plano criado")
    GearWindow:ImportPlan()
    check(d.code:GetText() == "" and d.name:GetText() == "", "reabre vazia")
    Dialog:Hide()
    eq(GearWindow:ImportText("nada"), nil, "invalido pela janela")
    has(GearWindow:Parts().status:GetText(), L["Paste a plan code, a Wowhead gear planner link or a list of item IDs or links."], "aviso do invalido")
    GearWindow:Hide()
end)

-- ----- Diagnósticos -----
test("debug: /bis debug gear le dungeons, saque, origem dos itens, quests e o boneco", function()
    -- Localizador de Grupos: 1 dungeon e 1 raid
    set("GetLFGDungeonInfo", function(id)
        if id == 18 then return "Deadmines", 1, 0, 15, 25, 20, 15, 25, 0, 0, "", 1, 5 end
        if id == 48 then return "Molten Core", 2, 0, 60, 60, 60, 60, 60, 0, 0, "", 9, 40 end
    end)
    set("GetLFGDungeonNumEncounters", function() return 6 end)
    set("GetInstanceInfo", function() return "Deadmines", "party", 1, "Normal", 5, 0, false, 36 end)
    -- Coleção de aparências e tooltip: origem do item
    local transmog = C_TransmogCollection
    set("C_TransmogCollection", {
        GetAppearanceSources = transmog.GetAppearanceSources,
        GetItemInfo = function() return 7, 70 end,
        GetSourceInfo = function() return { sourceType = 1, itemID = 1001 } end,
        GetAppearanceSourceDrops = function() return { { instance = "Deadmines", encounter = "Rhahk'Zor" } } end,
    })
    set("TRANSMOG_SOURCE_1", "Boss Drop")
    set("C_TooltipInfo", { GetHyperlink = function()
        return { lines = { { leftText = "Helm" }, { leftText = "Binds when picked up" }, { leftText = "Head", rightText = "Plate" } } }
    end })
    set("C_LootTest", { GetLootThing = function() end })
    -- Quests: concluídas, registro com questline e janela do NPC
    local questLog = rawget(_G, "C_QuestLog")
    set("C_QuestLog", {
        GetAllCompletedQuestIDs = function() return { 1, 2, 3 } end,
        GetNumQuestLogEntries = function() return 1 end,
        GetInfo = function() return { questID = 55, title = "Red Silk Bandanas", level = 17 } end,
    })
    set("C_QuestLine", {
        GetQuestLineInfo = function() return { questLineID = 9, questLineName = "Defias" } end,
        GetQuestLineQuests = function() return { 54, 55, 56 } end,
    })
    set("GetQuestID", function() return 55 end)
    set("GetTitleText", function() return "Red Silk Bandanas" end)
    set("GetNumQuestChoices", function() return 1 end)
    set("GetNumQuestRewards", function() return 0 end)
    set("GetQuestItemLink", function() return H.link(1002) end)
    H.fire("QUEST_DETAIL")
    -- Recompensas lidas do registro pelo questID
    set("GetNumQuestLogRewards", function() return 1 end)
    set("GetNumQuestLogChoices", function() return 0 end)
    set("GetQuestLogRewardInfo", function(i, id) if id == 55 then return "Bandana", 1, 1, 2, true, 1006, 20 end end)
    set("GetQuestLogItemLink", function(kind, i, id) if id == 55 then return H.link(1006) end end)
    -- Questie: drops do item e chain da quest
    local questieDB = {
        itemKeys = { name = 1, npcDrops = 2, vendors = 3 },
        questKeys = { name = 1, preQuestSingle = 2, nextQuestInChain = 3 },
        npcKeys = { name = 1, zoneID = 2 },
        QueryItemSingle = function(id, key)
            if id ~= 1004 then return nil end
            return ({ name = "Shiny Helm", npcDrops = { 644 } })[key]
        end,
        QueryQuestSingle = function(id, key)
            if id ~= 55 then return nil end
            return ({ name = "Red Silk Bandanas", preQuestSingle = { 54 }, nextQuestInChain = 56 })[key]
        end,
        QueryNPCSingle = function(id, key) return ({ name = "Rhahk'Zor", zoneID = 1581 })[key] end,
    }
    set("QuestieLoader", { ImportModule = function(self, name) if name == "QuestieDB" then return questieDB end end })
    -- ForeverDungeonJournal: addon externo com loot por boss
    set("ForeverDungeonJournal_Toggle", function() end)
    set("ForeverDungeonJournal_NS", {
        ChainStepLabel = function() end,
        DB = { Scholomance = { level = "58-60", bosses = { { name = "Gandling", npcID = 644, loot = { { 1004, "Trinket A", "Trinket", "Misc", 3 } } } } } },
        QUEST_PREREQ_DETAILS = { [97413] = { name = "Step" } },
        QUEST_PREREQ_CHAINS = { [55] = { 54, 55, 56 } },
        BAKED_PORTRAITS = { [644] = "Interface\\Portraits\\Gandling" },
        BakedPortraitPath = function(id) if id == 644 then return "Interface\\Portraits\\Gandling" end end,
    })
    local addons = C_AddOns
    set("C_AddOns", setmetatable({
        GetNumAddOns = function() return 2 end,
        GetAddOnInfo = function(i)
            if i == 1 then return "ForeverDungeonJournal", "Forever Dungeon Journal" end
            if i == 2 then return "Details", "Details!" end
        end,
    }, { __index = addons }))
    -- Saque de um boss e o encontro
    local oldGUID = rawget(_G, "UnitGUID")
    set("UnitGUID", function(unit) if unit == "target" then return "Creature-0-1-2-3-644-0000AB" end return oldGUID and oldGUID(unit) end)
    set("GetNumLootItems", function() return 1 end)
    set("GetLootSlotLink", function() return H.link(1004) end)
    set("GetLootSourceInfo", function() return "Creature-0-1-2-3-644-0000AB", 1 end)
    H.fire("LOOT_OPENED")
    H.fire("ENCOUNTER_END", 2741, "Rhahk'Zor", 1, 5, 1)

    -- Link no formato do Forever: cor "|cnIQ3:" (o 3 não pode virar item)
    ns.DebugGear:SetProbes("q55 1004 |cnIQ3:|Hitem:1005::::::::60:::::|h[Leather Vest]|h|r")
    local text = table.concat(ns.DebugGear:Report(), "\n")
    has(text, "Encounter Journal (EJ_GetNumTiers): absent", "sem Diario")
    has(text, "#18 Deadmines | type 1/0 | levels 15-25 | expansion 0 | difficulty 1 | players 5 | bosses 6", "dungeon do LFG")
    has(text, "#48 Molten Core | type 2/0", "raid do LFG")
    has(text, "total entries: 2", "total de entradas")
    has(text, "C_LootTest.GetLootThing", "busca de APIs por nome")
    has(text, "transmog: appearance 7 | source 70", "aparencia do item")
    has(text, "sourceType=1", "tipo de origem")
    has(text, "encounter=Rhahk'Zor", "local do drop")
    has(text, "TRANSMOG_SOURCE_n: 1=Boss Drop", "nomes dos tipos")
    has(text, "tooltip: Binds when picked up // Head | Plate", "linhas da tooltip")
    has(text, "probe 1004", "item por ID")
    has(text, "probe item:1005", "item por link")
    has(text, "completed quests: 3", "quests concluidas")
    has(text, "quest #55 Red Silk Bandanas (level 17)", "quest do registro")
    has(text, "quests in line: 54, 55, 56", "questline")
    has(text, "QUEST_DETAIL quest #55 Red Silk Bandanas", "janela do NPC")
    has(text, "choice 1: " .. H.link(1002), "recompensa da janela")
    has(text, "in Deadmines | party | difficulty 1 Normal | instance #36", "instancia do saque")
    has(text, "(npc 644,", "criatura do saque")
    has(text, "slot 1: " .. H.link(1004) .. " | source npc 644", "item do saque")
    has(text, "ENCOUNTER_END (2741, Rhahk'Zor, 1, 5, 1) in Deadmines", "encontro com boss")
    check(not text:find("probe 3:", 1, true), "cor do link do Forever nao vira item")
    check(not text:find("probe 55", 1, true), "q55 e quest, nao item")
    has(text, "NS.QUEST_PREREQ_CHAINS: 1 entries", "tabela de chains do diario")
    has(text, "FDJ QUEST_PREREQ_CHAINS[55] = {54, 55, 56}", "chain da quest no diario")
    has(text, "Questie chain: 1. nil #54 > 2. Red Silk Bandanas #55 < > 3. nil #56", "chain pelo Questie")
    has(text, "reward 1: Bandana | 1 | 1 | 2 | true | 1006 | 20 | link " .. H.link(1006), "recompensa pelo questID")
    has(text, "itemKeys: name, npcDrops, vendors", "campos de item do Questie")
    has(text, "item 1004: name=Shiny Helm; npcDrops={644}", "drop pelo Questie")
    has(text, "npc 644: name Rhahk'Zor | zone 1581", "NPC do drop")
    has(text, "quest 55: name=Red Silk Bandanas; preQuestSingle={54}; nextQuestInChain=56", "chain pelo Questie")
    has(text, "addon #1 ForeverDungeonJournal (Forever Dungeon Journal)", "addon do diario encontrado")
    check(not text:find("addon #2 Details", 1, true), "so addons de dungeon journal")
    has(text, "global functions: ForeverDungeonJournal_Toggle", "funcoes do diario")
    has(text, "NS functions (2): BakedPortraitPath, ChainStepLabel", "funcoes do namespace")
    has(text, "DB dungeons (1): Scholomance", "dungeons do diario")
    has(text, "[bosses] 1 entries; [1] = name=Gandling, npcID=644 | tables: loot(1)", "estrutura do boss")
    has(text, "QUEST_PREREQ_DETAILS: 1 entries", "pre-requisitos de quest")
    has(text, "NS[DB][Scholomance][bosses][1][loot][1][1] in {1004, Trinket A, Trinket, Misc, 3}", "item achado no diario")
    has(text, "up 3: name=Gandling, npcID=644 | tables: loot(1)", "boss do item")
    has(text, "== ForeverDungeonJournal portraits and navigation ==", "secao de retratos")
    has(text, "NS.BAKED_PORTRAITS: 1 entries", "tabela de retratos")
    has(text, "sample: page Scholomance | boss Gandling | item 1004", "boss da amostra")
    has(text, "BakedPortraitPath(644) -> Interface\\Portraits\\Gandling", "retrato pelo npcID")
    has(text, "  slot 1 (head): ", "item equipado")
    has(text, "DressUpModel methods: SetUnit, Undress, TryOn, Dress, SetItemTransmogInfo MISSING", "metodos do boneco")
    check(not text:find("section error", 1, true), "secoes sem erro")

    for _, name in ipairs({ "GetLFGDungeonInfo", "GetLFGDungeonNumEncounters", "GetInstanceInfo",
        "TRANSMOG_SOURCE_1", "C_TooltipInfo", "C_LootTest", "C_QuestLine", "GetQuestID", "GetTitleText",
        "GetNumQuestChoices", "GetNumQuestRewards", "GetQuestItemLink", "GetNumLootItems", "GetLootSlotLink",
        "GetLootSourceInfo" }) do
        set(name, nil)
    end
    set("UnitGUID", oldGUID)
    set("C_TransmogCollection", transmog)
    set("C_QuestLog", questLog)
    ns.DebugGear:SetProbes("")
end)

test("debug: /bis debug charframe descreve abas e paineis da janela de personagem", function()
    local tab = CreateFrame("Button", "CharacterFrameTab1", CharacterFrame)
    set("CharacterFrameTab1", tab)
    tab:SetPoint("TOPLEFT", CharacterFrame, "TOPRIGHT", 2, -40)
    local modeTab = CreateFrame("Frame", "CharacterFrameModeTab1", CharacterFrame)
    set("CharacterFrameModeTab1", modeTab)
    modeTab:SetScript("OnMouseUp", function() end)
    modeTab.Icon = modeTab:CreateTexture(nil, "ARTWORK")
    local text = table.concat(ns.DebugCharFrame:Report(), "\n")
    has(text, "CharacterFrame: Frame", "janela descrita")
    has(text, "Tab1: Button", "aba listada")
    has(text, "TOPLEFT>CharacterFrame.TOPRIGHT(2,-40)", "ancora da aba")
    has(text, "PaperDollFrame", "painel de personagem")
    has(text, "ToggleCharacter", "funcoes de troca")
    has(text, "ModeTab1 scripts: OnMouseDown=no, OnMouseUp=yes", "scripts da aba lateral")
    has(text, "ModeTab1 data: Icon=Texture", "campos da aba lateral")
    has(text, "== 3D model scenes ==", "secao do boneco 3D")
    has(text, "CharacterModelScene: Frame", "cena da janela de personagem")
    has(text, "template ModelSceneMixinTemplate:", "teste de template de cena")
    check(not text:find("section error", 1, true), "secoes sem erro")
end)

test("addon: nenhum frame ouve COMBAT_LOG_EVENT_UNFILTERED (acao protegida no Forever)", function()
    for _, frame in ipairs(H.eventFrames) do
        check(not S(frame).events.COMBAT_LOG_EVENT_UNFILTERED, "frame registrou o log de combate")
    end
end)

test("addon: nenhum frame ouve COMBAT_LOG_EVENT_UNFILTERED (acao protegida no Forever)", function()
    for _, frame in ipairs(H.eventFrames) do
        check(not S(frame).events.COMBAT_LOG_EVENT_UNFILTERED, "frame registrou o log de combate")
    end
end)

test("gear: chain na coluna da direita em cartoes, um por passo", function()
    FakeDataAddons()
    set("ForeverDungeonJournal_NS", nil)
    set("QuestieLoader", nil)
    ns.GearSourceJournal:Reset()
    FakeBuiltin()
    set("C_QuestLog", { IsQuestFlaggedCompleted = function(id) return id == 5999 end })
    local detail = Sources:Detail(1011)
    eq(#detail.chains, 1, "uma chain")
    eq(#detail.lines, 0, "a quest com chain sai do texto")
    local chain = detail.chains[1]
    eq(chain.title, string.format(L["Quest: %s"], "Final Step") .. " (Thrall)", "titulo = a quest")
    eq(chain.summary, string.format(L["Chain: %d of %d done"], 1, 2), "resumo")
    check(chain.steps[1].done and not chain.steps[1].next, "passo 1 feito")
    check(chain.steps[2].next and not chain.steps[2].done, "passo 2 e o proximo")
    local View = ns.GearSourceView
    local parent = CreateFrame("Frame", nil, UIParent)
    View:ResetExpanded()
    View:Render(parent, 211, "Short Sword", detail)
    eq(View:ChainHeads()[1].title:GetText(), chain.title, "titulo desenhado")
    -- Os passos antes da quest do item ficam numa caixa com o nome do 1o; ja feita, comeca fechada
    local groups = View:Groups()
    eq(#groups, 1, "uma caixa (chain simples)")
    eq(groups[1].name:GetText(), "First Step", "caixa com o nome do primeiro passo")
    eq(groups[1].count:GetText(), "1/1", "feitos da caixa")
    eq(#View:Steps(), 1, "fechada: so a quest do item")
    eq(View:Steps()[1].name:GetText(), "2. Final Step", "a quest do item fora da caixa")
    H.script(groups[1], "OnClick")
    View:Render(parent, 211, "Short Sword", detail)
    local cards = View:Steps()
    eq(#cards, 2, "aberta: um cartao por passo")
    eq(cards[1].name:GetText(), "1. First Step", "numero e nome")
    eq(cards[1].giver:GetText(), "Rexxar", "quem entrega embaixo")
    check(cards[1].check:IsShown(), "marca de feito")
    eq(select(2, cards[1].name:GetTextColor()), 0.82, "feito em verde")
    check(not cards[2].check:IsShown(), "proximo sem marca")
    eq(select(3, cards[2].name:GetTextColor()), 0, "proximo em dourado")
    local _, _, _, _, y1 = cards[1]:GetPoint(1)
    local _, _, _, _, y2 = cards[2]:GetPoint(1)
    check(y2 < y1, "segundo cartao abaixo do primeiro")
    -- Nome longo quebra em duas linhas: o cartao cresce
    local short = cards[1]:GetHeight()
    View:Render(parent, 211, "Short Sword", { dungeons = {}, lines = {}, chains = { { title = "Q", summary = "S",
        steps = { { index = 1, name = string.rep("Long Name ", 6), giver = "Rexxar", next = true } } } } })
    check(View:Steps()[1]:GetHeight() > short, "cartao mais alto com nome em duas linhas")
    -- Tudo feito
    set("C_QuestLog", { IsQuestFlaggedCompleted = function() return true end })
    eq(Sources:Detail(1011).chains[1].summary, string.format(L["Chain complete (%d steps)"], 2), "chain completa")
    -- Sem a opcao de chains: a quest vai para o topico Quest
    ns.Config:Set("gear.showChains", false)
    detail = Sources:Detail(1011)
    eq(#detail.chains, 0, "sem chain")
    eq(detail.topics[1].title, L["Quest"], "topico Quest")
    eq(detail.topics[1].cards[1].name, "Final Step", "cartao da quest")
    ns.Config:Set("gear.showChains", true)
    UseData(EmptyData)
end)

--- Base com a arvore da quest 90647 do Forever: a quest do item pede TODAS de 3 ramos, que se juntam
--- em passos anteriores (8002 e 8001); 8100 pede UMA de duas (Horda / Alianca).
local function PrereqData()
    UseData({
        items = { [1001] = "q8000", [1003] = "q8100" },
        npcs = { [9000] = { "Ketharas", 0, 0 } },
        quests = {
            [8000] = { "The Staff of the Mountain", 9000, 0, 0, { 8010, 8020, 8030 }, 9000 },
            [8001] = { "The Pact", 9000, 0, 0, 0, 9000 },
            [8002] = { "Heading Up the Mountain", 9000, 0, 0, 8001, 9000 },
            [8009] = { "The Balance of Life and Death", 9000, 0, 0, 8002, 9000 },
            [8010] = { "Stolen Life", 9000, 0, 0, 8009, 9000 },
            [8019] = { "A Clever Creature", 9000, 0, 0, 8002, 9000 },
            [8020] = { "Ashes of the Legion Ascent", 9000, 0, 0, 8019, 9000 },
            [8029] = { "Taking to New Heights", 9000, 0, 0, 8001, 9000 },
            [8030] = { "A Bit of the Sky", 9000, 0, 0, 8029, 9000 },
            [8100] = { "Choice", 9000, 0, 0, { 8101, 8102, any = true }, 9000 },
            [8101] = { "Alliance Way", 9000, 77, 0, 0, 9000 },  -- mascara da Alianca
            [8102] = { "Horde Way", 9000, 178, 0, 0, 9000 },    -- mascara da Horda (Orc = bit 2)
            -- Grupo com membro alternativo (exclusiveTo): 8201 ou 8202, e 8203
            [8200] = { "Orb", 9000, 0, 0, { { 8201, 8202 }, 8203 }, 9000 },
            [8201] = { "Shard of a Felhound", 9000, 0, 0, 0, 9000 },
            [8202] = { "Shard of an Infernal", 9000, 0, 0, 0, 9000 },
            [8203] = { "Bloodstone", 9000, 0, 0, 0, 9000 },
        },
    })
end

test("gear: chain com varios pre-requisitos (todas) vira caixas por ramo", function()
    FakeDataAddons()
    set("ForeverDungeonJournal_NS", nil)
    set("QuestieLoader", nil)
    ns.GearSourceJournal:Reset()
    PrereqData()
    local done = { [8001] = true, [8002] = true, [8009] = true, [8010] = true }
    set("C_QuestLog", { IsQuestFlaggedCompleted = function(id) return done[id] == true end })
    ns.GearQuestChain:Reset()
    Sources:Reset()
    local status = ns.GearQuestChain:Status(8000, "The Staff of the Mountain")
    local ids = {}
    for _, step in ipairs(status.steps) do ids[#ids + 1] = step.id end
    eq(table.concat(ids, ","), "8001,8002,8009,8010,8019,8020,8029,8030,8000",
        "cada ramo inteiro antes da quest do item, passos compartilhados uma vez")
    eq(status.total, 9, "todos os passos")
    eq(status.steps[status.nextIndex].id, 8019, "proximo = o primeiro que falta (ja pode ser pego)")
    check(not status.steps[5].follows and not status.steps[7].follows and status.steps[2].follows, "onde comeca cada ramo")
    -- Painel: 3 caixas com o nome do 1o passo; a do proximo passo aberta; a quest do item fora
    local detail = Sources:Detail(1001)
    local chain = detail.chains[1]
    eq(#chain.groups, 3, "tres caixas")
    eq(chain.groups[1].title, "The Pact", "caixa 1")
    eq(chain.groups[2].title, "A Clever Creature", "caixa 2")
    eq(chain.groups[3].title, "Taking to New Heights", "caixa 3")
    eq(chain.final.name, "The Staff of the Mountain", "a quest do item fora das caixas")
    local View = ns.GearSourceView
    View:ResetExpanded()
    local parent = CreateFrame("Frame", nil, UIParent)
    local closedHeight = View:Render(parent, 211, "Staff", detail)
    local groups = View:Groups()
    eq(groups[1].count:GetText(), "4/4", "ramo feito")
    eq(groups[2].count:GetText(), "0/2", "ramo do proximo passo")
    local names = {}
    for _, card in ipairs(View:Steps()) do names[#names + 1] = card.name:GetText() end
    eq(table.concat(names, "|"), "5. A Clever Creature|6. Ashes of the Legion Ascent|9. The Staff of the Mountain",
        "so a caixa do proximo passo aberta; numeracao continua")
    -- Clique no passo da chain e na quest do item: link da quest no Wowhead
    H.popup = nil
    H.script(View:Steps()[1], "OnMouseUp", "LeftButton")
    eq(H.popup and H.popup.editBox:GetText(), "https://www.wowhead.com/forever/quest=8019", "link do passo")
    H.popup = nil
    H.script(View:Steps()[3], "OnMouseUp", "LeftButton")
    eq(H.popup and H.popup.editBox:GetText(), "https://www.wowhead.com/forever/quest=8000", "link da quest do item")
    H.popup = nil
    H.script(View:Steps()[1], "OnMouseUp", "RightButton")
    check(H.popup == nil, "botao direito nao abre")
    -- Abrir a primeira caixa: os 4 passos aparecem e o painel cresce
    H.script(groups[1], "OnClick")
    local openHeight = View:Render(parent, 211, "Staff", detail)
    eq(#View:Steps(), 7, "caixa 1 aberta")
    check(openHeight > closedHeight, "painel mais alto")
    -- Fechar a do proximo passo: a escolha do jogador vale
    H.script(View:Groups()[2], "OnClick")
    View:Render(parent, 211, "Staff", detail)
    eq(#View:Steps(), 5, "caixa 2 fechada pelo jogador")
    View:ResetExpanded()
    UseData(EmptyData)
end)

test("gear: pre-requisito com opcoes (uma delas): a feita, senao a da raca", function()
    FakeDataAddons() -- jogador Orc (Horda)
    set("ForeverDungeonJournal_NS", nil)
    set("QuestieLoader", nil)
    PrereqData()
    set("C_QuestLog", { IsQuestFlaggedCompleted = function() return false end })
    ns.GearQuestChain:Reset()
    local steps = ns.GearQuestChain:Steps(8100, "Choice")
    eq(steps[1].id, 8102, "nenhuma feita: a da raca do jogador")
    eq(#steps, 2, "so uma das opcoes")
    set("C_QuestLog", { IsQuestFlaggedCompleted = function(id) return id == 8101 end })
    ns.GearQuestChain:Reset()
    eq(ns.GearQuestChain:Steps(8100, "Choice")[1].id, 8101, "a ja feita vence")
    -- Membro do grupo com alternativas: a feita entra no lugar; nenhuma feita, a primeira
    set("C_QuestLog", { IsQuestFlaggedCompleted = function(id) return id == 8202 end })
    ns.GearQuestChain:Reset()
    local ids = {}
    for _, step in ipairs(ns.GearQuestChain:Steps(8200, "Orb")) do ids[#ids + 1] = step.id end
    eq(table.concat(ids, ","), "8202,8203,8200", "alternativa feita no grupo")
    set("C_QuestLog", { IsQuestFlaggedCompleted = function() return false end })
    ns.GearQuestChain:Reset()
    eq(ns.GearQuestChain:Steps(8200, "Orb")[1].id, 8201, "nenhuma feita: a primeira")
    UseData(EmptyData)
end)

test("gear: chain pelo Questie com preQuestGroup (todas)", function()
    FakeDataAddons()
    set("ForeverDungeonJournal_NS", nil)
    local db = rawget(_G, "QuestieLoader"):ImportModule("QuestieDB")
    local quests = db.QueryQuestSingle
    db.QueryQuestSingle = function(id, key)
        local extra = {
            [7300] = { name = "Goal", preQuestGroup = { 7301, 7302 } },
            [7301] = { name = "Left", preQuestSingle = { 7303 } },
            [7302] = { name = "Right" },
            [7303] = { name = "Start" },
        }
        if extra[id] then return extra[id][key] end
        return quests(id, key)
    end
    set("C_QuestLog", { IsQuestFlaggedCompleted = function() return false end })
    ns.GearQuestChain:Reset()
    local steps = ns.GearQuestChain:Steps(7300, "Goal")
    local ids = {}
    for _, step in ipairs(steps) do ids[#ids + 1] = step.id end
    eq(table.concat(ids, ","), "7303,7301,7302,7300", "os dois ramos do grupo")
    check(steps[2].follows and not steps[3].follows, "ramo novo no Right")
    -- Como o Questie: -7311 = a 7311 obrigatoria; 7312 vale feita pela exclusiva 7313
    db.QueryQuestSingle = function(id, key)
        local extra = {
            [7310] = { name = "Orb", preQuestGroup = { -7311, 7312 } },
            [7311] = { name = "Must" },
            [7312] = { name = "Felhound", exclusiveTo = { 7313 } },
            [7313] = { name = "Infernal", exclusiveTo = { 7312 } },
        }
        if extra[id] then return extra[id][key] end
        return quests(id, key)
    end
    set("C_QuestLog", { IsQuestFlaggedCompleted = function(id) return id == 7313 end })
    ns.GearQuestChain:Reset()
    ids = {}
    for _, step in ipairs(ns.GearQuestChain:Steps(7310, "Orb")) do ids[#ids + 1] = step.id end
    eq(table.concat(ids, ","), "7311,7313,7310", "ID negativo e exclusiva feita")
    db.QueryQuestSingle = quests
    ns.GearQuestChain:Reset()
end)

test("gear: origem por topicos em cartoes (quest, vendedor, drop) e sem a outra faccao", function()
    FakeDataAddons()
    set("ForeverDungeonJournal_NS", nil)
    set("QuestieLoader", nil)
    set("C_Map", { GetAreaInfo = function(id)
        return ({ [2057] = "Scholomance", [2017] = "Stratholme", [1637] = "Orgrimmar", [1537] = "Ironforge" })[id]
    end })
    set("C_QuestLog", { IsQuestFlaggedCompleted = function(id) return id == 7001 end })
    ns.GearSourceJournal:Reset()
    FakeBuiltin()
    local D = ns.GearData
    D.items[1009] = "v501,v502,d10486:12,q7001"
    D.npcs[501] = { "Deliana", 1537, 0, "A" } -- Ironforge: so da Alianca
    D.npcs[502] = { "Mokvar", 1637, 0, "H" }
    D.quests[7001] = { "Simple Quest", 9000, 0, 0, 0, 0 }
    ns.GearSourceBuiltin:Reset()
    Sources:Reset()
    local detail = Sources:Detail(1009)
    local titles = {}
    for _, topic in ipairs(detail.topics) do titles[#titles + 1] = topic.title end
    eq(table.concat(titles, ","), table.concat({ L["Quest"], L["Vendor"], L["Drop"] }, ","), "topicos na ordem")
    local quest, vendor, drop = detail.topics[1].cards[1], detail.topics[2].cards, detail.topics[3].cards[1]
    check(quest.name == "Simple Quest" and quest.giver == "Thrall" and quest.done, "quest concluida com quem entrega")
    eq(#vendor, 1, "vendedor da Alianca fora")
    check(vendor[1].name == "Mokvar" and vendor[1].giver == "Orgrimmar", "vendedor da Horda com o lugar")
    check(drop.name == "Risen Warrior" and drop.giver == "Scholomance  ·  12%", "drop: lugar e chance embaixo")
    eq(#detail.lines, 0, "nada em texto")
    -- Desenho: titulo do topico + cartoes brancos; a quest concluida em verde com a marca
    local View = ns.GearSourceView
    local parent = CreateFrame("Frame", nil, UIParent)
    View:Render(parent, 211, "Leather Vest", detail, "Ask the guild")
    local heads, cards = View:ChainHeads(), View:Steps()
    eq(heads[2].title:GetText(), L["Vendor"], "titulo do topico")
    eq(#cards, 3, "um cartao por origem")
    check(cards[1].check:IsShown(), "quest concluida com a marca")
    eq(select(2, cards[1].name:GetTextColor()), 0.82, "concluida em verde")
    eq(cards[2].name:GetText(), "Mokvar", "cartao sem numero")
    eq(select(3, cards[2].name:GetTextColor()), 1, "nome em branco")
    -- Cartao de quest: clique abre o link do Wowhead; vendedor e drop sem clique
    check(cards[1]:IsMouseEnabled() and not cards[2]:IsMouseEnabled() and not cards[3]:IsMouseEnabled(),
        "so o cartao de quest recebe clique")
    H.script(cards[1], "OnEnter")
    has(table.concat(S(GameTooltip).lines, "\n"), L["Click to copy the Wowhead link."], "dica no cartao de quest")
    H.script(cards[1], "OnLeave")
    H.popup = nil
    H.script(cards[2], "OnMouseUp", "LeftButton")
    check(H.popup == nil, "vendedor nao abre link")
    H.script(cards[1], "OnMouseUp", "LeftButton")
    eq(H.popup and H.popup.editBox:GetText(), "https://www.wowhead.com/forever/quest=7001", "link da quest")
    H.popup = nil
    has(View:Text(), string.format(L["Note: %s"], "Ask the guild"), "nota continua em texto no final")
    -- Tooltip do espaco continua em texto de uma linha por origem
    has(Joined(1009), string.format(L["Drop: %s"], "Risen Warrior (12%)"), "tooltip com a chance no nome")
    check(not Joined(1009):find("Deliana", 1, true), "tooltip sem o vendedor da Alianca")
    -- Questie instalado: o vendedor amigo so da Alianca tambem some
    UseData(EmptyData)
    FakeDataAddons()
    local db = rawget(_G, "QuestieLoader"):ImportModule("QuestieDB")
    local npcQuery = db.QueryNPCSingle
    db.QueryNPCSingle = function(id, key)
        if id == 500 and key == "friendlyToFaction" then return "A" end
        return npcQuery(id, key)
    end
    Sources:Reset()
    eq(Joined(1007), "", "vendedor do Questie da outra faccao oculto")
    db.QueryNPCSingle = function(id, key)
        if id == 500 and key == "friendlyToFaction" then return "AH" end
        return npcQuery(id, key)
    end
    Sources:Reset()
    has(Joined(1007), "Quartermaster Zigris", "amigo das duas faccoes aparece")
    ns.GearSourceJournal:Reset()
    Sources:Reset()
end)

test("gear: item melhorado por quest mostra o item original e de onde ele vem (Tier 0 -> 0.5)", function()
    FakeDataAddons()
    set("ForeverDungeonJournal_NS", nil)
    set("QuestieLoader", nil)
    set("C_QuestLog", { IsQuestFlaggedCompleted = function() return false end })
    ns.GearSourceJournal:Reset()
    FakeBuiltin()
    local D = ns.GearData
    -- A quest pede um berloque (mesmo espaco: e o original) e um elmo (outro espaco: nao e)
    D.items[1004] = "q7100"
    D.items[1006] = "d10486:5"
    D.quests[7100] = { "Upgrade Quest", 9000, 0, 0, 0, 0, "1001,1006" }
    D.names = { [1006] = "Trinket C" }
    ns.GearSourceBuiltin:Reset()
    Sources:Reset()
    local drop = string.format(L["Drop: %s"], "Risen Warrior (5%)") .. " (Scholomance)"
    has(Joined(1004), string.format(L["Upgrade of: %s"], "Trinket C") .. " (" .. drop .. ")", "linha da tooltip")
    check(not Joined(1004):find("Helm of Testing", 1, true) and not Joined(1004):find("#1001", 1, true),
        "o elmo (outro espaco) nao e o original")
    local detail = Sources:Detail(1004)
    eq(detail.topics[2].title, L["Original item"], "topico depois de Quest")
    eq(detail.topics[2].cards[1].name, "Trinket C", "nome do original")
    eq(detail.topics[2].cards[1].giver, drop, "de onde vem embaixo")
    eq(#Sources:Lookup(1006), 1, "o original nao aponta para si mesmo")
    -- Caixa: o item vem dentro de uma caixa que e a recompensa da quest (luvas e cinto do Tier 0.5)
    D.items[1005] = "c900"
    D.items[900] = "q7100"
    D.items[1003] = "c901" -- caixa sem origem conhecida
    D.containers = { [900] = "Trinket Box", [901] = "Empty Box" }
    ns.GearSourceBuiltin:Reset()
    Sources:Reset()
    local inside = string.format(L["Inside: %s"], "Trinket Box")
    has(Joined(1005), string.format(L["Quest: %s"], "Upgrade Quest") .. " (Thrall) — " .. inside, "quest da caixa")
    has(Joined(1005), string.format(L["Upgrade of: %s"], "Trinket C"), "original pela quest da caixa")
    detail = Sources:Detail(1005)
    eq(detail.topics[1].cards[1].giver, "Thrall\n" .. inside, "cartao da quest com a caixa embaixo")
    eq(detail.topics[2].cards[1].name, "Trinket C", "item original pela caixa")
    eq(Joined(1003), string.format(L["Container: %s"], "Empty Box"), "caixa sem origem: so o nome")
    -- Diario: requiredItems da quest (com o nome do diario)
    UseData(EmptyData)
    FakeDataAddons()
    local journal = rawget(_G, "ForeverDungeonJournal_NS")
    table.insert(journal.DB.Scholomance.quests, { id = 8955, name = "Anthion's Parting Words", faction = "Both",
        requiredItems = { { 1003, "Chestguard", 3 } }, rewardItems = { { 1009, "Leather Vest", 4 } } })
    ns.GearSourceJournal:Reset()
    Sources:Reset()
    has(Joined(1009), string.format(L["Upgrade of: %s"], "Chestguard") .. " ("
        .. string.format(L["%s — trash (%s)"], "Scholomance", "Risen Warrior / Risen Protector"), "original pelo diario")
    -- Questie: 3o grupo dos objetivos
    set("ForeverDungeonJournal_NS", nil)
    local db = rawget(_G, "QuestieLoader"):ImportModule("QuestieDB")
    local itemQuery, questQuery = db.QueryItemSingle, db.QueryQuestSingle
    db.QueryItemSingle = function(id, key)
        if id == 1008 and key == "questRewards" then return { 8000 } end
        return itemQuery(id, key)
    end
    db.QueryQuestSingle = function(id, key)
        if id == 8000 then
            return ({ name = "Robe Upgrade", objectives = { nil, nil, { { 1009, "Leather Vest" } } } })[key]
        end
        return questQuery(id, key)
    end
    ns.GearSourceJournal:Reset()
    Sources:Reset()
    has(Joined(1008), string.format(L["Upgrade of: %s"], "#1009"), "original pelo Questie (robe = peito)")
    UseData(EmptyData)
    ns.GearSourceJournal:Reset()
    Sources:Reset()
end)

test("gear: janela de profissao ensina os itens feitos (todas as receitas, aprendidas ou nao)", function()
    ns.db.gearLearned = nil
    FakeDataAddons()
    set("ForeverDungeonJournal_NS", nil)
    set("QuestieLoader", nil)
    ns.GearSourceJournal:Reset()
    FakeBuiltin()
    local ready = false
    local outputs = { [501] = 1003, [502] = 1012, [503] = 1002 } -- 1002 = pocao (nao entra)
    set("C_TradeSkillUI", {
        IsTradeSkillReady = function() return ready end,
        GetBaseProfessionInfo = function() return { professionName = "Tailoring", professionID = 197 } end,
        GetAllRecipeIDs = function() return { 501, 502, 503 } end,
        GetRecipeOutputItemData = function(id) return { itemID = outputs[id] } end,
    })
    H.fire("TRADE_SKILL_SHOW")
    H.advance(1.1)
    eq(ns.db.gearLearned, nil, "janela ainda carregando: nada")
    ready = true
    H.fire("TRADE_SKILL_LIST_UPDATE")
    H.fire("TRADE_SKILL_LIST_UPDATE") -- agrupado
    H.advance(1.1)
    eq(ns.db.gearLearned[1003].craft.profession, "Tailoring", "item feito guardado")
    eq(ns.db.gearLearned[1003].craft.recipe, 501, "com a receita")
    eq(ns.db.gearLearned[1002], nil, "pocao nao e guardada")
    has(Joined(1003), string.format(L["Crafted (%s)"], "Tailoring"), "origem: feito pela profissao")
    -- O item que a base ja sabe pela receita: so a linha da receita
    local text = Joined(1012)
    has(text, "Plans: Short Sword", "a receita da base")
    check(not text:find(string.format(L["Crafted (%s)"], "Tailoring"), 1, true), "sem repetir o aprendido")
    ns.db.gearLearned = nil
    UseData(EmptyData)
end)

test("debug: /bis debug data mostra a base, as fontes e a origem dos itens pedidos", function()
    FakeDataAddons()
    FakeBuiltin()
    local ids = ns.DebugData:Parse("1001 |cnIQ3:|Hitem:1012::::|h[Short Sword]|h|r 1001")
    eq(#ids, 2, "ids sem repetir, link do Forever")
    eq(ids[1] .. "," .. ids[2], "1012,1001", "id do link primeiro, depois os numeros")
    local text = table.concat(ns.DebugData:Report(ids), "\n")
    has(text, "== Built-in data ==", "secao da base")
    has(text, "items 8 | npcs 6 | quests 3", "contagens")
    has(text, "builtin  true | true", "fonte embutida ativa")
    has(text, "built-in raw: d1853:12.5,v500", "texto bruto da base")
    has(text, "journal: boss place=Scholomance who=Darkmaster Gandling", "o que o diario devolve")
    has(text, "builtin: craft", "crafting na base")
    has(text, "  > ", "linhas finais")
    check(not text:find("error", 1, true), "sem erro")
    UseData(EmptyData)
    ns.GearSourceJournal:Reset()
end)

test("debug: /bis debug profession le a janela de profissao (API antiga)", function()
    set("GetTradeSkillLine", function() return "Blacksmithing", 300, 300 end)
    set("GetNumTradeSkills", function() return 2 end)
    set("GetTradeSkillInfo", function(i) if i == 1 then return "Armor", "header" end return "Lionheart Helm", "optimal" end)
    set("GetTradeSkillItemLink", function(i) if i == 2 then return H.link(1001) end end)
    local text = table.concat(ns.DebugProfession:Report(), "\n")
    has(text, "GetNumTradeSkills                        yes", "API antiga presente")
    has(text, "GetTradeSkillLine: Blacksmithing | 300 | 300", "profissao aberta")
    has(text, "2 info: Lionheart Helm | optimal", "receita")
    has(text, "Helm of Testing", "item feito")
    has(text, "C_TradeSkillUI.GetAllRecipeIDs           MISSING", "API nova ausente")
    check(not text:find("section error", 1, true), "secoes sem erro")
end)

test("gear: pesquisa pelo nome (regras: idiomas, acentos, ordem, so equipamento, espaco)", function()
    UseData({ items = {}, npcs = {}, quests = {}, objects = {}, recipes = {}, zones = {},
        names = { [1001] = "Helm of Testing", [1002] = "Healing Potion", [1004] = "Trinket A", [1005] = "Trinket B",
                  [1006] = "Trinket C", [1010] = "Great Hammer" },
        levels = { [1001] = 60, [1004] = 50, [1005] = 62, [1006] = 40 },
        l10n = { items = { [1001] = "Elmo de Teste", [1004] = "Berloque da Ação" } } })
    local Search = ns.GearSearch
    Search:Reset()
    check(not Search:IsQuery("1001"), "numero e ID, nao pesquisa")
    check(not Search:IsQuery(H.link(1001)), "link nao e pesquisa")
    check(not Search:IsQuery("he"), "menos de 3 letras")
    check(Search:IsQuery(" hel "), "3 letras")
    eq(Search.Normalize("Berloque da AÇÃO D'Arc"), "berloque da acao darc", "sem maiusculas, acentos e apostrofo")
    local list = Search:Find("testing helm")
    eq(#list, 1, "palavras em qualquer ordem")
    eq(list[1].id, 1001, "o elmo")
    eq(list[1].name, "Elmo de Teste", "mostra o nome traduzido")
    eq(list[1].level, 60, "com o nivel")
    eq(list[1].equipLoc, "INVTYPE_HEAD", "e o tipo")
    eq(Search:Find("elmo")[1].id, 1001, "acha pelo nome traduzido")
    eq(Search:Find("acao")[1].id, 1004, "sem acento acha o acentuado")
    eq(#Search:Find("potion"), 0, "so equipamento")
    local ids = {}
    for _, r in ipairs(Search:Find("trinket")) do ids[#ids + 1] = r.id end
    eq(table.concat(ids, ","), "1005,1004,1006", "maior nivel primeiro")
    eq(Search:Find("hammer great")[1].id, 1010, "comeca com a palavra ou nao, acha")
    eq(#Search:Find("trinket", 1), 0, "espaco da cabeca: nenhum berloque")
    eq(#Search:Find("trinket", 13), 3, "espaco de berloque: todos")
    -- O nome do jogo (cache) vence o da base
    local item = C_Item
    local copy = { GetItemNameByID = function(id) if id == 1001 then return "Helm (client)" end end }
    for key, fn in pairs(item) do copy[key] = fn end
    set("C_Item", copy)
    eq(Search:Find("testing")[1].name, "Helm (client)", "nome do cache")
    set("C_Item", item)
    UseData(EmptyData)
    Search:Reset()
end)

test("gear: caixa do planejador abre os resultados ao lado; setas, Enter, clique, Esc e rolagem", function()
    ns.db.gearPlans = nil
    local names, levels = { [1004] = "Trinket A", [1005] = "Trinket B", [1006] = "Trinket C", [1010] = "Great Hammer",
                            [1007] = "Band" }, { [1004] = 50, [1005] = 62, [1006] = 40 }
    for i = 1, 12 do -- anéis extras para a rolagem
        H.items[5000 + i] = { name = "Ring " .. i, equipLoc = "INVTYPE_FINGER", ilvl = 10, quality = 2, classID = 4, subClassID = 0 }
        names[5000 + i] = "Ring " .. i
    end
    UseData({ items = {}, npcs = {}, quests = {}, objects = {}, recipes = {}, zones = {}, names = names, levels = levels,
        l10n = {} })
    ns.GearSearch:Reset()
    local Popup = ns.GearSearchPopup
    GearWindow:Show()
    local parts = GearWindow:Parts()
    local function Type(text)
        parts.input:SetText(text)
        H.script(parts.input, "OnTextChanged", true)
    end
    Type("tri")
    Type("trink") -- digitando rapido: so a ultima pesquisa roda
    check(not Popup:IsShown(), "espera a pausa na digitacao")
    H.advance(0.25)
    check(Popup:IsShown(), "resultados abertos")
    local pp = Popup:Parts()
    local _, relative, relativePoint = pp.frame:GetPoint(1)
    check(relative == parts.frame and relativePoint == "TOPRIGHT", "ao lado do planejador")
    eq(pp.rows[1].name:GetText(), "Trinket B", "primeiro resultado")
    eq(pp.rows[1].level:GetText(), "62", "nivel na linha")
    eq(pp.rows[1].icon:GetTexture(), "icon1005", "icone sem cache")
    eq(pp.footer:GetText(), string.format(L["%d result(s)"], 3), "quantos")
    -- Setas + Enter: escolhe o segundo
    H.script(parts.input, "OnArrowPressed", "DOWN")
    eq(Popup:Parts().cursor, 2, "seta para baixo")
    H.script(parts.input, "OnEnterPressed")
    eq(GearPlan:Get(13).id, 1004, "Enter adiciona o marcado")
    check(not Popup:IsShown(), "fecha ao adicionar")
    eq(parts.input:GetText(), "", "caixa limpa")
    -- Clique
    Type("hammer")
    H.advance(0.25)
    H.script(Popup:Parts().rows[1], "OnClick")
    eq(GearPlan:Get(16).id, 1010, "clique adiciona")
    -- Espaco selecionado: so o que cabe nele
    H.script(parts.buttons[11], "OnClick", "LeftButton")
    Type("trinket")
    H.advance(0.25)
    eq(Popup:Parts().footer:GetText(), L["No items found."], "berloque nao cabe no anel")
    -- Rolagem: 12 aneis, 10 linhas
    Type("ring")
    H.advance(0.25)
    eq(Popup:Parts().footer:GetText(), string.format(L["%d result(s)"], 12), "doze aneis")
    for _ = 1, 11 do H.script(parts.input, "OnArrowPressed", "DOWN") end
    eq(Popup:Parts().offset, 2, "a seta rola a lista")
    H.script(Popup:Parts().frame, "OnMouseWheel", 1)
    eq(Popup:Parts().offset, 1, "a roda do mouse rola")
    -- Esc: primeiro fecha a lista, depois tira o foco
    parts.input:SetFocus()
    H.script(parts.input, "OnEscapePressed")
    check(not Popup:IsShown(), "Esc fecha a lista")
    check(parts.input:HasFocus(), "sem tirar o foco")
    H.script(parts.input, "OnEscapePressed")
    check(not parts.input:HasFocus(), "segundo Esc tira o foco")
    -- ID volta a ser so ID; fechar o planejador fecha a lista
    Type("ring")
    H.advance(0.25)
    Type("1001")
    H.advance(0.25)
    check(not Popup:IsShown(), "numero fecha a lista")
    Type("ring")
    H.advance(0.25)
    GearWindow:Hide()
    check(not Popup:IsShown(), "fecha com o planejador")
    for i = 1, 12 do H.items[5000 + i] = nil end
    ns.db.gearPlans = nil
    UseData(EmptyData)
    ns.GearSearch:Reset()
end)

test("gear: encantamentos nos espacos pequenos (lista, filtro, escolher, origem, remover e GP1)", function()
    ns.db.gearPlans = nil
    FakeDataAddons()
    set("ForeverDungeonJournal_NS", nil)
    set("QuestieLoader", nil)
    ns.GearSourceJournal:Reset()
    H.items[5100] = { name = "Test Boots", equipLoc = "INVTYPE_FEET", ilvl = 60, quality = 3, classID = 4, subClassID = 4 }
    UseData({ items = { [16245] = "v500" }, quests = {}, objects = {}, recipes = {}, zones = {}, l10n = {},
        npcs = { [500] = { "Quartermaster Zigris", 2017, 0 }, [3345] = { "Horde Trainer", 2057, 0, "H" },
                 [3346] = { "Alliance Trainer", 2057, 0, "A" } },
        enchants = { [1887] = { "Agility +7", "ITEM_MOD_AGILITY_SHORT=7" }, [929] = { "Stamina +7", "ITEM_MOD_STAMINA_SHORT=7" },
                     [8481] = { "Stamina +2 and Armor +16", "ITEM_MOD_STAMINA_SHORT=2,RESISTANCE0_NAME=16" } },
        enchantOptions = { { 20023, 1887, "8", "Enchant Boots - Greater Agility", "p333:295,t3345,t3346,f16245" },
                           { 20020, 929, "8", "Enchant Boots - Greater Stamina", "p333" },
                           { 2833, 8481, "5,7,8,10", "Heavy Armor Kit", "u4265" } },
        enchantItems = { [16245] = "Formula: Enchant Boots - Greater Agility", [4265] = "Heavy Armor Kit" } })
    local E = ns.GearEnchants
    E:Reset()
    -- Dados
    check(E:HasSlot(8) and E:HasSlot(2) and E:HasSlot(3) and not E:HasSlot(11) and not E:HasSlot(6),
        "pes, pescoco e ombros sim; anel e cintura nao")
    local options = E:Options(8)
    eq(#options, 3, "tres opcoes nos pes")
    eq(options[1].enchant .. "," .. options[2].enchant .. "," .. options[3].enchant, "1887,8481,929", "ordem pelo efeito")
    eq(#E:Find(8, "stam"), 2, "filtro pelo efeito")
    eq(#E:Find(8, "greater agil"), 1, "filtro pelo nome, palavras em qualquer ordem")
    eq(E:Stats(8481).RESISTANCE0_NAME, 16, "atributos do encantamento")
    eq(E:SpellFor(8, 1887), 20023, "feitico pelo encantamento")
    -- Tela: espacos pequenos do lado de dentro, so nos 9 espacos
    GearWindow:Show()
    local parts = GearWindow:Parts()
    local point, relative, relativePoint
    check(parts.enchantButtons[1] and parts.enchantButtons[8] and parts.enchantButtons[3]
        and not parts.enchantButtons[11] and not parts.enchantButtons[6], "cabeca, ombros e pes sim; anel e cintura nao")
    point, relative, relativePoint = parts.enchantButtons[3]:GetPoint(1)
    check(point == "LEFT" and relativePoint == "RIGHT" and relative == parts.buttons[3], "ombros: a direita do espaco")
    point, relative, relativePoint = parts.enchantButtons[1]:GetPoint(1)
    check(point == "LEFT" and relativePoint == "RIGHT" and relative == parts.buttons[1], "coluna esquerda: a direita do espaco")
    point, relative, relativePoint = parts.enchantButtons[8]:GetPoint(1)
    check(point == "RIGHT" and relativePoint == "LEFT" and relative == parts.buttons[8], "coluna direita: a esquerda do espaco")
    -- Sem item no espaco: aviso
    local Popup = ns.GearSearchPopup
    H.script(parts.enchantButtons[8], "OnClick", "LeftButton")
    has(parts.status:GetText(), L["Put an item in this slot first."], "pede o item antes")
    check(not Popup:IsShown(), "sem lista")
    -- Com item: abre a lista com todas as opcoes do espaco
    GearWindow:AddItem("5100")
    H.script(parts.enchantButtons[8], "OnClick", "LeftButton")
    check(Popup:IsShown(), "lista aberta")
    eq(Popup:Parts().rows[1].name:GetText(), "Agility +7  |cff9d9d9dEnchant Boots - Greater Agility|r", "efeito e nome")
    eq(Popup:Parts().footer:GetText(), string.format(L["%d result(s)"], 3), "as tres opcoes")
    -- Digitar filtra; Enter escolhe
    parts.input:SetText("stam")
    H.script(parts.input, "OnTextChanged", true)
    H.advance(0.25)
    eq(Popup:Parts().footer:GetText(), string.format(L["%d result(s)"], 2), "filtrado")
    H.script(parts.input, "OnEnterPressed")
    eq(GearPlan:Get(8).enchant, 8481, "kit escolhido")
    eq(GearPlan:Get(8).enchantSpell, 2833, "com o feitico")
    H.advance(0.2)
    local View = ns.GearSourceView
    eq(View:ChainHeads()[1].title:GetText(), L["Item"], "origem: o item que aplica")
    eq(View:Steps()[1].name:GetText(), "Heavy Armor Kit", "nome do kit")
    -- Escolher pelo clique; origem: profissao, so o treinador da faccao, receita com a origem dela
    H.script(parts.enchantButtons[8], "OnClick", "LeftButton") -- desmarca
    H.script(parts.enchantButtons[8], "OnClick", "LeftButton") -- marca e abre a lista
    H.script(Popup:Parts().rows[1], "OnClick")
    eq(GearPlan:Get(8).enchant, 1887, "agilidade escolhida pelo clique")
    H.advance(0.2)
    local heads = View:ChainHeads()
    eq(heads[1].title:GetText() .. "|" .. heads[2].title:GetText() .. "|" .. heads[3].title:GetText(),
        L["Profession"] .. "|" .. L["Trainer"] .. "|" .. L["Formula"], "topicos da origem")
    local cards = View:Steps()
    eq(cards[1].name:GetText(), L["Enchanting"], "profissao")
    eq(cards[1].giver:GetText(), string.format(L["Skill %d"], 295), "nivel")
    eq(cards[2].name:GetText(), "Horde Trainer", "so o treinador da Horda")
    eq(cards[3].name:GetText(), "Formula: Enchant Boots - Greater Agility", "receita")
    has(cards[3].giver:GetText(), "Quartermaster Zigris", "de onde vem a receita")
    -- Botao com o efeito na tooltip
    H.script(parts.enchantButtons[8], "OnEnter")
    has(table.concat(S(GameTooltip).lines, "\n"), "Agility +7", "efeito na tooltip")
    -- Trocar o item mantem o encantamento; GP1 leva o encantamento
    GearWindow:AddItem("5100")
    eq(GearPlan:Get(8).enchant, 1887, "item trocado, encantamento mantido")
    local code = ns.GearPlanCode:Export()
    has(code, "8=5100+1887", "codigo com o encantamento")
    ns.GearPlanCode:Import(code)
    eq(GearPlan:Get(8).enchant, 1887, "importado com o encantamento")
    eq(GearPlan:Get(8).enchantSpell, 20023, "e o feitico")
    -- Atributos: o encantamento do plano e o do equipado (nº no link) entram na soma
    eq(ns.GearStats:PlanTotals().ITEM_MOD_AGILITY_SHORT, 7, "agilidade do encantamento no plano")
    ns.GearData.enchants[1888] = { "+5 Shadow Resistance", "RESISTANCE5_NAME=5" } -- o peito equipado tem o 1888
    eq(ns.GearStats:EquippedTotals().RESISTANCE5_NAME, 5, "encantamento do equipado pelo link")
    -- Botao direito remove
    H.script(parts.enchantButtons[8], "OnClick", "RightButton")
    eq(GearPlan:Get(8).enchant, nil, "removido")
    eq(ns.GearStats:PlanTotals().ITEM_MOD_AGILITY_SHORT, nil, "fora da soma")
    GearWindow:Hide()
    H.items[5100] = nil
    ns.db.gearPlans = nil
    UseData(EmptyData)
    E:Reset()
end)

test("gear: encantamentos de arma, escudo e longo alcance, so os que servem para o item", function()
    local melee = 0
    for _, bit in ipairs({ 0, 1, 4, 5, 6, 7, 8, 10, 13, 15 }) do melee = melee + 2 ^ bit end
    UseData({ items = {}, npcs = {}, quests = {}, objects = {}, recipes = {}, zones = {}, l10n = {},
        enchants = { [963] = { "Attack Power +9", "" }, [1900] = { "Crusader", "" }, [863] = { "Block +2%", "" },
                     [664] = { "+7 Damage", "" } },
        enchantOptions = { { 13937, 963, "16", "Enchant 2H Weapon - Greater Impact", "p333", 2, 0,
                               2 ^ 1 + 2 ^ 5 + 2 ^ 6 + 2 ^ 8 + 2 ^ 10 },
                           { 20034, 1900, "16,17", "Enchant Weapon - Crusader", "p333", 2, 0, melee },
                           { 13689, 863, "17", "Enchant Shield - Lesser Block", "p333", 4, 0, 2 ^ 6 },
                           { 12460, 664, "18", "Sniper Scope", "u10548", 2, 0, 2 ^ 2 + 2 ^ 3 + 2 ^ 18 } } })
    local E = ns.GearEnchants
    E:Reset()
    local function Spells(slot, item)
        local out = {}
        for _, option in ipairs(E:Options(slot, item)) do out[#out + 1] = option.spell end
        table.sort(out)
        return table.concat(out, ",")
    end
    eq(Spells(16, 1010), "13937,20034", "arma de duas maos: 2H e Crusader")
    eq(Spells(16, 1012), "20034", "espada de uma mao: so Crusader")
    eq(Spells(17, 1011), "13689", "escudo: so o de escudo")
    eq(Spells(17, 1012), "20034", "arma na mao secundaria: so o de arma")
    eq(Spells(16), "13937,20034", "sem item: todos do espaco")
    GearWindow:Show()
    local parts = GearWindow:Parts()
    -- Acima do boneco: a cena ocupa a area entre as colunas e pegaria o clique
    local view = parts.scene or parts.model
    if view then
        view:SetFrameLevel(20)
        GearWindow:Hide()
        GearWindow:Show()
        check(parts.enchantButtons[1]:GetFrameLevel() > 20, "espaco pequeno acima do boneco")
    end
    for _, slot in ipairs({ 16, 17, 18 }) do
        local button = parts.enchantButtons[slot]
        check(button ~= nil, "espaco pequeno da arma " .. slot)
        local point, relative, relativePoint = button:GetPoint(1)
        check(point == "BOTTOM" and relativePoint == "TOP" and relative == parts.buttons[slot], "em cima da arma " .. slot)
    end
    GearWindow:Hide()
    UseData(EmptyData)
    E:Reset()
end)

test("importar: Wowhead cria o plano com itens e encantamentos (pelo feitico)", function()
    ns.db.gearPlans = nil
    UseData({ items = {}, npcs = {}, quests = {}, objects = {}, recipes = {}, zones = {}, l10n = {},
        enchants = { [2544] = { "Healing +13", "" }, [1900] = { "Crusader", "" } },
        enchantOptions = { { 22844, 2544, "1,7", "Arcanum of Focus", "u18330", 4, 0, 0 },
                           { 20034, 1900, "16,17", "Enchant Weapon - Crusader", "p333", 2, 0, 0 } } })
    ns.GearEnchants:Reset()
    -- Elmo com Arcanum, espada com Crusader, escudo com um feitico que a base nao tem, camisa (espaco 4) fora
    local code = WowheadCode({ { 1, 1001, 22844 }, { 16, 1012, 20034 }, { 17, 1011, 99999 }, { 4, 1003 } })
    local added, skipped, name, missing = ns.GearPlanCode:Import("https://www.wowhead.com/forever/gear-planner/paladin/human/" .. code)
    eq(added, 3, "tres itens")
    eq(skipped, 1, "camisa fora")
    eq(missing, 1, "um encantamento nao achado")
    eq(name, "Wowhead", "nome do plano")
    eq(GearPlan:Active().name, "Wowhead", "plano novo ativo")
    check(GearPlan:Get(1).id == 1001 and GearPlan:Get(1).enchant == 2544 and GearPlan:Get(1).enchantSpell == 22844, "elmo com o Arcanum")
    eq(GearPlan:Get(16).enchant, 1900, "espada com Crusader")
    check(GearPlan:Get(17).id == 1011 and GearPlan:Get(17).enchant == nil, "escudo sem encantamento")
    -- Mensagem na janela
    GearWindow:Show()
    GearWindow:ImportText("[gear-planner=paladin/human/" .. code .. "]")
    has(GearWindow:Parts().status:GetText(), string.format(L["%d enchant(s) not found."], 1), "aviso do encantamento")
    eq(GearPlan:Active().name, "Wowhead (2)", "segundo import com outro nome")
    GearWindow:Hide()
    ns.db.gearPlans = nil
    UseData(EmptyData)
    ns.GearEnchants:Reset()
end)

test("debug: /bis debug search testa nomes sem cache, varre a base e busca o texto", function()
    FakeBuiltin()
    local names = { [1001] = "Helm of Testing", [1003] = "Chestguard", [2000] = "Plans: Short Sword" }
    local item = C_Item
    local copy = { GetItemNameByID = function(id) return names[id] end }
    for key, fn in pairs(item) do copy[key] = fn end -- tabela comum, como no jogo (o diagnóstico usa rawget)
    set("C_Item", copy)
    local text = table.concat(ns.DebugSearch:Report("  HELM "), "\n")
    has(text, "C_Item.GetItemNameByID               yes", "API do nome presente")
    has(text, "C_Item.GetItemQualityByID            MISSING", "API ausente marcada")
    has(text, "  1001 | Helm of Testing | Helm of Testing", "amostra com o nome")
    has(text, "items 8 | with a name now 3 | without 5 | errors 0", "contagem da varredura")
    has(text, 'search "helm": 1 matches', "busca sem maiusculas e sem espacos")
    has(text, "    1001 Helm of Testing (INVTYPE_HEAD)", "resultado com o espaco")
    check(not text:find("section error", 1, true), "secoes sem erro")
    set("C_Item", item)
    UseData(EmptyData)
end)

test("debug: /bis debug enchant le o encantamento do link, a tooltip e os feiticos", function()
    local inv = H.inv[5]
    H.inv[5] = { id = 1003, enchant = 1888 }
    local text = table.concat(ns.DebugEnchant:Report(), "\n")
    has(text, "C_Spell.GetSpellDescription        MISSING", "API ausente marcada")
    has(text, "chest (5): enchant 1888", "ID do encantamento no link equipado")
    has(text, "head (1): enchant 0", "espaco sem encantamento")
    has(text, "== Enchanting spells", "secao dos feiticos")
    has(text, "== Items that enchant or teach", "secao dos itens")
    check(not text:find("section error", 1, true), "secoes sem erro")
    H.inv[5] = inv
end)

for _, sub in ipairs({ "gear", "charframe", "data", "profession", "search", "enchant" }) do
    test("debug: /bis debug " .. sub .. " gera o relatorio sem falhar", function()
        SlashCmdList.GEARPLANNER("debug " .. sub)
        local edit = H.find(function(o) return S(o).kind == "EditBox" and S(o).parent == GearPlannerTextWindowScroll end)
        check(edit, "janela de texto")
        local text = edit:GetText()
        check(#text > 0, "relatorio vazio")
        check(not text:find("failed", 1, true), "relatorio falhou: " .. (text:match("[^\n]*failed[^\n]*") or text:sub(1, 300)))
    end)
end

test("final: nenhum erro pendente no geterrorhandler", function()
    H.advance(5)
end)

return results
