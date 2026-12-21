--[[
    biome_notifier.lua — biome-change toast.

    Watches the biome under the player and shows a short notification whenever
    it changes. The panel has the biome icon on the left and its localised
    name on the right (for example "The Meadow"). It slides in from the top,
    stays visible for a few seconds, then fades out.

    The biome is resolved from the player's tile with worldgen.biome_at(), so
    the notifier works in both single-player and online worlds once map.seed
    is known.
]]

local map = require("src.core.map")
local worldgen = require("src.core.worldgen")
local player = require("src.core.player")
local screen = require("engine.screen")
local assets = require("engine.assets")

local notifier = {}

-- Must match the tile size used by src/core/map.lua.
local TILE_SIZE = 64

-- Layout constants (pixels).
local TOP_MARGIN = 18
local PADDING = 14
local ICON_BOX = 44
local ICON_SIZE = 36
local GAP = 14
local PANEL_HEIGHT = 64
local MIN_PANEL_WIDTH = 180
local CORNER_RADIUS = 12
local TEXT_SCALE = 1.35

-- Timing constants (seconds).
local FADE_IN = 0.25
local HOLD = 2.7
local FADE_OUT = 0.5
local TOTAL_DURATION = FADE_IN + HOLD + FADE_OUT

-- Currently visible notification, or nil when none is shown.
notifier.notification = nil

-- Biome currently under the player (used for change detection).
notifier.current = nil

-- Seed the current biome was resolved for (resets state on map change).
local last_seed = nil

--- Returns the localised display name for a biome.
---@param biome table biome definition from src/data/biomes.lua
---@return string
local function biome_label(biome)
    local texts = locales and locales.texts
    local names = texts and texts.biomes
    if names and biome.id and names[biome.id] then
        return names[biome.id]
    end
    if biome.name then return biome.name end
    if biome.id then
        return biome.id:sub(1, 1):upper() .. biome.id:sub(2)
    end
    return "Biome"
end

--- Resolves the biome under the player's feet, or nil before the seed exists.
---@return table|nil
local function biome_at_player()
    if map.seed == nil then return nil end
    local ix = math.floor((player.x or 0) / TILE_SIZE)
    local iy = math.floor((player.y or 0) / TILE_SIZE)
    return worldgen.biome_at(map.seed, ix, iy)
end

--- Resets the notifier state (used when the world seed changes).
function notifier.reset()
    last_seed = nil
    notifier.current = nil
    notifier.notification = nil
end

--- Shows the notification for a biome immediately.
---@param biome table biome definition from src/data/biomes.lua
function notifier.show(biome)
    if not biome then return end
    notifier.notification = {
        biome = biome,
        label = biome_label(biome),
        age = 0,
        duration = TOTAL_DURATION,
    }
end

--- Drops the active notification without affecting biome tracking.
function notifier.hide()
    notifier.notification = nil
end

--- Tracks the player's biome and advances the toast animation.
---@param dt number seconds since the previous frame
function notifier.update(dt)
    dt = dt or 0

    if map.seed ~= last_seed then
        last_seed = map.seed
        notifier.current = nil
        notifier.notification = nil
    end

    local biome = biome_at_player()
    if biome and (not notifier.current or notifier.current.id ~= biome.id) then
        notifier.current = biome
        notifier.show(biome)
    end

    local notification = notifier.notification
    if notification then
        notification.age = notification.age + dt
        if notification.age >= notification.duration then
            notifier.notification = nil
        end
    end
end

--- Returns the texture shown for a biome (falls back to its floor block).
---@param biome table
---@return love.Image|nil
local function biome_icon(biome)
    local names = { biome.icon, biome.floor }
    local block_textures = assets.textures.block or {}
    for _, name in ipairs(names) do
        if name then
            local texture = block_textures[name] or assets.textures[name]
            if texture then return texture end
        end
    end
end

--- Draws the notification toast at the top centre of the screen.
function notifier.draw()
    local notification = notifier.notification
    if not notification then return end

    local biome = notification.biome
    local age = notification.age

    local slide = math.min(1, age / FADE_IN)
    local eased = 1 - (1 - slide) ^ 3
    local alpha = slide
    if age > FADE_IN + HOLD then
        local remaining = notification.duration - age
        alpha = math.min(alpha, math.max(0, remaining / FADE_OUT))
    end
    alpha = math.max(0, math.min(1, alpha))
    if alpha <= 0 then return end

    local font = love.graphics.getFont()
    local text_w = font:getWidth(notification.label) * TEXT_SCALE
    local text_h = font:getHeight() * TEXT_SCALE
    local panel_w = math.max(MIN_PANEL_WIDTH,
        PADDING + ICON_BOX + GAP + text_w + PADDING)
    local panel_x = (screen.width - panel_w) / 2
    local panel_y = TOP_MARGIN
        - (1 - eased) * (PANEL_HEIGHT + TOP_MARGIN + 8)

    -- Soft drop shadow.
    love.graphics.setColor(0, 0, 0, 0.28 * alpha)
    love.graphics.rectangle("fill", panel_x, panel_y + 4, panel_w, PANEL_HEIGHT,
        CORNER_RADIUS, CORNER_RADIUS)

    -- Main panel and subtle outline.
    love.graphics.setColor(0.07, 0.09, 0.12, 0.9 * alpha)
    love.graphics.rectangle("fill", panel_x, panel_y, panel_w, PANEL_HEIGHT,
        CORNER_RADIUS, CORNER_RADIUS)
    love.graphics.setLineWidth(1)
    love.graphics.setColor(1, 1, 1, 0.22 * alpha)
    love.graphics.rectangle("line", panel_x, panel_y, panel_w, PANEL_HEIGHT,
        CORNER_RADIUS, CORNER_RADIUS)

    -- Icon slot on the left.
    local icon_box_x = panel_x + PADDING
    local icon_box_y = panel_y + (PANEL_HEIGHT - ICON_BOX) / 2
    love.graphics.setColor(1, 1, 1, 0.08 * alpha)
    love.graphics.rectangle("fill", icon_box_x, icon_box_y, ICON_BOX, ICON_BOX,
        8, 8)

    local texture = biome_icon(biome)
    if texture then
        local scale = assets.scale(texture, ICON_SIZE)
        love.graphics.setColor(1, 1, 1, alpha)
        love.graphics.draw(texture,
            icon_box_x + ICON_BOX / 2, icon_box_y + ICON_BOX / 2,
            0, scale, scale,
            texture:getWidth() / 2, texture:getHeight() / 2)
    end

    -- Biome name on the right.
    local text_x = icon_box_x + ICON_BOX + GAP
    local text_y = panel_y + (PANEL_HEIGHT - text_h) / 2
    love.graphics.setColor(1, 1, 1, alpha)
    love.graphics.print(notification.label, text_x, text_y, 0,
        TEXT_SCALE, TEXT_SCALE)

    love.graphics.setColor(1, 1, 1, 1)
end

return notifier
