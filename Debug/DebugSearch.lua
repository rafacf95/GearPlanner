-- ============================================================
--  DebugSearch.lua
--  /bis debug search [texto]
--  Diagnóstico para a pesquisa de itens pelo nome: o cliente do Forever
--  devolve o nome de itens que o jogador nunca viu (sem cache)?
--  - APIs de item por ID (nome, ícone, qualidade, nível, tipo instantâneo);
--  - amostra: itens conhecidos (Lionheart Helm, Cruel Barb, Thunderfury,
--    itens do Forever) + itens espalhados da base embutida: o que cada API
--    devolve agora, sem pedir ao servidor;
--  - varredura de todos os itens da base: quantos têm nome na hora e o
--    tempo (nomes e busca de texto);
--  - com texto: a busca pelo nome nesses itens (primeiros resultados);
--  - GET_ITEM_INFO_RECEIVED visto desde a carga.
--  Só lê (não chama RequestLoadItemDataByID).
-- ============================================================

local _, ns = ...

local Search = {}
ns.DebugSearch = Search

local Show = ns.Debug.Show
local KNOWN = { 12640, 12717, 5191, 19019, 11815, 18494, 16921, 260216, 260217, 279959 }
local SPREAD = 25   -- itens espalhados da base na amostra
local MAX_MATCHES = 20

local APIS = {
    "C_Item.GetItemNameByID", "C_Item.GetItemInfo", "C_Item.GetItemInfoInstant", "C_Item.GetItemQualityByID",
    "C_Item.GetItemIconByID", "C_Item.GetDetailedItemLevelInfo", "C_Item.GetItemInventoryTypeByID",
    "C_Item.DoesItemExistByID", "C_Item.IsItemDataCachedByID", "C_Item.RequestLoadItemDataByID",
    "GetItemInfo", "GetItemInfoInstant", "debugprofilestop", "strlower", "string.lower",
}

local received = { count = 0 }
local listener = CreateFrame("Frame")
listener:SetScript("OnEvent", function(_, _, id, ok)
    received.count = received.count + 1
    received.last = Show(id) .. " " .. Show(ok)
end)
received.registered = pcall(listener.RegisterEvent, listener, "GET_ITEM_INFO_RECEIVED")

local function Resolve(path)
    local value = _G
    for key in path:gmatch("[^%.]+") do
        if type(value) ~= "table" then return nil end
        value = rawget(value, key)
    end
    return value
end

local function Call(path, ...)
    local fn = Resolve(path)
    if type(fn) ~= "function" then return "missing" end
    local r = { pcall(fn, ...) }
    if not r[1] then return "error" end
    return unpack(r, 2, 9)
end

local function Clock()
    local fn = rawget(_G, "debugprofilestop")
    if type(fn) == "function" then return fn() end
    return (os and os.clock and os.clock() or 0) * 1000
end

local function Apis(add)
    add("== APIs ==")
    for _, path in ipairs(APIS) do
        add(string.format("  %-36s %s", path, type(Resolve(path)) == "function" and "yes" or "MISSING"))
    end
end

local function Sample()
    local ids, seen = {}, {}
    for _, id in ipairs(KNOWN) do
        if not seen[id] then seen[id] = true; ids[#ids + 1] = id end
    end
    local D = ns.GearData
    if type(D) == "table" and type(D.items) == "table" then
        local all = {}
        for id in pairs(D.items) do all[#all + 1] = id end
        table.sort(all)
        local step = math.max(1, math.floor(#all / SPREAD))
        for i = 1, #all, step do
            local id = all[i]
            if not seen[id] then seen[id] = true; ids[#ids + 1] = id end
        end
    end
    return ids
end

local function Items(add)
    add("")
    add("== Sample items (what the client returns now, without asking the server) ==")
    add("  id | GetItemNameByID | GetItemInfo name | cached | instant: equipLoc, class/sub | quality | icon | ilvl")
    for _, id in ipairs(Sample()) do
        local name = Call("C_Item.GetItemNameByID", id)
        local infoName = Call("C_Item.GetItemInfo", id)
        local cached = Call("C_Item.IsItemDataCachedByID", id)
        local _, _, _, equipLoc, _, classID, subClassID = Call("C_Item.GetItemInfoInstant", id)
        local quality = Call("C_Item.GetItemQualityByID", id)
        local icon = Call("C_Item.GetItemIconByID", id)
        local ilvl = Call("C_Item.GetDetailedItemLevelInfo", id)
        add(string.format("  %d | %s | %s | %s | %s, %s/%s | %s | %s | %s", id, Show(name), Show(infoName), Show(cached),
            Show(equipLoc), Show(classID), Show(subClassID), Show(quality), Show(icon), Show(ilvl)))
    end
end

--- Normaliza para a busca: minúsculas (o resto fica para a implementação).
local function Lower(text) return string.lower(text) end

local function Scan(add, query)
    add("")
    add("== Scan of the built-in items ==")
    local D = ns.GearData
    if type(D) ~= "table" or type(D.items) ~= "table" then
        add("  built-in data missing")
        return
    end
    local fn = Resolve("C_Item.GetItemNameByID")
    if type(fn) ~= "function" then
        add("  C_Item.GetItemNameByID missing: names would have to be embedded")
        return
    end
    local names, total, named, failed = {}, 0, 0, 0
    local start = Clock()
    for id in pairs(D.items) do
        total = total + 1
        local ok, name = pcall(fn, id)
        if not ok then
            failed = failed + 1
        elseif type(name) == "string" and name ~= "" then
            named = named + 1
            names[id] = name
        end
    end
    local elapsed = Clock() - start
    add(string.format("  items %d | with a name now %d | without %d | errors %d | %.1f ms", total, named,
        total - named - failed, failed, elapsed))
    local missing = {}
    for id in pairs(D.items) do
        if not names[id] then missing[#missing + 1] = id end
    end
    table.sort(missing)
    local sample = {}
    for i = 1, math.min(#missing, 15) do sample[i] = tostring(missing[i]) end
    add("  without a name (first): " .. (#sample > 0 and table.concat(sample, ", ") or "none"))
    -- Tempo de uma busca de texto em todos os nomes
    local needle = Lower(query ~= "" and query or "helm")
    local matches = {}
    start = Clock()
    for id, name in pairs(names) do
        if Lower(name):find(needle, 1, true) then matches[#matches + 1] = id end
    end
    elapsed = Clock() - start
    add(string.format("  search %q: %d matches | %.1f ms", needle, #matches, elapsed))
    table.sort(matches)
    for i = 1, math.min(#matches, MAX_MATCHES) do
        local id = matches[i]
        local _, _, _, equipLoc = Call("C_Item.GetItemInfoInstant", id)
        add(string.format("    %d %s (%s)", id, names[id], Show(equipLoc)))
    end
end

local function Events(add)
    add("")
    add("== Events ==")
    if received.registered then
        add(string.format("  GET_ITEM_INFO_RECEIVED %d | last %s", received.count, Show(received.last)))
    else
        add("  GET_ITEM_INFO_RECEIVED could not register")
    end
end

function Search:Report(query)
    local lines = {}
    local function add(text) lines[#lines + 1] = text end
    add("Gear Planner debug — search (read-only)")
    query = type(query) == "string" and query:match("^%s*(.-)%s*$") or ""
    for _, section in ipairs({ Apis, Items, function(a) Scan(a, query) end, Events }) do
        local ok, err = pcall(section, add)
        if not ok then add("  (section error: " .. tostring(err) .. ")") end
    end
    return lines
end

ns.Debug:Register("search", function(arg)
    local ok, lines = pcall(Search.Report, Search, arg)
    if not ok then lines = { "Gear Planner search debug failed: " .. tostring(lines) } end
    ns.Debug:Output("Gear Planner debug — search", lines)
end)
