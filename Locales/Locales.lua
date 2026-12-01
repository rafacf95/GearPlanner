-- ============================================================
--  Locales.lua
--  Sistema de idiomas. Todo texto do addon passa por ns.L:
--      L["Where to get %s:"]
--  O texto em inglês é a própria chave, então:
--    * inglês (enUS/enGB) não precisa de arquivo de tradução;
--    * idioma sem tradução cai automaticamente em inglês;
--    * chave sem tradução aparece em inglês, nunca vazia.
--  Cada arquivo de idioma chama ns.RegisterLocale("ptBR", { ... }).
-- ============================================================

local _, ns = ...

local locale = GetLocale and GetLocale() or "enUS"
if locale == "enGB" then locale = "enUS" end

--- Código do idioma ativo ("enUS", "ptBR", ...).
ns.locale = locale

local L = setmetatable({}, {
    __index = function(_, key) return key end,
})
ns.L = L

--- Registra as traduções de `code`; só aplica se for o idioma do cliente.
function ns.RegisterLocale(code, translations)
    if code ~= ns.locale then return end
    for key, text in pairs(translations) do L[key] = text end
end
