--[[
    client.lua — multiplayer client built on the TCP transport (IPv4/IPv6).

    connect() opens a connection to client.host_ip (IPv4, IPv6, hostname,
    optionally "host:port" or "[v6]:port"; default port 9111). update() polls
    the connection, stores the world seed sent by the server, and streams the
    local player position back every frame.
]]

local client = {}
local transport = require("src.net.transport")
local map = require("src.core.map")
local player = require("src.core.player")
local inventory = require("engine.inventory")
local protocol = require("engine.protocol")

local SEND_INTERVAL = 1 / 20
client.PORT = 9111
client.DEFAULT_PORT = client.PORT
client.remote_players = {}
client.remote_entities = {}

local function remove_remote_player(id)
    local mobs = require("engine.mobs")
    for index = #mobs.list, 1, -1 do
        local mob = mobs.list[index]
        if mob.type == "player" and tonumber(mob.network_id) == tonumber(id) then
            mobs.delete(index)
        end
    end
    client.remote_players[id] = nil
    local ok, voice = pcall(require, "src.net.voice")
    if ok and voice and voice.remove_player then voice.remove_player(id) end
end

local function clear_remote_players()
    for id in pairs(client.remote_players) do
        remove_remote_player(id)
    end
    client.player_id = nil
end

local function remove_remote_entity(id)
    local mobs = require("engine.mobs")
    for index = #mobs.list, 1, -1 do
        if tonumber(mobs.list[index].server_entity_id) == tonumber(id) then
            mobs.delete(index)
        end
    end
    client.remote_entities[id] = nil
end

local function clear_remote_entities()
    for id in pairs(client.remote_entities) do
        remove_remote_entity(id)
    end
end

local function receive_packet(data)
    if data.type == "welcome" then
        client.player_id = tonumber(data.id)
        map.reset(data.seed)
    elseif data.type == "identity" then
        -- The server may have made our username unique.
        if data.username then client.local_username = tostring(data.username) end
    elseif data.type == "player" then
        local id = tonumber(data.id)
        local x, y = tonumber(data.x), tonumber(data.y)
        if not id or id == client.player_id or not x or not y then return end

        local remote = client.remote_players[id]
        local username = tostring(data.username or (remote and remote.username) or "player")
        local rotation = tonumber(data.rotation) or 0
        remote = require("engine.mobs").apply_network_entity({
            type = "player",
            network_id = id,
            username = username,
            name = username,
            x = x,
            y = y,
            target_x = x,
            target_y = y,
            hp = tonumber(data.hp),
            maxhp = tonumber(data.maxhp),
            rotation = rotation,
            target_rotation = rotation,
            held_item = data.item,
        })
        client.remote_players[id] = remote
    elseif data.type == "leave" then
        local id = tonumber(data.id)
        if id then remove_remote_player(id) end
    elseif data.seed then
        map.reset(data.seed)
    end

    if data.action == "map_chunk" then
        for record in tostring(data.tiles or ""):gmatch("[^|]+") do
            -- ix,iy,layer,block,rotation[,hp] (the layer is optional for compatibility)
            local ix, iy, layer, block_name, rotation, hp =
                record:match("^(-?%d+),(-?%d+),([%w_]+),([^,]+),(-?%d+),(-?%d+)$")
            if ix and iy then
                map.set_tile(tonumber(ix), tonumber(iy), block_name, tonumber(rotation), layer)
                if hp then map.set_prop_hp(tonumber(ix), tonumber(iy), tonumber(hp)) end
            else
                ix, iy, layer, block_name, rotation = record:match("^(-?%d+),(-?%d+),([%w_]+),([^,]+),(-?%d+)$")
                if ix and iy then
                    map.set_tile(tonumber(ix), tonumber(iy), block_name, tonumber(rotation), layer)
                else
                    ix, iy, block_name, rotation = record:match("^(-?%d+),(-?%d+),([^,]+),(-?%d+)$")
                    if ix and iy then
                        map.set_tile(tonumber(ix), tonumber(iy), block_name, tonumber(rotation))
                    end
                end
            end
        end
    elseif data.action == "map_tile" then
        map.set_tile(tonumber(data.ix), tonumber(data.iy), data.block, tonumber(data.rotation), data.layer)
    elseif data.action == "prop_hp" then
        map.set_prop_hp(tonumber(data.ix), tonumber(data.iy), tonumber(data.hp))
    elseif data.action == "prop_remove" then
        map.clear_prop(tonumber(data.ix), tonumber(data.iy))
    elseif data.action == "entity_state" then
        local id = tonumber(data.entity_id)
        local x, y = tonumber(data.x), tonumber(data.y)
        if not id or not x or not y then return end

        local mobs = require("engine.mobs")
        local entity = mobs.apply_network_entity({
            server_entity_id = id,
            type = data.entity_type,
            item = data.item,
            count = tonumber(data.count),
            x = x,
            y = y,
            target_x = x,
            target_y = y,
            hp = tonumber(data.hp),
            maxhp = tonumber(data.maxhp),
            rotation = tonumber(data.rotation),
        })
        client.remote_entities[id] = entity
    elseif data.action == "entity_remove" then
        local id = tonumber(data.entity_id)
        if id then remove_remote_entity(id) end
    elseif data.action == "pickup" then
        require("engine.inventory").add(data.item, tonumber(data.count) or 1)
    elseif data.action == "player_damage" then
        local p = require("src.core.player")
        local amount = tonumber(data.amount) or 0
        local server_hp = tonumber(data.hp)
        if amount > 0 then
            local before = p.hp
            p.hit(amount)
            -- Keep the server's authoritative HP unless the hit was lethal
            -- (player.hit resets to 100 and switches to the gameover scene).
            if server_hp and server_hp > 0 and before - amount >= 1 then
                p.hp = server_hp
            end
        end
    elseif data.action == "teleport" then
        local x, y = tonumber(data.x), tonumber(data.y)
        if x and y then
            local p = require("src.core.player")
            p.x, p.y = x, y
            -- Snap the camera too, otherwise it would glide across the map.
            local camera = require("src.core.camera")
            camera.x, camera.y = x, y
            -- Report the new position on the very next update.
            client.send_timer = SEND_INTERVAL
        end
    elseif data.action == "command_message" then
        print(tostring(data.message or ""))
    elseif data.action == "voice" then
        local ok, voice = pcall(require, "src.net.voice")
        if ok and voice and voice.receive then voice.receive(data) end
    end
end

function client.request_spawn(args)
    if not client.connected or not client.server then return false end
    client.server:send(protocol.code({
        action = "spawn",
        entity_type = args.type,
        item = args.item,
        x = args.x,
        y = args.y,
        rotation = args.rotation,
        count = args.count,
        pickup_delay = args.pickup_delay,
    }))
    return true
end

function client.request_damage(entity_id, amount)
    if not client.connected or not client.server then return false end
    client.server:send(protocol.code({
        action = "damage",
        entity_id = entity_id,
        amount = amount,
    }))
    return true
end

--- PvP: asks the server to damage another player entity (target player id).
function client.request_player_damage(target_id, amount)
    if not client.connected or not client.server then return false end
    client.server:send(protocol.code({
        action = "damage_player",
        target_id = target_id,
        amount = amount,
    }))
    return true
end

--- Reports a heal (e.g. eating an apple) so the server stays authoritative.
function client.request_heal(amount)
    if not client.connected or not client.server then return false end
    client.server:send(protocol.code({
        action = "heal",
        amount = amount,
    }))
    return true
end

--- `/tp <player>`: asks the server to move us next to another player.
--- `target_id` is optional; the server can also resolve `target_name`.
function client.request_teleport_to_player(target_id, target_name)
    if not client.connected or not client.server then return false end
    client.server:send(protocol.code({
        action = "teleport",
        target_id = target_id,
        target_name = target_name,
    }))
    return true
end

--- `/tp <x> <y>`: asks the server to move us to explicit world coordinates.
function client.request_teleport_to(x, y)
    if not client.connected or not client.server then return false end
    client.server:send(protocol.code({
        action = "teleport",
        x = x,
        y = y,
    }))
    return true
end

function client.request_place_block(ix, iy, block_name, rotation)
    if not client.connected or not client.server then return false end
    client.server:send(protocol.code({
        action = "place_block",
        ix = ix,
        iy = iy,
        block = block_name,
        rotation = rotation or 0,
    }))
    return true
end

function client.request_remove_prop(ix, iy)
    if not client.connected or not client.server then return false end
    client.server:send(protocol.code({
        action = "remove_prop",
        ix = ix,
        iy = iy,
    }))
    return true
end

--- Asks the server to hand-pick a ground prop (pebble) at tile ix,iy.
function client.request_pickup_prop(ix, iy)
    if not client.connected or not client.server then return false end
    client.server:send(protocol.code({
        action = "pickup_prop",
        ix = ix,
        iy = iy,
    }))
    return true
end

--- Asks the server to hand-harvest a hand-harvestable prop.
function client.request_harvest_prop(ix, iy)
    if not client.connected or not client.server then return false end
    client.server:send(protocol.code({
        action = "harvest_prop",
        ix = ix,
        iy = iy,
    }))
    return true
end

--- Asks the server to plant a crop seed at tile ix,iy.
function client.request_plant_crop(ix, iy, crop)
    if not client.connected or not client.server then return false end
    client.server:send(protocol.code({
        action = "plant_crop",
        ix = ix,
        iy = iy,
        crop = crop,
    }))
    return true
end

--- Asks the server to harvest a mature crop at tile ix,iy.
function client.request_harvest_crop(ix, iy)
    if not client.connected or not client.server then return false end
    client.server:send(protocol.code({
        action = "harvest_crop",
        ix = ix,
        iy = iy,
    }))
    return true
end

--- Sends an encoded proximity-voice frame to the server for relay.
function client.send_voice(audio)
    if not client.connected or not client.server then return false end
    client.server:send(protocol.code({
        action = "voice",
        audio = audio,
    }))
    return true
end

--- Asks the server to apply axe damage to a prop (tree). The server owns the
--- remaining HP and answers with `prop_hp` or `prop_remove`.
function client.request_damage_prop(ix, iy, amount)
    if not client.connected or not client.server then return false end
    client.server:send(protocol.code({
        action = "damage_prop",
        ix = ix,
        iy = iy,
        amount = amount,
    }))
    return true
end

--- (Re)connects to the server. Destroys any previous host first.
function client.connect()
    client.disconnect()
    client.host = transport.connect(client.host_ip, client.PORT)
    client.server = client.host.peer
    client.connected = false
    client.send_timer = 0
    client.sent_initial = false
    client.local_username = tostring(client.local_username or "player"):gsub("[%c]", ""):sub(1, 32)
    if client.local_username == "" then client.local_username = "player" end
end

--- Closes the current transport host and clears connection state.
function client.disconnect()
    if client.host then client.host:destroy() end
    client.host = nil
    client.server = nil
    client.connected = false
    client.sent_initial = false
    clear_remote_players()
    clear_remote_entities()
    local ok, voice = pcall(require, "src.net.voice")
    if ok and voice and voice.reset then voice.reset() end
end

--- Polls the network and reacts to connection/server events.
function client.update(dt)
    local ok_voice, voice = pcall(require, "src.net.voice")
    if ok_voice and voice and voice.update then voice.update(dt) end
    if not client.host then return end

    -- Timeout 0: non-blocking. A failure means the host is unusable.
    local ok, event = pcall(client.host.service, client.host, 0)
    if not ok then
        print("multiplayer: " .. tostring(event))
        client.host = nil
        client.server = nil
        client.connected = false
        clear_remote_players()
        clear_remote_entities()
        return
    end

    while event do
        if event.type == "connect" then
            client.connected = true
            client.send_timer = SEND_INTERVAL
            client.sent_initial = false
        elseif event.type == "disconnect" then
            client.connected = false
            clear_remote_players()
            clear_remote_entities()
            local ok_voice, voice_module = pcall(require, "src.net.voice")
            if ok_voice and voice_module and voice_module.reset then
                voice_module.reset()
            end
        end
        if event.type == "receive" then
            receive_packet(protocol.decode(event.data))
        end

        local ok_next, next_event = pcall(client.host.service, client.host, 0)
        if not ok_next then
            print("multiplayer: " .. tostring(next_event))
            client.connected = false
            clear_remote_players()
            return
        end
        event = next_event
    end

    if client.connected then
        client.send_timer = (client.send_timer or 0) + (dt or 0)
        if not client.sent_initial or client.send_timer >= SEND_INTERVAL then
            local screen = require("engine.screen")
            local camera = require("src.core.camera")
            local zoom = math.max(camera.zoom or 1, 0.1)
            local selected = inventory.list[inventory.selected]
            client.server:send(protocol.code({
                type = "move",
                username = client.local_username,
                x = player.x,
                y = player.y,
                rotation = player.rotation or 0,
                item = selected and selected.name or "-",
                hp = player.hp,
                maxhp = player.maxhp,
                radius_x = math.ceil(screen.width / zoom / 128) + 2,
                radius_y = math.ceil(screen.height / zoom / 128) + 2,
            }))
            client.sent_initial = true
            client.send_timer = 0
        end
    end
end

return client
