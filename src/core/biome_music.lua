--[[
    biome_music.lua — per-biome background music.

    Watches the biome under the player and crossfades between the matching
    tracks in assets.audios.music (see the `music` field in src/data/biomes.lua).
    The menu music is handled separately by the menu scene.
]]

local map = require("src.core.map")
local player = require("src.core.player")
local worldgen = require("src.core.worldgen")
local assets = require("engine.assets")

local biome_music = {}

-- Must match the tile size used by src/core/map.lua.
local TILE_SIZE = 64

local TARGET_VOLUME = 0.3
local FADE_IN = 1.2
local FADE_OUT = 0.8

-- Active track: { source = love.Source, volume = number }.
biome_music.current = nil

-- Track fading out after a biome change.
biome_music.fading = nil

-- Biome currently playing, used to avoid restarting the same track.
local current_biome = nil

-- Seed the current biome was resolved for.
local last_seed = nil

--- Stops a source safely.
local function stop_source(source)
    if source then source:stop() end
end

--- Starts a new track and crossfades out the previous one.
---@param source love.Source|nil
local function switch_to(source)
    if biome_music.current and biome_music.current.source == source then return end

    -- A previous fade is no longer needed once a new track starts.
    if biome_music.fading then
        stop_source(biome_music.fading.source)
        biome_music.fading = nil
    end

    if biome_music.current then
        biome_music.fading = biome_music.current
    end
    biome_music.current = nil

    if not source then return end

    source:stop()
    source:setLooping(true)
    source:setVolume(0)
    source:play()
    biome_music.current = { source = source, volume = 0 }
end

--- Stops the current music immediately (also used when leaving the game).
function biome_music.stop()
    stop_source(biome_music.current and biome_music.current.source)
    stop_source(biome_music.fading and biome_music.fading.source)
    biome_music.current = nil
    biome_music.fading = nil
    current_biome = nil
end

--- Stops the music and forgets the current world (called when a game starts).
function biome_music.reset()
    last_seed = nil
    biome_music.stop()
end

--- Resolves the biome under the player, or nil before the seed is known.
---@return table|nil
local function biome_at_player()
    if map.seed == nil then return nil end
    local ix = math.floor((player.x or 0) / TILE_SIZE)
    local iy = math.floor((player.y or 0) / TILE_SIZE)
    return worldgen.biome_at(map.seed, ix, iy)
end

--- Switches music with the player's biome and advances the crossfade.
---@param dt number seconds since the previous frame
function biome_music.update(dt)
    dt = dt or 0

    if map.seed ~= last_seed then
        last_seed = map.seed
        biome_music.stop()
    end

    local biome = biome_at_player()
    if biome and biome.id ~= current_biome then
        current_biome = biome.id
        local key = biome.music or biome.id
        switch_to(assets.audios.music[key])
    end

    local current = biome_music.current
    if current then
        current.volume = math.min(TARGET_VOLUME,
            current.volume + (TARGET_VOLUME / FADE_IN) * dt)
        current.source:setVolume(current.volume)
    end

    local fading = biome_music.fading
    if fading then
        fading.volume = math.max(0,
            fading.volume - (TARGET_VOLUME / FADE_OUT) * dt)
        fading.source:setVolume(fading.volume)
        if fading.volume <= 0 then
            stop_source(fading.source)
            biome_music.fading = nil
        end
    end
end

return biome_music
