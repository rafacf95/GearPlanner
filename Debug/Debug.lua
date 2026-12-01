-- ============================================================
--  Debug.lua
--  /bis debug <subsistema> — diagnósticos registrados por outros arquivos
--                            (gear, charframe, data, profession, search, enchant). Só leem; os relatórios
--                            abrem numa janela de texto para copiar e colar.
--  Fora do fluxo normal do addon. Só em inglês.
-- ============================================================

local _, ns = ...

local Debug = {}
ns.Debug = Debug

local subcommands, names = {}, {}

--- Registra /bis debug <nome> [argumento].
function Debug:Register(name, fn)
    subcommands[name:lower()] = fn
    names[#names + 1] = name:lower()
end

function Debug.Show(value)
    if ns.IsSecret(value) then return "<secret>" end
    return tostring(value)
end

--- Entrega o relatório (lista de linhas) à janela de texto copiável.
function Debug:Output(title, lines)
    ns.TextWindow:Show(title, table.concat(lines, "\n"))
end

ns.Commands:Register("debug", function(arg)
    local sub, rest = (arg or ""):match("^(%S*)%s*(.-)$")
    local handler = subcommands[(sub or ""):lower()]
    if handler then
        handler(rest)
    else
        print("|cff66ccffGear Planner|r: /bis debug " .. table.concat(names, " | "))
    end
end, "diagnostics for bug reports (/bis debug gear [item ids or links] [q<questID>], /bis debug charframe, "
    .. "/bis debug data [item ids or links], /bis debug profession, /bis debug search [text], /bis debug enchant)")
