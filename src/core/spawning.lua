--[[
    spawning.lua — natural mob spawning shared by offline and server worlds.

    Spawn attempts happen on a timer around the player. A candidate point is
    picked outside the immediate view, its biome is resolved with
    worldgen.biome_at(), and the biome's `mob` type is spawned there. Both the
    offline map and the authoritative server use this module so the rules stay
    identical; only the actual creation call differs.
]]

local biomes = require("src.data.biomes")
local entities = require("src.data.entities")
local worldgen = require("src.core.worldgen")

local spawning = {}

-- Must match the tile size used by src/core/map.lua.
local TILE_SIZE = 64

spawning.config = {
    -- Seconds between two spawn attempts.
    interval = 3,
    -- Maximum number of naturally spawned mobs alive at once.
    max_mobs = 14,
    -- Spawn ring around the player, in pixels. The minimum keeps mobs just
    -- outside the default camera view so they do not pop in on screen.
    min_distance = 520,
    max_distance = 1100,
    -- Candidate points tried per attempt before giving up.
    attempts = 6,
}

-- Time accumulated since the last spawn attempt.
local spawn_timer = 0

--- Random integer helper (LÖVE when available, plain Lua on standalone server).
local function random_int(min, max)
    if love and love.math and love.math.random then
        return love.math.random(min, max)
    end
    return math.random(min, max)
end

--- Picks a random natural spawn around a world position.
---@param seed number|string world seed
---@param center_x number world x in pixels
---@param center_y number world y in pixels
---@param rng fun(min: number, max: number): number|nil random integer source
---@return table|nil args spawn arguments ({ type, x, y, biome }), or nil
function spawning.pick(seed, center_x, center_y, rng)
    rng = rng or random_int
    local config = spawning.config

    for _ = 1, config.attempts do
        local angle = (rng(0, 1000000) / 1000000) * math.pi * 2
        local distance = rng(config.min_distance, config.max_distance)
        local x = center_x + math.cos(angle) * distance
        local y = center_y + math.sin(angle) * distance
        local ix = math.floor(x / TILE_SIZE)
        local iy = math.floor(y / TILE_SIZE)
        local biome = worldgen.biome_at(seed, ix, iy)

        if biome and biome.mob and entities[biome.mob] then
            return {
                type = biome.mob,
                x = ix * TILE_SIZE + TILE_SIZE / 2,
                y = iy * TILE_SIZE + TILE_SIZE / 2,
                biome = biome,
            }
        end
    end
end

--- Resets the spawn timer (called when a world is loaded).
function spawning.reset()
    spawn_timer = 0
end

--- Advances natural spawning.
---@param dt number seconds since the previous frame
---@param seed number|string world seed
---@param center_x number world x in pixels (usually the player)
---@param center_y number world y in pixels
---@param count number current number of natural mobs alive
---@param spawn fun(args: table) entity creation callback
---@return boolean spawned true when a mob was spawned
function spawning.update(dt, seed, center_x, center_y, count, spawn)
    if not spawn then return false end

    spawn_timer = spawn_timer + math.max(0, tonumber(dt) or 0)
    if spawn_timer < spawning.config.interval then return false end
    spawn_timer = spawn_timer - spawning.config.interval

    if count >= spawning.config.max_mobs then return false end

    local args = spawning.pick(seed, center_x, center_y)
    if not args then return false end

    spawn(args)
    return true
end

return spawning
