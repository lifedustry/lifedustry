--[[
    voice_capture_thread.lua — worker reading raw PCM from the microphone.

    Runs inside a LÖVE thread so blocking reads on the capture process never
    stall the game loop. Messages pushed to `out_channel`:
      * "A" .. pcm_bytes — captured audio
      * "E" .. reason    — capture process could not be started
      * "X"              — capture process ended
]]

local out_channel, control_channel, command, chunk_size = ...

local function push(message)
    pcall(out_channel.push, out_channel, message)
end

if type(io) ~= "table" or not io.popen then
    push("Eio.popen unavailable")
    return
end

local pipe, popen_error = io.popen(command, "r")
if not pipe then
    push("E" .. tostring(popen_error or "capture failed"))
    return
end

local running = true
while running do
    if control_channel:pop() == "stop" then break end

    local data = pipe:read(chunk_size)
    if not data or #data == 0 then
        if control_channel:pop() == "stop" then break end
        push("X")
        break
    end

    push("A" .. data)
    if control_channel:pop() == "stop" then break end
end

pcall(function() pipe:close() end)
