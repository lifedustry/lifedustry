--[[
    locales.lua — tiny localisation loader.

    Detects the system language from the OS locale (e.g. "fr_FR" -> "fr") and
    loads the matching table from src/data/locales/<code>.lua. Strings are then
    read through `locales.texts.<key>`.

    NOTE: `locales` is intentionally a global (not a local module table) because
    engine/util.lua reads it without requiring it.
]]
locales = {} -- public

-- Ask the OS for its locale; keep only the language part ("fr_FR.UTF-8" -> "fr").
locales.lang = select(2, pcall(os.setlocale, "", "all"))
locales.lang = locales.lang:match("([a-z]+)") or "en"

--- Loads the translations for `languageCode` into locales.texts.
---@param languageCode string e.g. "en", "fr"
function locales.load(languageCode)
    locales.texts = require("src.data.locales." .. languageCode)
end

return locales
