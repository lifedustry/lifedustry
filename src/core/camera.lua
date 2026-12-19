--[[
    camera.lua — 2D camera that smoothly follows the player.

    The camera stores a world position (camera.x / camera.y) at its centre and a
    zoom factor. camera.draw() applies the corresponding transform around the
    world rendering; camera.update() interpolates the position towards the
    player and handles zoom keys.
]]

local screen = require("engine.screen")
local lmath = require("engine.math")
local map = require("src.core.map")
local player = require("src.core.player")
local mobs = require("engine.mobs")
local keys = require("src.data.keys")
local gui = require("engine.gui")
local camera = {}

-- World position of the camera centre, in pixels.
camera.x = 0
camera.y = 0

-- Zoom factor: 1 = 100%, 2 = twice as big, 0.5 = zoomed out.
camera.zoom = 1

--- Draws the whole world through the camera transform.
function camera.draw()
	love.graphics.push()
	-- Translate so the camera centre lands on the middle of the screen,
	-- then scale everything by the zoom.
	love.graphics.translate((-camera.x*camera.zoom +((screen.width) / 2) ), (-camera.y * camera.zoom + (screen.height / 2)))
	love.graphics.scale(camera.zoom, camera.zoom)

	map.draw(camera.x, camera.y, camera.zoom)
	player.draw()
	mobs.draw()
	map.draw_overhead(camera.x, camera.y, camera.zoom)

	love.graphics.setBackgroundColor(0, 0, 0, 0)
	love.graphics.pop()
end

--- Follows the player and updates the world, plus zoom controls.
---@param dt number seconds since the previous frame
function camera.update(dt)
	-- Generating tiles uses the camera position, so update the world first.
	map.update(camera.x, camera.y, dt)

	-- Cosine interpolation for a smooth (eased) follow.
	camera.x = lmath.cerp(camera.x, player.x, 18 * dt)
	camera.y = lmath.cerp(camera.y, player.y, 18 * dt)

	-- Zoom keys are ignored while typing a command.
	if not gui.is_typing() and love.keyboard.isDown(keys.camera.zoomin) then
		camera.zoom = camera.zoom + 0.01
	end
	if not gui.is_typing() and love.keyboard.isDown(keys.camera.zoomout) then
		camera.zoom = camera.zoom - 0.01
	end
end

return camera
