--[[
    worldgen.lua — deterministic, seed-based procedural world generation.

    The same (seed, ix, iy) always produces the exact same biome, ground block
    and prop on every supported Lua runtime (LuaJIT / Lua 5.4 / Lua 5.5) and on
    both the client and the server:
      * all random-looking values come from an integer hash whose intermediate
        results stay below 2^53, so LuaJIT doubles and Lua 5.4/5.5 integers
        produce identical values;
      * each noise layer uses its own salt (stream id), and tile coordinates
        are never shifted by the seed, so large seeds and negative coordinates
        stay precise and different seeds generate completely different worlds;
      * no love.math, math.random or other mutable RNG state is used.

    API:
      * worldgen.normalize_seed(seed)  -> canonical integer seed
      * worldgen.biome_at(seed, ix, iy) -> biome definition
      * worldgen.block_at(seed, ix, iy) -> floor block key
      * worldgen.prop_at(seed, ix, iy)  -> prop key or nil

    Generation is driven entirely by src/data/biomes.lua:
      * biome_at resolves the biome from two value-noise fields (height +
        temperature) and each biome's `noises`.
      * block_at returns the biome's `floor` block.
      * prop_at evaluates the biome's `props` rules with 2D Perlin gradient
        noise (cluster + scatter fields) and returns the matching prop.
        A rule can give a single `block` or a `blocks` list; list rules pick a
        variant deterministically from the seed and tile coordinates.
]]

local biomes = require("src.data.biomes")

local worldgen = {}

-- Prime just below 2^26. Every hash product is at most (MOD-1)^2, which is
-- below 2^53, so doubles (LuaJIT) and 64-bit integers (Lua 5.4+) agree
-- bit-for-bit without any overflow or rounding differences.
local HASH_MOD = 67108859

-- Per-layer salts keep the height, temperature, cluster and scatter fields
-- statistically independent for the same seed and tile.
local HEIGHT_SALT = 104729
local TEMPERATURE_SALT = 15485863
local CLUSTER_SALT = 32452843
local SCATTER_SALT = 49979687
local VARIANT_SALT = 61094059

--- Normalises a seed to an integer. Nil/invalid/non-finite seeds become 0.
---@param seed number|string|nil
---@return number
local function normalize_seed(seed)
    local value = tonumber(seed)
    if not value or value ~= value
        or value == math.huge or value == -math.huge then
        return 0
    end
    return math.floor(value)
end
worldgen.normalize_seed = normalize_seed

--- Deterministic 2D integer hash over (seed, tile/lattice x, y, layer salt).
--- Returns an integer in [0, HASH_MOD).
local function hash(seed, x, y, salt)
    x = math.floor(x)
    y = math.floor(y)
    local h = ((seed % HASH_MOD) + ((salt or 0) % HASH_MOD)) % HASH_MOD
    h = (h + (x % HASH_MOD) * 131071 + (y % HASH_MOD) * 524287) % HASH_MOD
    h = (h * h + h * 31 + 12345) % HASH_MOD
    h = (h * 48271 + 17) % HASH_MOD
    h = (h * h + h * 17 + 37) % HASH_MOD
    h = (h * 48271 + 7) % HASH_MOD
    return h
end

local function smooth(value)
    return value * value * (3 - 2 * value)
end

--- Smooth 2D value noise in [0, 1].
local function value_noise(seed, salt, x, y)
    local x0, y0 = math.floor(x), math.floor(y)
    local tx, ty = smooth(x - x0), smooth(y - y0)

    local scale = 1 / HASH_MOD
    local a = hash(seed, x0, y0, salt) * scale
    local b = hash(seed, x0 + 1, y0, salt) * scale
    local c = hash(seed, x0, y0 + 1, salt) * scale
    local d = hash(seed, x0 + 1, y0 + 1, salt) * scale

    local top = a + (b - a) * tx
    local bottom = c + (d - c) * tx
    return top + (bottom - top) * ty
end

-- Gradient table for classic 2D Perlin noise (8 evenly spaced unit vectors).
local GRADIENTS = {
    { 1, 0 }, { 0.7071067811865476, 0.7071067811865476 },
    { 0, 1 }, { -0.7071067811865476, 0.7071067811865476 },
    { -1, 0 }, { -0.7071067811865476, -0.7071067811865476 },
    { 0, -1 }, { 0.7071067811865476, -0.7071067811865476 },
}

--- Perlin fade curve: 6t^5 - 15t^4 + 10t^3.
local function fade(value)
    return value * value * value * (value * (value * 6 - 15) + 10)
end

--- 2D Perlin gradient noise mapped to [0, 1].
local function perlin(seed, salt, x, y)
    local x0, y0 = math.floor(x), math.floor(y)
    local fx, fy = x - x0, y - y0

    local function corner(ix, iy, dx, dy)
        local gradient = GRADIENTS[hash(seed, ix, iy, salt) % #GRADIENTS + 1]
        return gradient[1] * dx + gradient[2] * dy
    end

    local n00 = corner(x0, y0, fx, fy)
    local n10 = corner(x0 + 1, y0, fx - 1, fy)
    local n01 = corner(x0, y0 + 1, fx, fy - 1)
    local n11 = corner(x0 + 1, y0 + 1, fx - 1, fy - 1)

    local u, v = fade(fx), fade(fy)
    local nx0 = n00 + (n10 - n00) * u
    local nx1 = n01 + (n11 - n01) * u
    local value = nx0 + (nx1 - nx0) * v
    -- Maximum amplitude of 2D unit-gradient Perlin noise is ~0.707.
    value = value * 0.7071067811865476 + 0.5
    if value < 0 then return 0 end
    if value > 1 then return 1 end
    return value
end

--- Returns true when `value` is strictly inside `range` (unbounded sides are
--- allowed when min/max is omitted).
local function in_range(value, range, min_bias)
    if not range then return true end
    local min = range.min and (range.min + (min_bias or 0))
    if min and value <= min then return false end
    if range.max and value >= range.max then return false end
    return true
end

--- Resolves the biome and noise fields for a tile.
---@param seed number|string
---@param ix number integer tile x
---@param iy number integer tile y
---@return table|nil biome matching biome definition (nil if none)
---@return number height height noise value in [0, 1)
---@return number temperature temperature noise value in [0, 1)
local function resolve_biome(seed, ix, iy)
    seed = normalize_seed(seed)
    ix, iy = math.floor(ix), math.floor(iy)
    local config = biomes.config or {}
    local height_scale = tonumber(config.height_scale) or 480
    local temperature_scale = tonumber(config.temperature_scale) or 960

    local height = value_noise(seed, HEIGHT_SALT,
        ix / height_scale, iy / height_scale)
    local temperature = value_noise(seed, TEMPERATURE_SALT,
        ix / temperature_scale, iy / temperature_scale)

    local fallback
    for _, biome in ipairs(biomes) do
        if biome.default then
            fallback = biome
        elseif biome.noises
            and biome.noises.height and biome.noises.temperature
            and in_range(height, biome.noises.height)
            and in_range(temperature, biome.noises.temperature) then
            return biome, height, temperature
        end
    end

    return fallback, height, temperature
end

--- Returns the biome definition at a tile.
---@param seed number|string
---@param ix number integer tile x
---@param iy number integer tile y
---@return table|nil biome biome definition
function worldgen.biome_at(seed, ix, iy)
    local biome = resolve_biome(seed, ix, iy)
    return biome
end

--- Returns the ground block key generated for a tile (the biome `floor`).
---@param seed number|string
---@param ix number integer tile x
---@param iy number integer tile y
---@return string|nil block key from src/data/blocks.lua
function worldgen.block_at(seed, ix, iy)
    local biome = resolve_biome(seed, ix, iy)
    return biome and biome.floor
end

--- Returns the prop key generated for a tile, or nil for an empty prop layer.
--- Props are evaluated from the biome's `props` list in order; the first rule
--- matching both its cluster and scatter noise ranges wins. Generated props
--- depend only on the seed and tile coordinates (not on map edits), so the
--- server and every client always agree on the generated prop layer.
---@param seed number|string
---@param ix number integer tile x
---@param iy number integer tile y
---@return string|nil prop key from src/data/blocks.lua (e.g. "tree", "bush")
function worldgen.prop_at(seed, ix, iy)
    seed = normalize_seed(seed)
    ix, iy = math.floor(ix), math.floor(iy)
    local biome = resolve_biome(seed, ix, iy)
    if not biome or not biome.props then return nil end

    local config = biomes.config or {}
    local noise_scale = tonumber(config.prop_noise_scale) or 1
    local empty_bias = tonumber(config.prop_empty_bias) or 0

    for index, rule in ipairs(biome.props) do
        local cluster_rule = rule.cluster or {}
        local scatter_rule = rule.scatter or {}
        -- Distinct salts per rule avoid identical patch patterns between props.
        local cluster_salt = (CLUSTER_SALT + index * 7919) % HASH_MOD
        local scatter_salt = (SCATTER_SALT + index * 104729) % HASH_MOD
        local cluster_scale = (cluster_rule.scale or 6) * noise_scale
        local scatter_scale = (scatter_rule.scale or 2.5) * noise_scale

        local cluster = perlin(seed, cluster_salt,
            ix / cluster_scale, iy / cluster_scale)
        if in_range(cluster, cluster_rule, empty_bias) then
            local scatter = perlin(seed, scatter_salt,
                ix / scatter_scale, iy / scatter_scale)
            if in_range(scatter, scatter_rule, empty_bias) then
                if rule.blocks and #rule.blocks > 0 then
                    local variant_salt = (VARIANT_SALT + index * 15485863) % HASH_MOD
                    local pick = hash(seed, ix, iy, variant_salt) / HASH_MOD
                    local choice = math.floor(pick * #rule.blocks) + 1
                    if choice > #rule.blocks then choice = #rule.blocks end
                    return rule.blocks[choice]
                end
                return rule.block
            end
        end
    end

    return nil
end

return worldgen
