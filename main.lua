--[[
    main.lua — LÖVE entry point.

    love.load() parses the launch arguments, loads the chosen language and the
    first assets, then hands control to the scene manager. The update/draw
    callbacks simply forward to the active scene, adding the dev overlay and
    hotkeys when DEV is enabled.
]]

local SceneManager = require("engine.scene_manager")
local assets = require("engine.assets")
local dev = require("src.system.dev")
local screen = require("engine.screen")
local gui = require("engine.gui")
local args = require("src.system.args")
local locales = require("engine.locales")

---@type boolean
_G.DEV = false -- dev mode is off by default (set true here, or pass --dev)

--- Boot sequence: arguments, dev mode, locale, preload, first scene.
function love.load(arg)
    args.start(arg)
    if DEV then dev.load() end
    locales.load(args.lang or locales.lang)
    assets.preload()
    SceneManager.load()
end

--- Forwards the frame to the current scene, then refreshes the screen cache.
---@param dt number seconds since the previous frame
function love.update(dt)
    SceneManager.update(dt)
    screen.update()
    if DEV then dev.keycheck() end
end

--- Draws the current scene and, in dev mode, the stats overlay.
function love.draw()
    SceneManager.draw()
    if DEV then dev.info() end
end
