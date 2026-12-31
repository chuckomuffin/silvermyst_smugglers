-- Silvermyst Smugglers: the game's own guild log, brought into the Guild Log.
--
-- The game keeps the guild's last hundred or so invitations, joins, rank
-- changes, removals and departures, and tells how many whole hours ago each
-- was. What is read here is kept and shared, so it outlasts the game's list.
-- Every copy can read the same list, so a record is made to come out the same
-- whoever reads it: its key, its version and its words all come from the
-- event. Readings an hour apart (or more for old events, whose age the game
-- rounds) are folded together.

local _, ns = ...
local Util = ns.Util

local GameLog = {}
ns.GameLog = GameLog

local HOUR, DAY = 3600, 86400
local EVERY = 900
local KINDS = { invite = "i", join = "j", promote = "p", demote = "d", remove = "r", quit = "x" }
local ORDER = { i = 1, j = 2, p = 3, d = 4, r = 5, x = 6 } -- (within one hour)
local lastAsk, lastLines

local function Identity(rec) return rec.kind .. "\1" .. rec.author .. "\1" .. (rec.by or "") .. "\1" .. (rec.rank or "") end
local function Near(a, b)
    return math.abs(a.time - b.time) <= HOUR + ((a.span or 0) + (b.span or 0)) * DAY
end

local function Read()
    if not ns:Active() then return end
    local known, now = {}, Util.Now()
    for _, rec in pairs(ns.Store:All("guild")) do
        local id = Identity(rec)
        known[id] = known[id] or {}
        table.insert(known[id], rec)
    end
    lastLines = Util.Try(GetNumGuildEvents) or 0
    for i = 1, lastLines do
        local kind, one, two, rank, years, months, days, hours = Util.Try(GetGuildEventInfo, i)
        kind, one, two = KINDS[kind], Util.Name(one), Util.Name(two)
        -- (Joining and leaving name one member; the rest name who did it first.)
        local alone = kind == "j" or kind == "x"
        local who = alone and one or two
        if kind and who then
            local age = ((years or 0) * 365 + (months or 0) * 30 + (days or 0)) * DAY + (hours or 0) * HOUR
            local rec = { author = who, kind = kind, by = not alone and one or "",
                rank = (kind == "p" or kind == "d") and Util.Clean(rank or "", 60) or "",
                time = math.floor((now - age) / HOUR) * HOUR, span = (years or 0) * 6 + (months or 0) }
            local id, have = Identity(rec), false
            for _, other in ipairs(known[id] or {}) do have = have or Near(rec, other) end
            if not have then
                local key = kind .. Util.Hex(Util.Hash(id)) .. "-" .. rec.time / HOUR
                ns.Store:Receive("guild", key, rec.time, ns.Store:Encode("guild", rec))
            end
        end
    end
end

-- Asks the game for its log; the answer comes with an event.
function GameLog:Ask()
    if not ns:Active() or (lastAsk and Util.Now() - lastAsk < 30) then return end
    lastAsk = Util.Now()
    Util.Try(QueryGuildEventLog)
end

local due = false
ns:On("GUILD_EVENT_LOG_UPDATE", function()
    if due then return end
    due = true
    ns:After(1, function() due = false Read() end)
end)

ns:Listen("ready", function()
    local function Again()
        GameLog:Ask()
        ns:After(EVERY, Again)
    end
    ns:After(40, Again) -- (after the sync at login)
end)

-- { key, rec }, each event once, oldest first.
function GameLog:Events()
    local out, last, kept = {}, {}, {}
    for key, rec in pairs(ns.Store:All("guild")) do
        if ORDER[rec.kind] then out[#out + 1] = { key = key, rec = rec } end
    end
    table.sort(out, function(a, b)
        if a.rec.time ~= b.rec.time then return a.rec.time < b.rec.time end
        if a.rec.kind ~= b.rec.kind then return ORDER[a.rec.kind] < ORDER[b.rec.kind] end
        return a.key < b.key
    end)
    for _, e in ipairs(out) do
        local id = Identity(e.rec)
        if not (last[id] and Near(last[id], e.rec)) then
            last[id] = e.rec
            kept[#kept + 1] = e
        end
    end
    return kept
end

function GameLog:Sentence(rec)
    local who, by = rec.author, rec.by ~= "" and rec.by or "Someone"
    if rec.kind == "i" then return by .. " invited " .. who .. " to the guild" end
    if rec.kind == "j" then return who .. " joined the guild" end
    if rec.kind == "x" then return who .. " left the guild" end
    if rec.kind == "r" then return by .. " removed " .. who .. " from the guild" end
    return by .. (rec.kind == "p" and " promoted " or " demoted ") .. who .. (rec.rank ~= "" and " to " .. rec.rank or "")
end

function GameLog:Describe()
    if not GetGuildEventInfo then return "this client doesn't have it" end
    return (lastLines and (lastLines .. " lines at the last reading") or "not read yet")
        .. ", guild news items: " .. tostring(Util.Try(GetNumGuildNews) or "none")
end
