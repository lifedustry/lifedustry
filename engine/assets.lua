--[[
    assets.lua — central texture and audio registry.

    assets.textures holds images in two shapes at once:
      * flat keys    — assets.textures.grass, assets.textures.player, ...
      * folder nodes — assets.textures.block.grass, assets.textures.ui.button, ...
    This makes it possible to look images up by short name from anywhere.

    assets.audios holds sound effects (sfx) and music.
]]

---@class Assets
---@field textures AssetTextures
local assets = {}

---@class AssetTextures
---@field block         table<string, love.Image>
---@field ui            table<string, love.Image>
---@field item          table<string, love.Image>
---@field player        love.Image
---@field splash_screen love.Image

-- Top-level tables, filled in by preload() and load().
assets.audios = { sfx = {}, music = {} }
assets.textures = { block = {}, ui = {}, item = {} }

--- Scale factor that makes a texture fit inside a `size`-pixel square.
--- Keeps images of different resolutions visually uniform (map, inventory,
--- cursor, ...).
---@param texture love.Image
---@param size number target size in pixels
---@return number
function assets.scale(texture, size)
    return size / math.max(texture:getWidth(), texture:getHeight())
end

--- Loads the minimal assets needed for the loading screen.
--- Called once before the loading scene runs.
function assets.preload()
    print("assets: preloading")
    love.graphics.setDefaultFilter("nearest", "nearest")
    assets.textures.ui.logo = love.graphics.newImage("assets/textures/ui/logo.png")
end

--- Loads all remaining game assets.
--- Called from the loading scene before switching to the main menu.
function assets.load()
    local items = require("src.data.items")
    local blocks = require("src.data.blocks")
    print("assets: loading")
    love.graphics.setDefaultFilter("nearest", "nearest")

    -- Blocks and their matching inventory items share the same textures.
    blocks.grass.texture, items.grass.texture = love.graphics.newImage("assets/textures/block/grass.png", {mipmaps = true}), love.graphics.newImage("assets/textures/block/grass.png", {mipmaps = true})
    blocks.stone.texture, items.stone.texture = love.graphics.newImage("assets/textures/block/stone.png", {mipmaps = true}), love.graphics.newImage("assets/textures/block/stone.png", {mipmaps = true})
    blocks.sand.texture, items.sand.texture = love.graphics.newImage("assets/textures/block/sand.png", {mipmaps = true}), love.graphics.newImage("assets/textures/block/sand.png", {mipmaps = true})
    blocks.water.texture, items.water.texture = love.graphics.newImage("assets/textures/block/water.png", {mipmaps = true}), love.graphics.newImage("assets/textures/block/water.png", {mipmaps = true})
    blocks.snow.texture, items.snow.texture = love.graphics.newImage("assets/textures/block/snow.png", {mipmaps = true}), love.graphics.newImage("assets/textures/block/snow.png", {mipmaps = true})
    blocks.convoyor.texture, items.convoyor.texture = love.graphics.newImage("assets/textures/block/convoyor.png", {mipmaps = true}), love.graphics.newImage("assets/textures/block/convoyor.png", {mipmaps = true})
    blocks.cactus_block.texture, items.cactus_block.texture = love.graphics.newImage("assets/textures/block/cactus_block.png", {mipmaps = true}), love.graphics.newImage("assets/textures/block/cactus_block.png", {mipmaps = true})
    blocks.cactus_floor.texture, items.cactus_floor.texture = love.graphics.newImage("assets/textures/block/cactus_floor.png", {mipmaps = true}), love.graphics.newImage("assets/textures/block/cactus_floor.png", {mipmaps = true})
    blocks.cactus.texture, items.cactus.texture = love.graphics.newImage("assets/textures/prop/cactus.png", {mipmaps = true}), love.graphics.newImage("assets/textures/item/cactus.png", {mipmaps = true})
    --assets.textures.splash_screen = love.graphics.newImage("assets/textures/splash_screen.png", {mipmaps = true})
    --assets.textures.player = love.graphics.newImage("assets/textures/player.png", {mipmaps = true})
    --assets.textures.bg = love.graphics.newImage("assets/textures/bg.png", {mipmaps = true})

    -- Entity sprites, looked up by mob type.
    assets.textures.god = love.graphics.newImage("assets/textures/entity/god.png", {mipmaps = true})
    assets.textures.chicken = love.graphics.newImage("assets/textures/entity/chicken.png", {mipmaps = true})
    assets.textures.fish = love.graphics.newImage("assets/textures/entity/fish.png", {mipmaps = true})
    assets.textures.ball = love.graphics.newImage("assets/textures/entity/ball.png", {mipmaps = true})
    assets.textures.snowman = love.graphics.newImage("assets/textures/entity/snowman.png", {mipmaps = true})
    assets.textures.snowball = love.graphics.newImage("assets/textures/entity/snowball.png", {mipmaps = true})

    -- UI.
    assets.textures.inventory = love.graphics.newImage("assets/textures/ui/inventory.png", {mipmaps = true})

    -- Item icons.
    items.apple.texture = love.graphics.newImage("assets/textures/item/apple.png", {mipmaps = true})
    items.stone.texture = love.graphics.newImage("assets/textures/block/stone.png", {mipmaps = true})
    items.rock.texture = love.graphics.newImage("assets/textures/entity/god.png", {mipmaps = true})
    items.mushroom.texture = love.graphics.newImage("assets/textures/item/mushroom.png", {mipmaps = true})
    items.turnip.texture = love.graphics.newImage("assets/textures/item/turnip.png", {mipmaps = true})
    items.slingshot.texture = love.graphics.newImage("assets/textures/item/slingshot.png", {mipmaps = true})
    items.pumpkin.texture = love.graphics.newImage("assets/textures/item/pumpkin.png", {mipmaps = true})
    items.snowflake.texture = love.graphics.newImage("assets/textures/item/snowflake.png", {mipmaps = true})
    items.sword.texture = love.graphics.newImage("assets/textures/item/sword.png", {mipmaps = true})

    -- UI textures and sounds.
    assets.textures.ui.button = love.graphics.newImage("assets/textures/ui/button.png", { mipmaps = true })
    assets.textures.ui.annoying_cat = love.graphics.newImage("assets/textures/ui/annoying_cat.jpg", { mipmaps = true })
    assets.audios.sfx.bell = love.audio.newSource("assets/audios/sfx/bell.wav", "static")
    assets.audios.sfx.swing = love.audio.newSource("assets/audios/sfx/swing.wav", "static")
    assets.audios.sfx.click = love.audio.newSource("assets/audios/sfx/click.ogg", "static")
    assets.audios.music.menu = love.audio.newSource("assets/audios/music/menu.wav", "stream")
    -- One looping track per biome. Each .mid is parsed and synthesized at
    -- runtime by engine/audio/midi_source.lua with the bundled SF3 soundfont;
    -- the pre-rendered .ogg files remain as a fallback if a MIDI cannot be
    -- rendered.
    local biomes = require("src.data.biomes")
    local midi_source = require("engine.audio.midi_source")
    for _, biome in ipairs(biomes) do
        local key = biome.music
        if key and not assets.audios.music[key] then
            local source
            if biome.music_file then
                local ok
                ok, source = pcall(midi_source.load, biome.music_file)
                if not ok then
                    print("assets: MIDI render failed for " .. key .. ": " .. tostring(source))
                    source = nil
                end
            end
            if source then
                assets.audios.music[key] = source
            else
                local ok, fallback = pcall(love.audio.newSource,
                    "assets/audios/music/" .. key .. ".ogg", "stream")
                if ok then
                    assets.audios.music[key] = fallback
                else
                    print("assets: no music available for " .. key .. ": " .. tostring(fallback))
                end
            end
        end
    end
    assets.audios.sfx.crunch = love.audio.newSource("assets/audios/sfx/crunch.wav", "static")
    assets.audios.sfx.hit = love.audio.newSource("assets/audios/sfx/hit.wav", "static")

    -- Recursively load every image under assets/textures/ (subfolders
    -- included) and register it both flat (assets.textures.grass) and by
    -- folder (assets.textures.block.grass, assets.textures.ui.button, ...).
    local loaded = 0

    --- Recursively walks `path`, filling `node` with the images found.
    local function load_textures(path, node)
        for _, file in ipairs(love.filesystem.getDirectoryItems(path)) do
            local full = path .. "/" .. file
            local info = love.filesystem.getInfo(full)

            if info and info.type == "directory" then
                -- Mirror the folder structure in the texture table.
                node[file] = node[file] or {}
                load_textures(full, node[file])
            elseif info and info.type == "file" then
                local name, ext = file:match("^(.*)%.(%w+)$")
                ext = ext and ext:lower()

                if name and (ext == "png" or ext == "jpg" or ext == "jpeg") then
                    -- Keep one image per folder node so identical basenames in
                    -- item/ and prop/ resolve to their own artwork.
                    local image = node[name]
                        or love.graphics.newImage(full, {mipmaps = true})

                    node[name] = image
                    assets.textures[name] = assets.textures[name] or image
                    loaded = loaded + 1
                end
            end
        end
    end

    load_textures("assets/textures", assets.textures)
    print("assets: " .. loaded .. " images found in assets/textures")

    -- Safety net: an item/block without a texture must not crash the HUD.
    local item_textures = assets.textures.item or {}
    local prop_textures = assets.textures.prop or {}
    local block_textures = assets.textures.block or {}
    for name, item in pairs(items) do
        item.texture = item.texture or item_textures[name]
            or assets.textures[name] or assets.textures.god
    end
    for name, block in pairs(blocks) do
        local layered = (block.layer == "prop" and prop_textures[name])
            or block_textures[name] or prop_textures[name]
        block.texture = block.texture or layered or assets.textures[name]
            or (items[name] and items[name].texture)
    end

    print("ended loading all assets")
end

return assets
