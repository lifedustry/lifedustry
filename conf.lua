--[[
    conf.lua — LÖVE window/engine configuration.

    Called by LÖVE before love.load(). Defines the window title, size, minimum
    size, icon, console, resizing and VSync.
]]
function love.conf(t)
	t.window.title = "Lifedustry" -- main window title
  t.window.icon = "/assets/textures/player.png" -- window icon
	t.window.width = 640
  t.window.height = 480
  t.window.minwidth = 640 -- minimum window width
  t.window.minheight = 480 -- minimum window height
  t.console = true -- open a console for prints
  t.window.resizable = true -- allow resizing the window
  t.window.vsync = 1 -- VSync
end
