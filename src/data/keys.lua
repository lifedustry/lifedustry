--[[
    keys.lua — central key bindings.

    NOTE: this is intentionally a global, because several modules read it
    without requiring it. The layout is AZERTY-friendly (z/q/s/d).
]]
keys = {camera = {}, player = {}, dev = {}, inventory = {}, crafting = {}}

-- Player movement.
keys.player.up = "z"
keys.player.left = "q"
keys.player.down = "s"
keys.player.right = "d"

-- Open/close the full inventory panel.
keys.inventory.toggle = "e"

-- Drop the selected hotbar item (Ctrl held: drop the whole stack).
keys.inventory.drop = "a"

-- Rotate the selected placeable block (conveyor, ramp, ...).
keys.inventory.rotate = "r"

-- Open/close the 2D crafting table.
keys.crafting.toggle = "c"

-- Camera zoom.
keys.camera.zoomin = "i"
keys.camera.zoomout = "o"

-- Dev-only shortcuts.
keys.dev.farland = "f"   -- teleport to the far lands
keys.dev.restart = "r"   -- restart the game
keys.dev.speed = "lshift" -- hold to run faster

return keys
