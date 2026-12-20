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
local worldgen = require("src.core.worldgen")
local screen = require("engine.screen")
local mobs = require("engine.mobs")
local assets = require("engine.assets")
local player = require("src.core.player")
local time = require("src.core.time")
local healthbar = require("src.ui.healthbar")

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

--- Rotation applied to the next placed block. Cycled with the a / e keys.
map.place_rotation = 0
map.network_client = nil

-- Tiles awaiting a server pickup acknowledgement (online mode).
local pending_pickups = {}

function map.reset(seed)
    map.world = {}
    map.rotation = {}
    map.props = {}
    map.prop_rotation = {}
    map.prop_hp = {}
    map.seed = tonumber(seed)
    pending_pickups = {}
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
    pending_pickups[key] = nil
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

    require("engine.inventory").add(def.pickup, 1)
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
---@return string|nil name prop key
---@return number|nil ix prop tile x
---@return number|nil iy prop tile y
function map.find_prop(x, y, prop_name, radius)
    radius = radius or TileSize / 2
    local center_x = math.floor(x / TileSize)
    local center_y = math.floor(y / TileSize)
    local reach = math.ceil(radius / TileSize)
    local best_name, best_ix, best_iy, best_dist

    for ix = center_x - reach, center_x + reach do
        for iy = center_y - reach, center_y + reach do
            local name = map.props[ix .. "," .. iy]
            if name and (not prop_name or name == prop_name) then
                local dx = x - (ix * TileSize + TileSize / 2)
                local dy = y - (iy * TileSize + TileSize / 2)
                local dist = dx * dx + dy * dy
                if dist <= radius * radius and (not best_dist or dist < best_dist) then
                    best_name, best_ix, best_iy, best_dist = name, ix, iy, dist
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
    local name, ix, iy = map.find_prop(x, y, prop_name, radius)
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
        return true, name, ix, iy, 0
    end

    map.prop_hp[key] = hp
    return false, name, ix, iy, hp
end

function map.place_block(ix, iy, block_name, rotation)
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
        for ix = origin_x - half_w, origin_x + half_w do
            for iy = origin_y - half_h, origin_y + half_h do
                getOrGenerateTile(ix, iy)
            end
        end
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

    -- Hand pickup: walking over a pebble collects it (no tool needed).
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
