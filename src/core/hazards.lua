--[[
    hazards.lua — contact damage shared by ground blocks and props (cacti).

    A block or prop definition may declare:
      * damage          — HP removed from an entity standing on/over the tile
      * damage_cooldown — seconds before the same entity can be hurt again

    Both the offline map and the authoritative server call hazards.tick(), so
    cactus blocks, cactus floors and wild cacti hurt players and mobs the same
    way in single-player and multiplayer.
]]

local hazards = {}

hazards.DEFAULT_COOLDOWN = 0.8

--- Returns the damage and cooldown of the strongest hazard among `defs`.
---@param ... table|nil block/prop definitions
---@return number|nil damage
---@return number cooldown
local function strongest(...)
    local damage, cooldown
    for index = 1, select("#", ...) do
        local def = select(index, ...)
        local value = def and tonumber(def.damage)
        if value and value > 0 and (not damage or value > damage) then
            damage = value
            cooldown = tonumber(def.damage_cooldown) or hazards.DEFAULT_COOLDOWN
            if cooldown < 0 then cooldown = 0 end
        end
    end
    return damage, cooldown or hazards.DEFAULT_COOLDOWN
end

--- Returns the hazard values of a ground block plus a prop on the same tile.
---@param ground_def table|nil ground block definition
---@param prop_def table|nil prop block definition
---@return number|nil damage
---@return number cooldown
function hazards.at(ground_def, prop_def)
    return strongest(ground_def, prop_def)
end

--- Advances an entity's hazard cooldown and applies damage when it is ready.
--- `entity.hazard_timer` is stored on the entity table (player, mob, server
--- entity) so cooldowns work for every kind of mover.
---@param entity table mover with x/y (and mutable hazard_timer field)
---@param dt number seconds since the previous frame
---@param ground_def table|nil ground block definition under the entity
---@param prop_def table|nil prop block definition under the entity
---@param apply_damage fun(amount: number) damage callback
---@return boolean hurt true when damage was applied this tick
function hazards.tick(entity, dt, ground_def, prop_def, apply_damage)
    if not entity then return false end
    dt = math.max(0, tonumber(dt) or 0)

    local timer = (tonumber(entity.hazard_timer) or 0) - dt
    if timer < 0 then timer = 0 end

    local damage, cooldown = hazards.at(ground_def, prop_def)
    if damage and timer <= 1e-6 then
        if apply_damage then apply_damage(damage) end
        timer = cooldown
        entity.hazard_timer = timer
        return true
    end

    entity.hazard_timer = timer
    return false
end

return hazards
