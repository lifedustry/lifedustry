# Source layout

```
src/
├── core/            # Engine-coupled runtime code
│   ├── camera.lua
│   ├── event.lua
│   ├── map.lua
│   ├── player.lua
│   ├── time.lua
│   └── scenes/      # Scenes auto-discovered by engine/scene_manager.lua
├── data/            # Static game data (items, blocks, entities, locales, …)
├── net/             # Multiplayer client and server
├── system/          # Launch arguments and developer tools
└── ui/              # UI code
    └── hud/         # HUD: hud.lua, hotbar.lua, hpbar.lua
```

The `engine/` submodule declares some paths itself. Keep these locations stable:

- `src/core/camera.lua`, `src/core/player.lua`, `src/core/time.lua`
- `src/core/scenes/`
- `src/data/items.lua`, `src/data/blocks.lua`, `src/data/entities.lua`
- `src/data/locales/<lang>.lua`

# Scenes

In Lifedustry, game states (main menu, game world, settings, …) are called **scenes**. The `engine/scene_manager.lua` module discovers and switches between them.

A scene is a Lua module returning a table with `load()`, `update(dt)` and `draw()` functions:

```lua
local my_great_scene = {}

function my_great_scene.load()
    print("My Great Scene is loading!")
end

function my_great_scene.update(dt)
    -- game logic
end

function my_great_scene.draw()
    love.graphics.print("Welcome to My Great Scene!", 400, 300)
end

return my_great_scene
```

## Where to put it

Create the file in one of the scanned folders:

- `src/core/scenes/pre/`
- `src/core/scenes/menu/`
- `src/core/scenes/game/`
- `src/core/scenes/` (root, for test/dev scenes)

The filename becomes the scene name. `src/core/scenes/menu/play.lua` is the scene `play`.

No manual registration is needed: `scene_manager` scans these folders on load.

## Test it

```bash
love ./ --scene my_great_scene
```
