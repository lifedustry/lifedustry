--[[
    protocol.lua — very small key/value wire format used by the network code.

    Encoding:  "key=value;key2=value2"
    Decoding: every value is converted to a number when possible, otherwise
    kept as a string.
]]

local protcol = {}

--- Decodes a wire string into a table.
---@param str string encoded payload
---@return table<string, string|number>
function protcol.decode(str)
    local tbl = {}
    for k, v in str:gmatch("([^;=]+)=([^;=]+)") do
        v = v:gsub("%%(%x%x)", function(hex)
            return string.char(tonumber(hex, 16))
        end)
        tbl[k] = tonumber(v) or v
    end
    return tbl
end

--- Encodes a table into a wire string.
---@param tbl table payload to encode
---@return string
function protcol.code(tbl)
    local result = {}
    for k, v in pairs(tbl) do
        local value = tostring(v)
        if type(v) == "string" then
            value = value:gsub("%%", "%%25"):gsub(";", "%%3B"):gsub("=", "%%3D")
        end
        table.insert(result, k .. "=" .. value)
    end
    return table.concat(result, ";")
end

return protcol
