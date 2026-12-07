-- Projectile:GetType()
-- 0 = Projectile
-- 1 = LaserBlast
-- 2 = Asteroid
-- 3 = Missile
-- 4 = BombProjectile
-- 5 = BeamWeapon
-- 6 = PDSFire
local min = math.min
local max = math.max
local Global = Hyperspace.Global.GetInstance()
local GetShipManager = Global.GetShipManager

--TODO give you the module back when you lose the weapon if they're still on there.
--TODO forgemaster integration where modules combine if possible

local addDamage = mods.modularWeapons.addDamage
local totalShots = mods.modularWeapons.totalShots
local slowdownWeapon = mods.modularWeapons.slowdownWeapon
local TEXTS = mods.modularWeapons.texts

local STATUS_MODULE = 0
local ATTRIBUTE_MODULE = 1
local MAX_BOOST = 3

---@alias ModuleFunctions {
---     type: integer,
---     attach?: fun(w: Hyperspace.ProjectileFactory),
---     remove?: fun(w: Hyperspace.ProjectileFactory),
---     fire?: fun(p: Hyperspace.Projectile, w:Hyperspace.ProjectileFactory),
---     compatible?: fun(w: Hyperspace.ProjectileFactory): boolean }
---@type table<string, ModuleFunctions>
local MODULES = {
    bio = { type = STATUS_MODULE },
    cooldown = { type = STATUS_MODULE },
    lockdown = { type = STATUS_MODULE },
    pierce = { type = STATUS_MODULE },
    stun = { type = STATUS_MODULE },
    adapt = { type = STATUS_MODULE }, -- dlc
    chain = { type = STATUS_MODULE }, -- dlc

    accuracy = { type = ATTRIBUTE_MODULE },
    fire = { type = ATTRIBUTE_MODULE },
    hull = { type = ATTRIBUTE_MODULE },
    power = { type = ATTRIBUTE_MODULE },
    charge = { type = ATTRIBUTE_MODULE }, -- dlc
}

local MODULES_STATUS = {
    'bio',
    'cooldown',
    'lockdown',
    'pierce',
    'stun',
    'adapt',
    'chain',
}

local MODULES_ATTRIBUTE = {
    'accuracy',
    'fire',
    'hull',
    'power',
    'charge',
}


--#region LWL Persistance
--[[
Persist weapon mods across save/load.  Requires lightweight_lua.
We can't uniquely idenfity same named guns, so apply first to weapons (and drones?) in order of slots, then check inventory.

persisted items #
    weapon name
    status
    attribute
]]
local function persistAttachment(weapon, module) end
local function removeSavedAttachment(weapon, module) end
local function savePlayerWeapon(weapon) end
local function attachModule(weapon, module) end
local function removeModule(weapon, module) end

local lwl = mods.lightweight_lua
if lwl then
    local lweb = mods.lightweight_event_broadcaster
    local PERSIST_KEY = "universal_modularity"
    local KEY_WEAPON_NAME = "WEAPON_NAME"
    local KEY_STATUS_MODULE_NAME = "M_STATUS_NAME"
    local KEY_ATTRIBUTE_MODULE_NAME = "M_ATTRIB_NAME"
    local mPersistKeys = {strings={KEY_WEAPON_NAME, KEY_STATUS_MODULE_NAME, KEY_ATTRIBUTE_MODULE_NAME}, numbers={}}

    local mNextModificationId = 1 --uuid for modded weapons.  Weapons are not actually unique, so we find them by name.
    local mPlayerWeaponObjects = {} --Only used at load time to populate modules.
    local mAttachmentPersistanceInterface = lwl.CreatePlayerVariableInterface(PERSIST_KEY)

    local function updateSavedAttachments(weapon, module, remove)
        -- print("updateSavedAttachments", weapon.table.modularWeapons.blueprintName, module, remove)
        local newValue = remove and "" or module
        local moduleDefinition = MODULES[module]
        local weaponTable = weapon.table.modularWeapons
        if not weaponTable.uuid or weaponTable.uuid == 0 then
            weaponTable.uuid = mNextModificationId
            mNextModificationId = mNextModificationId + 1
        end

        mAttachmentPersistanceInterface.setVariableString(weaponTable.uuid, KEY_WEAPON_NAME, weaponTable.blueprintName)
        if moduleDefinition.type == STATUS_MODULE then
            -- print("modifying status module", module, weapon, remove, weaponTable.uuid)
            mAttachmentPersistanceInterface.setVariableString(weaponTable.uuid, KEY_STATUS_MODULE_NAME, newValue)
        elseif moduleDefinition.type == ATTRIBUTE_MODULE then
            -- print("modifying attribute module", module, weapon, remove, weaponTable.uuid)
            mAttachmentPersistanceInterface.setVariableString(weaponTable.uuid, KEY_ATTRIBUTE_MODULE_NAME, newValue)
        else
            print("Error: unknown module type", moduleDefinition.type)
        end
        
        -- local uuids = mAttachmentPersistanceInterface.getUuids()
        -- print("saved, all uuids:", lwl.dumpObject(uuids))
        -- mAttachmentPersistanceInterface.printSelf(mPersistKeys)
    end

    persistAttachment = function(weapon, module)
        updateSavedAttachments(weapon, module, false)
    end
    
    removeSavedAttachment = function(weapon, module)
        updateSavedAttachments(weapon, module, true)
    end

    --This will only work once, at the start of the game.  It should never be called after.
    --This is mostly a hack to work around not being able to get objects in the inventory.
    local function findWeaponMatch(expectedName, uuid)
        for _,weapon in ipairs(mPlayerWeaponObjects) do
            local weaponTable = weapon.table.modularWeapons
            if (weaponTable.blueprintName == expectedName) and (not weaponTable.uuid) then
                -- print("Found weapon match for", expectedName)
                weaponTable.uuid = uuid
                return weapon
            end
        end
    end

    local function loadAttachment(uuid)
        --Find the first gun without a uuid that matches the name, Then attach modules and uuid
        local savedWeaponName = mAttachmentPersistanceInterface.getVariableString(uuid, KEY_WEAPON_NAME)
        local savedStatusModuleName = mAttachmentPersistanceInterface.getVariableString(uuid, KEY_STATUS_MODULE_NAME)
        local savedEffectModuleName = mAttachmentPersistanceInterface.getVariableString(uuid, KEY_ATTRIBUTE_MODULE_NAME) --may be empty string

        local matchingWeapon = findWeaponMatch(savedWeaponName, uuid)
        if matchingWeapon then
            attachModule(matchingWeapon, savedEffectModuleName)
            attachModule(matchingWeapon, savedStatusModuleName)
        end
        mNextModificationId = math.max(mNextModificationId, uuid + 1)
    end

    local function loadAttachments()
        -- mAttachmentPersistanceInterface.printSelf(mPersistKeys)
        local uuids = mAttachmentPersistanceInterface.getUuids()
        for _,uuid in ipairs(uuids) do
            loadAttachment(uuid)
        end
    end
    lweb.registerPlayerVariableInitializationListener(loadAttachments)
    
    ---Should only be called when a weapon is created.
    ---@param weapon Hyperspace.ProjectileFactory
    savePlayerWeapon = function(weapon)
        -- print("Saving player weapon", weapon.table.modularWeapons.blueprintName)
        table.insert(mPlayerWeaponObjects, weapon) --These won't always be around, but will for long enough for us.
    end
end
--#endregion LWL Persistance

---@param moduleLower string
---@param weapon Hyperspace.ProjectileFactory
---@return boolean
local function isCompatibleModule(moduleLower, weapon)
    local module = MODULES[moduleLower]
    return module and (module.compatible == nil or module.compatible(weapon))
end

function MODULES.bio.fire(proj)
    local damage = proj.damage
    damage.iPersDamage = damage.iPersDamage + 2
end

function MODULES.lockdown.fire(proj)
    local damage = proj.damage
    damage.bLockdown = true
end

function MODULES.pierce.fire(proj)
    local damage = proj.damage
    damage.iShieldPiercing = damage.iShieldPiercing + 1
    damage.breachChance = damage.breachChance + 3
end

function MODULES.stun.fire(proj)
    local damage = proj.damage
    damage.stunChance = damage.stunChance + 10
    damage.iStun = damage.iStun + 10
end

function MODULES.adapt.attach(weapon)
    GetShipManager(Global, 0).weaponSystem:ForceDecreasePower(99)
    weapon.requiredPower = weapon.requiredPower + 1
end

function MODULES.adapt.remove(weapon)
    GetShipManager(Global, 0).weaponSystem:ForceDecreasePower(99)
    weapon.requiredPower = weapon.requiredPower - 1
end

function MODULES.adapt.fire(proj, weapon)
    local volleys = weapon.table.modularWeapons.volleys
    if volleys > 0 then
        addDamage(proj.damage, volleys)
    end
end

function MODULES.accuracy.fire(proj)
    if proj:GetType() == 5 then
        local damage = proj.damage
        damage.iShieldPiercing = damage.iShieldPiercing + 1
    else
        local customDamage = proj.extend.customDamage
        customDamage.accuracyMod = customDamage.accuracyMod + 20
    end
end

function MODULES.fire.fire(proj)
    local damage = proj.damage
    damage.fireChance = damage.fireChance + 3
end

function MODULES.hull.fire(proj)
    local damage = proj.damage
    damage.bHullBuster = true
    damage.breachChance = damage.breachChance + 3
end

function MODULES.power.attach(weapon)
    GetShipManager(Global, 0).weaponSystem:ForceDecreasePower(99)
    weapon.requiredPower = weapon.requiredPower + 1
end

function MODULES.power.remove(weapon)
    GetShipManager(Global, 0).weaponSystem:ForceDecreasePower(99)
    weapon.requiredPower = weapon.requiredPower - 1
end

function MODULES.power.fire(proj)
    addDamage(proj.damage, 1)
end

function MODULES.charge.attach(weapon)
    local weaponTable = weapon.table.modularWeapons
    weaponTable.origNumShots = weapon.numShots
    weapon.numShots = min(weapon.numShots, 1)
    weaponTable.totalShots = totalShots(weapon)
end

function MODULES.charge.remove(weapon)
    local weaponTable = weapon.table.modularWeapons
    weapon.numShots = weaponTable.origNumShots
    weaponTable.totalShots = totalShots(weapon)
end

function MODULES.charge.compatible(weapon)
    return weapon.blueprint.typeName ~= "BEAM" and weapon.numShots > 1
end

script.on_internal_event(Defines.InternalEvents_CONSTRUCT_PROJECTILE_FACTORY, function(weapon)
    local weaponTable = {}
    weapon.table.modularWeapons = weaponTable
    weaponTable.installed = {}
    weaponTable.status = false
    weaponTable.attribute = false
    weaponTable.totalShots = totalShots(weapon)
    weaponTable.shots = 0
    weaponTable.volleys = 0
    weaponTable.origNumShots = weapon.numShots
    weaponTable.blueprintName = weapon.blueprint.name
    if weapon.iShipId == 0 then
        savePlayerWeapon(weapon)
    end
end)

local function checkModuleStatus(weaponTable)
    ---@type string | false
    local hasStatus = false
    ---@type string | false
    local hasAttribute = false
    for moduleLower in pairs(weaponTable.installed) do
        local module = MODULES[moduleLower]
        if module then
            --local str = string.gsub(moduleLower, "^%l", string.upper)
            local str = TEXTS.modules[moduleLower].short()
            if module.type == STATUS_MODULE then
                hasStatus = str
            else
                hasAttribute = str
            end
        end
    end
    weaponTable.status = hasStatus
    weaponTable.attribute = hasAttribute
end

function attachModule(weapon, moduleLower)
    local moduleFunctions = MODULES[moduleLower]
    if not moduleFunctions then
        return
    end
    local weaponTable = weapon.table.modularWeapons
    weaponTable.installed[moduleLower] = true
    checkModuleStatus(weaponTable)
    local fireFunction = moduleFunctions.fire
    if fireFunction then
        weaponTable.installed[moduleLower] = fireFunction
    end
    local attachFunction = moduleFunctions.attach
    if attachFunction then
        attachFunction(weapon)
    end
    persistAttachment(weapon, moduleLower)
end

function removeModule(weapon, moduleLower)
    local moduleFunctions = MODULES[moduleLower]
    if not moduleFunctions then
        return
    end
    local weaponTable = weapon.table.modularWeapons
    weaponTable.installed[moduleLower] = nil
    checkModuleStatus(weaponTable)
    local removeFunction = moduleFunctions.remove
    if removeFunction then
        removeFunction(weapon)
    end
    removeSavedAttachment(weapon, moduleLower)
end

local emptyReq = Hyperspace.ChoiceReq()

---@param slot number
---@param weapon Hyperspace.ProjectileFactory
---@param playerShip Hyperspace.ShipManager
---@return Hyperspace.LocationEvent
local function createSlotEvent(slot, weapon, playerShip)
    local eventGen = Hyperspace.Event
    local blueprints = Hyperspace.Blueprints
    local event = eventGen:CreateEvent("_MW_EVENT_TEMPLATE_MODIFY_WEAPON_SLOT", 0, false)
    event.eventName = "_MW_EVENT_MODIFY_WEAPON_SLOT_" .. slot
    local weaponTable = weapon.table.modularWeapons
    local installed = weaponTable.installed
    local text = "\n" .. TEXTS.weapon_name(weapon.name, (next(installed) == nil) and TEXTS.none() or "")
    for moduleLower in pairs(installed) do
        local moduleUpper = string.upper(moduleLower)
        local removeEvent = eventGen:CreateEvent("_MW_EVENT_TEMPLATE_MODULE_REMOVE", 0, false)
        local fullName = TEXTS.modules[moduleLower].full()
        removeEvent.eventName = "_MW_EVENT_MODULE_REMOVE_" .. slot .. "_" .. moduleUpper
        removeEvent.stuff.weapon = blueprints:GetWeaponBlueprint("MODULE_" .. moduleUpper)
        event:AddChoice(removeEvent, TEXTS.remove_module(fullName), emptyReq, true)
        text = text .. "\n" .. TEXTS.installed_module_entry(fullName, TEXTS.modules[moduleLower].effects())
    end
    local origText = event.text:GetText()
    event.text.data = origText .. text
    event.text.isLiteral = true
    local invalidEvent = eventGen:GetBaseEvent("_MW_EVENT_OPTION_INVALID", 0, false, -1)
    if not weaponTable.status then
        for _, moduleLower in ipairs(MODULES_STATUS) do
            local moduleUpper = string.upper(moduleLower)
            if not installed[moduleLower] and playerShip:HasEquipment("MODULE_" .. moduleUpper, true) > 0 then
                local fullName = TEXTS.modules[moduleLower].full()
                if isCompatibleModule(moduleLower, weapon) then
                    local attachEvent = eventGen:CreateEvent("_MW_EVENT_TEMPLATE_MODULE_ATTACH", 0, false)
                    local effects = TEXTS.modules[moduleLower].effects()
                    attachEvent.eventName = "_MW_EVENT_MODULE_ATTACH_" .. slot .. "_" .. moduleUpper
                    attachEvent.stuff.removeItem = "MODULE_" .. moduleUpper
                    event:AddChoice(attachEvent, TEXTS.attach_module(fullName, effects), emptyReq, false)
                else
                    event:AddChoice(invalidEvent, TEXTS.cannot_attach_module(fullName), emptyReq, true)
                end
            end
        end
    end
    if not weaponTable.attribute then
        for _, moduleLower in ipairs(MODULES_ATTRIBUTE) do
            local moduleUpper = string.upper(moduleLower)
            if not installed[moduleLower] and playerShip:HasEquipment("MODULE_" .. moduleUpper, true) > 0 then
                local fullName = TEXTS.modules[moduleLower].full()
                if isCompatibleModule(moduleLower, weapon) then
                    local attachEvent = eventGen:CreateEvent("_MW_EVENT_TEMPLATE_MODULE_ATTACH", 0, false)
                    local effects = TEXTS.modules[moduleLower].effects()
                    attachEvent.eventName = "_MW_EVENT_MODULE_ATTACH_" .. slot .. "_" .. moduleUpper
                    attachEvent.stuff.removeItem = "MODULE_" .. moduleUpper
                    event:AddChoice(attachEvent, TEXTS.attach_module(fullName, effects), emptyReq, false)
                else
                    event:AddChoice(invalidEvent, TEXTS.cannot_attach_module(fullName), emptyReq, true)
                end
            end
        end
    end
    --Hyperspace.App.gui.equipScreen:GetCargoHold()
    return event
end

script.on_internal_event(Defines.InternalEvents.PRE_CREATE_CHOICEBOX, function(event)
    if event.eventName ~= "_MW_EVENT_MODIFY_WEAPON" then
        return
    end
    local playerShip = GetShipManager(Global, 0)
    local weaponSys = playerShip.weaponSystem
    if not weaponSys then
        return
    end
    local weapons = weaponSys.weapons
    local size = weapons:size()
    if size <= 0 then
        return
    end
    local invalidEvent = Hyperspace.Event:GetBaseEvent("_MW_EVENT_OPTION_INVALID", 0, false, -1)
    for i = 0, size - 1 do
        ---@type Hyperspace.ProjectileFactory
        local weapon = weapons[i]
        local bpName = weapon.blueprint.name
        if string.sub(bpName, 1, 7) ~= "MODULE_" and string.sub(bpName, 1, 8) ~= "MODULAR_" then
            event:AddChoice(createSlotEvent(i, weapon, playerShip), TEXTS.modify_slot(i + 1, weapon.name), emptyReq, true)
        else
            event:AddChoice(invalidEvent, TEXTS.cannot_modify_slot(i + 1, weapon.name), emptyReq, true)
        end
    end
end)

script.on_internal_event(Defines.InternalEvents.POST_CREATE_CHOICEBOX, function(box, event)
    local name = event.eventName
    if string.sub(name, 1, 17) ~= "_MW_EVENT_MODULE_" then
        return
    end
    local op = string.sub(name, 18, 24)
    local isAttach = (op == "ATTACH_")
    local isRemove = (op == "REMOVE_")
    if not (isAttach or isRemove) then
        return
    end
    local slot = tonumber(string.sub(name, 25, 25))
    if not slot then
        return
    end
    local moduleUpper = string.sub(name, 27)
    local moduleLower = string.lower(moduleUpper)
    if not MODULES[moduleLower] then
        return
    end
    local weapon = GetShipManager(Global, 0).weaponSystem.weapons[slot]
    if isAttach then
        attachModule(weapon, moduleLower)
    else
        removeModule(weapon, moduleLower)
    end
end)

script.on_internal_event(Defines.InternalEvents.WEAPON_RENDERBOX, function(weapon, _, _, _, l2, l3)
    local weaponTable = weapon.table.modularWeapons
    local installed = weaponTable.installed
    if next(installed) == nil then
        ---@diagnostic disable-next-line: missing-return-value
        return
    end
    local text = ''
    if weaponTable.attribute then
        text = text .. weaponTable.attribute
    end
    if weaponTable.status then
        text = text .. weaponTable.status
    end
    if installed.chain or installed.adapt then
        text = text .. '+' .. weaponTable.volleys
    end
    if #l2 > 0 then
        ---@diagnostic disable-next-line: return-type-mismatch
        return 0, nil, nil, l3 .. text
    else
        ---@diagnostic disable-next-line: missing-return-value, return-type-mismatch
        return 0, nil, text
    end
end, -99999)

script.on_internal_event(Defines.InternalEvents.PROJECTILE_FIRE, function(proj, weapon)
    local weaponTable = weapon.table.modularWeapons
    local installed = weaponTable.installed
    for _, fireFunction in pairs(installed) do
        if fireFunction ~= true then
            fireFunction(proj, weapon)
        end
    end
    local shots = weaponTable.shots + 1
    if shots >= weaponTable.totalShots then
        weaponTable.shots = 0
        weaponTable.volleys = min(weaponTable.volleys + 1, MAX_BOOST)
    else
        weaponTable.shots = shots
    end
end, -99999)

script.on_internal_event(Defines.InternalEvents.SHIP_LOOP, function(shipMgr)
    local weaponSys = shipMgr.weaponSystem
    if not weaponSys or weaponSys.iHackEffect >= 2 then
        return
    end
    local otherShip = GetShipManager(Global, 1 - shipMgr.iShipId)
    local canSlowdownWeapon = not (otherShip and otherShip.ship.bCloaked or shipMgr.bJumping)
    local weapons = weaponSys.weapons
    for i = 0, weapons:size() - 1 do
        local weapon = weapons[i]
        local weaponTable = weapon.table.modularWeapons
        if weapon.powered then
            local installed = weaponTable.installed
            if next(installed) ~= nil and canSlowdownWeapon then
                if installed.power then
                    slowdownWeapon(weapon, 0.2)
                end
                if installed.adapt then
                    slowdownWeapon(weapon, 0.2)
                end
            end
        else
            weaponTable.shots = 0
            weaponTable.volleys = 0
        end
    end
end, -99999)

---@param shipMgr Hyperspace.ShipManager
local function resetWeapons(shipMgr)
    local weaponSys = shipMgr.weaponSystem
    if not weaponSys or weaponSys.iHackEffect >= 2 then
        return
    end
    local weapons = weaponSys.weapons
    local size = weapons:size()
    for i = 0, size - 1 do
        local weapon = weapons[i]
        local weaponTable = weapon.table.modularWeapons
        weaponTable.shots = 0
        weaponTable.volleys = 0
    end
end

script.on_internal_event(Defines.InternalEvents.JUMP_ARRIVE, resetWeapons, -99999)
script.on_internal_event(Defines.InternalEvents.ON_WAIT, resetWeapons, -99999)

script.on_internal_event(Defines.InternalEvents.WEAPON_COOLDOWN_MOD, function(weapon, mod)
    local weaponTable = weapon.table.modularWeapons
    local installed = weaponTable.installed
    if next(installed) == nil then
        ---@diagnostic disable-next-line: missing-return-value
        return
    end
    if installed.charge then
        mod = mod * 0.5 / max(weaponTable.origNumShots, 1)
    end
    if installed.cooldown then
        mod = mod * 0.8
    end
    if installed.chain then
        mod = mod * (1 - 0.15 * weaponTable.volleys)
    end
    return 0, mod
end, -99999)

script.on_internal_event(Defines.InternalEvents.DAMAGE_BEAM, function(shipMgr, _, location, damage, _, beamHit)
    -- Defines.BeamHit.NEW_ROOM == 2
    if damage.bLockdown and beamHit == 2 then
        local ship = shipMgr.ship
        ship:LockdownRoom(ship:GetSelectedRoomId(location.x, location.y, true), location)
        ---@diagnostic disable-next-line: missing-return
    end
end, -99999)
