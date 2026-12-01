-- ============================================================
--  GearItems.lua
--  Dados de um item para o planejador (Adapter sobre as APIs de item):
--  - Parse(texto): ID ou link digitado/colado -> itemID, link;
--  - Basic(item): tipo de equipamento e ícone na hora (GetItemInfoInstant
--    responde mesmo com o item fora do cache);
--  - Info(item): nome, qualidade, link e item level; se o item ainda não
--    carregou, pede ao servidor e devolve o que tiver (a janela redesenha
--    quando GET_ITEM_INFO_RECEIVED/ITEM_DATA_LOAD_RESULT chegam).
--  Só lê.
-- ============================================================

local _, ns = ...

local Items = {}
ns.GearItems = Items

local function Fn(space, name)
    local t = rawget(_G, space)
    if type(t) == "table" and type(t[name]) == "function" then return t[name] end
    local g = rawget(_G, name)
    if type(g) == "function" then return g end
end

local function Call(fn, ...)
    if not fn then return end
    return ns.SafeCall(fn, ...)
end

--- ID do item num link ("|Hitem:16727:...") ou numa string "item:16727".
function Items.IDFromLink(link)
    return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
end

--- "16727" ou um link colado -> itemID, link (link só quando veio um).
function Items:Parse(text)
    if type(text) == "number" then return text end
    if type(text) ~= "string" then return nil end
    local link = text:match("|H(item:[^|]+)|h")
    if link then
        local full = text:match("(|c[^|]*|H" .. link:gsub("%p", "%%%0") .. "|h.-|h|r)")
            or text:match("(|H" .. link:gsub("%p", "%%%0") .. "|h.-|h)")
        return Items.IDFromLink(link), full or link
    end
    local id = tonumber(text:match("^%s*(%d+)%s*$"))
    if id and id > 0 then return id end
    return nil
end

--- equipLoc, icon, classID, subClassID (sem precisar do cache).
function Items:Basic(item)
    local _, _, _, equipLoc, icon, classID, subClassID = Call(Fn("C_Item", "GetItemInfoInstant"), item)
    return equipLoc, icon, classID, subClassID
end

--- O item existe? (nil = o jogo não sabe dizer)
function Items:Exists(id)
    local exists = Call(Fn("C_Item", "DoesItemExistByID"), id)
    if exists ~= nil then return exists == true end
    return (self:Basic(id)) ~= nil
end

--- Pede os dados do item ao servidor (sem efeito se já estiverem no cache).
function Items:Request(id)
    if type(id) ~= "number" then return end
    local fn = Fn("C_Item", "RequestLoadItemDataByID")
    if fn then pcall(fn, id) end
end

--- { id, name, link, quality, ilvl, icon, equipLoc, loaded }.
function Items:Info(id, link)
    local query = link or id
    local name, fullLink, quality, baseLevel = Call(Fn("C_Item", "GetItemInfo"), query)
    local equipLoc, icon = self:Basic(query)
    local info = { id = id, name = name, link = fullLink or link, quality = quality, icon = icon,
                   equipLoc = equipLoc, loaded = name ~= nil }
    if info.link then
        info.ilvl = ns.ItemLevel:Level(info.link) or baseLevel
    else
        info.ilvl = baseLevel
    end
    if not info.loaded then self:Request(id) end
    return info
end
