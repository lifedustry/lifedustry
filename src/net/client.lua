local client = {}
local enet = require("enet")
local map = require("src.core.map")
local player = require("src.core.player")
local protocol = require("engine.protocol")



function client.connect()
    if client.host then client.host:destroy() end
    client.host = enet.host_create()
    client.server = client.host:connect(client.host_ip .. ":9111")
    client.connected = false
end

function client.update()
    if not client.host then return end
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
            local data = protocol.decode(event.data)
            print(data.seed)
            map.seed = tonumber(data.seed)
        end
    end
    if client.connected then
        client.server:send(protocol.code({ x = player.x, y = player.y }))
    end
end

return client