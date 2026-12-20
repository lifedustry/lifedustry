--[[
    collision.lua — height-field collision for constructions.

    Pure Lua (no LÖVE): shared by the client (player movement) and the server
    (mob movement, placement checks).

    Every construction prop declares a `shape` (see collision.shapes) that
    gives the walkable surface height, in levels (ground = 0, one wooden
    block = 1), anywhere on its tile. Movers are axis-aligned boxes. One rule
    handles every case:

        a move is allowed when it does not raise the highest surface under
        the mover's box by more than collision.STEP.

    So:
      * solid blocks are impassable from the ground (1 level > STEP),
      * a ramp is climbable along its slope (its height grows continuously),
      * the sides of a ramp block once the slope is higher than STEP,
      * walking off a block or down a ramp is always possible,
      * a block placed on top of a mover lifts it up, so nobody gets stuck.

    There is no stored elevation: the mover's height is always the highest
    surface under its box, which keeps clients and server trivially in sync.

    Movement is split into sub-steps no longer than MAX_SUBSTEP pixels and
    resolved axis by axis (sliding along walls), so fast movers or low frame
    rates cannot tunnel through a block, diagonally or not.

    Cost: a box smaller than a tile overlaps at most 4 tiles, so one height
    query is at most 4 table lookups; empty tiles cost nothing else.
]]

local collision = {}

--- Tile size in pixels (same as map.lua / server.lua).
collision.TILE = 64

--- Highest climbable height difference per sub-step, in levels.
collision.STEP = 0.2

--- Longest sub-step in pixels (a ramp rises 4/64 = 0.06 level per sub-step).
collision.MAX_SUBSTEP = 4

--- Half size of the player's collision box (sprite is 48 px wide).
collision.PLAYER_HALF = 18

--- Half size of a walking mob's collision box.
collision.MOB_HALF = 14

local floor, max, min, abs, ceil = math.floor, math.max, math.min, math.abs, math.ceil

--- Surface height of a ramp at local tile coordinates u, v in [0, 1].
--- Rotation 0 climbs towards the north (top of the screen), then clockwise
--- like the conveyor: 1 = east, 2 = south, 3 = west.
local function ramp_surface(rotation, u, v)
    if rotation == 1 then return u end
    if rotation == 2 then return v end
    if rotation == 3 then return 1 - u end
    return 1 - v
end

--[[
    Shapes. Each one is a table with:
      * max_height(def, rotation, x0, y0, x1, y1)
            highest surface over the local rectangle [x0,x1]x[y0,y1] of its
            tile (coordinates in [0, 1]), in levels
      * corners(def, rotation) -> nw, ne, se, sw
            surface height at the four tile corners (used to cast shadows)
]]
collision.shapes = {
    solid = {
        max_height = function(def)
            return def.height or 1
        end,
        corners = function(def)
            local h = def.height or 1
            return h, h, h, h
        end,
    },
    ramp = {
        max_height = function(def, rotation, x0, y0, x1, y1)
            -- The surface is linear: its maximum is on a corner.
            local h = max(
                ramp_surface(rotation, x0, y0), ramp_surface(rotation, x1, y0),
                ramp_surface(rotation, x0, y1), ramp_surface(rotation, x1, y1))
            return h * (def.height or 1)
        end,
        corners = function(def, rotation)
            local h = def.height or 1
            return ramp_surface(rotation, 0, 0) * h, ramp_surface(rotation, 1, 0) * h,
                   ramp_surface(rotation, 1, 1) * h, ramp_surface(rotation, 0, 1) * h
        end,
    },
}

--- Returns the shape table of a block definition, or nil when it does not
--- collide.
---@param def table|nil block definition
---@return table|nil
function collision.shape_of(def)
    return def and def.shape and collision.shapes[def.shape]
end

--- Highest surface under a box centred on (cx, cy).
---@param lookup fun(ix: number, iy: number): table|nil, number|nil returns the
---       colliding block definition and its rotation at a tile, or nil
---@param cx number box centre x in pixels
---@param cy number box centre y in pixels
---@param half number half size of the box in pixels
---@return number height in levels (0 = ground)
function collision.height_at(lookup, cx, cy, half)
    local T = collision.TILE
    local left, top = cx - half, cy - half
    local right, bottom = cx + half, cy + half
    local best = 0
    -- Right/bottom edges are exclusive: touching a tile is not overlapping it.
    for iy = floor(top / T), ceil(bottom / T) - 1 do
        for ix = floor(left / T), ceil(right / T) - 1 do
            local def, rotation = lookup(ix, iy)
            local shape = collision.shape_of(def)
            if shape then
                local ox, oy = ix * T, iy * T
                local h = shape.max_height(def, (rotation or 0) % 4,
                    (max(left, ox) - ox) / T, (max(top, oy) - oy) / T,
                    (min(right, ox + T) - ox) / T, (min(bottom, oy + T) - oy) / T)
                if h > best then best = h end
            end
        end
    end
    return best
end

--- True when a box overlaps tile (ix, iy).
---@param cx number box centre x
---@param cy number box centre y
---@param half number half size of the box
---@param ix number tile x
---@param iy number tile y
---@return boolean
function collision.box_overlaps_tile(cx, cy, half, ix, iy)
    local T = collision.TILE
    return cx + half > ix * T and cx - half < (ix + 1) * T
       and cy + half > iy * T and cy - half < (iy + 1) * T
end

--- Moves a box by (dx, dy), stopping against constructions and sliding
--- along them.
---@param lookup fun(ix: number, iy: number): table|nil, number|nil see height_at
---@param x number box centre x
---@param y number box centre y
---@param dx number wanted x displacement in pixels
---@param dy number wanted y displacement in pixels
---@param half number half size of the box
---@return number x new centre x
---@return number y new centre y
---@return number height surface height under the box at the end, in levels
function collision.move(lookup, x, y, dx, dy, half)
    local step = collision.STEP
    local h = collision.height_at(lookup, x, y, half)
    local distance = max(abs(dx), abs(dy))
    if distance == 0 then return x, y, h end

    local count = ceil(distance / collision.MAX_SUBSTEP)
    local sx, sy = dx / count, dy / count

    for _ = 1, count do
        if sx ~= 0 then
            local nh = collision.height_at(lookup, x + sx, y, half)
            if nh <= h + step then
                x, h = x + sx, nh
            else
                -- Blocked: creep closer so the box ends flush with the wall.
                local part = sx
                for _ = 1, 3 do
                    part = part / 2
                    local ph = collision.height_at(lookup, x + part, y, half)
                    if ph <= h + step then x, h = x + part, ph end
                end
                sx = 0
            end
        end
        if sy ~= 0 then
            local nh = collision.height_at(lookup, x, y + sy, half)
            if nh <= h + step then
                y, h = y + sy, nh
            else
                local part = sy
                for _ = 1, 3 do
                    part = part / 2
                    local ph = collision.height_at(lookup, x, y + part, half)
                    if ph <= h + step then y, h = y + part, ph end
                end
                sy = 0
            end
        end
        if sx == 0 and sy == 0 then break end
    end

    return x, y, h
end

return collision
