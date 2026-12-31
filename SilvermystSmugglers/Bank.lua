-- Silvermyst Smugglers: the guild bank's gold, and what went in and out.
--
-- The game shows its balance and its money log only while someone has the bank
-- open, so whoever opens it with the addon on records both for everyone.
--
-- The log holds the last 25 or so lines and gives each line's age in whole
-- hours, never a time. So a line is kept as the hour it must have fallen in
-- (lo to hi), and two people's readings of one line are recognised by who,
-- what, how much and hours that overlap. Two equal deposits in one hour stay
-- two: lines read together in one scan are never taken for each other.

local _, ns = ...
local Util = ns.Util

local Bank = {}
ns.Bank = Bank

local HOUR, DAY = 3600, 86400
local KINDS = { deposit = "d", withdraw = "w", repair = "r", withdrawForTab = "t", buyTab = "t" }
Bank.KIND_NAMES = { d = "Deposit", w = "Withdrawal", r = "Repairs", t = "Bank tab" }

local open = false
local lastScan, lastLines
local tabLines = {}             -- the log's lines about tabs, as the game gave them
local buying                    -- { time, count, cost }: this player just bought a tab

function Bank:Describe()
    if not GetNumGuildBankMoneyTransactions then return "this client has no guild bank money log" end
    return lastScan and ("read " .. (Util.Now() - lastScan) .. " s ago, " .. lastLines .. " log lines, "
        .. (Util.Try(GetNumGuildBankTabs) or "?") .. " tabs, tab lines: " .. (tabLines[1] and table.concat(tabLines, "; ") or "none"))
        or "not opened this session"
end

---------------------------------------------------------------------------
-- Telling readings of the same line from different lines
---------------------------------------------------------------------------

local resolved

local function GroupOf(r) return r.kind .. "|" .. r.name .. "|" .. string.format("%.0f", r.amount) end

-- Every known line once: { kind, name, amount, lo, hi, key }, oldest first.
-- Worked out from the readings alone, in an order all copies share, so every
-- member sees the same totals.
function Bank:Lines()
    if resolved then return resolved end
    local readings = {}
    for key, rec in pairs(ns.Store:All("tx")) do readings[#readings + 1] = { key = key, rec = rec } end
    table.sort(readings, function(a, b)
        if a.rec.hi ~= b.rec.hi then return a.rec.hi < b.rec.hi end
        if a.rec.lo ~= b.rec.lo then return a.rec.lo < b.rec.lo end
        return a.key < b.key
    end)
    local out, groups = {}, {}
    for _, r in ipairs(readings) do
        local rec = r.rec
        local group = GroupOf(rec)
        local apart = {}
        for _, key in ipairs(Util.Split(rec.apart or "", ",")) do apart[key] = true end
        local home
        for _, line in ipairs(groups[group] or {}) do
            local fits = math.max(line.lo, rec.lo) < math.min(line.hi, rec.hi)
                and not line.scans[rec.scan] and not line.apart[r.key]
            if fits then
                for _, key in ipairs(line.keys) do
                    if apart[key] then fits = false end
                end
            end
            if fits then home = line break end
        end
        if home then
            home.lo, home.hi = math.max(home.lo, rec.lo), math.min(home.hi, rec.hi)
        else
            home = { kind = rec.kind, name = rec.name, amount = rec.amount, lo = rec.lo, hi = rec.hi,
                key = r.key, keys = {}, scans = {}, apart = {} }
            groups[group] = groups[group] or {}
            table.insert(groups[group], home)
            out[#out + 1] = home
        end
        home.keys[#home.keys + 1] = r.key
        home.scans[rec.scan] = true
        for key in pairs(apart) do home.apart[key] = true end
    end
    table.sort(out, function(a, b)
        if a.hi ~= b.hi then return a.hi < b.hi end
        return a.key < b.key
    end)
    resolved = out
    return out
end

ns:Listen("tx", function() resolved = nil end)

---------------------------------------------------------------------------
-- Reading the bank
---------------------------------------------------------------------------

-- entries: { kind, name, amount, lo, hi } as one scan showed them.
function Bank:AddScan(entries, scan)
    local groups = {}
    for _, e in ipairs(entries) do
        local g = GroupOf(e)
        groups[g] = groups[g] or {}
        table.insert(groups[g], e)
    end
    local known = {}
    for _, line in ipairs(self:Lines()) do
        local g = GroupOf(line)
        if groups[g] then
            known[g] = known[g] or {}
            table.insert(known[g], line)
        end
    end
    local fresh = {}
    for g, list in pairs(groups) do
        table.sort(list, function(a, b) return a.hi < b.hi end)
        local taken = {}
        for _, e in ipairs(list) do
            local match
            for _, line in ipairs(known[g] or {}) do
                if not taken[line] and math.max(line.lo, e.lo) < math.min(line.hi, e.hi) then
                    match = line
                    break
                end
            end
            if match then taken[match] = true else fresh[#fresh + 1] = e end
        end
    end
    for _, e in ipairs(fresh) do
        local apart = {}
        for _, line in ipairs(known[GroupOf(e)] or {}) do
            if math.max(line.lo, e.lo) < math.min(line.hi, e.hi) then apart[#apart + 1] = line.key end
        end
        e.scan, e.apart = scan, table.concat(apart, ",")
        ns.Store:Put("tx", ns.Store:NewKey(), e)
    end
    return #fresh
end

---------------------------------------------------------------------------
-- Tabs. Which tab a line of the log is about isn't said, but tabs are only
-- ever added: the newest purchase is the highest tab, the one before it the
-- next, and so on. Each tab is one event of the Timeline, under one key.
---------------------------------------------------------------------------

local KNOWN, UNSURE = "INV_Misc_Bag_10", "INV_Misc_Bag_09" -- (the icon also tells which of the two it is)

local function NoteTab(tab, icon, time, title, desc)
    local key = "tab" .. tab
    local old = ns.Store:Get("event", key)
    if old and (old.deleted == 1 or old.icon == KNOWN or icon == UNSURE) then return end
    ns.Store:Put("event", key, { author = ns.GUILD, kind = "t", title = title, desc = desc, icon = icon, time = time })
end

local function NoteBuyer(tab, name, time, cost)
    NoteTab(tab, KNOWN, time, name .. " bought guild bank tab " .. tab, (cost or 0) > 0 and "For " .. Util.Money(cost) or "")
end

-- The log can tell one purchase in two lines: what was taken from the guild's
-- gold, and the tab. raw: { kind, name, amount, lo, hi }, as the log has them.
-- Returns the purchases, newest first.
local function Purchases(raw)
    local out = {}
    for i = #raw, 1, -1 do
        local l, p = raw[i], out[#out]
        if p and not p.both and p.kind ~= l.kind and p.name == l.name and p.hi == l.hi then
            p.both, p.amount = true, math.max(p.amount, l.amount)
        else
            out[#out + 1] = { kind = l.kind, name = l.name, amount = l.amount, lo = l.lo, hi = l.hi }
        end
    end
    return out
end

local function ReadTabs(purchases)
    local count, now = Util.Try(GetNumGuildBankTabs), Util.Now()
    if type(count) ~= "number" then return end
    if buying and count > buying.count then
        NoteBuyer(count, Util.Me(), buying.time, buying.cost)
        buying = nil
    end
    local before = ns.db.bankTabs
    local tab = count
    for _, p in ipairs(purchases) do
        -- (A line from before we last counted isn't about a tab added since.)
        if before and p.hi < before.time then tab = math.min(tab, before.count) end
        if tab < 1 then break end
        NoteBuyer(tab, p.name, math.min(p.hi, now), p.amount)
        tab = tab - 1
    end
    -- More tabs than last time, and the log doesn't say how.
    if before then
        for new = before.count + 1, count do
            NoteTab(new, UNSURE, now, "Guild bank tab " .. new .. " was bought", "Some time after " .. date("%b %d, %Y", before.time))
        end
    end
    if not before or count >= before.count then ns.db.bankTabs = { count = count, time = now } end
end

ns:Listen("ready", function()
    if not hooksecurefunc or not BuyGuildBankTab then return end
    hooksecurefunc("BuyGuildBankTab", function()
        if ns:Active() then
            buying = { time = Util.Now(), count = Util.Try(GetNumGuildBankTabs) or 0, cost = Util.Try(GetGuildBankTabCost) }
        end
    end)
end)

local function ReadLog()
    if not open or not ns:Active() then return end
    local now = Util.Now()
    local entries, raw = {}, {}
    tabLines = {}
    for i = 1, Util.Try(GetNumGuildBankMoneyTransactions) or 0 do
        local kind, name, amount, years, months, days, hours = Util.Try(GetGuildBankMoneyTransaction, i)
        name = Util.Name(name)
        amount = tonumber(amount)
        local isTab = name and (kind == "buyTab" or kind == "withdrawForTab")
        if isTab or KINDS[kind] and name and amount and amount > 0 then
            local age = ((years or 0) * 365 + (months or 0) * 30 + (days or 0)) * DAY + (hours or 0) * HOUR
            -- (Months and years are rounded by the game: allow for it.)
            local slack = ((years or 0) * 6 + (months or 0)) * DAY
            local line = { kind = KINDS[kind], name = name, amount = amount or 0,
                lo = now - age - HOUR - slack, hi = now - age + slack }
            if isTab then
                line.kind = kind
                raw[#raw + 1] = line
                tabLines[#tabLines + 1] = kind .. " " .. tostring(amount)
            else
                entries[#entries + 1] = line
            end
        end
    end
    -- On Forever tabs are paid from the guild's gold, whichever way the log puts it.
    local purchases = Purchases(raw)
    for _, p in ipairs(purchases) do
        if p.amount > 0 then
            entries[#entries + 1] = { kind = "t", name = p.name, amount = p.amount, lo = p.lo, hi = p.hi }
        end
    end
    lastScan, lastLines = now, #entries
    Bank:AddScan(entries, (Util.Me() or "?") .. " " .. now)
    ReadTabs(purchases)
end

-- One balance is kept per hour (the latest), and only when it changed or the
-- last one is most of a day old.
function Bank:AddBalance(money)
    local now = Util.Now()
    local series = self:Balances()
    local last = series[#series]
    if last and last.money == money and now - last.time < 20 * HOUR then return end
    ns.Store:Put("bal", "h" .. math.floor(now / HOUR), { money = money, by = Util.Me() })
end

local function ReadMoney()
    if not open or not ns:Active() then return end
    local money = Util.Try(GetGuildBankMoney)
    if type(money) == "number" then Bank:AddBalance(money) end
end

local asking = false
local function Refresh()
    if asking then return end
    asking = true
    ns:After(1, function()
        asking = false
        if not open then return end
        ReadMoney()
        Util.Try(QueryGuildBankLog, (MAX_GUILDBANK_TABS or 8) + 1)
    end)
end

local GUILD_BANKER = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.GuildBanker or 10
local function Opened() open = true Refresh() end
local function Closed() open = false end
ns:On("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(kind) if kind == GUILD_BANKER then Opened() end end)
ns:On("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(kind) if kind == GUILD_BANKER then Closed() end end)
ns:On("GUILDBANKFRAME_OPENED", Opened)
ns:On("GUILDBANKFRAME_CLOSED", Closed)
ns:On("GUILDBANK_UPDATE_MONEY", function() if open then Refresh() end end)
ns:On("GUILDBANK_UPDATE_TABS", function() if open then Refresh() end end)
ns:On("GUILDBANKLOG_UPDATE", ReadLog)

---------------------------------------------------------------------------
-- Figures for the window
---------------------------------------------------------------------------

-- { time, money, by }, oldest first.
function Bank:Balances()
    local out = {}
    for _, rec in pairs(ns.Store:All("bal")) do
        out[#out + 1] = { time = rec.ver, money = rec.money, by = rec.by }
    end
    table.sort(out, function(a, b) return a.time < b.time end)
    return out
end

local function Change(line) return line.kind == "d" and line.amount or -line.amount end

-- The balance over time as far back as it can be known: { time, money, by },
-- and worked = true where it's worked out from the money log, not read. The
-- log reaches back past the first reading, so undoing its lines one by one
-- gives the balance before each. Between two readings its lines are filled in
-- only where they explain the whole difference.
local history
ns:Listen("tx", function() history = nil end)
ns:Listen("bal", function() history = nil end)

function Bank:History()
    if history then return history end
    local reads, lines = self:Balances(), self:Lines()
    if #reads == 0 then return {} end
    local out, at = {}, 1
    local first = reads[1]
    -- (The log is read a moment after the balance: a line can end just past it.)
    local money, back = first.money, {}
    for i = #lines, 1, -1 do
        local line = lines[i]
        if line.hi <= first.time + 60 then
            back[#back + 1] = { time = math.min(line.hi, first.time - 1), money = money, worked = true }
            money = money - Change(line)
            if money < 0 then -- (something the log doesn't show came in between: no further)
                money = nil
                break
            end
            back[#back].before, back[#back].start = money, line.lo
        end
    end
    local oldest = back[#back]
    if oldest and money then out[1] = { time = oldest.start, money = oldest.before, worked = true } end
    for i = #back, 1, -1 do out[#out + 1] = { time = back[i].time, money = back[i].money, worked = true } end
    for i, read in ipairs(reads) do
        out[#out + 1] = read
        local following = reads[i + 1]
        if following then
            local between, total = {}, read.money
            while lines[at] and lines[at].hi <= following.time do -- (lines are in the order they end)
                local line = lines[at]
                if line.lo >= read.time then
                    total = total + Change(line)
                    between[#between + 1] = { time = line.hi, money = total, worked = true }
                end
                at = at + 1
            end
            if total == following.money then
                for _, b in ipairs(between) do out[#out + 1] = b end
            end
        end
    end
    history = out
    return out
end

local function NewSum(label, id) return { label = label, id = id, into = 0, out = 0, count = 0, who = {} } end
local function AddTo(sum, line)
    if line.kind == "d" then sum.into = sum.into + line.amount else sum.out = sum.out + line.amount end
    sum.count = sum.count + 1
end
local function Add(sum, line)
    AddTo(sum, line)
    sum.who[line.name] = sum.who[line.name] or { label = line.name, into = 0, out = 0, count = 0 }
    AddTo(sum.who[line.name], line)
end

-- One of Totals' sums by guild member, biggest depositor first.
function Bank:Members(sum)
    local out = {}
    for _, member in pairs(sum.who) do out[#out + 1] = member end
    table.sort(out, function(a, b)
        if a.into ~= b.into then return a.into > b.into end
        if a.out ~= b.out then return a.out > b.out end
        return a.label < b.label
    end)
    return out
end

-- { all, months = newest first, years = newest first, since }; each sum has
-- id, label, into, out, count and who (the same by member).
function Bank:Totals()
    local lines = self:Lines()
    local t = { all = NewSum("All time", "all"), months = {}, years = {}, month = {}, year = {} }
    for i = #lines, 1, -1 do
        local line = lines[i]
        local month, year = date("%Y-%m", line.hi), date("%Y", line.hi)
        if not t.month[month] then
            t.month[month] = NewSum(date("%B %Y", line.hi), month)
            table.insert(t.months, t.month[month])
        end
        if not t.year[year] then
            t.year[year] = NewSum(year, year)
            table.insert(t.years, t.year[year])
        end
        Add(t.all, line)
        Add(t.month[month], line)
        Add(t.year[year], line)
    end
    local now = Util.Now()
    t.thisMonth = t.month[date("%Y-%m", now)] or NewSum(date("%B %Y", now))
    t.thisYear = t.year[date("%Y", now)] or NewSum(date("%Y", now))
    t.since = lines[1] and lines[1].hi
    return t
end
