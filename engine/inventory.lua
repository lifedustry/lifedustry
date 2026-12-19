--[[
    inventory.lua — the player's inventory container.

    inventory.list is a plain array of slots. A slot is either:
      * { name = "apple", number = 5 } — an item stack
      * {}                              — an empty slot
    A `number` of -1 means "infinite" (creative / starting items).
]]

local assets = require("engine.assets")
local screen = require("engine.screen")
local items = require("src.data.items")

local inventory = {}

-- Default starting inventory: most entries are infinite (-1).
inventory.list = {
    [1] = {name = "apple", number = -1},
    [2] = {name = "snowflake", number = -1},
    [3] = {name = "sword", number = 1},
    [4] = {name = "water", number = -1},
    [5] = {name = "stone", number = -1},
    [6] = {name = "grass", number = -1},
    [7] = {name = "sand", number = -1},
    [8] = {name = "snow", number = -1},
    [9] = {name = "tree", number = -1},
    [10] = {name = "rock", number = -1}
}

-- Index of the currently selected hotbar slot.
inventory.selected = 1

--- Adds `numberToAdd` units of an item to the inventory.
--- Existing stacks are incremented; otherwise the first empty slot is used,
--- and failing that a new slot is appended.
---@param itemToAdd string|nil item key (from src/data/items.lua)
---@param numberToAdd number how many to add
function inventory.add(itemToAdd, numberToAdd)
	inventory.FirstEmpty = nil

	if not itemToAdd then return end -- nothing to add (misconfigured item)

    for i, item in ipairs(inventory.list) do
        -- Remember the first empty slot in case the item is not found.
        if not item.name and not inventory.FirstEmpty then
            inventory.FirstEmpty = i
        end
        if itemToAdd == item.name then
            -- -1 means "infinite": restart from 0, otherwise -1 + 1 = 0 and
            -- the item would be lost.
            local number = item.number or 0
            if number < 0 then number = 0 end
            inventory.list[i].number = number + numberToAdd
            return
        end
    end

    -- New item: use the first empty slot, or append a new one.
    inventory.list[inventory.FirstEmpty or #inventory.list + 1] = {name = itemToAdd, number = numberToAdd}
end

--- Empties the whole inventory.
function inventory.clear()
    inventory.list = {}
end

return inventory
