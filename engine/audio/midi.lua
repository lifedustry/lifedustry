--[[
    midi.lua — Standard MIDI File parser.

    Reads a format 0 or 1 .mid file and expands it into a flat note list with
    absolute times in seconds, resolving tempo changes, running status, channel
    programs, volume/pan controllers and the sustain pedal. The result feeds
    engine/audio/synth.lua, which turns the notes into playable audio.

    song = midi.load(path) returns:
      * duration  — song length in seconds
      * notes     — array of { t, dur, pitch, vel, program, channel, volume, pan }
      * tempos    — array of tempo events (microseconds per quarter note)
      * tracks    — number of tracks in the file
]]

local midi = {}

--- Reads a file from LÖVE's filesystem (works inside .love archives) or io.
---@param path string
---@return string
local function read_file(path)
    if love and love.filesystem and love.filesystem.read then
        local data, err = love.filesystem.read(path)
        if data then return data end
        error("midi: cannot read " .. path .. ": " .. tostring(err))
    end
    local file, err = io.open(path, "rb")
    if not file then error("midi: cannot open " .. path .. ": " .. tostring(err)) end
    local data = file:read("*a")
    file:close()
    return data
end

--- Big-endian unsigned 16-bit read.
local function u16(data, i)
    return data:byte(i) * 256 + data:byte(i + 1)
end

--- Big-endian unsigned 32-bit read.
local function u32(data, i)
    return ((data:byte(i) * 256 + data:byte(i + 1)) * 256 + data:byte(i + 2)) * 256
        + data:byte(i + 3)
end

--- Variable-length quantity read.
---@return number value, number next_index
local function vlq(data, i)
    local value = 0
    for _ = 1, 5 do
        local b = data:byte(i)
        if not b then error("midi: truncated variable-length quantity") end
        i = i + 1
        value = value * 128 + (b % 128)
        if b < 128 then return value, i end
    end
    error("midi: invalid variable-length quantity")
end

--- Parses one MTrk chunk into raw events.
local function parse_track(data, pos, finish, events, track_index)
    local tick = 0
    local status = nil
    local seq = 0

    local function add(event)
        seq = seq + 1
        event.seq = seq
        event.track = track_index
        events[#events + 1] = event
    end

    while pos <= finish do
        local delta
        delta, pos = vlq(data, pos)
        tick = tick + delta

        local b = data:byte(pos)
        if not b then break end

        if b == 0xFF then
            -- Meta event (cancels running status).
            pos = pos + 1
            local kind = data:byte(pos)
            pos = pos + 1
            local len
            len, pos = vlq(data, pos)
            local payload = pos
            pos = pos + len

            if kind == 0x51 and len >= 3 then
                local us = data:byte(payload) * 65536
                    + data:byte(payload + 1) * 256
                    + data:byte(payload + 2)
                add({ tick = tick, order = 0, kind = "tempo", tempo = us })
            elseif kind == 0x2F then
                break
            elseif kind == 0x03 then
                add({ tick = tick, order = 0, kind = "name",
                    name = data:sub(payload, payload + len - 1) })
            end
            status = nil
        elseif b == 0xF0 or b == 0xF7 then
            -- SysEx event (cancels running status).
            pos = pos + 1
            local len
            len, pos = vlq(data, pos)
            pos = pos + len
            status = nil
        else
            if b >= 0x80 then
                status = b
                pos = pos + 1
            end
            if not status then error("midi: channel event without status") end

            local high = math.floor(status / 16)
            local channel = status % 16

            if high == 8 then -- Note off
                local pitch = data:byte(pos)
                local velocity = data:byte(pos + 1)
                pos = pos + 2
                add({ tick = tick, order = 2, kind = "note_off", channel = channel,
                    pitch = pitch, velocity = velocity })
            elseif high == 9 then -- Note on (velocity 0 = note off)
                local pitch = data:byte(pos)
                local velocity = data:byte(pos + 1)
                pos = pos + 2
                if velocity == 0 then
                    add({ tick = tick, order = 2, kind = "note_off", channel = channel,
                        pitch = pitch, velocity = 0 })
                else
                    add({ tick = tick, order = 3, kind = "note_on", channel = channel,
                        pitch = pitch, velocity = velocity })
                end
            elseif high == 10 then -- Polyphonic aftertouch
                pos = pos + 2
            elseif high == 11 then -- Control change
                local controller = data:byte(pos)
                local value = data:byte(pos + 1)
                pos = pos + 2
                add({ tick = tick, order = 1, kind = "control", channel = channel,
                    controller = controller, value = value })
            elseif high == 12 then -- Program change
                local program = data:byte(pos)
                pos = pos + 1
                add({ tick = tick, order = 1, kind = "program", channel = channel,
                    program = program })
            elseif high == 13 then -- Channel aftertouch
                pos = pos + 1
            elseif high == 14 then -- Pitch bend
                local lsb = data:byte(pos)
                local msb = data:byte(pos + 1)
                pos = pos + 2
                add({ tick = tick, order = 1, kind = "pitchbend", channel = channel,
                    value = ((msb * 128 + lsb) - 8192) / 8192 })
            else
                error("midi: unsupported status 0x" .. string.format("%02X", status))
            end
        end
    end

    return pos
end

--- Parses a MIDI file from memory.
---@param data string raw .mid bytes
---@return table song
function midi.parse(data)
    if data:sub(1, 4) ~= "MThd" then error("midi: missing MThd header") end
    local header_len = u32(data, 5)
    local format = u16(data, 9)
    local track_count = u16(data, 11)
    local division = u16(data, 13)

    local pos = 9 + header_len
    local events = {}

    for track = 1, track_count do
        if pos > #data then break end
        if data:sub(pos, pos + 3) ~= "MTrk" then
            error("midi: missing MTrk chunk at track " .. track)
        end
        local len = u32(data, pos + 4)
        local start = pos + 8
        local finish = start + len - 1
        parse_track(data, start, finish, events, track)
        pos = finish + 1
    end

    -- Chronological order. Tempo events go first at the same tick, then
    -- channel events keep their original file order (a sustain press written
    -- after a note-off must not retroactively hold that note). Tracks are
    -- merged by track index so format-1 parts stay deterministic.
    table.sort(events, function(a, b)
        if a.tick ~= b.tick then return a.tick < b.tick end
        local a_tempo = a.kind == "tempo" and 0 or 1
        local b_tempo = b.kind == "tempo" and 0 or 1
        if a_tempo ~= b_tempo then return a_tempo < b_tempo end
        if a.track ~= b.track then return a.track < b.track end
        return a.seq < b.seq
    end)

    -- SMPTE division (negative frames per second + ticks per frame) and
    -- musical division (ticks per quarter note).
    local smpte = division >= 0x8000
    local ticks_per_second = nil
    if smpte then
        local fps = 256 - math.floor(division / 256)
        local ticks_per_frame = division % 256
        ticks_per_second = fps * ticks_per_frame
    end
    local ticks_per_quarter = division

    local tempos = {}
    local notes = {}
    local channels = {}
    for ch = 0, 15 do
        channels[ch] = {
            program = 0,
            volume = 127,
            pan = 64,
            expression = 127,
            sustain = false,
            active = {}, -- [pitch] = stack of note entries
        }
    end

    local seconds = 0
    local last_tick = 0
    local tempo = 500000 -- 120 BPM default
    local end_time = 0

    local function advance(tick)
        if tick == last_tick then return end
        if smpte then
            seconds = seconds + (tick - last_tick) / ticks_per_second
        else
            seconds = seconds + (tick - last_tick) * (tempo / 1000000) / ticks_per_quarter
        end
        last_tick = tick
        if seconds > end_time then end_time = seconds end
    end

    local function finish_note(channel, stack, entry)
        local dur = seconds - entry.start
        if dur > 0 then
            notes[#notes + 1] = {
                t = entry.start,
                dur = dur,
                pitch = entry.pitch,
                vel = entry.velocity / 127,
                program = entry.program,
                channel = channel,
                volume = entry.volume,
                pan = entry.pan,
            }
        end
    end

    local function end_all(channel, state, only_released)
        for pitch, stack in pairs(state.active) do
            for i = #stack, 1, -1 do
                local entry = stack[i]
                if not only_released or entry.released then
                    finish_note(channel, stack, entry)
                    table.remove(stack, i)
                end
            end
            if #stack == 0 then state.active[pitch] = nil end
        end
    end

    for _, event in ipairs(events) do
        advance(event.tick)

        if event.kind == "tempo" then
            tempo = event.tempo
            tempos[#tempos + 1] = { t = seconds, tempo = tempo }
        elseif event.kind == "program" then
            local ch = event.channel
            channels[ch].program = event.program
        elseif event.kind == "control" then
            local ch = event.channel
            local state = channels[ch]
            local controller, value = event.controller, event.value
            if controller == 7 then
                state.volume = value
            elseif controller == 10 then
                state.pan = value
            elseif controller == 11 then
                state.expression = value
            elseif controller == 64 then
                local down = value >= 64
                if state.sustain and not down then
                    end_all(ch, state, true)
                end
                state.sustain = down
            elseif controller == 120 or controller == 123 then
                end_all(ch, state, false)
                if controller == 120 then state.sustain = false end
            elseif controller == 121 then
                state.volume = 127
                state.pan = 64
                state.expression = 127
                if state.sustain then
                    end_all(ch, state, true)
                    state.sustain = false
                end
            end
        elseif event.kind == "note_on" then
            local ch = event.channel
            local state = channels[ch]
            local pitch = event.pitch
            local stack = state.active[pitch]
            if not stack then
                stack = {}
                state.active[pitch] = stack
            end
            stack[#stack + 1] = {
                start = seconds,
                pitch = pitch,
                velocity = event.velocity,
                program = state.program,
                volume = (state.volume / 127) * (state.expression / 127),
                pan = (state.pan - 64) / 64,
                released = false,
            }
        elseif event.kind == "note_off" then
            local ch = event.channel
            local state = channels[ch]
            local stack = state.active[event.pitch]
            if stack and #stack > 0 then
                -- Pair with the oldest note of this pitch that has not had a
                -- note-off yet. This stays correct when a repeated note starts
                -- on the same tick its previous occurrence ends, or when the
                -- sustain pedal already marked older notes as released.
                local index = nil
                for i = 1, #stack do
                    if not stack[i].released then
                        index = i
                        break
                    end
                end
                if index then
                    local entry = stack[index]
                    if state.sustain then
                        entry.released = true
                    else
                        finish_note(ch, stack, entry)
                        table.remove(stack, index)
                        if #stack == 0 then state.active[event.pitch] = nil end
                    end
                end
            end
        end
    end

    -- Close notes still held at the end of the file.
    for ch = 0, 15 do
        end_all(ch, channels[ch], false)
    end

    return {
        duration = end_time,
        notes = notes,
        tempos = tempos,
        tracks = track_count,
        format = format,
        division = division,
    }
end

--- Loads and parses a .mid file.
---@param path string
---@return table song
function midi.load(path)
    return midi.parse(read_file(path))
end

return midi
