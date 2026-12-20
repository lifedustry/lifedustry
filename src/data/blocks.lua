--[[
    blocks.lua — block definitions.

    A block is a plain table. Common fields:
      * name      — key used by the inventory and the map (same key as items)
      * texture   — love.Image, filled in at load time by engine/assets.lua
    Optional fields:
      * layer     — "block" (ground, default) or "prop" (decor placed on top)
      * rotatable — can be rotated before placement with a / e
      * onStand   — effect applied every frame to anything standing on it
                    signature: onStand(entity, dt, rotation)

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
	convoyor = {
		name = "convoyor",
		type = "function",
		rotatable = true, -- can be rotated at placement time (a / e keys)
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
	tree = {
		name = "tree",
		layer = "prop",
		above_player = true,
		scale = 1.5, -- 96 px wide crown on a 64 px tile
		hp = 30,     -- broken after 3 rock hits or 2 sword hits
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

return blocks
