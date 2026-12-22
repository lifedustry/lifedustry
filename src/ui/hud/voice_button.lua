--[[
    voice_button.lua — microphone toggle drawn in the bottom-left corner.

    Visible during multiplayer sessions (not in purely local single-player).
    Clicking toggles proximity voice capture. The round button uses vector
    drawing so it does not rely on (or overwrite) ui/button.png.
]]

local screen = require("engine.screen")
local gui = require("engine.gui")
local voice = require("src.net.voice")

local voice_button = {}

local MARGIN = 18
local RADIUS = 28
local HIT_PADDING = 4

voice_button.pulse = 0
voice_button._previous = nil

local function get_client()
    local ok, client = pcall(require, "src.net.client")
    if ok then return client end
end

local function get_server()
    local ok, server = pcall(require, "src.net.server")
    if ok then return server end
end

local function text(key, fallback)
    if locales and locales.texts and locales.texts[key] then
        return locales.texts[key]
    end
    return fallback
end

--- True when the voice button should be shown: connected to a multiplayer
--- session. A local single-player server (127.0.0.1, not opened to LAN and
--- without remote players) hides it.
function voice_button.is_visible()
    local client = get_client()
    if not (client and client.connected) then return false end

    local server = get_server()
    if server and server.host and not server.is_lan then
        local has_remote = client.remote_players
            and next(client.remote_players) ~= nil
        if not has_remote then return false end
    end
    return true
end

local function current_layout()
    local radius = RADIUS
    local cx = MARGIN + radius
    local cy = screen.height - MARGIN - radius
    return {
        cx = cx,
        cy = cy,
        r = radius,
        x = cx - radius,
        y = cy - radius,
        w = radius * 2,
        h = radius * 2,
    }
end

--- Last computed button layout (useful for tests and hit-testing).
---@return table
function voice_button.get_layout()
    return current_layout()
end

--- True when a screen point is over the microphone button.
---@param x number
---@param y number
---@return boolean
function voice_button.contains(x, y)
    if not voice_button.is_visible() then return false end
    local layout = current_layout()
    local dx, dy = x - layout.cx, y - layout.cy
    local radius = layout.r + HIT_PADDING
    return dx * dx + dy * dy <= radius * radius
end

local function play_click()
    local ok, assets = pcall(require, "engine.assets")
    if ok and assets and assets.audios and assets.audios.sfx
        and assets.audios.sfx.click then
        assets.audios.sfx.click:stop()
        assets.audios.sfx.click:play()
    end
end

--- Handles a left click on the button. Returns true when consumed.
---@param x number
---@param y number
---@param button number
---@return boolean
function voice_button.mousepressed(x, y, button)
    if button ~= 1 then return false end
    if gui and gui.is_typing and gui.is_typing() then return false end
    if not voice_button.contains(x, y) then return false end
    voice.toggle()
    play_click()
    return true
end

local function click_handler(x, y, button, ...)
    if voice_button.mousepressed(x, y, button) then return end
    if voice_button._previous then
        return voice_button._previous(x, y, button, ...)
    end
end

--- Wraps the current love.mousepressed (hotbar installs a fresh one every
--- frame) so clicks on the mic never use/consume the held item.
local function install_mousepressed()
    if voice_button._handler_installed and love.mousepressed == click_handler then
        return
    end
    local current = love.mousepressed
    if current == click_handler then return end
    voice_button._previous = current
    voice_button._handler_installed = true
    love.mousepressed = click_handler
end

--- Updates hover/pulse animation and installs the click handler.
---@param dt number seconds since the previous frame
function voice_button.update(dt)
    voice_button.pulse = (voice_button.pulse or 0) + (tonumber(dt) or 0)
    install_mousepressed()
end

--- Resets transient button state (called when a game session starts).
function voice_button.reset()
    voice_button.pulse = 0
end

local function draw_arc(cx, cy, radius, a1, a2, segments)
    local points = {}
    for index = 0, segments do
        local angle = a1 + (a2 - a1) * (index / segments)
        points[#points + 1] = cx + math.cos(angle) * radius
        points[#points + 1] = cy + math.sin(angle) * radius
    end
    love.graphics.line(points)
end

--- Draws the microphone toggle. No-op outside multiplayer.
function voice_button.draw()
    if not voice_button.is_visible() then return end

    local layout = current_layout()
    local cx, cy, r = layout.cx, layout.cy, layout.r
    local mouse_x, mouse_y = screen.mouse.x or -1, screen.mouse.y or -1
    local dx, dy = mouse_x - cx, mouse_y - cy
    local hovered = dx * dx + dy * dy <= r * r

    local active = voice.is_active()
    local failed = voice.error ~= nil and not active

    if active then
        local pulse = 0.5 + 0.5 * math.sin((voice_button.pulse or 0) * 5)
        love.graphics.setColor(0.35, 1, 0.5, 0.25 + 0.25 * pulse)
        love.graphics.setLineWidth(3)
        love.graphics.circle("line", cx, cy, r + 4 + pulse * 2)
    end

    -- Circular background and border.
    if active then
        love.graphics.setColor(0.12, 0.42 + (hovered and 0.08 or 0), 0.22, 0.94)
    elseif failed then
        love.graphics.setColor(0.42, 0.12, 0.12, 0.94)
    else
        local shade = hovered and 0.22 or 0.14
        love.graphics.setColor(shade, shade, shade + 0.02, 0.92)
    end
    love.graphics.circle("fill", cx, cy, r)

    if active then
        love.graphics.setColor(0.55, 1, 0.65, 1)
    elseif failed then
        love.graphics.setColor(1, 0.5, 0.5, 1)
    else
        love.graphics.setColor(0.92, 0.92, 0.92, 1)
    end
    love.graphics.setLineWidth(2)
    love.graphics.circle("line", cx, cy, r)

    -- Microphone capsule, cradle arc and stand.
    love.graphics.setColor(1, 1, 1, active and 1 or 0.9)
    love.graphics.rectangle("fill", cx - 6, cy - 16, 12, 20, 6, 6)
    love.graphics.setLineWidth(2.5)
    draw_arc(cx, cy - 2, 11, 0, math.pi, 16)
    love.graphics.line(cx, cy + 9, cx, cy + 15)
    love.graphics.line(cx - 7, cy + 15, cx + 7, cy + 15)

    if not active then
        love.graphics.setColor(1, 0.3, 0.3, 1)
        love.graphics.setLineWidth(3)
        love.graphics.line(cx - 13, cy + 13, cx + 13, cy - 13)
    end

    -- Hover tooltip with the current state.
    if hovered then
        local label
        if failed then
            label = text("voice_unavailable", "Microphone unavailable")
        elseif active then
            label = text("voice_on", "Microphone: on")
        else
            label = text("voice_off", "Microphone: off")
        end
        local font = love.graphics.getFont()
        local label_w = font:getWidth(label)
        local label_h = font:getHeight()
        local lx = cx + r + 10
        local ly = cy - label_h / 2
        love.graphics.setColor(0.05, 0.05, 0.05, 0.82)
        love.graphics.rectangle("fill", lx - 8, ly - 6, label_w + 16, label_h + 12, 6, 6)
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.print(label, lx, ly)
    end

    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setLineWidth(1)
end

return voice_button
