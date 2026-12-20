--[[
    itemType.lua — shared item behaviours, keyed by `item.type`.

    items.lua sets each item's `type`; when the item is clicked the hotbar calls
    itemType[type].onUse(itemKey). Types:
      * "stat"  — permanently modifies a player stat (e.g. health)
      * "block" — places a block in the world at the mouse position
    Items of type "custom" are handled directly by their own onUse in items.lua.
]]

local items = require("src.data.items")

local itemType = {
    --- Stat item: adds `amount` to `player[stat]`.
    stat = {
        onUse = function(item)
            local player = require("src.core.player")
            local inventory = require("engine.inventory")
            local assets = require("engine.assets")

            -- The stat name and the value are defined per item in items.lua.
            stat = items[inventory.list[inventory.selected].name].stat
            amount = items[inventory.list[inventory.selected].name].amount
            assets.audios.sfx.bell:stop()
            assets.audios.sfx.bell:play()

            player[stat] = player[stat] + amount

            -- Keep the multiplayer server's authoritative HP in sync.
            if stat == "hp" then
                local client = package.loaded["src.net.client"]
                if client and client.request_heal then
                    client.request_heal(amount)
                end
            end
        end,
    },

    --- Seed item: plants its crop on the targeted grass tile.
    -- Returns true when planting was accepted so the hotbar consumes one seed.
    seed = {
        onUse = function(item)
            local map = require("src.core.map")
            local camera = require("src.core.camera")
            local screen = require("engine.screen")
            local def = items[item]
            if not def or not def.crop then return false end

            local world_x = (screen.mouse.x - screen.width / 2) / camera.zoom + camera.x
            local world_y = (screen.mouse.y - screen.height / 2) / camera.zoom + camera.y
            local ix = math.floor(world_x / 64)
            local iy = math.floor(world_y / 64)
            return map.plant_crop(ix, iy, def.crop)
        end,
    },

    --- Block item: writes the block texture (and its rotation) into the map.
    block = {
        onUse = function(item)
            local map = require("src.core.map")
            local camera = require("src.core.camera")
            local screen = require("engine.screen")

            -- Convert the mouse position from screen space to world space,
            -- taking the camera position and zoom into account.
            local world_x = (screen.mouse.x - screen.width / 2) / camera.zoom + camera.x
            local world_y = (screen.mouse.y - screen.height / 2) / camera.zoom + camera.y
            local x_place = math.floor(world_x / 64)
            local y_place = math.floor(world_y / 64)

            -- A refused placement (e.g. a construction on an occupied tile)
            -- returns false so the hotbar does not consume the item.
            return map.place_block(x_place, y_place, item, map.place_rotation) ~= false
        end,
    },
}

return itemType
