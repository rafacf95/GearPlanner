-- ============================================================
--  Skin.lua
--  Fábrica de widgets no estilo do painel de Opções da Blizzard
--  (Strategy + Adapter). Cada construtor tenta o template/atlas da
--  Blizzard e, se o cliente não tiver a peça, cai no widget simples de
--  UI/Widgets.lua. Só as peças que o planejador usa: texto, janela,
--  rolagem e menu de seleção.
-- ============================================================

local _, ns = ...

local Skin = {}
ns.Skin = Skin

local W = ns.Widgets

-- ----------------------------------------------------------------
-- Utilitários
-- ----------------------------------------------------------------

--- O atlas existe neste cliente?
function Skin.HasAtlas(name)
    local api = rawget(_G, "C_Texture")
    if type(api) ~= "table" or type(api.GetAtlasInfo) ~= "function" then return false end
    local ok, info = pcall(api.GetAtlasInfo, name)
    return ok and type(info) == "table"
end

local function TryCreate(kind, name, parent, template)
    local ok, frame = pcall(CreateFrame, kind, name, parent, template)
    if ok and type(frame) == "table" then return frame end
end

--- Textura com atlas (nil se o atlas não existir).
function Skin.AtlasTexture(parent, layer, atlas, useAtlasSize)
    if not Skin.HasAtlas(atlas) then return nil end
    local texture = parent:CreateTexture(nil, layer)
    texture:SetAtlas(atlas, useAtlasSize)
    return texture
end

--- Texto com o objeto de fonte da Blizzard (o nome é passado como template).
function Skin.Text(parent, text, font, layer)
    local fs = parent:CreateFontString(nil, layer or "ARTWORK", font or "GameFontNormal")
    fs:SetText(text or "")
    return fs
end

-- ----------------------------------------------------------------
-- Janela (moldura de metal do painel de Opções)
-- ----------------------------------------------------------------

--- Janela com título e botão de fechar. :SetTitle(text) muda o título.
function Skin.Window(name, title, width, height)
    local frame = TryCreate("Frame", name, UIParent, "SettingsFrameTemplate") or CreateFrame("Frame", name, UIParent)
    frame:SetSize(width, height)
    local nine = rawget(frame, "NineSlice")
    local titleText = type(nine) == "table" and rawget(nine, "Text") or nil

    if titleText then
        frame.skinned = true
        local close = rawget(frame, "ClosePanelButton")
        if type(close) == "table" then close:SetScript("OnClick", function() frame:Hide() end) end
    else
        -- Sem o template: fundo simples, título e X padrão
        local bg = W.NewFrame(frame)
        bg:SetAllPoints()
        bg:SetFrameLevel(frame:GetFrameLevel())
        W.Backdrop(bg, { 0.06, 0.06, 0.08, 0.96 }, { 0.5, 0.5, 0.55, 1 })
        titleText = Skin.Text(frame, "", "GameFontNormal", "OVERLAY")
        titleText:SetPoint("TOP", frame, "TOP", 0, -8)
        local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", -2, -2)
        close:SetScript("OnClick", function() frame:Hide() end)
    end

    function frame:SetTitle(text) titleText:SetText(text or "") end
    frame:SetTitle(title)
    return frame
end

--- Área com rolagem vertical. Devolve scroll, conteúdo (largura fixa).
function Skin.Scroll(parent, contentWidth)
    local scroll = TryCreate("ScrollFrame", nil, parent, "ScrollFrameTemplate")
    if not (scroll and rawget(scroll, "ScrollBar")) then
        scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
    end
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(contentWidth, 1)
    scroll:SetScrollChild(content)
    return scroll, content
end

--- Menu de seleção. items = lista { id, label } ou função que a devolve.
--- opts.preview(item) -> path, r, g, b mostra uma textura de exemplo na opção.
local MENU_MAX_ROWS = 15   -- acima disso o menu rola
local MENU_ROW_HEIGHT = 20 -- altura de uma linha do menu da Blizzard

function Skin.Dropdown(parent, items, get, set, width, opts)
    local dropdown = TryCreate("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
    if not (dropdown and type(dropdown.SetupMenu) == "function") then
        if dropdown then dropdown:Hide() end
        return W.Dropdown(parent, "", items, get, set, width, { compact = true, preview = opts and opts.preview })
    end
    local preview = opts and opts.preview
    local function List() return type(items) == "function" and items() or items end

    dropdown:SetWidth(width or 200)
    dropdown:SetupMenu(function(_, root)
        local list = List()
        -- Lista longa (ex.: texturas do LibSharedMedia): menu com rolagem, como o de âncora do Edit Mode
        if #list > MENU_MAX_ROWS and type(root.SetScrollMode) == "function" then
            pcall(root.SetScrollMode, root, MENU_MAX_ROWS * MENU_ROW_HEIGHT)
        end
        for _, item in ipairs(list) do
            local radio = root:CreateRadio(item.label,
                function() return get() == item.id end,
                function() set(item.id) end)
            if preview and type(radio) == "table" and type(radio.AddInitializer) == "function" then
                pcall(radio.AddInitializer, radio, function(button)
                    local path, r, g, b = preview(item)
                    if not path or type(button.AttachTexture) ~= "function" then return end
                    local bar = button:AttachTexture()
                    bar:SetTexture(path)
                    bar:SetVertexColor(r or 1, g or 1, b or 1, 0.6)
                    bar:SetPoint("TOPLEFT", 18, -2)
                    bar:SetPoint("BOTTOMRIGHT", -4, 2)
                    bar:SetDrawLayer("BACKGROUND")
                end)
            end
        end
    end)

    function dropdown:Refresh()
        if type(self.GenerateMenu) == "function" then pcall(self.GenerateMenu, self) end
    end
    function dropdown:SetLocked(flag)
        self:SetEnabled(not flag)
        self:SetAlpha(flag and 0.5 or 1)
    end
    return dropdown
end
