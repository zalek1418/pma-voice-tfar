-- server/radio_router.lua
-- TFAR Radio Router - Gestion des connexions radio basées sur la distance réelle
-- Architecture: TFAR = Cerveau / pma-voice = Transport audio uniquement

local RadioRouter = {}

-- Tableaux de suivi des joueurs et canaux
RadioRouter.playersInRadio = {} -- {source = {frequency = x, position = vec3, lastUpdate = timestamp}}
RadioRouter.radioChannels = {}  -- {frequency = {players = {source1, source2, ...}}}
RadioRouter.repeaterPositions = {} -- {{coords = vec3, range = number}}
RadioRouter.channelAssignments = {} -- {channelId = frequency} -- Canaux pma-voice dynamiques

-- Compteur pour générer des canaux uniques (au-delà de 10000 pour éviter les conflits)
local nextDynamicChannel = 10001

-- ============================================================
-- Utility Functions
-- ============================================================

local function GetDistance(coords1, coords2)
    if not coords1 or not coords2 then return 999999 end
    return #(vector3(coords1.x, coords1.y, coords1.z) - vector3(coords2.x, coords2.y, coords2.z))
end

local function GetRadioRange(frequency)
    -- Déterminer la portée basée sur la fréquence
    -- Bande OTAN (30-87.975) = radio_152 = 3km
    -- Bande PMC (100-150) = radio_117f = 15km
    -- Autres fréquences = 1km par défaut
    
    if frequency >= 30.0 and frequency <= 87.975 then
        return 3000.0 -- AN/PRC-152
    elseif frequency >= 100.0 and frequency <= 150.0 then
        return 15000.0 -- AN/PRC-117F
    else
        return 1000.0 -- Défaut
    end
end

local function GetEffectiveRange(frequency, position)
    local baseRange = GetRadioRange(frequency)
    
    -- Vérifier si un répéteur est à proximité (boost de portée)
    for _, repeater in ipairs(RadioRouter.repeaterPositions) do
        if repeater and repeater.coords then
            local distToRepeater = GetDistance(position, repeater.coords)
            if distToRepeater <= 100.0 then -- Dans la zone du répéteur
                return baseRange * 2 -- Double la portée
            end
        end
    end
    
    return baseRange
end

-- ============================================================
-- Core Functions - NOUVELLE ARCHITECTURE
-- TFAR calcule les groupes et assigne des canaux pma-voice dynamiques
-- ============================================================

--- Générer un canal pma-voice dynamique unique pour un groupe de fréquence
local function getOrCreateDynamicChannel(frequency)
    -- Chercher un canal existant pour cette fréquence
    for channelId, freq in pairs(RadioRouter.channelAssignments) do
        if freq == frequency then
            return channelId
        end
    end
    
    -- Créer un nouveau canal dynamique
    local channelId = nextDynamicChannel
    nextDynamicChannel = nextDynamicChannel + 1
    
    -- Reset si on dépasse la limite (éviter overflow)
    if nextDynamicChannel > 65000 then
        nextDynamicChannel = 10001
        RadioRouter.channelAssignments = {} -- Cleanup
    end
    
    RadioRouter.channelAssignments[channelId] = frequency
    return channelId
end

--- Nettoyer un canal dynamique quand il n'est plus utilisé
local function cleanupUnusedChannel(channelId)
    if RadioRouter.channelAssignments[channelId] then
        RadioRouter.channelAssignments[channelId] = nil
    end
end

--- Ajouter un joueur à un canal radio et lui assigner un canal pma-voice
function RadioRouter.addPlayerToRadio(source, frequency, position)
    if not source or not frequency or not position then return end
    
    -- Retirer le joueur de son ancien canal s'il y en a un
    if RadioRouter.playersInRadio[source] then
        RadioRouter.removePlayerFromRadio(source)
    end
    
    -- Initialiser les données du joueur
    RadioRouter.playersInRadio[source] = {
        frequency = frequency,
        position = position,
        lastUpdate = GetGameTimer()
    }
    
    -- Ajouter au canal logique
    if not RadioRouter.radioChannels[frequency] then
        RadioRouter.radioChannels[frequency] = {players = {}}
    end
    
    table.insert(RadioRouter.radioChannels[frequency].players, source)
    
    -- NOUVEAU: Assigner un canal pma-voice dynamique et notifier le client
    local channelId = getOrCreateDynamicChannel(frequency)
    TriggerClientEvent('tfar_radio:router:setChannel', source, channelId)
end

--- Retirer un joueur de la radio et mettre à jour son canal pma-voice
function RadioRouter.removePlayerFromRadio(source)
    if not source or not RadioRouter.playersInRadio[source] then return end
    
    local playerData = RadioRouter.playersInRadio[source]
    local freq = playerData.frequency
    
    -- Retirer de la liste du canal
    if RadioRouter.radioChannels[freq] then
        local players = RadioRouter.radioChannels[freq].players
        for i = 1, #players do
            if players[i] == source then
                table.remove(players, i)
                break
            end
        end
        
        -- Nettoyer le canal logique s'il est vide
        if #players == 0 then
            RadioRouter.radioChannels[freq] = nil
            
            -- NOUVEAU: Nettoyer le canal pma-voice dynamique associé
            for channelId, assignedFreq in pairs(RadioRouter.channelAssignments) do
                if assignedFreq == freq then
                    cleanupUnusedChannel(channelId)
                    break
                end
            end
        end
    end
    
    RadioRouter.playersInRadio[source] = nil
    
    -- NOUVEAU: Assigner le canal 0 (mute) au joueur qui quitte
    TriggerClientEvent('tfar_radio:router:setChannel', source, 0)
end

--- Mettre à jour la position d'un joueur
function RadioRouter.updatePlayerPosition(source, position)
    if not source or not position then return end
    
    local playerData = RadioRouter.playersInRadio[source]
    if playerData then
        playerData.position = position
        playerData.lastUpdate = GetGameTimer()
    end
end

--- Vérifier si deux joueurs peuvent s'entendre
function RadioRouter.canHearEachOther(emitter, listener)
    local emitterData = RadioRouter.playersInRadio[emitter]
    local listenerData = RadioRouter.playersInRadio[listener]
    
    -- Les deux doivent être sur la radio
    if not emitterData or not listenerData then
        return false
    end
    
    -- Doivent être sur la même fréquence
    if emitterData.frequency ~= listenerData.frequency then
        return false
    end
    
    -- Calculer la distance
    local distance = GetDistance(emitterData.position, listenerData.position)
    
    -- Obtenir la portée effective
    local effectiveRange = GetEffectiveRange(emitterData.frequency, emitterData.position)
    
    -- Vérifier si dans la portée
    return distance <= effectiveRange
end

--- Envoyer les mises à jour de connexion à tous les joueurs sur un canal
function RadioRouter.broadcastChannelUpdates(frequency)
    if not frequency or not RadioRouter.radioChannels[frequency] then return end
    
    local players = RadioRouter.radioChannels[frequency].players
    
    for _, emitter in ipairs(players) do
        for _, listener in ipairs(players) do
            if emitter ~= listener then
                local canHear = RadioRouter.canHearEachOther(emitter, listener)
                TriggerClientEvent('tfar_radio:router:updateConnection', listener, emitter, canHear)
            end
        end
    end
end

--- Mettre à jour toutes les connexions pour un émetteur spécifique
function RadioRouter.updateConnectionsForEmitter(emitter)
    local emitterData = RadioRouter.playersInRadio[emitter]
    if not emitterData then return end
    
    local freq = emitterData.frequency
    local channelData = RadioRouter.radioChannels[freq]
    if not channelData then return end
    
    for _, listener in ipairs(channelData.players) do
        if listener ~= emitter then
            local canHear = RadioRouter.canHearEachOther(emitter, listener)
            TriggerClientEvent('tfar_radio:router:updateConnection', listener, emitter, canHear)
        end
    end
end

-- ============================================================
-- Repeater Management
-- ============================================================

function RadioRouter.addRepeater(coords, range)
    if not coords then return end
    
    table.insert(RadioRouter.repeaterPositions, {
        coords = coords,
        range = range or 5000.0
    })
end

function RadioRouter.removeRepeater(coords)
    if not coords then return end
    
    for i = #RadioRouter.repeaterPositions, 1, -1 do
        local rep = RadioRouter.repeaterPositions[i]
        if rep and rep.coords then
            local dist = GetDistance(coords, rep.coords)
            if dist < 5.0 then -- Même position
                table.remove(RadioRouter.repeaterPositions, i)
                return
            end
        end
    end
end

-- ============================================================
-- Event Handlers
-- ============================================================

-- Quand un joueur rejoint un canal radio
RegisterNetEvent('tfar_radio:router:joinRadio')
AddEventHandler('tfar_radio:router:joinRadio', function(frequency)
    local source = source
    local ped = GetPlayerPed(source)
    local coords = GetEntityCoords(ped)
    
    RadioRouter.addPlayerToRadio(source, frequency, coords)
    RadioRouter.updateConnectionsForEmitter(source)
end)

-- Quand un joueur quitte la radio
RegisterNetEvent('tfar_radio:router:leaveRadio')
AddEventHandler('tfar_radio:router:leaveRadio', function()
    local source = source
    RadioRouter.removePlayerFromRadio(source)
    
    -- Notifier les autres joueurs sur tous les canaux
    for freq, channelData in pairs(RadioRouter.radioChannels) do
        for _, listener in ipairs(channelData.players) do
            TriggerClientEvent('tfar_radio:router:updateConnection', listener, source, false)
        end
    end
end)

-- Mise à jour de position
RegisterNetEvent('tfar_radio:router:updatePosition')
AddEventHandler('tfar_radio:router:updatePosition', function(coords)
    local source = source
    RadioRouter.updatePlayerPosition(source, coords)
    
    -- Mettre à jour les connexions si le joueur est sur un canal
    local playerData = RadioRouter.playersInRadio[source]
    if playerData then
        RadioRouter.updateConnectionsForEmitter(source)
    end
end)

-- Ajout de répéteur
RegisterNetEvent('tfar_radio:router:addRepeater')
AddEventHandler('tfar_radio:router:addRepeater', function(coords)
    local source = source
    -- Permission check optionnelle
    if IsPlayerAceAllowed(source, 'admin') then
        RadioRouter.addRepeater(coords, 5000.0)
    end
end)

-- ============================================================
-- Cleanup Loop - Performance optimisée
-- ============================================================
-- Cycle de mise à jour : 1000ms (compromis performance/réactivité)
-- En dessous de 500ms = risque de lag serveur avec beaucoup de joueurs
-- Au dessus de 2000ms = coupures audio saccadées

CreateThread(function()
    while true do
        Wait(1000) -- 1 seconde - bon compromis
        
        local currentTime = GetGameTimer()
        
        -- Nettoyer les joueurs inactifs depuis plus d'1 minute
        for source, data in pairs(RadioRouter.playersInRadio) do
            if currentTime - data.lastUpdate > 60000 then
                RadioRouter.removePlayerFromRadio(source)
                
                -- Notifier tous les joueurs restants que ce joueur n'est plus audible
                for freq, channelData in pairs(RadioRouter.radioChannels) do
                    for _, listener in ipairs(channelData.players) do
                        TriggerClientEvent('tfar_radio:router:updateConnection', listener, source, false)
                    end
                end
            end
        end
    end
end)

-- ============================================================
-- Player Disconnect Handler - Nettoyage immédiat
-- ============================================================
AddEventHandler('playerDropped', function()
    local source = source
    RadioRouter.removePlayerFromRadio(source)
    
    -- Notifier immédiatement tous les joueurs restants
    for freq, channelData in pairs(RadioRouter.radioChannels) do
        for _, listener in ipairs(channelData.players) do
            TriggerClientEvent('tfar_radio:router:updateConnection', listener, source, false)
        end
    end
end)

-- ============================================================
-- Exports
-- ============================================================

exports('RadioRouter', RadioRouter)
exports('CanHearEachOther', function(emitter, listener)
    return RadioRouter.canHearEachOther(emitter, listener)
end)

print('[TFAR Radio Router] Loaded - Architecture: TFAR=Cerveau / pma-voice=Transport audio')
print('[TFAR Radio Router] Real distance-based radio routing active with dynamic channel assignment')
