--[[
    items.lua — item definitions, keyed by inventory name.

    Common fields:
      * name         — display name shown nowhere critical (not the lookup key)
      * type         — behaviour handler in src/data/itemType.lua ("block",
                       "stat"), or "custom" to use this item's own onUse
      * isConsumable — decrements the stack by 1 on each use
      * texture      — love.Image, filled in by engine/assets.lua
    Custom items provide `onUse(x, y)` where x/y are the mouse position.
]]

local assets = require("engine.assets")

local items = {
    -- Drops a rock item on the ground at the mouse position.
    rock = {
        name = "rock",
        isConsumable = true,
        onUse = function(x, y)
        	local mobs = require("engine.mobs")
            local camera = require("src.core.camera")
            local screen = require("engine.screen")
            mobs.create({x = (x + camera.x) - screen.width / 2, y = (y + camera.y) - screen.height / 2, name = "rock", item = "rock", type = "item"})
        end
    },
    -- Placeable blocks: handled by itemType.block.
    stone = {
        name = "Stone",
        isConsumable = false,
        type = "block"
    },
    sand = {
        name = "Stone",
        isConsumable = false,
        type = "block"
    },
    grass = {
        name = "Stone",
        isConsumable = false,
        type = "block"
    },
    water = {
        name = "Water",
        isConsumable = false,
        type = "block"
    },
    snow = {
        name = "Stone",
        isConsumable = false,
        type = "block"
    },
    convoyor = {
        name = "Convoyor",
        isConsumable = false,
        type = "block"
    },
    -- Spawns a snowman at the mouse position.
    snowflake = {
        name = "Snowflake",
        type = "custom",
        isConsumable = false,
        onUse = function(x, y)
        	local mobs = require("engine.mobs")
            local camera = require("src.core.camera")
            local screen = require("engine.screen")
            mobs.create({x = (x + camera.x) - screen.width / 2, y = (y + camera.y) - screen.height / 2, type = "snowman"})
        end
        },
    -- Heals the player (handled by itemType.stat).
    apple = {
        name = "Apple",
        isConsumable = true,
        type = "stat",
        amount = 13,
        stat = "hp",
		},
    mushroom = { name = "mushroom"},
    -- Teleports the player towards the mouse (a small dash).
    turnip = {
        name = "turnip",
        type = "custom",
        isConsumable = true,
        onUse = function(x, y)
        	assets.audios.sfx.crunch:stop()
        	assets.audios.sfx.crunch:play()
            local player = require("src.core.player")
            local screen = require("engine.screen")
            local camera = require("src.core.camera")
            player.x = player.x + ((screen.mouse.x - (screen.width / 2)) / camera.zoom)
            player.y = player.y + ((screen.mouse.y - (screen.height / 2)) / camera.zoom)
        end
    },
    -- Melee weapon: damages every entity within 100 pixels of the player.
    sword = {
        name = "sword",
        type = "custom",
        isConsumable = false,
        onUse = function(x, y)
            assets.audios.sfx.swing:stop()
            assets.audios.sfx.swing:play()
            local mobs = require("engine.mobs")
            local player = require("src.core.player")
            for id, mob in ipairs(mobs.list) do
                local dx = mobs.list[id].x - player.x
                local dy = mobs.list[id].y - player.y
                -- sqrt(dx² + dy²) expressed through exp/log.
                mobs.list[id].distance = math.exp(0.5 * math.log(dx * dx + dy * dy))
                if mobs.list[id].distance < 100 then
                    mobs.damage(id, 10)
                    assets.audios.sfx.bell:stop()
                    assets.audios.sfx.bell:play()
                end
            end
        end
    },
    pumpkin = {name = "pumpkin", type = "custom", texture = assets.textures.pumpkin},
    slingshot = { name = "slingshot", texture = assets.textures.slingshot},

}
return items
