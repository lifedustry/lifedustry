--[[
    hotbar.lua — bottom hotbar: drawing, item selection and item usage.

    Owns three LÖVE callbacks installed from hotbar.update():
      * love.keypressed  -> number keys select a slot, e toggles the inventory,
                            c toggles crafting, a drops the selected item
                            (Ctrl+a drops the stack), r rotates the held block
      * love.wheelmoved  -> mouse wheel cycles through non-empty slots
      * love.mousepressed-> left click uses / consumes the selected item

    Every callback returns early while a command is being typed, so typing text
    never selects a slot or uses an item.
]]

local assets = require("engine.assets")
local items = require("src.data.items")
local screen = require("engine.screen")
local inventory = require("engine.inventory")
local itemType = require("src.data.itemType")
local gui = require("engine.gui")
local blocks = require("src.data.blocks")
local map = require("src.core.map")
local keys = require("src.data.keys")
local inventory_ui = require("src.ui.hud.inventory_ui")
local crafting_ui = require("src.ui.hud.crafting_ui")
local item_drop = require("src.core.item_drop")
local hotbar = {}

--- True while Ctrl is held (drop the whole selected stack).
local function ctrl_down()
    return love.keyboard and love.keyboard.isDown
        and (love.keyboard.isDown("lctrl") or love.keyboard.isDown("rctrl"))
end

--- Draws the held item preview at the mouse cursor.
local function draw_held_preview()
    local item = inventory.list[inventory.selected]
    local def = item and item.name and items[item.name]
    if not (item and item.name and def and def.texture) then return end

    local block = blocks[item.name]
    local rot = ((block and block.rotatable) and map.place_rotation or 0) * math.pi / 2
    local s = assets.scale(def.texture, 64)
    love.graphics.draw(def.texture, screen.mouse.x, screen.mouse.y, rot, s, s,
        def.texture:getWidth() / 2, def.texture:getHeight() / 2)
end

--- Draws the hotbar background, the item icons, the selection frame and the
--- rotated preview of the held block under the mouse cursor.
function hotbar.draw()
    love.graphics.draw(assets.textures.inventory, screen.pct_x(50), screen.height - 20,
        0, 1, 1,
        assets.textures.inventory:getWidth() / 2, assets.textures.inventory:getHeight())

    if not inventory_ui.is_open and not crafting_ui.is_open then
        draw_held_preview()
    end

    local hotbar_items = math.min(#inventory.list, 10) -- only the first 10 slots
    for i = 1, hotbar_items do
        local item = inventory.list[i]
        local def = item and item.name and items[item.name]
        if item and item.name and def and def.texture then
            local slot_size = 64
            local s = assets.scale(def.texture, slot_size) -- same visual size for all icons

            -- Icon inside its slot.
            love.graphics.draw(def.texture,
                screen.pct_x(50) - ((assets.textures.inventory:getWidth() / 2)) + (i * 64) - 64,
                (screen.height - 20) - assets.textures.inventory:getHeight(), 0, s, s)

            -- Selection frame around the active slot.
            if i == inventory.selected then
                love.graphics.setColor(1, 1, 1)
                love.graphics.setColor(1, 1, 0)
                love.graphics.setLineWidth(4)
                love.graphics.rectangle("line",
                    ((screen.pct_x(50) - assets.textures.inventory:getWidth() / 2) + i * 64) - 64,
                    (screen.height - 20) - assets.textures.inventory:getHeight(),
                    64, 64, 10, 10, 30)
                love.graphics.setColor(1, 1, 1)
            end

            -- Stack count, hidden for 1 (and for negative "infinite" stacks).
            if inventory.list[i].number > 1 then
                love.graphics.print(tostring(inventory.list[i].number),
                    screen.pct_x(50) - ((assets.textures.inventory:getWidth() / 2)) + (i * 64) - 12,
                    (screen.height - 20) - assets.textures.inventory:getHeight())
            end
        end
    end
end

--- Installs the hotbar's input callbacks. Called once per frame by the HUD.
---@param dt number seconds since the previous frame (unused)
function hotbar.update(dt)
    function love.keypressed(key) -- item selection with the number keys
        if gui.is_typing() then return end

        -- e: toggle the full inventory panel.
        if key == keys.inventory.toggle then
            inventory_ui.toggle()
            if inventory_ui.is_open then crafting_ui.hide() end
            return
        end
        -- c: toggle the 2D crafting table.
        if key == keys.crafting.toggle then
            crafting_ui.toggle()
            if crafting_ui.is_open then inventory_ui.hide() end
            return
        end
        if crafting_ui.is_open then
            if key == "escape" then crafting_ui.hide() end
            return
        end
        if inventory_ui.is_open then
            if key == "escape" then inventory_ui.hide() end
            return
        end

        -- a: drop the selected item (Ctrl+a: drop the whole stack).
        if key == keys.inventory.drop then
            item_drop.drop_selected(ctrl_down())
            return
        end

        -- r: rotate the next placement (rotatable blocks, e.g. the conveyor).
        if key == keys.inventory.rotate then
            local selected = inventory.list[inventory.selected]
            local block = selected and selected.name and blocks[selected.name]
            if block and block.rotatable then
                map.place_rotation = (map.place_rotation - 1) % 4
            end
            return
        end

        key = tonumber(key)
        if key then
            if key == 0 then
                inventory.selected = 10 -- "0" selects the tenth slot
            end
            inventory.selected = key
        end
    end

    function love.wheelmoved(x, y) -- item selection with the mouse wheel
        if gui.is_typing() then return end
        if crafting_ui.is_open then
            crafting_ui.wheelmoved(y)
            return
        end
        if inventory_ui.is_open then return end

        if y > 0 then
            -- Scroll up: skip empty slots onwards, wrapping around at the end.
            if inventory.selected < #inventory.list then
                while inventory.list[inventory.selected + 1] and not inventory.list[inventory.selected + 1].name do
                    inventory.selected = inventory.selected + 1
                end
                inventory.selected = inventory.selected + 1
            else
                inventory.selected = 1
            end
        end

        if y < 0 then
            -- Scroll down: skip empty slots backwards, wrapping at the start.
            if inventory.selected > 1 then
                while inventory.list[inventory.selected - 1] and not inventory.list[inventory.selected - 1].name do
                    inventory.selected = inventory.selected - 1
                end
                inventory.selected = inventory.selected - 1
            else
                inventory.selected = #inventory.list
            end
        end
    end

    function love.mousepressed(x, y, button, istouch, presses) -- use an item on click
        if gui.is_typing() then return end -- no item usage while typing a command
        if inventory_ui.is_open then
            inventory_ui.mousepressed(x, y, button)
            return
        end
        if crafting_ui.is_open then
            crafting_ui.mousepressed(x, y, button)
            return
        end
        if button == 1 then
            local usedItem = inventory.list[inventory.selected]
            -- Empty slot, or item missing from items.lua: nothing to do
            -- (this guard also prevents indexing items[nil]).
            local def = usedItem and usedItem.name and items[usedItem.name]
            if not def then
                -- Empty hand: click a mature crop to harvest it by hand.
                local camera = require("src.core.camera")
                local world_x = (screen.mouse.x - screen.width / 2) / camera.zoom + camera.x
                local world_y = (screen.mouse.y - screen.height / 2) / camera.zoom + camera.y
                local ix = math.floor(world_x / 64)
                local iy = math.floor(world_y / 64)
                if not map.harvest_crop(ix, iy) then
                    map.harvest_prop(ix, iy)
                end
                return
            end

            local type = def.type
            local consumed = true
            if type then
                if type == "custom" then
                    -- Custom items carry their own onUse(x, y).
                    if def.onUse then
                        consumed = def.onUse(screen.mouse.x, screen.mouse.y) ~= false
                    else
                        print("no custom script for custom type in src/data/items for the item " .. usedItem.name)
                    end
                else
                    -- Shared behaviour, dispatched by item type.
                    if itemType[type] then
                        consumed = itemType[type].onUse(usedItem.name) ~= false
                    else
                        print("this type of item doesnt exist look in src/data/itemsTypes -->" .. type)
                    end
                end
            else
                print("no type of item def in src/data/items on " .. usedItem.name)
            end

            -- Consumables lose one unit; an emptied stack becomes an empty slot.
            if def.isConsumable and consumed then
                usedItem.number = (usedItem.number or 0) - 1
                if usedItem.number == 0 then
                    inventory.list[inventory.selected] = {}
                end
            end
        end
    end

    function love.mousereleased(x, y, button)
        if gui.is_typing() then return end
        if inventory_ui.is_open then
            inventory_ui.mousereleased(x, y, button)
        elseif crafting_ui.is_open then
            crafting_ui.mousereleased(x, y, button)
        end
    end
end

return hotbar
