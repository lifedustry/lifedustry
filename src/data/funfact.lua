--[[
    funfact.lua — picks a random fun fact shown on the main menu.

    Facts themselves live in the localisation files (locales.texts.funfact).
]]
local funfact = {}

--- Returns a random index into locales.texts.funfact.
---@return number
function funfact.random()
    return love.math.random(1, #locales.texts.funfact)
end

return funfact
