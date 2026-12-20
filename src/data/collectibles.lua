--[[
    collectibles.lua — naturally generated wildflowers.

    Five wildflower variants grow in the meadow. They are cut with a tool
    (`hp` + `drops`, like trees) and yield their matching item when broken.
    A matching placeable item is generated for every prop in src/data/items.lua
    and the block itself in src/data/blocks.lua. Biomes append one generation
    rule per family in src/data/biomes.lua.
]]

local collectibles = {}

--- Ordered family list (wildflower variants only).
collectibles.families = {
    {
        id = "wildflowers", biome = "meadow", mode = "break", shape = "flower",
        scale = 0.55, hp = 10, drops = { min = 1, max = 1 },
        variants = {
            { "daisy", "Daisy" },
            { "buttercup", "Buttercup" },
            { "violet", "Violet" },
            { "poppy", "Poppy" },
            { "bluebell", "Bluebell" },
        },
    },
}

--- Flat ordered list of all collectible entries.
collectibles.list = {}

--- Lookup table keyed by prop/item key.
collectibles.by_key = {}

for _, family in ipairs(collectibles.families) do
    for variant_index, variant in ipairs(family.variants) do
        local key, display_name = variant[1], variant[2]
        local entry = {
            key = key,
            name = display_name,
            family = family.id,
            family_index = variant_index,
            biome = family.biome,
            mode = family.mode,
            shape = family.shape,
            scale = family.scale,
            above_player = family.above_player,
            collectible = true,
        }
        if family.mode == "pickup" then
            entry.pickup = key
            entry.pickup_min = family.pickup_min or 1
            entry.pickup_max = family.pickup_max or entry.pickup_min
        elseif family.mode == "harvest" then
            entry.harvest = true
            entry.drops = {
                {
                    item = key,
                    min = family.drops and family.drops.min or 1,
                    max = family.drops and family.drops.max or 1,
                },
            }
        elseif family.mode == "break" then
            entry.hp = family.hp or 20
            entry.drops = {
                {
                    item = key,
                    min = family.drops and family.drops.min or 1,
                    max = family.drops and family.drops.max or 1,
                },
            }
        end
        collectibles.list[#collectibles.list + 1] = entry
        collectibles.by_key[key] = entry
    end
end

collectibles.count = #collectibles.list

return collectibles
