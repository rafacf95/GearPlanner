-- ============================================================
--  GearSourceView.lua
--  Mostra, na coluna da direita do planejador, de onde vem o item do
--  espaço selecionado (dados de GearItemSources:Detail):
--    - para cada dungeon (ForeverDungeonJournal): o nome em destaque e
--      "LV 58-60 · lugar"; embaixo uma linha por boss no estilo da lista
--      do diário — retrato redondo com o nível num círculo, nome e RARE;
--      trash com o ícone de trash e os mobs. Clicar abre o diário ali;
--    - bosses da base embutida: o mesmo cartão com um ícone genérico, sem
--      nível e sem clique (não há página do diário);
--    - o resto em texto: quests (com a chain), vendedores, drops, o que
--      foi aprendido jogando e a nota do jogador.
--  Sem interface própria de dados: recebe o pai e devolve a altura usada.
-- ============================================================

local _, ns = ...
local L = ns.L

local View = {}
ns.GearSourceView = View

local ROW_HEIGHT, PORTRAIT, BADGE = 46, 40, 20
local MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local BOSS_ICON = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01"
local GAP = 6

local headers, rows, used = {}, {}, { headers = 0, rows = 0 }
local title, text

local function Text(parent, font)
    local fs = parent:CreateFontString(nil, "OVERLAY", font)
    fs:SetJustifyH("LEFT")
    return fs
end

local function Header(parent, index)
    local header = headers[index]
    if header then return header end
    header = { name = Text(parent, "GameFontNormalLarge"), info = Text(parent, "GameFontDisableSmall") }
    headers[index] = header
    return header
end

local function Round(texture, parent)
    if type(parent.CreateMaskTexture) ~= "function" then return end
    local ok, mask = pcall(parent.CreateMaskTexture, parent)
    if not ok or not mask then return end
    mask:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(texture)
    pcall(texture.AddMaskTexture, texture, mask)
end

local function OnRowEnter(row)
    if not GameTooltip then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:AddLine(row.data and row.data.name or "", 1, 1, 1)
    if row.data and row.data.mobs then GameTooltip:AddLine(row.data.mobs, 0.8, 0.8, 0.8, true) end
    if not (row.data and row.data.builtin) then
        GameTooltip:AddLine(L["Click to open it in the Dungeon Journal."], 0.6, 0.85, 1)
    end
    GameTooltip:Show()
end

local function Row(parent, index)
    local row = rows[index]
    if row then return row end
    row = CreateFrame("Button", nil, parent)
    row:SetHeight(ROW_HEIGHT)
    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints()
    row.bg:SetColorTexture(0, 0, 0, 0.35)
    local highlight = row:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetColorTexture(1, 0.82, 0, 0.12)
    row.portrait = row:CreateTexture(nil, "ARTWORK")
    row.portrait:SetSize(PORTRAIT, PORTRAIT)
    row.portrait:SetPoint("LEFT", 4, 2)
    Round(row.portrait, row)
    -- Nível num círculo escuro no canto de baixo do retrato, como no diário
    row.badge = row:CreateTexture(nil, "OVERLAY")
    row.badge:SetSize(BADGE, BADGE)
    row.badge:SetPoint("BOTTOMLEFT", row.portrait, "BOTTOMLEFT", -3, -4)
    row.badge:SetColorTexture(0.05, 0.05, 0.05, 0.95)
    Round(row.badge, row)
    row.level = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.level:SetPoint("CENTER", row.badge, "CENTER", 0, 0)
    row.name = Text(row, "GameFontHighlight")
    row.name:SetPoint("LEFT", row.portrait, "RIGHT", 8, 0)
    row.rare = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.rare:SetPoint("RIGHT", -8, 0)
    row.rare:SetTextColor(1, 0.82, 0)
    row:SetScript("OnClick", function(self)
        if self.data and not self.data.builtin then ns.GearSourceJournal:Open(self.place, self.data.index) end
    end)
    row:SetScript("OnEnter", OnRowEnter)
    row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    rows[index] = row
    return row
end

local function FillRow(row, place, data)
    row.place, row.data = place, data
    row.name:SetText(data.name or "")
    row.rare:SetText(data.rare or "")
    if data.builtin then
        row.portrait:SetTexture(BOSS_ICON)
    elseif not ns.GearSourceJournal:SetPortrait(row.portrait, place, data.ref) then
        row.portrait:SetTexture(data.kind == "trash" and "Interface\\Icons\\INV_Misc_Bone_01" or "Interface\\Icons\\INV_Misc_QuestionMark")
    end
    if data.level then
        row.level:SetText(tostring(data.level))
        row.badge:Show()
    else
        row.level:SetText("")
        row.badge:Hide()
    end
    row:Show()
end

--- Desenha a origem em `parent` (largura `width`). itemName = título; note = nota do jogador.
--- detail = GearItemSources:Detail(id) ou nil (sem espaço selecionado: mostra `hint`).
--- Devolve a altura ocupada.
function View:Render(parent, width, itemName, detail, note, hint)
    if not title then
        title = Text(parent, "GameFontHighlight")
        text = Text(parent, "GameFontHighlightSmall")
        text:SetJustifyV("TOP")
    end
    for _, header in ipairs(headers) do header.name:Hide(); header.info:Hide() end
    for _, row in ipairs(rows) do row:Hide() end
    used.headers, used.rows = 0, 0

    local y = 0
    --- Põe a região na próxima posição. Texto: a largura vem antes da medida da altura
    --- (senão um texto que quebra em duas linhas é contado como uma e o seguinte sobe por cima).
    local function Place(region, height, gap)
        region:ClearAllPoints()
        region:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -y)
        region:SetWidth(width)
        region:Show()
        if height == nil then
            local measured = ns.SafeCall(region.GetStringHeight, region)
            height = (type(measured) == "number" and measured > 0) and measured or 14
        end
        y = y + height + (gap or GAP)
    end

    if not detail then
        title:SetText("")
        title:Hide()
        text:SetText(hint or "")
        Place(text)
        return y
    end

    title:SetText(string.format(L["Where to get %s:"], itemName or "?"))
    Place(title, nil, 8)
    for _, dungeon in ipairs(detail.dungeons) do
        used.headers = used.headers + 1
        local header = Header(parent, used.headers)
        header.name:SetText(dungeon.place)
        Place(header.name, nil, 2)
        local info = {}
        if dungeon.level then info[#info + 1] = "LV " .. dungeon.level end
        if dungeon.location and dungeon.location ~= "" then info[#info + 1] = dungeon.location end
        header.info:SetText(table.concat(info, "  ·  "))
        if #info > 0 then Place(header.info, nil, 6) end
        for _, data in ipairs(dungeon.rows) do
            used.rows = used.rows + 1
            local row = Row(parent, used.rows)
            FillRow(row, dungeon.place, data)
            Place(row, ROW_HEIGHT, 4)
        end
        y = y + 6 -- folga antes da próxima dungeon ou do texto
    end

    local lines = {}
    for _, line in ipairs(detail.lines) do lines[#lines + 1] = line end
    if #detail.dungeons == 0 and #lines == 0 then
        -- Ninguém sabe: com addon de dados, "desconhecida"; só com a base embutida, sugere o diário
        -- (raids e dungeons do Forever); sem nada, explica como ter as origens
        if detail.external then
            lines[1] = L["Unknown source."]
        elseif detail.builtin then
            lines[1] = L["Unknown source. The ForeverDungeonJournal addon may know it (raids and Forever dungeons)."]
        else
            lines[1] = L["Install the Dungeon Journal or Questie addon to see where items come from. Items you loot or get from quests will also show here as you play."]
        end
    end
    if note then lines[#lines + 1] = string.format(L["Note: %s"], note) end
    text:SetText(table.concat(lines, "\n"))
    if #lines > 0 then
        Place(text)
    else
        text:Hide()
    end
    return y
end

--- Linhas de boss visíveis (para os testes).
function View:Rows()
    local out = {}
    for i = 1, used.rows do out[#out + 1] = rows[i] end
    return out
end

function View:Headers()
    local out = {}
    for i = 1, used.headers do out[#out + 1] = headers[i] end
    return out
end

function View:Text() return text and text:GetText() or "" end
