--[[
    test.lua — scratch scene used to try out the GUI widgets.

    Not part of the normal game flow: it can be reached through the
    target_scene launch argument.
]]

local screen = require("engine.screen")
local assets = require("engine.assets")
local ui = require("engine.ui")
local gui = require("engine.gui")

local test = {}

--- Builds one input and one button that prints the input's content.
function test.load()
	gui.reset()
	gui.add({type = "input",
			text = "Text here",
			selected = false,
			id = "test",
			w = 230,
			h = 35,
			x = 50,
			y = 25,
			width = 230,
			height = 35,
			hover = 1.30,
			callback = function() end
		})

	gui.add({type = "button",
			text = "Enter",
			w = 230,
			h = 35,
			x = 50,
			y = 75,
			width = 230,
			height = 35,
			hover = 1.30,
			callback = function() print(gui.get("test", "text")) end
		})
end

--- Draws a blue background, a title and the widgets.
function test.draw()
	love.graphics.setBackgroundColor(0, 0.30, 1)
	ui.print_centered("Lifedustry", screen.pct_x(50), screen.pct_y(10))
	gui.draw()
end

--- Updates the GUI.
---@param dt number seconds since the previous frame
function test.update(dt)
	gui.update(dt)
end

return test
