--[[
    midi_source.lua — plays .mid files through the built-in synthesizer.

    LÖVE has no native MIDI playback, so engine/audio/midi.lua parses the
    Standard MIDI File and engine/audio/synth.lua renders it to stereo audio
    at runtime using the bundled SF3 soundfont (voice-crystal.sf3). Rendered
    Sources are cached per file: re-entering a biome does not synthesize the
    track again, and decoded soundfont samples stay cached across tracks.
]]

local midi = require("engine.audio.midi")
local synth = require("engine.audio.synth")

local midi_source = {}

-- Output sample rate for MIDI rendering (22050 Hz is plenty for game music).
midi_source.sample_rate = synth.default_sample_rate
midi_source.soundfont_path = synth.soundfont_path

local cache = {}

--- Parses and renders a .mid file without creating a Source.
---@param path string path to a .mid file
---@param options table|nil { sample_rate = number, soundfont = path|table|false }
---@return love.SoundData sound_data
---@return table song parsed MIDI data
function midi_source.render(path, options)
    local song = midi.load(path)
    local render_options = {
        sample_rate = (options and options.sample_rate) or midi_source.sample_rate,
    }
    if options and options.soundfont ~= nil then
        render_options.soundfont = options.soundfont
    end
    local rendered = synth.render(song, render_options)
    return synth.to_sound_data(rendered), song
end

--- Loads a .mid file as a LÖVE Source (cached after the first render).
---@param path string path to a .mid file
---@param options table|nil { sample_rate = number, soundfont = path|table|false }
---@return love.Source source
---@return table song parsed MIDI data
function midi_source.load(path, options)
    local cached = cache[path]
    if cached then return cached.source, cached.song end

    local sound_data, song = midi_source.render(path, options)
    local source = love.audio.newSource(sound_data, "static")
    cache[path] = { source = source, song = song }
    return source, song
end

--- Drops every cached Source (for example after reloading assets).
function midi_source.clear()
    cache = {}
end

--- Returns the number of rendered files currently cached.
---@return integer
function midi_source.count()
    local n = 0
    for _ in pairs(cache) do n = n + 1 end
    return n
end

return midi_source
