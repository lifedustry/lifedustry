--[[
    synth.lua — software MIDI synthesizer for MIDI songs.

    Takes the note list produced by engine/audio/midi.lua and renders it into
    stereo floating-point buffers, then converts those buffers to a LÖVE
    SoundData. The primary renderer plays samples from the bundled SF3
    soundfont (engine/audio/soundfont.lua), honoring its presets, key/velocity
    zones, tuning, loop points, ADSR envelopes, pan and attenuation.

    A small built-in wavetable synthesizer remains as a fallback for
    environments where LÖVE's Ogg decoder is unavailable.
]]

local soundfont = require("engine.audio.soundfont")

local synth = {}

local DEFAULT_SAMPLE_RATE = 22050
local WAVE_SIZE = 2048
local SINE_SIZE = 4096

local function clamp(value, low, high)
    if value < low then return low end
    if value > high then return high end
    return value
end

-- Shared sine lookup table for building band-limited waveforms.
local SINE = {}
for i = 0, SINE_SIZE - 1 do
    SINE[i] = math.sin(2 * math.pi * i / SINE_SIZE)
end

-- Instrument presets: harmonic amplitudes (fundamental first), ADSR envelope
-- and output gain. `ring` instruments keep decaying after the key is released
-- instead of applying a separate release stage.
local PRESETS = {
    piano = {
        harmonics = { 1, 0.55, 0.32, 0.20, 0.13, 0.09, 0.06, 0.04 },
        attack = 0.003, decay = 1.8, sustain = 0.0, release = 0.25,
        gain = 0.62, ring = true,
    },
    harp = {
        harmonics = { 1, 0.45, 0.22, 0.12, 0.07, 0.04 },
        attack = 0.002, decay = 1.5, sustain = 0.0, release = 0.3,
        gain = 0.65, ring = true,
    },
    bell = {
        harmonics = { 1, 0.55, 0.30, 0.18, 0.10, 0.06, 0.035 },
        attack = 0.001, decay = 1.0, sustain = 0.0, release = 0.4,
        gain = 0.5, ring = true,
    },
    marimba = {
        harmonics = { 1, 0.28, 0.10, 0.04 },
        attack = 0.002, decay = 0.55, sustain = 0.0, release = 0.2,
        gain = 0.68, ring = true,
    },
    guitar = {
        harmonics = { 1, 0.75, 0.55, 0.38, 0.27, 0.19, 0.14, 0.10, 0.07 },
        attack = 0.003, decay = 0.6, sustain = 0.25, release = 0.12,
        gain = 0.42,
    },
    bass = {
        harmonics = { 1, 0.45, 0.22, 0.10, 0.05 },
        attack = 0.003, decay = 0.35, sustain = 0.6, release = 0.12,
        gain = 0.78,
    },
    strings = {
        harmonics = { 1, 0.50, 0.34, 0.25, 0.19, 0.14, 0.11, 0.08, 0.06 },
        attack = 0.12, decay = 0.3, sustain = 0.75, release = 0.35,
        gain = 0.33, detune = 0.0035,
    },
    pad = {
        harmonics = { 1, 0.42, 0.26, 0.16, 0.10, 0.07, 0.05 },
        attack = 0.4, decay = 0.5, sustain = 0.72, release = 0.9,
        gain = 0.30, detune = 0.004,
    },
    brass = {
        harmonics = { 1, 0.62, 0.42, 0.30, 0.21, 0.15 },
        attack = 0.045, decay = 0.2, sustain = 0.75, release = 0.2,
        gain = 0.40, detune = 0.002,
    },
    flute = {
        harmonics = { 1, 0.12, 0.05, 0.02 },
        attack = 0.045, decay = 0.1, sustain = 0.85, release = 0.18,
        gain = 0.62,
    },
    organ = {
        harmonics = { 1, 0.50, 0.25, 0.12, 0.06 },
        attack = 0.008, decay = 0.1, sustain = 0.9, release = 0.12,
        gain = 0.42,
    },
    lead = {
        harmonics = { 1, 0.37, 0.22, 0.15, 0.11, 0.08 },
        attack = 0.008, decay = 0.2, sustain = 0.7, release = 0.15,
        gain = 0.42,
    },
}

synth.presets = PRESETS
synth.default_sample_rate = DEFAULT_SAMPLE_RATE
synth.soundfont_path = "assets/audios/music/voice-crystal.sf3"
local soundfont_cache = {}

--- Maps a GM program number to a preset name.
---@param program integer 0-based General MIDI program
---@param channel integer 0-based MIDI channel (9 = percussion)
---@return string preset_name
local function preset_for(program, channel)
    if channel == 9 then return "drums" end
    if program == 46 then return "harp" end
    if program == 9 or program == 10 or program == 14 then return "bell" end
    if program == 12 or program == 13 then return "marimba" end
    if program >= 24 and program <= 31 then return "guitar" end
    if program >= 32 and program <= 39 then return "bass" end
    if program >= 40 and program <= 47 then return "strings" end
    if program >= 48 and program <= 55 then return "strings" end
    if program >= 56 and program <= 63 then return "brass" end
    if program >= 64 and program <= 71 then return "flute" end
    if program >= 72 and program <= 79 then return "flute" end
    if program >= 80 and program <= 87 then return "lead" end
    if program >= 88 and program <= 95 then return "pad" end
    if program >= 96 and program <= 103 then return "pad" end
    if program >= 104 and program <= 111 then return "harp" end
    if program >= 112 and program <= 119 then return "marimba" end
    return "piano"
end

synth.preset_for = preset_for

-- Cached band-limited waveforms, keyed by rate/preset/pitch.
local wave_cache = {}

--- Builds (or fetches) one cycle of the preset waveform for a pitch,
--- dropping harmonics above Nyquist so high notes do not alias.
local function get_wave(preset_name, preset, pitch, rate)
    local key = rate .. ":" .. preset_name .. ":" .. pitch
    local cached = wave_cache[key]
    if cached then return cached end

    local freq = 440 * 2 ^ ((pitch - 69) / 12)
    local harmonics = preset.harmonics
    local max_h = math.floor((rate / 2) / freq)
    if max_h < 1 then max_h = 1 end
    if max_h > #harmonics then max_h = #harmonics end

    local norm = 1e-9
    for h = 1, max_h do norm = norm + harmonics[h] end
    local inv_norm = 1 / norm

    local step_ratio = SINE_SIZE / WAVE_SIZE
    local wave = {}
    for i = 0, WAVE_SIZE - 1 do
        local value = 0
        for h = 1, max_h do
            local idx = math.floor(i * h * step_ratio) % SINE_SIZE
            value = value + harmonics[h] * SINE[idx]
        end
        wave[i] = value * inv_norm
    end

    wave_cache[key] = wave
    return wave
end

--- Renders one pitched (non-percussion) note into the stereo buffers.
local function render_pitched(left, right, length, note, preset_name, preset, rate)
    local pitch = note.pitch
    if pitch < 0 then pitch = 0 elseif pitch > 127 then pitch = 127 end

    local freq = 440 * 2 ^ ((pitch - 69) / 12)
    local wave = get_wave(preset_name, preset, pitch, rate)
    local inc = freq * WAVE_SIZE / rate

    local detune = preset.detune or 0
    local mix2 = detune > 0 and 0.5 or 0
    local inc2 = inc * (1 + detune)
    local inv_mix = 1 / (1 + mix2)
    local phase = 0
    local phase2 = WAVE_SIZE * 0.25

    local attack = preset.attack
    local decay = preset.decay
    local sustain = preset.sustain
    local release = preset.release
    local ring = preset.ring

    local dur = note.dur
    local total
    if ring then
        total = math.max(dur, attack + decay)
    else
        total = dur + release
    end

    local amp = note.vel * preset.gain * note.volume
    if amp <= 0 then return end

    local pan = note.pan or 0
    if pan < -1 then pan = -1 elseif pan > 1 then pan = 1 end
    local angle = (pan + 1) * math.pi / 4
    local gl = math.cos(angle) * amp
    local gr = math.sin(angle) * amp

    local attack_end = attack
    local decay_end = attack + decay
    local inv_attack = attack > 0 and (1 / attack) or 0
    local inv_decay = decay > 0 and (1 / decay) or 0
    local inv_release = release > 0 and (1 / release) or 0
    local sustain_delta = sustain - 1
    local stop_at_zero = ring and sustain <= 0

    local start = math.floor(note.t * rate + 0.5)
    local count = math.floor(total * rate + 0.5)
    local inv_rate = 1 / rate

    for i = 0, count - 1 do
        local t = i * inv_rate
        local env
        if t < attack_end then
            env = t * inv_attack
        elseif t < decay_end then
            env = 1 + sustain_delta * ((t - attack_end) * inv_decay)
        else
            env = sustain
        end

        if not ring and t >= dur then
            local rel = (t - dur) * inv_release
            if rel >= 1 then break end
            env = env * (1 - rel)
        elseif stop_at_zero and t >= decay_end then
            break
        end

        local value
        if mix2 > 0 then
            value = (wave[math.floor(phase)] + wave[math.floor(phase2)] * mix2)
                * inv_mix * env
        else
            value = wave[math.floor(phase)] * env
        end

        local pos = start + i
        if pos >= 0 and pos < length then
            left[pos] = left[pos] + value * gl
            right[pos] = right[pos] + value * gr
        end

        phase = phase + inc
        if phase >= WAVE_SIZE then phase = phase - WAVE_SIZE end
        if mix2 > 0 then
            phase2 = phase2 + inc2
            if phase2 >= WAVE_SIZE then phase2 = phase2 - WAVE_SIZE end
        end
    end
end

--- Adds a tom-like falling sine hit.
local function add_tom(left, right, length, start, gl, gr, rate, base_freq, decay, gain)
    local count = math.floor(decay * 5 * rate)
    local phase = 0
    for i = 0, count - 1 do
        local t = i / rate
        local f = base_freq * (0.55 + 0.45 * math.exp(-t / (decay * 0.6)))
        phase = phase + 2 * math.pi * f / rate
        local env = math.exp(-t / decay) * (1 - math.exp(-t / 0.002))
        local value = math.sin(phase) * env * gain
        local pos = start + i
        if pos >= 0 and pos < length then
            left[pos] = left[pos] + value * gl
            right[pos] = right[pos] + value * gr
        end
    end
end

--- Renders one percussion note (MIDI channel 10) into the stereo buffers.
local function render_drum(left, right, length, note, rate)
    local amp = note.vel * note.volume
    if amp <= 0 then return end

    local pan = note.pan or 0
    if pan < -1 then pan = -1 elseif pan > 1 then pan = 1 end
    local angle = (pan + 1) * math.pi / 4
    local gl = math.cos(angle) * amp
    local gr = math.sin(angle) * amp

    local start = math.floor(note.t * rate + 0.5)
    local pitch = note.pitch
    local seed = 13849 + pitch * 17 + math.floor(note.t * 1000) * 7

    if pitch == 35 or pitch == 36 then
        -- Kick: fast sine pitch drop.
        local count = math.floor(0.28 * rate)
        local phase = 0
        for i = 0, count - 1 do
            local t = i / rate
            local f = 45 + 105 * math.exp(-t / 0.045)
            phase = phase + 2 * math.pi * f / rate
            local env = math.exp(-t / 0.11) * (1 - math.exp(-t / 0.002))
            local value = (math.sin(phase) + 0.25 * math.sin(phase * 2)) * env * 1.1
            local pos = start + i
            if pos >= 0 and pos < length then
                left[pos] = left[pos] + value * gl
                right[pos] = right[pos] + value * gr
            end
        end
    elseif pitch == 38 or pitch == 40 then
        -- Snare: short tone plus high-passed noise.
        local count = math.floor(0.22 * rate)
        local phase = 0
        local noise = seed
        local prev = 0
        for i = 0, count - 1 do
            local t = i / rate
            phase = phase + 2 * math.pi * 185 / rate
            noise = (noise * 25173 + 13849) % 65536
            local n = (noise / 32768) - 1
            local hp = n - prev
            prev = n
            local env = math.exp(-t / 0.075)
            local value = (math.sin(phase) * 0.45 + hp * 0.55) * env * 0.9
            local pos = start + i
            if pos >= 0 and pos < length then
                left[pos] = left[pos] + value * gl
                right[pos] = right[pos] + value * gr
            end
        end
    elseif pitch == 42 or pitch == 44 then
        -- Closed hi-hat: short bright noise.
        local count = math.floor(0.07 * rate)
        local noise = seed
        local hp1, hp2 = 0, 0
        for i = 0, count - 1 do
            local t = i / rate
            noise = (noise * 25173 + 13849) % 65536
            local n = (noise / 32768) - 1
            local h = n - hp1 + 0.85 * hp2
            hp1 = n
            hp2 = h
            local env = math.exp(-t / 0.022)
            local value = h * env * 0.5
            local pos = start + i
            if pos >= 0 and pos < length then
                left[pos] = left[pos] + value * gl
                right[pos] = right[pos] + value * gr
            end
        end
    elseif pitch == 41 or pitch == 43 or pitch == 45
        or pitch == 47 or pitch == 48 or pitch == 50 then
        -- Toms: falling sine hits with different base pitches.
        local toms = {
            [41] = 110, [43] = 130, [45] = 160,
            [47] = 190, [48] = 220, [50] = 260,
        }
        add_tom(left, right, length, start, gl, gr, rate, toms[pitch], 0.11, 0.95)
    else
        -- Open hat, crash, ride and other cymbals: long high-passed noise.
        local decay = (pitch == 46) and 0.16 or 0.30
        local count = math.floor(math.min(0.7, decay * 5) * rate)
        local noise = seed
        local prev = 0
        for i = 0, count - 1 do
            local t = i / rate
            noise = (noise * 25173 + 13849) % 65536
            local n = (noise / 32768) - 1
            local hp = n - prev
            prev = n
            local env = math.exp(-t / decay) * (1 - math.exp(-t / 0.002))
            local value = hp * env * 0.45
            local pos = start + i
            if pos >= 0 and pos < length then
                left[pos] = left[pos] + value * gl
                right[pos] = right[pos] + value * gr
            end
        end
    end
end

--- Computes how many seconds the rendered mix needs.
local function rendered_duration(song)
    local max_end = song.duration or 0
    for _, note in ipairs(song.notes) do
        local note_end
        if note.channel == 9 then
            note_end = note.t + 0.7
        else
            local preset = PRESETS[preset_for(note.program, note.channel)]
            if preset.ring then
                note_end = note.t + math.max(note.dur, preset.attack + preset.decay)
            else
                note_end = note.t + note.dur + preset.release
            end
        end
        if note_end > max_end then max_end = note_end end
    end
    return max_end
end

--- Renders a parsed MIDI song to stereo sample buffers.
---@param song table result of engine.audio.midi.load()
---@param options table|nil { sample_rate = number }
---@return table rendered { rate, length, left, right, duration, peak }
function render_wavetable(song, options)
    options = options or {}
    local rate = options.sample_rate or DEFAULT_SAMPLE_RATE

    local song_duration = rendered_duration(song)
    -- Small tail so the final release/fade finishes cleanly.
    local length = math.max(1, math.ceil((song_duration + 0.05) * rate))

    local left, right = {}, {}
    for i = 0, length - 1 do
        left[i] = 0
        right[i] = 0
    end

    for _, note in ipairs(song.notes) do
        if note.channel == 9 then
            render_drum(left, right, length, note, rate)
        else
            local preset_name = preset_for(note.program, note.channel)
            render_pitched(left, right, length, note, preset_name,
                PRESETS[preset_name], rate)
        end
    end

    -- Balance the loudness of every track: aim for a consistent RMS level,
    -- while keeping peaks below 0.9 so the mix never clips. Quiet sparse
    -- pieces (like the music-box tundra theme) are raised, dense ones lowered.
    local peak = 0
    local sum_sq = 0
    for i = 0, length - 1 do
        local l = left[i]
        local r = right[i]
        local al = l < 0 and -l or l
        local ar = r < 0 and -r or r
        if al > peak then peak = al end
        if ar > peak then peak = ar end
        sum_sq = sum_sq + l * l + r * r
    end
    local rms = math.sqrt(sum_sq / (length * 2))
    local target_rms = 0.13
    local gain = 1
    if rms > 1e-6 then
        gain = target_rms / rms
        if peak > 0 and gain * peak > 0.9 then
            gain = 0.9 / peak
        end
        -- Never amplify near-silent renders absurdly.
        if gain > 4 then gain = 4 end
    end

    -- Short edge fades avoid clicks when playback starts and loops.
    local fade = math.min(math.floor(rate * 0.005), math.floor(length / 4))
    for i = 0, length - 1 do
        local g = gain
        if i < fade then
            g = g * (i / fade)
        elseif i >= length - fade then
            g = g * ((length - 1 - i) / fade)
        end
        left[i] = left[i] * g
        right[i] = right[i] * g
    end

    return {
        rate = rate,
        length = length,
        left = left,
        right = right,
        duration = length / rate,
        peak = peak,
        rms = rms,
        gain = gain,
    }
end

--- Converts rendered buffers into a 16-bit stereo LÖVE SoundData.
---@param rendered table result of synth.render()
---@return love.SoundData
function synth.to_sound_data(rendered)
    local sound_data = love.sound.newSoundData(rendered.length, rendered.rate, 16, 2)
    local left, right = rendered.left, rendered.right
    for i = 0, rendered.length - 1 do
        sound_data:setSample(i, 1, left[i])
        sound_data:setSample(i, 2, right[i])
    end
    return sound_data
end

--- Returns (and caches) the SF3 soundfont used by the MIDI renderer.
local function get_soundfont(options)
    if options and options.soundfont == false then return nil end
    local custom = options and options.soundfont
    if type(custom) == "table" then return custom end

    local path = custom or synth.soundfont_path
    if not path or not soundfont.runtime_available() then return nil end

    local cached = soundfont_cache[path]
    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end

    local ok, result = pcall(soundfont.load, path)
    if not ok then
        print("synth: cannot load soundfont " .. tostring(path) .. ": " .. tostring(result))
        soundfont_cache[path] = false
        return nil
    end
    soundfont_cache[path] = result
    return result
end

--- Renders one note zone using a decoded soundfont sample.
---@return integer|nil next_output_index
local function render_sf_zone(left, right, start_out, note, zone, pcm, rate,
        velocity_amp, note_pan, ensure)
    local sample = zone.sample
    local frames = pcm.frames
    local data = pcm.data
    local scale = pcm.scale

    local start_frame = math.floor(zone.startOffset or 0)
    if start_frame < 0 then start_frame = 0 end
    if start_frame >= frames then return nil end

    local end_frame = frames + math.floor(zone.endOffset or 0)
    if end_frame > frames then end_frame = frames end
    if end_frame <= start_frame then return nil end

    local loop_start = math.floor(sample.loopStart + (zone.loopStartOffset or 0))
    local loop_end = math.floor(sample.loopEnd + (zone.loopEndOffset or 0))
    if loop_start < start_frame then loop_start = start_frame end
    if loop_end > end_frame then loop_end = end_frame end
    local loop_len = loop_end - loop_start
    local has_loop = (zone.sampleModes == 1 or zone.sampleModes == 3) and loop_len > 1

    local cents = (note.pitch - zone.rootKey) * zone.scaleTuning
        + zone.coarseTune * 100 + zone.fineTune + sample.pitchCorrection
    local step = (sample.rate / rate) * 2 ^ (cents / 1200)
    if step <= 0 then return nil end

    local delay_n = math.floor(zone.delay * rate + 0.5)
    if delay_n < 0 then delay_n = 0 end
    local attack_n = math.floor(zone.attack * rate + 0.5)
    if attack_n < 1 then attack_n = 1 end
    local hold_n = math.floor(zone.hold * rate + 0.5)
    if hold_n < 0 then hold_n = 0 end
    local decay_tc = zone.decayTC + zone.keynumToDecay * (60 - note.pitch)
    if decay_tc < -12000 then decay_tc = -12000
    elseif decay_tc > 8000 then decay_tc = 8000 end
    local decay_n = math.floor(2 ^ (decay_tc / 1200) * rate + 0.5)
    if decay_n < 1 then decay_n = 1 end
    local release_n = math.floor(zone.release * rate + 0.5)
    if release_n < 1 then release_n = 1 end
    local note_dur_n = math.floor((note.dur or 0) * rate + 0.5)
    if note_dur_n < 1 then note_dur_n = 1 end

    local sustain_amp = zone.sustainAmp
    local decay_mul = 1
    if sustain_amp < 1 then
        decay_mul = sustain_amp ^ (1 / decay_n)
    end
    -- Fade by 80 dB over the release time, then stop.
    local release_mul = math.exp(-9.210340371976184 / release_n)

    local total_frames = note_dur_n + release_n + 1
    if not has_loop then
        local sample_frames = math.ceil((end_frame - start_frame) / step) + 2
        if sample_frames < total_frames then total_frames = sample_frames end
    end
    if total_frames < 1 then return nil end
    ensure(start_out + total_frames + 1)

    local amp = velocity_amp * (note.volume or 1) * zone.attenuationGain
    if amp <= 0 then return nil end
    local pan = clamp((note_pan or 0) + (zone.pan or 0), -1, 1)
    local angle = (pan + 1) * math.pi / 4
    local gain_l = math.cos(angle) * amp
    local gain_r = math.sin(angle) * amp

    local pos = start_frame
    local out = start_out
    local frame = 0
    local env = 0
    local phase = 0 -- 0 delay, 1 attack, 2 hold, 3 decay
    local phase_frame = 0
    local releasing = false
    local rel_frame = 0
    local loop_always = has_loop and zone.sampleModes == 1
    local loop_until_release = has_loop and zone.sampleModes == 3

    while frame < total_frames do
        if frame >= note_dur_n and not releasing then
            releasing = true
            rel_frame = 0
        end

        if releasing then
            if rel_frame >= release_n then break end
            if rel_frame > 0 then env = env * release_mul end
            rel_frame = rel_frame + 1
        else
            if phase == 0 then
                if phase_frame >= delay_n then
                    phase = 1
                    phase_frame = 0
                else
                    phase_frame = phase_frame + 1
                    env = 0
                end
            end
            if phase == 1 then
                phase_frame = phase_frame + 1
                if phase_frame >= attack_n then
                    env = 1
                    phase = 2
                    phase_frame = 0
                else
                    env = phase_frame / attack_n
                end
            elseif phase == 2 then
                if phase_frame >= hold_n then
                    phase = 3
                    phase_frame = 0
                else
                    phase_frame = phase_frame + 1
                    env = 1
                end
            elseif phase == 3 then
                env = env * decay_mul
                if env < sustain_amp then env = sustain_amp end
            end
        end

        local loop_now = loop_always or (loop_until_release and not releasing)
        if loop_now then
            if pos >= loop_end then
                while pos >= loop_end do pos = pos - loop_len end
            end
        elseif pos >= end_frame then
            break
        end

        local index = math.floor(pos)
        local frac = pos - index
        local next_index = index + 1
        if loop_now then
            if next_index >= loop_end then next_index = loop_start end
        elseif next_index >= end_frame then
            next_index = end_frame - 1
        end

        local s0 = data[index]
        local s1 = data[next_index]
        local wave = (s0 + (s1 - s0) * frac) * scale
        local value = wave * env
        left[out] = left[out] + value * gain_l
        right[out] = right[out] + value * gain_r

        out = out + 1
        frame = frame + 1
        pos = pos + step
    end

    if out == start_out then return nil end
    return out
end

--- Renders a parsed MIDI song using the SF3 soundfont.
local function render_soundfont(song, options, sf, rate)
    local notes = song.notes or {}
    local initial_length = math.max(1,
        math.ceil(((song.duration or 0) + 0.05) * rate))
    local left, right = {}, {}
    local capacity = initial_length
    for i = 0, capacity - 1 do
        left[i] = 0
        right[i] = 0
    end
    local end_frame = initial_length
    local rendered_zones = 0

    local function ensure(size)
        if size > capacity then
            local new_capacity = size
            if new_capacity < capacity + 1024 then
                new_capacity = capacity + 1024
            end
            for i = capacity, new_capacity - 1 do
                left[i] = 0
                right[i] = 0
            end
            capacity = new_capacity
        end
    end

    for _, note in ipairs(notes) do
        local pitch = note.pitch
        if pitch >= 0 and pitch <= 127 and (note.dur or 0) > 0 then
            local velocity = clamp(note.vel or 0, 0, 1)
            local vel_midi = math.floor(velocity * 127 + 0.5)
            if vel_midi < 1 and velocity > 0 then vel_midi = 1 end
            if vel_midi > 127 then vel_midi = 127 end

            local bank = note.channel == 9 and 128 or 0
            local program = note.program or 0
            local zones = sf:getPresetZones(bank, program)
            if not zones and bank == 128 then
                -- Missing kits fall back to the standard drum kit.
                zones = sf:getPresetZones(128, 0)
            end

            if zones and vel_midi > 0 then
                local start_out = math.floor(note.t * rate + 0.5)
                if start_out < 0 then start_out = 0 end
                for _, zone in ipairs(zones) do
                    if pitch >= zone.keyLo and pitch <= zone.keyHi
                        and vel_midi >= zone.velLo and vel_midi <= zone.velHi then
                        local pcm = sf:decodeSample(zone.sampleIndex)
                        if pcm then
                            local out_end = render_sf_zone(left, right, start_out,
                                note, zone, pcm, rate, velocity, note.pan, ensure)
                            if out_end then
                                if out_end > end_frame then end_frame = out_end end
                                rendered_zones = rendered_zones + 1
                            end
                        end
                    end
                end
            end
        end
    end

    if rendered_zones == 0 then return nil end

    local length = math.max(1, end_frame)
    local peak = 0
    local sum_sq = 0
    for i = 0, length - 1 do
        local l = left[i]
        local r = right[i]
        local al = l < 0 and -l or l
        local ar = r < 0 and -r or r
        if al > peak then peak = al end
        if ar > peak then peak = ar end
        sum_sq = sum_sq + l * l + r * r
    end
    local rms = math.sqrt(sum_sq / (length * 2))
    local target_rms = 0.13
    local gain = 1
    if rms > 1e-6 then
        gain = target_rms / rms
        if peak > 0 and gain * peak > 0.9 then
            gain = 0.9 / peak
        end
        if gain > 4 then gain = 4 end
    end

    local fade = math.min(math.floor(rate * 0.005), math.floor(length / 4))
    for i = 0, length - 1 do
        local g = gain
        if i < fade then
            g = g * (i / fade)
        elseif i >= length - fade then
            g = g * ((length - 1 - i) / fade)
        end
        left[i] = left[i] * g
        right[i] = right[i] * g
    end

    return {
        rate = rate,
        length = length,
        left = left,
        right = right,
        duration = length / rate,
        peak = peak,
        rms = rms,
        gain = gain,
    }
end

--- Renders a parsed MIDI song to stereo sample buffers.
--- Uses the bundled SF3 soundfont when possible, with the wavetable
--- synthesizer as a fallback for headless/non-LÖVE environments.
---@param song table result of engine.audio.midi.load()
---@param options table|nil { sample_rate = number, soundfont = path|table|false }
---@return table rendered { rate, length, left, right, duration, peak }
function synth.render(song, options)
    options = options or {}
    local rate = options.sample_rate or DEFAULT_SAMPLE_RATE

    local sf = get_soundfont(options)
    if sf then
        local rendered = render_soundfont(song, options, sf, rate)
        if rendered then return rendered end
    end
    return render_wavetable(song, options)
end

--- Drops cached parsed soundfonts (for asset reloads/tests).
function synth.clear_soundfont_cache()
    soundfont_cache = {}
end

return synth
