-- Silvermyst Ledger: the weekly guild bank lottery, run entirely in game.
--
--   * Deposits: whoever opens the guild bank reads its money log, and each
--     member's addon also notes its own deposits as they happen. The log only
--     says "N hours ago", so a deposit is stored as a time window (lo..hi).
--     Sightings of the same deposit (same name and amount, overlapping
--     windows) are merged, which narrows the window. Deposits spread to the
--     rest of the guild through sync (Sync.lua).
--   * The draw: once the week has closed (Sunday 9 PM Pacific by default) and
--     the settle delay has passed, the Guild Banker's addon draws the next time
--     the Banker is online (an officer can also draw with /sml draw).
--     Every character who deposited that week has one entry. The winner is
--     picked from a hash of the week and its entries, so anyone holding the
--     same deposits would pick the same winner. The result is shared with the
--     guild, and if two draws for one week ever meet, a paid one wins, then
--     the earlier one.
--   * The Guild Banker: one officer character chosen with /sml banker. When
--     the Banker is logged in and a prize is unpaid, a window opens that stays
--     until both steps are done: "Withdraw Winnings" at the guild bank, then
--     "Mail Winnings" at a mailbox. Addons can't send mail or take gold out on
--     their own, so each step is a click. Then the prize is marked paid,
--     synced and announced in guild chat.
--   * Rules (percent, closing day and time, time zone, settle delay, repeat
--     winners) are set by officers in game with /sml lottery and synced.
--
-- Sync stores (see Sync.lua): "k" the Banker, "r" the rules, "w<week>" one
-- week's draw, "d" all known deposits.

local ADDON, ns = ...
local Util = ns.Util
local F, L, P = Util.FIELD, Util.LIST, Util.PAIR
local Sync = ns.Sync

local Lottery = {}
ns.Lottery = Lottery

local KEEP = 35 * 86400        -- forget deposits after this long
local MAX_DEPOSITS = 2000
local MAX_WINDOW = 3 * 3600    -- a money log sighting is at most a few hours wide
local MAX_COPPER = 1000000 * 10000
local KEEP_DRAWS = 26
local CATCH_UP = 4             -- weeks drawn late if the Banker was away
local FUTURE_SLACK = 300
local POSTAGE = 30             -- copper, the cost of sending one letter
local LOG_TAB = (MAX_GUILDBANK_TABS or 6) + 1 -- QueryGuildBankLog's tab for the money log
local SUBJECT = "Silvermyst lottery winnings"
-- Weeks closing before this (30 Nov 2026) are never drawn: the in-game
-- lottery starts here.
local DEFAULT_SINCE = 1795996800

local function lower(s) return string.lower(s or "") end

-- The addon's own lottery table.
function Lottery:State()
    local g = ns:Guild()
    if not g then return nil end
    g.lottery = g.lottery or {}
    local l = g.lottery
    l.deposits = l.deposits or {}
    l.draws = l.draws or {}
    l.payout = l.payout or {}
    -- Left over from the guild server version.
    l.paid = nil
    g.lotteryServer, g.serverVersion, g.serverFetched = nil, nil, nil
    return l, g
end

---------------------------------------------------------------------------
-- Rules and the weekly clock
---------------------------------------------------------------------------

local WEEKDAYS = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }
-- Hours from UTC in winter, and whether US daylight saving time applies.
local ZONES = {
    Pacific = { -8, true }, Mountain = { -7, true }, Arizona = { -7, false },
    Central = { -6, true }, Eastern = { -5, true }, UTC = { 0, false },
}
Lottery.ZONES = ZONES

local DEFAULT_RULES = {
    enabled = true, percent = 5, day = 1, at = "21:00", zone = "Pacific",
    settle = 60, repeatWinners = true, since = DEFAULT_SINCE, time = 0, by = "",
}

function Lottery:Rules()
    local l = self:State()
    return (l and l.rules) or DEFAULT_RULES
end

-- Days since 1970-01-01 <-> calendar date (proleptic Gregorian).
local function floor(x) return math.floor(x) end
local function DaysFromCivil(y, m, d)
    if m <= 2 then y = y - 1 end
    local era = floor(y / 400)
    local yoe = y - era * 400
    local mp = (m > 2) and (m - 3) or (m + 9)
    local doy = floor((153 * mp + 2) / 5) + d - 1
    local doe = yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end
local function CivilFromDays(z)
    z = z + 719468
    local era = floor(z / 146097)
    local doe = z - era * 146097
    local yoe = floor((doe - floor(doe / 1460) + floor(doe / 36524) - floor(doe / 146096)) / 365)
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + floor(yoe / 4) - floor(yoe / 100))
    local mp = floor((5 * doy + 2) / 153)
    local d = doy - floor((153 * mp + 2) / 5) + 1
    local m = (mp < 10) and (mp + 3) or (mp - 9)
    if m <= 2 then y = y + 1 end
    return y, m, d
end
local function Weekday(day) return (day + 4) % 7 end -- 0 = Sunday; 1970-01-01 was a Thursday
Lottery.DaysFromCivil, Lottery.CivilFromDays = DaysFromCivil, CivilFromDays

-- US daylight saving: second Sunday in March to first Sunday in November, 2 AM local.
local function IsDST(zone, utc)
    local z = ZONES[zone]
    if not z or not z[2] then return false end
    local std = z[1] * 3600
    local y = CivilFromDays(floor((utc + std) / 86400))
    local mar1, nov1 = DaysFromCivil(y, 3, 1), DaysFromCivil(y, 11, 1)
    local startDay = mar1 + (7 - Weekday(mar1)) % 7 + 7
    local endDay = nov1 + (7 - Weekday(nov1)) % 7
    local startUTC = startDay * 86400 + 7200 - std
    local endUTC = endDay * 86400 + 7200 - (std + 3600)
    return utc >= startUTC and utc < endUTC
end

function Lottery.Offset(zone, utc)
    local z = ZONES[zone] or ZONES.UTC
    return z[1] * 3600 + (IsDST(zone, utc) and 3600 or 0)
end

-- Local wall-clock seconds (as if UTC) -> real UTC seconds.
function Lottery.LocalToUTC(zone, secs)
    local z = ZONES[zone] or ZONES.UTC
    if z[2] then
        local utc = secs - (z[1] + 1) * 3600
        if IsDST(zone, utc) then return utc end
    end
    return secs - z[1] * 3600
end

local function ParseAt(at)
    local h, m = string.match(at or "", "^(%d%d?):(%d%d)$")
    h, m = tonumber(h), tonumber(m)
    if not h or h > 23 or m > 59 then return nil end
    return h, m
end

local function CloseOn(rules, day)
    local h, m = ParseAt(rules.at)
    return Lottery.LocalToUTC(rules.zone, day * 86400 + (h or 21) * 3600 + (m or 0) * 60)
end

-- The week that is open at time t: it closes at the first close after t.
function Lottery:WeekAt(t, rules)
    rules = rules or self:Rules()
    local today = floor((t + Lottery.Offset(rules.zone, t)) / 86400)
    for i = -1, 8 do
        local day = today + i
        if Weekday(day) == (rules.day or 1) - 1 and CloseOn(rules, day) > t then
            return self:WeekEnding(day, rules)
        end
    end
end

-- The week that closes on local day `day`.
function Lottery:WeekEnding(day, rules)
    rules = rules or self:Rules()
    local y, m, d = CivilFromDays(day)
    local finish = CloseOn(rules, day)
    return {
        week = string.format("%04d-%02d-%02d", y, m, d), day = day,
        start = CloseOn(rules, day - 7), ["end"] = finish,
        drawAt = finish + (rules.settle or 0) * 60,
    }
end

---------------------------------------------------------------------------
-- Deposits
---------------------------------------------------------------------------

local function When(d) return d.lo + floor((d.hi - d.lo) / 2) end

-- Fold sightings ({name, amount, lo, hi}) into the stored deposits. Returns
-- how many new deposits were added, and whether anything changed.
function Lottery:MergeSightings(sightings)
    local l = self:State()
    if not l then return 0, false end
    table.sort(sightings, function(a, b) return (a.hi - a.lo) < (b.hi - b.lo) end)
    local used, added, changed = {}, 0, false
    for _, d in ipairs(sightings) do
        local best, bestOverlap
        for i, k in ipairs(l.deposits) do
            if not used[i] and k.amount == d.amount and lower(k.name) == lower(d.name) then
                local o = math.min(k.hi, d.hi) - math.max(k.lo, d.lo)
                if o >= 0 and (not bestOverlap or o > bestOverlap) then best, bestOverlap = i, o end
            end
        end
        if best then
            used[best] = true
            local k = l.deposits[best]
            local lo, hi = math.max(k.lo, d.lo), math.min(k.hi, d.hi)
            if lo ~= k.lo or hi ~= k.hi then
                k.lo, k.hi = lo, hi
                changed = true
            end
        elseif #l.deposits < MAX_DEPOSITS then
            l.deposits[#l.deposits + 1] = { name = d.name, amount = d.amount, lo = d.lo, hi = d.hi }
            used[#l.deposits] = true
            added = added + 1
            changed = true
        end
    end
    self:PruneDeposits()
    if changed then ns:Changed("lottery") end
    return added, changed
end

function Lottery:PruneDeposits()
    local l = self:State()
    local cutoff, kept = Util.Now() - KEEP, {}
    for _, d in ipairs(l.deposits) do
        if d.hi >= cutoff then kept[#kept + 1] = d end
    end
    l.deposits = kept
end

function Lottery:EncodeDeposits(list)
    local parts = {}
    for _, d in ipairs(list) do
        parts[#parts + 1] = table.concat({ Util.Clean(d.name), Sync.B36(d.amount), Sync.B36(d.lo), Sync.B36(d.hi) }, P)
    end
    table.sort(parts)
    return table.concat(parts, L)
end

function Lottery:DecodeDeposits(text)
    local out, now = {}, Util.Now()
    for _, e in ipairs(Util.Split(text or "", L)) do
        local bits = Util.Split(e, P)
        local name = Util.FullName(bits[1])
        local amount, lo, hi = Sync.N36(bits[2]), Sync.N36(bits[3]), Sync.N36(bits[4])
        if name and amount and lo and hi and amount > 0 and amount <= MAX_COPPER and lo > 0
            and hi >= lo and hi - lo <= MAX_WINDOW and hi <= now + FUTURE_SLACK then
            out[#out + 1] = { name = name, amount = amount, lo = lo, hi = hi }
        end
    end
    return out
end

-- Read the guild bank money log. It must have been requested with
-- QueryGuildBankLog and arrived (GUILDBANKLOG_UPDATE) while the vault is open.
function Lottery:ScanLog()
    if not GetNumGuildBankMoneyTransactions or not GetGuildBankMoneyTransaction then return 0 end
    local n = GetNumGuildBankMoneyTransactions() or 0
    local now = Util.Now()
    local sightings = {}
    for i = 1, n do
        local kind, name, amount, years, months, days, hours = GetGuildBankMoneyTransaction(i)
        amount = tonumber(amount)
        if kind == "deposit" and name and name ~= "" and amount and amount > 0
            and (years or 0) == 0 and (months or 0) == 0 then
            local ago = ((days or 0) * 24 + (hours or 0)) * 3600
            sightings[#sightings + 1] = {
                name = Util.FullName(name), amount = amount, lo = now - ago - 3600, hi = now - ago,
            }
        end
    end
    self.lastLogScan = now
    local copy = {}
    for i, s in ipairs(sightings) do copy[i] = s end
    local added, changed = self:MergeSightings(sightings)
    -- Tell whoever is online, so a deposit counts even if nobody else visits the bank.
    if changed then Sync:Broadcast("d", self:EncodeDeposits(copy)) end
    return added
end

-- Note our own deposit the moment it goes through, so it counts even if the
-- money log has scrolled past it before anyone reads the log.
local pendingDeposit
if hooksecurefunc and DepositGuildBankMoney then
    hooksecurefunc("DepositGuildBankMoney", function(amount)
        amount = tonumber(amount)
        if amount and amount > 0 then
            pendingDeposit = { amount = amount, before = GetMoney(), t = Util.Now() }
        end
    end)
end

---------------------------------------------------------------------------
-- The draw
---------------------------------------------------------------------------

-- The deposits in [start, end): unique depositors in the order of their
-- first deposit, and the total.
function Lottery:Window(start, finish)
    local l = self:State()
    local deps = {}
    for _, d in ipairs(l and l.deposits or {}) do
        local w = When(d)
        if w >= start and w < finish then deps[#deps + 1] = { d = d, w = w } end
    end
    table.sort(deps, function(a, b)
        if a.w ~= b.w then return a.w < b.w end
        return lower(a.d.name) < lower(b.d.name)
    end)
    local names, rows, seen, total = {}, {}, {}, 0
    for _, x in ipairs(deps) do
        total = total + x.d.amount
        local row = seen[lower(x.d.name)]
        if not row then
            row = { name = x.d.name, first = x.w, total = 0 }
            seen[lower(x.d.name)] = row
            rows[#rows + 1] = row
            names[#names + 1] = x.d.name
        end
        row.total = row.total + x.d.amount
    end
    return names, total, rows
end

-- Draws sorted by when their week closed, oldest first.
function Lottery:Draws()
    local l = self:State()
    local list = {}
    for _, d in pairs(l and l.draws or {}) do list[#list + 1] = d end
    table.sort(list, function(a, b) return (a["end"] or 0) < (b["end"] or 0) end)
    return list
end

-- Higher is preferred when two copies of one week's draw meet: a paid draw,
-- then the earlier draw.
function Lottery.DrawVersion(d)
    if not d then return -1 end
    if (tonumber(d.paid) or 0) > 0 then return 3000000000 + d.paid end
    return 3000000000 - (tonumber(d.drawn) or 0)
end

-- Pick the winner from a hash of the week and its entries: random enough for
-- a guild lottery, and anyone can check it.
function Lottery.Pick(week, pool)
    if #pool == 0 then return nil end
    local seed = Sync.Hash(week .. "|" .. table.concat(pool, L))
    return pool[(seed % #pool) + 1]
end

function Lottery:DrawWeek(w, rules, now)
    local names, total = self:Window(w.start, w["end"])
    local prize = floor(total * (rules.percent or 5) / 100)
    local d = {
        week = w.week, start = w.start, ["end"] = w["end"], deposited = total, percent = rules.percent,
        prize = prize, entries = names, drawn = now, by = Util.PlayerFullName(),
    }
    local pool = names
    if not rules.repeatWinners and #names > 1 then
        local last
        for _, x in ipairs(self:Draws()) do
            if x["end"] < w["end"] then last = x end
        end
        if last and last.winner then
            pool = {}
            for _, n in ipairs(names) do
                if lower(n) ~= lower(last.winner) then pool[#pool + 1] = n end
            end
        end
    end
    if prize > 0 then d.winner = Lottery.Pick(w.week, pool) end
    return d
end

-- Whether this character's addon should run the draw on its own: only the
-- Banker's does, since the Banker pays. Officers can still /sml draw.
function Lottery:CanDraw()
    return self:Rules().enabled and self:IsBanker()
end

-- Draw every week that has closed and settled but has no draw yet. Returns
-- the new draws.
function Lottery:RunDraws(now)
    local l = self:State()
    local rules = self:Rules()
    if not l or not rules.enabled then return {} end
    now = now or Util.Now()
    local open = self:WeekAt(now - (rules.settle or 0) * 60, rules)
    if not open then return {} end
    local due = {}
    for k = 1, CATCH_UP do
        local w = self:WeekEnding(open.day - 7 * k, rules)
        if w["end"] <= (rules.since or DEFAULT_SINCE) then break end
        if not l.draws[w.week] then table.insert(due, 1, w) end
    end
    local made = {}
    for _, w in ipairs(due) do
        local d = self:DrawWeek(w, rules, now)
        -- A week nobody deposited in has nothing to draw. It is checked again
        -- later, in case a deposit for it is still on its way.
        if #d.entries > 0 then
            l.draws[w.week] = d
            made[#made + 1] = d
            Sync:Broadcast("w" .. w.week)
        end
    end
    if #made > 0 then
        self:PruneDraws()
        self:AnnounceLatest()
        ns:Changed("lottery")
        self:CheckPayout()
    end
    return made
end

function Lottery:PruneDraws()
    local l = self:State()
    local list = self:Draws()
    for i = 1, #list - KEEP_DRAWS do l.draws[list[i].week] = nil end
    local cutoff = Util.Now() - 180 * 86400
    for week, p in pairs(l.payout) do
        if (tonumber(p.mailed or p.withdrawn) or 0) < cutoff then l.payout[week] = nil end
    end
end

-- Print the newest result once.
function Lottery:AnnounceLatest()
    local l, g = self:State()
    local list = self:Draws()
    local last = list[#list]
    if not last or last.week == g.lotteryAnnounced then return end
    g.lotteryAnnounced = last.week
    if last.winner and last.winner ~= "" then
        Util.Print(string.format("Lottery for the week ending %s: %s wins %s (%d %s).",
            Lottery.WeekLabel(last), Util.ShortName(last.winner), Util.FormatGold(last.prize),
            #(last.entries or {}), #(last.entries or {}) == 1 and "entry" or "entries"))
    end
end

---------------------------------------------------------------------------
-- Week view
---------------------------------------------------------------------------

-- The open week's entries: { name, first, total } in order of first deposit.
function Lottery:CurrentEntries()
    local w = self:WeekAt(Util.Now())
    local _, _, rows = self:Window(w.start, w["end"])
    return rows
end

function Lottery:CurrentWeek()
    local rules = self:Rules()
    local w = self:WeekAt(Util.Now(), rules)
    local names, total = self:Window(w.start, w["end"])
    w.entries, w.deposited = names, total
    w.prize = floor(total * (rules.percent or 5) / 100)
    return w
end

local function WeekLabel(d)
    local t = d and d["end"]
    if not t then return d and d.week or "?" end
    return date("%a %b %d", t)
end
Lottery.WeekLabel = WeekLabel

function Lottery:IsPaid(d)
    return (tonumber(d.paid) or 0) > 0
end

function Lottery:StatusText()
    local rules = self:Rules()
    if not rules.enabled then return "The weekly lottery is turned off (officers: /sml lottery on)." end
    local parts = {}
    local cur = self:CurrentWeek()
    parts[#parts + 1] = string.format("This week: %d %s, %s deposited, prize %s. Draw %s.",
        #cur.entries, #cur.entries == 1 and "entry" or "entries",
        Util.FormatGold(cur.deposited), Util.FormatGold(cur.prize), date("%a %b %d %I:%M %p", cur.drawAt))
    local list = self:Draws()
    local last = list[#list]
    if last then
        if last.winner and last.winner ~= "" then
            parts[#parts + 1] = string.format("Last winner: %s, %s (%s).", Util.ShortName(last.winner),
                Util.FormatGold(last.prize), self:IsPaid(last) and "paid" or "not paid yet")
        else
            parts[#parts + 1] = "Last week had no entries."
        end
    end
    local banker = self:Banker()
    parts[#parts + 1] = "Banker: " .. (banker and Util.ShortName(banker) or "not set (/sml banker)")
    return table.concat(parts, "  ")
end

function Lottery:RulesText()
    local r = self:Rules()
    return string.format("%s%% of the week's deposits. The week closes %s at %s %s, drawn %d min later. Repeat winners %s.%s",
        tostring(r.percent), WEEKDAYS[r.day] or "?", r.at, r.zone, r.settle or 0,
        r.repeatWinners and "allowed" or "not allowed",
        (r.by and r.by ~= "") and (" Set by " .. Util.ShortName(r.by) .. ".") or " (defaults)")
end

function Lottery:PrintStatus()
    Util.Print(self:StatusText())
    print("  Rules: " .. self:RulesText())
    local draws = self:Draws()
    for i = #draws, math.max(1, #draws - 4), -1 do
        local d = draws[i]
        print(string.format("  Week ending %s: %s, %s of %s deposited, %d %s%s", WeekLabel(d),
            (d.winner and d.winner ~= "") and Util.ShortName(d.winner) or "no winner",
            Util.FormatGold(d.prize), Util.FormatGold(d.deposited), #(d.entries or {}),
            #(d.entries or {}) == 1 and "entry" or "entries",
            (d.winner and d.winner ~= "") and (self:IsPaid(d) and ", paid" or ", unpaid") or ""))
    end
end

function Lottery:ExportCSV()
    local lines = { "Week,Winner,Prize (copper),Deposited (copper),Entries,Paid" }
    for _, d in ipairs(self:Draws()) do
        lines[#lines + 1] = string.format("%s,\"%s\",%d,%d,%d,%s", d.week or "", d.winner or "",
            d.prize or 0, d.deposited or 0, #(d.entries or {}), self:IsPaid(d) and "yes" or "no")
    end
    return table.concat(lines, "\n")
end

---------------------------------------------------------------------------
-- Officer settings: /sml lottery <setting> <value>, /sml draw
---------------------------------------------------------------------------

local function CopyRules(r)
    local t = {}
    for k, v in pairs(r) do t[k] = v end
    return t
end

local SETTINGS_HELP = "Settings: on, off, percent <1-100>, day <weekday>, time <HH:MM 24-hour>, zone <"
    .. "Pacific|Mountain|Arizona|Central|Eastern|UTC>, delay <minutes>, repeat <on|off>"

function Lottery:Configure(input)
    local key, value = string.match(input or "", "^%s*(%S+)%s*(.-)%s*$")
    key = lower(key)
    if key == "" or key == "help" then
        Util.Print(self:RulesText())
        print("  " .. SETTINGS_HELP)
        return
    end
    if not self:State() then Util.Print("You are not in a guild.") return end
    if not self:CanChooseBanker() then
        Util.Print("Only officers can change the lottery settings.")
        return
    end
    local r = CopyRules(self:Rules())
    local v = lower(value)
    if key == "on" or key == "off" then
        if key == "on" and not r.enabled then r.since = Util.Now() end
        r.enabled = key == "on"
    elseif key == "percent" then
        local n = tonumber((string.gsub(value, "%%", "")))
        if not n or n <= 0 or n > 100 then Util.Print("Percent must be above 0 and at most 100.") return end
        r.percent = n
    elseif key == "day" then
        local found
        for i, name in ipairs(WEEKDAYS) do
            if v ~= "" and (lower(name) == v or lower(string.sub(name, 1, 3)) == v) then found = i end
        end
        if not found then Util.Print("Day must be a weekday name, such as Sunday.") return end
        r.day = found
    elseif key == "time" then
        local h, m = ParseAt(value)
        if not h then Util.Print("Time must be HH:MM on a 24-hour clock, such as 21:00.") return end
        r.at = string.format("%02d:%02d", h, m)
    elseif key == "zone" then
        local found
        for name in pairs(ZONES) do if lower(name) == v then found = name end end
        if not found then Util.Print("Zone must be Pacific, Mountain, Arizona, Central, Eastern or UTC.") return end
        r.zone = found
    elseif key == "delay" then
        local n = tonumber(value)
        if not n or n < 0 or n > 1440 then Util.Print("Delay must be 0 to 1440 minutes.") return end
        r.settle = floor(n)
    elseif key == "repeat" then
        if v ~= "on" and v ~= "off" then Util.Print("Use /sml lottery repeat on, or off.") return end
        r.repeatWinners = v == "on"
    else
        Util.Print("Unknown lottery setting. " .. SETTINGS_HELP)
        return
    end
    r.time = math.max(Util.Now(), (self:Rules().time or 0) + 1)
    r.by = Util.PlayerFullName()
    local l = self:State()
    l.rules = r
    Sync:Broadcast("r")
    Util.Print("Lottery rules: " .. self:RulesText())
    ns:Changed("lottery")
end

function Lottery:DrawNow()
    if not self:State() then Util.Print("You are not in a guild.") return end
    if not self:Rules().enabled then Util.Print("The lottery is turned off.") return end
    if not (self:IsBanker() or self:CanChooseBanker()) then
        Util.Print("Only the Guild Banker or an officer can run the draw.")
        return
    end
    local made = self:RunDraws()
    if #made == 0 then
        local w = self:CurrentWeek()
        Util.Print("No week is waiting to be drawn. This week's draw is " .. date("%a %b %d %I:%M %p", w.drawAt) .. ".")
    end
end

---------------------------------------------------------------------------
-- Sync stores
---------------------------------------------------------------------------

local function ValidWeek(week) return string.match(week or "", "^%d%d%d%d%-%d%d%-%d%d$") ~= nil end

Sync:Register("k", {
    Keys = function()
        local l = Lottery:State()
        return (l and l.banker) and { k = l.banker.time or 0 } or {}
    end,
    Encode = function()
        local b = Lottery:State().banker
        return Util.Clean(b.name) .. F .. Util.Clean(b.by)
    end,
    Apply = function(_, ver, data, sender)
        local l = Lottery:State()
        if ver > Util.Now() + FUTURE_SLACK or ver <= (l.banker and l.banker.time or 0) then return false end
        local f = Util.Split(data, F)
        l.banker = { name = f[1] or "", time = ver, by = (f[2] and f[2] ~= "") and f[2] or sender }
        ns:Changed("lottery")
        Lottery:CheckPayout()
        return true
    end,
})

Sync:Register("r", {
    Keys = function()
        local l = Lottery:State()
        return (l and l.rules) and { r = l.rules.time or 0 } or {}
    end,
    Encode = function()
        local r = Lottery:Rules()
        return table.concat({ r.enabled and 1 or 0, r.percent, r.day, r.at, r.zone, r.settle,
            r.repeatWinners and 1 or 0, Sync.B36(r.since), Util.Clean(r.by) }, F)
    end,
    Apply = function(_, ver, data, sender)
        local l = Lottery:State()
        if ver > Util.Now() + FUTURE_SLACK or ver <= (l.rules and l.rules.time or 0) then return false end
        local f = Util.Split(data, F)
        local r = {
            enabled = f[1] == "1", percent = tonumber(f[2]), day = tonumber(f[3]), at = f[4], zone = f[5],
            settle = tonumber(f[6]), repeatWinners = f[7] == "1", since = Sync.N36(f[8]) or DEFAULT_SINCE,
            time = ver, by = (f[9] and f[9] ~= "") and f[9] or sender,
        }
        if not r.percent or r.percent <= 0 or r.percent > 100 or not WEEKDAYS[r.day or 0] or not ParseAt(r.at)
            or not ZONES[r.zone or ""] or not r.settle or r.settle < 0 or r.settle > 1440 then
            return false
        end
        l.rules = r
        ns:Changed("lottery")
        return true
    end,
})

Sync:Register("w", {
    Keys = function()
        local l = Lottery:State()
        local keys = {}
        for week, d in pairs(l and l.draws or {}) do keys["w" .. week] = Lottery.DrawVersion(d) end
        return keys
    end,
    Encode = function(key)
        local d = Lottery:State().draws[string.sub(key, 2)]
        if not d then return nil end
        local names = {}
        for i, n in ipairs(d.entries or {}) do names[i] = Util.Clean(n) end
        return table.concat({ Sync.B36(d.start), Sync.B36(d["end"]), d.deposited or 0, d.percent or 0,
            d.prize or 0, Util.Clean(d.winner), Sync.B36(d.drawn), Sync.B36(d.paid), Util.Clean(d.paidBy),
            Util.Clean(d.by), table.concat(names, L) }, F)
    end,
    Apply = function(key, ver, data, sender)
        local week = string.sub(key, 2)
        local l = Lottery:State()
        if not ValidWeek(week) then return false end
        local f = Util.Split(data, F)
        local d = {
            week = week, start = Sync.N36(f[1]), ["end"] = Sync.N36(f[2]), deposited = tonumber(f[3]) or 0,
            percent = tonumber(f[4]), prize = tonumber(f[5]) or 0, winner = (f[6] ~= "") and f[6] or nil,
            drawn = Sync.N36(f[7]) or 0, paid = Sync.N36(f[8]) or 0, paidBy = (f[9] ~= "") and f[9] or nil,
            by = (f[10] and f[10] ~= "") and f[10] or sender, entries = {},
        }
        for _, n in ipairs(Util.Split(f[11] or "", L)) do
            if n ~= "" then d.entries[#d.entries + 1] = n end
        end
        if d.paid == 0 then d.paid = nil end
        local now = Util.Now()
        if not d.start or not d["end"] or d["end"] > now + FUTURE_SLACK or d.drawn > now + FUTURE_SLACK
            or (d.paid or 0) > now + FUTURE_SLACK or d.prize < 0 or d.prize > MAX_COPPER then
            return false
        end
        if Lottery.DrawVersion(d) <= Lottery.DrawVersion(l.draws[week]) then return false end
        l.draws[week] = d
        Lottery:PruneDraws()
        Lottery:AnnounceLatest()
        ns:Changed("lottery")
        Lottery:CheckPayout()
        return true
    end,
})

Sync:Register("d", {
    set = true,
    Keys = function()
        local l = Lottery:State()
        if not l then return {} end
        Lottery:PruneDeposits()
        if #l.deposits == 0 then return {} end
        return { d = Sync.Hash(Lottery:EncodeDeposits(l.deposits)) }
    end,
    Encode = function()
        return Lottery:EncodeDeposits(Lottery:State().deposits)
    end,
    Apply = function(_, _, data)
        local _, changed = Lottery:MergeSightings(Lottery:DecodeDeposits(data))
        return changed
    end,
})

---------------------------------------------------------------------------
-- Guild Banker
---------------------------------------------------------------------------

function Lottery:Banker()
    local l = self:State()
    local b = l and l.banker
    if b and b.name and b.name ~= "" then return b.name end
    return nil
end

function Lottery:IsBanker()
    local b = self:Banker()
    return b ~= nil and lower(Util.FullName(b)) == lower(Util.PlayerFullName())
end

function Lottery:CanChooseBanker()
    if C_GuildInfo and C_GuildInfo.CanEditOfficerNote then return C_GuildInfo.CanEditOfficerNote() end
    if CanEditOfficerNote then return CanEditOfficerNote() end
    return true
end

-- /sml banker [name | clear]
function Lottery:SetBanker(arg)
    local l = self:State()
    if not l then Util.Print("You are not in a guild.") return end
    if not self:CanChooseBanker() then
        Util.Print("Only officers can choose the Guild Banker.")
        return
    end
    arg = arg or ""
    local name
    if lower(arg) == "clear" or lower(arg) == "none" then
        name = ""
    elseif arg == "" then
        name = Util.PlayerFullName()
    else
        name = Util.FullName(arg)
    end
    l.banker = { name = name, time = math.max(Util.Now(), (l.banker and l.banker.time or 0) + 1), by = Util.PlayerFullName() }
    Sync:Broadcast("k")
    if name == "" then
        Util.Print("No Guild Banker is set now. Lottery weeks won't be drawn or paid until one is (or an officer uses /sml draw).")
    else
        Util.Print(Util.ShortName(name) .. " is now the Guild Banker and will draw and pay the lottery.")
    end
    ns:Changed("lottery")
    self:CheckPayout()
end

---------------------------------------------------------------------------
-- Paying the winner
---------------------------------------------------------------------------

local vaultOpen, mailOpen = false, false
local pendingWithdraw, pendingMail

-- The oldest drawn prize that nobody has paid yet.
function Lottery:Due()
    for _, d in ipairs(self:Draws()) do
        if d.winner and d.winner ~= "" and (tonumber(d.prize) or 0) > 0 and not self:IsPaid(d) then
            return d
        end
    end
    return nil
end

function Lottery:Progress(d)
    local l = self:State()
    l.payout[d.week] = l.payout[d.week] or {}
    local p = l.payout[d.week]
    -- Without a guild vault (bank alt mode) the Banker pays from their own bags.
    if not p.withdrawn and not WithdrawGuildBankMoney then
        p.withdrawn, p.noVault = Util.Now(), true
    end
    return p
end

-- Where to send the mail: bare name on our own realm, Name-Realm elsewhere.
function Lottery:Recipient(winner)
    local short = Util.ShortName(winner)
    local realm = string.match(winner, "^[^%-]+%-(.+)$")
    if not realm or Util.CanonRealm(realm) == Util.CanonRealm(Util.RealmName()) then return short end
    return short .. "-" .. realm
end

function Lottery:CheckPayout()
    local d = self:IsBanker() and self:Due() or nil
    self.due = d
    if not d then
        if self.window then self.window:Hide() end
        return
    end
    self:BuildWindow()
    self.window:Show()
    self:RefreshWindow()
end

function Lottery:Withdraw()
    local d = self.due
    if not d then return end
    local p = self:Progress(d)
    if p.withdrawn or pendingWithdraw then return end
    if not vaultOpen then Util.Print("Open the guild bank first.") return end
    local amount = tonumber(d.prize)
    if CanWithdrawGuildBankMoney and not CanWithdrawGuildBankMoney() then
        Util.Print("Your guild rank can't withdraw gold from the guild bank.")
        return
    end
    local bankMoney = GetGuildBankMoney and GetGuildBankMoney()
    if bankMoney and bankMoney < amount then
        Util.Print("The guild bank only has " .. Util.FormatGold(bankMoney) .. ", not enough for the prize.")
        return
    end
    local limit = GetGuildBankWithdrawMoney and GetGuildBankWithdrawMoney()
    if limit and limit >= 0 and limit < amount then
        Util.Print("You can withdraw only " .. Util.FormatGold(limit) .. " more today. Ask the Guild Master to raise the limit, or try again tomorrow.")
        return
    end
    pendingWithdraw = { week = d.week, before = GetMoney(), amount = amount, t = Util.Now() }
    WithdrawGuildBankMoney(amount)
    self:RefreshWindow()
end

function Lottery:Mail()
    local d = self.due
    if not d then return end
    local p = self:Progress(d)
    if not p.withdrawn or p.mailed or pendingMail then return end
    if not mailOpen then Util.Print("Open a mailbox first.") return end
    local amount = tonumber(d.prize)
    if GetMoney() < amount + POSTAGE then
        Util.Print("You need " .. Util.FormatGold(amount + POSTAGE) .. " on you (the prize plus postage).")
        return
    end
    if ClearSendMail then ClearSendMail() end -- nothing else should ride along
    if SetSendMailMoney(amount) == false then
        Util.Print("The game refused the mail amount.")
        return
    end
    pendingMail = { week = d.week, t = Util.Now() }
    local body = string.format("Congratulations! You won the Silvermyst Smugglers guild bank lottery for the week ending %s: %s.",
        WeekLabel(d), Util.FormatGold(amount))
    SendMail(self:Recipient(d.winner), SUBJECT, body)
    self:RefreshWindow()
end

function Lottery:Finish(d)
    local l = self:State()
    local now, me = Util.Now(), Util.PlayerFullName()
    d.paid, d.paidBy = now, me
    l.draws[d.week] = d
    Sync:Broadcast("w" .. d.week)
    if SendChatMessage then
        SendChatMessage(string.format("Silvermyst lottery: %s won %s for the week ending %s, out of %d %s. Winnings sent by mail. Congratulations!",
            Util.ShortName(d.winner), Util.FormatGold(d.prize), WeekLabel(d), #(d.entries or {}),
            #(d.entries or {}) == 1 and "entry" or "entries"), "GUILD")
    end
    Util.Print("Lottery prize for the week ending " .. WeekLabel(d) .. " is paid.")
    ns:Changed("lottery")
    self:CheckPayout() -- closes the window, or moves on to an older unpaid week
end

local function OnMoney()
    local money = GetMoney()
    if pendingDeposit then
        if money <= pendingDeposit.before - pendingDeposit.amount then
            local t = pendingDeposit.t
            local mine = { name = Util.PlayerFullName(), amount = pendingDeposit.amount, lo = t, hi = t }
            Lottery:MergeSightings({ mine })
            Sync:Broadcast("d", Lottery:EncodeDeposits({ mine }))
            pendingDeposit = nil
        elseif Util.Now() - pendingDeposit.t > 15 then
            pendingDeposit = nil
        end
    end
    if pendingWithdraw then
        if money >= pendingWithdraw.before + pendingWithdraw.amount then
            local d = Lottery.due
            if d and d.week == pendingWithdraw.week then
                Lottery:Progress(d).withdrawn = Util.Now()
            end
            pendingWithdraw = nil
            Lottery:RefreshWindow()
        elseif Util.Now() - pendingWithdraw.t > 15 then
            pendingWithdraw = nil
            Lottery:RefreshWindow()
        end
    end
end

---------------------------------------------------------------------------
-- Payout window
---------------------------------------------------------------------------

function Lottery:BuildWindow()
    if self.window then return end
    local f = CreateFrame("Frame", "SilvermystLedgerPayout", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(400, 210)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 140)
    f:SetFrameStrata("DIALOG")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    -- No close button and no Escape: it stays until the prize is paid.
    local close = f.CloseButton
    if type(close) ~= "table" then close = _G["SilvermystLedgerPayoutCloseButton"] end
    if type(close) == "table" and close.Hide then close:Hide() end
    f:SetScript("OnHide", function()
        if Lottery.due then
            ns:After(0.5, function() if Lottery.due then f:Show() end end)
        end
    end)

    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.title:SetPoint("TOP", f, "TOP", 0, -5)
    f.title:SetText("Pay the lottery winner")

    f.body = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.body:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -34)
    f.body:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -34)
    f.body:SetJustifyH("LEFT")

    local function Step(y, label, onClick)
        local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(150, 24)
        b:SetPoint("TOPLEFT", f, "TOPLEFT", 16, y)
        b:SetText(label)
        b:SetScript("OnClick", onClick)
        local s = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        s:SetPoint("LEFT", b, "RIGHT", 10, 0)
        s:SetPoint("RIGHT", f, "RIGHT", -14, 0)
        s:SetJustifyH("LEFT")
        b.status = s
        return b
    end
    f.withdraw = Step(-110, "Withdraw Winnings", function() Lottery:Withdraw() end)
    f.mail = Step(-145, "Mail Winnings", function() Lottery:Mail() end)

    f.foot = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.foot:SetPoint("BOTTOM", f, "BOTTOM", 0, 12)
    f.foot:SetText("This window stays open until both steps are done.")
    self.window = f
end

local DONE = "|cff40ff40Done|r"

function Lottery:RefreshWindow()
    local f, d = self.window, self.due
    if not f or not d then return end
    -- Neither mail event came back: let the Banker try again.
    if pendingMail and Util.Now() - pendingMail.t > 30 then pendingMail = nil end
    local p = self:Progress(d)
    f.body:SetText(string.format("%s won the lottery for the week ending %s.\nPrize: %s (%g%% of %s deposited by %d %s).",
        Util.ShortName(d.winner), WeekLabel(d), Util.FormatGold(d.prize), d.percent or 5,
        Util.FormatGold(d.deposited), #(d.entries or {}), #(d.entries or {}) == 1 and "member" or "members"))

    if p.withdrawn then
        f.withdraw:SetEnabled(false)
        f.withdraw.status:SetText(p.noVault and (DONE .. ": no guild vault, paying from your own gold") or DONE)
    elseif pendingWithdraw then
        f.withdraw:SetEnabled(false)
        f.withdraw.status:SetText("Withdrawing...")
    else
        f.withdraw:SetEnabled(vaultOpen)
        f.withdraw.status:SetText(vaultOpen and ("Take " .. Util.FormatGold(d.prize) .. " from the guild bank")
            or "Open the guild bank to use this")
    end

    if p.mailed then
        f.mail:SetEnabled(false)
        f.mail.status:SetText(DONE)
    elseif pendingMail then
        f.mail:SetEnabled(false)
        f.mail.status:SetText("Sending...")
    elseif not p.withdrawn then
        f.mail:SetEnabled(false)
        f.mail.status:SetText("Withdraw the winnings first")
    else
        f.mail:SetEnabled(mailOpen)
        f.mail.status:SetText(mailOpen and ("Send " .. Util.FormatGold(d.prize) .. " to " .. self:Recipient(d.winner))
            or "Open a mailbox to use this")
    end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local function Listen(ev, fn) pcall(ns.On, ns, ev, fn) end
local PIT = Enum and Enum.PlayerInteractionType
local GUILD_BANKER = PIT and PIT.GuildBanker
local MAIL_INFO = PIT and PIT.MailInfo

local logPending = false
local function QueryLogSoon(delay)
    if logPending or not QueryGuildBankLog then return end
    logPending = true
    ns:After(delay or 1, function()
        logPending = false
        if vaultOpen then QueryGuildBankLog(LOG_TAB) end
    end)
end

local function VaultOpened()
    if vaultOpen then return end
    vaultOpen = true
    QueryLogSoon(1)
    Lottery:RefreshWindow()
end
local function VaultClosed()
    vaultOpen = false
    Lottery:RefreshWindow()
end
local function MailOpened() mailOpen = true Lottery:RefreshWindow() end
local function MailClosed() mailOpen = false Lottery:RefreshWindow() end

Listen("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(_, kind)
    if GUILD_BANKER and kind == GUILD_BANKER then VaultOpened() end
    if MAIL_INFO and kind == MAIL_INFO then MailOpened() end
end)
Listen("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
    if GUILD_BANKER and kind == GUILD_BANKER then VaultClosed() end
    if MAIL_INFO and kind == MAIL_INFO then MailClosed() end
end)
Listen("GUILDBANKFRAME_OPENED", VaultOpened)
Listen("GUILDBANKFRAME_CLOSED", VaultClosed)
Listen("GUILDBANKLOG_UPDATE", function() if vaultOpen then Lottery:ScanLog() end end)
Listen("GUILDBANK_UPDATE_MONEY", function() if vaultOpen then QueryLogSoon(2) end end)
Listen("MAIL_SHOW", MailOpened)
Listen("MAIL_CLOSED", MailClosed)
Listen("PLAYER_MONEY", OnMoney)
Listen("MAIL_SEND_SUCCESS", function()
    if not pendingMail then return end
    local d = Lottery.due
    pendingMail = nil
    if d then
        Lottery:Progress(d).mailed = Util.Now()
        Lottery:Finish(d)
    end
end)
Listen("MAIL_FAILED", function()
    if not pendingMail then return end
    pendingMail = nil
    Util.Print("Sending the lottery winnings failed. Check the name and your gold, then try again.")
    Lottery:RefreshWindow()
end)

-- Once a minute, the Banker's (or with no Banker, an officer's) addon draws
-- any week that is due. The first check waits for the login sync.
local function Tick()
    if IsInGuild() and ns.db and Lottery:CanDraw() then Lottery:RunDraws() end
    ns:After(60, Tick)
end

ns:On("PLAYER_LOGIN", function()
    ns:After(8, function() if IsInGuild() then Lottery:CheckPayout() end end)
    ns:After(90, Tick)
end)
