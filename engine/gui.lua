--[[
    gui.lua — tiny immediate-mode-ish GUI layer (inputs and buttons).

    Storage model:
      * gui.list[id]   — the widget itself, keyed by a unique id
      * gui.order      — ids in insertion order, needed because Lua tables have
                         no order: this defines draw order and click priority
                         (last added = on top).

    Only one text input can capture the keyboard at a time (gui.selected_id).
    While an input is selected, gui.is_typing() is true, which lets the rest of
    the game disable movement, hotkeys, etc.
]]

local ui = require("engine.ui")
local screen = require("engine.screen")
local assets = require("engine.assets")
local M = require("engine.math")

local gui = {}

-- gui.list[id] = widget
-- One id = one entry: adding the same id again overwrites the previous widget.
gui.list = {}

-- gui.order = ids in insertion order.
-- Required because Lua dictionaries are unordered; this keeps both the draw
-- order and the click priority (last added = on top).
gui.order = {}

-- Id of the input currently capturing the keyboard (at most one).
gui.selected_id = nil

local auto_id = 0
local frame = {} -- reusable buffer, so we do not allocate every frame

--- Generates a unique id for widgets added without one.
local function new_id()
	auto_id = auto_id + 1
	return "__auto_" .. auto_id
end

--- Computes a widget rectangle in screen pixels (centre-based x/y in percent).
---@return number x, number y, number w, number h
local function rect(v)
	local w = v.width or v.w or 0
	local h = v.height or v.h or 0
	return screen.pct_x(v.x) - w / 2, screen.pct_y(v.y) - h / 2, w, h
end

--- True when the mouse is inside the widget's rectangle.
local function hovered(v)
	local x, y, w, h = rect(v)
	return screen.mouse.x > x and screen.mouse.x < x + w
		and screen.mouse.y > y and screen.mouse.y < y + h
end

--- Returns the live widgets in insertion order, plus their count.
--- Reuses `frame` to avoid allocating a new table on every call.
local function widgets()
	for i = #frame, 1, -1 do frame[i] = nil end

	local n = 0
	for i = 1, #gui.order do
		local v = gui.list[gui.order[i]]
		if v then
			n = n + 1
			frame[n] = v
		end
	end

	return frame, n
end

--- Adds (or replaces) a widget. Returns its id.
---@param args table widget fields (type, id, x, y, w, h, text, callback, ...)
---@return string id
function gui.add(args)
	local v = {}

	-- Shallow copy: the caller keeps ownership of its own table.
	for k, value in pairs(args) do
		v[k] = value
	end

	if v.id == nil then
		v.id = new_id() -- anonymous widget: generate an id
	end

	-- New id -> append to the order; existing id -> simply overwrite.
	if gui.list[v.id] == nil then
		gui.order[#gui.order + 1] = v.id
	end
	gui.list[v.id] = v

	-- Honour a widget requesting focus at creation time.
	if v.selected then
		gui.select(v.id)
	elseif gui.selected_id == v.id then
		gui.unselect()
	end

	return v.id
end

--- Removes every widget and releases keyboard focus.
function gui.reset()
	gui.list = {}
	gui.order = {}
	gui.unselect()
end

--- Returns the full widget table (or nil).
function gui.widget(id)
	return gui.list[id]
end

--- True when a widget with this id exists.
function gui.exists(id)
	return gui.list[id] ~= nil
end

--- True when a text field (e.g. the command line) captures the keyboard.
--- Scenes use it to avoid triggering actions while the user is typing.
function gui.is_typing()
	return gui.selected_id ~= nil
end

--- Reads a widget field: gui.get("command", "text").
function gui.get(id, value)
	local v = gui.list[id]
	if v == nil then return nil end
	if value == nil then return v end
	return v[value]
end

--- Writes a widget field: gui.edit("command", "text", "new value").
function gui.edit(id, value, key)
	local v = gui.list[id]
	if v == nil then return false end
	v[value] = key
	return true
end

--- Removes a widget and its order entry. Returns false if it did not exist.
function gui.delete(id)
	if gui.list[id] == nil then return false end

	if gui.selected_id == id then
		gui.unselect()
	end

	gui.list[id] = nil

	-- Remove the id from the order array.
	for i = #gui.order, 1, -1 do
		if gui.order[i] == id then
			table.remove(gui.order, i)
		end
	end

	return true
end

--- Number of registered widgets.
function gui.count()
	return #gui.order
end

-- Keyboard handlers are re-installed on every update, because other modules
-- also overwrite love.keypressed; we keep the previous ones to restore them.
local prev = {}
local keyboard_installed = false

--- Installs the GUI keyboard handlers, remembering the scene handlers once.
local function install_keyboard()
	if not keyboard_installed then
		prev.keypressed = love.keypressed
		prev.textinput = love.textinput
		keyboard_installed = true
	end
	love.keypressed = gui.keypressed
	love.textinput = gui.textinput
end

--- Gives control back to the scene handlers (f11, hotbar, ...).
local function restore_keyboard()
	if not keyboard_installed then return end

	love.keypressed = prev.keypressed
	love.textinput = prev.textinput
	prev.keypressed, prev.textinput = nil, nil
	keyboard_installed = false
end

--- Focuses an input: releases the previous one and enables text input.
function gui.select(id)
	local v = gui.list[id]
	if v == nil then return false end

	-- Deselect the previously focused widget, if any.
	if gui.selected_id and gui.selected_id ~= id then
		local old = gui.list[gui.selected_id]
		if old then old.selected = false end
	end

	gui.selected_id = id
	v.selected = true

	love.keyboard.setTextInput(true)
	love.keyboard.setKeyRepeat(true)
	install_keyboard()

	return true
end

--- Releases keyboard focus and restores the scene handlers.
function gui.unselect()
	local v = gui.selected_id and gui.list[gui.selected_id]
	if v then v.selected = false end

	gui.selected_id = nil

	love.keyboard.setTextInput(false)
	love.keyboard.setKeyRepeat(false)
	restore_keyboard()
end

--- GUI key handler (installed from gui.update). Returns true if consumed.
function gui.keypressed(key)
	local v = gui.selected_id and gui.list[gui.selected_id]
	if v == nil or not v.selected then return false end

	if v.on_keypressed and v.on_keypressed(key) then
		return true
	end

	if key == "escape" or key == "return" or key == "kpenter" then
		-- Validate / cancel: drop focus, then run the widget callback.
		gui.unselect()
		if v.callback then v.callback() end
		return true
	elseif key == "v" and (love.keyboard.isDown("lctrl") or love.keyboard.isDown("rctrl")) then
		local text = love.system and love.system.getClipboardText and love.system.getClipboardText()
		if text and text ~= "" then
			v.text = (v.text or "") .. text:gsub("[\r\n]+", " ")
		end
		return true
	elseif key == "backspace" then
		-- Remove the last character.
		v.text = string.sub(v.text or "", 1, -2)
		return true
	end

	return false
end

--- Appends typed characters to the focused input.
function gui.textinput(t)
	local v = gui.selected_id and gui.list[gui.selected_id]
	if v == nil or not v.selected then return end
	v.text = (v.text or "") .. t
end

--- GUI mouse handler: focuses inputs, triggers buttons. Returns true if consumed.
function gui.mousereleased(_, _, button)
	if button ~= 1 then return false end

	local list, n = widgets()

	-- Iterate from last added to first: the topmost widget gets the click.
	for i = n, 1, -1 do
		local v = list[i]
		if gui.list[v.id] == v and hovered(v) then
			if v.type == "input" then
				gui.select(v.id)
			elseif v.type == "button" then
				if assets.audios and assets.audios.sfx and assets.audios.sfx.click then
					assets.audios.sfx.click:stop()
					assets.audios.sfx.click:play()
				end
				if v.callback then v.callback() end
			end
			return true
		end
	end

	return false
end

--- Per-frame update: hover animation, focus sync, handler installation.
function gui.update(dt)
	local list, n = widgets()

	for i = 1, n do
		local v = list[i]

		-- Smoothly animate the size towards the hovered/normal target.
		if gui.list[v.id] == v and v.type then
			if hovered(v) then
				local s = v.hover or 1
				v.width = M.lerp(v.width, v.w * s, 0.1)
				v.height = M.lerp(v.height, v.h * s, 0.1)
			else
				v.width = M.lerp(v.width, v.w, 0.1)
				v.height = M.lerp(v.height, v.h, 0.1)
			end
		end

		-- Widget flagged `selected` without going through gui.select.
		if v.selected and gui.selected_id ~= v.id then
			gui.select(v.id)
		end
	end

	-- Nobody else uses the mouse: GUI keeps the handler permanently.
	love.mousereleased = gui.mousereleased

	-- The keyboard is only hijacked while an input is active, so scenes keep
	-- their shortcuts (f11, hotbar, ...) the rest of the time.
	local sel = gui.selected_id and gui.list[gui.selected_id]
	if sel and sel.selected then
		install_keyboard()
	end
end

--- Draws every widget (button/input share the same 9-slice-ish background).
function gui.draw()
	local list, n = widgets()

	for i = 1, n do
		local v = list[i]

		if v.type == "button" or v.type == "input" then
			local x, y, w, h = rect(v)
			local texture = assets.textures.ui.button

			-- Dev outline, useful to debug hitboxes.
			if _G.DEV then love.graphics.rectangle("line", x, y, w, h) end

			-- Stretch the button texture to the widget rectangle.
			love.graphics.draw(texture, x, y, 0,
				w / texture:getWidth(), h / texture:getHeight())

			-- Render the label/value, scaled to the current (animated) size.
			if v.text then
				ui.print_centered(v.text, x + w / 2, y + h / 2, 0, w / v.w, h / v.h)
			end
		end
	end
end


return gui
