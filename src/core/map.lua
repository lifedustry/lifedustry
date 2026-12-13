--[[
    map.lua — infinite, procedurally generated tile world.

    Tiles are stored in a sparse table keyed by "ix,iy" (integer tile
    coordinates) and are generated on demand as the camera moves. Each tile
    only remembers its texture; the block definition is recovered later by
    comparing texture identities (see map.block_at).
]]

local biomes = require("src.data.biomes")
local blocks = require("src.data.blocks")
local screen = require("engine.screen")
local mobs = require("engine.mobs")
local assets = require("engine.assets")
local player = require("src.core.player")
local time = require("src.core.time")

local map = {}

-- Size in pixels of one tile, used everywhere for world <-> tile conversion.
local TileSize = 64

--- Sparse world storage: map.world["ix,iy"] = love.Image (the tile texture).
map.world = {}

--- Rotation of each tile, in quarter turns (0 = 0°, 1 = 90°, 2 = 180°, 3 = 270°).
--- Only rotatable blocks (e.g. the conveyor) actually use a non-zero value.
map.rotation = {}

--- Rotation applied to the next placed block. Cycled with the a / e keys.
map.place_rotation = 0

--- Generates a tile if it does not exist yet, and returns its texture.
--- Biome selection is driven by two value-noise fields (height + temperature).
---@param ix number integer tile x
---@param iy number integer tile y
---@return love.Image|nil texture
local function getOrGenerateTile(ix, iy)
    local key = ix .. "," .. iy
    if not map.world[key] then
        -- Low-frequency noise: 0..1, stable for a given seed and coordinate.
        local height = love.math.noise((ix + map.seed) / 100, (iy + map.seed) / 100)
        local temp = love.math.noise((ix + map.seed) / 200, (iy + map.seed) / 200)

        -- First biome whose height and temperature ranges both match wins.
        for list, _ in ipairs(biomes) do
            if height > biomes[list].noises.height.min and height < biomes[list].noises.height.max then
                if temp > biomes[list].noises.temperature.min and temp < biomes[list].noises.temperature.max then
                    map.world[key] = blocks[biomes[list].floor].texture
                end
            end
        end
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
    for ix = origin_x - half_w, origin_x + half_w do
        for iy = origin_y - half_h, origin_y + half_h do
            getOrGenerateTile(ix, iy)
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
end

--- Returns the block definition (and its key) at the given world position.
--- The lookup works by texture identity, since tiles only store their image.
---@param x number world x in pixels
---@param y number world y in pixels
---@return table|nil block block definition
---@return string|nil name block key (e.g. "convoyor")
---@return number|nil rotation tile rotation in quarter turns (0..3)
function map.block_at(x, y)
    local key = math.floor(x / TileSize) .. "," .. math.floor(y / TileSize)
    local texture = map.world[key]
    if not texture then return nil end

    for name, block in pairs(blocks) do
        if block.texture == texture then
            return block, name, map.rotation[key] or 0
        end
    end
end

--- Draws every visible tile, honouring its rotation and the day/night tint.
---@param camera_x number camera centre x in world pixels
---@param camera_y number camera centre y in world pixels
---@param camera_zoom number current camera zoom (1 = 100%)
function map.draw(camera_x, camera_y, camera_zoom)
    local half_w = math.ceil(((screen.width / camera_zoom) / 2) / TileSize)
    local half_h = math.ceil(((screen.height / camera_zoom) / 2) / TileSize)

    local origin_x = math.floor(camera_x / TileSize)
    local origin_y = math.floor(camera_y / TileSize)

    for ix = origin_x - half_w, origin_x + half_w do
        for iy = origin_y - half_h, origin_y + half_h do
            local key = ix .. "," .. iy
            local texture = map.world[key]
            if texture then
                -- Day/night cycle: the whole world is tinted by the clock.
                love.graphics.setColor(time.timer / 10000, time.timer / 10000, time.timer / 10000)
                local s = assets.scale(texture, TileSize)
                local rotation = (map.rotation[key] or 0) * math.pi / 2
                -- Rotate around the tile centre so the tile stays in place.
                love.graphics.draw(texture,
                    ix * TileSize + TileSize / 2,
                    iy * TileSize + TileSize / 2,
                    rotation, s, s,
                    texture:getWidth() / 2, texture:getHeight() / 2)
                love.graphics.setColor(1, 1, 1)
            end
        end
    end
end

return map
