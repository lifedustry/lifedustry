--[[
    biomes.lua — biome table used by the map generator.

    Each biome matches a range of the two noise fields (temperature and height)
    and defines its ground block (`floor`) and its mob type (`mob`). Biomes are
    checked in array order (1, 2, 3, ...), so the first match wins — the index
    therefore acts as a priority level.
]]
biomes = {}

biomes[1] = {
    noises = {
        temperature = {min = 0, max = 1},
        height = {min = 0, max = 1}
    },
    mob = "chicken",
    floor = "grass"
}


biomes[2] = {
    noises = {
        temperature = {min = 0.8, max = 1},
        height = {min = 0.2, max = 1}
    },
    mob = "ball",
    floor = "sand"
}


biomes[3] = {
    noises = {
        temperature = {min = 0, max = 0.3},
        height = {min = 0.5, max = 1}
    },
    mob = "snowman",
    floor = "snow"
}

biomes[4] = {
    noises = {
        temperature = {min = 0.2, max = 1},
        height = {min = 0, max = 0.2}
    },
    mob = "fish",
    floor = "water"
}

biomes[5] = {
    noises = {
        temperature = {min = 0, max = 1},
        height = {min = 0.8, max = 1}
    },
    mob = "run",
    floor = "stone"
}


return biomes
