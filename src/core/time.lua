--[[
    time.lua — day/night cycle clock.

    time.timer goes from 0 (night) to 10000 (day) and back. The renderer uses
    the normalised value as a greyscale tint, so the world darkens and brightens
    over time.
]]

local time = {}

-- Current clock value: 0 = darkest, 10000 = brightest.
time.timer = 10000

-- +1 while brightening, -1 while darkening.
time.direction = 1

-- Clock units per second.
time.speed = 50

--- Advances the clock and bounces at both ends.
---@param dt number seconds since the previous frame
function time.update(dt)
    time.timer = time.timer + (time.speed * dt * time.direction)

    -- Reverse direction at the extremes instead of wrapping.
    if time.timer >= 10000 then
        time.timer = 10000
        time.direction = -1
    elseif time.timer <= 0 then
        time.timer = 0
        time.direction = 1
    end
end

return time
