-- TFAR Repeater Client Module
local QBCore = exports['qb-core']:GetCoreObject()

local spawnedRepeaterProps = {}

local function DeleteAllRepeaterProps()
    for _, prop in ipairs(spawnedRepeaterProps) do
        if DoesEntityExist(prop) then
            DeleteEntity(prop)
        end
    end

    spawnedRepeaterProps = {}
end

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName ~= GetCurrentResourceName() then return end
    DeleteAllRepeaterProps()
end)

RegisterNetEvent('tfar_radio:client:deployRepeater', function()
    local ped = PlayerPedId()
    local coords = GetEntityCoords(ped)
    local forward = GetEntityForwardVector(ped)
    local spawnCoords = coords + (forward * 1.5)

    TriggerServerEvent('tfar_radio:server:requestDeployRepeater', spawnCoords)
end)

RegisterNetEvent('tfar_radio:client:startRepeaterDeployment', function(coords, token)
    local ped = PlayerPedId()

    QBCore.Functions.Progressbar(
        "deploy_repeater",
        "Déploiement de l'Antenne Relais...",
        5000,
        false,
        true,
        {
            disableMovement = true,
            disableCarMovement = true,
            disableMouse = false,
            disableCombat = true,
        },
        {
            animDict = "anim@narcotics@trash",
            anim = "drop_front",
            flags = 16,
        },
        {},
        {},
        function()
            -- Success
            TriggerServerEvent('tfar_radio:server:confirmDeployRepeater', coords, token)
        end,
        function()
            -- Cancelled
            TriggerServerEvent('tfar_radio:server:cancelDeployRepeater', token)
            QBCore.Functions.Notify("Déploiement annulé.", "error")
        end
    )
end)

RegisterNetEvent('tfar_radio:client:spawnRepeaterProp', function(coords)
    if not coords or not coords.x or not coords.y or not coords.z then
        return
    end

    local model = Config.RepeaterModel

    if not IsModelInCdimage(model) or not IsModelValid(model) then
        return
    end

    RequestModel(model)

    local timeout = 0
    while not HasModelLoaded(model) and timeout < 100 do
        Wait(10)
        timeout = timeout + 1
    end

    if not HasModelLoaded(model) then
        return
    end

    local prop = CreateObject(
        model,
        coords.x + 0.0,
        coords.y + 0.0,
        coords.z + 0.0,
        false,
        false,
        false
    )

    if prop and prop ~= 0 then
        PlaceObjectOnGroundProperly(prop)
        FreezeEntityPosition(prop, true)
        table.insert(spawnedRepeaterProps, prop)
    end

    SetModelAsNoLongerNeeded(model)
end)