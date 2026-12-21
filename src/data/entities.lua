--[[
    entities.lua — entity prototypes, keyed by mob type.

    mobs.create() copies the matching prototype, then every entity is updated
    each frame by its own `update(dt, id)` where `id` is its index in
    mobs.list. Optional fields:
      * hp      — damaged by weapon hits; 0 triggers Ondead (or deletion)
      * Ondead  — custom death behaviour (e.g. drop loot)
      * offset  — draw origin, relative to the sprite
    Prototypes are shared templates: all mutable state must live on the
    instance (mobs.list[id]), never on the prototype itself.
]]
local entities = {
    -- Wanders around, periodically throws a snowball at the player.
    snowman = {
        speed = 10,
        hp = 10,
        -- Death: drop an apple where the snowman stood.
        Ondead = function (id)
            local mobs = require("engine.mobs")
            mobs.create({x = mobs.list[id].x, y = mobs.list[id].y, item = "apple", type = "item"})
            mobs.delete(id)
        end,
        update = function (dt, id)
            local mobs = require("engine.mobs")
            local player = require("src.core.player")
            local dx = mobs.list[id].x - player.x
            local dy = mobs.list[id].y - player.y
            mobs.list[id].distance = math.exp(0.5 * math.log(dx * dx + dy * dy))
            mobs.apply_wandering(mobs.list[id], dt)
            mobs.list[id].timer = mobs.list[id].timer + 1 or 0
            -- Every ~1000 frames, spawn a snowball going for the player.
            if mobs.list[id].timer > 1000 then
                mobs.create({x = mobs.list[id].x, y = mobs.list[id].y, type = "snowball", rotation=1})
                mobs.list[id].damaged = false
                mobs.list[id].timer = 0
            end
        end
    },
    -- Projectile: flies straight at the player, damages on contact.
    snowball = {
        hp = 1,
        speed = 1,
        update = function (dt, id)
            local mobs = require("engine.mobs")
            local player = require("src.core.player")
            local assets = require("engine.assets")
            mobs.list[id].dx = player.x - mobs.list[id].x
            mobs.list[id].dy = player.y - mobs.list[id].y
            mobs.list[id].distance = math.sqrt(mobs.list[id].dx * mobs.list[id].dx + mobs.list[id].dy * mobs.list[id].dy)

            -- Compute the velocity once, based on the player's position.
            if not mobs.list[id].vx or not mobs.list[id].vy  then
                if mobs.list[id].hp < 1 then
                    mobs.delete(id)
                end
                if mobs.list[id].distance > 0 then
                    mobs.list[id].vx = (mobs.list[id].dx / mobs.list[id].distance) * mobs.list[id].speed
                    mobs.list[id].vy = (mobs.list[id].dy / mobs.list[id].distance) * mobs.list[id].speed
                else
                    mobs.list[id].vx = 0
                    mobs.list[id].vy = 0
                end
            end

            -- Move straight ahead.
            mobs.list[id].x = mobs.list[id].x + mobs.list[id].vx
            mobs.list[id].y = mobs.list[id].y + mobs.list[id].vy

            if mobs.list[id].distance > 3000 then
                mobs.delete(id) -- too far from the player: despawn
            elseif  mobs.list[id].x > player.x - 32 and
                    mobs.list[id].x < player.x + 32 and
                    mobs.list[id].y > player.y - 32 and
                    mobs.list[id].y < player.y + 32 then
                -- Hit the player: despawn and deal damage.
                mobs.delete(id)
                player.hit(25)
            end
        end
    },
    -- Passive animals that simply wander around.
    chicken = {
        hp = 5,
        speed = 10,
        update = function (dt, id)
            local mobs = require("engine.mobs")
            local player = require("src.core.player")
            mobs.list[id].dx = player.x - mobs.list[id].x
            mobs.list[id].dy = player.y - mobs.list[id].y
            mobs.list[id].distance = math.sqrt(mobs.list[id].dx * mobs.list[id].dx + mobs.list[id].dy * mobs.list[id].dy)
            mobs.apply_wandering(mobs.list[id], dt)
        end

    },
    fish = {
        hp = 2,
        speed = 10,
        update = function (dt, id)
            local mobs = require("engine.mobs")
            local player = require("src.core.player")
            mobs.list[id].dx = player.x - mobs.list[id].x
            mobs.list[id].dy = player.y - mobs.list[id].y
            mobs.list[id].distance = math.sqrt(mobs.list[id].dx * mobs.list[id].dx + mobs.list[id].dy * mobs.list[id].dy)
            mobs.apply_wandering(mobs.list[id], dt)
        end
    },
    -- Bounces along the x axis while spinning.
    ball = {
        hp = 1,
        speed = 10,
        update = function (dt, id)
            local mobs = require("engine.mobs")
            local player = require("src.core.player")
            mobs.list[id].x = mobs.list[id].x + 1
            mobs.list[id].dx = player.x - mobs.list[id].x
            mobs.list[id].dy = player.y - mobs.list[id].y
            mobs.list[id].distance = math.sqrt(mobs.list[id].dx * mobs.list[id].dx + mobs.list[id].dy * mobs.list[id].dy)
            mobs.list[id].rotation = mobs.list[id].rotation + (dt * 2)
        end
    },
    -- Item lying on the ground: bobs up and down, then is picked up.
    item = {
        speed = 10,
        update = function (dt, id)
            local mobs = require("engine.mobs")
            local player = require("src.core.player")
            local inventory = require("engine.inventory")
            local item = mobs.list[id]
            item.timer = item.timer + 1
            local dx = item.x - player.x
            local dy = item.y - player.y
            item.distance = math.sqrt(dx * dx + dy * dy)

            -- Vertical bobbing animation (visual only: never moves the hitbox).
            item.bob = math.sin(item.timer * 0.1) * 20

            -- Dropped items cannot be vacuumed back up immediately.
            if (item.pickup_delay or 0) > 0 then
                item.pickup_delay = math.max(0, item.pickup_delay - (dt or 0))
            elseif item.distance < 50 then
                -- Close enough: add the whole ground stack and despawn.
                inventory.add(item.item, item.count or 1)
                mobs.delete(id)
            end
        end
    },
    -- Hostile chaser: runs at the player and hits on contact.
    run = {
        hp = 100,
        speed = 10,
        update = function (dt, id)
            local mobs = require("engine.mobs")
            local player = require("src.core.player")
            mobs.list[id].timer = mobs.list[id].timer + 1
            mobs.list[id].dx = player.x - mobs.list[id].x
            mobs.list[id].dy = player.y - mobs.list[id].y
            mobs.list[id].distance = math.sqrt(mobs.list[id].dx * mobs.list[id].dx + mobs.list[id].dy * mobs.list[id].dy)
            local run_speed = 300
            local safe_mob_distance = 300

            if mobs.list[id].distance < safe_mob_distance and mobs.list[id].distance > 0 then
                -- Adjacent and the attack cooldown elapsed: hit the player.
                if mobs.list[id].distance < 30 and mobs.list[id].timer > 100 then
                    player.hit(1)
                    mobs.list[id].timer = 0
                end
                -- Charge towards the player.
                mobs.list[id].x = mobs.list[id].x + (mobs.list[id].dx / mobs.list[id].distance) * run_speed * dt
                mobs.list[id].y = mobs.list[id].y + (mobs.list[id].dy / mobs.list[id].distance) * run_speed * dt
            else
                -- Too far away: just wander.
                mobs.apply_wandering(mobs.list[id], dt)
            end
        end
    },
    -- Boss: high-HP chaser with contact damage, snowball volleys and minion
    -- summons at low health. Drawn with a bigger, blue-tinted snowman sprite.
    boss = {
        name = "Snow Titan",
        texture = "snowman",
        size = 112,
        tint = {0.65, 0.8, 1},
        hp = 200,
        speed = 85,
        touch_damage = 15,
        touch_cooldown = 1.1,
        volley_interval = 2.8,
        -- Death: drop apples, sticks and a pumpkin.
        Ondead = function(id)
            local mobs = require("engine.mobs")
            local mob = mobs.list[id]
            if not mob then return end
            local x, y = mob.x, mob.y
            for _ = 1, 4 do
                mobs.create({
                    x = x + love.math.random(-48, 48),
                    y = y + love.math.random(-48, 48),
                    item = "apple",
                    type = "item",
                })
            end
            for _ = 1, 2 do
                mobs.create({
                    x = x + love.math.random(-48, 48),
                    y = y + love.math.random(-48, 48),
                    item = "stick",
                    type = "item",
                })
            end
            mobs.create({ x = x, y = y, item = "pumpkin", type = "item" })
            mobs.delete(id)
        end,
        update = function(dt, id)
            local mobs = require("engine.mobs")
            local player = require("src.core.player")
            local mob = mobs.list[id]
            if not mob then return end

            mob.touch_timer = (mob.touch_timer or 0) + dt
            mob.attack_timer = (mob.attack_timer or 0) + dt

            local dx, dy = player.x - mob.x, player.y - mob.y
            local distance = math.sqrt(dx * dx + dy * dy)
            local ratio = mob.maxhp > 0 and mob.hp / mob.maxhp or 0
            local phase = ratio <= 0.35 and 2 or (ratio <= 0.65 and 1 or 0)

            -- Chase the player (faster in later phases).
            local speed = (mob.speed or 85) + phase * 25
            if distance > 64 and distance < 1400 then
                mob.x = mob.x + (dx / distance) * speed * dt
                mob.y = mob.y + (dy / distance) * speed * dt
            end

            -- Contact damage.
            if distance < 68 and mob.touch_timer >= (mob.touch_cooldown or 1.1) then
                player.hit(mob.touch_damage or 15)
                mob.touch_timer = 0
            end

            -- Volley of snowballs around the boss.
            local interval = (mob.volley_interval or 2.8) - phase * 0.5
            if distance < 900 and mob.attack_timer >= interval then
                mob.attack_timer = 0
                local count = 2 + phase
                for i = 1, count do
                    local angle = ((i - 1) / count) * math.pi * 2
                    mobs.create({
                        x = mob.x + math.cos(angle) * 40,
                        y = mob.y + math.sin(angle) * 40,
                        type = "snowball",
                    })
                end
            end

            -- Summon two snowmen when crossing 65% and 35% HP.
            if phase >= 1 and not mob.summoned_phase1 then
                mob.summoned_phase1 = true
                for i = -1, 1, 2 do
                    mobs.create({ x = mob.x + i * 80, y = mob.y, type = "snowman" })
                end
            end
            if phase >= 2 and not mob.summoned_phase2 then
                mob.summoned_phase2 = true
                for i = -1, 1, 2 do
                    mobs.create({ x = mob.x, y = mob.y + i * 80, type = "snowman" })
                end
            end
        end,
    },
    player = {
        update = function(dt, id)
            local mobs = require("engine.mobs")
            local remote = mobs.list[id]
            if not remote.target_x or not remote.target_y then return end

            local blend = math.min(1, dt * 14)
            remote.x = remote.x + (remote.target_x - remote.x) * blend
            remote.y = remote.y + (remote.target_y - remote.y) * blend
        end
    }
}

return entities
