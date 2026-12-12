local RESOURCE, TABLE_NAME = GetCurrentResourceName(), 'bcc_stashes'
local Inventory, ready = nil, false
local pending = {}

local function IsCallable(v)
    return type(v) == 'function' or (type(v) == 'table' and type(rawget(v, '__cfx_functionReference')) == 'string')
end
local function Session(src)
    local result = exports['feather-core']:GetSessionContext(src)
    return type(result) == 'table' and result.ok and result.value or nil
end
local function Near(src, x, y, z)
    local ped = GetPlayerPed(src); if not ped or ped <= 0 then return false end
    local p = GetEntityCoords(ped); local dx, dy, dz = p.x - x, p.y - y, p.z - z
    return math.sqrt(dx * dx + dy * dy + dz * dz) <= Config.ServerValidationDistance
end
local function Public(row)
    return {
        id = row.id,
        chestKey = row.chest_key,
        x = tonumber(row.x),
        y = tonumber(row.y),
        z = tonumber(row.z),
        heading = tonumber(row.heading) or 0.0
    }
end
local function Find(id)
    if type(id) ~= 'string' or #id ~= 36 then return nil end
    return DB.one('SELECT * FROM `bcc_stashes` WHERE `id`=? AND `active`=1 LIMIT 1', id)
end
local function EnsureInventory(row, def)
    return Inventory.Inventory.RegisterInventory(TABLE_NAME, row.id, def.label, false, def.maxWeight,
        def.restrictedItems or {}, row.owner_character_id, def.shared == true, def.maxSlots)
end
local function ValidateConfig()
    local names = {}
    for key, def in pairs(Config.Chests) do
        assert(type(key) == 'string' and key:match('^[%w_%-]+$'), 'invalid chest key')
        assert(type(def.itemName) == 'string' and def.itemName:match('^[%w_%-]+$'), 'invalid chest item')
        assert(not names[def.itemName], 'duplicate chest item'); names[def.itemName] = true
        assert(type(def.label) == 'string' and def.label ~= '', 'chest label required')
        assert(type(def.model) == 'string' or type(def.model) == 'number', 'chest model required')
        assert(tonumber(def.groundOffset) and def.groundOffset >= -5 and def.groundOffset <= 5, 'invalid groundOffset')
        assert(tonumber(def.maxSlots) and def.maxSlots >= 1 and def.maxSlots <= 500, 'invalid maxSlots')
        assert(tonumber(def.maxWeight) and def.maxWeight >= 0, 'invalid maxWeight')
    end
    assert(tonumber(Config.OpenApproachDistance) and Config.OpenApproachDistance >= 0.5
        and Config.OpenApproachDistance <= 2.0, 'invalid OpenApproachDistance')
    assert(tonumber(Config.OpenApproachTimeoutMs) and Config.OpenApproachTimeoutMs >= 500
        and Config.OpenApproachTimeoutMs <= 10000, 'invalid OpenApproachTimeoutMs')
    local placement = Config.Placement
    assert(type(placement) == 'table', 'Placement configuration required')
    assert(tonumber(placement.initialDistance) and placement.initialDistance >= 0
        and tonumber(placement.maxDistance) and placement.maxDistance >= placement.initialDistance
        and placement.maxDistance <= Config.ServerValidationDistance, 'invalid placement distance')
    assert(tonumber(placement.mouseSensitivity) and placement.mouseSensitivity > 0
        and placement.mouseSensitivity <= 1, 'invalid placement mouse sensitivity')
    assert(tonumber(placement.alpha) and placement.alpha >= 0 and placement.alpha <= 255, 'invalid placement alpha')
    assert(tonumber(placement.reservationSeconds) and placement.reservationSeconds >= 30
        and placement.reservationSeconds <= 300, 'invalid placement reservation')
end
local function Authorize(src, operation, def, row, session)
    if operation == 'pickup' and row.owner_character_id ~= session.characterId then
        return StashResults.Err('forbidden', 'Only the chest owner can pick it up.')
    end
    if not def.shared and row.owner_character_id ~= session.characterId then
        return StashResults.Err('forbidden', 'This storage chest is private.')
    end
    if def.authorizationAction then
        local result = exports['feather-core']:Authorize(def.authorizationAction, {
            source = src,
            characterId = session.characterId,
            chestId = row.id,
            operation = operation
        })
        if type(result) ~= 'table' or not result.ok or not result.value.allowed then
            return StashResults.Err('forbidden', 'You are not authorized to use this chest.')
        end
    end
    return StashResults.Ok(true)
end
local function Route(name, handler, validator, calls)
    local result = exports['feather-core']:RegisterRpc(name, handler, {
        contract = 1,
        direction = 'client_to_server',
        requireCharacter = true,
        windowMs = 3000,
        maxCalls = calls or 4,
        maxPayloadBytes = 256,
        maxDepth = 2,
        maxNodes = 8,
        validatePayload = validator
    })
    assert(type(result) == 'table' and result.ok, ('failed to register %s'):format(name))
end
local function Only(field)
    return function(value)
        if type(value) ~= 'table' or type(value[field]) ~= 'string' then return false end
        for key in pairs(value) do if key ~= field then return false end end
        return true
    end
end

-- Dependencies expose Core RPC before this resource starts. Register the read
-- route synchronously, before database initialization can yield to clients.
-- Never query an uninitialized table or advertise an empty successful snapshot.
Route('stashes.list.v1', function()
    if not ready then return StashResults.Err('not_ready') end
    local rows = DB.query('SELECT * FROM `bcc_stashes` WHERE `active`=1'); local list = {}
    for _, row in ipairs(rows) do if Config.Chests[row.chest_key] then list[#list + 1] = Public(row) end end
    return StashResults.Ok(list)
end, function(v) return type(v) == 'table' and next(v) == nil end, 2)

CreateThread(function()
    ValidateConfig()
    assert(DB.awaitReady(30000), 'feather-mysql did not become ready')
    local core = exports['feather-core']:AwaitReady(30000)
    assert(type(core) == 'table' and core.ok, 'feather-core did not become ready')
    Inventory = exports['feather-inventory']:initiate()
    assert(type(Inventory) == 'table' and type(Inventory.Inventory) == 'table' and type(Inventory.Items) == 'table'
        and IsCallable(Inventory.Items.RegisterUsableItem), 'feather-inventory contract unavailable')
    DB.exec([[
        CREATE TABLE IF NOT EXISTS `bcc_stashes` (
          `id` CHAR(36) NOT NULL, `owner_character_id` CHAR(36) NOT NULL,
          `chest_key` VARCHAR(64) NOT NULL, `x` DOUBLE NULL, `y` DOUBLE NULL, `z` DOUBLE NULL,
          `heading` DOUBLE NULL, `active` TINYINT(1) NOT NULL DEFAULT 0,
          `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
          `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
          PRIMARY KEY (`id`), KEY `idx_bcc_stashes_active` (`active`),
          KEY `idx_bcc_stashes_owner` (`owner_character_id`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    ]])
    local foreign = Inventory.Inventory.RegisterForeignKey(TABLE_NAME, 'CHAR(36)', 'id')
    assert(type(foreign) == 'table' and foreign.ok, 'Inventory foreign-key registration failed')

    for key, def in pairs(Config.Chests) do
        local chestKey = key
        local registered = Inventory.Items.RegisterUsableItem(def.itemName, function(item, src)
            local session = Session(src); if not session then return StashResults.Err('session_required',
                    'Select a character first.') end
            local token = ('%s:%s:%s'):format(src, item.id, math.random(100000, 999999))
            pending[src] = {
                token = token,
                instanceId = tonumber(item.id),
                chestKey = chestKey,
                characterId = session.characterId,
                expiresAt = os.time() + Config.Placement.reservationSeconds
            }
            Inventory.Inventory.CloseInventory(src)
            TriggerClientEvent('bcc-stashes:client:placeRequested', src, { token = token, chestKey = chestKey })
            return StashResults.Ok({ pending = true })
        end, RESOURCE)
        assert(type(registered) == 'table' and registered.ok,
            ('usable item registration failed: %s'):format(def.itemName))
    end

    Route('stashes.place.v1', function(v, src)
        src = tonumber(src); local reservation = pending[src]
        if not reservation or reservation.token ~= v.token or reservation.expiresAt < os.time() then
            pending[src] = nil; return StashResults.Err('stale_request', 'Placement expired; use the chest again.')
        end
        local x, y, z, h = tonumber(v.x), tonumber(v.y), tonumber(v.z), tonumber(v.heading)
        if not x or not y or not z or not h or not Near(src, x, y, z) then
            return StashResults.Err('invalid_position', 'The chest position is invalid or too far away.')
        end
        local session, def = Session(src), Config.Chests[reservation.chestKey]
        if not session or session.characterId ~= reservation.characterId or not def then
            return StashResults.Err('stale_session', 'The active character changed.')
        end
        local rows = DB.query([[SELECT * FROM `bcc_stashes` WHERE `owner_character_id`=?
            AND `chest_key`=? AND `active`=0 ORDER BY `updated_at` LIMIT 1]], session.characterId,
            reservation.chestKey)
        local id = rows[1] and rows[1].id or DB.value('SELECT UUID()')
        if rows and rows[1] then
            DB.exec('UPDATE `bcc_stashes` SET `x`=?,`y`=?,`z`=?,`heading`=?,`active`=1 WHERE `id`=?',
                x, y, z, h, id)
        else
            DB.exec([[INSERT INTO `bcc_stashes`
                (`id`,`owner_character_id`,`chest_key`,`x`,`y`,`z`,`heading`,`active`) VALUES (?,?,?,?,?,?,?,1)]],
                id, session.characterId, reservation.chestKey, x, y, z, h)
        end
        local row = { id = id, owner_character_id = session.characterId, chest_key = reservation.chestKey, x = x, y = y, z =
        z, heading = h }
        local container = EnsureInventory(row, def)
        if type(container) ~= 'table' or not container.ok then
            DB.exec('UPDATE `bcc_stashes` SET `active`=0 WHERE `id`=?', id)
            return StashResults.Err('inventory_failed', 'The chest inventory could not be created.')
        end
        local removed = exports['feather-inventory']:RemoveCharacterInventoryInstance(session.characterId,
            reservation.instanceId, 'stash_place')
        if type(removed) ~= 'table' or not removed.ok then
            DB.exec('UPDATE `bcc_stashes` SET `active`=0 WHERE `id`=?', id)
            return StashResults.Err('item_changed', 'The chest item is no longer available.')
        end
        pending[src] = nil; TriggerClientEvent('bcc-stashes:client:spawn', -1, Public(row))
        return StashResults.Ok({ chestId = id })
    end, function(v)
        if type(v) ~= 'table' or type(v.token) ~= 'string' or #v.token > 96 then return false end
        for _, field in ipairs({ 'x', 'y', 'z', 'heading' }) do if not tonumber(v[field]) then return false end end
        for key in pairs(v) do if key ~= 'token' and key ~= 'x' and key ~= 'y' and key ~= 'z' and key ~= 'heading' then return false end end
        return true
    end, 2)

    Route('stashes.open.v1', function(v, src)
        src = tonumber(src); local row, session = Find(v.chestId), Session(src)
        if not row then return StashResults.Err('not_found', 'Storage chest was not found.') end
        if not session or not Near(src, row.x, row.y, row.z) then return StashResults.Err('too_far',
                'Move closer to the chest.') end
        local def = Config.Chests[row.chest_key]; local allowed = def and Authorize(src, 'open', def, row, session)
        if not allowed or not allowed.ok then return allowed or
            StashResults.Err('invalid_chest', 'Chest type is invalid.') end
        local container = EnsureInventory(row, def)
        if type(container) ~= 'table' or not container.ok then return StashResults.Err('inventory_failed',
                'Storage inventory is unavailable.') end
        if def.shared then
            local grant = Inventory.Inventory.GrantTemporaryAccess(src, container.value.id, 30)
            if type(grant) ~= 'table' or not grant.ok then return StashResults.Err('access_failed',
                    'Storage access failed.') end
        end
        local opened = Inventory.Inventory.OpenInventory(src, container.value.uuid, 'storage')
        if type(opened) ~= 'table' or not opened.ok then
            return StashResults.Err('open_failed',
                opened and opened.error and opened.error.message or 'Storage could not be opened.')
        end
        return StashResults.Ok({ chestId = row.id })
    end, Only('chestId'))

    Route('stashes.pickup.v1', function(v, src)
        src = tonumber(src); local row, session = Find(v.chestId), Session(src)
        if not row then return StashResults.Err('not_found', 'Storage chest was not found.') end
        if not session or not Near(src, row.x, row.y, row.z) then return StashResults.Err('too_far',
                'Move closer to the chest.') end
        local def = Config.Chests[row.chest_key]; local allowed = def and Authorize(src, 'pickup', def, row, session)
        if not allowed or not allowed.ok then return allowed or
            StashResults.Err('invalid_chest', 'Chest type is invalid.') end
        local container = EnsureInventory(row, def)
        if type(container) ~= 'table' or not container.ok then return StashResults.Err('inventory_failed',
                'Storage inventory is unavailable.') end
        local capacity = Inventory.Inventory.InventoryCanHold({ { item = def.itemName, quantity = 1 } }, src)
        if type(capacity) ~= 'table' or not capacity.ok or not capacity.value.accepted then
            return StashResults.Err('inventory_full', 'Make room before picking up this chest.')
        end
        local deleted = Inventory.Inventory.DeleteContainerIfEmpty(container.value.id, TABLE_NAME, 'stash_pickup')
        if type(deleted) ~= 'table' or not deleted.ok then return StashResults.Err('not_empty',
                'The chest must be empty before pickup.') end
        DB.exec('UPDATE `bcc_stashes` SET `active`=0,`x`=NULL,`y`=NULL,`z`=NULL,`heading`=NULL WHERE `id`=?',
            row.id)
        local granted = exports['feather-inventory']:GrantCharacterItem(session.characterId, def.itemName, 1,
            'stash_pickup')
        if type(granted) ~= 'table' or not granted.ok then
            return StashResults.Err('recovery_required',
                'Chest removed but item return failed; contact an administrator.', { chestId = row.id })
        end
        TriggerClientEvent('bcc-stashes:client:remove', -1, row.id)
        return StashResults.Ok({ chestId = row.id, itemName = def.itemName })
    end, Only('chestId'), 2)

    ready = true; print('[bcc-stashes] portable chest service ready')
end)

AddEventHandler('playerDropped', function() pending[source] = nil end)
exports('GetCapabilities', function()
    return StashResults.Ok({
        resource = RESOURCE,
        contract = 1,
        ready = ready,
        version = GetResourceMetadata(RESOURCE, 'version', 0) or '0.0.0',
        features = { portableChests = 1, persistentContainers = 1, emptyPickup = 1 }
    })
end)
RegisterCommand('StashContractSmokeTest', function(src)
    if src ~= 0 then return end; local valid = pcall(ValidateConfig)
    local tests = { { 'configuration', valid }, { 'inventory contract', Inventory ~= nil }, { 'service ready', ready }, { 'portable definitions', next(Config.Chests) ~= nil } }
    local passed = 0; for _, test in ipairs(tests) do
        if test[2] then passed = passed + 1 end
        print(('[StashContractSmokeTest] %-22s %s'):format(test[1], test[2] and 'PASS' or 'FAIL'))
    end
    print(('[StashContractSmokeTest] done %d/%d passed'):format(passed, #tests))
end, true)
