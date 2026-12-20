--[[
    main.lua — main menu scene.

    Shows the logo, a random fun fact, and three buttons: play (offline),
    play online, and settings. Also starts the looping menu music.
]]

local screen = require("engine.screen")
local assets = require("engine.assets")
local gui = require("engine.gui")
local ui = require("engine.ui")
local SceneManager = require("engine.scene_manager")
local funfact = require("src.data.funfact")

local main = {}

--- Picks a fun fact, starts the music and builds the menu buttons.
function main.load()
	gui.reset()
    main.funfact = funfact.random()
    assets.audios.music.menu:setLooping(true)
    assets.audios.music.menu:setVolume(0.1)
    assets.audios.music.menu:play()
	gui.add({type = "button",
			text = locales.texts.play,
			w = 230,
			h = 35,
			x = 50,
			y = 50,
			width = 230,
			height = 35,
			hover = 1.30,
			callback = function() SceneManager.switch("play") end
		})
	gui.add({type = "button",
			text = locales.texts.play_online,
			w = 230,
			h = 35,
			x = 50,
			y = 63,
			width = 230,
			height = 35,
			hover = 1.30,
			callback = function() SceneManager.switch("play_online") end
		})
	gui.add({type = "button",
			text = locales.texts.settings,
			w = 230,
			h = 35,
			x = 50,
			y = 75,
			width = 230,
			height = 35,
			hover = 1.30,
			callback = function() SceneManager.switch("settings") end
		})
end

--- Draws the background, the logo, a fun fact and the buttons.
function main.draw()
	-- Stretch the background to the window size.
	love.graphics.draw(assets.textures.bg, 0, 0, 0, screen.width/assets.textures.bg:getWidth(), screen.height/assets.textures.bg:getHeight())

	local logo = assets.textures.ui.logo
	love.graphics.draw(logo, screen.pct_x(50), screen.pct_y(15), 0, 0.1, 0.1, logo:getWidth() / 2, logo:getHeight() / 2)

	ui.print_percent(locales.texts.funfact[main.funfact], 50, 22)

	gui.draw()
end

--- Updates the GUI.
---@param dt number seconds since the previous frame
function main.update(dt)
	gui.update(dt)
end

return main
