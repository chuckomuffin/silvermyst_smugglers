-- Silvermyst Smugglers: the Timeline, the guild's major events in order.
--
-- Most are worked out from what is already shared: first clears and boss
-- kills from the Guild Log, gold milestones from the bank, round numbers of
-- things done together. The rest are records of their own: members reaching
-- the top level or joining, bank tabs, the tabard, and events members write.

local _, ns = ...
local Util = ns.Util

local Timeline = {}
ns.Timeline = Timeline

local TOP_LEVEL = 60
local GOLD = { 100, 500, 1000, 2500, 5000, 10000, 25000, 50000, 100000, 250000, 500000, 1000000 }
local ROUND = {
    q = { "quests finished together", { 50, 100, 250, 500, 1000, 2500, 5000 } },
    d = { "dungeons cleared together", { 10, 25, 50, 100, 250, 500, 1000 } },
    r = { "raids cleared together", { 5, 10, 25, 50, 100, 250, 500 } },
}
-- What each kind counts as for the filter, and its icon.
Timeline.GROUPS = { f = "first", b = "first", g = "mile", n = "mile", t = "mile", c = "mile", l = "member", j = "member", w = "written" }
local ICONS = {
    f = "INV_Misc_Key_03", b = "INV_Misc_Head_Dragon_01", g = "INV_Misc_Coin_02", n = "INV_Misc_Note_01",
    l = "Spell_Holy_HolyBolt", j = "INV_Banner_02", w = "INV_Scroll_03",
    t = "INV_Misc_Bag_10", c = "INV_Shirt_GuildTabard_01",
}

local function Group(n)
    return (tostring(n):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

local function FromLog(add)
    local log = {}
    for _, e in ipairs(ns.Log:Entries()) do if e.kind ~= "g" then log[#log + 1] = e end end
    local cleared, killed, count = {}, {}, { q = 0, d = 0, r = 0 }
    for i = #log, 1, -1 do -- (oldest first)
        local e = log[i]
        if e.kind ~= "q" then
            local first = {}
            if e.kind == "r" then
                for _, boss in ipairs(Util.Split(e.detail, ", ")) do
                    local id = e.title .. "|" .. boss
                    if boss ~= "" and boss ~= "a boss" and not killed[id] then
                        killed[id] = true
                        first[#first + 1] = boss
                    end
                end
            end
            if e.done and not cleared[e.title] then
                cleared[e.title] = true
                add("f", e.time, "First clear of " .. e.title, Util.List(e.members), e.kind == "r" and ICONS.b)
            elseif #first > 0 then
                add("b", e.time, "First kill" .. (#first > 1 and "s" or "") .. " in " .. e.title, Util.List(first)
                    .. ", by " .. Util.List(e.members))
            end
        end
        if e.kind == "q" or e.done then
            count[e.kind] = count[e.kind] + 1
            for _, n in ipairs(ROUND[e.kind][2]) do
                if count[e.kind] == n then add("n", e.time, Group(n) .. " " .. ROUND[e.kind][1], "The latest was " .. e.title) end
            end
        end
    end
end

-- The first time the bank rose past each amount. An amount it was already
-- past when the records begin has no known day, so it's left out.
local function FromBank(add)
    local best
    for _, b in ipairs(ns.Bank:History()) do
        if best and b.money > best then
            local passed
            for _, gold in ipairs(GOLD) do
                if best < gold * 10000 and b.money >= gold * 10000 then passed = gold end
            end
            if passed then add("g", b.time, "The guild bank reached " .. Group(passed) .. " gold", "") end
        end
        best = math.max(best or 0, b.money)
    end
end

-- Who joined, from the game's guild log and from what was seen in chat: each
-- member's first time, and those of one day together.
local function FromJoins(add, seen)
    local first, days = {}, {}
    local function Take(name, time)
        if not first[name] or time < first[name].time then first[name] = { name = name, time = time } end
    end
    local gone = {}
    for key, rec in pairs(seen) do
        if rec.deleted == 1 then gone[rec.author] = true else Take(rec.author, rec.time) end
    end
    for _, g in ipairs(ns.GameLog:Events()) do
        if g.rec.kind == "j" then Take(g.rec.author, g.rec.time) end
    end
    for name, j in pairs(first) do
        local day = date("%Y-%m-%d", j.time)
        if not gone[name] then
            days[day] = days[day] or {}
            table.insert(days[day], j)
        end
    end
    for _, day in pairs(days) do
        table.sort(day, function(a, b) return a.name < b.name end)
        local names, latest = {}, 0
        for i, j in ipairs(day) do names[i], latest = j.name, math.max(latest, j.time) end
        local many = #day > 3
        local e = add("j", latest, (many and (#day .. " members") or Util.List(names)) .. " joined the guild",
            many and Util.List(names) or "")
        if #day == 1 and seen["j" .. Util.Hex(Util.Hash(day[1].name))] then
            e.key, e.author = "j" .. Util.Hex(Util.Hash(day[1].name)), day[1].name
        end
    end
end

local events

-- { kind, time, title, desc, icon, key and author (written ones) }, newest first.
function Timeline:Events()
    if events then return events end
    local out = {}
    local function add(kind, time, title, desc, icon)
        out[#out + 1] = { kind = kind, time = time, title = title, desc = desc or "", icon = icon or ICONS[kind] }
        return out[#out]
    end
    local joins = {}
    FromLog(add)
    FromBank(add)
    for key, rec in pairs(ns.Store:All("event")) do
        if rec.kind == "j" then
            joins[key] = rec
        elseif rec.deleted ~= 1 and ICONS[rec.kind] and rec.kind ~= "c" then
            add(rec.kind, rec.time, rec.title, rec.desc, rec.icon ~= "" and rec.icon)
            out[#out].key, out[#out].author = key, rec.author
        end
    end
    for _, c in ipairs(ns.Tabard:Events()) do
        local e = add("c", c.time, c.title, c.desc)
        e.key, e.author = c.key, ns.GUILD
    end
    FromJoins(add, joins)
    table.sort(out, function(a, b)
        if a.time ~= b.time then return a.time > b.time end
        return a.title < b.title
    end)
    events = out
    return out
end

for _, topic in ipairs({ "log", "tx", "bal", "event", "guild" }) do
    ns:Listen(topic, function() events = nil end)
end

---------------------------------------------------------------------------
-- Written events
---------------------------------------------------------------------------

function Timeline:CanEdit(rec) return ns:Active() and rec.kind == "w" and rec.author == Util.Me() end
function Timeline:CanDelete(rec) return self:CanEdit(rec) or ns:IsOfficer() end

-- "2026-12-24" -> that day's noon; nothing -> now. Nil if it isn't a day, or
-- is still to come.
function Timeline:Day(text)
    text = Util.Clean(text or "", 20)
    if text == "" then return Util.Now() end
    local y, m, d = text:match("^(%d%d%d%d)%-(%d%d?)%-(%d%d?)$")
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if not y or y < 2004 or m < 1 or m > 12 or d < 1 or d > 31 then return nil end
    local at = time({ year = y, month = m, day = d, hour = 12 })
    if not at or tonumber(date("%d", at)) ~= d then return nil end -- (February 30)
    if at > Util.Now() then
        return date("%Y-%m-%d", at) == date("%Y-%m-%d", Util.Now()) and Util.Now() or nil
    end
    return at
end

function Timeline:Save(key, title, day, desc)
    if not ns:Active() then return nil, "Only characters in " .. ns.GUILD .. " can add events." end
    local old = key and ns.Store:Get("event", key)
    if old and not self:CanEdit(old) then return nil, "Only " .. old.author .. " can change this event." end
    title = Util.Clean(title, 100)
    if title == "" then return nil, "Say what happened." end
    local at = self:Day(day)
    if old and day == date("%Y-%m-%d", old.time) then at = old.time end
    if not at then return nil, "Write the day as 2026-12-24, today or earlier." end
    key = key or ns.Store:NewKey()
    ns.Store:Put("event", key, { author = old and old.author or Util.Me(), kind = "w", title = title,
        desc = Util.Clean(desc, 400, true), icon = "", time = at })
    return key
end

function Timeline:Delete(key)
    local rec = ns.Store:Get("event", key)
    if not rec or not self:CanDelete(rec) then return false end
    ns.Store:Put("event", key, { author = rec.author, kind = rec.kind, title = "", desc = "",
        icon = rec.kind == "c" and rec.icon or "", time = rec.time, deleted = 1 }) -- (later tabards are told from this one)
    return true
end

---------------------------------------------------------------------------
-- Seen as they happen. Several copies see the same thing, so each has one
-- fixed key, is filed under the member it's about, and is written after a
-- while of someone's choosing, by when another copy has mostly done it.
---------------------------------------------------------------------------

local function Seen(kind, name, title, wait)
    if not ns:Active() or not name then return end
    local key, at = kind .. Util.Hex(Util.Hash(name)), Util.Now()
    ns:After(wait, function()
        if ns.Store:Get("event", key) then return end
        ns.Store:Put("event", key, { author = name, kind = kind, title = title, desc = "", icon = "", time = at })
    end)
end

ns:On("PLAYER_LEVEL_UP", function(level)
    if Util.Plain(level) == TOP_LEVEL then Seen("l", Util.Me(), Util.Me() .. " reached level " .. TOP_LEVEL, 0) end
end)

-- The roster shows everyone's level, addon or not. Only a change we saw
-- counts: someone already at the top got there on a day we don't know.
ns:Listen("roster", function(levels)
    if not ns:Active() then return end
    ns.db.levels = ns.db.levels or {}
    for name, level in pairs(levels) do
        local before = ns.db.levels[name]
        if before and before < TOP_LEVEL and level >= TOP_LEVEL then
            -- (Long enough for a sync at login to bring what others already saw.)
            Seen("l", name, name .. " reached level " .. TOP_LEVEL, 60 + math.random() * 60)
        end
        ns.db.levels[name] = level
    end
end)

local joined
ns:On("CHAT_MSG_SYSTEM", function(text)
    text = Util.Plain(text)
    if type(text) ~= "string" then return end
    if not joined then
        joined = "^" .. (ERR_GUILD_JOIN_S or "%s has joined the guild."):gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%s", "(.+)") .. "$"
    end
    local name = Util.Name(text:match(joined))
    if name then Seen("j", name, name .. " joined the guild", 2 + math.random() * 20) end
end)

ns:Listen("event", function(_, rec, remote, isNew)
    if remote and isNew and rec.kind == "w" and rec.deleted ~= 1 and ns.db.settings.sayEvent and Util.Now() - rec.ver < 60 then
        ns:Print(rec.author .. " added to the Timeline: " .. rec.title)
    end
end)
