--[[
    inventory_ui.lua — full inventory panel opened with the inventory key (e).

    Shows every slot of engine/inventory.lua in a grid (not just the 10 hotbar
    slots), with item icons, stack counts and a hovered item name. Clicking a
    non-empty slot selects it as the active hotbar slot. Dragging a stack with
    the left mouse button swaps/moves it to the destination slot.

    Input is forwarded by hotbar.lua so the inventory key, mouse clicks and
    item usage stay coordinated with the hotbar. Drawing is called by hud.lua
    after the hotbar so the panel renders on top.
]]

local assets = require("engine.assets")
local screen = require("engine.screen")
local inventory = require("engine.inventory")
local items = require("src.data.items")
local ui = require("engine.ui")

local inventory_ui = {}

local COLUMNS = 10
local ROWS = 10
local SLOT_GAP = 4
local PADDING = 8
local TITLE_HEIGHT = 26
local LABEL_HEIGHT = 20
local MIN_SLOT_SIZE = 18
local MAX_SLOT_SIZE = 48
local SCREEN_MARGIN = 16

--- Computes the 10x10 grid geometry for the current window size.
---@return number slot_size, number panel_x, number panel_y, number panel_w, number panel_h, number grid_w, number grid_h
local function panel_geometry()
    local available_w = screen.width - SCREEN_MARGIN * 2 - PADDING * 2
        - (COLUMNS - 1) * SLOT_GAP
    local available_h = screen.height - SCREEN_MARGIN * 2 - PADDING * 2
        - TITLE_HEIGHT - LABEL_HEIGHT - (ROWS - 1) * SLOT_GAP

    local slot_size = math.floor(math.min(available_w / COLUMNS, available_h / ROWS))
    slot_size = math.max(MIN_SLOT_SIZE, math.min(MAX_SLOT_SIZE, slot_size))

    local grid_w = COLUMNS * slot_size + (COLUMNS - 1) * SLOT_GAP
    local grid_h = ROWS * slot_size + (ROWS - 1) * SLOT_GAP
    local panel_w = grid_w + PADDING * 2
    local panel_h = TITLE_HEIGHT + grid_h + LABEL_HEIGHT + PADDING * 2
    local panel_x = math.floor(screen.width / 2 - panel_w / 2)
    local panel_y = math.floor(screen.height / 2 - panel_h / 2)

    return slot_size, panel_x, panel_y, panel_w, panel_h, grid_w, grid_h
end

--- Whether the inventory panel is currently shown.
inventory_ui.is_open = false

-- Last drawn layout, reused for click hit-testing.
local layout = nil

-- Active drag: { from = slot index } while the left button is held on a stack.
local drag = nil

--- Plays the UI click sound when available.
local function play_click()
    if assets.audios and assets.audios.sfx and assets.audios.sfx.click then
        assets.audios.sfx.click:stop()
        assets.audios.sfx.click:play()
    end
end

--- Current pointer position (fresh from LÖVE, falling back to cached mouse).
---@return number x
---@return number y
local function pointer_position()
    if love.mouse and love.mouse.getPosition then
        local x, y = love.mouse.getPosition()
        return x, y
    end
    return screen.mouse.x, screen.mouse.y
end

--- Opens the inventory panel.
function inventory_ui.show()
    inventory_ui.is_open = true
end

--- Closes the inventory panel (cancels any drag in progress).
function inventory_ui.hide()
    inventory_ui.is_open = false
    drag = nil
end

--- Toggles the inventory panel open/closed.
function inventory_ui.toggle()
    if inventory_ui.is_open then
        inventory_ui.hide()
    else
        inventory_ui.show()
    end
end

--- Returns the slot index under a screen position, or nil.
---@param x number screen x
---@param y number screen y
---@return number|nil index slot index
local function slot_at(x, y)
    if not layout then return nil end
    for index, rect in pairs(layout.slots) do
        if x >= rect.x and x <= rect.x + rect.w
            and y >= rect.y and y <= rect.y + rect.h then
            return index
        end
    end
    return nil
end

--- Drops the currently dragged stack at a screen position. Dropping on
--- another slot swaps the two slots (or moves the stack into an empty one);
--- dropping outside the grid leaves the inventory unchanged.
---@param x number screen x
---@param y number screen y
local function finish_drag(x, y)
    if not drag then return end
    local from = drag.from
    drag = nil

    local to = slot_at(x, y)
    if not to or to == from then return end

    local source_item = inventory.list[from]
    if not (source_item and source_item.name) then return end

    local target_item = inventory.list[to] or {}
    inventory.list[to] = source_item
    inventory.list[from] = target_item

    -- Keep the dragged stack as the active item if it was selected.
    if inventory.selected == from then
        inventory.selected = to
    end
    play_click()
end

--- Handles a mouse press while the inventory is open. Starts dragging a
--- non-empty stack, or closes the panel when clicking outside it.
---@param x number screen x
---@param y number screen y
---@param button number mouse button
---@return boolean consumed always true while open
function inventory_ui.mousepressed(x, y, button)
    if not inventory_ui.is_open then return false end
    if button == 1 then
        local index = slot_at(x, y)
        if index then
            local item = inventory.list[index]
            if item and item.name then
                inventory.selected = index
                drag = { from = index }
                play_click()
            end
        elseif layout then
            local p = layout.panel
            if x < p.x or x > p.x + p.w or y < p.y or y > p.y + p.h then
                inventory_ui.hide()
            end
        end
    end
    return true
end

--- Drops the dragged stack when the left mouse button is released.
---@param x number screen x
---@param y number screen y
---@param button number mouse button
---@return boolean consumed always true while open
function inventory_ui.mousereleased(x, y, button)
    if not inventory_ui.is_open then return false end
    if button == 1 and drag then
        finish_drag(x, y)
    end
    return true
end

--- Polls mouse state while dragging, as LÖVE's mouse-released callback can be
--- replaced by the GUI layer. Finishes the drag once the button is up.
---@param dt number seconds since the previous frame (unused)
function inventory_ui.update(dt)
    if not inventory_ui.is_open then
        drag = nil
        return
    end
    if drag and love.mouse and love.mouse.isDown and not love.mouse.isDown(1) then
        local x, y = pointer_position()
        finish_drag(x, y)
    end
end

--- Draws the inventory overlay, panel and item grid.
function inventory_ui.draw()
    if not inventory_ui.is_open then return end

    local slot_size, panel_x, panel_y, panel_w, panel_h, grid_w, grid_h = panel_geometry()

    -- Dim the world behind the panel.
    love.graphics.setColor(0, 0, 0, 0.55)
    love.graphics.rectangle("fill", 0, 0, screen.width, screen.height)

    -- Panel background and border.
    love.graphics.setColor(0.14, 0.11, 0.09, 0.96)
    love.graphics.rectangle("fill", panel_x, panel_y, panel_w, panel_h, 10, 10)
    love.graphics.setColor(0.80, 0.68, 0.48)
    love.graphics.setLineWidth(3)
    love.graphics.rectangle("line", panel_x, panel_y, panel_w, panel_h, 10, 10)

    -- Title.
    love.graphics.setColor(1, 1, 1)
    ui.print_centered("Inventory", screen.width / 2, panel_y + TITLE_HEIGHT / 2)

    local slots = {}
    local hovered_def, hovered_item

    for row = 1, ROWS do
        for col = 1, COLUMNS do
            local index = (row - 1) * COLUMNS + col
            local sx = panel_x + PADDING + (col - 1) * (slot_size + SLOT_GAP)
            local sy = panel_y + TITLE_HEIGHT + PADDING + (row - 1) * (slot_size + SLOT_GAP)
            slots[index] = { x = sx, y = sy, w = slot_size, h = slot_size }

            local item = inventory.list[index]
            local def = item and item.name and items[item.name]
            local hovered = screen.mouse.x >= sx and screen.mouse.x <= sx + slot_size
                and screen.mouse.y >= sy and screen.mouse.y <= sy + slot_size
            local selected = index == inventory.selected
            local dragged = drag and drag.from == index

            -- Slot background (hotbar slots 1-10 slightly lighter).
            local shade = index <= 10 and 0.24 or 0.19
            love.graphics.setColor(shade, shade * 0.9, shade * 0.75, 1)
            love.graphics.rectangle("fill", sx, sy, slot_size, slot_size, 4, 4)

            -- Slot border: yellow when selected, light when hovered.
            if selected then
                love.graphics.setColor(1, 0.9, 0.2)
                love.graphics.setLineWidth(3)
            elseif hovered then
                love.graphics.setColor(1, 1, 1)
                love.graphics.setLineWidth(2)
            else
                love.graphics.setColor(0.45, 0.38, 0.28)
                love.graphics.setLineWidth(1)
            end
            love.graphics.rectangle("line", sx, sy, slot_size, slot_size, 4, 4)

            if item and item.name and def then
                if def.texture then
                    local s = assets.scale(def.texture, slot_size - 6)
                    love.graphics.setColor(1, 1, 1, dragged and 0.3 or 1)
                    love.graphics.draw(def.texture,
                        sx + slot_size / 2, sy + slot_size / 2, 0, s, s,
                        def.texture:getWidth() / 2, def.texture:getHeight() / 2)
                    love.graphics.setColor(1, 1, 1, 1)
                end

                -- Stack count ("∞" for infinite stacks).
                local label
                if item.number and item.number < 0 then
                    label = "∞"
                elseif item.number and item.number > 1 then
                    label = tostring(item.number)
                end
                if label then
                    local font = love.graphics.getFont()
                    love.graphics.setColor(1, 1, 1)
                    love.graphics.print(label,
                        sx + slot_size - 3 - font:getWidth(label),
                        sy + slot_size - 2 - font:getHeight())
                end
            end

            if hovered then
                hovered_item, hovered_def = item, def
            end
        end
    end

    -- Dragged stack follows the mouse cursor.
    if drag then
        local item = inventory.list[drag.from]
        local def = item and item.name and items[item.name]
        if item and item.name and def then
            if def.texture then
                local s = assets.scale(def.texture, slot_size - 8)
                love.graphics.setColor(1, 1, 1, 0.9)
                love.graphics.draw(def.texture, screen.mouse.x, screen.mouse.y,
                    0, s, s, def.texture:getWidth() / 2, def.texture:getHeight() / 2)
                love.graphics.setColor(1, 1, 1, 1)
            end
            local label
            if item.number and item.number < 0 then
                label = "∞"
            elseif item.number and item.number > 1 then
                label = tostring(item.number)
            end
            if label then
                local font = love.graphics.getFont()
                love.graphics.setColor(1, 1, 1)
                love.graphics.print(label, screen.mouse.x + 14, screen.mouse.y + 14)
            end
            hovered_item, hovered_def = item, def
        end
    end

    -- Hovered item name at the bottom of the panel.
    if hovered_item and hovered_item.name then
        local name = hovered_def and hovered_def.name or hovered_item.name
        love.graphics.setColor(1, 1, 1)
        ui.print_centered(name, screen.width / 2,
            panel_y + panel_h - LABEL_HEIGHT / 2 - PADDING / 2)
    end

    layout = {
        panel = { x = panel_x, y = panel_y, w = panel_w, h = panel_h },
        slots = slots,
        slot_size = slot_size,
    }

    love.graphics.setLineWidth(1)
    love.graphics.setColor(1, 1, 1)
end

return inventory_ui
