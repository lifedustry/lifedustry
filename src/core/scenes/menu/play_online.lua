--[[
    play_online.lua — online game setup menu.

    Collects the server IP and the player name, which are then read by the
    game_online scene before connecting.
]]

local screen = require("engine.screen")
local ui = require("engine.ui")
local gui = require("engine.gui")
local SceneManager = require("engine.scene_manager")
local assets = require("engine.assets")
local map = require("src.core.map")
local client = require("src.net.client")
local game_online = require("src.core.scenes.game.game_online")

local play_online = {}

--- Builds the username/IP inputs and the connect button.
function play_online.load()
	gui.reset()
	gui.add({type = "input",
			text = "127.0.0.1",
			id = "ip",
			w = 250,
			h = 35,
			x = 50,
			y = 50,
			width = 230,
			height = 35,
			hover = 1.30,
		})
		gui.add({type = "input",
			text = "username",
			id = "username",
			w = 250,
			h = 35,
			x = 50,
			y = 25,
			width = 230,
			height = 35,
			hover = 1.30,
		})
	gui.add({type = "button",
			text = "enter with ip",
			w = 250,
			h = 35,
			x = 50,
			y = 75,
			width = 230,
			height = 35,
			hover = 1.30,
			callback = function()
				-- game_online.load() reads these values and connects.
				game_online.singleplayer = false
				SceneManager.switch("game_online")
			end
		})
end

--- Draws the background, the title and the widgets.
function play_online.draw()
	love.graphics.draw(assets.textures.bg, 0, 0, 0, screen.width/assets.textures.bg:getWidth(), screen.height/assets.textures.bg:getHeight())
	ui.print_centered("Lifedustry", screen.pct_x(50), screen.pct_y(15))
	gui.draw()
end

--- Updates the GUI.
---@param dt number seconds since the previous frame
function play_online.update(dt)
	gui.update(dt)
end

return play_online
