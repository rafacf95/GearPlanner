-- ============================================================
--  Commands.lua
--  Comandos de chat: /bis (e /gearplanner). Open/Closed: cada módulo
--  registra seus próprios subcomandos (/bis <nome>), sem editar este
--  arquivo. "/bis" sozinho executa a ação padrão (abrir o planejador).
-- ============================================================

local _, ns = ...
local L = ns.L

local Commands = {}
ns.Commands = Commands

local handlers, helps, default = {}, {}, nil

--- Registra /bis <nome> [argumento].
function Commands:Register(name, fn, help)
    handlers[name] = fn
    helps[#helps + 1] = { name = name, help = help }
end

--- Ação de "/bis" sem argumentos.
function Commands:SetDefault(fn)
    default = fn
end

local function PrintHelp()
    print("|cff66ccff" .. L["Gear Planner — commands:"] .. "|r")
    print("  " .. L["/bis — opens the gear planner"])
    for _, h in ipairs(helps) do
        print("  /bis " .. h.name .. (h.help and (" — " .. h.help) or ""))
    end
end

--- Trata o texto digitado depois do comando.
function Commands:Run(msg)
    local cmd, arg = (msg or ""):match("^(%S*)%s*(.-)%s*$")
    cmd = cmd:lower()
    if cmd == "" then
        if default then default() else PrintHelp() end
    elseif handlers[cmd] then
        handlers[cmd](arg)
    else
        PrintHelp()
    end
end

-- /gearplanner sempre; /bis só se outro addon ainda não o usa (não sobrescreve um comando existente)
SLASH_GEARPLANNER1 = "/gearplanner"
local hash = rawget(_G, "hash_SlashCmdList")
if not (type(hash) == "table" and hash["/BIS"]) then
    SLASH_GEARPLANNER2 = "/bis"
end
SlashCmdList["GEARPLANNER"] = function(msg) Commands:Run(msg) end
