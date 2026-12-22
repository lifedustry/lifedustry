--[[
    voice.lua — client-side proximity voice chat.

    * Captures the microphone through an external command running in a LÖVE
      thread (parec / arecord / ffmpeg on Linux, ffmpeg on macOS/Windows).
      LIFEDUSTRY_VOICE_CAPTURE can override the capture command.
    * Sends 40 ms PCM frames to the server as base64 `voice` packets while the
      microphone is enabled.
    * Receives other players' frames, buffers ~80 ms to absorb jitter and plays
      them with volume attenuated by the distance to the speaker.

    The server performs the proximity filtering; the client also checks the
    distance so a speaker who walks away fades out smoothly.
]]

local codec = require("src.core.voice_codec")
local protocol = require("engine.protocol")

local voice = {}

voice.active = false
voice.error = nil
voice.last_error = nil
voice.capture = nil
voice.retiring = {}
voice.capture_commands = nil
voice.time = 0
voice.sources = {}
voice.senders = {}

local VOICE_GAIN = 0.9
local MAX_PCM_BUFFER = math.floor(codec.SAMPLE_RATE * codec.BYTES_PER_SAMPLE * 0.6)
local MIN_START_BYTES = codec.FRAME_BYTES * 2 -- ~80 ms jitter buffer
local MIN_CONTINUE_BYTES = codec.FRAME_BYTES
local MAX_BUFFER_AGE = 0.15
local SOURCE_OVERLAP = 0.02

local function get_client()
    local ok, client = pcall(require, "src.net.client")
    if ok then return client end
end

local function get_player()
    local ok, player = pcall(require, "src.core.player")
    if ok then return player end
end

local function set_error(message)
    voice.error = tostring(message or "Microphone unavailable")
    voice.active = false
    local ok, command = pcall(require, "src.core.command")
    if ok and command and command.notify then
        local text = voice.error
        if locales and locales.texts and locales.texts.voice_unavailable then
            text = locales.texts.voice_unavailable
        end
        if voice.last_error ~= text then command.notify(text) end
        voice.last_error = text
    end
end

--- Returns the capture commands to try, in order, for the current system.
---@return string[]
function voice.default_capture_commands()
    local override = os.getenv and os.getenv("LIFEDUSTRY_VOICE_CAPTURE")
    if override and override ~= "" then return { override } end

    local os_name = "Linux"
    if love and love.system and love.system.getOS then
        local ok, value = pcall(love.system.getOS)
        if ok and value then os_name = value end
    elseif jit and jit.os then
        os_name = jit.os
    end

    local rate = codec.SAMPLE_RATE
    if os_name == "Windows" then
        return {
            string.format('ffmpeg -hide_banner -loglevel quiet -f dshow -i audio="Microphone" -ar %d -ac 1 -f s16le pipe:1 2>NUL', rate),
        }
    elseif os_name == "OS X" or os_name == "OSX" then
        return {
            string.format("ffmpeg -hide_banner -loglevel quiet -f avfoundation -i :0 -ar %d -ac 1 -f s16le pipe:1 2>/dev/null", rate),
            string.format("sox -q -d -t raw -r %d -c 1 -e signed -b 16 - 2>/dev/null", rate),
        }
    end

    return {
        string.format("parec --raw --format=s16le --rate=%d --channels=1 --latency-msec=30 --client-name=Lifedustry 2>/dev/null", rate),
        string.format("arecord -q -t raw -f S16_LE -r %d -c 1 2>/dev/null", rate),
        string.format("ffmpeg -hide_banner -loglevel quiet -f alsa -i default -ar %d -ac 1 -f s16le pipe:1 2>/dev/null", rate),
    }
end

local function stop_capture()
    local cap = voice.capture
    voice.capture = nil
    if not cap then return end
    cap.stopping = true
    if cap.control and cap.control.push then
        pcall(cap.control.push, cap.control, "stop")
    end
    if cap.thread then
        voice.retiring[#voice.retiring + 1] = cap.thread
    end
end

local function start_capture(command_index)
    stop_capture()

    if not (love and love.thread and love.thread.newChannel
        and love.thread.newThread) then
        voice.error = "voice capture unavailable"
        return false
    end

    local commands = voice.capture_commands or voice.default_capture_commands()
    if type(commands) ~= "table" or #commands == 0 then
        voice.error = "no capture backend"
        return false
    end
    command_index = command_index or 1
    local command = commands[command_index]
    if not command then return false end

    local out_ok, out = pcall(love.thread.newChannel)
    local control_ok, control = pcall(love.thread.newChannel)
    if not (out_ok and control_ok and out and control) then
        voice.error = "voice channel unavailable"
        return false
    end

    local thread_ok, thread = pcall(love.thread.newThread,
        "src/net/voice_capture_thread.lua")
    if not (thread_ok and thread) then
        voice.error = "voice thread unavailable"
        return false
    end

    local started, err = pcall(thread.start, thread, out, control, command,
        codec.FRAME_BYTES)
    if not started then
        voice.error = tostring(err or "voice thread failed")
        return false
    end

    voice.capture = {
        thread = thread,
        out = out,
        control = control,
        commands = commands,
        index = command_index,
        buffer = "",
        got_audio = false,
        stopping = false,
    }
    return true
end

local function handle_capture_failure(cap, reason)
    if voice.capture ~= cap then return end
    voice.capture = nil
    if cap.control and cap.control.push then
        pcall(cap.control.push, cap.control, "stop")
    end

    if cap.index < #cap.commands and start_capture(cap.index + 1) then
        return
    end
    set_error(reason)
end

local function send_pcm_frame(frame)
    local client = get_client()
    if not (client and client.connected) then return false end

    local payload = "v1:" .. codec.base64_encode(frame)
    if client.send_voice then return client.send_voice(payload) end
    if client.server then
        client.server:send(protocol.code({ action = "voice", audio = payload }))
        return true
    end
    return false
end

--- Enables the microphone and starts sending voice frames.
---@return boolean
function voice.start()
    local client = get_client()
    if not (client and client.connected) then
        voice.error = "not connected"
        return false
    end
    if voice.active then return true end

    voice.error = nil
    voice.last_error = nil
    if not start_capture(1) then
        set_error(voice.error or "Microphone unavailable")
        return false
    end
    voice.active = true
    return true
end

--- Stops capture and transmission.
function voice.stop()
    voice.active = false
    stop_capture()
end

--- Toggles the microphone. Returns the new active state.
---@return boolean
function voice.toggle()
    if voice.active then
        voice.stop()
        return false
    end
    return voice.start()
end

--- True when the local player's microphone is active.
function voice.is_active()
    return voice.active
end

--- Returns proximity gain (0..1) for a sender player id.
---@param id number
---@return number
function voice.gain_for_sender(id)
    local client = get_client()
    local player = get_player()
    if not (client and player) then return 0 end
    local remote = client.remote_players and client.remote_players[id]
    if not (remote and remote.x and remote.y and player.x and player.y) then
        return 0
    end
    local dx, dy = remote.x - player.x, remote.y - player.y
    return codec.gain(math.sqrt(dx * dx + dy * dy))
end

local function source_still_playing(entry)
    if not entry or not entry.source then return false end
    if not entry.source.isPlaying then return false end
    local ok, playing = pcall(entry.source.isPlaying, entry.source)
    return ok and playing
end

local function source_remaining(entry)
    if not entry or not entry.source then return nil end
    if not (entry.source.getDuration and entry.source.getPosition) then
        return nil
    end
    local ok_d, duration = pcall(entry.source.getDuration, entry.source)
    local ok_p, position = pcall(entry.source.getPosition, entry.source)
    if ok_d and ok_p and duration and position then
        return duration - position
    end
    return nil
end

local function stop_sender_sources(id)
    for index = #voice.sources, 1, -1 do
        local entry = voice.sources[index]
        if entry.sender_id == id then
            if entry.source and entry.source.stop then
                pcall(entry.source.stop, entry.source)
            end
            table.remove(voice.sources, index)
        end
    end
    local sender = voice.senders[id]
    if sender then sender.current = nil end
end

local function reset_playback()
    for index = #voice.sources, 1, -1 do
        local entry = voice.sources[index]
        if entry.source and entry.source.stop then
            pcall(entry.source.stop, entry.source)
        end
    end
    voice.sources = {}
    for _, sender in pairs(voice.senders) do
        sender.current = nil
        sender.pcm = ""
    end
    voice.senders = {}
end

--- Forgets buffered/playing voice for a player who left.
---@param id number
function voice.remove_player(id)
    id = tonumber(id)
    if not id then return end
    voice.senders[id] = nil
    stop_sender_sources(id)
end

--- Stops everything and clears all transient voice state.
function voice.reset()
    voice.stop()
    reset_playback()
    voice.error = nil
    voice.last_error = nil
    voice.time = 0
end

local function create_source(pcm, gain)
    if not (love and love.sound and love.audio) then return nil end
    local sample_count = math.floor(#pcm / 2)
    if sample_count <= 0 then return nil end

    local ok_sd, sound_data = pcall(love.sound.newSoundData, sample_count,
        codec.SAMPLE_RATE, codec.BITS, codec.CHANNELS)
    if not ok_sd or not sound_data then return nil end

    local ok_set = pcall(function()
        for index = 0, sample_count - 1 do
            local lo, hi = pcm:byte(index * 2 + 1, index * 2 + 2)
            local value = lo + hi * 256
            if value >= 32768 then value = value - 65536 end
            sound_data:setSample(index, value / 32768)
        end
    end)
    if not ok_set then return nil end

    local ok_src, source = pcall(love.audio.newSource, sound_data, "static")
    if not ok_src or not source then return nil end
    pcall(source.setVolume, source, gain * VOICE_GAIN)
    return source
end

--- Handles a `voice` packet relayed by the server.
---@param data table { id = sender player id, audio = encoded payload }
---@return boolean accepted
function voice.receive(data)
    if type(data) ~= "table" then return false end
    local id = tonumber(data.id or data.from_id or data.sender_id)
    if not id then return false end

    local client = get_client()
    if not client then return false end
    if client.player_id and id == client.player_id then return false end

    local payload = data.audio
    if not codec.valid_audio_payload(payload) then return false end
    local pcm = codec.base64_decode(codec.strip_audio_prefix(payload))
    if not pcm or #pcm < 2 then return false end

    local even = #pcm - (#pcm % 2)
    if even < 2 then return false end
    if even ~= #pcm then pcm = pcm:sub(1, even) end

    -- Drop frames from speakers outside the proximity radius.
    if voice.gain_for_sender(id) <= 0 then return false end

    local sender = voice.senders[id]
    if not sender then
        sender = { pcm = "", last_time = voice.time, current = nil }
        voice.senders[id] = sender
    end
    sender.pcm = sender.pcm .. pcm
    sender.last_time = voice.time

    if #sender.pcm > MAX_PCM_BUFFER then
        local cut = #sender.pcm - MAX_PCM_BUFFER
        if cut % 2 == 1 then cut = cut + 1 end
        sender.pcm = sender.pcm:sub(cut + 1)
    end
    return true
end

local function flush_sender(id, sender, now)
    local gain = voice.gain_for_sender(id)
    if gain <= 0 then
        sender.pcm = ""
        return
    end

    local current = sender.current
    if current and not source_still_playing(current) then
        sender.current = nil
        current = nil
    end

    local buffered = #sender.pcm
    if buffered < 2 then return end

    local should_start = false
    if not current then
        if buffered >= MIN_START_BYTES then
            should_start = true
        elseif now - (sender.last_time or now) >= MAX_BUFFER_AGE then
            should_start = true
        end
    else
        local remaining = source_remaining(current)
        if remaining and remaining <= SOURCE_OVERLAP
            and buffered >= MIN_CONTINUE_BYTES then
            should_start = true
        end
    end

    if should_start then
        local source = create_source(sender.pcm, gain)
        sender.pcm = ""
        if source then
            local entry = { source = source, sender_id = id }
            voice.sources[#voice.sources + 1] = entry
            sender.current = entry
            pcall(source.play, source)
        end
    end
end

local function update_sources()
    for index = #voice.sources, 1, -1 do
        local entry = voice.sources[index]
        if source_still_playing(entry) then
            local gain = voice.gain_for_sender(entry.sender_id)
            pcall(entry.source.setVolume, entry.source, gain * VOICE_GAIN)
        else
            if entry.source and entry.source.stop then
                pcall(entry.source.stop, entry.source)
            end
            local sender = voice.senders[entry.sender_id]
            if sender and sender.current == entry then
                sender.current = nil
            end
            table.remove(voice.sources, index)
        end
    end
end

--- Per-frame pump: capture frames, send them, and play received audio.
---@param dt number seconds since the previous frame
function voice.update(dt)
    dt = tonumber(dt) or 0
    if dt < 0 then dt = 0 end
    voice.time = voice.time + dt

    for index = #voice.retiring, 1, -1 do
        local thread = voice.retiring[index]
        local ok, running = pcall(thread.isRunning, thread)
        if not ok or not running then table.remove(voice.retiring, index) end
    end

    local client = get_client()
    local connected = client and client.connected
    if not connected and (voice.active or voice.capture) then
        voice.stop()
    end

    local cap = voice.capture
    if cap and not cap.stopping and cap.out then
        local failed, reason = false, nil
        for _ = 1, 128 do
            local message = cap.out:pop()
            if not message then break end
            if type(message) == "string" and #message > 0 then
                local tag = message:sub(1, 1)
                if tag == "A" then
                    cap.got_audio = true
                    cap.buffer = cap.buffer .. message:sub(2)
                    while #cap.buffer >= codec.FRAME_BYTES do
                        local frame = cap.buffer:sub(1, codec.FRAME_BYTES)
                        cap.buffer = cap.buffer:sub(codec.FRAME_BYTES + 1)
                        if voice.active and connected then
                            if not send_pcm_frame(frame) then
                                failed = true
                                reason = "disconnected"
                                break
                            end
                        end
                    end
                    if #cap.buffer > codec.FRAME_BYTES * 8 then
                        cap.buffer = cap.buffer:sub(-codec.FRAME_BYTES)
                    end
                    if failed then break end
                elseif tag == "E" then
                    failed = true
                    reason = message:sub(2)
                    break
                elseif tag == "X" then
                    failed = true
                    reason = "capture stopped"
                    break
                end
            end
        end
        if failed then
            if reason == "disconnected" then
                voice.stop()
            elseif voice.capture == cap then
                handle_capture_failure(cap, reason)
            end
        end
    end

    if not connected then
        if #voice.sources > 0 or next(voice.senders) ~= nil then
            reset_playback()
        end
        return
    end

    update_sources()
    for id, sender in pairs(voice.senders) do
        if not (client.remote_players and client.remote_players[id]) then
            voice.senders[id] = nil
            stop_sender_sources(id)
        else
            flush_sender(id, sender, voice.time)
        end
    end
end

return voice
