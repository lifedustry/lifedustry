--[[
    map.lua — infinite, procedurally generated tile world.

    Tiles are stored in sparse tables keyed by "ix,iy" (integer tile
    coordinates) and are generated on demand as the camera moves. There are
    two independent layers per tile:
      * map.world / map.rotation           — ground blocks ("block" layer)
      * map.props / map.prop_rotation      — decorations ("prop" layer)
    Props never replace the block underneath. They are drawn after the ground
    in two passes: ground props (bush, rock, pebble) below entities, and
    overhead props (tree crowns, prop.above_player) after the player and mobs.
]]

local blocks = require("src.data.blocks")
local crops = require("src.data.crops")
local gathering = require("src.core.gathering")
local worldgen = require("src.core.worldgen")
local spawning = require("src.core.spawning")
local falling_apples = require("src.core.falling_apples")
local screen = require("engine.screen")
local mobs = require("engine.mobs")
local assets = require("engine.assets")
local player = require("src.core.player")
local time = require("src.core.time")
local healthbar = require("src.ui.healthbar")
local collision = require("src.core.collision")
local hazards = require("src.core.hazards")

local map = {}

-- Size in pixels of one tile, used everywhere for world <-> tile conversion.
local TileSize = 64

--- Sparse world storage: map.world["ix,iy"] = block name (ground layer).
map.world = {}

--- Rotation of each ground tile, in quarter turns (0..3).
--- Only rotatable blocks (e.g. the conveyor) actually use a non-zero value.
map.rotation = {}

--- Sparse prop storage: map.props["ix,iy"] = block name (prop layer).
--- A missing key means "not generated yet"; `false` means "generated, empty".
map.props = {}

--- Rotation of each prop, in quarter turns (0..3).
map.prop_rotation = {}

--- Remaining HP of each prop tile (starts at the prop definition's `hp`).
map.prop_hp = {}

--- Time spent in the current growth stage of each offline crop prop.
map.crop_timers = {}

--- Rotation applied to the next placed block. Cycled with the a / e keys.
map.place_rotation = 0
map.network_client = nil

-- Tiles awaiting a server pickup acknowledgement (online mode).
local pending_pickups = {}

--- Random integer helper (prefers LÖVE's seeded RNG when available).
local function roll_random(a, b)
    if love and love.math and love.math.random then
        return love.math.random(a, b)
    end
    return math.random(a, b)
end

-- Crop tiles awaiting a server harvest acknowledgement (online mode).
local pending_harvests = {}

function map.reset(seed)
    map.world = {}
    map.rotation = {}
    map.props = {}
    map.prop_rotation = {}
    map.prop_hp = {}
    map.crop_timers = {}
    map.seed = seed ~= nil and worldgen.normalize_seed(seed) or nil
    pending_pickups = {}
    pending_harvests = {}
    spawning.reset()
    falling_apples.reset()
end

--- Writes a block into the layer declared by its definition (or `layer`).
---@param ix number tile x
---@param iy number tile y
---@param block_name string key in src/data/blocks.lua
---@param rotation number|nil quarter turns
---@param layer string|nil explicit "block" or "prop" layer override
---@return boolean
function map.set_tile(ix, iy, block_name, rotation, layer)
    local def = blocks[block_name]
    if not def then return false end
    local key = math.floor(ix) .. "," .. math.floor(iy)
    local rot = def.rotatable and (tonumber(rotation) or 0) % 4 or 0
    layer = layer or def.layer or "block"
    if layer == "prop" then
        map.props[key] = block_name
        map.prop_rotation[key] = rot
        map.prop_hp[key] = def.hp
        map.crop_timers[key] = (def.crop and not def.harvest) and 0 or nil
    else
        map.world[key] = block_name
        map.rotation[key] = rot
    end
    return true
end

--- Sets a prop on its own layer without touching the ground block.
function map.set_prop(ix, iy, block_name, rotation)
    return map.set_tile(ix, iy, block_name, rotation, "prop")
end

--- Clears a prop locally (keeps the ground block untouched) and marks the
--- tile as generated-empty so an old generated prop will not come back.
function map.clear_prop(ix, iy)
    local key = math.floor(ix) .. "," .. math.floor(iy)
    map.props[key] = false
    map.prop_rotation[key] = 0
    map.prop_hp[key] = nil
    map.crop_timers[key] = nil
    pending_pickups[key] = nil
    pending_harvests[key] = nil
    return true
end

--- Collects a hand-pickable prop (e.g. a pebble) from a tile.
--- Online, the server validates the pickup, removes the prop and grants the
--- item; offline, the item is added locally right away.
---@param ix number tile x
---@param iy number tile y
---@return boolean requested true when a pickup was performed or requested
function map.pickup_prop(ix, iy)
    ix, iy = math.floor(ix), math.floor(iy)
    local key = ix .. "," .. iy
    local name = map.props[key]
    local def = name and blocks[name]
    if not def or not def.pickup then return false end

    local net = map.network_client
    if net and net.host and net.request_pickup_prop then
        if pending_pickups[key] then return false end
        pending_pickups[key] = true
        net.request_pickup_prop(ix, iy)
        return true
    end

    local count = gathering.roll_pickup_count(def, roll_random)
    if count > 0 then require("engine.inventory").add(def.pickup, count) end
    map.clear_prop(ix, iy)
    return true
end

-- Tiles further than this from the player cannot be planted or harvested.
local MAX_FARM_REACH = TileSize * 6

--- True when tile ix,iy is within farming reach of the player.
local function within_farm_reach(ix, iy)
    local center_x = ix * TileSize + TileSize / 2
    local center_y = iy * TileSize + TileSize / 2
    local dx = (player.x or 0) - center_x
    local dy = (player.y or 0) - center_y
    return dx * dx + dy * dy <= MAX_FARM_REACH * MAX_FARM_REACH
end

--- Plants a crop seed on an empty grass tile. Online, the server validates
--- the placement and broadcasts the new prop; offline, it is planted at once.
---@param ix number tile x
---@param iy number tile y
---@param crop_key string key in src/data/crops.lua
---@return boolean planted true when planted (or requested online)
function map.plant_crop(ix, iy, crop_key)
    ix, iy = tonumber(ix), tonumber(iy)
    local crop = crops[crop_key]
    if not crop or not crop.stages or not crop.stages[1] or not ix or not iy then
        return false
    end
    ix, iy = math.floor(ix), math.floor(iy)
    local key = ix .. "," .. iy

    local ground = map.world[key]
    local soil = crop.soil or { grass = true }
    if not ground or not soil[ground] then return false end

    local existing = map.props[key]
    if existing and existing ~= false then return false end
    if not within_farm_reach(ix, iy) then return false end

    local net = map.network_client
    if net and net.host and net.request_plant_crop then
        net.request_plant_crop(ix, iy, crop_key)
        return true
    end

    map.set_prop(ix, iy, crop.stages[1], 0)
    map.crop_timers[key] = 0
    return true
end

--- Harvests a mature crop by hand. Online the server validates the harvest
--- and grants the loot; offline the produce/seeds are added immediately.
---@param ix number tile x
---@param iy number tile y
---@return boolean harvested true when harvested (or requested online)
function map.harvest_crop(ix, iy)
    ix, iy = tonumber(ix), tonumber(iy)
    if not ix or not iy then return false end
    ix, iy = math.floor(ix), math.floor(iy)
    local key = ix .. "," .. iy

    local name = map.props[key]
    local def = name and blocks[name]
    local crop_key = def and def.crop
    local crop = crop_key and crops[crop_key]
    if not crop or not def.harvest then return false end
    if not within_farm_reach(ix, iy) then return false end

    local net = map.network_client
    if net and net.host and net.request_harvest_crop then
        if pending_harvests[key] then return false end
        pending_harvests[key] = true
        net.request_harvest_crop(ix, iy)
        return true
    end

    local produce_count = love.math.random(crop.yield_min or 1, crop.yield_max or 1)
    local inventory = require("engine.inventory")
    inventory.add(crop.produce, produce_count)
    if crop.seed then
        local seed_count = love.math.random(crop.seed_min or 1, crop.seed_max or 1)
        inventory.add(crop.seed, seed_count)
    end
    map.clear_prop(ix, iy)
    return true
end

--- Hand-harvests a non-crop prop marked `harvest` on click.
--- Online the server validates the harvest and sends the rolled drops;
--- offline the drops are added to the inventory immediately.
---@param ix number tile x
---@param iy number tile y
---@return boolean harvested true when harvested (or requested online)
function map.harvest_prop(ix, iy)
    ix, iy = tonumber(ix), tonumber(iy)
    if not ix or not iy then return false end
    ix, iy = math.floor(ix), math.floor(iy)
    local key = ix .. "," .. iy

    local name = map.props[key]
    local def = name and blocks[name]
    if not def or not def.harvest or def.crop then return false end
    if not within_farm_reach(ix, iy) then return false end

    local net = map.network_client
    if net and net.host then
        if not net.request_harvest_prop then return false end
        if pending_harvests[key] then return false end
        pending_harvests[key] = true
        net.request_harvest_prop(ix, iy)
        return true
    end

    local inventory = require("engine.inventory")
    for _, drop in ipairs(gathering.roll_drops(def, roll_random)) do
        inventory.add(drop.item, drop.count)
    end
    map.clear_prop(ix, iy)
    return true
end

--- Stores an authoritative prop HP value received from the server.
---@param ix number tile x
---@param iy number tile y
---@param hp number|nil remaining HP (nil restores the prop's default)
function map.set_prop_hp(ix, iy, hp)
    local key = math.floor(ix) .. "," .. math.floor(iy)
    local name = map.props[key]
    local def = name and blocks[name]
    local maxhp = def and def.hp
    hp = tonumber(hp)
    if not hp then
        map.prop_hp[key] = maxhp
        return
    end
    if maxhp then
        hp = math.max(0, math.min(hp, maxhp))
    end
    map.prop_hp[key] = hp
end

--- Removes a prop, forwarding the request to the server when online.
function map.remove_prop(ix, iy)
    if map.network_client and map.network_client.host then
        return map.network_client.request_remove_prop(ix, iy)
    end
    return map.clear_prop(ix, iy)
end

--- Finds the nearest prop (optionally filtered by `prop_name`) around a world
--- position. Used for cursor interaction such as hitting a tree canopy.
---@param x number world x in pixels
---@param y number world y in pixels
---@param prop_name string|nil only match this prop key when provided
---@param radius number|nil max distance from the prop tile centre
---@param predicate fun(def: table, name: string): boolean|nil optional prop filter
---@return string|nil name prop key
---@return number|nil ix prop tile x
---@return number|nil iy prop tile y
function map.find_prop(x, y, prop_name, radius, predicate)
    radius = radius or TileSize / 2
    local center_x = math.floor(x / TileSize)
    local center_y = math.floor(y / TileSize)
    local reach = math.ceil(radius / TileSize)
    local best_name, best_ix, best_iy, best_dist

    for ix = center_x - reach, center_x + reach do
        for iy = center_y - reach, center_y + reach do
            local name = map.props[ix .. "," .. iy]
            if name and (not prop_name or name == prop_name) then
                local def = blocks[name]
                if not predicate or predicate(def, name) then
                    local dx = x - (ix * TileSize + TileSize / 2)
                    local dy = y - (iy * TileSize + TileSize / 2)
                    local dist = dx * dx + dy * dy
                    if dist <= radius * radius and (not best_dist or dist < best_dist) then
                        best_name, best_ix, best_iy, best_dist = name, ix, iy, dist
                    end
                end
            end
        end
    end

    return best_name, best_ix, best_iy
end

--- Applies axe damage to the prop nearest to a world position. The prop's
--- max HP comes from src/data/blocks.lua; when HP reaches 0 it is removed.
---@param x number world x in pixels
---@param y number world y in pixels
---@param damage number axe damage dealt
---@param prop_name string|nil only hit this prop key when provided
---@param radius number|nil max distance from the prop tile centre
---@return boolean destroyed true when the prop was removed by this hit
---@return string|nil name hit prop key
---@return number|nil ix hit prop tile x
---@return number|nil iy hit prop tile y
---@return number|nil hp remaining HP after the hit
function map.hit_prop(x, y, damage, prop_name, radius)
    local name, ix, iy
    if prop_name then
        name, ix, iy = map.find_prop(x, y, prop_name, radius)
    else
        -- Tools without a specific target hit the nearest damageable prop.
        name, ix, iy = map.find_prop(x, y, nil, radius, function(def)
            return def and def.hp ~= nil
        end)
    end
    if not name then return false end

    local def = blocks[name]
    if not def or not def.hp then return false, name, ix, iy end

    local key = ix .. "," .. iy
    local hp = map.prop_hp[key] or def.hp
    if hp <= 0 then return false, name, ix, iy, 0 end

    -- Online: the server owns prop HP and broadcasts `prop_hp`/`prop_remove`,
    -- so never apply the damage locally or the two sides could diverge.
    local net = map.network_client
    if net and net.host and net.request_damage_prop then
        net.request_damage_prop(ix, iy, damage)
        return false, name, ix, iy, hp
    end

    hp = hp - (tonumber(damage) or 0)
    if hp <= 0 then
        map.prop_hp[key] = 0
        map.remove_prop(ix, iy)
        if mobs and mobs.create then
            for _, drop in ipairs(gathering.roll_drops(def, roll_random)) do
                for _ = 1, drop.count do
                    mobs.create({
                        type = "item",
                        item = drop.item,
                        x = ix * TileSize + TileSize / 2 + roll_random(-16, 16),
                        y = iy * TileSize + TileSize / 2 + roll_random(-16, 16),
                    })
                end
            end
        end
        return true, name, ix, iy, 0
    end

    map.prop_hp[key] = hp
    return false, name, ix, iy, hp
end

--- Returns the colliding construction at tile ix,iy and its rotation, or nil.
--- This is the `lookup` callback used by src/core/collision.lua.
---@param ix number integer tile x
---@param iy number integer tile y
---@return table|nil def block definition with a collision `shape`
---@return number|nil rotation quarter turns
function map.construction_at(ix, iy)
    local key = ix .. "," .. iy
    local name = map.props[key]
    local def = name and blocks[name]
    if def and def.shape then
        return def, map.prop_rotation[key] or 0
    end
end

--- True when a construction can be built on tile ix,iy: the prop layer is
--- empty and the local player is not standing in the way.
---@param ix number tile x
---@param iy number tile y
---@return boolean
function map.can_build(ix, iy)
    ix, iy = math.floor(ix), math.floor(iy)
    if map.props[ix .. "," .. iy] then return false end
    return not collision.box_overlaps_tile(player.x, player.y,
        collision.PLAYER_HALF, ix, iy)
end

function map.place_block(ix, iy, block_name, rotation)
    local def = blocks[block_name]
    if def and def.construction and not map.can_build(ix, iy) then
        return false
    end
    if map.network_client and map.network_client.host then
        return map.network_client.request_place_block(ix, iy, block_name, rotation)
    end
    return map.set_tile(ix, iy, block_name, rotation)
end

--- Generates a tile if it does not exist yet, and returns its block name.
--- Biome selection is driven by two value-noise fields (height + temperature).
--- Props are generated independently on the prop layer; `false` records an
--- empty prop so the tile is not queried again every frame.
---@param ix number integer tile x
---@param iy number integer tile y
---@return string|nil block name
local function getOrGenerateTile(ix, iy)
    local key = ix .. "," .. iy
    if not map.world[key] then
        map.world[key] = worldgen.block_at(map.seed, ix, iy)
    end
    if map.props[key] == nil then
        local prop_name = worldgen.prop_at(map.seed, ix, iy)
        map.props[key] = prop_name or false
        map.prop_rotation[key] = 0
        map.prop_hp[key] = prop_name and blocks[prop_name] and blocks[prop_name].hp or nil
    end

    return map.world[key]
end

--- Advances offline planted crops through their growth stages.
---@param dt number seconds since the previous frame
local function grow_crops_offline(dt)
    if not dt or dt <= 0 then return end
    local keys = {}
    for key in pairs(map.crop_timers) do keys[#keys + 1] = key end

    for _, key in ipairs(keys) do
        local name = map.props[key]
        local def = name and blocks[name]
        local crop_key = def and def.crop
        local crop = crop_key and crops[crop_key]
        if not crop or not def.crop_stage or def.crop_stage >= #crop.stages then
            map.crop_timers[key] = nil
        else
            local age = (map.crop_timers[key] or 0) + dt
            local stage = def.crop_stage
            while stage < #crop.stages do
                local interval = (crop.stage_times and crop.stage_times[stage])
                    or crop.stage_time or 5
                if interval <= 0 then interval = 0.001 end
                if age < interval then break end
                age = age - interval
                stage = stage + 1
            end
            if stage ~= def.crop_stage then
                local next_name = crop.stages[stage]
                map.props[key] = next_name
                map.prop_rotation[key] = 0
                local next_def = blocks[next_name]
                map.prop_hp[key] = next_def and next_def.hp or nil
            end
            if stage >= #crop.stages then
                map.crop_timers[key] = nil
            else
                map.crop_timers[key] = age
            end
        end
    end
end

--- Per-frame world update: generate visible tiles, then apply the block
--- effect (if any) under the player and every entity.
---@param camera_x number camera centre x in world pixels
---@param camera_y number camera centre y in world pixels
---@param dt number seconds since the previous frame
function map.update(camera_x, camera_y, dt)
    -- Half extents of the viewport, expressed in tiles.
    local half_w = math.ceil((screen.width / 2) / TileSize)
    local half_h = math.ceil((screen.height / 2) / TileSize)

    -- Camera origin converted to tile coordinates.
    local origin_x = math.floor(camera_x / TileSize)
    local origin_y = math.floor(camera_y / TileSize)

    -- Generate every tile currently visible around the camera.
    local server_connected = map.network_client and map.network_client.host
    if not server_connected then
        grow_crops_offline(dt)
        for ix = origin_x - half_w, origin_x + half_w do
            for iy = origin_y - half_h, origin_y + half_h do
                getOrGenerateTile(ix, iy)
            end
        end

        -- Offline fallback: the server normally owns natural spawning. When
        -- no server is running, spawn locally around the player instead.
        for i = #mobs.list, 1, -1 do
            local mob = mobs.list[i]
            if mob.natural then
                local dx, dy = mob.x - player.x, mob.y - player.y
                if dx * dx + dy * dy > 4000 * 4000 then
                    mobs.delete(i)
                end
            end
        end
        local natural_count = 0
        for _, mob in ipairs(mobs.list) do
            if mob.natural then natural_count = natural_count + 1 end
        end
        -- The local client is not connected in this fallback, so bypass the
        -- network request path and create entities right away.
        local function spawn_offline(args)
            local previous_client = mobs.network_client
            mobs.network_client = nil
            mobs.create(args)
            mobs.network_client = previous_client
        end
        spawning.update(dt, map.seed, player.x, player.y, natural_count, function(args)
            args.natural = true
            spawn_offline(args)
        end)

        -- Apples occasionally fall from trees around the player.
        local function prop_at(ix, iy)
            return map.props[ix .. "," .. iy] or nil
        end
        falling_apples.update(dt, player.x, player.y, prop_at, spawn_offline)
    end

    -- Applies the effect of the block standing under `entity` (e.g. a
    -- conveyor pushes it). Blocks without onStand are ignored.
    local function apply_block(entity)
        local block, _, rotation = map.block_at(entity.x, entity.y)
        if block and block.onStand then
            block.onStand(entity, dt, rotation)
        end
    end

    apply_block(player)
    if not mobs.network_client then
        for _, mob in ipairs(mobs.list) do
            apply_block(mob)
        end
    end

    -- Contact hazards (cactus blocks, floors and wild cacti). Online, the
    -- authoritative server applies the damage and sends player_damage.
    local function block_defs_at(entity)
        local key = math.floor(entity.x / TileSize) .. "," .. math.floor(entity.y / TileSize)
        local ground_name = map.world[key]
        local prop_name = map.props[key]
        return ground_name and blocks[ground_name],
            prop_name and blocks[prop_name]
    end
    if not server_connected then
        local ground_def, prop_def = block_defs_at(player)
        hazards.tick(player, dt, ground_def, prop_def, function(amount)
            player.hit(amount)
        end)
        for index = #mobs.list, 1, -1 do
            local mob = mobs.list[index]
            if mob.hp then
                local mob_ground, mob_prop = block_defs_at(mob)
                hazards.tick(mob, dt, mob_ground, mob_prop, function(amount)
                    mobs.damage(index, amount)
                end)
            end
        end
    end

    -- Hand interactions under the player: walking over a pebble picks it up,
    -- walking over a mature crop harvests it (no tool needed).
    local player_ix = math.floor(player.x / TileSize)
    local player_iy = math.floor(player.y / TileSize)
    local player_key = player_ix .. "," .. player_iy
    local prop_name = map.props[player_key]
    local prop_def = prop_name and blocks[prop_name]
    if prop_def and prop_def.pickup then
        local center_x = player_ix * TileSize + TileSize / 2
        local center_y = player_iy * TileSize + TileSize / 2
        local dx, dy = player.x - center_x, player.y - center_y
        if dx * dx + dy * dy <= 40 * 40 then
            map.pickup_prop(player_ix, player_iy)
        end
    elseif prop_def and prop_def.crop and prop_def.harvest then
        local center_x = player_ix * TileSize + TileSize / 2
        local center_y = player_iy * TileSize + TileSize / 2
        local dx, dy = player.x - center_x, player.y - center_y
        if dx * dx + dy * dy <= 40 * 40 then
            map.harvest_crop(player_ix, player_iy)
        end
    end
end

--- Returns the block definition (and its key) at the given world position.
---@param x number world x in pixels
---@param y number world y in pixels
---@return table|nil block block definition
---@return string|nil name block key (e.g. "convoyor")
---@return number|nil rotation tile rotation in quarter turns (0..3)
function map.block_at(x, y)
    local key = math.floor(x / TileSize) .. "," .. math.floor(y / TileSize)
    local name = map.world[key]
    return name and blocks[name], name, map.rotation[key] or 0
end

--- Returns the prop definition (and its key) at the given world position.
--- Props sit on their own layer; a tile can hold both a ground block and a prop.
---@param x number world x in pixels
---@param y number world y in pixels
---@return table|nil prop prop definition
---@return string|nil name prop key (e.g. "tree")
---@return number rotation prop rotation in quarter turns (0..3)
function map.prop_at(x, y)
    local key = math.floor(x / TileSize) .. "," .. math.floor(y / TileSize)
    local name = map.props[key]
    if not name then return nil end
    return blocks[name], name, map.prop_rotation[key] or 0
end

-- Ground shadow polygons of constructions, cached per shape/height/rotation.
local shadow_cache = {}

-- Shadow length in pixels per level of height (light comes from the top-left).
local SHADOW_OFFSET = 10

--- Convex hull (monotone chain) of a flat {x1, y1, x2, y2, ...} point list.
local function convex_hull(points)
    local pts = {}
    for i = 1, #points, 2 do pts[#pts + 1] = { points[i], points[i + 1] } end
    table.sort(pts, function(a, b)
        return a[1] < b[1] or (a[1] == b[1] and a[2] < b[2])
    end)
    local function cross(o, a, b)
        return (a[1] - o[1]) * (b[2] - o[2]) - (a[2] - o[2]) * (b[1] - o[1])
    end
    local lower, upper = {}, {}
    for _, p in ipairs(pts) do
        while #lower >= 2 and cross(lower[#lower - 1], lower[#lower], p) <= 0 do
            lower[#lower] = nil
        end
        lower[#lower + 1] = p
    end
    for i = #pts, 1, -1 do
        local p = pts[i]
        while #upper >= 2 and cross(upper[#upper - 1], upper[#upper], p) <= 0 do
            upper[#upper] = nil
        end
        upper[#upper + 1] = p
    end
    lower[#lower] = nil
    upper[#upper] = nil
    local flat = {}
    for _, list in ipairs({ lower, upper }) do
        for _, p in ipairs(list) do
            flat[#flat + 1] = p[1]
            flat[#flat + 1] = p[2]
        end
    end
    return flat
end

--- Shadow polygon of a construction, relative to its tile's top-left corner:
--- the hull of its footprint and of its top corners pushed away from the light.
local function construction_shadow(def, rotation)
    local cache_key = def.shape .. ":" .. (def.height or 1) .. ":" .. rotation
    local polygon = shadow_cache[cache_key]
    if polygon then return polygon end
    local shape = collision.shape_of(def)
    local nw, ne, se, sw = shape.corners(def, rotation)
    local T, k = TileSize, SHADOW_OFFSET
    polygon = convex_hull({
        0, 0, T, 0, T, T, 0, T,
        nw * k, nw * k, T + ne * k, ne * k, T + se * k, T + se * k, sw * k, T + sw * k,
    })
    shadow_cache[cache_key] = polygon
    return polygon
end

-- Visible constructions collected for the shadow pass (reused every frame).
local shadow_list = {}
local shadow_count = 0

--- Draws every collected shadow polygon (used as the stencil shape).
local function draw_shadow_shapes()
    for i = 1, shadow_count, 3 do
        love.graphics.push()
        love.graphics.translate(shadow_list[i], shadow_list[i + 1])
        love.graphics.polygon("fill", shadow_list[i + 2])
        love.graphics.pop()
    end
end

--- Draws the ground shadows of the visible constructions, before any prop,
--- so they fall on the ground and under neighbouring constructions.
--- Shadows are merged through the stencil buffer so overlapping shadows of a
--- wall do not darken twice.
local function draw_construction_shadows(origin_x, origin_y, half_w, half_h)
    shadow_count = 0
    for iy = origin_y - half_h, origin_y + half_h do
        for ix = origin_x - half_w, origin_x + half_w do
            local def, rotation = map.construction_at(ix, iy)
            if def and def.shadow then
                shadow_list[shadow_count + 1] = ix * TileSize
                shadow_list[shadow_count + 2] = iy * TileSize
                shadow_list[shadow_count + 3] = construction_shadow(def, rotation % 4)
                shadow_count = shadow_count + 3
            end
        end
    end
    if shadow_count == 0 then return end

    love.graphics.setColor(0, 0, 0, 0.3)
    if love.graphics.getCanvas() == nil then
        -- The screen has a stencil buffer: mark every shadow, then darken
        -- the marked pixels once.
        love.graphics.stencil(draw_shadow_shapes, "replace", 1)
        love.graphics.setStencilTest("greater", 0)
        love.graphics.rectangle("fill",
            (origin_x - half_w - 1) * TileSize, (origin_y - half_h - 1) * TileSize,
            (half_w * 2 + 3) * TileSize, (half_h * 2 + 3) * TileSize)
        love.graphics.setStencilTest()
    else
        draw_shadow_shapes()
    end
end

--- Draws one of the two prop passes (ground props or overhead props).
--- @param camera_x number camera centre x in world pixels
--- @param camera_y number camera centre y in world pixels
--- @param camera_zoom number current camera zoom (1 = 100%)
--- @param overhead boolean true selects above_player props, false the others
local function draw_props(camera_x, camera_y, camera_zoom, overhead)
    local half_w = math.ceil(((screen.width / camera_zoom) / 2) / TileSize)
    local half_h = math.ceil(((screen.height / camera_zoom) / 2) / TileSize)

    local origin_x = math.floor(camera_x / TileSize)
    local origin_y = math.floor(camera_y / TileSize)

    local tint = time.timer / 10000
    love.graphics.setColor(tint, tint, tint)

    if not overhead then
        draw_construction_shadows(origin_x, origin_y, half_w, half_h)
        love.graphics.setColor(tint, tint, tint)
    end

    -- Iterating rows from top to bottom lets lower props overlap the ones
    -- standing behind them.
    for iy = origin_y - half_h, origin_y + half_h do
        for ix = origin_x - half_w, origin_x + half_w do
            local key = ix .. "," .. iy
            local prop_name = map.props[key]
            local prop = prop_name and blocks[prop_name]
            local texture = prop and prop.texture
            if texture and (prop.above_player == true) == overhead then
                local s = assets.scale(texture, TileSize) * (prop.scale or 1)
                local rotation = (map.prop_rotation[key] or 0) * math.pi / 2
                local draw_x = ix * TileSize + TileSize / 2
                local draw_y = iy * TileSize + TileSize / 2
                local origin_y_px = texture:getHeight() / 2

                if prop.anchor == "bottom" then
                    -- Root the sprite at the bottom edge of its tile.
                    draw_y = iy * TileSize + TileSize
                    origin_y_px = texture:getHeight()
                end

                love.graphics.draw(texture, draw_x, draw_y, rotation, s, s,
                    texture:getWidth() / 2, origin_y_px)

                -- Props with HP (trees) get a bar above their sprite only
                -- once they are damaged.
                local hp = prop.hp and (map.prop_hp[key] or prop.hp)
                if hp and hp < prop.hp then
                    local sprite_top = draw_y - origin_y_px * s
                    healthbar.draw(draw_x, sprite_top - 10, hp, prop.hp, 40, 5)
                    -- healthbar.draw() resets the colour: restore the tint.
                    love.graphics.setColor(tint, tint, tint)
                end
            end
        end
    end

    love.graphics.setColor(1, 1, 1)
end

--- Draws every visible ground tile and the props that sit at ground level
--- (below the player and mobs), honouring rotation and the day/night tint.
---@param camera_x number camera centre x in world pixels
---@param camera_y number camera centre y in world pixels
---@param camera_zoom number current camera zoom (1 = 100%)
function map.draw(camera_x, camera_y, camera_zoom)
    local half_w = math.ceil(((screen.width / camera_zoom) / 2) / TileSize)
    local half_h = math.ceil(((screen.height / camera_zoom) / 2) / TileSize)

    local origin_x = math.floor(camera_x / TileSize)
    local origin_y = math.floor(camera_y / TileSize)

    -- Day/night cycle: the whole world is tinted by the clock.
    love.graphics.setColor(time.timer / 10000, time.timer / 10000, time.timer / 10000)

    -- Ground layer.
    for ix = origin_x - half_w, origin_x + half_w do
        for iy = origin_y - half_h, origin_y + half_h do
            local key = ix .. "," .. iy
            local block_name = map.world[key]
            local texture = block_name and blocks[block_name] and blocks[block_name].texture
            if texture then
                local s = assets.scale(texture, TileSize)
                local rotation = (map.rotation[key] or 0) * math.pi / 2
                -- Rotate around the tile centre so the tile stays in place.
                love.graphics.draw(texture,
                    ix * TileSize + TileSize / 2,
                    iy * TileSize + TileSize / 2,
                    rotation, s, s,
                    texture:getWidth() / 2, texture:getHeight() / 2)
            end
        end
    end

    love.graphics.setColor(1, 1, 1)

    -- Ground props are drawn on top of the ground but below entities.
    draw_props(camera_x, camera_y, camera_zoom, false)
end

--- Draws overhead props (prop.above_player) after the player and mobs, so
--- tree crowns for example cover entities walking underneath.
---@param camera_x number camera centre x in world pixels
---@param camera_y number camera centre y in world pixels
---@param camera_zoom number current camera zoom (1 = 100%)
function map.draw_overhead(camera_x, camera_y, camera_zoom)
    draw_props(camera_x, camera_y, camera_zoom, true)
end

return map
