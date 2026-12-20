--[[
    player.lua — the local player: drawing, movement and health.

    The player is a plain table (no class) shared across modules: map.lua reads
    player.x / player.y to evaluate the block under its feet, the camera and HUD
    read the same fields, and network code may override them.
]]

local assets = require("engine.assets")
local keys = require("src.data.keys")
local SceneManager = require("engine.scene_manager")
local screen = require("engine.screen")
local inventory = require("engine.inventory")
local items = require("src.data.items")
local time = require("src.core.time")
local gui = require("engine.gui")

local player = {}

--- Movement speed in pixels per second (before dt scaling).
player.speed = 500

-- World position of the player, in pixels.
player.x = 0
player.y = 0

-- Sprite scale, shared with the way remote players are drawn.
player.scale = 0.75

-- Health points. maxhp is used by the HUD bar.
player.hp = 100
player.maxhp = 100

--- Facing angle in radians. Updated every frame from the mouse position.
player.rotation = 0

---@type { x: number, y: number }
player.velocity = { x = 0, y = 0 }

--- Draws the player sprite, its dev hitbox, and the currently held item.
function player.draw()
    -- Apply the same day/night tint as the ground.
    love.graphics.setColor(time.timer / 10000, time.timer / 10000, time.timer / 10000)
    love.graphics.draw(assets.textures.player, player.x, player.y,
        player.rotation - (math.pi / 2), player.scale, player.scale,
        assets.textures.player:getWidth() / 2, assets.textures.player:getHeight() / 2)

    -- Dev mode: outline the player's (scaled) bounding box in red.
    if _G.DEV then
        love.graphics.setColor(1, 0, 0)
        love.graphics.rectangle("line",
            player.x - (assets.textures.player:getWidth() * player.scale) / 2,
            player.y - (assets.textures.player:getHeight() * player.scale) / 2,
            assets.textures.player:getWidth() * player.scale,
            assets.textures.player:getHeight() * player.scale)
        love.graphics.setColor(1, 1, 1)
    end

    -- Draw the selected hotbar item in the player's hand.
    local selected = inventory.list[inventory.selected]
    local def = selected and selected.name and items[selected.name]
    if def and def.texture then
        local s = assets.scale(def.texture, 32) -- held item: half a tile
        love.graphics.draw(def.texture, player.x, player.y,
            player.rotation - (math.pi / 2), s, s, -20)
    end
    love.graphics.setColor(1, 1, 1)
end

--- Reads input and moves the player.
---@param dt number seconds since the previous frame
function player.update(dt)
    -- Face the mouse: angle from the screen centre to the cursor.
    player.rotation = math.atan2(screen.mouse.y - screen.height / 2,
                                 screen.mouse.x - screen.width / 2)

    -- While a command is being typed, movement keys must not move the player.
    if not gui.is_typing() then
        if love.keyboard.isDown(keys.player.up) then
            player.velocity.y = -player.speed
        end
        if love.keyboard.isDown(keys.player.down) then
            player.velocity.y = player.speed
        end
        if love.keyboard.isDown(keys.player.left) then
            player.velocity.x = -player.speed
        end
        if love.keyboard.isDown(keys.player.right) then
            player.velocity.x = player.speed
        end
    end

    -- Normalise diagonal movement so speed stays consistent in all directions.
    local vx, vy = player.velocity.x, player.velocity.y
    if vx ~= 0 or vy ~= 0 then
        local length = math.sqrt(vx ^ 2 + vy ^ 2)
        player.velocity.x = (vx / length) * dt * player.speed
        player.velocity.y = (vy / length) * dt * player.speed
    end

    -- Integrate position, then reset the velocity for the next frame.
    player.x = player.x + player.velocity.x
    player.y = player.y + player.velocity.y
    player.velocity.x = 0
    player.velocity.y = 0
end

--- Applies damage to the player and triggers the game-over scene at 0 HP.
---@param number number amount of damage to subtract
function player.hit(number)
    assets.audios.sfx.hit:stop()
    assets.audios.sfx.hit:play()
    player.hp = player.hp - number

    if player.hp < 1 then
        player.hp = 100
        SceneManager.switch("gameover")
    end
end

return player
