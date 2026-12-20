--[[
    crafting.lua — crafting recipes for the 2D crafting table.

    Each recipe combines two different item keys (order does not matter) into
    one result item. Identical items do not need recipes: dropping one on the
    other simply merges their stack counts in src/ui/hud/crafting_ui.lua.

    Add a recipe with:
        crafting.add("item_a", "item_b", "result_item", count)
]]

local crafting = {}

--- Recipe table, keyed by the alphabetically sorted "a+b" pair.
crafting.recipes = {}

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
---@param result string result item key
---@param count number|nil result stack size (default 1)
function crafting.add(a, b, result, count)
    crafting.recipes[recipe_key(a, b)] = {
        inputs = { a, b },
        result = result,
        count = count or 1,
    }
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

return crafting
