--[[
    healthbar.lua — small world-space health bar.

    Used above trees (props with `hp`) and every entity that has HP. The bar is
    drawn in world coordinates, so it is meant to be called while the camera
    transform is active. The fill colour goes from green (full) through yellow
    to red (nearly dead).
]]

local healthbar = {}

--- Draws a health bar centred on `x` and starting at `y`.
---@param x number centre x in world pixels
---@param y number top y in world pixels
---@param hp number current health
---@param maxhp number maximum health
---@param width number|nil bar width in pixels (default 40)
---@param height number|nil bar height in pixels (default 5)
function healthbar.draw(x, y, hp, maxhp, width, height)
    hp = tonumber(hp)
    maxhp = tonumber(maxhp)
    if not hp or not maxhp or maxhp <= 0 then return end

    width = width or 40
    height = height or 5
    local ratio = math.max(0, math.min(1, hp / maxhp))
    local left = x - width / 2

    -- Dark outline, then a dim track, then the coloured fill.
    love.graphics.setColor(0, 0, 0, 0.8)
    love.graphics.rectangle("fill", left - 1, y - 1, width + 2, height + 2)
    love.graphics.setColor(0.12, 0.12, 0.12, 0.85)
    love.graphics.rectangle("fill", left, y, width, height)

    -- Green at full health, yellow around half, red when nearly dead.
    local r, g
    if ratio > 0.5 then
        r, g = (1 - ratio) * 2, 1
    else
        r, g = 1, ratio * 2
    end
    love.graphics.setColor(r, g, 0.1, 1)
    love.graphics.rectangle("fill", left, y, width * ratio, height)

    love.graphics.setColor(1, 1, 1, 1)
end

return healthbar
