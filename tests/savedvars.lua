-- Writes a table the way the WoW client writes SavedVariables files, for
-- making test fixtures for the uploader (ledger-sync/testdata).
local M = {}

local function key(k)
    if type(k) == "number" then return "[" .. k .. "]" end
    return "[" .. string.format("%q", k) .. "]"
end

local function sortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
        if type(a) == type(b) then return a < b end
        return type(a) == "number"
    end)
    return keys
end

local function write(out, v, indent)
    if type(v) == "table" then
        out[#out + 1] = "{\n"
        local n = #v
        for i = 1, n do
            out[#out + 1] = indent .. "\t"
            write(out, v[i], indent .. "\t")
            out[#out + 1] = ", -- [" .. i .. "]\n"
        end
        for _, k in ipairs(sortedKeys(v)) do
            if not (type(k) == "number" and k >= 1 and k <= n and k % 1 == 0) then
                out[#out + 1] = indent .. "\t" .. key(k) .. " = "
                write(out, v[k], indent .. "\t")
                out[#out + 1] = ",\n"
            end
        end
        out[#out + 1] = indent .. "}"
    elseif type(v) == "string" then
        out[#out + 1] = string.format("%q", v)
    else
        out[#out + 1] = tostring(v)
    end
end

function M.Dump(name, value)
    local out = { "\n", name, " = " }
    write(out, value, "")
    out[#out + 1] = "\n"
    return table.concat(out)
end

return M
