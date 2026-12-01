-- ============================================================
--  GearSearch.lua
--  Pesquisa de equipamento pelo nome (ou parte dele) na base embutida
--  (Data/Names.lua: D.names = nome em inglês, D.levels = nível do item;
--  D.l10n.items = nome em ptBR, só no cliente ptBR). O jogo não dá o nome
--  de itens fora do cache (ver /bis debug search), por isso os nomes vêm
--  da base; o nome mostrado é o do jogo quando estiver no cache.
--  Regras:
--  - sem maiúsculas, acentos e apóstrofos; palavras em qualquer ordem;
--    vale o nome em inglês ou o traduzido;
--  - só equipamento (tipo de equipamento pelo GetItemInfoInstant, que
--    funciona sem cache) e, com um espaço escolhido, só o que cabe nele;
--  - ordem: nome que começa com a primeira palavra, depois o maior nível,
--    depois o nome; até MAX_RESULTS.
--  O índice normalizado é montado na primeira pesquisa.
-- ============================================================

local _, ns = ...

local Search = {}
ns.GearSearch = Search

local MAX_RESULTS = 50
local MIN_CHARS = 3

local entries -- { { id, en, loc, norm, normLoc, level } }

-- Letras acentuadas em UTF-8 (Latin-1: byte 195 + segundo byte) -> sem acento
local FOLD = {}
local function Fold(first, last, letter)
    for byte = first, last do FOLD[string.char(195, byte)] = letter end
end
Fold(128, 133, "a"); Fold(160, 165, "a")   -- À-Å à-å
Fold(135, 135, "c"); Fold(167, 167, "c")   -- Ç ç
Fold(136, 139, "e"); Fold(168, 171, "e")   -- È-Ë è-ë
Fold(140, 143, "i"); Fold(172, 175, "i")   -- Ì-Ï ì-ï
Fold(145, 145, "n"); Fold(177, 177, "n")   -- Ñ ñ
Fold(146, 150, "o"); Fold(178, 182, "o")   -- Ò-Ö ò-ö
Fold(153, 156, "u"); Fold(185, 188, "u")   -- Ù-Ü ù-ü
Fold(157, 157, "y"); Fold(189, 189, "y"); Fold(191, 191, "y") -- Ý ý ÿ
local RIGHT_QUOTE = string.char(226, 128, 153) -- ’
local LATIN1 = string.char(195) .. "[" .. string.char(128) .. "-" .. string.char(191) .. "]" -- 2º byte de À-ÿ

--- Texto para comparar: minúsculas, sem acentos e sem apóstrofos.
function Search.Normalize(text)
    if type(text) ~= "string" then return "" end
    -- Acentos antes de lower(): com alguns locales o lower() mexe nos bytes do UTF-8 (0xC3 -> 0xE3)
    text = text:gsub(LATIN1, function(c) return FOLD[c] or c end):lower()
    return (text:gsub(RIGHT_QUOTE, ""):gsub("['`]", ""))
end
local Normalize = Search.Normalize

local function Data()
    local d = ns.GearData
    if type(d) == "table" and type(d.names) == "table" then return d end
end

local function Build()
    entries = {}
    local D = Data()
    if not D then return end
    local levels = type(D.levels) == "table" and D.levels or {}
    local localized = type(D.l10n) == "table" and type(D.l10n.items) == "table" and D.l10n.items or {}
    for id, name in pairs(D.names) do
        local loc = localized[id]
        entries[#entries + 1] = { id = id, en = name, loc = loc, norm = Normalize(name),
            normLoc = loc and Normalize(loc) or nil, level = levels[id] or 0 }
    end
end

--- Esquece o índice (a base mudou ou para os testes).
function Search:Reset() entries = nil end

--- O texto é uma pesquisa por nome? (não é ID, nem link, e tem letras suficientes)
function Search:IsQuery(text)
    if type(text) ~= "string" or text:find("|H", 1, true) then return false end
    local trimmed = text:match("^%s*(.-)%s*$")
    if trimmed == "" or trimmed:match("^%d+$") then return false end
    return #(Normalize(trimmed):gsub("%s", "")) >= MIN_CHARS
end

local function Words(text)
    local words = {}
    for word in Normalize(text):gmatch("%S+") do words[#words + 1] = word end
    return words
end

local function HasAll(text, words)
    if not text then return false end
    for _, word in ipairs(words) do
        if not text:find(word, 1, true) then return false end
    end
    return true
end

--- Nome para mostrar: o do jogo (cache, no idioma do cliente) > o traduzido da base > o em inglês.
local function DisplayName(entry)
    local item = rawget(_G, "C_Item")
    if type(item) == "table" and type(item.GetItemNameByID) == "function" then
        local name = ns.SafeCall(item.GetItemNameByID, entry.id)
        if type(name) == "string" and name ~= "" then return name end
    end
    return entry.loc or entry.en
end

--- Resultados para `text` ({ { id, name, level, equipLoc, icon } }) e se a lista foi cortada.
--- slotID = só itens que cabem nesse espaço.
function Search:Find(text, slotID)
    if not self:IsQuery(text) then return {}, false end
    if not entries then Build() end
    local words = Words(text)
    local first = words[1]
    local found = {}
    for _, entry in ipairs(entries) do
        local inEn, inLoc = HasAll(entry.norm, words), HasAll(entry.normLoc, words)
        if inEn or inLoc then
            local equipLoc, icon = ns.GearItems:Basic(entry.id)
            local fits = #ns.GearSlots:Candidates(equipLoc) > 0
                and (not slotID or ns.GearSlots:Fits(equipLoc, slotID))
            if fits then
                local starts = (inEn and entry.norm:sub(1, #first) == first)
                    or (inLoc and entry.normLoc:sub(1, #first) == first)
                found[#found + 1] = { entry = entry, starts = starts and true or false, equipLoc = equipLoc, icon = icon }
            end
        end
    end
    table.sort(found, function(a, b)
        if a.starts ~= b.starts then return a.starts end
        if a.entry.level ~= b.entry.level then return a.entry.level > b.entry.level end
        if a.entry.norm ~= b.entry.norm then return a.entry.norm < b.entry.norm end
        return a.entry.id < b.entry.id
    end)
    local out = {}
    for i = 1, math.min(#found, MAX_RESULTS) do
        local f = found[i]
        out[i] = { id = f.entry.id, name = DisplayName(f.entry), level = f.entry.level > 0 and f.entry.level or nil,
            equipLoc = f.equipLoc, icon = f.icon }
    end
    return out, #found > MAX_RESULTS
end

Search.MAX_RESULTS = MAX_RESULTS
