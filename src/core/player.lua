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
local collision = require("src.core.collision")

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

--- Elevation in levels (0 = ground, 1 = on top of a wooden block), derived
--- from the constructions under the player by src/core/collision.lua.
player.z = 0

--- Smoothed elevation used for drawing (bigger sprite + shadow when high).
player.draw_z = 0

--- Draws the player sprite, its dev hitbox, and the currently held item.
function player.draw()
    -- Apply the same day/night tint as the ground.
    local tint = time.timer / 10000
    local z = player.draw_z or 0
    local scale = player.scale * (1 + 0.12 * z)

    -- Standing on a construction: a soft shadow below, a slightly bigger
    -- sprite (closer to the top-down camera).
    if z > 0.02 then
        love.graphics.setColor(0, 0, 0, 0.25 * math.min(1, z))
        love.graphics.ellipse("fill", player.x + 6 * z, player.y + 8 * z, 20, 16)
    end

    love.graphics.setColor(tint, tint, tint)
    love.graphics.draw(assets.textures.player, player.x, player.y,
        player.rotation - (math.pi / 2), scale, scale,
        assets.textures.player:getWidth() / 2, assets.textures.player:getHeight() / 2)

    -- Dev mode: outline the player's (scaled) bounding box in red.
    if _G.DEV then
        love.graphics.setColor(1, 0, 0)
        love.graphics.rectangle("line",
            player.x - (assets.textures.player:getWidth() * player.scale) / 2,
            player.y - (assets.textures.player:getHeight() * player.scale) / 2,
            assets.textures.player:getWidth() * player.scale,
            assets.textures.player:getHeight() * player.scale)
        -- Collision box used against constructions.
        love.graphics.setColor(1, 0.8, 0)
        local half = collision.PLAYER_HALF
        love.graphics.rectangle("line", player.x - half, player.y - half, half * 2, half * 2)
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

    -- Integrate position against constructions (walls block, ramps climb),
    -- then reset the velocity for the next frame.
    local map = require("src.core.map")
    player.x, player.y, player.z = collision.move(map.construction_at,
        player.x, player.y, player.velocity.x, player.velocity.y,
        collision.PLAYER_HALF)
    player.velocity.x = 0
    player.velocity.y = 0

    -- Ease the drawn elevation (dropping off a block is not instant).
    player.draw_z = player.draw_z + (player.z - player.draw_z) * math.min(1, dt * 14)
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
