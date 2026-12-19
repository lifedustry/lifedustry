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
local protocol = require("engine.protocol")

local SEND_INTERVAL = 1 / 20
client.PORT = 9111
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
    elseif data.type == "player" then
        local id = tonumber(data.id)
        local x, y = tonumber(data.x), tonumber(data.y)
        if not id or id == client.player_id or not x or not y then return end

        local remote = client.remote_players[id]
        local username = tostring(data.username or (remote and remote.username) or "player")
        remote = require("engine.mobs").apply_network_entity({
            type = "player",
            network_id = id,
            username = username,
            name = username,
            x = x,
            y = y,
            target_x = x,
            target_y = y,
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
            -- ix,iy,layer,block,rotation (the layer is optional for compatibility)
            local ix, iy, layer, block_name, rotation = record:match("^(-?%d+),(-?%d+),([%w_]+),([^,]+),(-?%d+)$")
            if ix and iy then
                map.set_tile(tonumber(ix), tonumber(iy), block_name, tonumber(rotation), layer)
            else
                ix, iy, block_name, rotation = record:match("^(-?%d+),(-?%d+),([^,]+),(-?%d+)$")
                if ix and iy then
                    map.set_tile(tonumber(ix), tonumber(iy), block_name, tonumber(rotation))
                end
            end
        end
    elseif data.action == "map_tile" then
        map.set_tile(tonumber(data.ix), tonumber(data.iy), data.block, tonumber(data.rotation), data.layer)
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
            x = x,
            y = y,
            target_x = x,
            target_y = y,
            hp = tonumber(data.hp),
            rotation = tonumber(data.rotation),
        })
        client.remote_entities[id] = entity
    elseif data.action == "entity_remove" then
        local id = tonumber(data.entity_id)
        if id then remove_remote_entity(id) end
    elseif data.action == "pickup" then
        require("engine.inventory").add(data.item, 1)
    elseif data.action == "player_damage" then
        require("src.core.player").hit(tonumber(data.amount) or 0)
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
end

--- Polls the network and reacts to connection/server events.
function client.update(dt)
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
            client.server:send(protocol.code({
                type = "move",
                username = client.local_username,
                x = player.x,
                y = player.y,
                radius_x = math.ceil(screen.width / zoom / 128) + 2,
                radius_y = math.ceil(screen.height / zoom / 128) + 2,
            }))
            client.sent_initial = true
            client.send_timer = 0
        end
    end
end

return client
