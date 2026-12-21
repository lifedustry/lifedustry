--[[
    gathering.lua — shared drop/pickup roll helpers for gatherable props.

    `drops` entries are `{ item = key, min = n, max = n, chance = p? }` where
    the optional `chance` is a probability between 0 and 1. Pickups use the
    prop definition's `pickup`, `pickup_min` and `pickup_max` fields.
]]

local gathering = {}

local function as_int(value, default)
    local number = tonumber(value)
    if not number then return default end
    return math.max(0, math.floor(number))
end

local function roll(random, min_count, max_count)
    local low = math.max(1, as_int(min_count, 1))
    local high = math.max(low, as_int(max_count, low))
    local random_fn = random or math.random
    if high <= low then return low end
    return random_fn(low, high)
end

--- Returns the rolled item list `{ { item = key, count = n }, ... }` for a
--- gatherable prop definition.
---@param definition table block definition with `drops`
---@param random fun(a: number, b: number): number|nil RNG (defaults to math.random)
---@return { item: string, count: number }[]
function gathering.roll_drops(definition, random)
    local result = {}
    if not definition or not definition.drops then return result end
    for _, drop in ipairs(definition.drops) do
        if drop and drop.item then
            local allowed = true
            if drop.chance then
                local random_fn = random or math.random
                allowed = (random_fn(0, 10000) / 10000) <= drop.chance
            end
            if allowed then
                local count = roll(random, drop.min or 1, drop.max or drop.min or 1)
                if count > 0 then
                    result[#result + 1] = { item = drop.item, count = count }
                end
            end
        end
    end
    return result
end

--- Returns how many units a hand/walk-over pickup grants.
---@param definition table block definition with `pickup`
---@param random fun(a: number, b: number): number|nil RNG (defaults to math.random)
---@return number count (0 when the prop is not pickable)
function gathering.roll_pickup_count(definition, random)
    if not definition or not definition.pickup then return 0 end
    return roll(random, definition.pickup_min or 1, definition.pickup_max or 1)
end

return gathering
