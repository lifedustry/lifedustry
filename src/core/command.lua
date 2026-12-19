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

--- Called when Enter is pressed in the command input: parses and runs the text.
function command.enter()
    local text = gui.get("command", "text") or ""

    -- "/give rock 10" -> name = "give", rest = "rock 10"
    local name, rest = text:match("^/?(%S*)%s*(.*)$")
    local run = name and command.list[name]

    if run then
        -- Split the remaining text into the first argument and an amount.
        local arg, amount = rest:match("^(%S*)%s*(%S*)")
        run(arg, tonumber(amount))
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

--- Draws the shared GUI (which includes the command input when open).
function command.draw()
    gui.draw()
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
