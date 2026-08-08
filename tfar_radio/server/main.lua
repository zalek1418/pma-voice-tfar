local QBCore = exports['qb-core']:GetCoreObject()

-- Charger le radio router pour la gestion des distances réelles
require 'radio_router'

local repeaters = {}
local lastSaveTime = {}
local repeaterCooldowns = {}
local pendingDeployments = {}

local REPEATER_SAVE_FILE = 'repeaters.json'

-- ============================================================
-- Utility
-- ============================================================
local function NowMs()
    if type(GetGameTimer) == 'function' then
        return GetGameTimer()
    end

    return math.floor(os.time() * 1000)
end

local function NormalizeCoords(coords)
    if type(coords) == 'vector3' then
        return {
            x = coords.x + 0.0,
            y = coords.y + 0.0,
            z = coords.z + 0.0
        }
    end

    if type(coords) == 'table' then
        local x = tonumber(coords.x)
        local y = tonumber(coords.y)
        local z = tonumber(coords.z)

        if x and y and z and x == x and y == y and z == z then
            return {
                x = x,
                y = y,
                z = z
            }
        end
    end

    return nil
end

local function VectorFromTable(t)
    return vector3(t.x + 0.0, t.y + 0.0, t.z + 0.0)
end

local function GetPlayerCoords(src)
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 then
        return nil
    end

    local coords = GetEntityCoords(ped)
    if not coords then
        return nil
    end

    return coords
end

-- ============================================================
-- Repeater persistence
-- ============================================================
local function LoadRepeaters()
    local ok, data = pcall(function()
        return LoadResourceFile(GetCurrentResourceName(), REPEATER_SAVE_FILE)
    end)

    if ok and data and data ~= '' then
        local decodeOk, decoded = pcall(json.decode, data)

        if decodeOk and type(decoded) == 'table' then
            repeaters = decoded
        end
    end
end

local function SaveRepeaters()
    pcall(function()
        SaveResourceFile(
            GetCurrentResourceName(),
            REPEATER_SAVE_FILE,
            json.encode(repeaters)
        )
    end)
end

LoadRepeaters()

CreateThread(function()
    while true do
        Wait(60000)

        local now = os.time()
        local lifetime = Config.RepeaterLifetime or 3600
        local changed = false

        for i = #repeaters, 1, -1 do
            local rep = repeaters[i]

            if not rep or not rep.time or (now - rep.time) > lifetime then
                table.remove(repeaters, i)
                changed = true
            end
        end

        if changed then
            SaveRepeaters()
            TriggerClientEvent('tfar_radio:client:updateRepeaters', -1, repeaters)
        end
    end
end)

-- ============================================================
-- Frequency Authorization & Sanitization Helpers
-- ============================================================
local function GetDefaultFrequency(radioType)
    if Config.Radios and Config.Radios[radioType] and Config.Radios[radioType].defaultFreq then
        return Config.Radios[radioType].defaultFreq
    end

    return 42.0
end

local function IsFrequencyAuthorized(freq, playerJob)
    if not Config.EncryptedBands or not freq then
        return true, nil
    end

    if type(freq) ~= 'number' or freq ~= freq then
        return false, nil
    end

    for bandKey, band in pairs(Config.EncryptedBands) do
        if freq >= band.min and freq <= band.max then
            local isAllowed = false

            if band.jobs and type(band.jobs) == 'table' then
                for _, allowedJob in ipairs(band.jobs) do
                    if allowedJob == playerJob then
                        isAllowed = true
                        break
                    end
                end
            elseif band.job then
                if band.job == playerJob then
                    isAllowed = true
                end
            else
                if bandKey == playerJob then
                    isAllowed = true
                end
            end

            if not isAllowed then
                return false, band
            end
        end
    end

    return true, nil
end

local function SanitizeFrequency(freq, radioType, playerJob)
    local defaultFreq = GetDefaultFrequency(radioType)
    local minFreq = Config.MinFrequency or 30.0
    local maxFreq = Config.MaxFrequency or 999.9

    if type(freq) ~= 'number' or freq ~= freq then
        local numericFreq = tonumber(freq)

        if not numericFreq or numericFreq ~= numericFreq then
            return minFreq, true
        end

        freq = numericFreq
    end

    local numericFreq = math.floor(freq * 1000 + 0.5) / 1000

    numericFreq = math.max(minFreq, math.min(maxFreq, numericFreq))

    local authorized, band = IsFrequencyAuthorized(numericFreq, playerJob)
    if not authorized then
        local fallback = (band and band.defaultFreq) or defaultFreq

        if not IsFrequencyAuthorized(fallback, playerJob) then
            fallback = 88.0
        end

        return fallback, true
    end

    return numericFreq, false
end

local knownRadioFields = {
    activeChannel = true,
    channels = true,
    secondaryFreq = true,
    volume = true
}

local function SanitizeRadioData(radioType, rawData, playerJob)
    local sanitized = {}
    local defaultFreq = GetDefaultFrequency(radioType)
    local hasViolation = false

    if type(rawData) ~= 'table' then
        rawData = {}
        hasViolation = true
    end

    -- Preserve non-radio metadata only
    for k, v in pairs(rawData) do
        if not knownRadioFields[k] then
            sanitized[k] = v
        end
    end

    -- Active Channel
    local activeCh = tonumber(rawData.activeChannel)
    if not activeCh or activeCh ~= activeCh then
        activeCh = 1
        hasViolation = true
    else
        activeCh = math.floor(activeCh)

        if activeCh < 1 or activeCh > 8 then
            activeCh = 1
            hasViolation = true
        end
    end

    sanitized.activeChannel = activeCh

    -- Channels
    sanitized.channels = {}

    local rawChannels = rawData.channels
    if type(rawChannels) ~= 'table' then
        rawChannels = {}
        hasViolation = true
    else
        local count = 0
        for _ in pairs(rawChannels) do
            count = count + 1
        end

        if #rawChannels ~= 8 or count ~= 8 then
            hasViolation = true
        end
    end

    for i = 1, 8 do
        local rawFreq = rawChannels[i]

        if rawFreq == nil then
            rawFreq = defaultFreq + ((i - 1) * 0.5)
            hasViolation = true
        end

        local freq, freqViolation = SanitizeFrequency(rawFreq, radioType, playerJob)
        if freqViolation then
            hasViolation = true
        end

        sanitized.channels[i] = freq
    end

    -- Secondary Frequency
    local rawSec = rawData.secondaryFreq
    if rawSec == nil then
        rawSec = defaultFreq
        hasViolation = true
    end

    local secFreq, secViolation = SanitizeFrequency(rawSec, radioType, playerJob)
    if secViolation then
        hasViolation = true
    end

    sanitized.secondaryFreq = secFreq

    -- Volume
    local volIndex = tonumber(rawData.volume)
    if not volIndex or volIndex ~= volIndex then
        volIndex = 2
        hasViolation = true
    else
        volIndex = math.floor(volIndex)

        if not Config.VolumeLevels or not Config.VolumeLevels[volIndex] then
            volIndex = 2
            hasViolation = true
        end
    end

    sanitized.volume = volIndex

    return sanitized, hasViolation
end

-- ============================================================
-- Usable Items
-- ============================================================
QBCore.Functions.CreateUseableItem('radio_152', function(source, item)
    local Player = QBCore.Functions.GetPlayer(source)
    if not Player then return end

    local playerJob = Player.PlayerData and Player.PlayerData.job and Player.PlayerData.job.name or 'unemployed'
    local info = item.info or {}

    local sanitizedInfo, wasSanitized = SanitizeRadioData('radio_152', info, playerJob)

    if wasSanitized or not item.info or not item.info.channels then
        item.info = sanitizedInfo
        Player.PlayerData.items[item.slot] = item
        Player.Functions.SetInventory(Player.PlayerData.items, true)
    end

    TriggerClientEvent('tfar_radio:client:useRadio', source, 'radio_152', item.slot, item.info)
end)

QBCore.Functions.CreateUseableItem('radio_117f', function(source, item)
    local Player = QBCore.Functions.GetPlayer(source)
    if not Player then return end

    local playerJob = Player.PlayerData and Player.PlayerData.job and Player.PlayerData.job.name or 'unemployed'
    local info = item.info or {}

    local sanitizedInfo, wasSanitized = SanitizeRadioData('radio_117f', info, playerJob)

    if wasSanitized or not item.info or not item.info.channels then
        item.info = sanitizedInfo
        Player.PlayerData.items[item.slot] = item
        Player.Functions.SetInventory(Player.PlayerData.items, true)
    end

    TriggerClientEvent('tfar_radio:client:useRadio', source, 'radio_117f', item.slot, item.info)
end)

-- IMPORTANT:
-- Do NOT remove the repeater item here.
-- The item must only be removed after final server validation.
QBCore.Functions.CreateUseableItem('radio_repeater', function(source, item)
    TriggerClientEvent('tfar_radio:client:deployRepeater', source)
end)

-- ============================================================
-- Save Item Metadata
-- ============================================================
RegisterNetEvent('tfar_radio:server:saveItemMetadata', function(slot, radioType, radioData)
    local src = source
    local Player = QBCore.Functions.GetPlayer(src)

    if not Player then return end

    -- Rate limiting
    local currentTime = NowMs()
    local cooldown = Config.MetadataSaveCooldown or 1000

    if lastSaveTime[src] and (currentTime - lastSaveTime[src]) < cooldown then
        return
    end

    lastSaveTime[src] = currentTime

    -- Basic validation
    if type(slot) ~= 'number' or slot <= 0 then return end
    if type(radioType) ~= 'string' or (radioType ~= 'radio_152' and radioType ~= 'radio_117f') then return end
    if type(radioData) ~= 'table' then return end

    -- Item validation
    local item = Player.Functions.GetItemBySlot(slot)
    if not item or item.name ~= radioType then
        return
    end

    local playerJob = Player.PlayerData and Player.PlayerData.job and Player.PlayerData.job.name or 'unemployed'

    -- Secondary frequency authorization
    if radioData.secondaryFreq ~= nil then
        local secNum = tonumber(radioData.secondaryFreq)

        if not secNum or secNum ~= secNum then
            TriggerClientEvent('QBCore:Notify', src, "Données radio invalides.", "error")
            return
        end

        local authorized = IsFrequencyAuthorized(secNum, playerJob)
        if not authorized then
            TriggerClientEvent('QBCore:Notify', src, "Fréquence cryptée non autorisée pour votre fonction.", "error")
            print(('[TFAR Security] Player %s attempted to save unauthorized secondary frequency: %s'):format(src, secNum))
            return
        end
    end

    -- Primary channels authorization
    if type(radioData.channels) == 'table' then
        for i = 1, 8 do
            if radioData.channels[i] ~= nil then
                local chNum = tonumber(radioData.channels[i])

                if not chNum or chNum ~= chNum then
                    TriggerClientEvent('QBCore:Notify', src, "Données radio invalides.", "error")
                    return
                end

                local authorized = IsFrequencyAuthorized(chNum, playerJob)
                if not authorized then
                    TriggerClientEvent('QBCore:Notify', src, "Fréquence cryptée non autorisée pour votre fonction.", "error")
                    print(('[TFAR Security] Player %s attempted to save unauthorized channel frequency: %s'):format(src, chNum))
                    return
                end
            end
        end
    end

    -- Merge existing non-radio metadata + known radio fields only
    local mergedData = {}

    if type(item.info) == 'table' then
        for k, v in pairs(item.info) do
            if not knownRadioFields[k] then
                mergedData[k] = v
            end
        end
    end

    mergedData.activeChannel = radioData.activeChannel
    mergedData.channels = radioData.channels
    mergedData.secondaryFreq = radioData.secondaryFreq
    mergedData.volume = radioData.volume

    local sanitizedData = SanitizeRadioData(radioType, mergedData, playerJob)

    item.info = sanitizedData
    Player.PlayerData.items[slot] = item
    Player.Functions.SetInventory(Player.PlayerData.items, true)
    
    -- Notifier le router que le joueur a changé de fréquence
    local ped = GetPlayerPed(src)
    local coords = GetEntityCoords(ped)
    TriggerEvent('tfar_radio:router:updatePosition', coords)
end)

AddEventHandler('playerDropped', function()
    local src = source

    lastSaveTime[src] = nil
    repeaterCooldowns[src] = nil
    pendingDeployments[src] = nil
    
    -- Le router gère déjà le nettoyage dans radio_router.lua
    -- Cette section est conservée pour les autres nettoyages spécifiques à main.lua
end)

-- ============================================================
-- Repeater Deployment
-- ============================================================
local function GetPlayerCitizenId(Player)
    if Player and Player.PlayerData and Player.PlayerData.citizenid then
        return Player.PlayerData.citizenid
    end

    return nil
end

local function CountPlayerRepeaters(citizenid)
    if not citizenid then
        return 0
    end

    local count = 0

    for _, rep in ipairs(repeaters) do
        if rep.owner == citizenid then
            count = count + 1
        end
    end

    return count
end

RegisterNetEvent('tfar_radio:server:requestDeployRepeater', function(coords)
    local src = source
    local Player = QBCore.Functions.GetPlayer(src)

    if not Player then return end

    local normalizedCoords = NormalizeCoords(coords)
    if not normalizedCoords then return end

    local citizenid = GetPlayerCitizenId(Player)
    if not citizenid then return end

    -- Cooldown
    local currentTime = os.time()
    local cooldown = Config.RepeaterCooldown or 30

    if repeaterCooldowns[src] and (currentTime - repeaterCooldowns[src]) < cooldown then
        TriggerClientEvent('QBCore:Notify', src, 'Déploiement trop rapide.', 'error')
        return
    end

    -- Item possession
    local item = Player.Functions.GetItemByName('radio_repeater')
    if not item or item.amount < 1 then
        TriggerClientEvent('QBCore:Notify', src, "Vous n'avez pas d'Antenne Relais.", 'error')
        return
    end

    -- Global limit
    local maxGlobalRepeaters = Config.MaxGlobalRepeaters or 10
    if #repeaters >= maxGlobalRepeaters then
        TriggerClientEvent('QBCore:Notify', src, "Limite globale d'antennes atteinte.", 'error')
        return
    end

    -- Per-player limit
    local maxPlayerRepeaters = Config.MaxPlayerRepeaters or 2
    local playerReps = CountPlayerRepeaters(citizenid)

    if playerReps >= maxPlayerRepeaters then
        TriggerClientEvent('QBCore:Notify', src, "Vous avez atteint votre limite d'antennes.", 'error')
        return
    end

    -- Distance validation
    local playerCoords = GetPlayerCoords(src)
    if not playerCoords then
        return
    end

    local dist = #(VectorFromTable(normalizedCoords) - playerCoords)
    if dist > 5.0 then
        return
    end

    -- Create deployment token
    local token = ('%s-%s-%s'):format(src, os.time(), math.random(100000, 999999))
    local timeout = Config.RepeaterDeployTimeout or 20

    pendingDeployments[src] = {
        token = token,
        coords = normalizedCoords,
        expires = os.time() + timeout
    }

    repeaterCooldowns[src] = currentTime

    TriggerClientEvent('tfar_radio:client:startRepeaterDeployment', src, normalizedCoords, token)
end)

RegisterNetEvent('tfar_radio:server:confirmDeployRepeater', function(coords, token)
    local src = source
    local Player = QBCore.Functions.GetPlayer(src)

    if not Player then return end

    local pending = pendingDeployments[src]
    if not pending then return end

    if pending.token ~= token then
        pendingDeployments[src] = nil
        return
    end

    if os.time() > pending.expires then
        pendingDeployments[src] = nil
        return
    end

    local normalizedCoords = NormalizeCoords(coords) or pending.coords

    -- Ensure confirmed coords are close to requested coords
    if #(VectorFromTable(normalizedCoords) - VectorFromTable(pending.coords)) > 2.5 then
        pendingDeployments[src] = nil
        return
    end

    -- Revalidate distance
    local playerCoords = GetPlayerCoords(src)
    if not playerCoords then
        pendingDeployments[src] = nil
        return
    end

    if #(VectorFromTable(normalizedCoords) - playerCoords) > 5.0 then
        pendingDeployments[src] = nil
        return
    end

    -- Revalidate item
    local item = Player.Functions.GetItemByName('radio_repeater')
    if not item or item.amount < 1 then
        TriggerClientEvent('QBCore:Notify', src, "Vous n'avez pas d'Antenne Relais.", 'error')
        pendingDeployments[src] = nil
        return
    end

    local citizenid = GetPlayerCitizenId(Player)
    if not citizenid then
        pendingDeployments[src] = nil
        return
    end

    -- Revalidate limits
    local maxGlobalRepeaters = Config.MaxGlobalRepeaters or 10
    if #repeaters >= maxGlobalRepeaters then
        TriggerClientEvent('QBCore:Notify', src, "Limite globale d'antennes atteinte.", 'error')
        pendingDeployments[src] = nil
        return
    end

    local maxPlayerRepeaters = Config.MaxPlayerRepeaters or 2
    local playerReps = CountPlayerRepeaters(citizenid)

    if playerReps >= maxPlayerRepeaters then
        TriggerClientEvent('QBCore:Notify', src, "Vous avez atteint votre limite d'antennes.", 'error')
        pendingDeployments[src] = nil
        return
    end

    -- Remove item only now
    Player.Functions.RemoveItem('radio_repeater', 1)

    if QBCore.Shared and QBCore.Shared.Items and QBCore.Shared.Items['radio_repeater'] then
        TriggerClientEvent('inventory:client:ItemBox', src, QBCore.Shared.Items['radio_repeater'], 'remove')
    end

    table.insert(repeaters, {
        coords = normalizedCoords,
        owner = citizenid,
        time = os.time()
    })

    pendingDeployments[src] = nil

    SaveRepeaters()

    TriggerClientEvent('tfar_radio:client:updateRepeaters', -1, repeaters)
    TriggerClientEvent('tfar_radio:client:spawnRepeaterProp', -1, normalizedCoords)
    TriggerClientEvent('QBCore:Notify', src, "Antenne Relais TFAR Déployée !", "success")
end)

RegisterNetEvent('tfar_radio:server:cancelDeployRepeater', function(token)
    local src = source
    local pending = pendingDeployments[src]

    if pending and pending.token == token then
        pendingDeployments[src] = nil
    end
end)

RegisterNetEvent('QBCore:Server:PlayerLoaded', function()
    TriggerClientEvent('tfar_radio:client:updateRepeaters', source, repeaters)

    for _, rep in ipairs(repeaters) do
        TriggerClientEvent('tfar_radio:client:spawnRepeaterProp', source, rep.coords)
    end
end)

print("[TFAR Radio Advanced] Server loaded — QBCore Item Metadata Storage & Security Validation Active!")

-- ============================================================
-- TFAR DEBUG SERVER BRIDGE
-- ============================================================
TFAR_DEBUG_SERVER_STATE = function()
    local function countTable(t)
        local n = 0

        if type(t) == 'table' then
            for _ in pairs(t) do
                n = n + 1
            end
        end

        return n
    end

    return {
        repeaters = repeaters and #repeaters or 0,
        lastSaveTimeEntries = countTable(lastSaveTime),
        repeaterCooldownEntries = countTable(repeaterCooldowns),
        pendingDeployments = pendingDeployments and countTable(pendingDeployments) or 0
    }
end