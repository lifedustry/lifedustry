--[[
    command.lua — in-game text command line.

    Pressing `t` opens a single-line input widget (managed by engine/gui). The
    text is parsed on Enter: "/give <item> [amount]", "/summon <entity>" and
    "/clear". Commands are registered in `command.list`, so adding a new one
    only means adding a function to that table.
]]

local gui = require("engine.gui")
local screen = require("engine.screen")
local command = {}
local completion_state

-- Short-lived on-screen status message (e.g. Open to LAN result).
local message_text, message_until = nil, 0
local MESSAGE_DURATION = 8

local function now()
    if love.timer and love.timer.getTime then return love.timer.getTime() end
    return 0
end

--- Shows a short on-screen message and logs it to the console.
---@param text string
function command.notify(text)
    text = tostring(text or "")
    message_text = text
    message_until = now() + MESSAGE_DURATION
    print(text)
end

--- Reserved for future setup work (nothing to initialise for now).
function command.load()
end

--- Registry of available commands, indexed by command name.
command.list = {}

--- /give <item> [amount]
--- Adds `amount` (default 1) of the given item to the inventory.
---@param name string item key from src/data/items.lua
---@param amount number|nil how many to give (defaults to 1)
function command.list.give(name, amount)
    local items = require("src.data.items")
    local inventory = require("engine.inventory")

    if not items[name] then
        print("unknown item: " .. tostring(name))
        return
    end

    local count = amount or 1

    -- Infinite stacks start at -1: normalise to 0 first, otherwise
    -- -1 + 1 = 0 and the item would be destroyed on the first click.
    for _, slot in ipairs(inventory.list) do
        if slot.name == name then
            local n = slot.number or 0
            if n < 0 then n = 0 end
            slot.number = n + count
            return
        end
    end

    inventory.add(name, count)
end

--- /clear
--- Empties the whole inventory and resets the hotbar selection.
function command.list.clear()
    local inventory = require("engine.inventory")
    inventory.clear()
    inventory.selected = 1
end

--- /summon <entity>
--- Spawns one entity of the given type next to the player.
---@param name string entity key from src/data/entities.lua
function command.list.summon(name)
    local entities = require("src.data.entities")
    local mobs = require("engine.mobs")
    local player = require("src.core.player")

    -- "item" is not a real entity: it needs an `item` field to be valid.
    if not entities[name] or name == "item" then
        print("unknown entity: " .. tostring(name))
        return
    end

    mobs.create({ x = player.x + 64, y = player.y, type = name })
end

--- /tp <player> | /tp <x> <y>
--- Teleports next to another player, or to explicit world coordinates.
---@param target string player name, or X coordinate in the coordinate form
---@param y number|nil Y coordinate (coordinate form only)
---@param rest string|nil full argument text (player names may contain spaces)
function command.list.tp(target, y, rest)
    local player = require("src.core.player")
    local client = require("src.net.client")

    local x, yy = tonumber(target), tonumber(y)
    if x and yy then
        if client.connected and client.request_teleport_to then
            client.request_teleport_to(x, yy)
        else
            -- No server (singleplayer fallback): move the local player.
            player.x, player.y = x, yy
            local camera = require("src.core.camera")
            camera.x, camera.y = x, yy
        end
        return
    end

    local name = tostring(rest or target or ""):match("^%s*(.-)%s*$")
    if name == "" then
        command.notify("usage: /tp <player> | /tp <x> <y>")
        return
    end
    if not (client.connected and client.request_teleport_to_player) then
        command.notify("tp: not connected")
        return
    end

    -- Resolve the name locally when possible so the server gets a stable id.
    local target_id
    for id, remote in pairs(client.remote_players or {}) do
        local username = tostring(remote.username or remote.name or "")
        if username:lower() == name:lower() then
            target_id = tonumber(id)
            break
        end
    end
    client.request_teleport_to_player(target_id, name)
end

--- /opentolan (alias /openlan)
--- Reopens the local integrated server on every network interface so other
--- players on the LAN can join, and reconnects the local client to it.
function command.list.opentolan()
    local server = require("src.net.server")
    local client = require("src.net.client")

    if not server.host then
        command.notify("Open to LAN: only available when hosting a local world")
        return
    end
    if server.is_lan then
        command.notify(string.format("Already open to LAN on %s:%d",
            server.local_ip or "127.0.0.1", server.port or 0))
        return
    end

    local ok, result = server.open_to_lan()
    -- The old listener is always closed (even on failure a localhost fallback
    -- may have been rebound), so reconnect the local client to the server.
    if server.host and client and client.connect then
        client.PORT = server.port or result
        client.host_ip = "127.0.0.1"
        client.connect()
    end
    if not ok then
        command.notify("Open to LAN failed: " .. tostring(result))
        return
    end
    command.notify(string.format(
        "Open to LAN on %s:%d",
        server.local_ip or "127.0.0.1", result))
end
command.list.openlan = command.list.opentolan

--- Called when Enter is pressed in the command input: parses and runs the text.
function command.enter()
    local text = gui.get("command", "text") or ""

    -- "/give rock 10" -> name = "give", rest = "rock 10"
    local name, rest = text:match("^/?(%S*)%s*(.*)$")
    local run = name and command.list[name]

    if run then
        -- Split the remaining text into the first argument and an amount.
        local arg, amount = rest:match("^(%S*)%s*(%S*)")
        run(arg, tonumber(amount), rest)
    elseif text ~= "" then
        print(text) -- not a command: just echo the typed text
    end

    -- Close the input once the command has run.
    gui.delete("command")
end

--- Completes command names and their first argument, cycling ambiguous matches.
local function complete(text)
    if completion_state and completion_state.last_text == text then
        local state = completion_state
        state.index = state.index % #state.matches + 1
        local next_text = state.prefix .. state.matches[state.index]
        state.last_text = next_text
        gui.edit("command", "text", next_text)
        return true
    end

    completion_state = nil

    -- `/tp <player>` completes the names of connected players. The whole
    -- argument is matched so usernames containing spaces work too; the
    -- server resolves the actual position when the command runs.
    local tp_prefix, tp_partial = text:match("^(%s*/?tp%s+)(.*)$")
    if tp_prefix then
        local client = require("src.net.client")
        local partial_lower = tp_partial:lower()
        local tp_matches = {}
        for _, remote in pairs(client.remote_players or {}) do
            local username = tostring(remote.username or remote.name or "")
            if username ~= ""
                and username:lower():sub(1, #partial_lower) == partial_lower then
                tp_matches[#tp_matches + 1] = username
            end
        end
        table.sort(tp_matches)
        if #tp_matches == 0 then return false end

        local next_text = tp_prefix .. tp_matches[1]
        if #tp_matches == 1 then
            next_text = next_text .. " "
        else
            completion_state = {
                prefix = tp_prefix,
                matches = tp_matches,
                index = 1,
                last_text = next_text,
            }
        end
        gui.edit("command", "text", next_text)
        return true
    end

    local prefix, partial = text:match("^(%s*/?)([^%s]*)$")
    local matches = {}
    if prefix ~= nil then
        for name in pairs(command.list) do
            if name:sub(1, #partial) == partial then
                matches[#matches + 1] = name
            end
        end
    else
        prefix, partial = text:match("^(.*%s)([^%s]*)$")
        if prefix == nil then return false end

        local name, previous_args = prefix:match("^%s*/?(%S+)%s+(.*)$")
        local argument_count = 0
        if previous_args then
            for _ in previous_args:gmatch("%S+") do
                argument_count = argument_count + 1
            end
        end
        if argument_count > 0 then return false end

        if name == "give" then
            local items = require("src.data.items")
            local blocks = require("src.data.blocks")
            local names = {}
            for item in pairs(items) do names[item] = true end
            for block in pairs(blocks) do names[block] = true end
            for item in pairs(names) do
                if item:sub(1, #partial) == partial then
                    matches[#matches + 1] = item
                end
            end
        elseif name == "summon" then
            local entities = require("src.data.entities")
            for entity in pairs(entities) do
                if entity ~= "item" and entity:sub(1, #partial) == partial then
                    matches[#matches + 1] = entity
                end
            end
        end
    end

    table.sort(matches)
    if #matches == 0 then return false end

    local next_text = prefix .. matches[1]
    if #matches == 1 then
        next_text = next_text .. " "
    else
        completion_state = {
            prefix = prefix,
            matches = matches,
            index = 1,
            last_text = next_text,
        }
    end
    gui.edit("command", "text", next_text)
    return true
end

--- Draws the shared GUI (which includes the command input when open) and any
--- recent status message.
function command.draw()
    gui.draw()
    if message_text and now() < message_until then
        love.graphics.setColor(1, 1, 1)
        require("engine.ui").print_percent(message_text, 50, 12)
    end
end

--- Keeps the GUI updated and opens the command input on `t`.
function command.update()
    -- gui.add overwrites an entry with the same id: without this check, the
    -- typed text would be cleared every frame while `t` is held down.
    if not gui.exists("command") and love.keyboard.isDown("t") then
        completion_state = nil
        gui.add({
            type = "input",
            text = "",
            selected = true,
            id = "command",
            w = 230,
            h = 35,
            x = 10,
            y = 5,
            width = 230,
            height = 35,
            hover = 1,
            callback = function() command.enter() end,
            on_keypressed = function(key)
                if key == "tab" then
                    return complete(gui.get("command", "text") or "")
                end
                completion_state = nil
                return false
            end,
        })
    end
    gui.update()
end

return command
