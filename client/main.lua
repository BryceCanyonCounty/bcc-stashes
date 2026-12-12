local chests = {}
local busy = false
local activeInteraction = false
local activePlacement = nil
local groupId = joaat('bcc-stashes:portable')
local openPromptId, pickupPromptId
local LOOK_LEFT_RIGHT = 0xA987235F
local LOOK_UP_DOWN = 0xD2047988

local function Failure(result, fallback)
    return type(result) == 'table' and (result.message or (result.error and result.error.message)) or fallback
end

local function Notify(message)
    local ok, result = pcall(function()
        return exports['feather-notify']:ShowNotification({ style = 'right', message = message, duration = 3000 })
    end)
    if not ok or type(result) ~= 'table' or not result.ok then print(('[bcc-stashes] %s'):format(message)) end
end

local function RemoveChest(id)
    local chest = chests[id]
    if not chest then return end
    if chest.toolkitId and GetResourceState('feather-toolkit') == 'started' then
        pcall(function() exports['feather-toolkit']:RemoveEntity(chest.toolkitId) end)
    end
    -- Keep a direct-handle fallback because dependency restarts can stop this
    -- resource after Toolkit has already become unavailable.
    if chest.entity and DoesEntityExist(chest.entity) then
        DeleteObject(chest.entity)
    end
    chests[id] = nil
end

local function SpawnChest(data)
    if type(data) ~= 'table' or type(data.id) ~= 'string' or chests[data.id] then return end
    local definition = Config.Chests[data.chestKey]
    if not definition then return end
    local created = exports['feather-toolkit']:CreateObject({
        model = definition.model,
        x = data.x,
        y = data.y,
        z = data.z,
        heading = data.heading,
        networked = false,
        frozen = true,
        placeOnGround = true,
        groundOffset = definition.groundOffset or 0.0
    })
    if not created.ok then
        return print(('[bcc-stashes] failed to spawn %s: %s'):format(data.id, Failure(created, 'unknown error')))
    end
    data.toolkitId, data.entity = created.value.id, created.value.entity
    chests[data.id] = data
end

local function EndOpenInteraction(immediate)
    if not activeInteraction then return end
    activeInteraction = false
    local ped = PlayerPedId()
    if not immediate then
        local spec = Config.StandAnimation
        local loaded = exports['feather-toolkit']:LoadAnimDict(spec.dictionary)
        if loaded.ok then
            TaskPlayAnim(ped, spec.dictionary, spec.clip, 1.0, 1.0,
                spec.durationMs, 1, 0.0, false, false, false)
            Wait(spec.durationMs)
        end
    end
    ClearPedTasks(ped)
    TaskSetCrouchMovement(ped, false, 0, false)
end

local function BeginOpenInteraction(chest)
    local ped = PlayerPedId()
    local position = GetEntityCoords(ped)
    local dx, dy = position.x - chest.x, position.y - chest.y
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 0.001 then dx, dy, length = 0.0, -1.0, 1.0 end

    local targetX = chest.x + (dx / length) * Config.OpenApproachDistance
    local targetY = chest.y + (dy / length) * Config.OpenApproachDistance
    local heading = GetHeadingFromVector_2d(chest.x - targetX, chest.y - targetY)
    TaskGoStraightToCoord(ped, targetX, targetY, chest.z, 1.0,
        Config.OpenApproachTimeoutMs, heading, 0.15)

    local deadline = GetGameTimer() + Config.OpenApproachTimeoutMs
    repeat
        Wait(50)
        position = GetEntityCoords(ped)
        dx, dy = position.x - targetX, position.y - targetY
    until math.sqrt(dx * dx + dy * dy) <= 0.18 or GetGameTimer() >= deadline

    ClearPedTasks(ped)
    SetEntityHeading(ped, heading)
    TaskTurnPedToFaceCoord(ped, chest.x, chest.y, chest.z, 500)
    Wait(500)

    local openSpec, crouchSpec = Config.OpenAnimation, Config.CrouchAnimation
    local openLoaded = exports['feather-toolkit']:LoadAnimDict(openSpec.dictionary)
    local crouchLoaded = exports['feather-toolkit']:LoadAnimDict(crouchSpec.dictionary)
    if not openLoaded.ok or not crouchLoaded.ok then return false end
    activeInteraction = true
    TaskSetCrouchMovement(ped, true, 0, false)
    TaskPlayAnim(ped, openSpec.dictionary, openSpec.clip, 1.0, 1.0,
        openSpec.durationMs, 1, 0.0, false, false, false)
    Wait(openSpec.durationMs)
    if not activeInteraction then return false end
    TaskPlayAnim(ped, crouchSpec.dictionary, crouchSpec.clip, 1.0, 1.0,
        -1, 3, 1.0, false, false, false)
    return true
end

local function Call(name, payload)
    if busy then return nil end
    busy = true
    local result = exports['feather-core']:CallRPCAsync(name, payload)
    busy = false
    if type(result) ~= 'table' or not result.ok then
        Notify(Failure(result, 'Storage action failed.')); return nil
    end
    return result.value
end

local function EndPlacement()
    local placement = activePlacement
    activePlacement = nil
    if not placement then return end
    if placement.toolkitId and GetResourceState('feather-toolkit') == 'started' then
        pcall(function() exports['feather-toolkit']:RemoveEntity(placement.toolkitId) end)
    end
    if placement.entity and DoesEntityExist(placement.entity) then DeleteObject(placement.entity) end
end

local function SelectChestLocation(definition)
    if activePlacement then return nil end
    local settings = Config.Placement
    local ped = PlayerPedId()
    local lateralOffset, forwardOffset = 0.0, settings.initialDistance
    local placementHeading = GetEntityHeading(ped)
    local initial = GetOffsetFromEntityInWorldCoords(ped, lateralOffset, forwardOffset, 0.0)
    local foundGround, groundZ = GetGroundZFor_3dCoord(initial.x, initial.y, initial.z + 10.0, false)
    local created = exports['feather-toolkit']:CreateObject({
        model = definition.model,
        x = initial.x,
        y = initial.y,
        z = foundGround and groundZ or initial.z,
        heading = placementHeading,
        networked = false,
        frozen = true,
        placeOnGround = true,
        groundOffset = definition.groundOffset or 0.0
    })
    if not created.ok then
        Notify(Failure(created, 'Could not create the placement preview.'))
        return nil
    end

    activePlacement = { toolkitId = created.value.id, entity = created.value.entity }
    local preview = created.value.entity
    SetEntityAlpha(preview, settings.alpha, false)
    SetEntityCollision(preview, false, false)
    Notify('Move the mouse to position the chest. Click to place or press Backspace to cancel.')

    while activePlacement and DoesEntityExist(preview) and not IsEntityDead(ped) do
        DisableControlAction(0, LOOK_LEFT_RIGHT, true)
        DisableControlAction(0, LOOK_UP_DOWN, true)
        DisableControlAction(0, settings.confirmControl, true)
        DisableControlAction(0, settings.cancelControl, true)

        lateralOffset = lateralOffset + GetDisabledControlNormal(0, LOOK_LEFT_RIGHT) * settings.mouseSensitivity
        forwardOffset = forwardOffset - GetDisabledControlNormal(0, LOOK_UP_DOWN) * settings.mouseSensitivity
        local distance = math.sqrt(lateralOffset * lateralOffset + forwardOffset * forwardOffset)
        if distance > settings.maxDistance then
            local scale = settings.maxDistance / distance
            lateralOffset, forwardOffset = lateralOffset * scale, forwardOffset * scale
        end

        local position = GetOffsetFromEntityInWorldCoords(ped, lateralOffset, forwardOffset, 0.0)
        foundGround, groundZ = GetGroundZFor_3dCoord(position.x, position.y, position.z + 10.0, false)
        if foundGround then
            SetEntityCoordsNoOffset(preview, position.x, position.y, groundZ, false, false, false)
            PlaceObjectOnGroundProperly(preview, true)
            SetEntityHeading(preview, placementHeading)
            local grounded = GetEntityCoords(preview)
            SetEntityCoordsNoOffset(preview, grounded.x, grounded.y,
                grounded.z + (definition.groundOffset or 0.0), false, false, false)
        end

        if IsDisabledControlJustPressed(0, settings.confirmControl) and foundGround then
            local selected = GetEntityCoords(preview)
            local heading = GetEntityHeading(preview)
            EndPlacement()
            return { x = selected.x, y = selected.y, z = selected.z, heading = heading }
        end
        if IsDisabledControlJustPressed(0, settings.cancelControl) then
            EndPlacement()
            Notify('Chest placement cancelled.')
            return nil
        end
        Wait(0)
    end
    EndPlacement()
    return nil
end

RegisterNetEvent('bcc-stashes:client:placeRequested', function(request)
    if type(request) ~= 'table' or type(request.token) ~= 'string' then return end
    local definition = Config.Chests[request.chestKey]
    if not definition then return Notify('Chest configuration is unavailable.') end
    local selected = SelectChestLocation(definition)
    if selected and Call('stashes.place.v1', { token = request.token, x = selected.x,
            y = selected.y, z = selected.z, heading = selected.heading }) then
        Notify('Storage chest placed.')
    end
end)

RegisterNetEvent('bcc-stashes:client:spawn', SpawnChest)
RegisterNetEvent('bcc-stashes:client:remove', RemoveChest)
RegisterNetEvent('Feather:Inventory:CloseInventory', function() EndOpenInteraction(false) end)
AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    EndPlacement()
    EndOpenInteraction(true)
    for id in pairs(chests) do RemoveChest(id) end
end)

CreateThread(function()
    local ready = exports['feather-core']:AwaitReady(30000)
    if type(ready) ~= 'table' or not ready.ok then
        return print(('[bcc-stashes] feather-core did not become ready: %s')
            :format(Failure(ready, 'readiness timeout')))
    end
    local openControl = exports['feather-toolkit']:ResolveControl(Config.OpenControl)
    local pickupControl = exports['feather-toolkit']:ResolveControl(Config.PickupControl)
    if not openControl.ok or not pickupControl.ok then return print('[bcc-stashes] configured controls are invalid') end
    local openPrompt = exports['feather-toolkit']:CreatePrompt({
        control = openControl.value, label = 'Open storage', groupId = groupId, mode = 'hold' })
    local pickupPrompt = exports['feather-toolkit']:CreatePrompt({
        control = pickupControl.value, label = 'Pick up chest', groupId = groupId, mode = 'hold' })
    if not openPrompt.ok or not pickupPrompt.ok then return print('[bcc-stashes] prompts could not be created') end
    openPromptId, pickupPromptId = openPrompt.value.id, pickupPrompt.value.id

    -- Core readiness does not imply the stash database service is ready. The
    -- early list route returns not_ready until setup completes. Keep retries
    -- below its two calls per three seconds limit, within the same deadline.
    local snapshot
    local deadline = GetGameTimer() + 30000
    repeat
        snapshot = exports['feather-core']:CallRPCAsync('stashes.list.v1', {}, nil, 3000)
        if type(snapshot) == 'table' and snapshot.ok then break end
        Wait(1600)
    until GetGameTimer() >= deadline
    if type(snapshot) ~= 'table' or not snapshot.ok then
        return print(('[bcc-stashes] initial chest synchronization failed: %s')
            :format(Failure(snapshot, 'stash service unavailable')))
    end
    if type(snapshot.value) == 'table' then
        for _, chest in ipairs(snapshot.value) do SpawnChest(chest) end
    end
    while true do
        local waitMs, ped = 750, PlayerPedId()
        if not IsEntityDead(ped) and not activePlacement then
            local coords, nearest, nearestDistance = GetEntityCoords(ped)
            for id, chest in pairs(chests) do
                local distance = #(coords - vector3(chest.x, chest.y, chest.z))
                if distance <= Config.InteractionDistance and (not nearestDistance or distance < nearestDistance) then
                    nearest, nearestDistance = id, distance
                end
            end
            if nearest then
                waitMs = 0
                exports['feather-toolkit']:ShowPromptGroup(groupId, Config.PromptGroupLabel)
                local opened = exports['feather-toolkit']:IsPromptCompleted(openPromptId)
                local picked = exports['feather-toolkit']:IsPromptCompleted(pickupPromptId)
                if opened.ok and opened.value.completed then
                    if BeginOpenInteraction(chests[nearest]) then
                        if not Call('stashes.open.v1', { chestId = nearest }) then EndOpenInteraction() end
                    else
                        Notify('Could not prepare the chest interaction.')
                    end
                elseif picked.ok and picked.value.completed then
                    if Call('stashes.pickup.v1', { chestId = nearest }) then Notify('Storage chest picked up.') end
                end
            end
        end
        Wait(waitMs)
    end
end)
