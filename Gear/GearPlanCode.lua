-- ============================================================
--  GearPlanCode.lua
--  Exportar e importar planos como texto (para copiar, guardar e mandar
--  a outros jogadores).
--    Código:  GP1:<nome>:<espaço>=<itemID>[+<encantamento>];<espaço>=<itemID>;...
--             (no nome, "%", ":" e ";" viram %XX; também aceita o WU1:
--             exportado pelo planejador do WowUtilities, mesmo formato)
--    Lista:   IDs e/ou links de itens separados por espaço, vírgula ou
--             ponto e vírgula; cada item vai para o espaço do seu tipo.
--  Importar sempre cria um plano novo (os existentes não mudam).
--  Sem interface.
-- ============================================================

local _, ns = ...
local L = ns.L

local Code = {}
ns.GearPlanCode = Code

local PREFIX = "GP1"
local ACCEPTED = { GP1 = true, WU1 = true }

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

--- Lê o texto: { kind = "code", name, items = { {slot, id} } } | { kind = "list", items = { {id, link} } } | nil.
function Code:Parse(text)
    if type(text) ~= "string" then return nil end
    text = text:match("^%s*(.-)%s*$")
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

--- Cria um plano a partir do texto. Devolve (adicionados, pulados, nome) ou nil, motivo.
function Code:Import(text)
    local parsed = self:Parse(text)
    if not parsed then return nil, "invalid" end
    local name = FreeName(parsed.kind == "code" and parsed.name or nil)
    if not ns.GearPlan:Create(name) then return nil, "invalid" end
    local added, skipped = 0, 0
    for _, item in ipairs(parsed.items) do
        local equipLoc = item.id and ns.GearItems:Basic(item.link or item.id)
        local slot = equipLoc and ns.GearPlan:Place({ id = item.id, link = item.link, equipLoc = equipLoc }, item.slot)
        if slot then
            added = added + 1
            -- Plano novo: o espaço vem sem encantamento; aplica o do código (se houver)
            ns.GearPlan:SetEnchant(slot, item.enchant, item.enchant and ns.GearEnchants:SpellFor(slot, item.enchant))
        else
            skipped = skipped + 1
        end
    end
    return added, skipped, name
end
