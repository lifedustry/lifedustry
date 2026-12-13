--[[
    game.lua — offline game scene.

    Ties the world together each frame: camera, HUD, entities, world time,
    events and the command line. Also owns the dev pause on `p` and the F11
    fullscreen toggle.
]]

local assets = require("engine.assets")
local player = require("src.core.player")
local mobs = require("engine.mobs")
local camera = require("src.core.camera")
local screen = require("engine.screen")
local hud = require("src.ui.hud.hud")
local gui = require("engine.gui")
local event = require("src.core.event")
local time = require("src.core.time")
local command = require("src.core.command")

local game = {}

--- Edge-detection state for the `p` pause key (one toggle per press).
local pauseDown = false

--- Called when the scene starts: clears the GUI and the pause state.
function game.load()
    gui.reset()
    game.timeStop = false
    assets.audios.music.menu:stop()
    command.load()
end

--- Draws the world and every overlay (HUD, events, command line).
function game.draw()
    camera.draw()
    hud.draw()
    event.draw()
    command.draw()
end

--- Per-frame update of the game scene.
---@param dt number seconds since the previous frame
function game.update(dt)
    -- Dev pause: `p`, toggled once per key press (edge detection).
    -- Deliberately not `t`: that key opens the command line.
    if _G.DEV and not gui.is_typing() then
        local down = love.keyboard.isDown("p")
        if down and not pauseDown then
            game.timeStop = not game.timeStop
        end
        pauseDown = down
    end

    -- Entities are frozen while paused, but the rest keeps running.
    if not game.timeStop then mobs.update(dt) end
    time.update(dt)
    event.update(dt)
    player.update(dt)
    camera.update(dt)
    hud.update(dt)
    command.update()
end

--- Global key handler for the scene.
function love.keypressed(key, scancode)
    if key == "f11" then
        screen.fullscreen = not screen.fullscreen
        love.window.setFullscreen(screen.fullscreen)
    end
end

return game
