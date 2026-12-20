--[[
    constructions.lua — buildable structures (walls, ramps, ...).

    Each entry becomes, automatically:
      * a prop block in src/data/blocks.lua (placed on top of the ground,
        never replacing it)
      * a finite placeable item in src/data/items.lua
    Its texture is assets/textures/prop/<key>.png (also used as the item icon).

    Fields:
      * key        — block/item key (also the texture file name)
      * name       — display name
      * shape      — collision shape from src/core/collision.lua:
                       "solid" (full block) or "ramp" (slope, rotatable)
      * height     — surface height in levels (1 = one wooden block)
      * rotatable  — can be rotated before placement (a key). A ramp with
                     rotation 0 climbs towards the top of the screen.
      * hp         — damage needed to break it (sword / rock hits)
      * drops      — rewards when broken (defaults to the construction itself)
      * shadow     — false to skip the drop shadow cast on the ground

    Adding a construction: add an entry here, drop its 64x64 texture in
    assets/textures/prop/, and (optionally) add a recipe in crafting.lua.
    New collision shapes go in collision.shapes.
]]

local constructions = {}

constructions.list = {
    -- Plank crate: fully solid, blocks every mover standing on the ground.
    -- Line several up to build walls; reachable from above with a ramp.
    {
        key = "wood_block",
        name = "Wooden Block",
        shape = "solid",
        height = 1,
        hp = 40,
    },
    -- Logs lashed together with vines: climbs one level along its slope;
    -- its sides block once the ramp is higher than a small step.
    {
        key = "wood_ramp",
        name = "Vine Ramp",
        shape = "ramp",
        height = 1,
        rotatable = true,
        hp = 30,
    },
}

--- Lookup by key.
constructions.by_key = {}
for _, entry in ipairs(constructions.list) do
    constructions.by_key[entry.key] = entry
end

return constructions
