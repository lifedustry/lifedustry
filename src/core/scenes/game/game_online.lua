--[[
    game_online.lua — online game scene.

    Same loop as the offline scene, but the player list and world state are
    driven by src/net/client.lua. The map seed stays nil until the server sends
    one, which is why the camera is only updated once map.seed is known.
]]

local assets = require("engine.assets")
local player = require("src.core.player")
local mobs = require("engine.mobs")
local camera = require("src.core.camera")
local screen = require("engine.screen")
local hud = require("src.ui.hud.hud")
local biome_music = require("src.core.biome_music")
local gui = require("engine.gui")
local event = require("src.core.event")
local time = require("src.core.time")
local client = require("src.net.client")
local map = require("src.core.map")
local command = require("src.core.command")
local server = require("src.net.server")

local game = {}
game.singleplayer = false

--- Edge-detection state for the `p` pause key (one toggle per press).
local pauseDown = false

--- Reads the connection fields from the menu GUI and connects to the server.
function game.load()
    mobs.network_client = client
    map.network_client = client
    map.reset(nil)
    if game.singleplayer then
        client.host_ip = "127.0.0.1"
        client.local_username = "Host"
        map.seed = nil
        -- Port 0: the OS picks a random free port for local play.
        if server.start(game.singleplayer_seed, "127.0.0.1", 0) then
            client.PORT = server.port
            client.connect()
        else
            client.disconnect()
            map.reset(game.singleplayer_seed)
        end
    else
        server.stop()
        -- Reset to the default port; an explicit "ip:port" in the field is
        -- still parsed by the transport and overrides this default.
        client.PORT = client.DEFAULT_PORT or client.PORT
        client.host_ip = gui.get("ip", "text") or client.host_ip or "127.0.0.1"
        client.local_username = gui.get("username", "text") or client.local_username or "username"
        client.connect()
        map.seed = nil -- wait for the server to send the real seed
    end
    gui.reset()
    hud.reset()
    biome_music.reset()
    game.timeStop = false
    assets.audios.music.menu:stop()
    command.load()
end

--- Draws the world and its overlays.
function game.draw()
    camera.draw()
    hud.draw()
    event.draw()
    command.draw()
end

--- Per-frame update of the online game scene.
---@param dt number seconds since the previous frame
function game.update(dt)
    client.update(dt)
    server.update(0, game.timeStop and 0 or dt)

    -- Dev pause: `p`, toggled once per key press (`t` opens the command line).
    if _G.DEV and not gui.is_typing() then
        local down = love.keyboard.isDown("p")
        if down and not pauseDown then
            game.timeStop = not game.timeStop
        end
        pauseDown = down
    end

    -- Entities are frozen while paused, but the rest keeps running.
    if not game.timeStop then mobs.update(dt) end
    time.update(dt)
    event.update(dt)
    player.update(dt)
    -- Only follow the player once the server has provided a world seed.
    if map.seed then
        camera.update(dt)
    end
    biome_music.update(dt)
    hud.update(dt)
    command.update()
end

--- Global key handler for the scene.
function love.keypressed(key, scancode)
    if key == "f11" then
        screen.fullscreen = not screen.fullscreen
        love.window.setFullscreen(screen.fullscreen)
    end
end

return game
