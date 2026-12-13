--[[
    event.lua — runtime state of the currently active world event.

    Event definitions live in src/data/events.lua (update/draw/timer/duration).
    event.actual holds the running one; when its timer exceeds its duration the
    event stops and can be replaced.
]]

local events = require("src.data.events")

event = {}

-- The currently running event (empty table when nothing is active).
event.actual = {}

--- Advances the active event, ending it once its duration is over.
---@param dt number seconds since the previous frame
function event.update(dt)
    if event.actual.name then
        if events[event.actual.name].timer < events[event.actual.name].duration then
            events.winter.update(dt)
            events.winter.timer = events.winter.timer + 1
        else
            event.actual = {} -- event finished
        end
    end
end

--- Draws the active event (if it still has time left).
function event.draw()
    if event.actual.name then
        if events[event.actual.name].timer < events[event.actual.name].duration then
            events[event.actual.name].draw()
        end
    end
end

return event
