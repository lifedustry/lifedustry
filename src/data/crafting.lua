--[[
    crafting.lua — crafting recipes shown in the recipe-list crafting menu.

    Each recipe combines two different item keys (order does not matter) into
    one result item. Identical items cannot be combined directly.

    Add a recipe with:
        crafting.add("item_a", "item_b", "result_item", count)
    Optional input amounts:
        crafting.add("item_a", "item_b", "result_item", count, amount_a, amount_b)
]]

local crafting = {}

--- Recipe table, keyed by the alphabetically sorted "a+b" pair.
crafting.recipes = {}

--- Ordered list of recipes for the crafting menu.
crafting.list = {}

--- Builds the lookup key for an item pair.
---@param a string
---@param b string
---@return string
local function recipe_key(a, b)
    if a > b then a, b = b, a end
    return a .. "+" .. b
end

--- Registers a recipe between two different items.
---@param a string first item key
---@param b string second item key
---@param result string item key
---@param count number|nil result stack size (default 1)
---@param amount_a number|nil required amount of item a (default 1)
---@param amount_b number|nil required amount of item b (default 1)
---@return table recipe
function crafting.add(a, b, result, count, amount_a, amount_b)
    local recipe = {
        inputs = { a, b },
        input_counts = { amount_a or 1, amount_b or 1 },
        result = result,
        count = count or 1,
    }
    crafting.recipes[recipe_key(a, b)] = recipe
    crafting.list[#crafting.list + 1] = recipe
    return recipe
end

--- Returns the required ingredients of a recipe as { name, count } entries.
---@param recipe table
---@return { name: string, count: number }[]
function crafting.ingredients(recipe)
    local result = {}
    local counts = recipe.input_counts or {}
    for index, name in ipairs(recipe.inputs or {}) do
        result[#result + 1] = { name = name, count = counts[index] or 1 }
    end
    return result
end

--- Returns the recipe for two items, or nil when they cannot be fused.
---@param a string|nil
---@param b string|nil
---@return table|nil
function crafting.find(a, b)
    if not a or not b or a == b then return nil end
    return crafting.recipes[recipe_key(a, b)]
end

-- Example recipes using the existing item set.
crafting.add("rock", "stick", "sword")          -- stone tool
crafting.add("grass", "stick", "bush")          -- planted decoration
crafting.add("water", "snowflake", "snow")      -- frozen block
crafting.add("rock", "sand", "stone")           -- compacted stone
crafting.add("grass", "water", "wheat_seeds", 3) -- farm seeds
crafting.add("grass", "rock", "turnip_seeds", 3) -- farm seeds
crafting.add("wheat", "water", "bread")          -- farm food
crafting.add("stick", "pebble", "wood_block", 1, 4, 1)     -- planks pegged together
crafting.add("wood_block", "bush", "wood_ramp", 2, 2, 1)   -- logs lashed with vines
crafting.add("cactus", "sand", "cactus_block", 2, 1, 1)     -- packed cactus blocks
crafting.add("cactus", "stone", "cactus_floor", 4, 1, 1)    -- woven cactus floor

return crafting
