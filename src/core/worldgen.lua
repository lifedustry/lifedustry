local biomes = require("src.data.biomes")

local worldgen = {}
local MODULUS = 2147483647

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

function worldgen.block_at(seed, ix, iy)
    seed = tonumber(seed) or 0
    local height = noise(seed, (ix + seed) / 16, (iy + seed) / 16)
    local temperature = noise(seed + 7919, (ix + seed) / 32, (iy + seed) / 32)

    local fallback
    for _, biome in ipairs(biomes) do
        if biome.default then
            fallback = biome
        elseif height > biome.noises.height.min and height < biome.noises.height.max
            and temperature > biome.noises.temperature.min and temperature < biome.noises.temperature.max then
            return biome.floor
        end
    end

    return fallback and fallback.floor
end

return worldgen
