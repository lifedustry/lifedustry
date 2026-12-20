--[[
    crops.lua — farmable crops planted with seeds and harvested when ripe.

    Each crop defines:
      * name        — display name
      * seed        — item key consumed to plant the crop (also dropped on harvest)
      * produce     — item key harvested from a mature plant
      * stages      — prop block keys for each growth stage, last one mature
      * stage_times — seconds spent in each stage before growing to the next
                      (defaults to `stage_time` when omitted)
      * soil        — allowed ground block keys (defaults to { grass = true })
      * yield_min / yield_max   — produce drop range on harvest
      * seed_min  / seed_max    — seed drop range on harvest

    Stage props are created automatically in src/data/blocks.lua from `stages`.
]]

local crops = {}

crops.wheat = {
    name = "Wheat",
    seed = "wheat_seeds",
    produce = "wheat",
    stages = {
        "wheat_stage1",
        "wheat_stage2",
        "wheat_stage3",
        "wheat_stage4",
    },
    stage_times = { 5, 6, 8 },
    soil = { grass = true },
    yield_min = 2,
    yield_max = 4,
    seed_min = 1,
    seed_max = 2,
}

crops.turnip = {
    name = "Turnip",
    seed = "turnip_seeds",
    produce = "turnip",
    stages = {
        "turnip_stage1",
        "turnip_stage2",
        "turnip_stage3",
        "turnip_stage4",
    },
    stage_times = { 5, 6, 7 },
    soil = { grass = true },
    yield_min = 1,
    yield_max = 2,
    seed_min = 1,
    seed_max = 2,
}

return crops
