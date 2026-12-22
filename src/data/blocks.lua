--[[
    blocks.lua — block definitions.

    A block is a plain table. Common fields:
      * name      — key used by the inventory and the map (same key as items)
      * texture   — love.Image, filled in at load time by engine/assets.lua
    Optional fields:
      * layer     — "block" (ground, default) or "prop" (decor placed on top)
      * rotatable — can be rotated before placement with r
      * onStand   — effect applied every frame to anything standing on it
                    signature: onStand(entity, dt, rotation)
      * damage    — contact damage dealt to anything standing on the tile
                    (works on ground blocks and props, see src/core/hazards.lua)
      * damage_cooldown — seconds between two contact damage ticks (default 0.8)

    Props live in their own map layer, so a tree can sit on top of a grass
    tile without replacing it. Props are drawn in two passes:
      * ground props (default) — drawn with the map, below the player/mobs
      * overhead props        — drawn after the entities, above the player
    Drawing-only props can also set:
      * above_player — true to draw the prop above the player and mobs
      * anchor       — "center" (default) or "bottom" (rooted on the tile bottom)
      * scale        — extra draw scale on top of the automatic tile fit
      * hp           — damage needed to break the prop (requires a tool `axe`)
      * pickup       — item key collected by hand when walking over the prop
      * pickup_min   — minimum pickup amount (default 1)
      * pickup_max   — maximum pickup amount (default pickup_min)
      * drops        — list of { item, min, max, chance? } rewards for harvest/break
      * crop         — crop key from src/data/crops.lua (crop growth stages)
      * crop_stage   — 1-based growth stage index of a crop prop
      * harvest      — true on the final crop stage, or on hand-harvestable props
      * collectible  — true for naturally generated gatherable props
      * construction — true for buildable structures (src/data/constructions.lua)
      * shape        — collision shape ("solid", "ramp"), see src/core/collision.lua
      * height       — surface height of the shape, in levels
      * shadow       — constructions: cast a drop shadow on the ground
]]

local assets = require("engine.assets")

---@class BlockDef
---@field name      string
---@field texture   love.Image|nil  Resolved at load time by engine/assets.lua
---@field layer     string|nil      "block" (ground) or "prop" (decoration)
---@field rotatable boolean|nil     Can be rotated at placement time
---@field onStand   fun(entity: table, dt: number, rotation: number)|nil
---@field above_player boolean|nil  Prop drawn above the player/mobs
---@field anchor    string|nil      "center" or "bottom" (props only)
---@field scale     number|nil      Extra draw scale (props only)
---@field hp        number|nil      Damage needed to break the prop

---@type table<string, BlockDef>
local blocks = {
	grass = {
		name = "grass",
	},
	stone = {
		name = "stone",
	},
	sand = {
		name = "sand",
	},
	water = {
		name = "water",
	},
	snow = {
		name = "snow",
	},
	-- Crafted cactus ground blocks: walking on them pricks the mover.
	cactus_block = {
		name = "cactus_block",
		damage = 10,
		damage_cooldown = 0.8,
	},
	-- Crafted cactus floor: softer contact damage, shorter cooldown.
	cactus_floor = {
		name = "cactus_floor",
		damage = 6,
		damage_cooldown = 0.6,
	},
	convoyor = {
		name = "convoyor",
		type = "function",
		rotatable = true, -- can be rotated at placement time (r key)
		speed = 120,      -- pixels per second
		-- Movement direction depends on the rotation:
		-- 0 = up, 1 = right, 2 = down, 3 = left.
		onStand = function(entity, dt, rotation)
			local dx, dy = 0, -1
			local dir = (rotation or 0) % 4
			if dir == 1 then
				dx, dy = 1, 0
			elseif dir == 2 then
				dx, dy = 0, 1
			elseif dir == 3 then
				dx, dy = -1, 0
			end

			-- Push the entity at a constant speed, frame-rate independent.
			entity.x = entity.x + dx * 120 * dt
			entity.y = entity.y + dy * 120 * dt
		end,
	},
	-- Prop layer: placed on top of the ground block without replacing it.
	-- Tree canopy seen from above; drawn above the player so you walk under it.
	-- Breaking it gives sticks and sometimes apples; trees also drop apples on
	-- the ground over time (src/core/falling_apples.lua).
	tree = {
		name = "tree",
		layer = "prop",
		above_player = true,
		scale = 1.5, -- 96 px wide crown on a 64 px tile
		hp = 30,     -- broken after 3 rock hits or 2 sword hits
		drops = {
			{ item = "stick", min = 1, max = 2 },
			{ item = "apple", min = 1, max = 2, chance = 0.35 },
		},
	},
	-- Wild desert cactus: grows naturally in the beach/desert biome, hurts
	-- anything stepping on it and yields cactus when chopped.
	cactus = {
		name = "cactus",
		layer = "prop",
		anchor = "bottom",
		above_player = true,
		scale = 1.0,
		hp = 20,
		damage = 8,
		damage_cooldown = 0.9,
		drops = {
			{ item = "cactus", min = 1, max = 1 },
		},
	},
	-- Ground prop seen from above; drawn below the player like a floor detail.
	bush = {
		name = "bush",
		layer = "prop",
		scale = 0.9,
	},
	-- Rocky ground prop; replaces bushes in natural generation.
	rock = {
		name = "rock",
		layer = "prop",
		scale = 1.0,
	},
	-- Small hand-pickable pebbles scattered on the ground.
	-- Walking over one collects the item named by `pickup`.
	pebble = {
		name = "pebble",
		layer = "prop",
		scale = 0.45,
		pickup = "pebble",
	},
}

-- Crop growth stage props, generated from src/data/crops.lua so a crop's
-- visuals and timings stay data-driven.
local crops = require("src.data.crops")
for crop_key, crop in pairs(crops) do
	if type(crop) == "table" and crop.stages then
		for stage, block_name in ipairs(crop.stages) do
			blocks[block_name] = {
				name = block_name,
				layer = "prop",
				scale = 1.0,
				anchor = "bottom",
				crop = crop_key,
				crop_stage = stage,
				harvest = stage == #crop.stages,
			}
		end
	end
end

-- Naturally generated wildflower props (src/data/collectibles.lua): they are
-- cut with a tool like trees and drop their matching item.
local collectibles = require("src.data.collectibles")
for _, entry in ipairs(collectibles.list) do
	blocks[entry.key] = {
		name = entry.name,
		layer = "prop",
		scale = entry.scale or 1.0,
		anchor = "bottom",
		above_player = entry.above_player,
		pickup = entry.pickup,
		pickup_min = entry.pickup_min,
		pickup_max = entry.pickup_max,
		hp = entry.hp,
		harvest = entry.harvest,
		drops = entry.drops,
		collectible = true,
	}
end

-- Buildable constructions (src/data/constructions.lua): solid props with a
-- collision `shape` (see src/core/collision.lua). Breaking one with a sword
-- or a rock gives it back.
local constructions = require("src.data.constructions")
for _, entry in ipairs(constructions.list) do
	blocks[entry.key] = {
		name = entry.key,
		layer = "prop",
		scale = 1.0,
		construction = true,
		shape = entry.shape,
		height = entry.height or 1,
		rotatable = entry.rotatable,
		hp = entry.hp,
		drops = entry.drops or { { item = entry.key, min = 1, max = 1 } },
		shadow = entry.shadow ~= false,
	}
end

return blocks
