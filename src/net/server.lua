--[[
    server.lua — standalone multiplayer server (run with LuaJIT + ENet + lanes).

    Listens on 0.0.0.0:9111, sends the world seed to every new player, records
    the last received position per peer, and runs console commands read on a
    separate thread (via lanes).
]]

-- Allow running this file directly (from the repo root or from src/net/).
local script_dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or ""
package.path = package.path .. ";" .. script_dir .. "../../?.lua"

local command = require("src.data.command")
local protocol = require("engine.protocol")
local enet = require "enet"


local lanes = require("lanes")

local channel = lanes.channel()

-- Reader thread: pushes each line typed on stdin into the channel.
local reader = lanes.gen("*", function(ch)
    while true do
        local line = io.read()
        if not line then ch:push(nil); break end
        ch:push(line)
    end
end)
reader(channel)


-- Start the server.
local host = enet.host_create("0.0.0.0:9111") -- listen on every interface, port 9111
server = {}
server.player = {}


-- Startup message.
print("server starting at 0.0.0.0:9111")
print("seed = 123")


while true do -- main loop
    local event = host:service(100) -- wait up to 100 ms for an event
    while event do
        local seed = 123 -- fixed test seed

        if event then -- something happened on the server

            if event.type == "connect" then
                -- Send the seed to the new player and allocate its slot.
                event.peer:send(protocol.code({seed = 123}))
                server.player[event.peer] = {}
            end

            if event.type == "receive" then -- new data (position, ...)
                local data = protocol.decode(event.data)
                if server.player[event.peer] then
                    server.player[event.peer] = {x = data.x, y = data.y}
                else
                    print("Who is" .. tostring(event.peer) .. "🥀")
                end
            end
        end
        event = host:service(0) -- drain remaining events without waiting
    end

    -- Console command handling (0 = non-blocking).
    local input = channel:demand(0)
    if input then
        command[input].run()
    end
end
