-- Allow running this file directly (from the repo root or from src/net/).
local script_dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or ""
package.path = package.path .. ";" .. script_dir .. "../../?.lua"

local command = require("src.data.command")
local protocol = require("engine.protocol")
local enet = require "enet"






local lanes = require("lanes")

local channel = lanes.channel()

-- Thread lecteur
local reader = lanes.gen("*", function(ch)
    while true do
        local ligne = io.read()
        if not ligne then ch:push(nil); break end
        ch:push(ligne)
    end
end)
reader(channel)









-- set the server
local host = enet.host_create("0.0.0.0:9111") -- set the target of data to 0.0.0.0 (like all adresse) and port 9111
server = {}
server.player = {}



-- starting print
print("server starting at 0.0.0.0:9111")
print("seed = 123")



while true do -- holy infinte loop
    local event = host:service(100) -- time in ms to wait ?
    while event do
        local seed = 123 -- seed to sent for test
        
        if event then -- if new thing on serv

            if event.type == "connect" then
                event.peer:send(protocol.code({seed = 123})) -- send to the new player the seed
                server.player[event.peer] = {} -- make a table 4 the new player
            end
            
            if event.type == "receive" then -- if new info in serv like pos and all
                local data = protocol.decode(event.data)
                if server.player[event.peer] then
                    server.player[event.peer] = {x = data.x, y = data.y}
                else
                    print("Who is" .. tostring(event.peer) .. "🥀")
                end
            end
        end
        event = host:service(0)
    end
    --shell for command
    local input = channel:demand(0)   -- 0 = non bloquant
    if input then
        command[input].run()
    end
    --io.write("# ")
    --local input = io.read()
    --print(io.read(2))
    --if command[input] then
        --
    --else
        --command.command_not_found.run()
    --end

end