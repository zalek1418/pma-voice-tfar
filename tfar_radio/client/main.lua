local QBCore = exports['qb-core']:GetCoreObject()

-- ============================================================
-- State
-- ============================================================
local isRadioOpen = false
local currentRadio = 'radio_152'
local currentSlot = nil
local isRadioPowered = true
local playerJob = 'unemployed'
local isInIntercom = false
local activeRepeaters = {}
local pttSecondaryHeld = false
local isSpeakerMode = false
local currentStereoMode = 0 -- 0 = L/R Both, 1 = Left Only, 2 = Right Only
local lastSentOcclusion = -1.0

local submixLeft = nil
local submixRight = nil
local activeRadioTalkers = {}

-- Radio Router state
local radioRouterState = {
    enabled = true, -- Toujours activé en production
    connections = {}, -- {emitterServerId = canHear}
    currentFrequency = nil,
    assignedChannelId = 0 -- Canal pma-voice assigné par le serveur
}

local radioState = {
    ['radio_152'] = {
        activeChannel = 1,
        channels = { 42.0, 42.5, 43.0, 43.5, 44.0, 44.5, 45.0, 45.5 },
        secondaryFreq = 105.0,
        volume = 2
    },
    ['radio_117f'] = {
        activeChannel = 1,
        channels = { 112.0, 112.5, 113.0, 113.5, 114.0, 114.5, 115.0, 115.5 },
        secondaryFreq = 105.0,
        volume = 2
    }
}

-- ============================================================
-- Safe pma-voice helpers
-- ============================================================
local function SetRadioChannel(channel)
    -- Dans la nouvelle architecture, le client ne doit JAMAIS appeler setRadioChannel avec une fréquence
    -- Seul le serveur assigne les canaux dynamiques via tfar_radio:router:setChannel
    -- Cette fonction est maintenant un wrapper de sécurité qui ignore les appels avec des fréquences
    pcall(function()
        if type(channel) == 'number' and channel > 1000 then
            -- C'est un canal dynamique assigné par le serveur (ex: 420001, 420002, etc.)
            exports['pma-voice']:setRadioChannel(channel)
            radioRouterState.assignedChannelId = channel
        elseif channel == 0 then
            -- Canal 0 = mute radio
            exports['pma-voice']:setRadioChannel(0)
            radioRouterState.assignedChannelId = 0
        else
            -- Fréquence brute (ex: 42.5) = IGNORER dans la nouvelle architecture
            -- Le serveur doit d'abord assigner un canal dynamique
            if Config.Debug then
                print('[TFAR Router] Ignored direct frequency call:', channel, '- Waiting for server assignment')
            end
        end
    end)
end

local function SetRadioVolume(volume)
    pcall(function()
        exports['pma-voice']:setRadioVolume(volume)
    end)
end

-- ============================================================
-- Helpers
-- ============================================================
local function ClampFrequency(freq)
    freq = tonumber(freq)

    if not freq or freq ~= freq then
        return nil
    end

    freq = math.floor(freq * 1000 + 0.5) / 1000

    local minFreq = Config.MinFrequency or 30.0
    local maxFreq = Config.MaxFrequency or 999.9

    if freq < minFreq or freq > maxFreq then
        return nil
    end

    return freq
end

local function IsFrequencyAuthorized(freq, job)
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
                    if allowedJob == job then
                        isAllowed = true
                        break
                    end
                end
            elseif band.job then
                if band.job == job then
                    isAllowed = true
                end
            else
                if bandKey == job then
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

function GetCurrentPrimaryFreq()
    local st = radioState[currentRadio]

    if not st or not st.channels then
        return 0.0
    end

    local freq = st.channels[st.activeChannel]

    if type(freq) == 'number' and freq == freq then
        return freq
    end

    if Config.Radios and Config.Radios[currentRadio] then
        return Config.Radios[currentRadio].defaultFreq or 0.0
    end

    return 0.0
end

local function ClearActiveRadioTalkers()
    for serverId in pairs(activeRadioTalkers) do
        MumbleSetSubmixForServerId(serverId, -1)
    end

    activeRadioTalkers = {}
end

local function ApplyStereoSubmixToPlayer(serverId)
    if not isRadioPowered then
        MumbleSetSubmixForServerId(serverId, -1)
        return
    end

    if currentStereoMode == 1 then
        if submixLeft then
            MumbleSetSubmixForServerId(serverId, submixLeft)
        else
            MumbleSetSubmixForServerId(serverId, -1)
        end
    elseif currentStereoMode == 2 then
        if submixRight then
            MumbleSetSubmixForServerId(serverId, submixRight)
        else
            MumbleSetSubmixForServerId(serverId, -1)
        end
    else
        MumbleSetSubmixForServerId(serverId, -1)
    end
end

function SaveRadioStateToItem()
    if currentSlot and currentRadio and radioState[currentRadio] then
        TriggerServerEvent(
            'tfar_radio:server:saveItemMetadata',
            currentSlot,
            currentRadio,
            radioState[currentRadio]
        )
    end
end

local function SyncPrimaryChannel()
    if not isRadioPowered then
        SetRadioChannel(0)
        
        -- Quitter le router si on éteint la radio
        if radioRouterState.enabled then
            TriggerServerEvent('tfar_radio:router:leaveRadio')
            radioRouterState.currentFrequency = nil
        end
        return
    end

    local freq = GetCurrentPrimaryFreq()
    local authorized = IsFrequencyAuthorized(freq, playerJob)

    if authorized then
        -- NOTER: On n'appelle PLUS SetRadioChannel(freq) ici
        -- Le serveur va assigner un canal dynamique via tfar_radio:router:setChannel
        -- On notifie juste le router qu'on veut rejoindre cette fréquence
        
        -- Notifier le router qu'on rejoint ce canal (appel immédiat)
        if radioRouterState.enabled then
            TriggerServerEvent('tfar_radio:router:joinRadio', freq)
            radioRouterState.currentFrequency = freq
        else
            -- Fallback pour mode dégradé (sans router)
            SetRadioChannel(freq)
        end
    else
        SetRadioChannel(0)
        
        -- Quitter le router si fréquence non autorisée
        if radioRouterState.enabled then
            TriggerServerEvent('tfar_radio:router:leaveRadio')
            radioRouterState.currentFrequency = nil
        end
    end
end

-- ============================================================
-- Initialize playerJob on resource start
-- ============================================================
if QBCore and QBCore.Functions and QBCore.Functions.GetPlayerData then
    local pData = QBCore.Functions.GetPlayerData()
    if pData and pData.job then
        playerJob = pData.job.name or 'unemployed'
    end
end

RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function()
    local PlayerData = QBCore.Functions.GetPlayerData()
    playerJob = PlayerData.job and PlayerData.job.name or 'unemployed'
end)

RegisterNetEvent('QBCore:Client:OnJobUpdate', function(JobInfo)
    playerJob = JobInfo.name or 'unemployed'

    if isRadioPowered then
        SyncPrimaryChannel()
    end
end)

-- ============================================================
-- Toggle Radio UI
-- ============================================================
function ToggleRadio(state, radioItem, slot, info)
    if state == nil then
        isRadioOpen = not isRadioOpen
    else
        isRadioOpen = state
    end

    if radioItem and Config.Radios and Config.Radios[radioItem] then
        currentRadio = radioItem
    end

    if slot then
        currentSlot = slot
    end

    -- Load physical item metadata if available
    if info and type(info) == 'table' then
        local st = radioState[currentRadio]

        local activeChannel = math.floor(tonumber(info.activeChannel) or st.activeChannel)
        if activeChannel >= 1 and activeChannel <= 8 then
            st.activeChannel = activeChannel
        end

        if type(info.channels) == 'table' then
            local valid = true
            local channels = {}

            for i = 1, 8 do
                local freq = ClampFrequency(info.channels[i])
                if not freq then
                    valid = false
                    break
                end
                channels[i] = freq
            end

            if valid then
                st.channels = channels
            end
        end

        local secondaryFreq = ClampFrequency(info.secondaryFreq)
        if secondaryFreq then
            st.secondaryFreq = secondaryFreq
        end

        local volume = math.floor(tonumber(info.volume) or st.volume)
        if Config.VolumeLevels and Config.VolumeLevels[volume] then
            st.volume = volume
        end
    end

    local st = radioState[currentRadio]

    SetNuiFocus(isRadioOpen, isRadioOpen)

    SendNUIMessage({
        action = "openRadio",
        display = isRadioOpen,
        radio = currentRadio,
        radioData = Config.Radios[currentRadio],
        activeChannel = st.activeChannel,
        channels = st.channels,
        primaryFreq = GetCurrentPrimaryFreq(),
        secondaryFreq = st.secondaryFreq,
        volume = st.volume,
        powered = isRadioPowered,
        job = playerJob,
        intercom = isInIntercom,
        stereoMode = currentStereoMode,
        speakerMode = isSpeakerMode
    })

    if isRadioOpen then
        TriggerEvent('tfar_radio:client:playSound', 'button_click')
        SyncPrimaryChannel()
    end
end

RegisterNetEvent('tfar_radio:client:useRadio', function(radioType, slot, info)
    ToggleRadio(true, radioType, slot, info)
end)

-- ============================================================
-- NUI Callbacks
-- ============================================================
RegisterNUICallback('closeRadio', function(data, cb)
    if isRadioOpen then
        ToggleRadio(false)
    end

    ClearActiveRadioTalkers()
    cb('ok')
end)

RegisterNUICallback('togglePower', function(data, cb)
    isRadioPowered = not isRadioPowered

    if not isRadioPowered then
        SetRadioChannel(0)
        ClearActiveRadioTalkers()
        
        -- Notifier le router qu'on quitte la radio
        if radioRouterState.enabled then
            TriggerServerEvent('tfar_radio:router:leaveRadio')
            radioRouterState.currentFrequency = nil
        end
        
        TriggerEvent('tfar_radio:client:playSound', 'power_off')
    else
        SyncPrimaryChannel()
        TriggerEvent('tfar_radio:client:playSound', 'power_on')
    end

    cb({
        powered = isRadioPowered
    })
end)

RegisterNUICallback('setStereoMode', function(data, cb)
    if not isRadioOpen then
        cb('error')
        return
    end

    currentStereoMode = tonumber(data.mode) or 0

    if currentStereoMode < 0 or currentStereoMode > 2 then
        currentStereoMode = 0
    end

    TriggerEvent('tfar_radio:client:playSound', 'button_click')

    for serverId in pairs(activeRadioTalkers) do
        ApplyStereoSubmixToPlayer(serverId)
    end

    local labels = {
        [0] = "Stéréo Radio: L/R (Deux Oreilles)",
        [1] = "Stéréo Radio: Oreille Gauche Uniquement",
        [2] = "Stéréo Radio: Oreille Droite Uniquement"
    }

    QBCore.Functions.Notify(labels[currentStereoMode] or labels[0], "success")
    cb('ok')
end)

RegisterNUICallback('setPrimaryFrequency', function(data, cb)
    if not isRadioOpen then
        cb('error')
        return
    end

    local freq = ClampFrequency(data.frequency)
    if not freq then
        cb('error')
        return
    end

    local st = radioState[currentRadio]

    local activeCh = math.floor(tonumber(data.activeChannel) or st.activeChannel)
    if activeCh < 1 or activeCh > 8 then
        activeCh = st.activeChannel
    end

    local authorized, band = IsFrequencyAuthorized(freq, playerJob)
    if not authorized then
        QBCore.Functions.Notify("Fréquence cryptée réservée: " .. (band and band.label or "Cryptée"), "error")
        cb('encrypted')
        return
    end

    if st.activeChannel ~= activeCh or st.channels[activeCh] ~= freq then
        ClearActiveRadioTalkers()
    end

    st.activeChannel = activeCh
    st.channels[activeCh] = freq

    SaveRadioStateToItem()

    if isRadioPowered then
        -- NOTER: On n'appelle PLUS SetRadioChannel(freq) directement
        -- Le serveur assignera un canal dynamique via tfar_radio:router:setChannel
        if radioRouterState.enabled then
            TriggerServerEvent('tfar_radio:router:joinRadio', freq)
            radioRouterState.currentFrequency = freq
        else
            -- Fallback pour mode dégradé (sans router)
            SetRadioChannel(freq)
        end
    end

    TriggerEvent('tfar_radio:client:playSound', 'button_click')
    QBCore.Functions.Notify(("Canal C%d (Principal): %.3f MHz"):format(activeCh, freq), "success")

    cb('ok')
end)

RegisterNUICallback('setSecondaryFrequency', function(data, cb)
    if not isRadioOpen then
        cb('error')
        return
    end

    local freq = ClampFrequency(data.frequency)
    if not freq then
        cb('error')
        return
    end

    local authorized, band = IsFrequencyAuthorized(freq, playerJob)
    if not authorized then
        QBCore.Functions.Notify("Fréquence cryptée réservée: " .. (band and band.label or "Cryptée"), "error")
        cb('encrypted')
        return
    end

    radioState[currentRadio].secondaryFreq = freq
    SaveRadioStateToItem()

    TriggerEvent('tfar_radio:client:playSound', 'button_click')
    QBCore.Functions.Notify(("Canal Secondaire (ALT): %.3f MHz"):format(freq), "success")

    cb('ok')
end)

RegisterNUICallback('setVolume', function(data, cb)
    if not isRadioOpen then
        cb('error')
        return
    end

    local volIndex = math.floor(tonumber(data.volume) or 0)

    if Config.VolumeLevels and Config.VolumeLevels[volIndex] then
        radioState[currentRadio].volume = volIndex
        SaveRadioStateToItem()

        local volVal = math.floor(Config.VolumeLevels[volIndex] * 100)

        if isRadioPowered then
            SetRadioVolume(volVal)
        end

        TriggerEvent('tfar_radio:client:playSound', 'knob_turn')
        cb('ok')
    else
        cb('error')
    end
end)

RegisterNUICallback('toggleSpeakers', function(data, cb)
    if not isRadioOpen then
        cb('error')
        return
    end

    if not isRadioPowered then
        cb('error')
        return
    end

    isSpeakerMode = data.speakers == true

    TriggerEvent('tfar_radio:client:playSound', 'button_click')

    if isSpeakerMode then
        SetRadioVolume(100)
        QBCore.Functions.Notify("Haut-Parleur: ON (Volume max)", "info")
    else
        local volIndex = radioState[currentRadio].volume or 2
        local volVal = math.floor((Config.VolumeLevels[volIndex] or 0.5) * 100)
        SetRadioVolume(volVal)
        QBCore.Functions.Notify("Haut-Parleur: OFF", "info")
    end

    cb('ok')
end)

-- ============================================================
-- Stereo Audio Submix
-- ============================================================
CreateThread(function()
    Wait(1000)

    submixLeft = CreateAudioSubmix("TFAR_Stereo_Left")
    if submixLeft then
        SetAudioSubmixEffectRadioFx(submixLeft, 0)
        SetAudioSubmixEffectParamInt(submixLeft, 0, `default`, 1)
        SetAudioSubmixOutputVolumes(submixLeft, 0, 1.0, 0.0, 1.0, 0.0, 1.0, 0.0)
        AddAudioSubmixOutput(submixLeft, 0)
    end

    submixRight = CreateAudioSubmix("TFAR_Stereo_Right")
    if submixRight then
        SetAudioSubmixEffectRadioFx(submixRight, 0)
        SetAudioSubmixEffectParamInt(submixRight, 0, `default`, 1)
        SetAudioSubmixOutputVolumes(submixRight, 0, 0.0, 1.0, 0.0, 1.0, 0.0, 1.0)
        AddAudioSubmixOutput(submixRight, 0)
    end

    if submixLeft and submixRight then
        for serverId in pairs(activeRadioTalkers) do
            ApplyStereoSubmixToPlayer(serverId)
        end
    end
end)

RegisterNetEvent('pma-voice:setTalkingOnRadio', function(targetServerId, talkingState)
    if talkingState then
        activeRadioTalkers[targetServerId] = true
        
        -- Vérifier si on peut entendre cet émetteur via le router
        local canHear = radioRouterState.connections[targetServerId]
        if canHear == false then
            -- Ne pas appliquer le submix si hors portée
            MumbleSetSubmixForServerId(targetServerId, -1)
        else
            ApplyStereoSubmixToPlayer(targetServerId)
        end
    else
        activeRadioTalkers[targetServerId] = nil
        MumbleSetSubmixForServerId(targetServerId, -1)
        
        -- Nettoyer l'état du router
        if radioRouterState.connections[targetServerId] then
            radioRouterState.connections[targetServerId] = nil
        end
    end
end)

-- Event handler pour les mises à jour du radio router
RegisterNetEvent('tfar_radio:router:updateConnection', function(emitterServerId, canHear)
    radioRouterState.connections[emitterServerId] = canHear
    
    -- Si on est en train de parler avec cet émetteur, mettre à jour immédiatement
    if activeRadioTalkers[emitterServerId] then
        if canHear then
            ApplyStereoSubmixToPlayer(emitterServerId)
        else
            MumbleSetSubmixForServerId(emitterServerId, -1)
        end
    end
    
    if Config.Debug then
        print('[TFAR Router] Connection update:', emitterServerId, 'can hear:', canHear)
    end
end)

-- NOUVEL EVENT: Le serveur assigne un canal pma-voice dynamique au client
-- Architecture: TFAR (cerveau) → pma-voice (transport audio)
RegisterNetEvent('tfar_radio:router:setChannel', function(channelId)
    if not channelId or channelId < 0 then
        if Config.Debug then
            print('[TFAR Router] Invalid channel assignment:', channelId)
        end
        return
    end
    
    -- Appliquer le canal assigné par le serveur
    SetRadioChannel(channelId)
    
    if Config.Debug then
        local freqInfo = radioRouterState.currentFrequency or 'unknown'
        print('[TFAR Router] Channel assigned:', channelId, 'for frequency:', freqInfo)
    end
end)

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName ~= GetCurrentResourceName() then return end

    SetNuiFocus(false, false)
    ClearActiveRadioTalkers()
    SetRadioChannel(0)
    
    -- Notifier le serveur qu'on quitte la radio (nettoyage router)
    if radioRouterState.enabled then
        TriggerServerEvent('tfar_radio:router:leaveRadio')
    end

    if submixLeft then
        DeleteAudioSubmix(submixLeft)
        submixLeft = nil
    end

    if submixRight then
        DeleteAudioSubmix(submixRight)
        submixRight = nil
    end
end)

-- ============================================================
-- Vehicle Intercom (ICS) Loop
-- ============================================================
CreateThread(function()
    while true do
        Wait(1000)

        local ped = PlayerPedId()

        if IsPedInAnyVehicle(ped, false) then
            local veh = GetVehiclePedIsIn(ped, false)
            local class = GetVehicleClass(veh)

            if Config.ICSVehicleClasses[class] then
                if not isInIntercom then
                    isInIntercom = true
                    QBCore.Functions.Notify("Intercom Véhicule (ICS) Actif", "info")
                end
            else
                isInIntercom = false
            end
        else
            isInIntercom = false
        end
    end
end)

-- ============================================================
-- Signal Quality & Dynamic Static Noise Loop
-- ============================================================
CreateThread(function()
    while true do
        Wait(1000)

        if isRadioPowered and GetCurrentPrimaryFreq() > 0 then
            local ped = PlayerPedId()
            local coords = GetEntityCoords(ped)

            -- Mettre à jour la position pour le router toutes les 5 secondes
            if radioRouterState.enabled and radioRouterState.currentFrequency then
                TriggerServerEvent('tfar_radio:router:updatePosition', coords)
            end

            -- Terrain raycast
            local skyCoords = coords + vector3(0.0, 0.0, 200.0)
            local ray = StartShapeTestRay(
                coords.x, coords.y, coords.z + 1.0,
                skyCoords.x, skyCoords.y, skyCoords.z,
                1 | 8 | 256,
                ped,
                0
            )

            local _, hit, hitCoords = GetShapeTestResult(ray)

            local nearRepeater = false
            for _, rep in ipairs(activeRepeaters) do
                if rep and rep.coords then
                    local repCoords = vector3(rep.coords.x + 0.0, rep.coords.y + 0.0, rep.coords.z + 0.0)
                    if #(coords - repCoords) <= Config.RepeaterBoostRange then
                        nearRepeater = true
                        break
                    end
                end
            end

            local occlusionFactor = 0.0
            if hit == 1 and hitCoords and not nearRepeater then
                local dist = math.abs(hitCoords.z - coords.z)
                occlusionFactor = math.max(0.0, 1.0 - (dist / 50.0))
            end

            local maxDistanceNoise = 0.0
            local maxRange = (Config.Radios[currentRadio] and Config.Radios[currentRadio].range) or 3000.0

            if nearRepeater then
                maxRange = maxRange + Config.RepeaterBoostRange
            end

            local hasTalkers = false

            for serverId in pairs(activeRadioTalkers) do
                hasTalkers = true

                local talkerPed = GetPlayerPed(GetPlayerFromServerId(serverId))
                if talkerPed and talkerPed ~= 0 then
                    local talkerCoords = GetEntityCoords(talkerPed)
                    local dist = #(coords - talkerCoords)

                    if dist > (maxRange * 0.5) then
                        local noiseRatio = (dist - (maxRange * 0.5)) / (maxRange * 0.5)
                        maxDistanceNoise = math.max(maxDistanceNoise, math.min(1.0, noiseRatio))
                    end
                end
            end

            local totalNoise = 0.0
            if hasTalkers then
                totalNoise = math.min(1.0, math.max(occlusionFactor, maxDistanceNoise))
            end

            if math.abs(totalNoise - lastSentOcclusion) > 0.05 then
                lastSentOcclusion = totalNoise

                SendNUIMessage({
                    action = "updateSignalOcclusion",
                    occlusion = totalNoise
                })
            end
        else
            if lastSentOcclusion ~= 0.0 then
                lastSentOcclusion = 0.0

                SendNUIMessage({
                    action = "updateSignalOcclusion",
                    occlusion = 0.0
                })
            end
            
            -- Quitter le router si radio éteinte
            if radioRouterState.enabled and radioRouterState.currentFrequency then
                TriggerServerEvent('tfar_radio:router:leaveRadio')
                radioRouterState.currentFrequency = nil
            end
        end
    end
end)

-- ============================================================
-- Secondary PTT
-- ============================================================
RegisterCommand('+tfar_alt_ptt', function()
    if not isRadioPowered then return end

    local secFreq = ClampFrequency(radioState[currentRadio].secondaryFreq)
    if not secFreq or secFreq <= 0 then return end

    local authorized = IsFrequencyAuthorized(secFreq, playerJob)
    if not authorized then return end

    if pttSecondaryHeld then return end

    pttSecondaryHeld = true
    
    -- NOTER: On n'appelle PLUS SetRadioChannel(secFreq) directement
    -- Le serveur assignera un canal dynamique pour la fréquence secondaire
    if radioRouterState.enabled then
        TriggerServerEvent('tfar_radio:router:joinRadio', secFreq)
        radioRouterState.currentFrequency = secFreq
    else
        -- Fallback pour mode dégradé (sans router)
        SetRadioChannel(secFreq)
    end

    TriggerEvent('tfar_radio:client:playSound', 'mic_click_start')
end, false)

RegisterCommand('-tfar_alt_ptt', function()
    if not pttSecondaryHeld then return end

    pttSecondaryHeld = false

    -- Revenir au canal primaire et notifier le router
    if isRadioPowered then
        SyncPrimaryChannel()
    else
        SetRadioChannel(0)
        
        -- Quitter le router si on éteint la radio
        if radioRouterState.enabled then
            TriggerServerEvent('tfar_radio:router:leaveRadio')
            radioRouterState.currentFrequency = nil
        end
    end

    TriggerEvent('tfar_radio:client:playSound', 'mic_click_end')
end, false)

RegisterKeyMapping('+tfar_alt_ptt', 'PTT Radio TFAR (Canal Secondaire ALT)', 'keyboard', Config.AltRadioKey)

-- ============================================================
-- Audio Events
-- ============================================================
RegisterNetEvent('tfar_radio:client:playSound', function(soundName)
    if Config.Sounds and Config.Sounds[soundName] then
        SendNUIMessage({
            action = "playSound",
            sound = Config.Sounds[soundName]
        })
    end
end)

RegisterNetEvent('pma-voice:radioUnmuted', function()
    TriggerEvent('tfar_radio:client:playSound', 'mic_click_start')
end)

RegisterNetEvent('pma-voice:radioMuted', function()
    TriggerEvent('tfar_radio:client:playSound', 'mic_click_end')
end)

-- ============================================================
-- Repeater Antenna Support
-- ============================================================
RegisterNetEvent('tfar_radio:client:updateRepeaters', function(reps)
    if type(reps) == 'table' then
        activeRepeaters = reps
    else
        activeRepeaters = {}
    end
end)

-- ============================================================
-- Open Radio Keybinding
-- ============================================================
local function GetFirstOwnedRadio()
    local PlayerData = QBCore.Functions.GetPlayerData()

    if not PlayerData or not PlayerData.items then
        return nil
    end

    for slot, item in pairs(PlayerData.items) do
        if item and (item.name == 'radio_152' or item.name == 'radio_117f') then
            return item.name, slot, item.info
        end
    end

    return nil
end

RegisterCommand('tfar_radio', function()
    if isRadioOpen then
        ToggleRadio(false)
        return
    end

    local radioType, slot, info = GetFirstOwnedRadio()

    if not radioType then
        QBCore.Functions.Notify("Vous n'avez pas de radio sur vous.", "error")
        return
    end

    ToggleRadio(true, radioType, slot, info)
end, false)

RegisterKeyMapping('tfar_radio', 'Ouvrir Radio TFAR', 'keyboard', Config.RadioKey)

-- ============================================================
-- TFAR DEBUG BRIDGE
-- ============================================================
TFAR_DEBUG_STATE = function()
    local talkers = 0

    if type(activeRadioTalkers) == 'table' then
        for _ in pairs(activeRadioTalkers) do
            talkers = talkers + 1
        end
    end

    local st = radioState[currentRadio] or {}

    return {
        isRadioOpen = isRadioOpen,
        currentRadio = currentRadio,
        currentSlot = currentSlot,
        isRadioPowered = isRadioPowered,
        playerJob = playerJob,
        isSpeakerMode = isSpeakerMode,
        stereoMode = currentStereoMode,
        primaryFreq = GetCurrentPrimaryFreq(),
        secondaryFreq = st.secondaryFreq,
        activeChannel = st.activeChannel,
        activeRepeaters = activeRepeaters and #activeRepeaters or 0,
        activeTalkers = talkers
    }
end