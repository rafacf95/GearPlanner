-- ============================================================
--  Core.lua
--  Namespace compartilhado, barramento de eventos (Observer) e
--  helpers de segurança. Sem dependência de nenhum recurso.
-- ============================================================

local ADDON_NAME, ns = ...

ns.name = ADDON_NAME

local unpack = unpack or table.unpack

-- ----------------------------------------------------------------
-- Segurança ("secret values")
-- ----------------------------------------------------------------

function ns.IsSecret(value)
    return issecretvalue ~= nil and issecretvalue(value) or false
end

--- pcall que devolve TODOS os retornos (até 8); valores secretos viram nil.
function ns.SafeCall(fn, ...)
    local r = { pcall(fn, ...) }
    if not r[1] then return end
    for i = 2, 9 do
        if issecretvalue and issecretvalue(r[i]) then r[i] = nil end
    end
    return unpack(r, 2, 9)
end

-- ----------------------------------------------------------------
-- Bus de eventos internos (Observer)
-- Desacopla quem produz (plano, posse, origens) de quem reage (janela,
-- aba, painel de atributos).
-- ----------------------------------------------------------------

local Bus = { handlers = {} }
ns.Bus = Bus

function Bus:Subscribe(event, fn)
    local list = self.handlers[event]
    if not list then
        list = {}
        self.handlers[event] = list
    end
    list[#list + 1] = fn
end

function Bus:Fire(event, ...)
    local list = self.handlers[event]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], ...)
        if not ok and geterrorhandler then geterrorhandler()(err) end
    end
end

-- ----------------------------------------------------------------
-- Bootstrap: inicializa a configuração e avisa os módulos (READY)
-- ----------------------------------------------------------------

local boot = CreateFrame("Frame")
boot:RegisterEvent("ADDON_LOADED")
boot:SetScript("OnEvent", function(self, _, loaded)
    if loaded ~= ADDON_NAME then return end
    self:UnregisterEvent("ADDON_LOADED")
    ns.Config:Init()
    Bus:Fire("READY")
end)
