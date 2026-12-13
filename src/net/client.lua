--[[
    client.lua — multiplayer client built on ENet.

    connect() opens a connection to client.host_ip on port 9111. update() polls
    the connection, stores the world seed sent by the server, and streams the
    local player position back every frame.
]]

local client = {}
local enet = require("enet")
local map = require("src.core.map")
local player = require("src.core.player")
local protocol = require("engine.protocol")

--- (Re)connects to the server. Destroys any previous host first.
function client.connect()
    if client.host then client.host:destroy() end
    client.host = enet.host_create()
    client.server = client.host:connect(client.host_ip .. ":9111")
    client.connected = false
end

--- Polls the network and reacts to connection/server events.
function client.update()
    if not client.host then return end

    -- Timeout 0: non-blocking. A failure means the host is unusable.
    local ok, event = pcall(client.host.service, client.host, 0)
    if not ok then
        print("multiplayer: " .. tostring(event))
        client.host = nil
        client.server = nil
        return
    end

    if event then
        if event.type == "connect" then client.connected = true end
        if event.type == "disconnect" then client.connected = false end
        if event.type == "receive" then
            -- The server's first message carries the world seed.
            local data = protocol.decode(event.data)
            print(data.seed)
            map.seed = tonumber(data.seed)
        end
    end

    -- Send our current position every frame once connected.
    if client.connected then
        client.server:send(protocol.code({ x = player.x, y = player.y }))
    end
end

return client
