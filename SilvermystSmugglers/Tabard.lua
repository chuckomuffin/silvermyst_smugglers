-- Silvermyst Smugglers: the guild's tabard, noted whenever its design changes.
--
-- The game shows only the design of the moment: no history, and not who made
-- it, except to the guild master's own copy as they save it. So copies share
-- what they saw (the design, when, and who if known), and the Timeline tells
-- designs and changes from that. The first design ever seen has no known day,
-- so it's only the ground later changes are told from.

local _, ns = ...
local Util = ns.Util

local Tabard = {}
ns.Tabard = Tabard

local NONE = "none"
local ready, settled = false, false
local saving                    -- when this player last saved a design

local COLORS = {
    { "black", 0, 0, 0 }, { "dark gray", 0.25, 0.25, 0.25 }, { "gray", 0.5, 0.5, 0.5 }, { "silver", 0.75, 0.75, 0.75 },
    { "white", 1, 1, 1 }, { "dark red", 0.4, 0, 0 }, { "red", 0.8, 0.05, 0.05 }, { "pink", 0.95, 0.5, 0.65 }, { "orange", 0.95, 0.5, 0.05 },
    { "brown", 0.4, 0.22, 0.08 }, { "tan", 0.8, 0.65, 0.45 }, { "gold", 0.85, 0.65, 0.1 }, { "yellow", 1, 0.95, 0.2 },
    { "dark green", 0, 0.28, 0.05 }, { "green", 0.1, 0.65, 0.15 }, { "light green", 0.55, 0.9, 0.45 }, { "teal", 0, 0.5, 0.5 },
    { "light blue", 0.45, 0.75, 1 }, { "blue", 0.1, 0.3, 0.85 }, { "dark blue", 0, 0.08, 0.35 },
    { "purple", 0.45, 0.1, 0.65 }, { "dark purple", 0.22, 0, 0.3 }, { "magenta", 0.8, 0.1, 0.6 },
}

local function ColorName(hex)
    local r, g, b = tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255
    local best, near
    for _, c in ipairs(COLORS) do
        local d = (r - c[2]) ^ 2 + (g - c[3]) ^ 2 + (b - c[4]) ^ 2
        if not near or d < near then best, near = c[1], d end
    end
    return best
end

-- The design in words; "" if there is none to tell.
function Tabard:Words(design)
    local style, back, border, emblem = design:match("^(%d+)%.(%x%x%x%x%x%x)%.(%x%x%x%x%x%x)%.(%x%x%x%x%x%x)$")
    if not style then return "" end
    return "Emblem " .. style .. " in " .. ColorName(emblem) .. " on " .. ColorName(back) .. ", with a " .. ColorName(border) .. " border"
end

local function Hex(color)
    if type(color) ~= "table" then return nil end
    local out = ""
    for _, k in ipairs({ "r", "g", "b" }) do
        local v = Util.Plain(color[k])
        if type(v) ~= "number" then return nil end
        out = out .. string.format("%02x", math.floor(math.max(0, math.min(1, v)) * 255 + 0.5))
    end
    return out
end

-- The guild's design now: its text form, or "none".
local function Current()
    local info = Util.Try(C_GuildInfo and C_GuildInfo.GetGuildTabardInfo, "player")
    if type(info) ~= "table" then return NONE end
    local style, file = Util.Plain(info.emblemStyle), Util.Plain(info.emblemFileID)
    local back, border, emblem = Hex(info.backgroundColor), Hex(info.borderColor), Hex(info.emblemColor)
    if type(style) ~= "number" or style < 0 or not file or file == 0 or not (back and border and emblem) then return NONE end
    return string.format("%d.%s.%s.%s", style, back, border, emblem)
end

-- Every sighting shared so far, oldest first.
local function Sightings()
    local out = {}
    for key, rec in pairs(ns.Store:All("event")) do
        if rec.kind == "c" and rec.icon ~= "" then out[#out + 1] = { key = key, rec = rec } end
    end
    table.sort(out, function(a, b)
        if a.rec.time ~= b.rec.time then return a.rec.time < b.rec.time end
        return a.key < b.key
    end)
    return out
end

-- For the Timeline: { key, time, title, desc } of each design and change.
function Tabard:Events()
    local out, last, shown = {}, nil, nil
    for _, s in ipairs(Sightings()) do
        local rec = s.rec
        local who = rec.title ~= "" and rec.title or nil
        if rec.icon == last then -- (seen by two who hadn't met: one change)
            if shown and who and not shown.who and rec.deleted ~= 1 then shown.who = who end
        else
            shown = nil
            if rec.icon ~= NONE and rec.deleted ~= 1 and (last or who) then
                shown = { key = s.key, time = rec.time, who = who, first = last == NONE, desc = self:Words(rec.icon) }
                out[#out + 1] = shown
            end
            last = rec.icon
        end
    end
    for _, e in ipairs(out) do
        local verb = e.first and "designed" or "changed"
        e.title = e.who and (e.who .. " " .. verb .. " the guild tabard") or ("The guild tabard was " .. verb)
    end
    return out
end

local function Note(design, who)
    local all = Sightings()
    local last = all[#all]
    if last and last.rec.icon == design then return end
    -- (Two copies that see one change make one record of it.)
    ns.Store:Put("event", "c" .. #all .. "-" .. Util.Hex(Util.Hash(design)),
        { author = ns.GUILD, kind = "c", title = who or "", desc = "", icon = design, time = Util.Now() })
end

local waiting = false
local function Check()
    if not ready or not ns:Active() then return end
    local design = Current()
    local all = Sightings()
    local last = all[#all] and all[#all].rec.icon
    if design == last then return end
    if saving and Util.Now() - saving < 120 and design ~= NONE then
        saving = nil
        Note(design, Util.Me())
        return
    end
    -- A design doesn't go away: no answer means the game hasn't told it yet.
    if design == NONE and (last or not settled) or waiting then return end
    waiting = true
    ns:After(20 + math.random() * 40, function() -- (the one who saved it, or another copy, goes first)
        waiting = false
        if ns:Active() and Current() == design then Note(design) else Check() end
    end)
end

ns:On("TABARD_SAVE_PENDING", function()
    saving = Util.Now()
    -- Without an earlier sighting, what was there before tells a first design from a change.
    if ns:Active() and #Sightings() == 0 then Note(Current()) end
end)
ns:On("GUILDTABARD_UPDATE", function()
    ns:After(3, function()
        if saving then ready = true end
        Check()
    end)
end)

ns:Listen("ready", function()
    -- (Late enough for a sync at login to bring what others already saw.)
    ns:After(90, function() ready = true Check() end)
    ns:After(300, function() settled = true Check() end)
end)

function Tabard:Describe()
    local design = Current()
    return design == NONE and "no design told by the game" or design .. " (" .. self:Words(design) .. ")"
end
