--[[
    blocks.lua — block definitions.

    A block is a plain table. Common fields:
      * name      — key used by the inventory and the map (same key as items)
      * texture   — love.Image, filled in at load time by engine/assets.lua
    Optional fields:
      * rotatable — can be rotated before placement with a / e
      * onStand   — effect applied every frame to anything standing on it
                    signature: onStand(entity, dt, rotation)
]]

local assets = require("engine.assets")

---@class BlockDef
---@field name      string
---@field texture   love.Image|nil  Resolved at load time by engine/assets.lua
---@field rotatable boolean|nil     Can be rotated at placement time
---@field onStand   fun(entity: table, dt: number, rotation: number)|nil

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
}

return blocks
