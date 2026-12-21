--[[
    falling_apples.lua — trees occasionally drop apples near the player.

    Every interval, a random tree around the player is chosen and has a chance
    to drop an apple item on the ground. The item uses the existing ground-item
    entity, so walking over it collects it. The same rules run on the offline
    map and on the authoritative server.
]]

local falling_apples = {}

-- Must match the tile size used by src/core/map.lua.
local TILE_SIZE = 64

falling_apples.config = {
    -- Seconds between two apple-drop attempts.
    interval = 5,
    -- Probability (0..1) that the chosen tree drops an apple.
    chance = 0.4,
    -- Search radius around the player, in tiles.
    radius = 8,
    -- Random offset around the tree trunk, in pixels.
    offset = 16,
}

-- Time accumulated since the last attempt.
local drop_timer = 0

--- Random integer helper (LÖVE when available, plain Lua on standalone server).
local function random_int(min, max)
    if love and love.math and love.math.random then
        return love.math.random(min, max)
    end
    return math.random(min, max)
end

--- Resets the drop timer (called when a world is loaded).
function falling_apples.reset()
    drop_timer = 0
end

--- Picks a nearby tree and rolls for an apple drop.
---@param center_x number world x in pixels (usually the player)
---@param center_y number world y in pixels
---@param prop_at fun(ix: number, iy: number): string|boolean|nil prop lookup
---@param rng fun(min: number, max: number): number|nil random integer source
---@return table|nil args item spawn arguments ({ type = "item", item = "apple", ... })
function falling_apples.pick(center_x, center_y, prop_at, rng)
    if not prop_at then return nil end
    rng = rng or random_int
    local config = falling_apples.config

    local center_ix = math.floor(center_x / TILE_SIZE)
    local center_iy = math.floor(center_y / TILE_SIZE)
    local radius = config.radius
    local trees = {}

    for ix = center_ix - radius, center_ix + radius do
        for iy = center_iy - radius, center_iy + radius do
            if prop_at(ix, iy) == "tree" then
                trees[#trees + 1] = { ix = ix, iy = iy }
            end
        end
    end

    if #trees == 0 then return nil end
    if rng(1, 10000) / 10000 > config.chance then return nil end

    local tree = trees[rng(1, #trees)]
    local x = tree.ix * TILE_SIZE + TILE_SIZE / 2
        + rng(-config.offset, config.offset)
    local y = tree.iy * TILE_SIZE + TILE_SIZE / 2
        + rng(-config.offset, config.offset)

    return { type = "item", item = "apple", x = x, y = y }
end

--- Advances tree apple drops.
---@param dt number seconds since the previous frame
---@param center_x number world x in pixels
---@param center_y number world y in pixels
---@param prop_at fun(ix: number, iy: number): string|boolean|nil prop lookup
---@param spawn fun(args: table) item creation callback
---@param rng fun(min: number, max: number): number|nil random integer source
---@return boolean dropped true when an apple was dropped
function falling_apples.update(dt, center_x, center_y, prop_at, spawn, rng)
    if not spawn then return false end

    drop_timer = drop_timer + math.max(0, tonumber(dt) or 0)
    if drop_timer < falling_apples.config.interval then return false end
    drop_timer = drop_timer - falling_apples.config.interval

    local args = falling_apples.pick(center_x, center_y, prop_at, rng)
    if not args then return false end

    spawn(args)
    return true
end

return falling_apples
