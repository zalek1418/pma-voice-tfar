-- ============================================================
-- TFAR Debug Tool - Client
-- ============================================================

if not Config then
    Config = {}
end

if Config.Debug == nil then
    Config.Debug = false
end

TFARDebug = TFARDebug or {}
TFARDebug.enabled = false
TFARDebug.logs = {}

local MAX_LOGS = 120

-- ============================================================
-- Safe time helper for FiveM client
-- ============================================================
local debugStartTime = GetGameTimer and GetGameTimer() or 0

local function timestamp()
    local now = GetGameTimer and GetGameTimer() or 0
    local elapsed = math.max(0, now - debugStartTime)

    local totalSeconds = math.floor(elapsed / 1000)
    local hours = math.floor(totalSeconds / 3600)
    local minutes = math.floor((totalSeconds % 3600) / 60)
    local seconds = totalSeconds % 60

    return string.format('%02d:%02d:%02d', hours, minutes, seconds)
end

local function push(level, msg)
    local line = ('[%s][%s] %s'):format(timestamp(), level, tostring(msg))

    table.insert(TFARDebug.logs, line)

    if #TFARDebug.logs > MAX_LOGS then
        table.remove(TFARDebug.logs, 1)
    end

    if Config.Debug then
        if level == 'ERROR' then
            print(('^1[TFAR DEBUG]^0 %s'):format(line))
        elseif level == 'WARN' then
            print(('^3[TFAR DEBUG]^0 %s'):format(line))
        else
            print(('^2[TFAR DEBUG]^0 %s'):format(line))
        end
    end
end

function TFARDebug.Log(msg)
    push('INFO', msg)
end

function TFARDebug.Warn(msg)
    push('WARN', msg)
end

function TFARDebug.Error(msg)
    push('ERROR', msg)

    pcall(function()
        TriggerServerEvent('tfar_debug:server:log', 'ERROR', msg)
    end)
end

local function ShortenText(text, max)
    text = tostring(text)
    max = max or 85

    if #text > max then
        return text:sub(1, max - 3) .. '...'
    end

    return text
end

local function DrawText2D(x, y, scale, text, r, g, b, a)
    SetTextFont(0)
    SetTextProportional(1)
    SetTextScale(scale, scale)
    SetTextColour(r, g, b, a)
    SetTextDropShadow()
    SetTextOutline()
    SetTextEntry('STRING')
    AddTextComponentString(text)
    DrawText(x, y)
end

local function GetTFARState()
    if type(TFAR_DEBUG_STATE) ~= 'function' then
        return nil
    end

    local ok, result = pcall(TFAR_DEBUG_STATE)

    if ok and type(result) == 'table' then
        return result
    end

    return nil
end

local function DrawOverlay()
    DrawRect(0.165, 0.245, 0.31, 0.44, 0, 0, 0, 165)

    local y = 0.045

    DrawText2D(0.020, y, 0.38, 'TFAR DEBUG TOOL', 0, 255, 170, 255)
    y = y + 0.020

    local state = GetTFARState()

    if state then
        DrawText2D(0.020, y, 0.30, ('Radio: %s'):format(tostring(state.currentRadio or 'unknown')), 255, 255, 255, 230)
        y = y + 0.016

        DrawText2D(0.020, y, 0.30, ('Open: %s | Power: %s'):format(tostring(state.isRadioOpen), tostring(state.isRadioPowered)), 255, 255, 255, 230)
        y = y + 0.016

        DrawText2D(0.020, y, 0.30, ('Primary: %s'):format(tostring(state.primaryFreq)), 255, 255, 255, 230)
        y = y + 0.016

        DrawText2D(0.020, y, 0.30, ('Secondary: %s'):format(tostring(state.secondaryFreq)), 255, 255, 255, 230)
        y = y + 0.016

        DrawText2D(0.020, y, 0.30, ('Job: %s'):format(tostring(state.playerJob)), 255, 255, 255, 230)
        y = y + 0.016

        DrawText2D(0.020, y, 0.30, ('Repeaters: %s | Talkers: %s'):format(tostring(state.activeRepeaters or 0), tostring(state.activeTalkers or 0)), 255, 255, 255, 230)
        y = y + 0.020
    else
        DrawText2D(0.020, y, 0.30, 'TFAR state bridge missing.', 255, 120, 120, 230)
        y = y + 0.016
        DrawText2D(0.020, y, 0.28, 'Add TFAR_DEBUG_STATE at bottom of client/main.lua', 255, 120, 120, 230)
        y = y + 0.020
    end

    DrawText2D(0.020, y, 0.32, 'Logs:', 0, 255, 170, 230)
    y = y + 0.016

    local startIndex = math.max(1, #TFARDebug.logs - 9)

    for i = startIndex, #TFARDebug.logs do
        local line = ShortenText(TFARDebug.logs[i], 90)
        DrawText2D(0.020, y, 0.26, line, 255, 255, 255, 220)
        y = y + 0.014
    end
end

local function Check(name, ok)
    if ok then
        push('OK', name)
    else
        push('FAIL', name)
    end
end

local function RunDiagnostics()
    push('INFO', 'Starting TFAR diagnostics...')

    Check('Config loaded', Config ~= nil)
    Check('Config.Debug enabled', Config and Config.Debug == true)

    Check('qb-core started', GetResourceState('qb-core') == 'started')
    Check('pma-voice started', GetResourceState('pma-voice') == 'started')
    Check('tfar_radio started', GetResourceState(GetCurrentResourceName()) == 'started')

    local okQ, QBCore = pcall(function()
        return exports['qb-core']:GetCoreObject()
    end)

    Check('QBCore export accessible', okQ and QBCore ~= nil)

    if okQ and QBCore then
        Check('QBCore.Shared exists', QBCore.Shared ~= nil)

        if QBCore.Shared and QBCore.Shared.Items then
            Check('Item radio_152 exists', QBCore.Shared.Items['radio_152'] ~= nil)
            Check('Item radio_117f exists', QBCore.Shared.Items['radio_117f'] ~= nil)
            Check('Item radio_repeater exists', QBCore.Shared.Items['radio_repeater'] ~= nil)
        else
            push('WARN', 'QBCore.Shared.Items not accessible.')
        end
    end

    local okPma = pcall(function()
        local exp = exports['pma-voice']
        return exp ~= nil
    end)

    Check('pma-voice export accessible', okPma)

    local okRadioChannel = pcall(function()
        local exp = exports['pma-voice']
        return type(exp.setRadioChannel) == 'function'
    end)

    Check('pma-voice:setRadioChannel accessible', okRadioChannel)

    if Config and Config.Radios then
        Check('Config.Radios.radio_152 exists', Config.Radios['radio_152'] ~= nil)
        Check('Config.Radios.radio_117f exists', Config.Radios['radio_117f'] ~= nil)
    else
        push('FAIL', 'Config.Radios missing.')
    end

    if Config and Config.EncryptedBands then
        Check('Config.EncryptedBands exists', true)
    else
        push('WARN', 'Config.EncryptedBands missing.')
    end

    if type(TFAR_DEBUG_STATE) == 'function' then
        Check('TFAR client state bridge installed', true)
    else
        push('WARN', 'TFAR_DEBUG_STATE missing. Add bridge to client/main.lua.')
    end

    push('INFO', 'Diagnostics complete.')
end

local function SendReport()
    local state = GetTFARState()

    pcall(function()
        TriggerServerEvent('tfar_debug:server:saveClientReport', TFARDebug.logs, state)
    end)

    push('INFO', 'Debug report sent to server.')
end

RegisterCommand('tfar_debug', function(source, args)
    if not Config.Debug then
        push('WARN', 'Debug tool disabled. Set Config.Debug = true.')
        return
    end

    local sub = args[1]

    if sub == 'on' then
        TFARDebug.enabled = true
        push('INFO', 'Debug overlay enabled.')
    elseif sub == 'off' then
        TFARDebug.enabled = false
        push('INFO', 'Debug overlay disabled.')
    elseif sub == 'test' then
        RunDiagnostics()
    elseif sub == 'report' then
        SendReport()
    elseif sub == 'clear' then
        TFARDebug.logs = {}
        push('INFO', 'Debug logs cleared.')
    else
        TriggerServerEvent('tfar_debug:server:requestToggle')
    end
end, false)

RegisterNetEvent('tfar_debug:client:setEnabled', function(state)
    TFARDebug.enabled = state == true
    push('INFO', 'Debug overlay state: ' .. tostring(TFARDebug.enabled))
end)

-- Capture JavaScript errors from NUI
RegisterNUICallback('tfar_js_error', function(data, cb)
    if not Config.Debug then
        cb('ok')
        return
    end

    local errorType = data and data.type or 'error'
    local payload = data and data.payload or {}

    local message = payload.message or payload.reason or 'Unknown NUI error'

    TFARDebug.Error(('NUI %s: %s'):format(errorType, message))

    cb('ok')
end)

CreateThread(function()
    while true do
        Wait(0)

        if Config.Debug and TFARDebug.enabled then
            DrawOverlay()
        end
    end
end)