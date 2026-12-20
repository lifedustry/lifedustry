--[[
    crafting_ui.lua — 2D crafting table.

    Layout: the inventory grid is shown on the left, and an empty 2D area on
    the right. Items can be dragged:
      * from an inventory slot into the 2D area (free placement);
      * inside the 2D area to move them anywhere;
      * from the 2D area back into an inventory slot.

    Dropping an item onto another one fuses them:
      * identical items merge their stack counts;
      * different items are checked against src/data/crafting.lua recipes.

    Opened with the crafting key (c), closed with c or escape.
]]

local assets = require("engine.assets")
local screen = require("engine.screen")
local inventory = require("engine.inventory")
local items = require("src.data.items")
local crafting = require("src.data.crafting")
local ui = require("engine.ui")

local crafting_ui = {}

local COLUMNS = 10
local ROWS = 10
local SLOT_GAP = 3
local PADDING = 8
local TITLE_HEIGHT = 26
local LABEL_HEIGHT = 20
local MIN_SLOT_SIZE = 18
local MAX_SLOT_SIZE = 44
local SCREEN_MARGIN = 12
local CANVAS_GAP = 12
local CANVAS_MIN_WIDTH = 180

--- Whether the crafting panel is currently shown.
crafting_ui.is_open = false

--- Items placed in the 2D crafting area: { name, number, x, y }.
crafting_ui.items = {}

-- Last drawn layout, reused for hit-testing.
local layout = nil

-- Active drag. source is "inventory" or "canvas"; index is the source slot or
-- crafting item index; offset is the grab point relative to a canvas item.
local drag = nil

--- Plays the UI click sound when available.
local function play_click()
    if assets.audios and assets.audios.sfx and assets.audios.sfx.click then
        assets.audios.sfx.click:stop()
        assets.audios.sfx.click:play()
    end
end

--- Merges two stack counts (-1 means infinite).
---@param a number|nil
---@param b number|nil
---@return number
local function merged_count(a, b)
    if a == nil then return b or 1 end
    if b == nil then return a end
    if a < 0 or b < 0 then return -1 end
    return a + b
end

--- Creates a canvas item.
---@param name string item key
---@param number number|nil stack count
---@param x number canvas x
---@param y number canvas y
---@return table
local function canvas_item(name, number, x, y)
    return { name = name, number = number, x = x, y = y }
end

--- Creates an inventory item (without canvas coordinates).
---@param name string item key
---@param number number|nil stack count
---@return table
local function inventory_item(name, number)
    return { name = name, number = number }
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

--- Computes the responsive panel/grid/canvas geometry.
---@return table geometry
local function panel_geometry()
    local outer_w = screen.width - SCREEN_MARGIN * 2
    local outer_h = screen.height - SCREEN_MARGIN * 2

    local grid_available_w = outer_w - PADDING * 2 - CANVAS_GAP - CANVAS_MIN_WIDTH
    local grid_available_h = outer_h - PADDING * 2 - TITLE_HEIGHT - LABEL_HEIGHT

    local slot_by_w = (grid_available_w - (COLUMNS - 1) * SLOT_GAP) / COLUMNS
    local slot_by_h = (grid_available_h - (ROWS - 1) * SLOT_GAP) / ROWS
    local slot_size = math.floor(math.min(slot_by_w, slot_by_h))
    slot_size = math.max(MIN_SLOT_SIZE, math.min(MAX_SLOT_SIZE, slot_size))

    local grid_w = COLUMNS * slot_size + (COLUMNS - 1) * SLOT_GAP
    local grid_h = ROWS * slot_size + (ROWS - 1) * SLOT_GAP
    local canvas_w = math.max(CANVAS_MIN_WIDTH,
        outer_w - PADDING * 2 - CANVAS_GAP - grid_w)
    local canvas_h = grid_h
    local panel_w = PADDING * 2 + grid_w + CANVAS_GAP + canvas_w
    local panel_h = TITLE_HEIGHT + grid_h + LABEL_HEIGHT + PADDING * 2
    local panel_x = math.floor(screen.width / 2 - panel_w / 2)
    local panel_y = math.floor(screen.height / 2 - panel_h / 2)

    local grid_x = panel_x + PADDING
    local grid_y = panel_y + TITLE_HEIGHT + PADDING
    local canvas_x = grid_x + grid_w + CANVAS_GAP
    local canvas_y = grid_y

    return {
        slot_size = slot_size,
        item_size = math.max(16, math.floor(slot_size * 0.9)),
        panel = { x = panel_x, y = panel_y, w = panel_w, h = panel_h },
        grid = { x = grid_x, y = grid_y, w = grid_w, h = grid_h },
        canvas = { x = canvas_x, y = canvas_y, w = canvas_w, h = canvas_h },
    }
end

--- Returns the inventory slot index under a screen position, or nil.
---@param x number
---@param y number
---@return number|nil
local function slot_at(x, y)
    if not layout or not layout.slots then return nil end
    for index, rect in pairs(layout.slots) do
        if x >= rect.x and x <= rect.x + rect.w
            and y >= rect.y and y <= rect.y + rect.h then
            return index
        end
    end
    return nil
end

--- True when a screen position is inside the 2D crafting area.
---@param x number
---@param y number
---@return boolean
local function in_canvas(x, y)
    if not layout or not layout.canvas then return false end
    local c = layout.canvas
    return x >= c.x and x <= c.x + c.w and y >= c.y and y <= c.y + c.h
end

--- Returns the topmost crafting item under a screen position, or nil.
---@param x number
---@param y number
---@return number|nil
local function canvas_item_at(x, y)
    if not layout or not layout.canvas or not in_canvas(x, y) then return nil end
    local half = layout.item_size / 2 + 4
    for index = #crafting_ui.items, 1, -1 do
        local item = crafting_ui.items[index]
        if math.abs(x - item.x) <= half and math.abs(y - item.y) <= half then
            return index
        end
    end
    return nil
end

--- Clamps a canvas item centre inside the 2D area.
---@param x number
---@param y number
---@return number x
---@return number y
local function clamp_canvas_position(x, y)
    if not layout or not layout.canvas then return x, y end
    local c = layout.canvas
    local half = layout.item_size / 2 + 4
    return math.max(c.x + half, math.min(c.x + c.w - half, x)),
        math.max(c.y + half, math.min(c.y + c.h - half, y))
end

--- Opens the crafting panel.
function crafting_ui.show()
    crafting_ui.is_open = true
    drag = nil
end

--- Closes the crafting panel. Items already on the table stay there.
function crafting_ui.hide()
    crafting_ui.is_open = false
    drag = nil
end

--- Toggles the crafting panel open/closed.
function crafting_ui.toggle()
    if crafting_ui.is_open then
        crafting_ui.hide()
    else
        crafting_ui.show()
    end
end

--- Removes every item from the crafting area (keeps the inventory untouched).
function crafting_ui.clear()
    crafting_ui.items = {}
    drag = nil
end

--- Returns the item currently being dragged, from either source.
---@return table|nil
local function dragged_item()
    if not drag then return nil end
    if drag.source == "inventory" then
        return inventory.list[drag.index]
    end
    return crafting_ui.items[drag.index]
end

--- Drops the currently dragged item at a screen position.
---@param x number
---@param y number
local function finish_drag(x, y)
    if not drag then return end
    local d = drag
    drag = nil

    local slot = slot_at(x, y)
    local target_index = canvas_item_at(x, y)
    local on_canvas = in_canvas(x, y)
    local item_size = layout and layout.item_size or 32

    if d.source == "inventory" then
        local source = inventory.list[d.index]
        if not (source and source.name) then return end

        -- Drop back onto the inventory grid: move or swap slots.
        if slot then
            if slot == d.index then return end
            local other = inventory.list[slot] or {}
            inventory.list[slot] = source
            inventory.list[d.index] = other
            if inventory.selected == d.index then
                inventory.selected = slot
            end
            play_click()
            return
        end

        if not on_canvas then return end

        local px, py = clamp_canvas_position(x, y)
        local target = target_index and crafting_ui.items[target_index]

        if target and target.name == source.name then
            target.number = merged_count(target.number, source.number)
            inventory.list[d.index] = {}
            play_click()
            return
        end

        if target then
            local recipe = crafting.find(source.name, target.name)
            if recipe then
                target.name = recipe.result
                target.number = recipe.count or 1
                inventory.list[d.index] = {}
                play_click()
                return
            end
            -- No recipe: place the item beside the target instead of exactly
            -- on top of it, so both remain visible.
            px, py = clamp_canvas_position(px + item_size * 0.7, py + item_size * 0.35)
        end

        inventory.list[d.index] = {}
        crafting_ui.items[#crafting_ui.items + 1] =
            canvas_item(source.name, source.number, px, py)
        play_click()
        return
    end

    if d.source == "canvas" then
        local item = crafting_ui.items[d.index]
        if not item then return end

        -- Drop onto the inventory grid: move it back, swapping if occupied.
        if slot then
            local other = inventory.list[slot]
            inventory.list[slot] = inventory_item(item.name, item.number)
            if other and other.name then
                crafting_ui.items[d.index] =
                    canvas_item(other.name, other.number, item.x, item.y)
            else
                table.remove(crafting_ui.items, d.index)
            end
            play_click()
            return
        end

        if not on_canvas then return end

        local px, py = clamp_canvas_position(x - (d.offset_x or 0), y - (d.offset_y or 0))

        if target_index and target_index ~= d.index then
            local target = crafting_ui.items[target_index]
            if target and target.name == item.name then
                target.number = merged_count(target.number, item.number)
                table.remove(crafting_ui.items, d.index)
                play_click()
                return
            end

            if target then
                local recipe = crafting.find(item.name, target.name)
                if recipe then
                    local result = canvas_item(recipe.result, recipe.count or 1,
                        target.x, target.y)
                    -- Remove the higher index first so the other index stays valid.
                    local a, b = d.index, target_index
                    if a < b then a, b = b, a end
                    table.remove(crafting_ui.items, a)
                    table.remove(crafting_ui.items, b)
                    crafting_ui.items[#crafting_ui.items + 1] = result
                    play_click()
                    return
                end
                -- No recipe: keep both items visible by nudging the moved one.
                px, py = clamp_canvas_position(px + item_size * 0.7, py + item_size * 0.35)
            end
        end

        item.x, item.y = px, py
        play_click()
    end
end

--- Handles a mouse press while the crafting panel is open.
---@param x number
---@param y number
---@param button number
---@return boolean consumed
function crafting_ui.mousepressed(x, y, button)
    if not crafting_ui.is_open then return false end
    if button ~= 1 then return true end

    local slot = slot_at(x, y)
    if slot then
        local item = inventory.list[slot]
        if item and item.name then
            drag = { source = "inventory", index = slot }
            play_click()
        end
        return true
    end

    local index = canvas_item_at(x, y)
    if index then
        local item = crafting_ui.items[index]
        drag = {
            source = "canvas",
            index = index,
            offset_x = x - item.x,
            offset_y = y - item.y,
        }
        play_click()
        return true
    end

    if layout then
        local p = layout.panel
        if x < p.x or x > p.x + p.w or y < p.y or y > p.y + p.h then
            crafting_ui.hide()
        end
    end
    return true
end

--- Drops the dragged item when the left mouse button is released.
---@param x number
---@param y number
---@param button number
---@return boolean consumed
function crafting_ui.mousereleased(x, y, button)
    if not crafting_ui.is_open then return false end
    if button == 1 and drag then
        finish_drag(x, y)
    end
    return true
end

--- Polls mouse state while dragging, as the GUI layer can replace LÖVE's
--- mouse-released callback.
---@param dt number seconds since the previous frame (unused)
function crafting_ui.update(dt)
    if not crafting_ui.is_open then
        drag = nil
        return
    end
    if drag and love.mouse and love.mouse.isDown and not love.mouse.isDown(1) then
        local x, y = pointer_position()
        finish_drag(x, y)
    end
end

--- Returns the display name for an item key.
---@param key string
---@return string
local function display_name(key)
    local def = items[key]
    return def and def.name or key
end

--- Draws an item icon plus its stack count.
---@param def table item definition
---@param x number centre x
---@param y number centre y
---@param size number target icon size
---@param alpha number|nil opacity
---@param number number|nil stack count
local function draw_item(def, x, y, size, alpha, number)
    if def and def.texture then
        local s = assets.scale(def.texture, size)
        love.graphics.setColor(1, 1, 1, alpha or 1)
        love.graphics.draw(def.texture, x, y, 0, s, s,
            def.texture:getWidth() / 2, def.texture:getHeight() / 2)
        love.graphics.setColor(1, 1, 1, 1)
    end

    local label
    if number and number < 0 then
        label = "∞"
    elseif number and number > 1 then
        label = tostring(number)
    end
    if label then
        local font = love.graphics.getFont()
        love.graphics.setColor(1, 1, 1, alpha or 1)
        love.graphics.print(label,
            x + size / 2 - font:getWidth(label),
            y + size / 2 - font:getHeight())
        love.graphics.setColor(1, 1, 1, 1)
    end
end

--- Draws the crafting overlay.
function crafting_ui.draw()
    if not crafting_ui.is_open then return end

    local g = panel_geometry()
    local slot_size = g.slot_size
    local item_size = g.item_size
    local panel = g.panel
    local canvas = g.canvas

    -- Dim the world behind the panel.
    love.graphics.setColor(0, 0, 0, 0.6)
    love.graphics.rectangle("fill", 0, 0, screen.width, screen.height)

    -- Panel background and border.
    love.graphics.setColor(0.14, 0.11, 0.09, 0.97)
    love.graphics.rectangle("fill", panel.x, panel.y, panel.w, panel.h, 10, 10)
    love.graphics.setColor(0.80, 0.68, 0.48)
    love.graphics.setLineWidth(3)
    love.graphics.rectangle("line", panel.x, panel.y, panel.w, panel.h, 10, 10)

    -- Section titles.
    love.graphics.setColor(1, 1, 1)
    ui.print_centered("Inventory", g.grid.x + g.grid.w / 2, panel.y + TITLE_HEIGHT / 2)
    ui.print_centered("Crafting", canvas.x + canvas.w / 2, panel.y + TITLE_HEIGHT / 2)

    -- 2D crafting area.
    love.graphics.setColor(0.08, 0.08, 0.10, 0.95)
    love.graphics.rectangle("fill", canvas.x, canvas.y, canvas.w, canvas.h, 6, 6)
    love.graphics.setColor(0.35, 0.32, 0.28)
    love.graphics.setLineWidth(1)
    love.graphics.rectangle("line", canvas.x, canvas.y, canvas.w, canvas.h, 6, 6)

    -- Subtle grid inside the crafting area.
    local step = math.max(16, item_size)
    love.graphics.setColor(1, 1, 1, 0.05)
    for gx = canvas.x + step, canvas.x + canvas.w - 1, step do
        love.graphics.line(gx, canvas.y + 1, gx, canvas.y + canvas.h - 1)
    end
    for gy = canvas.y + step, canvas.y + canvas.h - 1, step do
        love.graphics.line(canvas.x + 1, gy, canvas.x + canvas.w - 1, gy)
    end

    local slots = {}
    local hovered_name
    local dragged_inventory = drag and drag.source == "inventory" and drag.index
    local dragged_canvas = drag and drag.source == "canvas" and drag.index
    local dragged_name
    local current_drag_item = dragged_item()
    if current_drag_item then dragged_name = current_drag_item.name end

    -- Inventory grid on the left.
    for row = 1, ROWS do
        for col = 1, COLUMNS do
            local index = (row - 1) * COLUMNS + col
            local sx = g.grid.x + (col - 1) * (slot_size + SLOT_GAP)
            local sy = g.grid.y + (row - 1) * (slot_size + SLOT_GAP)
            slots[index] = { x = sx, y = sy, w = slot_size, h = slot_size }

            local item = inventory.list[index]
            local def = item and item.name and items[item.name]
            local hovered = screen.mouse.x >= sx and screen.mouse.x <= sx + slot_size
                and screen.mouse.y >= sy and screen.mouse.y <= sy + slot_size
            local selected = index == inventory.selected
            local dimmed = dragged_inventory == index

            local shade = index <= 10 and 0.24 or 0.19
            love.graphics.setColor(shade, shade * 0.9, shade * 0.75, 1)
            love.graphics.rectangle("fill", sx, sy, slot_size, slot_size, 4, 4)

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
                draw_item(def, sx + slot_size / 2, sy + slot_size / 2,
                    slot_size - 6, dimmed and 0.3 or 1, item.number)
            end
            if hovered and item and item.name then
                hovered_name = def and def.name or item.name
            end
        end
    end

    -- Items placed in the 2D area.
    for index, item in ipairs(crafting_ui.items) do
        local def = items[item.name]
        local half = item_size / 2 + 4
        local hovered = screen.mouse.x >= item.x - half and screen.mouse.x <= item.x + half
            and screen.mouse.y >= item.y - half and screen.mouse.y <= item.y + half
        local dimmed = dragged_canvas == index
        local is_target = drag and not dimmed and hovered

        love.graphics.setColor(0.18, 0.15, 0.12, dimmed and 0.4 or 0.95)
        love.graphics.rectangle("fill", item.x - half, item.y - half,
            half * 2, half * 2, 6, 6)

        if is_target then
            local can_fuse = dragged_name and (dragged_name == item.name
                or crafting.find(dragged_name, item.name))
            love.graphics.setColor(can_fuse and 1 or 1, can_fuse and 0.9 or 1,
                can_fuse and 0.2 or 1)
            love.graphics.setLineWidth(3)
        else
            love.graphics.setColor(0.45, 0.38, 0.28)
            love.graphics.setLineWidth(1)
        end
        love.graphics.rectangle("line", item.x - half, item.y - half,
            half * 2, half * 2, 6, 6)

        if def then
            draw_item(def, item.x, item.y, item_size, dimmed and 0.3 or 1, item.number)
        end
        if hovered then
            if is_target and dragged_name then
                if dragged_name == item.name then
                    hovered_name = display_name(item.name) .. " (merge)"
                else
                    local recipe = crafting.find(dragged_name, item.name)
                    if recipe then
                        hovered_name = display_name(dragged_name) .. " + "
                            .. display_name(item.name) .. " = "
                            .. display_name(recipe.result)
                    else
                        hovered_name = display_name(item.name)
                    end
                end
            else
                hovered_name = display_name(item.name)
            end
        end
    end

    -- Dragged item follows the cursor.
    if drag then
        local item = dragged_item()
        local def = item and item.name and items[item.name]
        if item and item.name and def then
            local gx = screen.mouse.x - (drag.offset_x or 0)
            local gy = screen.mouse.y - (drag.offset_y or 0)
            draw_item(def, gx, gy, item_size, 0.9, item.number)
            hovered_name = hovered_name or def.name or item.name
        end
    end

    -- Footer: hovered item name, otherwise a short hint.
    love.graphics.setColor(1, 1, 1)
    if hovered_name then
        ui.print_centered(hovered_name, panel.x + panel.w / 2,
            panel.y + panel.h - LABEL_HEIGHT / 2 - PADDING / 2)
    else
        ui.print_centered("Drag items here. Drop one on another to fuse.",
            panel.x + panel.w / 2,
            panel.y + panel.h - LABEL_HEIGHT / 2 - PADDING / 2)
    end

    layout = g
    layout.slots = slots

    love.graphics.setLineWidth(1)
    love.graphics.setColor(1, 1, 1)
end

return crafting_ui
