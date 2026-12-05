local hotbar = require("src.ui.hud.hotbar")
local hpbar = require("src.ui.hud.hpbar")

local hud = {}

function hud.draw()
    hotbar.draw()
    hpbar.draw()
end

function hud.update(dt)
    hotbar.update(dt)
end

return hud
