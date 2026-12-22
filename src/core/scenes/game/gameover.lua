--[[
    gameover.lua — shown when the player dies.

    Offers two buttons: respawn (back to the game) and quit (back to the menu),
    with a rotating "annoying cat" image in the middle of the screen.
]]

local screen = require("engine.screen")
local ui = require("engine.ui")
local gui = require("engine.gui")
local SceneManager = require("engine.scene_manager")
local assets = require("engine.assets")
local game_online = require("src.core.scenes.game.game_online")
local biome_music = require("src.core.biome_music")
local client = require("src.net.client")
local server = require("src.net.server")
local voice = require("src.net.voice")

local gameover = {}

--- Builds the two buttons and resets the cat rotation.
function gameover.load()
	gui.reset()
	voice.reset()
	biome_music.stop()
	gui.add({type = "button",
			text = locales.texts.respawn,
			w = 230,
			h = 35,
			x = 25,
			y = 90,
			width = 230,
			height = 35,
			hover = 1.30,
			callback = function() SceneManager.switch("game_online") end
		})
	gui.add({type = "button",
			text = locales.texts.quit,
			w = 230,
			h = 35,
			x = 75,
			y = 90,
			width = 230,
			height = 35,
			hover = 1.30,
			callback = function()
				game_online.singleplayer = false
				server.stop()
				client.disconnect()
				SceneManager.switch("main")
			end
		})
	gameover.rotation = 0
end

--- Draws the buttons, the "game over" title and the spinning cat.
function gameover.draw()
	gui.draw()
	ui.print_centered(locales.texts.game_over, screen.pct_x(50), screen.pct_y(15))
	love.graphics.draw(assets.textures.ui.annoying_cat, screen.pct_x(50), screen.pct_y(50), gameover.rotation, 0.2, 0.2, assets.textures.ui.annoying_cat:getWidth()/2, assets.textures.ui.annoying_cat:getHeight()/2)
end

--- Updates the GUI and spins the cat.
---@param dt number seconds since the previous frame
function gameover.update(dt)
	gui.update(dt)
	gameover.rotation = gameover.rotation + 3 * dt
end

return gameover
