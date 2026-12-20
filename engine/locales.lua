--[[
    locales.lua — tiny localisation loader.

    Detects the system language from the OS locale (e.g. "fr_FR" -> "fr") and
    loads the matching table from src/data/locales/<code>.lua. Strings are then
    read through `locales.texts.<key>`.

    NOTE: `locales` is intentionally a global (not a local module table) because
    engine/util.lua reads it without requiring it.
]]
locales = {} -- public

-- Maps the many forms of a locale name to a short language code.
-- Windows locales look like "French_France.1252" / "English_United States.1252",
-- while Unix/LOVE use "fr_FR.UTF-8", "fr-FR" or just "fr".
local LANGUAGE_CODES = {
    en = "en", eng = "en", english = "en",
    fr = "fr", fra = "fr", fre = "fr", french = "fr", francais = "fr",
    de = "de", ger = "de", deu = "de", german = "de", deutsch = "de",
    es = "es", spa = "es", spanish = "es", espanol = "es",
    it = "it", ita = "it", italian = "it", italiano = "it",
    pt = "pt", por = "pt", portuguese = "pt", portugues = "pt",
    nl = "nl", dut = "nl", nld = "nl", dutch = "nl", nederlands = "nl",
    ru = "ru", rus = "ru", russian = "ru",
    pl = "pl", pol = "pl", polish = "pl",
    ja = "ja", jpn = "ja", japanese = "ja",
    zh = "zh", zho = "zh", chi = "zh", chinese = "zh",
    ko = "ko", kor = "ko", korean = "ko",
}

--- Converts any locale string ("French_France.1252", "fr_FR.UTF-8",
--- "fr-FR", "FR") to a short language code ("fr").
---@param raw any
---@return string|nil
local function language_code(raw)
    if raw == nil then return nil end
    raw = tostring(raw):match("^%s*(.-)%s*$")
    if raw == "" then return nil end
    local token = raw:lower():match("^([a-z]+)")
    if not token then return nil end
    return LANGUAGE_CODES[token] or token
end

--- True when src/data/locales/<code>.lua exists and loads correctly.
---@param code string|nil
---@return boolean
local function is_supported(code)
    if not code or code == "" then return false end
    local ok, texts = pcall(require, "src.data.locales." .. code)
    return ok and type(texts) == "table"
end

--- Returns candidate locale strings, most reliable source first.
local function locale_candidates()
    local candidates = {}

    -- Let LOVE ask the OS for preferred UI languages (handles Windows,
    -- macOS and Linux and may return a preference-ordered list).
    if love and love.system and love.system.getPreferredLocales then
        local ok, preferred = pcall(love.system.getPreferredLocales)
        if ok and type(preferred) == "table" then
            for _, value in ipairs(preferred) do
                candidates[#candidates + 1] = value
            end
        end
    end

    -- Environment variables (Unix and some Windows setups).
    for _, name in ipairs({ "LC_ALL", "LC_MESSAGES", "LANG" }) do
        local value = os.getenv(name)
        if value and value ~= "" then candidates[#candidates + 1] = value end
    end
    local language = os.getenv("LANGUAGE")
    if language and language ~= "" then
        for value in language:gmatch("[^:]+") do
            candidates[#candidates + 1] = value
        end
    end

    -- C runtime locale (on Windows: "French_France.1252").
    local ok, value = pcall(os.setlocale, "", "all")
    if ok and value then candidates[#candidates + 1] = value end

    return candidates
end

--- Detects the best supported language code; falls back to "en".
---@return string
function locales.detect()
    for _, candidate in ipairs(locale_candidates()) do
        local code = language_code(candidate)
        if is_supported(code) then return code end
    end
    return "en"
end

locales.lang = locales.detect()

--- Loads the translations for `languageCode` into locales.texts.
--- Falls back to English if the code is unknown or the locale file fails.
---@param languageCode string e.g. "en", "fr", "French_France.1252"
---@return string loaded_code the language actually loaded ("en" on fallback)
function locales.load(languageCode)
    local code = language_code(languageCode)
    if not is_supported(code) then code = "en" end

    local ok, texts = pcall(require, "src.data.locales." .. code)
    if not ok or type(texts) ~= "table" then
        code = "en"
        ok, texts = pcall(require, "src.data.locales.en")
        if not ok or type(texts) ~= "table" then
            print("locales: could not load locale '" .. tostring(languageCode) .. "' or fallback 'en'")
            texts = {}
        end
    end

    locales.lang = code
    locales.texts = texts
    return code
end

return locales
