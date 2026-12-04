-- ============================================================
--  GearSourceView.lua
--  Mostra, na coluna da direita do planejador, de onde vem o item do
--  espaço selecionado (dados de GearItemSources:Detail):
--    - para cada dungeon (ForeverDungeonJournal): o nome (fonte dos títulos) e
--      "LV 58-60 · lugar"; embaixo uma linha por boss no estilo da lista
--      do diário — retrato redondo com o nível num círculo, nome e RARE;
--      trash com o ícone de trash e os mobs. Clicar abre o diário ali;
--    - bosses da base embutida: o mesmo cartão com um ícone genérico, sem
--      nível e sem clique (não há página do diário);
--    - quests com chain: a quest em destaque, "Chain: 1 de 3 feitos" e um
--      cartão por passo (feito em verde com a marca, o próximo em dourado
--      com borda dourada, o resto em cinza; quem entrega embaixo);
--    - tópicos (Quest, Vendedor, Drop, Drop do mundo, Baú/objeto,
--      Fabricado, Saqueado): o título e um cartão por origem, no mesmo
--      estilo (nome em branco, lugar/quem entrega/chance embaixo);
--    - o resto em texto: o que não tem tópico e a nota do jogador.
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

-- Chains: um cartão por passo (marca de feito, "N. nome" e quem entrega embaixo)
local STEP_PAD, STEP_LEFT, CHECK = 6, 24, 14
local DONE_ICON = "Interface\\RaidFrame\\ReadyCheck-Ready"
local STEP_COLORS = {
    done = { 0.25, 0.82, 0.25 }, next = { 1, 0.82, 0 }, todo = { 0.72, 0.72, 0.72 }, plain = { 1, 1, 1 },
}

-- Caixas da chain (um ramo cada): cabeçalho clicável com [+]/[-], o nome do 1º passo e "feitos/total"
local GROUP_H, GROUP_INDENT = 24, 10
local PLUS, MINUS = "Interface\\Buttons\\UI-PlusButton-Up", "Interface\\Buttons\\UI-MinusButton-Up"

local headers, rows, used = {}, {}, { headers = 0, rows = 0, chains = 0, steps = 0, groups = 0 }
local chainHeads, steps, groupHeads = {}, {}, {}
local expanded = {} -- [chave da caixa] = true/false escolhido pelo jogador (até o /reload); nil = automático
local title, text, wowhead
local wowheadItem, wowheadName -- item do botão "Consultar no Wowhead"

local function Text(parent, font)
    local fs = parent:CreateFontString(nil, "OVERLAY", font)
    fs:SetJustifyH("LEFT")
    return fs
end

local function Header(parent, index)
    local header = headers[index]
    if header then return header end
    -- Mesma fonte dos títulos de chain e de tópico ("Vendedor", "Quest"...)
    header = { name = Text(parent, "GameFontNormal"), info = Text(parent, "GameFontDisableSmall") }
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

local function Measure(fs)
    local height = ns.SafeCall(fs.GetStringHeight, fs)
    return (type(height) == "number" and height > 0) and height or 14
end

local function ChainHead(parent, index)
    local head = chainHeads[index]
    if head then return head end
    head = { title = Text(parent, "GameFontNormal"), summary = Text(parent, "GameFontDisableSmall") }
    chainHeads[index] = head
    return head
end

local function StepCard(parent, index)
    local card = steps[index]
    if card then return card end
    card = CreateFrame("Frame", nil, parent)
    -- Borda = textura cheia atrás; fundo escuro 1 px para dentro
    card.border = card:CreateTexture(nil, "BACKGROUND")
    card.border:SetAllPoints()
    card.bg = card:CreateTexture(nil, "BORDER")
    card.bg:SetPoint("TOPLEFT", 1, -1)
    card.bg:SetPoint("BOTTOMRIGHT", -1, 1)
    card.bg:SetColorTexture(0, 0, 0, 0.45)
    card.check = card:CreateTexture(nil, "ARTWORK")
    card.check:SetSize(CHECK, CHECK)
    card.check:SetPoint("TOPLEFT", 5, -STEP_PAD)
    card.check:SetTexture(DONE_ICON)
    card.name = Text(card, "GameFontHighlight")
    card.name:SetPoint("TOPLEFT", STEP_LEFT, -STEP_PAD)
    card.giver = Text(card, "GameFontDisableSmall")
    card.giver:SetPoint("TOPLEFT", card.name, "BOTTOMLEFT", 0, -2)
    -- Cartão de quest: clique abre o link do Wowhead (para copiar); destaque e dica com o mouse em cima
    card.hover = card:CreateTexture(nil, "ARTWORK")
    card.hover:SetPoint("TOPLEFT", 1, -1)
    card.hover:SetPoint("BOTTOMRIGHT", -1, 1)
    card.hover:SetColorTexture(1, 1, 1, 0.08)
    card.hover:Hide()
    card:SetScript("OnEnter", function(self)
        if not self.questID then return end
        self.hover:Show()
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(self.questName or "?", 1, 1, 1)
        GameTooltip:AddLine(L["Click to copy the Wowhead link."], 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    card:SetScript("OnLeave", function(self)
        self.hover:Hide()
        if GameTooltip then GameTooltip:Hide() end
    end)
    card:SetScript("OnMouseUp", function(self, button)
        if not self.questID or (button and button ~= "LeftButton") then return end
        ns.LinkPopup:Show(string.format(L["Wowhead: %s"], self.questName or ("#" .. self.questID)),
            ns.LinkPopup.WowheadQuest(self.questID))
    end)
    steps[index] = card
    return card
end

--- A caixa está aberta? A escolha do jogador; sem escolha, só a que tem o próximo passo.
local function IsExpanded(group)
    if expanded[group.key] ~= nil then return expanded[group.key] end
    return group.hasNext == true
end

local function GroupHead(parent, index)
    local head = groupHeads[index]
    if head then return head end
    head = CreateFrame("Button", nil, parent)
    head:SetHeight(GROUP_H)
    head.border = head:CreateTexture(nil, "BACKGROUND")
    head.border:SetAllPoints()
    head.bg = head:CreateTexture(nil, "BORDER")
    head.bg:SetPoint("TOPLEFT", 1, -1)
    head.bg:SetPoint("BOTTOMRIGHT", -1, 1)
    head.bg:SetColorTexture(0.08, 0.08, 0.1, 0.85)
    head.toggle = head:CreateTexture(nil, "ARTWORK")
    head.toggle:SetSize(16, 16)
    head.toggle:SetPoint("LEFT", 4, 0)
    head.count = Text(head, "GameFontDisableSmall")
    head.count:SetJustifyH("RIGHT")
    head.count:SetPoint("RIGHT", -6, 0)
    head.name = Text(head, "GameFontNormal")
    head.name:SetPoint("LEFT", head.toggle, "RIGHT", 4, 0)
    head.name:SetPoint("RIGHT", head.count, "LEFT", -6, 0)
    if type(head.name.SetWordWrap) == "function" then head.name:SetWordWrap(false) end
    head:SetScript("OnClick", function(self)
        if not self.group then return end
        expanded[self.group.key] = not IsExpanded(self.group)
        ns.Bus:Fire("GEAR_DETAILS_CHANGED")
    end)
    groupHeads[index] = head
    return head
end

local function FillGroup(head, group)
    head.group = group
    local open = IsExpanded(group)
    head.toggle:SetTexture(open and MINUS or PLUS)
    head.name:SetText(group.title or "?")
    head.count:SetText(group.done .. "/" .. #group.steps)
    local complete = group.done == #group.steps
    local color = STEP_COLORS[complete and "done" or (group.hasNext and "next" or "todo")]
    head.count:SetTextColor(color[1], color[2], color[3])
    head.name:SetTextColor(color[1], color[2], color[3])
    if group.hasNext then
        head.border:SetColorTexture(1, 0.82, 0, 0.9)
    else
        head.border:SetColorTexture(0.35, 0.35, 0.35, 0.6)
    end
    head:Show()
    return open
end

--- Preenche o cartão (passo de chain ou item de tópico) e devolve a altura (o nome pode quebrar).
--- step = { index (número, só em chain), name, giver (linha de baixo), done, next, plain (branco),
--- questID (cartão de quest: clicável para o link do Wowhead) }.
local function FillStep(card, step, width)
    -- O cartão é reaproveitado: só o de quest recebe o clique
    card.questID = type(step.questID) == "number" and step.questID or nil
    card.questName = card.questID and step.name or nil
    card.hover:Hide()
    card:EnableMouse(card.questID ~= nil)
    local textWidth = width - STEP_LEFT - 6
    card:SetWidth(width)
    card.name:SetWidth(textWidth)
    card.giver:SetWidth(textWidth)
    card.name:SetText(step.index and (step.index .. ". " .. (step.name or "?")) or (step.name or "?"))
    local color = STEP_COLORS[step.done and "done" or (step.next and "next" or (step.plain and "plain" or "todo"))]
    card.name:SetTextColor(color[1], color[2], color[3])
    if step.done then card.check:Show() else card.check:Hide() end
    if step.next then
        card.border:SetColorTexture(1, 0.82, 0, 0.9)
    else
        card.border:SetColorTexture(0.35, 0.35, 0.35, 0.6)
    end
    local height = Measure(card.name)
    if step.giver and step.giver ~= "" then
        card.giver:SetText(step.giver)
        card.giver:Show()
        height = height + 2 + Measure(card.giver)
    else
        card.giver:SetText("")
        card.giver:Hide()
    end
    height = math.max(height, CHECK) + STEP_PAD * 2
    card:SetHeight(height)
    card:Show()
    return height
end

--- Desenha a origem em `parent` (largura `width`). itemName = título; note = nota do jogador.
--- detail = GearItemSources:Detail(id) ou nil (sem espaço selecionado: mostra `hint`).
--- itemID: sem origem conhecida, mostra o botão "Consultar no Wowhead" (link para copiar).
--- Devolve a altura ocupada.
function View:Render(parent, width, itemName, detail, note, hint, itemID)
    if not title then
        title = Text(parent, "GameFontHighlight")
        text = Text(parent, "GameFontHighlightSmall")
        text:SetJustifyV("TOP")
        wowhead = ns.Widgets.Button(parent, L["Check on Wowhead"], 150, function()
            if wowheadItem then
                ns.LinkPopup:Show(string.format(L["Wowhead: %s"], wowheadName or ("#" .. wowheadItem)),
                    ns.LinkPopup.WowheadItem(wowheadItem))
            end
        end)
    end
    wowhead:Hide()
    wowheadItem, wowheadName = nil, nil
    for _, header in ipairs(headers) do header.name:Hide(); header.info:Hide() end
    for _, row in ipairs(rows) do row:Hide() end
    for _, head in ipairs(chainHeads) do head.title:Hide(); head.summary:Hide() end
    for _, card in ipairs(steps) do card:Hide() end
    for _, head in ipairs(groupHeads) do head:Hide(); head.group = nil end
    used.headers, used.rows, used.chains, used.steps, used.groups = 0, 0, 0, 0, 0

    local y = 0
    --- Põe a região na próxima posição. Texto: a largura vem antes da medida da altura
    --- (senão um texto que quebra em duas linhas é contado como uma e o seguinte sobe por cima).
    local function Place(region, height, gap, indent)
        region:ClearAllPoints()
        region:SetPoint("TOPLEFT", parent, "TOPLEFT", indent or 0, -y)
        region:SetWidth(width - (indent or 0))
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

    -- Chains: título (a quest), resumo e um cartão por passo
    local chains = detail.chains or {}
    for _, chain in ipairs(chains) do
        used.chains = used.chains + 1
        local head = ChainHead(parent, used.chains)
        head.title:SetText(chain.title or "")
        Place(head.title, nil, 2)
        head.summary:SetText(chain.summary or "")
        Place(head.summary, nil, 6)
        local function Card(step, indent)
            used.steps = used.steps + 1
            local card = StepCard(parent, used.steps)
            Place(card, FillStep(card, step, width - (indent or 0)), 4, indent)
        end
        if chain.groups then
            -- Uma caixa por ramo (aberta: os passos embaixo, recuados); a quest do item por último
            for _, group in ipairs(chain.groups) do
                used.groups = used.groups + 1
                local box = GroupHead(parent, used.groups)
                local open = FillGroup(box, group)
                Place(box, GROUP_H, 4)
                if open then
                    for _, step in ipairs(group.steps) do Card(step, GROUP_INDENT) end
                end
            end
            if chain.final then Card(chain.final) end
        else
            for _, step in ipairs(chain.steps) do Card(step) end
        end
        y = y + 6
    end

    -- Tópicos (Quest, Vendedor, Drop...): título e um cartão por origem, no estilo das chains
    local topics = detail.topics or {}
    for _, topic in ipairs(topics) do
        used.chains = used.chains + 1
        local head = ChainHead(parent, used.chains)
        head.title:SetText(topic.title or "")
        Place(head.title, nil, 4)
        for _, entry in ipairs(topic.cards) do
            used.steps = used.steps + 1
            local card = StepCard(parent, used.steps)
            Place(card, FillStep(card, entry, width), 4)
        end
        y = y + 6
    end

    local lines = {}
    for _, line in ipairs(detail.lines) do lines[#lines + 1] = line end
    local unknown = #detail.dungeons == 0 and #chains == 0 and #topics == 0 and #lines == 0
    if unknown then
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
    -- Ninguém sabe a origem: link do item no Wowhead para o jogador consultar
    if unknown and itemID then
        wowheadItem, wowheadName = itemID, itemName
        wowhead:ClearAllPoints()
        wowhead:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(y + 2))
        wowhead:Show()
        local height = ns.SafeCall(wowhead.GetHeight, wowhead)
        y = y + 2 + ((type(height) == "number" and height > 0) and height or 22) + GAP
    end
    return y
end

--- Botão "Consultar no Wowhead" (para os testes).
function View:WowheadButton() return wowhead end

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

--- Cartões de passo e cabeçalhos de chain visíveis (para os testes).
function View:Steps()
    local out = {}
    for i = 1, used.steps do out[#out + 1] = steps[i] end
    return out
end

--- Cabeçalhos das caixas da chain visíveis (para os testes).
function View:Groups()
    local out = {}
    for i = 1, used.groups do out[#out + 1] = groupHeads[i] end
    return out
end

--- Esquece o que o jogador abriu/fechou (para os testes).
function View:ResetExpanded() expanded = {} end

function View:ChainHeads()
    local out = {}
    for i = 1, used.chains do out[#out + 1] = chainHeads[i] end
    return out
end
