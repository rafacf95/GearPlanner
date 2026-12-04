-- ============================================================
--  LinkPopup.lua
--  Janela pequena (StaticPopup) com um link já selecionado, para o jogador
--  copiar (Ctrl+C) e abrir no navegador. O WoW não deixa o addon abrir o
--  navegador nem escrever na área de transferência; a caixa é o caminho.
--  A caixa é só de leitura: o que for digitado volta ao link.
-- ============================================================

local _, ns = ...
local L = ns.L

local LinkPopup = {}
ns.LinkPopup = LinkPopup

local POPUP = "GEARPLANNER_LINK"

local function EditBoxOf(dialog)
    if type(dialog) ~= "table" then return nil end
    if type(dialog.GetEditBox) == "function" then
        local ok, box = pcall(dialog.GetEditBox, dialog)
        if ok and type(box) == "table" then return box end
    end
    return type(dialog.editBox) == "table" and dialog.editBox or (type(dialog.EditBox) == "table" and dialog.EditBox or nil)
end

local function Select(box, link)
    box:SetText(link or "")
    box:SetFocus()
    box:HighlightText()
end

local function Register()
    if type(StaticPopupDialogs) ~= "table" or StaticPopupDialogs[POPUP] then return end
    StaticPopupDialogs[POPUP] = {
        text = "%s", button1 = L["Close"],
        hasEditBox = 1, editBoxWidth = 320,
        OnShow = function(dialog, data)
            local box = EditBoxOf(dialog)
            if box then Select(box, data and data.link) end
        end,
        EditBoxOnTextChanged = function(box)
            local dialog = box:GetParent()
            local link = dialog and dialog.data and dialog.data.link
            if link and box:GetText() ~= link then Select(box, link) end
        end,
        EditBoxOnEnterPressed = function(box) box:GetParent():Hide() end,
        EditBoxOnEscapePressed = function(box) box:GetParent():Hide() end,
        timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
end

--- Abre a janela: `title` em cima, `link` na caixa, já selecionado.
function LinkPopup:Show(title, link)
    Register()
    if type(StaticPopup_Show) ~= "function" then return nil end
    local text = (title and title ~= "" and (title .. "\n\n") or "") .. L["Press Ctrl+C to copy the link and open it in your browser."]
    return StaticPopup_Show(POPUP, text, nil, { link = link })
end

--- Link do item no Wowhead (WoW Forever).
function LinkPopup.WowheadItem(id)
    return "https://www.wowhead.com/forever/item=" .. tostring(id)
end

--- Link da quest no Wowhead (WoW Forever).
function LinkPopup.WowheadQuest(id)
    return "https://www.wowhead.com/forever/quest=" .. tostring(id)
end
