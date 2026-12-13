--[[
    events.lua — world event definitions.

    An event has a `timer`, a `duration`, and `update`/`draw` functions.
    src/core/event.lua drives the currently active one.
]]

local assets = require("engine.assets")

events = {}

-- Winter event: currently just draws a snowball marker in the top-left corner.
events.winter = {
    timer = 0,
    duration = 30000,
    update = function()
        return
    end,

    draw = function()
        love.graphics.draw(assets.textures.snowball, 0, 0)
    end
}

return events
