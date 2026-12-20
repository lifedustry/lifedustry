--[[
    hud.lua — heads-up display aggregator.

    Draws and updates the standalone HUD widgets (hotbar, health bar). Keeping
    them behind one module lets the scenes call hud.draw()/hud.update() without
    knowing which widgets exist.
]]

local hotbar = require("src.ui.hud.hotbar")
local hpbar = require("src.ui.hud.hpbar")
local inventory_ui = require("src.ui.hud.inventory_ui")
local crafting_ui = require("src.ui.hud.crafting_ui")

local hud = {}

--- Draws every HUD widget.
function hud.draw()
    hotbar.draw()
    hpbar.draw()
    inventory_ui.draw()
    crafting_ui.draw()
end

--- Updates every HUD widget.
---@param dt number seconds since the previous frame
function hud.update(dt)
    hotbar.update(dt)
    inventory_ui.update(dt)
    crafting_ui.update(dt)
end

return hud
