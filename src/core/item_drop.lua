--[[
    item_drop.lua — drops inventory items on the ground.

    Pressing the drop key drops one unit from the selected hotbar slot; with
    Ctrl held the whole stack is dropped at once. The item is tossed slightly
    in front of the player and gets a short pickup delay, so it is not
    immediately vacuumed back into the inventory (Minecraft-like behaviour).

    Online, mobs.create() forwards the spawn to the server; the inventory is
    only decremented once the request was actually sent.
]]

local inventory = require("engine.inventory")
local items = require("src.data.items")
local player = require("src.core.player")

local item_drop = {}

-- How far in front of the player the item is thrown, in pixels. This is
-- intentionally larger than the 50 px pickup radius.
item_drop.distance = 80

-- Seconds before the dropped item can be picked up again.
item_drop.pickup_delay = 0.75

--- Drops an item from one inventory slot.
---@param index integer slot index in inventory.list
---@param all boolean|nil drop the whole stack instead of one unit
---@return boolean dropped true when the item entity was created/requested
function item_drop.drop_slot(index, all)
    local slot = inventory.list[index]
    if not slot or not slot.name then return false end
    -- Only items known to items.lua can be represented on the ground.
    if not items[slot.name] then return false end

    local number = slot.number or 1
    if number == 0 then
        -- Clean up a stale empty stack instead of spawning nothing.
        inventory.list[index] = {}
        return false
    end

    -- A negative number is the creative "infinite" marker: the stack stays
    -- infinite and still yields one item per drop.
    local count
    if number < 0 then
        count = 1
    elseif all then
        count = number
    else
        count = 1
    end

    local angle = player.rotation or 0
    local mobs = require("engine.mobs")
    local spawned = mobs.create({
        type = "item",
        item = slot.name,
        name = slot.name,
        x = player.x + math.cos(angle) * item_drop.distance,
        y = player.y + math.sin(angle) * item_drop.distance,
        count = count,
        pickup_delay = item_drop.pickup_delay,
    })
    if not spawned then return false end

    if number < 0 then
        -- Infinite stacks are left untouched.
    elseif count >= number then
        inventory.list[index] = {}
    else
        slot.number = number - count
    end
    return true
end

--- Drops the currently selected hotbar item.
---@param all boolean|nil drop the whole stack instead of one unit
---@return boolean dropped
function item_drop.drop_selected(all)
    return item_drop.drop_slot(inventory.selected, all)
end

return item_drop
