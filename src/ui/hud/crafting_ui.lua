--[[
    crafting_ui.lua — recipe-list crafting menu.

    Layout: the inventory grid is shown on the left and a list of recipes on
    the right. Each row shows the result and its ingredient icons:
      * recipes for which the player has at least one ingredient are listed;
      * a recipe the player cannot afford yet is greyed out and not clickable;
      * recipes with no matching ingredient at all are hidden from the list.

    Clicking a craftable row consumes the ingredients and adds the result.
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
local RECIPE_ROW_HEIGHT = 54
local RECIPE_ROW_GAP = 6
local LIST_PADDING = 8

--- Whether the crafting panel is currently shown.
crafting_ui.is_open = false

--- Kept for API compatibility; crafting no longer uses a 2D item canvas.
crafting_ui.items = {}

--- First visible recipe row (used when the list overflows).
crafting_ui.scroll = 0

--- Last drawn layout, reused for hit-testing and tests.
crafting_ui.layout = nil

--- Plays the UI click sound when available.
local function play_click()
    if assets.audios and assets.audios.sfx and assets.audios.sfx.click then
        assets.audios.sfx.click:stop()
        assets.audios.sfx.click:play()
    end
end

--- Sums how many of an item the inventory holds (-1 means infinite).
---@param name string item key
---@return number count -1 when an infinite stack is present
local function item_count(name)
    local total = 0
    for _, slot in ipairs(inventory.list) do
        if slot and slot.name == name then
            local number = slot.number
            if number == nil then number = 1 end
            if number < 0 then return -1 end
            total = total + number
        end
    end
    return total
end

--- Removes `count` units of an item from the inventory.
--- Infinite stacks (-1) are left unchanged.
---@param name string item key
---@param count number amount to remove
---@return boolean removed
local function remove_item(name, count)
    local remaining = count
    for index, slot in ipairs(inventory.list) do
        if slot and slot.name == name then
            local number = slot.number
            if number == nil then number = 1 end
            if number < 0 then
                -- Infinite stack satisfies the whole requirement.
                return true
            end
            local take = math.min(number, remaining)
            remaining = remaining - take
            number = number - take
            if number <= 0 then
                inventory.list[index] = {}
            else
                slot.number = number
            end
            if remaining <= 0 then return true end
        end
    end
    return remaining <= 0
end

--- Computes the availability of one recipe against the current inventory.
---@param recipe table
---@return table state { can_craft, have_any, missing }
function crafting_ui.recipe_state(recipe)
    local state = { can_craft = true, have_any = false, missing = {} }
    for _, ingredient in ipairs(crafting.ingredients(recipe)) do
        local have = item_count(ingredient.name)
        if have ~= 0 then state.have_any = true end
        if have < 0 or have >= ingredient.count then
            -- Enough (or infinite).
        else
            state.can_craft = false
            state.missing[#state.missing + 1] = {
                name = ingredient.name,
                need = ingredient.count,
                have = have,
            }
        end
    end
    return state
end

--- Returns true when the recipe can be crafted right now.
---@param recipe table
---@return boolean
function crafting_ui.can_craft(recipe)
    return crafting_ui.recipe_state(recipe).can_craft
end

--- Returns the recipes currently shown in the list (at least one ingredient).
---@return { recipe: table, state: table }[]
function crafting_ui.visible_recipes()
    local result = {}
    for _, recipe in ipairs(crafting.list) do
        local state = crafting_ui.recipe_state(recipe)
        if state.have_any then
            result[#result + 1] = { recipe = recipe, state = state }
        end
    end
    return result
end

--- Crafts one batch of `recipe` if the inventory has every ingredient.
---@param recipe table
---@return boolean crafted
function crafting_ui.craft(recipe)
    if not recipe then return false end
    local state = crafting_ui.recipe_state(recipe)
    if not state.can_craft then return false end

    for _, ingredient in ipairs(crafting.ingredients(recipe)) do
        remove_item(ingredient.name, ingredient.count)
    end
    inventory.add(recipe.result, recipe.count or 1)
    play_click()
    return true
end

--- Computes the responsive panel/grid/list geometry.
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
    local list_w = math.max(CANVAS_MIN_WIDTH,
        outer_w - PADDING * 2 - CANVAS_GAP - grid_w)
    local list_h = grid_h
    local panel_w = PADDING * 2 + grid_w + CANVAS_GAP + list_w
    local panel_h = TITLE_HEIGHT + grid_h + LABEL_HEIGHT + PADDING * 2
    local panel_x = math.floor(screen.width / 2 - panel_w / 2)
    local panel_y = math.floor(screen.height / 2 - panel_h / 2)

    local grid_x = panel_x + PADDING
    local grid_y = panel_y + TITLE_HEIGHT + PADDING
    local list_x = grid_x + grid_w + CANVAS_GAP
    local list_y = grid_y

    return {
        slot_size = slot_size,
        item_size = math.max(16, math.floor(slot_size * 0.9)),
        panel = { x = panel_x, y = panel_y, w = panel_w, h = panel_h },
        grid = { x = grid_x, y = grid_y, w = grid_w, h = grid_h },
        list = { x = list_x, y = list_y, w = list_w, h = list_h },
        -- Kept as an alias for older code/tests reading layout.canvas.
        canvas = { x = list_x, y = list_y, w = list_w, h = list_h },
    }
end

--- Returns the inventory slot index under a screen position, or nil.
---@param x number
---@param y number
---@return number|nil
local function slot_at(x, y)
    local layout = crafting_ui.layout
    if not layout or not layout.slots then return nil end
    for index, rect in pairs(layout.slots) do
        if x >= rect.x and x <= rect.x + rect.w
            and y >= rect.y and y <= rect.y + rect.h then
            return index
        end
    end
    return nil
end

--- Opens the crafting panel.
function crafting_ui.show()
    crafting_ui.is_open = true
    crafting_ui.scroll = 0
end

--- Closes the crafting panel.
function crafting_ui.hide()
    crafting_ui.is_open = false
end

--- Toggles the crafting panel open/closed.
function crafting_ui.toggle()
    if crafting_ui.is_open then
        crafting_ui.hide()
    else
        crafting_ui.show()
    end
end

--- Clears transient crafting state (kept for API compatibility).
function crafting_ui.clear()
    crafting_ui.items = {}
    crafting_ui.scroll = 0
end

--- Scrolls the recipe list (wheel up/down).
---@param y number wheel delta
function crafting_ui.wheelmoved(y)
    if not crafting_ui.is_open then return end
    local layout = crafting_ui.layout
    if not layout then return end
    local max_scroll = layout.max_scroll or 0
    if y < 0 then
        crafting_ui.scroll = math.min(max_scroll, crafting_ui.scroll + 1)
    elseif y > 0 then
        crafting_ui.scroll = math.max(0, crafting_ui.scroll - 1)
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

    local layout = crafting_ui.layout
    if layout and layout.rows then
        for _, row in ipairs(layout.rows) do
            if x >= row.x and x <= row.x + row.w
                and y >= row.y and y <= row.y + row.h then
                if row.state.can_craft then
                    crafting_ui.craft(row.recipe)
                end
                return true
            end
        end
    end

    if layout then
        local p = layout.panel
        if x < p.x or x > p.x + p.w or y < p.y or y > p.y + p.h then
            crafting_ui.hide()
        end
    end
    return true
end

--- Mouse release: crafting is click-based, nothing to drop.
---@return boolean consumed
function crafting_ui.mousereleased(x, y, button)
    if not crafting_ui.is_open then return false end
    return true
end

--- Per-frame update (crafting list is static; kept for HUD compatibility).
function crafting_ui.update(dt)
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
---@param tint table|nil optional { r, g, b } tint colour
local function draw_item(def, x, y, size, alpha, number, tint)
    if def and def.texture then
        local s = assets.scale(def.texture, size)
        local a = alpha or 1
        if tint then
            love.graphics.setColor(tint[1], tint[2], tint[3], a)
        else
            love.graphics.setColor(1, 1, 1, a)
        end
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
        local a = alpha or 1
        if tint then
            love.graphics.setColor(tint[1], tint[2], tint[3], a)
        else
            love.graphics.setColor(1, 1, 1, a)
        end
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
    local list_rect = g.list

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
    ui.print_centered("Crafting", list_rect.x + list_rect.w / 2, panel.y + TITLE_HEIGHT / 2)

    -- Recipe list background.
    love.graphics.setColor(0.08, 0.08, 0.10, 0.95)
    love.graphics.rectangle("fill", list_rect.x, list_rect.y, list_rect.w, list_rect.h, 6, 6)
    love.graphics.setColor(0.35, 0.32, 0.28)
    love.graphics.setLineWidth(1)
    love.graphics.rectangle("line", list_rect.x, list_rect.y, list_rect.w, list_rect.h, 6, 6)

    local slots = {}
    local hovered_name
    local hovered_recipe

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
                    slot_size - 6, 1, item.number)
            end
            if hovered and item and item.name then
                hovered_name = def and def.name or item.name
            end
        end
    end

    -- Recipe list on the right.
    local entries = crafting_ui.visible_recipes()
    local inner_h = list_rect.h - LIST_PADDING * 2
    local max_visible = math.max(1,
        math.floor((inner_h + RECIPE_ROW_GAP) / (RECIPE_ROW_HEIGHT + RECIPE_ROW_GAP)))
    local max_scroll = math.max(0, #entries - max_visible)
    crafting_ui.scroll = math.max(0, math.min(max_scroll, crafting_ui.scroll))

    local rows = {}
    local row_w = list_rect.w - LIST_PADDING * 2
    local first = crafting_ui.scroll + 1
    local last = math.min(#entries, crafting_ui.scroll + max_visible)

    for index = first, last do
        local entry = entries[index]
        local recipe = entry.recipe
        local state = entry.state
        local slot_index = index - first
        local row_x = list_rect.x + LIST_PADDING
        local row_y = list_rect.y + LIST_PADDING
            + slot_index * (RECIPE_ROW_HEIGHT + RECIPE_ROW_GAP)
        local row = {
            x = row_x, y = row_y, w = row_w, h = RECIPE_ROW_HEIGHT,
            recipe = recipe, state = state,
        }
        rows[#rows + 1] = row

        local hovered = screen.mouse.x >= row.x and screen.mouse.x <= row.x + row.w
            and screen.mouse.y >= row.y and screen.mouse.y <= row.y + row.h
        local alpha = state.can_craft and 1 or 0.42

        -- Row background: normal when craftable, greyed when missing items.
        if state.can_craft then
            love.graphics.setColor(0.22, 0.19, 0.15, 0.98)
        else
            love.graphics.setColor(0.14, 0.14, 0.15, 0.95)
        end
        love.graphics.rectangle("fill", row.x, row.y, row.w, row.h, 6, 6)

        if hovered then
            if state.can_craft then
                love.graphics.setColor(1, 0.9, 0.2)
            else
                love.graphics.setColor(0.55, 0.55, 0.55)
            end
            love.graphics.setLineWidth(2)
        else
            love.graphics.setColor(0.42, 0.36, 0.28)
            love.graphics.setLineWidth(1)
        end
        love.graphics.rectangle("line", row.x, row.y, row.w, row.h, 6, 6)

        -- Result icon and label.
        local result_def = items[recipe.result]
        local result_tint = state.can_craft and nil or { 0.72, 0.72, 0.72 }
        draw_item(result_def, row.x + 22, row.y + row.h / 2, 28, alpha,
            recipe.count or 1, result_tint)

        local font = love.graphics.getFont()
        local label = display_name(recipe.result)
        if state.can_craft then
            love.graphics.setColor(1, 1, 1, 1)
        else
            love.graphics.setColor(0.58, 0.58, 0.58, 1)
        end
        love.graphics.print(label, row.x + 42,
            row.y + row.h / 2 - font:getHeight() / 2)

        -- Ingredient icons aligned to the right edge of the row.
        local ingredients = crafting.ingredients(recipe)
        local ing_spacing = 26
        local ing_start = row.x + row.w - 12 - (#ingredients - 1) * ing_spacing
        for ing_index, ingredient in ipairs(ingredients) do
            local ix = ing_start + (ing_index - 1) * ing_spacing
            local missing
            for _, miss in ipairs(state.missing) do
                if miss.name == ingredient.name then missing = miss; break end
            end
            local ing_alpha = missing and 0.32 or alpha
            local ing_tint = missing and { 0.75, 0.75, 0.75 } or nil
            draw_item(items[ingredient.name], ix, row.y + row.h / 2 - 4,
                20, ing_alpha, ingredient.count, ing_tint)
        end

        if hovered then
            hovered_recipe = entry
            if state.can_craft then
                hovered_name = nil
            end
        end
    end

    -- Footer: hovered details, otherwise a short hint.
    local footer_y = panel.y + panel.h - LABEL_HEIGHT / 2 - PADDING / 2
    love.graphics.setColor(1, 1, 1)
    if hovered_recipe then
        local recipe = hovered_recipe.recipe
        local parts = {}
        for _, ingredient in ipairs(crafting.ingredients(recipe)) do
            parts[#parts + 1] = display_name(ingredient.name) .. " x" .. ingredient.count
        end
        local text = display_name(recipe.result)
            .. "  <-  " .. table.concat(parts, " + ")
        if not hovered_recipe.state.can_craft then
            local missing_parts = {}
            for _, miss in ipairs(hovered_recipe.state.missing) do
                missing_parts[#missing_parts + 1] = display_name(miss.name)
                    .. " (" .. miss.have .. "/" .. miss.need .. ")"
            end
            text = text .. "   Missing: " .. table.concat(missing_parts, ", ")
        end
        ui.print_centered(text, panel.x + panel.w / 2, footer_y)
    elseif hovered_name then
        ui.print_centered(hovered_name, panel.x + panel.w / 2, footer_y)
    elseif #entries == 0 then
        ui.print_centered("No recipes available with your current items.",
            panel.x + panel.w / 2, footer_y)
    else
        ui.print_centered("Click a recipe to craft.",
            panel.x + panel.w / 2, footer_y)
    end

    love.graphics.setColor(1, 1, 1)
    local layout = g
    layout.slots = slots
    layout.rows = rows
    layout.max_scroll = max_scroll
    crafting_ui.layout = layout
end

return crafting_ui
