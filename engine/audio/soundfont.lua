--[[
    soundfont.lua — minimal SoundFont 3 (.sf3) reader for the MIDI engine.

    SF3 files are RIFF containers whose sample data is stored as Ogg Vorbis
    streams instead of raw PCM. This module parses the RIFF chunks and the
    SoundFont generator/preset/instrument tables, then decodes individual
    samples on demand through LÖVE's built-in Ogg decoder.

    The parsed preset zones are plain tables with the generators resolved for
    playback (key/velocity ranges, tuning, loop points, ADSR envelope, pan and
    attenuation). engine/audio/synth.lua renders notes with these zones.
]]

local soundfont = {}
local soundfont_mt = {}
soundfont_mt.__index = soundfont_mt

local function read_file(path)
    if love and love.filesystem and love.filesystem.read then
        local data, err = love.filesystem.read(path)
        if data then return data end
        error("soundfont: cannot read " .. path .. ": " .. tostring(err))
    end
    local file, err = io.open(path, "rb")
    if not file then error("soundfont: cannot open " .. path .. ": " .. tostring(err)) end
    local data = file:read("*a")
    file:close()
    return data
end

local function u16(data, pos)
    local a, b = data:byte(pos, pos + 1)
    return a + b * 256
end

local function u32(data, pos)
    local a, b, c, d = data:byte(pos, pos + 3)
    return a + b * 256 + c * 65536 + d * 16777216
end

local function signed16(value)
    if value >= 32768 then return value - 65536 end
    return value
end

local function signed8(value)
    if value >= 128 then return value - 256 end
    return value
end

local function cstring(raw)
    local zero = raw:find("\0", 1, true)
    if zero then return raw:sub(1, zero - 1) end
    return raw
end

--- Extracts the `smpl` payload and the `pdta` table chunks from RIFF.
local function extract_chunks(data)
    local smpl, pdta

    local function walk(pos, last, section)
        while pos + 7 <= last do
            local id = data:sub(pos, pos + 3)
            local size = u32(data, pos + 4)
            local payload = pos + 8
            local finish = payload + size - 1
            if finish > last then finish = last end

            if id == "LIST" then
                local form = data:sub(payload, payload + 3)
                if form == "sdta" or form == "pdta" then
                    walk(payload + 4, finish, form)
                end
            elseif section == "sdta" and id == "smpl" then
                smpl = data:sub(payload, finish)
            elseif section == "pdta" then
                pdta = pdta or {}
                pdta[id] = data:sub(payload, finish)
            end

            pos = payload + size + (size % 2)
        end
    end

    walk(13, #data, nil)
    return smpl, pdta
end

local function parse_presets(raw)
    local list = {}
    local terminal = 0
    for pos = 1, #raw - 37, 38 do
        local name = cstring(raw:sub(pos, pos + 19))
        local base = pos + 20
        local preset = u16(raw, base)
        local bank = u16(raw, base + 2)
        local bag = u16(raw, base + 4)
        if name == "EOP" then
            terminal = bag
            break
        end
        list[#list + 1] = {
            name = name,
            preset = preset,
            bank = bank,
            bag = bag,
        }
    end
    for i = 1, #list do
        local next_preset = list[i + 1]
        list[i].nextBag = next_preset and next_preset.bag or terminal
    end
    return list
end

local function parse_instruments(raw)
    local list = {}
    local terminal = 0
    for pos = 1, #raw - 21, 22 do
        local name = cstring(raw:sub(pos, pos + 19))
        local bag = u16(raw, pos + 20)
        if name == "EOI" then
            terminal = bag
            break
        end
        list[#list + 1] = {
            name = name,
            bag = bag,
        }
    end
    for i = 1, #list do
        local next_inst = list[i + 1]
        list[i].nextBag = next_inst and next_inst.bag or terminal
    end
    return list
end

local function parse_samples(raw)
    local list = {}
    for pos = 1, #raw - 45, 46 do
        local name = cstring(raw:sub(pos, pos + 19))
        if name == "EOS" then break end
        local base = pos + 20
        list[#list + 1] = {
            name = name,
            start = u32(raw, base),
            finish = u32(raw, base + 4),
            loopStart = u32(raw, base + 8),
            loopEnd = u32(raw, base + 12),
            rate = u32(raw, base + 16),
            originalPitch = raw:byte(base + 20),
            pitchCorrection = signed8(raw:byte(base + 21)),
            link = u16(raw, base + 22),
            type = u16(raw, base + 24),
        }
    end
    return list
end

local function parse_bags(raw)
    local list = {}
    for pos = 1, #raw - 3, 4 do
        list[#list + 1] = {
            gen = u16(raw, pos),
            mod = u16(raw, pos + 2),
        }
    end
    return list
end

local function parse_gens(raw)
    local list = {}
    for pos = 1, #raw - 3, 4 do
        list[#list + 1] = {
            oper = u16(raw, pos),
            amount = u16(raw, pos + 2),
        }
    end
    return list
end

--- Collects the generators of one zone bag into a lookup table.
local function zone_generators(gens, bags, bag_index)
    local first = bags[bag_index + 1]
    local next_bag = bags[bag_index + 2]
    if not first or not next_bag then return nil end

    local map = {}
    for index = first.gen, next_bag.gen - 1 do
        local record = gens[index + 1]
        if record then
            local oper, raw = record.oper, record.amount
            if oper == 43 or oper == 44 then
                -- keyRange / velRange: low byte = minimum, high = maximum.
                map[oper] = { raw % 256, math.floor(raw / 256) }
            else
                map[oper] = signed16(raw)
            end
        end
    end
    return map
end

local function timecents_to_seconds(timecents)
    if timecents < -12000 then timecents = -12000 end
    if timecents > 8000 then timecents = 8000 end
    return 2 ^ (timecents / 1200)
end

local function clamp(value, low, high)
    if value < low then return low end
    if value > high then return high end
    return value
end

--- Merges an instrument zone with its enclosing preset zone.
local function merge_zone(instrument_gens, preset_gens, instrument_zone, sample)
    local function value(oper, default, add_preset)
        local amount = instrument_gens[oper]
        if amount == nil then amount = default end
        if add_preset and preset_gens[oper] ~= nil then
            amount = amount + preset_gens[oper]
        end
        return amount
    end

    local sample_modes = instrument_gens[54] or 0
    local scale_tuning = instrument_gens[56] or 100
    local root_key = instrument_gens[58] or sample.originalPitch

    local attack_tc = clamp(value(34, -12000, true), -12000, 8000)
    local hold_tc = clamp(value(35, -12000, true), -12000, 8000)
    local delay_tc = clamp(value(33, -12000, true), -12000, 8000)
    local decay_tc = clamp(value(36, -12000, true), -12000, 8000)
    local release_tc = clamp(value(38, -12000, true), -12000, 8000)
    local sustain_cb = clamp(value(37, 0, true), 0, 1440)
    local attenuation = clamp(value(48, 0, true), 0, 1440)
    local pan = clamp(value(17, 0, true), -500, 500)

    local start_offset = value(0, 0, true) + value(4, 0, true) * 32768
    local end_offset = value(1, 0, true) + value(12, 0, true) * 32768
    local loop_start_offset = value(2, 0, true) + value(45, 0, true) * 32768
    local loop_end_offset = value(3, 0, true) + value(50, 0, true) * 32768

    return {
        sampleIndex = instrument_zone.sampleIndex,
        sample = sample,
        keyLo = instrument_zone.keyLo,
        keyHi = instrument_zone.keyHi,
        velLo = instrument_zone.velLo,
        velHi = instrument_zone.velHi,

        rootKey = root_key,
        scaleTuning = scale_tuning,
        coarseTune = value(51, 0, true),
        fineTune = value(52, 0, true),

        sampleModes = sample_modes,
        attack = timecents_to_seconds(attack_tc),
        hold = timecents_to_seconds(hold_tc),
        delay = timecents_to_seconds(delay_tc),
        decayTC = decay_tc,
        release = timecents_to_seconds(release_tc),
        sustainAmp = 10 ^ (-sustain_cb / 200),
        keynumToDecay = value(40, 0, true),
        keynumToHold = value(39, 0, true),

        attenuationGain = 10 ^ (-attenuation / 200),
        pan = pan / 500,

        startOffset = start_offset,
        endOffset = end_offset,
        loopStartOffset = loop_start_offset,
        loopEndOffset = loop_end_offset,
    }
end

--- Returns true when LÖVE's Ogg Vorbis decoder is available.
function soundfont.runtime_available()
    return not not (love and love.sound and love.sound.newDecoder
        and love.filesystem and love.filesystem.read
        and love.filesystem.newFileData)
end

--- Loads and parses a SoundFont file (does not decode all samples yet).
---@param path string path to a .sf3 file
---@return table soundfont object
function soundfont.load(path)
    local data = read_file(path)
    if data:sub(1, 4) ~= "RIFF" or data:sub(9, 12) ~= "sfbk" then
        error("soundfont: " .. tostring(path) .. " is not a SoundFont RIFF file")
    end

    local smpl, pdta = extract_chunks(data)
    if not smpl or not pdta then
        error("soundfont: " .. tostring(path) .. " is missing sdta/pdta chunks")
    end
    for _, id in ipairs({ "phdr", "pbag", "pgen", "inst", "ibag", "igen", "shdr" }) do
        if not pdta[id] then
            error("soundfont: missing " .. id .. " chunk in " .. tostring(path))
        end
    end

    local self = setmetatable({
        path = path,
        smpl = smpl,
        samples = parse_samples(pdta.shdr),
        presets = parse_presets(pdta.phdr),
        instruments = parse_instruments(pdta.inst),
        pbag = parse_bags(pdta.pbag),
        pgen = parse_gens(pdta.pgen),
        ibag = parse_bags(pdta.ibag),
        igen = parse_gens(pdta.igen),
        presetMap = {},
        presetZones = {},
        instrumentZones = {},
        decoded = {},
    }, soundfont_mt)

    for index, preset in ipairs(self.presets) do
        local key = preset.bank * 256 + preset.preset
        if not self.presetMap[key] then
            self.presetMap[key] = index
        end
    end

    return self
end

--- Builds (and caches) the merged zones of one instrument.
function soundfont_mt.getInstrumentZones(self, instrument_index)
    local cached = self.instrumentZones[instrument_index]
    if cached then return cached end

    local instrument = self.instruments[instrument_index]
    if not instrument then
        self.instrumentZones[instrument_index] = {}
        return self.instrumentZones[instrument_index]
    end

    local zones = {}
    for bag_index = instrument.bag, instrument.nextBag - 1 do
        local gens = zone_generators(self.igen, self.ibag, bag_index)
        if gens then
            local sample_id = gens[53]
            local sample = sample_id and self.samples[sample_id + 1]
            if sample then
                local key_range = gens[43] or { 0, 127 }
                local vel_range = gens[44] or { 0, 127 }
                zones[#zones + 1] = {
                    keyLo = key_range[1],
                    keyHi = key_range[2],
                    velLo = vel_range[1],
                    velHi = vel_range[2],
                    sampleIndex = sample_id,
                    sample = sample,
                    gens = gens,
                }
            end
        end
    end
    self.instrumentZones[instrument_index] = zones
    return zones
end

--- Returns all playable merged zones of a preset (cached).
---@param bank integer 0 for melodic presets, 128 for percussion
---@param program integer 0..127
---@return table|nil zones
function soundfont_mt.getPresetZones(self, bank, program)
    local key = bank * 256 + program
    local cached = self.presetZones[key]
    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end

    local preset_index = self.presetMap[key]
    if not preset_index then
        self.presetZones[key] = false
        return nil
    end

    local preset = self.presets[preset_index]
    local zones = {}
    for bag_index = preset.bag, preset.nextBag - 1 do
        local pgens = zone_generators(self.pgen, self.pbag, bag_index)
        if pgens then
            local preset_key = pgens[43] or { 0, 127 }
            local preset_vel = pgens[44] or { 0, 127 }
            local instrument_id = pgens[41]
            if instrument_id then
                local instrument_zones = self:getInstrumentZones(instrument_id + 1)
                for _, izone in ipairs(instrument_zones) do
                    local key_lo = math.max(preset_key[1], izone.keyLo)
                    local key_hi = math.min(preset_key[2], izone.keyHi)
                    local vel_lo = math.max(preset_vel[1], izone.velLo)
                    local vel_hi = math.min(preset_vel[2], izone.velHi)
                    if key_lo <= key_hi and vel_lo <= vel_hi then
                        local zone = merge_zone(izone.gens, pgens, izone, izone.sample)
                        zone.keyLo, zone.keyHi = key_lo, key_hi
                        zone.velLo, zone.velHi = vel_lo, vel_hi
                        zones[#zones + 1] = zone
                    end
                end
            end
        end
    end

    self.presetZones[key] = zones
    return zones
end

--- Decodes one sample from the SF3's Ogg stream (cached).
---@param sample_index integer 0-based sample index
---@return table|nil decoded { frames, data, scale }
function soundfont_mt.decodeSample(self, sample_index)
    local cached = self.decoded[sample_index]
    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end

    if not soundfont.runtime_available() then
        self.decoded[sample_index] = false
        return nil
    end

    local sample = self.samples[sample_index + 1]
    if not sample or sample.finish <= sample.start then
        self.decoded[sample_index] = false
        return nil
    end

    local ok, result = pcall(function()
        -- The sample header's end offset is inclusive; the byte after it is
        -- optional RIFF padding before the next Ogg stream.
        local ogg = self.smpl:sub(sample.start + 1, sample.finish + 1)
        local file_data = love.filesystem.newFileData(
            ogg, "sf3-sample-" .. tostring(sample_index) .. ".ogg")
        local decoder = love.sound.newDecoder(file_data)
        local sound_data = decoder:decode()
        local frames = sound_data:getSampleCount()
        local channels = sound_data:getChannelCount()
        local bit_depth = sound_data:getBitDepth()
        if frames <= 0 then return nil end

        local data, scale
        if channels == 1 and bit_depth == 16 then
            local raw = sound_data:getString()
            local ok_ffi, ffi = pcall(require, "ffi")
            if ok_ffi and ffi then
                local pcm = ffi.new("int16_t[?]", frames)
                ffi.copy(pcm, raw, frames * 2)
                data, scale = pcm, 1 / 32768
            else
                local pcm = {}
                local byte = string.byte
                for i = 0, frames - 1 do
                    local lo = byte(raw, i * 2 + 1)
                    local hi = byte(raw, i * 2 + 2)
                    local value = lo + hi * 256
                    if value >= 32768 then value = value - 65536 end
                    pcm[i] = value
                end
                data, scale = pcm, 1 / 32768
            end
        else
            -- SoundFont samples are normally mono 16-bit. Keep a safe path
            -- for stereo/other depths by downmixing through LÖVE's API.
            local pcm = {}
            for i = 0, frames - 1 do
                local sum = 0
                for channel = 1, channels do
                    sum = sum + sound_data:getSample(i, channel)
                end
                pcm[i] = sum / channels
            end
            data, scale = pcm, 1
        end

        return { frames = frames, data = data, scale = scale }
    end)

    if not ok or not result then
        self.decodeErrors = (self.decodeErrors or 0) + 1
        if self.decodeErrors <= 3 then
            print("soundfont: cannot decode sample " .. tostring(sample_index)
                .. " in " .. tostring(self.path) .. ": " .. tostring(result))
        end
        self.decoded[sample_index] = false
        return nil
    end

    self.decoded[sample_index] = result
    return result
end

return soundfont
