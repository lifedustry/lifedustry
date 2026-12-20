--[[
    play.lua — offline game setup menu.

    Lets the player choose a world seed (pre-filled with a random number) and
    start the game with it.
]]

local screen = require("engine.screen")
local ui = require("engine.ui")
local gui = require("engine.gui")
local SceneManager = require("engine.scene_manager")
local assets = require("engine.assets")
local game_online = require("src.core.scenes.game.game_online")

local play = {}

--- Builds the seed input and the start button.
function play.load()
	gui.reset()
	gui.add({type = "input",
			text = love.math.random(0, 99999),
			id = "seed",
			w = 250,
			h = 35,
			x = 50,
			y = 50,
			width = 230,
			height = 35,
			hover = 1.30,
		})
	gui.add({type = "button",
			text = "with a seeed",
			w = 250,
			h = 35,
			x = 50,
			y = 75,
			width = 230,
			height = 35,
			hover = 1.30,
			callback = function()
				game_online.singleplayer = true
				game_online.singleplayer_seed = tonumber(gui.get("seed", "text")) or love.math.random(0, 99999)
				SceneManager.switch("game_online")
			end
		})
end

--- Draws the background, the title and the widgets.
function play.draw()
	love.graphics.draw(assets.textures.bg, 0, 0, 0, screen.width/assets.textures.bg:getWidth(), screen.height/assets.textures.bg:getHeight())
	ui.print_centered("Lifedustry", screen.pct_x(50), screen.pct_y(15))
	gui.draw()
end

--- Updates the GUI.
---@param dt number seconds since the previous frame
function play.update(dt)
	gui.update(dt)
end

return play
