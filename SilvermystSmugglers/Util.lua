-- Silvermyst Smugglers: small helpers with no game state of their own.

local _, ns = ...
local Util = {}
ns.Util = Util

function Util.Now()
    return GetServerTime and GetServerTime() or time()
end

-- WoW Forever hides some values from addons ("secret" values). Comparing or
-- joining one raises an error, so anything from the game that might be secret
-- goes through here first: a secret value reads as nil.
function Util.Plain(value)
    if issecretvalue and issecretvalue(value) then return nil end
    return value
end

-- Calls a game function that may be missing or may refuse. Returns nil then.
function Util.Try(fn, ...)
    if type(fn) ~= "function" then return nil end
    local r = { pcall(fn, ...) }
    if not r[1] then return nil end
    for i = 2, 12 do r[i] = Util.Plain(r[i]) end
    return unpack(r, 2, 12)
end

---------------------------------------------------------------------------
-- Names
---------------------------------------------------------------------------

-- Forever has no realms: a character is "First Surname", unique in the region.
-- The game writes that several ways ("First Surname", "First-Surname", or a
-- bare "First-"), so every name is folded to one spelling before it is stored.
function Util.Name(name)
    name = Util.Plain(name)
    if type(name) ~= "string" or name == "" then return nil end
    name = name:gsub("%-", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    if name == "" then return nil end
    return name
end

function Util.UnitName(unit)
    local first, second = Util.Try(UnitName, unit)
    if not first then return nil end
    if second and second ~= "" then first = first .. " " .. second end
    return Util.Name(first)
end

function Util.Me()
    return Util.UnitName("player")
end

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------

-- Cuts a string to at most max bytes without splitting a UTF-8 character.
function Util.Cut(text, max)
    if #text <= max then return text end
    while max > 0 do
        local b = text:byte(max + 1)
        if b < 0x80 or b >= 0xC0 then break end
        max = max - 1
    end
    return text:sub(1, max)
end

-- Text that other players will see. The pipe starts the game's color, icon
-- and link codes, so it is replaced; control characters are the sync
-- protocol's separators, so they go too. Newlines stay when asked for.
function Util.Clean(text, max, keepLines)
    if type(text) ~= "string" then return "" end
    text = text:gsub("\r\n?", "\n"):gsub("|", "/")
    if keepLines then
        text = text:gsub("[%z\1-\9\11-\31]", " ")
    else
        text = text:gsub("[%z\1-\31]", " ")
    end
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    return Util.Cut(text, max or 200)
end

function Util.Split(text, sep)
    local out, from = {}, 1
    while true do
        local at = text:find(sep, from, true)
        if not at then
            out[#out + 1] = text:sub(from)
            return out
        end
        out[#out + 1] = text:sub(from, at - 1)
        from = at + #sep
    end
end

-- A 32-bit string hash that stays exact in Lua 5.1 numbers.
function Util.Hash(text)
    local h = 5381
    for i = 1, #text do
        h = (h * 33 + text:byte(i)) % 4294967296
    end
    return h
end

function Util.Hex(n)
    return string.format("%04x%04x", math.floor(n / 65536), n % 65536)
end

---------------------------------------------------------------------------
-- Display
---------------------------------------------------------------------------

local function Commas(n)
    local s = tostring(math.floor(n))
    while true do
        local k
        s, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2")
        if k == 0 then return s end
    end
end

-- 1234567 copper -> "123g 45s 67c"; short leaves out what doesn't matter.
Util.COINS = { g = "ffd100", s = "c7c7cf", c = "eda55f" }
local BRIGHT = { g = "ffd100", s = "c7c7cf", c = "eda55f" }

-- bright: for the game's dark tooltips, whatever the window's style.
function Util.Money(copper, short, bright)
    local coins = bright and BRIGHT or Util.COINS
    copper = math.floor((tonumber(copper) or 0) + 0.5)
    local sign = copper < 0 and "-" or ""
    copper = math.abs(copper)
    local g = math.floor(copper / 10000)
    local s = math.floor(copper / 100) % 100
    local c = copper % 100
    if short and g >= 10 then return sign .. Commas(g) .. "g" end
    local parts = {}
    if g > 0 then parts[#parts + 1] = "|cff" .. coins.g .. Commas(g) .. "g|r" end
    if s > 0 then parts[#parts + 1] = "|cff" .. coins.s .. s .. "s|r" end
    if (c > 0 and not short) or #parts == 0 then parts[#parts + 1] = "|cff" .. coins.c .. c .. "c|r" end
    return sign .. table.concat(parts, " ")
end

function Util.List(names)
    local n = #names
    if n == 0 then return "" end
    if n == 1 then return names[1] end
    if n == 2 then return names[1] .. " and " .. names[2] end
    return table.concat(names, ", ", 1, n - 1) .. " and " .. names[n]
end

function Util.Icon(name)
    if type(name) ~= "string" or not name:find("^[%w_%-]+$") then name = "INV_Misc_Map_01" end
    return "Interface\\Icons\\" .. name
end
