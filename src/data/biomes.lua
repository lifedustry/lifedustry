--[[
    biomes.lua — biome definitions used by the map generator.

    Each biome matches a range of the two value-noise fields (temperature and
    height). Specific biomes are checked in array order; the biome marked
    `default` is used only when no specific biome matches.

    Biome fields:
      * id      — stable identifier used for debugging/inspection
      * noises  — { temperature = {min, max}, height = {min, max} }
      * floor   — ground block key from src/data/blocks.lua
      * icon    — texture key shown in the biome-change notification
      * music   — track key in assets.audios.music (optional)
      * music_file — .mid source for that track, synthesized at runtime (optional)
      * mob     — mob type associated with the biome (optional)
      * props   — optional list of prop generation rules evaluated with 2D
        Perlin gradient noise. Each rule:
            block   = prop key from src/data/blocks.lua
            cluster = { scale, min?, max? }  large-scale patch Perlin noise
            scatter = { scale, min?, max? }  per-tile placement Perlin noise
        The prop is placed when both noises fall inside their ranges, so
        props naturally form sparse patches inside matching biomes.

    World-space noise scales for the biome fields live in biomes.config.
]]

local biomes = {}

biomes.config = {
    -- Noise scales widened x30 so each biome spans ~30x more tiles.
    height_scale = 240,
    temperature_scale = 960,
    -- Prop Perlin noise features are enlarged x5 so patches span more tiles.
    prop_noise_scale = 5,
    -- Raise every prop threshold so larger empty gaps remain between patches.
    prop_empty_bias = 0.10,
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
    icon = "grass",
    music = "meadow",
    music_file = "assets/audios/music/meadow.mid",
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
    icon = "sand",
    music = "desert",
    music_file = "assets/audios/music/SoffQoffWord - Glide Toward The Sky [Life V1].mid",
    props = {
        {
            block = "cactus",
            cluster = {scale = 4.5, min = 0.64},
            scatter = {scale = 2.0, min = 0.54},
        },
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
    icon = "snow",
    music = "tundra",
    music_file = "assets/audios/music/tundra.mid",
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
    icon = "water",
    music = "wetland",
    music_file = "assets/audios/music/wetland.mid",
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
    icon = "stone",
    music = "rockland",
    music_file = "assets/audios/music/rockland.mid",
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

-- Append naturally generated collectible families (src/data/collectibles.lua)
-- after the base rules so existing trees/rocks/pebbles keep their exact tiles.
-- Each family rule picks one of its five variants deterministically per tile.
local collectibles = require("src.data.collectibles")
local biome_by_id = {}
for _, biome in ipairs(biomes) do
    if biome.id then biome_by_id[biome.id] = biome end
end

local family_counts = {}
for _, family in ipairs(collectibles.families) do
    local biome = biome_by_id[family.biome]
    if biome then
        biome.props = biome.props or {}
        local count = (family_counts[family.biome] or 0) + 1
        family_counts[family.biome] = count

        local variants = {}
        for entry_index, entry in ipairs(collectibles.list) do
            if entry.family == family.id then
                variants[#variants + 1] = entry.key
            end
        end

        biome.props[#biome.props + 1] = {
            blocks = variants,
            family = family.id,
            cluster = {
                scale = 4.2 + count * 0.8,
                min = 0.58 + (count - 1) * 0.03,
            },
            scatter = {
                scale = 2.0 + count * 0.28,
                min = 0.54 + (count - 1) * 0.025,
            },
        }
    end
end

return biomes
