--[[
    items.lua — item definitions, keyed by inventory name.

    Common fields:
      * name         — display name shown nowhere critical (not the lookup key)
      * type         — behaviour handler in src/data/itemType.lua ("block",
                       "stat"), or "custom" to use this item's own onUse
      * isConsumable — decrements the stack by 1 on each use
      * axe          — damage dealt per hit to props with hp (e.g. trees)
      * texture      — love.Image, filled in by engine/assets.lua
    Custom items provide `onUse(x, y)` where x/y are the mouse position.
]]

local assets = require("engine.assets")
local collectibles = require("src.data.collectibles")

local items
items = {
    -- Throw at a tree to chop it and get sticks, or simply drop the rock.
    rock = {
        name = "rock",
        type = "custom",
        isConsumable = true,
        axe = 10, -- damage per hit against props with hp
        onUse = function(x, y)
            local map = require("src.core.map")
            local camera = require("src.core.camera")
            local screen = require("engine.screen")
            local world_x = (x - screen.width / 2) / camera.zoom + camera.x
            local world_y = (y - screen.height / 2) / camera.zoom + camera.y

            local _, prop_name, ix, iy =
                map.hit_prop(world_x, world_y, items.rock.axe, nil, 50)
            if prop_name then
                assets.audios.sfx.hit:stop()
                assets.audios.sfx.hit:play()
                return
            end

            -- No tree under the cursor: drop the rock at the mouse position.
            local mobs = require("engine.mobs")
            mobs.create({
                x = world_x,
                y = world_y,
                name = "rock",
                item = "rock",
                type = "item",
            })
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
    -- Cactus material and its crafted placeable blocks. Harvested wild cacti
    -- drop `cactus`; recipes turn it into a damaging block or floor.
    cactus = {
        name = "Cactus",
        isConsumable = true,
        type = "block"
    },
    cactus_block = {
        name = "Cactus Block",
        isConsumable = true,
        type = "block"
    },
    cactus_floor = {
        name = "Cactus Floor",
        isConsumable = true,
        type = "block"
    },
    -- Prop-layer decorations: placed on top of the ground block.
    tree = {
        name = "Tree",
        isConsumable = false,
        type = "block"
    },
    bush = {
        name = "Bush",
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
    -- Hand-picked small stone gathered from pebble props on the ground.
    pebble = {
        name = "Pebble",
        isConsumable = false,
    },
    mushroom = { name = "mushroom"},
    -- Farming: seeds are planted on grass and grow into harvestable crops.
    wheat_seeds = {
        name = "Wheat Seeds",
        type = "seed",
        crop = "wheat",
        isConsumable = true,
    },
    turnip_seeds = {
        name = "Turnip Seeds",
        type = "seed",
        crop = "turnip",
        isConsumable = true,
    },
    wheat = {
        name = "Wheat",
        isConsumable = false,
    },
    -- Baked from farmed wheat; restores health when eaten.
    bread = {
        name = "Bread",
        type = "stat",
        isConsumable = true,
        amount = 25,
        stat = "hp",
    },
    -- Crafting material dropped by trees chopped with a rock.
    stick = {
        name = "Stick",
        isConsumable = false,
    },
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
    -- Melee weapon: damages every entity within 100 pixels of the player and
    -- can also chop a tree under the cursor.
    sword = {
        name = "sword",
        type = "custom",
        isConsumable = false,
        axe = 20, -- damage per hit against props with hp
        onUse = function(x, y)
            assets.audios.sfx.swing:stop()
            assets.audios.sfx.swing:play()
            local map = require("src.core.map")
            local camera = require("src.core.camera")
            local screen = require("engine.screen")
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

            local world_x = (x - screen.width / 2) / camera.zoom + camera.x
            local world_y = (y - screen.height / 2) / camera.zoom + camera.y
            local _, prop_name, ix, iy =
                map.hit_prop(world_x, world_y, items.sword.axe, nil, 50)
            if prop_name then
                assets.audios.sfx.hit:stop()
                assets.audios.sfx.hit:play()
            end
        end
    },
    pumpkin = {name = "pumpkin", type = "custom", texture = assets.textures.pumpkin},
    slingshot = { name = "slingshot", texture = assets.textures.slingshot},

}

-- Item counterparts for the collectible wildflower props. They are finite
-- placeable blocks so a cut flower can be placed back in the world.
for _, entry in ipairs(collectibles.list) do
    items[entry.key] = {
        name = entry.name,
        type = "block",
        isConsumable = true,
        collectible = true,
    }
end

-- Buildable constructions (src/data/constructions.lua): finite placeable
-- blocks; a refused placement (occupied tile, player in the way) is free.
for _, entry in ipairs(require("src.data.constructions").list) do
    items[entry.key] = {
        name = entry.name,
        type = "block",
        isConsumable = true,
        construction = true,
    }
end

return items
