-- ============================================================
--  GearPlanCode.lua
--  Exportar e importar planos como texto (para copiar, guardar e mandar
--  a outros jogadores).
--    Código:  GP1:<nome>:<espaço>=<itemID>[+<encantamento>];<espaço>=<itemID>;...
--             (no nome, "%", ":" e ";" viram %XX)
--    Lista:   IDs e/ou links de itens separados por espaço, vírgula ou
--             ponto e vírgula; cada item vai para o espaço do seu tipo.
--    Wowhead: link do gear planner (wowhead.com/forever/gear-planner/<classe>/
--             <raça>/<código>) ou o código WHML [gear-planner=<classe>/<raça>/
--             <código>]. O código é base64 URL-safe; cada valor é um número de
--             tamanho variável: os bits 1 do início do 1º caractere dizem quantos
--             caracteres vêm depois, e cada tamanho soma o total dos menores
--             (+32, +1056, +33824...). Cabeçalho de 9 valores (versão, nível...;
--             talentos ignorados), quantidade de itens e, por item: flags (bit 1 =
--             tem encantamento), espaço (numeração do jogo), ID do item e o
--             feitiço do encantamento. Se o cabeçalho for outro, procura o ponto
--             em que a lista de itens fecha exatamente no fim do código.
--  Importar sempre cria um plano novo (os existentes não mudam), com o nome
--  escolhido pelo jogador ou o sugerido (o do código GP1, "Wowhead" ou
--  "Importado"; nome repetido ganha " (2)").
--  Sem interface.
-- ============================================================

local _, ns = ...
local L = ns.L

local Code = {}
ns.GearPlanCode = Code

local PREFIX = "GP1"
local ACCEPTED = { GP1 = true }

local function Escape(text)
    return (tostring(text):gsub("[%%:;]", function(c) return string.format("%%%02X", c:byte()) end))
end

local function Unescape(text)
    return (text:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

--- Código do plano (ativo, se não for passado).
function Code:Export(plan)
    plan = plan or ns.GearPlan:Active()
    if not plan then return nil end
    local parts = {}
    for _, slot in ipairs(ns.GearSlots:All()) do
        local entry = plan.items[slot.id]
        if entry then
            parts[#parts + 1] = slot.id .. "=" .. entry.id .. (entry.enchant and ("+" .. entry.enchant) or "")
        end
    end
    return PREFIX .. ":" .. Escape(plan.name or "") .. ":" .. table.concat(parts, ";")
end

-- ----------------------------------------------------------------
-- Gear planner do Wowhead
-- ----------------------------------------------------------------

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local B64_INDEX = {}
for i = 1, #B64 do B64_INDEX[B64:sub(i, i)] = i - 1 end
local WOWHEAD_HEADER = 9   -- valores antes da quantidade de itens
local MAX_SLOT = 19

local function HasBit(value, bit) return math.floor(value / 2 ^ bit) % 2 == 1 end

--- Valor que começa em digits[pos]: valor, próxima posição (nil se o código acabar no meio).
local function ReadValue(digits, pos)
    local first = digits[pos]
    if not first then return nil end
    local extra = 0
    while extra < 6 and HasBit(first, 5 - extra) do extra = extra + 1 end
    if pos + extra > #digits then return nil end
    local value = extra < 6 and first % 2 ^ (5 - extra) or 0
    local offset = 0
    for i = 1, extra do
        value = value * 64 + digits[pos + i]
        offset = offset + 2 ^ (5 * i)
    end
    return value + offset, pos + extra + 1
end

--- Lista de itens a partir de `pos`: só vale se fechar exatamente no fim do código.
local function WowheadItems(digits, pos)
    local count
    count, pos = ReadValue(digits, pos)
    if not count or count < 1 or count > MAX_SLOT then return nil end
    local items = {}
    for _ = 1, count do
        local flags, slot, id, enchant, suffix
        flags, pos = ReadValue(digits, pos)
        -- Flags em bits: 1 = encantamento, 128 = encantamento aleatório ("of the ...", ex.: Drakeclaw Band).
        -- Outro bit (gemas?) traz valores que não sabemos ler: não dá para seguir.
        if not flags or flags % 128 > 1 or flags > 129 then return nil end
        slot, pos = ReadValue(digits, pos)
        if not slot or slot < 1 or slot > MAX_SLOT then return nil end
        id, pos = ReadValue(digits, pos)
        if not id or id < 1 then return nil end
        if HasBit(flags, 0) then
            enchant, pos = ReadValue(digits, pos)
            if not enchant then return nil end
        end
        -- Sufixo aleatório: lido e ignorado (o plano guarda só o item)
        if HasBit(flags, 7) then
            suffix, pos = ReadValue(digits, pos)
            if not suffix then return nil end
        end
        items[#items + 1] = { slot = slot, id = id, enchantSpell = enchant }
    end
    if pos ~= #digits + 1 then return nil end
    return items
end

--- Código do gear planner do Wowhead (link ou WHML) -> { kind = "wowhead", items } ou nil.
local function ParseWowhead(text)
    local hash = text:match("gear%-planner[/=][%a%-]+/[%a%-]+/([%w%-_]+)")
    if not hash then return nil end
    local digits = {}
    for i = 1, #hash do
        local value = B64_INDEX[hash:sub(i, i)]
        if not value then return nil end
        digits[i] = value
    end
    local pos = 1
    for _ = 1, WOWHEAD_HEADER do
        if not pos then break end
        local _, nextPos = ReadValue(digits, pos)
        pos = nextPos
    end
    local items = pos and WowheadItems(digits, pos)
    if not items then
        -- Cabeçalho diferente (talentos...): o primeiro ponto em que a lista fecha certinho
        for start = 1, #digits do
            items = WowheadItems(digits, start)
            if items then break end
        end
    end
    return items and { kind = "wowhead", items = items } or nil
end

--- Lê o texto: { kind = "code", name, items = { {slot, id, enchant} } } | { kind = "wowhead", items =
--- { {slot, id, enchantSpell} } } | { kind = "list", items = { {id, link} } } | nil.
function Code:Parse(text)
    if type(text) ~= "string" then return nil end
    text = text:match("^%s*(.-)%s*$")
    if text:find("gear-planner", 1, true) then return ParseWowhead(text) end
    local prefix, name, body = text:match("^(%w+):([^:]*):(.*)$")
    if prefix and ACCEPTED[prefix] then
        local items = {}
        for slot, id, enchant in body:gmatch("(%d+)=(%d+)%+?(%d*)") do
            items[#items + 1] = { slot = tonumber(slot), id = tonumber(id), enchant = tonumber(enchant) }
        end
        return { kind = "code", name = Unescape(name), items = items }
    end
    local items = {}
    -- Links primeiro (o texto do link pode ter números); depois os IDs soltos
    for link in text:gmatch("|H(item:[^|]+)|h") do
        items[#items + 1] = { id = ns.GearItems.IDFromLink(link), link = link }
    end
    local rest = text:gsub("|c[^|]*|H.-|h.-|h|r", " "):gsub("|H.-|h.-|h", " "):gsub("|c[^|]*", ""):gsub("|r", "")
    for token in rest:gmatch("[^%s,;]+") do
        local id = tonumber(token)
        if id and id > 0 and id == math.floor(id) then items[#items + 1] = { id = id } end
    end
    if #items == 0 then return nil end
    return { kind = "list", items = items }
end

--- Nome livre: "Nome", "Nome (2)", "Nome (3)"...
local function FreeName(base)
    base = (type(base) == "string" and base:match("^%s*(.-)%s*$") ~= "") and base or L["Imported"]
    local used = {}
    for _, plan in ipairs(ns.GearPlan:Plans()) do used[plan.name] = true end
    if not used[base] then return base end
    for i = 2, 99 do
        local candidate = string.format("%s (%d)", base, i)
        if not used[candidate] then return candidate end
    end
    return base
end

--- Nome base do texto: o do código GP1, "Wowhead" ou nil (vira "Importado").
local function BaseName(parsed)
    return parsed.kind == "code" and parsed.name or (parsed.kind == "wowhead" and "Wowhead") or nil
end

--- Nome sugerido para importar o texto (livre: "Nome (2)" se já existir); nil se o texto não for válido.
function Code:SuggestedName(text)
    local parsed = self:Parse(text)
    return parsed and FreeName(BaseName(parsed)) or nil
end

--- Cria um plano a partir do texto, com o nome escolhido (vazio = o sugerido; repetido ganha "(2)").
--- Devolve (adicionados, pulados, nome, encantamentos não achados) ou nil, motivo.
function Code:Import(text, chosenName)
    local parsed = self:Parse(text)
    if not parsed then return nil, "invalid" end
    local typed = type(chosenName) == "string" and chosenName:match("^%s*(.-)%s*$") or ""
    local name = FreeName(typed ~= "" and typed or BaseName(parsed))
    if not ns.GearPlan:Create(name) then return nil, "invalid" end
    local added, skipped, missingEnchants = 0, 0, 0
    for _, item in ipairs(parsed.items) do
        local equipLoc = item.id and ns.GearItems:Basic(item.link or item.id)
        local slot = equipLoc and ns.GearPlan:Place({ id = item.id, link = item.link, equipLoc = equipLoc }, item.slot)
        if slot then
            added = added + 1
            -- Plano novo: o espaço vem sem encantamento; aplica o do código (GP1: nº; Wowhead: feitiço)
            if item.enchantSpell then
                local option = ns.GearEnchants:BySpell(slot, item.enchantSpell)
                if option then
                    ns.GearPlan:SetEnchant(slot, option.enchant, option.spell)
                else
                    missingEnchants = missingEnchants + 1
                end
            else
                ns.GearPlan:SetEnchant(slot, item.enchant, item.enchant and ns.GearEnchants:SpellFor(slot, item.enchant))
            end
        else
            skipped = skipped + 1
        end
    end
    return added, skipped, name, missingEnchants
end
