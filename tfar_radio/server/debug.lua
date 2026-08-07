-- ============================================================
-- TFAR Debug Tool - Server
-- ============================================================

if not Config then
    Config = {}
end

if Config.Debug == nil then
    Config.Debug = false
end

TFARDebugServer = TFARDebugServer or {}
TFARDebugServer.logs = {}
TFARDebugServer.enabledPlayers = {}

local MAX_SERVER_LOGS = 200
local lastClientLogTime = {}

-- ============================================================
-- Safe time helpers for FiveM server
-- ============================================================
local serverDebugStartTime = GetGameTimer and GetGameTimer() or 0

local function timestamp()
    local now = GetGameTimer and GetGameTimer() or 0
    local elapsed = math.max(0, now - serverDebugStartTime)

    local totalSeconds = math.floor(elapsed / 1000)
    local hours = math.floor(totalSeconds / 3600)
    local minutes = math.floor((totalSeconds % 3600) / 60)
    local seconds = totalSeconds % 60

    return string.format('%02d:%02d:%02d', hours, minutes, seconds)
end

local function NowSec()
    if os and os.time then
        return os.time()
    end

    local now = GetGameTimer and GetGameTimer() or 0
    return math.floor(now / 1000)
end

local function pushServer(level, msg)
    local line = ('[%s][%s] %s'):format(timestamp(), level, tostring(msg))

    table.insert(TFARDebugServer.logs, line)

    if #TFARDebugServer.logs > MAX_SERVER_LOGS then
        table.remove(TFARDebugServer.logs, 1)
    end

    if Config.Debug then
        if level == 'ERROR' then
            print(('^1[TFAR DEBUG SERVER]^0 %s'):format(line))
        elseif level == 'WARN' then
            print(('^3[TFAR DEBUG SERVER]^0 %s'):format(line))
        else
            print(('^2[TFAR DEBUG SERVER]^0 %s'):format(line))
        end
    end
end

RegisterNetEvent('tfar_debug:server:log', function(level, msg)
    if not Config.Debug then return end

    local src = source

    -- Basic rate limit: 1 log per second per player
    local now = NowSec()
    if lastClientLogTime[src] and now - lastClientLogTime[src] < 1 then
        return
    end

    lastClientLogTime[src] = now

    if type(msg) ~= 'string' then
        msg = tostring(msg)
    end

    if #msg > 500 then
        msg = msg:sub(1, 497) .. '...'
    end

    local playerName = GetPlayerName(src) or ('Player %s'):format(src)

    pushServer(level or 'INFO', ('[%s] %s'):format(playerName, msg))
end)

RegisterNetEvent('tfar_debug:server:requestToggle', function()
    if not Config.Debug then return end

    local src = source

    if Config.DebugAdminOnly == true then
        local allowed = IsPlayerAceAllowed(src, 'tfar.debug') or IsPlayerAceAllowed(src, 'admin')

        if not allowed then
            return
        end
    end

    TFARDebugServer.enabledPlayers[src] = not TFARDebugServer.enabledPlayers[src]

    TriggerClientEvent('tfar_debug:client:setEnabled', src, TFARDebugServer.enabledPlayers[src])
end)

RegisterNetEvent('tfar_debug:server:saveClientReport', function(clientLogs, clientState)
    if not Config.Debug then return end

    local src = source

    if type(clientLogs) ~= 'table' then
        return
    end

    local lines = {}

    table.insert(lines, '==================================================')
    table.insert(lines, 'TFAR DEBUG REPORT')
    table.insert(lines, ('Generated: %s'):format(timestamp()))
    table.insert(lines, ('Player: %s (%s)'):format(GetPlayerName(src) or 'Unknown', src))
    table.insert(lines, '==================================================')
    table.insert(lines, '')

    table.insert(lines, '--- CLIENT STATE ---')

    if type(clientState) == 'table' then
        for k, v in pairs(clientState) do
            table.insert(lines, ('%s = %s'):format(k, tostring(v)))
        end
    else
        table.insert(lines, 'No client state available.')
    end

    table.insert(lines, '')
    table.insert(lines, '--- CLIENT LOGS ---')

    local maxClientLogs = math.min(#clientLogs, 100)
    local startClient = math.max(1, #clientLogs - maxClientLogs + 1)

    for i = startClient, #clientLogs do
        table.insert(lines, tostring(clientLogs[i]))
    end

    table.insert(lines, '')
    table.insert(lines, '--- SERVER STATE ---')

    if type(TFAR_DEBUG_SERVER_STATE) == 'function' then
        local ok, serverState = pcall(TFAR_DEBUG_SERVER_STATE)

        if ok and type(serverState) == 'table' then
            for k, v in pairs(serverState) do
                table.insert(lines, ('%s = %s'):format(k, tostring(v)))
            end
        else
            table.insert(lines, 'Server state bridge failed.')
        end
    else
        table.insert(lines, 'TFAR_DEBUG_SERVER_STATE missing. Add bridge to server/main.lua.')
    end

    table.insert(lines, '')
    table.insert(lines, '--- SERVER LOGS ---')

    local maxServerLogs = math.min(#TFARDebugServer.logs, 100)
    local startServer = math.max(1, #TFARDebugServer.logs - maxServerLogs + 1)

    for i = startServer, #TFARDebugServer.logs do
        table.insert(lines, tostring(TFARDebugServer.logs[i]))
    end

    local content = table.concat(lines, '\n')

    print(content)

    local saved = false

    pcall(function()
        SaveResourceFile(GetCurrentResourceName(), 'debug_report.txt', content, -1)
        saved = true
    end)

    if saved then
        TriggerClientEvent('QBCore:Notify', src, 'TFAR debug report saved to debug_report.txt', 'success')
    else
        TriggerClientEvent('QBCore:Notify', src, 'TFAR debug report printed in server console', 'info')
    end
end)

RegisterCommand('tfar_debug_server', function(source, args)
    if not Config.Debug then
        print('[TFAR DEBUG] Debug tool disabled. Set Config.Debug = true.')
        return
    end

    if source ~= 0 and Config.DebugAdminOnly == true then
        local allowed = IsPlayerAceAllowed(source, 'tfar.debug') or IsPlayerAceAllowed(source, 'admin')

        if not allowed then
            return
        end
    end

    if args[1] == 'clear' then
        TFARDebugServer.logs = {}
        print('[TFAR DEBUG] Server debug logs cleared.')
        return
    end

    if #TFARDebugServer.logs == 0 then
        print('[TFAR DEBUG] No server debug logs.')
        return
    end

    print('================ TFAR SERVER DEBUG LOGS ================')

    for _, line in ipairs(TFARDebugServer.logs) do
        print(line)
    end

    print('========================================================')
end)

AddEventHandler('playerDropped', function()
    local src = source

    if TFARDebugServer.enabledPlayers then
        TFARDebugServer.enabledPlayers[src] = nil
    end

    lastClientLogTime[src] = nil
end)