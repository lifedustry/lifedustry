--[[
    dev.lua — developer-mode helpers.

    Only loaded when DEV is enabled. Provides an on-screen stats overlay, a few
    destructive/debug hotkeys (teleport, restart, mass spawn, etc.) and live
    speed/time tweaks. All hotkeys are disabled while a command is being typed,
    so typing a word does not trigger them.
]]

local player = require("src.core.player")
local mobs = require("engine.mobs")
local screen = require("engine.screen")
local camera = require("src.core.camera")
local SceneManager = require("engine.scene_manager")
local keys = require("src.data.keys")
local time = require("src.core.time")
local map = require("src.core.map")
local gui = require("engine.gui")
local dev = {}

--- Dev mode: prints a notice and disables VSync for raw FPS measurements.
function dev.load()
    print("dev mode activated")
    love.window.setVSync(0)
end

--- Draws an overlay with scene name, FPS, RAM, VRAM, draw calls and misc state.
function dev.info()
    love.graphics.setColor(0.5, 0, 0.5)
    love.graphics.print("scene: " .. SceneManager.current, 10, 10)
    love.graphics.print("FPS: " .. love.timer.getFPS(), 10, 30)
    love.graphics.print(string.format("RAM: %.1f MB", collectgarbage("count") / 1024), 10, 50)
    love.graphics.print(string.format("VRAM: %.1f MB", love.graphics.getStats().texturememory / (1024 * 1024)), 10, 70)
    love.graphics.print(string.format("DrawCalls: %d", love.graphics.getStats().drawcalls), 10, 90)
    love.graphics.print("Entity Count: " .. tostring(#mobs.list), 10, 110)
    love.graphics.print("HP: " .. player.hp, 10, 130)
    love.graphics.print("seed: " .. (map.seed or "no seed"), 10, 150)
    love.graphics.print(string.format("X: %.1f", player.x), 10, 170)
    love.graphics.print(string.format("Y: %.1f", player.y), 10, 190)
    love.graphics.print(string.format("R: %.3f", player.rotation or 0), 10, 210)
    love.graphics.setColor(1, 1, 1)
end

--- True when the held item is a rotatable block (`r` rotates it instead of
--- triggering the dev shortcuts).
---@return boolean
local function holding_rotatable_block()
    local inventory = require("engine.inventory")
    local blocks = require("src.data.blocks")

    local selected = inventory.list[inventory.selected]
    local block = selected and selected.name and blocks[selected.name]

    return block and block.rotatable
end

--- Installs the dev hotkeys (once per frame) and applies held-key modifiers.
function dev.keycheck()
    function love.keyreleased(key)
        -- While typing a command, dev shortcuts are disabled
        -- (otherwise "convoyor" -> "r" would restart the game).
        if gui.is_typing() then return end

        -- `r` rotates the held block: do not trigger the dev shortcuts then.
        if key == keys.inventory.rotate and holding_rotatable_block() then return end

        if key == keys.dev.farland then -- teleport to the far lands
            player.x = 1073741835
            player.y = 1073741835
        end
        if key == keys.dev.restart then -- restart the game
            love.event.quit("restart")
        end
        if key == "u" then
            -- Bring every entity onto the player.
            for _, mob in ipairs(mobs.list) do
                mob.x = player.x
                mob.y = player.y
            end
        end
        if key == "a" then
            mobs.create({ x = (screen.mouse.x + camera.x) - screen.width / 2, y = (screen.mouse.y + camera.y) - screen.height / 2, item = "apple", type = "item" })
        end

        if key == "m" then
            mobs.create({ x = (screen.mouse.x + camera.x) - screen.width / 2, y = (screen.mouse.y + camera.y) - screen.height / 2, item = "water", type = "item" })
        end

        if key == "l" then
            mobs.create({ x = (screen.mouse.x + camera.x) - screen.width / 2, y = (screen.mouse.y + camera.y) - screen.height / 2, item = "slingshot", type = "item" })
        end

        if key == "b" then
            -- Stress test: spawn 100 snowmen at the cursor.
            for i = 1, 100 do
                mobs.create({ x = (screen.mouse.x + camera.x) - screen.width / 2, y = (screen.mouse.y + camera.y) - screen.height / 2, type = "snowman" })
            end
        end
        if key == "n" then -- spawn a turnip item
            mobs.create({ x = (screen.mouse.x + camera.x) - screen.width / 2, y = (screen.mouse.y + camera.y) - screen.height / 2, item = "turnip", type = "item" })
        end
        if key == "j" then -- spawn a rock item
            mobs.create({ x = (screen.mouse.x + camera.x) - screen.width / 2, y = (screen.mouse.y + camera.y) - screen.height / 2, item = "rock", type = "item" })
        end
        if key == "g" then -- force a garbage collection
            collectgarbage("collect")
            print("dev: garbage collected")
        end
    end

    -- Held-key modifiers (checked every frame rather than on key release).
    if not gui.is_typing() then
        if love.keyboard.isDown(keys.dev.speed) then
            player.speed = 5000
        else
            player.speed = 500
        end
        if love.keyboard.isDown("k") then
            time.speed = 5000
        else
            time.speed = 50
        end
    end
end

return dev
