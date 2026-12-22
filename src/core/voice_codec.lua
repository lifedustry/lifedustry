--[[
    voice_codec.lua — shared constants and helpers for proximity voice chat.

    Voice is sent as raw 16-bit signed little-endian mono PCM at 16 kHz.
    Chunks are base64 encoded to travel through the text key=value protocol.
    The same module is used by the game client and by the standalone server.
]]

local codec = {}

codec.SAMPLE_RATE = 16000
codec.BITS = 16
codec.CHANNELS = 1
codec.BYTES_PER_SAMPLE = 2

-- 40 ms frames keep latency low while avoiding one packet per video frame.
codec.FRAME_MS = 40
codec.FRAME_SAMPLES = codec.SAMPLE_RATE * codec.FRAME_MS / 1000
codec.FRAME_BYTES = codec.FRAME_SAMPLES * codec.BYTES_PER_SAMPLE

-- Maximum base64 payload accepted from a client (with optional "v1:" prefix).
codec.MAX_ENCODED_BYTES = 4096

-- Proximity attenuation (world pixels): full volume up close, silent past RANGE.
codec.RANGE = 800
codec.FULL_RANGE = 160

local BASE64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local ENCODE_MAP, DECODE_MAP = {}, {}
for index = 1, #BASE64_CHARS do
    local char = BASE64_CHARS:sub(index, index)
    ENCODE_MAP[index - 1] = char
    DECODE_MAP[char:byte()] = index - 1
end

--- Encodes arbitrary binary data as standard base64.
---@param data string
---@return string
function codec.base64_encode(data)
    local out = {}
    local count = 0
    local length = #data
    for index = 1, length, 3 do
        local a, b, c = data:byte(index, index + 2)
        b = b or 0
        c = c or 0
        local value = a * 65536 + b * 256 + c
        out[count + 1] = ENCODE_MAP[math.floor(value / 262144)]
        out[count + 2] = ENCODE_MAP[math.floor(value / 4096) % 64]
        if index + 1 <= length then
            out[count + 3] = ENCODE_MAP[math.floor(value / 64) % 64]
        else
            out[count + 3] = "="
        end
        if index + 2 <= length then
            out[count + 4] = ENCODE_MAP[value % 64]
        else
            out[count + 4] = "="
        end
        count = count + 4
    end
    return table.concat(out)
end

--- Decodes standard base64. Returns nil when the input is malformed.
---@param data string
---@return string|nil
function codec.base64_decode(data)
    if type(data) ~= "string" or #data % 4 ~= 0 then return nil end
    local out = {}
    local count = 0
    local length = #data
    for index = 1, length, 4 do
        local b1, b2, b3, b4 = data:byte(index, index + 3)
        local v1, v2 = DECODE_MAP[b1], DECODE_MAP[b2]
        if not v1 or not v2 then return nil end

        if b3 == 61 then
            if b4 ~= 61 or index + 3 ~= length then return nil end
            local value = v1 * 262144 + v2 * 4096
            out[count + 1] = string.char(math.floor(value / 65536) % 256)
            count = count + 1
        elseif b4 == 61 then
            if index + 3 ~= length then return nil end
            local v3 = DECODE_MAP[b3]
            if not v3 then return nil end
            local value = v1 * 262144 + v2 * 4096 + v3 * 64
            out[count + 1] = string.char(math.floor(value / 65536) % 256,
                math.floor(value / 256) % 256)
            count = count + 1
        else
            local v3, v4 = DECODE_MAP[b3], DECODE_MAP[b4]
            if not v3 or not v4 then return nil end
            local value = v1 * 262144 + v2 * 4096 + v3 * 64 + v4
            out[count + 1] = string.char(math.floor(value / 65536) % 256,
                math.floor(value / 256) % 256, value % 256)
            count = count + 1
        end
    end
    return table.concat(out)
end

--- True for a non-empty, well-formed base64 string (optionally length capped).
---@param data any
---@param max_bytes number|nil
---@return boolean
function codec.is_valid_base64(data, max_bytes)
    if type(data) ~= "string" then return false end
    if #data == 0 or #data % 4 ~= 0 then return false end
    if max_bytes and #data > max_bytes then return false end
    return data:match("^[A-Za-z0-9+/]+=?=?$") ~= nil
end

-- Audio payloads are prefixed with "v1:" so the protocol decoder never turns
-- a purely numeric base64 string into a number. Unprefixed payloads are also
-- accepted for compatibility.
function codec.strip_audio_prefix(payload)
    if type(payload) == "string" and payload:sub(1, 3) == "v1:" then
        return payload:sub(4)
    end
    return payload
end

--- Validates a client audio payload: optional "v1:" prefix + base64 body.
---@param payload any
---@return boolean
function codec.valid_audio_payload(payload)
    if type(payload) ~= "string" then return false end
    local body = codec.strip_audio_prefix(payload)
    if not codec.is_valid_base64(body, codec.MAX_ENCODED_BYTES) then
        return false
    end
    return true
end

--- Proximity volume for a world-space distance in pixels (0..1).
---@param distance number|nil
---@return number
function codec.gain(distance)
    if type(distance) ~= "number" or distance ~= distance or distance < 0 then
        return 0
    end
    if distance <= codec.FULL_RANGE then return 1 end
    if distance >= codec.RANGE then return 0 end
    return (codec.RANGE - distance) / (codec.RANGE - codec.FULL_RANGE)
end

return codec
