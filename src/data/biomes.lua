--[[
    biomes.lua — biome definitions used by the map generator.

    Each biome matches a range of the two value-noise fields (temperature and
    height). Specific biomes are checked in array order; the biome marked
    `default` is used only when no specific biome matches.

    Biome fields:
      * id      — stable identifier used for debugging/inspection
      * noises  — { temperature = {min, max}, height = {min, max} }
      * floor   — ground block key from src/data/blocks.lua
      * mob     — mob type associated with the biome (optional)
      * props   — optional list of prop generation rules. Each rule:
            block   = prop key from src/data/blocks.lua
            cluster = { scale, min?, max? }  large-scale patch noise
            scatter = { scale, min?, max? }  per-tile placement noise
        The prop is placed when both noises fall inside their ranges, so
        props naturally form sparse patches inside matching biomes.

    World-space noise scales for the biome fields live in biomes.config.
]]

local biomes = {}

biomes.config = {
    height_scale = 16,
    temperature_scale = 32,
}

-- Default biome: grassy meadows with trees, rocks and small pebbles.
biomes[1] = {
    id = "meadow",
    noises = {
        temperature = {min = 0, max = 1},
        height = {min = 0, max = 1}
    },
    mob = "chicken",
    floor = "grass",
    default = true,
    props = {
        {
            block = "tree",
            cluster = {scale = 7, min = 0.68},
            scatter = {scale = 2.5, min = 0.58},
        },
        {
            block = "rock",
            cluster = {scale = 4, min = 0.72},
            scatter = {scale = 2, min = 0.55},
        },
        {
            block = "pebble",
            cluster = {scale = 3, min = 0.62},
            scatter = {scale = 1.8, min = 0.58},
        },
    },
}

-- Warm coast: sand with rocks and scattered pebbles.
biomes[2] = {
    id = "beach",
    noises = {
        temperature = {min = 0.8, max = 1},
        height = {min = 0.2, max = 1}
    },
    mob = "ball",
    floor = "sand",
    props = {
        {
            block = "rock",
            cluster = {scale = 5, min = 0.80},
            scatter = {scale = 2, min = 0.62},
        },
        {
            block = "pebble",
            cluster = {scale = 3, min = 0.55},
            scatter = {scale = 1.6, min = 0.52},
        },
    },
}

-- Cold highlands: snow with sparse trees, rocks and pebbles.
biomes[3] = {
    id = "tundra",
    noises = {
        temperature = {min = 0, max = 0.3},
        height = {min = 0.5, max = 1}
    },
    mob = "snowman",
    floor = "snow",
    props = {
        {
            block = "tree",
            cluster = {scale = 6, min = 0.78},
            scatter = {scale = 2.5, min = 0.62},
        },
        {
            block = "rock",
            cluster = {scale = 4.5, min = 0.72},
            scatter = {scale = 2, min = 0.58},
        },
        {
            block = "pebble",
            cluster = {scale = 3, min = 0.62},
            scatter = {scale = 1.8, min = 0.58},
        },
    },
}

-- Low wetlands: water, no props.
biomes[4] = {
    id = "wetland",
    noises = {
        temperature = {min = 0.2, max = 1},
        height = {min = 0, max = 0.2}
    },
    mob = "fish",
    floor = "water",
}

-- High rocky biome: stone ground with extra rocks, pebbles and no mobs.
biomes[5] = {
    id = "rockland",
    noises = {
        temperature = {min = 0, max = 1},
        height = {min = 0.8, max = 1}
    },
    mob = "run",
    floor = "stone",
    props = {
        {
            block = "rock",
            cluster = {scale = 4, min = 0.62},
            scatter = {scale = 2, min = 0.52},
        },
        {
            block = "pebble",
            cluster = {scale = 3, min = 0.50},
            scatter = {scale = 1.6, min = 0.50},
        },
    },
}

return biomes
