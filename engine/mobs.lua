--[[
    mobs.lua — entity manager (mobs, items on the ground, projectiles...).

    Every entity is a plain table created from a prototype in
    src/data/entities.lua, then updated by that entity's `update` function.
    mobs.list holds all live entities.
]]

local assets = require("engine.assets")
local items = require("src.data.items")
local ui = require("engine.ui")
local lmath = require("engine.math")
local player = require("src.core.player")
local screen = require("engine.screen")
local inventory = require("engine.inventory")
local entities = require("src.data.entities")
local time = require("src.core.time")
local healthbar = require("src.ui.healthbar")

---@class Mob
---@field x        number
---@field y        number
---@field name     string | number
---@field type     string
---@field timer    number
---@field goal     { x: number, y: number }
---@field rotation number

local mobs = {}

---@type Mob[]
mobs.list = {}
mobs.network_client = nil

--- Creates a new mob and appends it to mobs.list.
--- Fields come from the entity prototype, then from `args` (which wins).
---@param args table at least `type`; may include x, y, item, name, ...
---@return Mob
local function create_local(args)
    local stat = {}
    -- Start from the entity prototype...
    for k, v in pairs(entities[args.type]) do
        stat[k] = v
    end
    -- The prototype HP is the maximum; overrides may lower the current HP.
    stat.maxhp = stat.maxhp or stat.hp
    -- ...then apply the caller's overrides (position, item, etc.).
    for k, v in pairs(args) do
        stat[k] = v
    end

    stat.x = stat.x or 0
    stat.y = stat.y or 0

    -- "run" and similar types have no texture: fall back to the player sprite.
    -- Dropped items use their item icon, not a type-level sprite.
    local texture = assets.textures[stat.type] or assets.textures.player
    if stat.type == "item" then
        local item_def = stat.item and items[stat.item]
        texture = item_def and item_def.texture or assets.textures.player
    elseif stat.texture then
        texture = assets.textures[stat.texture] or texture
    end
    -- Draw origin, centred by default so sprite and collision/hitbox agree.
    stat.offset = stat.offset or {x = (texture:getWidth() / 2), y = (texture:getHeight() / 2)}
    stat.timer = stat.timer or 1
    stat.rotation = stat.rotattion or 0
    stat.goal = stat.goal or {x = 0, y = 0}
    stat.name = stat.name or ""

    -- In dev mode, give the entity a readable tostring for debugging.
    if _G.DEV then
        setmetatable(stat, {
                __tostring = function(t)
                    local result = ""
                    for k, v in pairs(t) do
                    if type(v) ~= "table" then
                        result = result .. k .. ": " .. tostring(v) .. " | "
                    end
                end
                return result
            end
        })
    end

    table.insert(mobs.list, stat)
    return stat
end

--- Requests server creation online; otherwise creates the entity locally.
---@return table|boolean|nil entity offline, request result online
function mobs.create(args)
    if mobs.network_client and not mobs.applying_network_state then
        return mobs.network_client.request_spawn(args)
    end
    return create_local(args)
end

--- Applies a server-owned entity snapshot to the local render-only copy.
function mobs.apply_network_entity(args)
    for _, mob in ipairs(mobs.list) do
        local same_entity = args.server_entity_id ~= nil and mob.server_entity_id == args.server_entity_id
        local same_player = args.network_id ~= nil and mob.network_id == args.network_id
        if same_entity or same_player then
            mob.target_x, mob.target_y = args.target_x, args.target_y
            mob.hp = args.hp or mob.hp
            mob.maxhp = args.maxhp or mob.maxhp or mob.hp
            -- Remote players interpolate their facing angle; server
            -- entities snap directly to their authoritative rotation.
            if args.target_rotation ~= nil then
                mob.target_rotation = args.target_rotation
            elseif args.rotation ~= nil then
                mob.rotation = args.rotation
            end
            if args.held_item ~= nil then
                mob.held_item = args.held_item
            end
            mob.item = args.item or mob.item
            mob.count = args.count or mob.count
            mob.username = args.username or mob.username
            mob.name = args.name or mob.name
            return mob
        end
    end

    mobs.applying_network_state = true
    local mob = create_local(args)
    mobs.applying_network_state = false
    return mob
end

--- Wandering logic: pick a random goal nearby, walk to it, repeat.
---@param mob Mob
---@param dt number seconds since the previous frame
function mobs.apply_wandering(mob, dt)
    local speed = 50

        -- Timer elapsed (or first frame): choose a new random goal.
        if mob.timer <= 0 then
            mob.goal.x = love.math.random(mob.x - 320, mob.x + 320)
            mob.goal.y = love.math.random(mob.y - 320, mob.y + 320)
            mob.timer = love.math.random(6, 7)
        end

        -- Vector towards the goal and its length.
        local dx = mob.goal.x - mob.x
        local dy = mob.goal.y - mob.y
        local distance = math.sqrt(dx * dx + dy * dy)

        -- Move at constant speed until the goal is (almost) reached.
        if distance > 1 then
            mob.x = mob.x + (dx / distance ) * speed * dt
            mob.y = mob.y + (dy / distance ) * speed * dt
        end

        mob.timer = mob.timer - dt
end

--- Removes the entity at index `id`.
function mobs.delete(id)
    table.remove(mobs.list, id)
end

--- Updates every entity that is currently visible on screen.
---@param dt number seconds since the previous frame
function mobs.update(dt)
    if mobs.network_client then
        for _, mob in ipairs(mobs.list) do
            local blend = math.min(1, dt * 14)
            if mob.target_x and mob.target_y then
                mob.x = mob.x + (mob.target_x - mob.x) * blend
                mob.y = mob.y + (mob.target_y - mob.y) * blend
            end
            if mob.target_rotation then
                -- Shortest-path angular interpolation.
                local diff = (mob.target_rotation - mob.rotation + math.pi)
                    % (2 * math.pi) - math.pi
                mob.rotation = mob.rotation + diff * blend
            end
            if mob.type == "item" then
                mob.timer = mob.timer + dt
                mob.bob = math.sin(mob.timer * 6) * 4
            end
        end
        return
    end

    local camera = require("src.core.camera")
    for i, mob in ipairs(mobs.list) do
        -- Only run AI for entities inside the camera view (off-screen
        -- entities are frozen, which saves a lot of work).
        if mob.x > ((0 - (screen.width / camera.zoom)/2) + camera.x)
        and mob.x < (((screen.width / camera.zoom)/2) + camera.x)
        and mob.y > ((0 - (screen.height / camera.zoom)/2) + camera.y)
        and mob.y < (((screen.height / camera.zoom)/2) + camera.y)
        then
            entities[mob.type].update(dt, i)
        end
    end
end

--- Applies damage to an entity, killing it at 0 HP.
---@param id number index in mobs.list
---@param amount number damage dealt
function mobs.damage(id, amount)
    local mob = mobs.list[id]
    if not mob then return end

    if mobs.network_client then
        if mob.server_entity_id then
            mobs.network_client.request_damage(mob.server_entity_id, amount)
            return
        end
        -- PvP: another player's entity is server-owned as well.
        if mob.type == "player" and mob.network_id then
            mobs.network_client.request_player_damage(mob.network_id, amount)
            return
        end
    end

    if mob.hp then
        mob.hp = mob.hp - amount
        if mob.hp < 1 then
            if mob.Ondead then
                mob.Ondead(id) -- let the entity handle its own death
            else
                mobs.delete(id)
            end
        end
    end
end

--- Draws every visible entity and its name label.
function mobs.draw()
    local camera = require("src.core.camera")
    for _, mob in ipairs(mobs.list) do
        -- Skip entities outside the camera view.
        if mob.x > ((0 - (screen.width / camera.zoom)/2) + camera.x)
        and mob.x < (((screen.width / camera.zoom)/2) + camera.x)
        and mob.y > ((0 - (screen.height / camera.zoom)/2) + camera.y)
        and mob.y < (((screen.height / camera.zoom)/2) + camera.y) then
        -- Items on the ground use their item icon; other mobs use their
        -- entity sprite (a prototype may point at another texture, e.g. the
        -- boss reuses the snowman), falling back to the player sprite.
        if mob.type == "item" then
            mobs.currentTexture = items[mob.item].texture
        else
            mobs.currentTexture = (mob.texture and assets.textures[mob.texture])
                or assets.textures[mob.type] or assets.textures["player"]
        end

        -- Day/night tint, same as the ground, plus optional entity tint.
        local tint = mob.tint
        local tr = tint and tint[1] or 1
        local tg = tint and tint[2] or 1
        local tb = tint and tint[3] or 1
        local day = time.timer / 10000
        love.graphics.setColor(day * tr, day * tg, day * tb)
        local size = mob.size or 64
        local s = assets.scale(mobs.currentTexture, size) -- 64 px tiles, bigger bosses
        local rotation = 0
        if mob.type == "player" then
            -- Remote players use exactly the same scale/rotation as local.
            s = player.scale or 0.75
            rotation = (mob.rotation or 0) - (math.pi / 2)
        end
        -- `bob` offsets only the sprite, never the entity position/hitbox.
        love.graphics.draw(mobs.currentTexture, mob.x, mob.y + (mob.bob or 0),
            rotation, s, s, mob.offset.x, mob.offset.y)

        -- Remote players also hold their selected item in hand.
        if mob.type == "player" and mob.held_item and mob.held_item ~= "-" then
            local held = items[mob.held_item]
            if held and held.texture then
                local hs = assets.scale(held.texture, 32)
                love.graphics.draw(held.texture, mob.x, mob.y,
                    rotation, hs, hs, -20)
            end
        end

        love.graphics.setColor(1, 1, 1, 1)
        -- Every damageable entity shows its HP above the sprite when hurt.
        -- Bosses use a wider bar.
        if mob.hp and mob.maxhp and mob.maxhp > 0 and mob.hp < mob.maxhp then
            local bar_width = mob.type == "boss" and 120 or 40
            local bar_height = mob.type == "boss" and 8 or 5
            healthbar.draw(mob.x, mob.y - size / 2 - 12, mob.hp, mob.maxhp, bar_width, bar_height)
        end
        if mob.name and mob.name ~= "" then
            ui.print_centered(tostring(mob.name), mob.x, mob.y - size / 2 + 12)
        end
    end
    end
end

return mobs
