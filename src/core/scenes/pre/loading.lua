--[[
    loading.lua — loading scene.

    Loads all assets once, then waits a fixed number of frames so the
    "loading" text is visible before switching to the requested scene.
]]

local screen = require("engine.screen")
local assets = require("engine.assets")
local ui = require("engine.ui")
local SceneManager = require("engine.scene_manager")
local args = require("src.system.args")

local loading = {}

-- Number of frames to stay on this scene before switching.
local WAIT_FRAMES = 200
local timer = 0

--- Resets the timer and loads every asset.
function loading.load()
    timer = 0
    assets.load()
end

--- Draws the loading text on a black background.
function loading.draw()
    love.graphics.setBackgroundColor(0, 0, 0)
    ui.print_centered(locales.texts.loading, screen.pct_x(50), screen.pct_y(50))
end

--- Counts frames, then switches to the requested scene (default: main).
function loading.update()
    timer = timer + 1
    if timer > WAIT_FRAMES then
        -- A scene can be requested from the command-line arguments.
        local next = args.target_scene or "main"
        args.target_scene = nil
        SceneManager.switch(next)
    end
end

return loading
