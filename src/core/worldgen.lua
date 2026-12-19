--[[
    worldgen.lua — data-driven procedural world generation.

    Generation is driven entirely by src/data/biomes.lua:
      * worldgen.biome_at(seed, ix, iy) — resolves the biome from the two
        value-noise fields (height + temperature) and each biome's `noises`.
      * worldgen.block_at(seed, ix, iy) — returns the biome's `floor` block.
      * worldgen.prop_at(seed, ix, iy)  — evaluates the biome's `props` rules
        (cluster + scatter noise) and returns the matching prop, if any.
]]

local biomes = require("src.data.biomes")

local worldgen = {}
local MODULUS = 2147483647
local TEMPERATURE_SEED = 7919

local function lattice_value(seed, x, y)
    local value = ((x % MODULUS) * 1000003 + (y % MODULUS) * 1000033 + (seed % MODULUS)) % MODULUS
    return ((value * 48271) % MODULUS) / MODULUS
end

local function smooth(value)
    return value * value * (3 - 2 * value)
end

local function noise(seed, x, y)
    local x0, y0 = math.floor(x), math.floor(y)
    local tx, ty = smooth(x - x0), smooth(y - y0)
    local a = lattice_value(seed, x0, y0)
    local b = lattice_value(seed, x0 + 1, y0)
    local c = lattice_value(seed, x0, y0 + 1)
    local d = lattice_value(seed, x0 + 1, y0 + 1)
    local top = a + (b - a) * tx
    local bottom = c + (d - c) * tx
    return top + (bottom - top) * ty
end

--- Returns true when `value` is strictly inside `range` (unbounded sides are
--- allowed when min/max is omitted).
local function in_range(value, range)
    if not range then return true end
    if range.min and value <= range.min then return false end
    if range.max and value >= range.max then return false end
    return true
end

--- Resolves the biome and noise fields for a tile.
---@param seed number|string world seed
---@param ix number integer tile x
---@param iy number integer tile y
---@return table|nil biome matching biome definition (nil if none)
---@return number height height noise value in [0, 1)
---@return number temperature temperature noise value in [0, 1)
local function resolve_biome(seed, ix, iy)
    seed = tonumber(seed) or 0
    local config = biomes.config or {}
    local height_scale = config.height_scale or 16
    local temperature_scale = config.temperature_scale or 32

    local height = noise(seed, (ix + seed) / height_scale, (iy + seed) / height_scale)
    local temperature = noise(seed + TEMPERATURE_SEED,
        (ix + seed) / temperature_scale, (iy + seed) / temperature_scale)

    local fallback
    for _, biome in ipairs(biomes) do
        if biome.default then
            fallback = biome
        elseif biome.noises
            and in_range(height, biome.noises.height)
            and in_range(temperature, biome.noises.temperature) then
            return biome, height, temperature
        end
    end

    return fallback, height, temperature
end

--- Returns the biome definition at a tile.
---@param seed number|string world seed
---@param ix number integer tile x
---@param iy number integer tile y
---@return table|nil biome biome definition
function worldgen.biome_at(seed, ix, iy)
    local biome = resolve_biome(seed, ix, iy)
    return biome
end

--- Returns the ground block key generated for a tile (the biome `floor`).
---@param seed number|string world seed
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
---@param seed number|string world seed
---@param ix number integer tile x
---@param iy number integer tile y
---@return string|nil prop key from src/data/blocks.lua (e.g. "tree", "bush")
function worldgen.prop_at(seed, ix, iy)
    seed = tonumber(seed) or 0
    local biome = resolve_biome(seed, ix, iy)
    if not biome or not biome.props then return nil end

    for index, rule in ipairs(biome.props) do
        local cluster_rule = rule.cluster or {}
        local scatter_rule = rule.scatter or {}
        -- Distinct seeds per rule avoid identical patch patterns between props.
        local cluster_seed = seed + 4241 + index * 7919
        local scatter_seed = seed + 9901 + index * 104729
        local cluster_scale = cluster_rule.scale or 6
        local scatter_scale = scatter_rule.scale or 2.5

        local cluster = noise(cluster_seed,
            (ix + cluster_seed) / cluster_scale, (iy + cluster_seed) / cluster_scale)
        if in_range(cluster, cluster_rule) then
            local scatter = noise(scatter_seed,
                (ix + scatter_seed) / scatter_scale, (iy + scatter_seed) / scatter_scale)
            if in_range(scatter, scatter_rule) then
                return rule.block
            end
        end
    end

    return nil
end

return worldgen
