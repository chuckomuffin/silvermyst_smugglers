-- Offline tests for Silvermyst Ledger. From the repo root: lua5.1 tests/run.lua
package.path = "tests/?.lua;" .. package.path
local H = require("harness")

local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
        print("PASS " .. name)
    else
        failed = failed + 1
        print("FAIL " .. name .. "\n     " .. tostring(err))
    end
end
local function eq(a, b, what)
    if a ~= b then error((what or "value") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

local GUILD = "Silvermyst Smugglers"
local function roster()
    return {
        { name = "Aria-Forever", level = 60, class = "Warrior", classFile = "WARRIOR", online = true },
        { name = "Bram-Forever", level = 42, class = "Mage", classFile = "MAGE", online = true, cachedRace = "Gnome" },
        { name = "Cobb-Forever", level = 60, class = "Priest", classFile = "PRIEST", online = true },
        { name = "Dusk-Forever", level = 12, class = "Rogue", classFile = "ROGUE", online = false },
    }
end

local function aria(net, extra)
    local o = {
        name = "Aria", guild = GUILD, race = "Human", raceFile = "Human", class = "Warrior",
        classFile = "WARRIOR", level = 60, roster = roster(),
        talents = { { "Arms", 31 }, { "Fury", 20 }, { "Protection", 0 } },
        talents2 = { { "Arms", 0 }, { "Fury", 5 }, { "Protection", 46 } },
        skills = {
            { "Class Skills", true }, { "Arms", false, 1, 1 },
            { "Professions", true }, { "Mining", false, 300, 300 }, { "Blacksmithing", false, 275, 300 },
            { "Secondary Skills", true }, { "First Aid", false, 225, 300 },
            { "Weapon Skills", true }, { "Swords", false, 300, 300 },
        },
    }
    for k, v in pairs(extra or {}) do o[k] = v end
    return H.Client.new(net, o)
end

local function bram(net, extra)
    local o = {
        name = "Bram", guild = GUILD, race = "Gnome", raceFile = "Gnome", class = "Mage",
        classFile = "MAGE", level = 42, roster = roster(),
        talents = { { "Arcane", 2 }, { "Fire", 0 }, { "Frost", 31 } },
        skills = { { "Professions", true }, { "Tailoring", false, 210, 225 }, { "Enchanting", false, 200, 225 } },
    }
    for k, v in pairs(extra or {}) do o[k] = v end
    return H.Client.new(net, o)
end

local function boot(net)
    for _, c in ipairs(net.clients) do c:Load() end
    for _, c in ipairs(net.clients) do c:Fire("GUILD_ROSTER_UPDATE") end
    net:Advance(30)
end

test("all addon files compile under Lua 5.1", function()
    for _, f in ipairs({ "Util", "Core", "Self", "Roster", "Sync", "Bank", "Lottery", "UI" }) do
        assert(loadfile("SilvermystLedger/" .. f .. ".lua"))
    end
end)

test("own record: race, class, level, spec, dual spec, professions", function()
    local net = H.Network.new()
    local a = aria(net)
    boot(net)
    local m = a:Guild().members["Aria-Forever"]
    eq(m.race, "Human", "race")
    eq(m.level, 60, "level")
    eq(m.classFile, "WARRIOR", "class")
    eq(m.spec.name, "Arms", "spec")
    eq(m.spec.points, "31/20/0", "points")
    eq(m.spec2.name, "Protection", "off spec")
    eq(#m.professions, 3, "profession count")
    eq(m.professions[1].name, "Mining", "first profession")
    eq(m.professions[2].rank, 275, "blacksmithing rank")
    eq(m.professions[3].name, "First Aid", "secondary skill")
end)

test("roster scan records every member, including offline ones and cached races", function()
    local net = H.Network.new()
    local a = aria(net)
    boot(net)
    local members = a:Guild().members
    local n = 0
    for _ in pairs(members) do n = n + 1 end
    eq(n, 4, "member count")
    eq(members["Dusk-Forever"].level, 12, "offline member level")
    eq(members["Dusk-Forever"].online, false, "offline flag")
    eq(members["Bram-Forever"].race, "Gnome", "race from GUID cache")
end)

test("members share spec and professions with each other over guild sync", function()
    local net = H.Network.new()
    local a, b = aria(net), bram(net)
    boot(net)
    local seenByA = a:Guild().members["Bram-Forever"]
    eq(seenByA.spec.name, "Frost", "Bram's spec on Aria")
    eq(seenByA.professions[1].name, "Tailoring", "Bram's profession on Aria")
    eq(seenByA.professions[1].rank, 210, "Bram's tailoring rank")
    local seenByB = b:Guild().members["Aria-Forever"]
    eq(seenByB.spec.name, "Arms", "Aria's spec on Bram")
    eq(seenByB.spec2.name, "Protection", "Aria's off spec on Bram")
    eq(seenByB.race, "Human", "Aria's race on Bram")
    eq(#seenByB.professions, 3, "Aria's professions on Bram")
end)

test("a respec is rebroadcast after the cooldown", function()
    local net = H.Network.new()
    local a, b = aria(net), bram(net)
    boot(net)
    a.opts.talents = { { "Arms", 0 }, { "Fury", 41 }, { "Protection", 10 } }
    a:Fire("CHARACTER_POINTS_CHANGED")
    net:Advance(90)
    eq(b:Guild().members["Aria-Forever"].spec.name, "Fury", "new spec on Bram")
end)

test("guild bank vault scan is recorded and synced to other members", function()
    local net = H.Network.new()
    local slots = {}
    for s = 1, 98 do slots[s] = { 2000 + s, (s % 20) + 1 } end -- full tab: 98 distinct items
    local a = aria(net, { guildBank = {
        money = 1234567,
        tabs = {
            { name = "Mats", viewable = true, slots = slots },
            { name = "Officers", viewable = false, slots = { [1] = { 9999, 1 } } },
            { name = "Consumables", viewable = true, slots = { [1] = { 13444, 20 }, [2] = { 13444, 5 } } },
        },
    } })
    local b = bram(net)
    boot(net)
    a:Fire("GUILDBANKFRAME_OPENED")
    net:Advance(5)
    a:Fire("GUILDBANKFRAME_CLOSED")
    net:Advance(60)

    local snapA = a:Guild().banks["Guild Bank"]
    assert(snapA, "Aria recorded the bank")
    eq(snapA.money, 1234567, "money")
    eq(snapA.tabs[3].items[13444], 25, "stacks of one item add up")
    eq(snapA.tabs[2].items[9999], nil, "unviewable tab is not read")

    local snapB = b:Guild().banks["Guild Bank"]
    assert(snapB, "Bram received the bank")
    eq(snapB.time, snapA.time, "same snapshot")
    eq(snapB.money, 1234567, "money synced")
    eq(snapB.tabs[1].name, "Mats", "tab name synced")
    eq(snapB.tabs[3].items[13444], 25, "item count synced")
    local n = 0
    for _ in pairs(snapB.tabs[1].items) do n = n + 1 end
    eq(n, 98, "all 98 items of a full tab arrive in chunks")

    local rows = b.ns.Bank:Rows(nil, "")
    eq(#rows, 99, "bank list rows")
end)

test("a member who logs in later gets the bank through hello", function()
    local net = H.Network.new()
    local a = aria(net, { guildBank = { money = 50, tabs = {
        { name = "Mats", viewable = true, slots = { [1] = { 2589, 20 } } } } } })
    a:Load()
    a:Fire("GUILD_ROSTER_UPDATE")
    net:Advance(10)
    a:Fire("GUILDBANKFRAME_OPENED")
    net:Advance(5)
    a:Fire("GUILDBANKFRAME_CLOSED")
    net:Advance(10)

    local b = bram(net)
    b:Load()
    b:Fire("GUILD_ROSTER_UPDATE")
    net:Advance(60)
    local snap = b:Guild().banks["Guild Bank"]
    assert(snap, "late member got the bank")
    eq(snap.tabs[1].items[2589], 20, "item count")
end)

test("bank alt bags and bank are recorded and shared", function()
    local net = H.Network.new()
    local a = aria(net)
    local b = bram(net, { money = 99, bags = {
        [0] = { [1] = { 4306, 20 }, [2] = { 4306, 15 } },
        [-1] = { [1] = { 14047, 40 } },
    } })
    boot(net)
    b:Slash("bankalt")
    b:Fire("BANKFRAME_OPENED")
    net:Advance(3)
    b:Fire("BANKFRAME_CLOSED")
    net:Advance(60)
    local snap = a:Guild().banks["Bram-Forever"]
    assert(snap, "Aria received Bram's bank alt snapshot")
    eq(snap.source, "bankalt", "source")
    eq(snap.tabs[1].items[4306], 35, "bag items")
    eq(snap.tabs[2].items[14047], 40, "bank items")
end)

test("one member cannot overwrite another member's record", function()
    local net = H.Network.new()
    local a, b = aria(net), bram(net)
    boot(net)
    -- Bram sends a forged record; it can only ever land on Bram's own entry.
    b.env.C_ChatInfo.SendAddonMessage("SMLedger",
        "M^1^9999999999^Orc^Orc^WARRIOR^60^Fake^0/0/0^^^", "GUILD")
    eq(a:Guild().members["Aria-Forever"].race, "Human", "Aria's race unchanged")
    eq(a:Guild().members["Aria-Forever"].spec.name, "Arms", "Aria's own spec unchanged")
end)

test("unknown events on older clients do not break loading", function()
    local net = H.Network.new()
    local a = aria(net, { unknownEvents = {
        PLAYER_INTERACTION_MANAGER_FRAME_SHOW = true, PLAYER_INTERACTION_MANAGER_FRAME_HIDE = true,
        ACTIVE_TALENT_GROUP_CHANGED = true,
    } })
    boot(net)
    assert(a:Guild().members["Aria-Forever"].spec, "still works")
end)

test("roster CSV export", function()
    local net = H.Network.new()
    local a, b = aria(net), bram(net)
    boot(net)
    local csv = a.ns.Roster:ExportCSV()
    assert(string.find(csv, "Aria%-Forever,60,Warrior,Human"), csv)
    assert(string.find(csv, "\"Tailoring 210, Enchanting 200\""), csv)
end)

test("every message on the wire fits in 255 bytes", function()
    local net = H.Network.new()
    local a, b = aria(net), bram(net)
    boot(net)
    for _, e in ipairs(net.log) do assert(#e.msg <= 255) end
    assert(#net.log > 0, "messages were sent")
end)

test("ledger window opens and draws both tabs", function()
    local net = H.Network.new()
    local a, b = aria(net, { guildBank = { money = 5, tabs = {
        { name = "Mats", viewable = true, slots = { [1] = { 2589, 20 } } } } } }), bram(net)
    boot(net)
    a:Fire("GUILDBANKFRAME_OPENED")
    net:Advance(5)
    a:Slash("")
    assert(a.ns.UI.frame:IsShown(), "window shown")
    a:Slash("bank")
    eq(a.ns.UI.tab, "bank", "bank tab")
    for _, row in ipairs(a.ns.UI.frame.rows) do if row.data then a.ns.UI:RowTooltip(row) end end
    a:Slash("roster")
    for _, row in ipairs(a.ns.UI.frame.rows) do if row.data then a.ns.UI:RowTooltip(row) end end
    a:Slash("export")
    a:Slash("who bram")
    local said = table.concat(a.chat, "\n")
    assert(string.find(said, "Frost"), said)
end)

-- WoW Forever reports no realm and allows names with spaces (seen in-game).
local function foreverRoster()
    return {
        { name = "Orsten Vahlamed", level = 23, class = "Priest", classFile = "PRIEST", online = true },
        { name = "Brother Bonky", level = 36, class = "Paladin", classFile = "PALADIN", online = true },
        { name = "Lil Glen", level = 17, class = "Rogue", classFile = "ROGUE", online = false },
    }
end
local function orsten(net, extra)
    local o = {
        name = "Orsten Vahlamed", realm = "", guild = GUILD, race = "Human", raceFile = "Human",
        class = "Priest", classFile = "PRIEST", level = 23, roster = foreverRoster(),
        talents = { { "Discipline", 5 }, { "Holy", 9 }, { "Shadow", 0 } },
        skills = { { "Professions", true }, { "Tailoring", false, 95, 150 }, { "Enchanting", false, 100, 150 } },
    }
    for k, v in pairs(extra or {}) do o[k] = v end
    return H.Client.new(net, o)
end
local function bonky(net, extra)
    local o = {
        name = "Brother Bonky", realm = "", guild = GUILD, race = "Dwarf", raceFile = "Dwarf",
        class = "Paladin", classFile = "PALADIN", level = 36, roster = foreverRoster(),
        talents = { { "Holy", 0 }, { "Protection", 5 }, { "Retribution", 22 } },
        skills = { { "Professions", true }, { "Mining", false, 150, 225 } },
    }
    for k, v in pairs(extra or {}) do o[k] = v end
    return H.Client.new(net, o)
end
local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

test("Forever: names with spaces and no realm give one record each", function()
    local net = H.Network.new()
    local a, b = orsten(net), bonky(net)
    boot(net)
    local members = a:Guild().members
    eq(count(members), 3, "member count")
    assert(members["Orsten Vahlamed"], "stored without a trailing dash")
    eq(members["Brother Bonky"].spec.name, "Retribution", "synced spec")
    eq(members["Orsten Vahlamed"].spec.name, "Holy", "own spec")
end)

test("Forever: syncing over and over never duplicates anyone", function()
    local net = H.Network.new()
    local a, b = orsten(net), bonky(net)
    boot(net)
    for _ = 1, 4 do
        a:Slash("sync")
        b:Slash("sync")
        net:Advance(70)
        a:Fire("GUILD_ROSTER_UPDATE")
        b:Fire("GUILD_ROSTER_UPDATE")
        net:Advance(5)
    end
    eq(count(a:Guild().members), 3, "Orsten's copy")
    eq(count(b:Guild().members), 3, "Bonky's copy")
end)

test("sender spelled with a realm still matches the roster entry", function()
    local net = H.Network.new()
    local a = orsten(net)
    local b = bonky(net, { senderName = "Brother Bonky-Forever Mega" })
    boot(net)
    a:Slash("sync")
    net:Advance(70)
    eq(count(a:Guild().members), 3, "no extra record")
    eq(a:Guild().members["Brother Bonky"].spec.name, "Retribution", "addon data on the roster record")
end)

test("old saved records with a trailing dash are merged on login", function()
    local net = H.Network.new()
    local a = orsten(net)
    a.env.SilvermystLedgerDB = { guilds = { [GUILD] = { members = {
        ["Brother Bonky-"] = { name = "Brother Bonky-", rank = "Corsair", level = 36, race = "Dwarf" },
        ["Brother Bonky"] = { name = "Brother Bonky", spec = { name = "Retribution", points = "0/5/22" },
            dataTime = 1800000000, addonVersion = "0.1.0" },
        ["Lil Glen-"] = { name = "Lil Glen-", rank = "Corsair", level = 17 },
    } } } }
    boot(net)
    local members = a:Guild().members
    eq(count(members), 3, "merged count")
    eq(members["Brother Bonky-"], nil, "old key gone")
    eq(members["Brother Bonky"].spec.name, "Retribution", "kept addon data")
    eq(members["Brother Bonky"].race, "Dwarf", "kept roster data")
    eq(members["Lil Glen"].level, 17, "re-keyed")
end)

test("spec comes from the specialization API when talent trees are empty", function()
    local net = H.Network.new()
    local a = orsten(net, { talents = false, specAPI = 3 })
    boot(net)
    eq(a:Guild().members["Orsten Vahlamed"].spec.name, "Shadow", "spec")
end)

test("/sml debug prints the client's answers", function()
    local net = H.Network.new()
    local a = orsten(net)
    boot(net)
    a:Slash("debug")
    local said = table.concat(a.chat, "\n")
    assert(string.find(said, "stored as: Orsten Vahlamed"), said)
    assert(string.find(said, "spec read: Holy"), said)
end)


-- Weekly lottery.
local function bankWithLog(log, money)
    return { money = money or 5000000, log = log, tabs = { { name = "Mats", viewable = true, slots = {} } } }
end

local function drawFor(client, extra)
    local now = client.clock
    local d = {
        week = "2027-01-17", start = now - 8 * 86400, ["end"] = now - 86400, drawn = now - 80000,
        deposited = 1000000, percent = 5, prize = 50000, entries = { "Brother Bonky", "Lil Glen" },
        winner = "Lil Glen",
    }
    for k, v in pairs(extra or {}) do d[k] = v end
    return d
end

-- Put draws straight into a client's lottery record, as if drawn earlier.
local function giveDraws(client, draws)
    local L = client.ns.Lottery
    local l = L:State()
    for _, d in ipairs(draws) do l.draws[d.week] = d end
    L:CheckPayout()
end

test("lottery: the guild bank money log is read into deposits, once each", function()
    local net = H.Network.new()
    local a = orsten(net, { guildBank = bankWithLog({
        { "deposit", "Brother Bonky", 1000000, 0, 0, 0, 2 },
        { "withdrawal", "Orsten Vahlamed", 50000, 0, 0, 0, 1 },
        { "deposit", "Lil Glen", 50000, 0, 0, 0, 0 },
        { "deposit", "Lil Glen", 50000, 0, 0, 0, 0 },
        { "deposit", "Ancient Pirate", 10000, 0, 2, 0, 0 },
    }) })
    boot(net)
    a:Fire("GUILDBANKFRAME_OPENED")
    net:Advance(3)
    eq(a.queriedLog, 7, "money log requested with MAX_GUILDBANK_TABS + 1")
    local l = a.ns.Lottery:State()
    eq(#l.deposits, 3, "two Glen deposits in one hour stay two, withdrawals and old entries skipped")
    local bonkyDep = l.deposits[3].name == "Brother Bonky" and l.deposits[3] or l.deposits[1]
    eq(bonkyDep.hi - bonkyDep.lo, 3600, "an hour-wide window")

    -- An hour later the log says one hour more; nothing new is added.
    a:Fire("GUILDBANKFRAME_CLOSED")
    net:Advance(3600)
    a.opts.guildBank.log[1][7] = 3
    a.opts.guildBank.log[3][7], a.opts.guildBank.log[4][7] = 1, 1
    a:Fire("GUILDBANKFRAME_OPENED")
    net:Advance(3)
    eq(#a.ns.Lottery:State().deposits, 3, "rescan adds nothing")
    local rows = a.ns.Lottery:CurrentEntries()
    eq(#rows, 2, "one entry per character")
    eq(rows[1].name, "Brother Bonky", "first depositor first")
    eq(rows[2].total, 100000, "Glen's two deposits")
end)

test("lottery: your own deposit is recorded exactly and matches the log", function()
    local net = H.Network.new()
    local b = bonky(net, { money = 2000000, guildBank = bankWithLog({}) })
    boot(net)
    b:Fire("GUILDBANKFRAME_OPENED")
    net:Advance(3)
    b.env.DepositGuildBankMoney(250000)
    net:Advance(1)
    local l = b.ns.Lottery:State()
    eq(#l.deposits, 1, "own deposit")
    eq(l.deposits[1].lo, l.deposits[1].hi, "exact time")
    b:Fire("GUILDBANK_UPDATE_MONEY")
    net:Advance(4)
    eq(#l.deposits, 1, "log entry for the same deposit is merged")
end)

test("lottery: only officers choose the Guild Banker, and it syncs", function()
    local net = H.Network.new()
    local a, b = orsten(net), bonky(net, { officer = false })
    boot(net)
    b:Slash("banker")
    eq(b.ns.Lottery:Banker(), nil, "non-officer refused")
    a:Slash("banker")
    net:Advance(3)
    eq(a.ns.Lottery:Banker(), "Orsten Vahlamed", "officer set themself")
    eq(b.ns.Lottery:Banker(), "Orsten Vahlamed", "synced to the guild")
    assert(a.ns.Lottery:IsBanker() and not b.ns.Lottery:IsBanker(), "IsBanker")
    a:Slash("banker Brother Bonky")
    net:Advance(3)
    assert(b.ns.Lottery:IsBanker(), "Bonky is the Banker now")
end)

test("lottery: the Banker's payout window withdraws, mails, marks paid and announces", function()
    local net = H.Network.new()
    local a = orsten(net, { money = 100, guildBank = bankWithLog({}, 3000000) })
    local b = bonky(net)
    boot(net)
    a:Slash("banker")
    net:Advance(3)
    giveDraws(b, { drawFor(b) })
    eq(b.ns.Lottery.window, nil, "no window for a member who is not the Banker")

    local L = a.ns.Lottery
    giveDraws(a, { drawFor(a) })
    local w = assert(L.window, "window opened")
    assert(w:IsShown(), "shown")
    assert(not w.withdraw:IsEnabled(), "withdraw needs the guild bank")
    assert(not w.mail:IsEnabled(), "mail needs the withdraw first")
    assert(string.find(w.body.text, "Lil Glen won"), w.body.text)

    -- It can't be dismissed.
    w:Hide()
    net:Advance(1)
    assert(w:IsShown(), "came back after being hidden")

    w.mail:Click()
    eq(#a.mail, 0, "mail before withdrawing does nothing")
    a:Fire("GUILDBANKFRAME_OPENED")
    net:Advance(1)
    assert(w.withdraw:IsEnabled(), "withdraw enabled at the bank")
    w.withdraw:Click()
    net:Advance(1)
    eq(a.withdrawn, 50000, "withdrew the prize")
    assert(L:Progress(L.due).withdrawn, "withdraw step done")
    w.withdraw:Click()
    eq(a.withdrawn, 50000, "a second click withdraws nothing more")
    a:Fire("GUILDBANKFRAME_CLOSED")
    assert(not w.mail:IsEnabled(), "mail needs a mailbox")

    a:Fire("MAIL_SHOW")
    assert(w.mail:IsEnabled(), "mail enabled at the mailbox")
    w.mail:Click()
    net:Advance(2)
    eq(#a.mail, 1, "one letter")
    eq(a.mail[1].to, "Lil Glen", "to the winner")
    eq(a.mail[1].money, 50000, "with the prize")
    assert(not w:IsShown(), "window closed once both steps are done")
    eq(L.due, nil, "nothing left to pay")
    local paid = L:State().draws["2027-01-17"]
    assert(paid.paid and paid.paid > 0, "marked paid")
    eq(#a.said, 1, "announced")
    eq(a.said[1].channel, "GUILD", "in guild chat")
    assert(string.find(a.said[1].msg, "Lil Glen won 5g"), a.said[1].msg)
    net:Advance(1)
    assert(b.ns.Lottery:IsPaid(b.ns.Lottery:State().draws["2027-01-17"]), "other members see it paid")
    net:Advance(5)
    assert(not w:IsShown(), "stays closed")
end)

test("lottery: payout survives a logout between the two steps, oldest week first", function()
    local net = H.Network.new()
    local a = orsten(net, { money = 0, guildBank = bankWithLog({}, 3000000), withdrawLimit = 60000 })
    boot(net)
    a:Slash("banker")
    local L = a.ns.Lottery
    giveDraws(a, {
        drawFor(a, { week = "2027-01-10", prize = 40000, ["end"] = a.clock - 8 * 86400 }),
        drawFor(a, { week = "2027-01-17", prize = 70000 }),
    })
    eq(L.due.week, "2027-01-10", "oldest unpaid week first")
    a:Fire("GUILDBANKFRAME_OPENED")
    net:Advance(1)
    L.window.withdraw:Click()
    net:Advance(1)
    assert(L:Progress(L.due).withdrawn, "first prize withdrawn")

    -- Log out and back in: the withdraw is remembered.
    local saved = a.env.SilvermystLedgerDB
    local net2 = H.Network.new()
    -- Postage is 30 copper, so the Banker needs a little gold of their own.
    local a2 = orsten(net2, { money = a.opts.money + 30, guildBank = bankWithLog({}, 3000000), withdrawLimit = 60000 })
    a2.env.SilvermystLedgerDB = saved
    boot(net2)
    net2:Advance(10)
    local L2 = a2.ns.Lottery
    assert(L2.window and L2.window:IsShown(), "window again after login")
    assert(not L2.window.withdraw:IsEnabled() and L2:Progress(L2.due).withdrawn, "withdraw still done")
    a2:Fire("MAIL_SHOW")
    L2.window.mail:Click()
    net2:Advance(2)
    eq(L2.due.week, "2027-01-17", "on to the next week")
    a2:Fire("MAIL_CLOSED")
    a2:Fire("GUILDBANKFRAME_OPENED")
    net2:Advance(1)
    L2.window.withdraw:Click()
    net2:Advance(1)
    eq(a2.withdrawn, nil, "over the daily withdraw limit: refused")
    local said = table.concat(a2.chat, "\n")
    assert(string.find(said, "withdraw only 6g more today"), said)
end)

test("lottery: the lottery tab and /sml lottery show the week", function()
    local net = H.Network.new()
    local a = orsten(net)
    boot(net)
    giveDraws(a, { drawFor(a, { paid = a.clock }) })
    a:Slash("lottery")
    local said = table.concat(a.chat, "\n")
    assert(string.find(said, "Last winner: Lil Glen, 5g %(paid%)"), said)
    assert(string.find(said, "Week ending .*: Lil Glen, 5g of 100g deposited, 2 entries, paid"), said)
    eq(a.ns.UI.tab, "lottery", "lottery tab shown")
    assert(string.find(a.ns.Lottery:ExportCSV(), "2027%-01%-17,\"Lil Glen\",50000,1000000,2,yes"), "csv")
end)


-- In-game sync: data hops between members who are online at different times.
local function cobb(net, extra)
    local o = {
        name = "Cobb", guild = GUILD, race = "Dwarf", raceFile = "Dwarf", class = "Priest",
        classFile = "PRIEST", level = 60, roster = roster(),
        talents = { { "Discipline", 21 }, { "Holy", 30 }, { "Shadow", 0 } },
        skills = { { "Professions", true }, { "Alchemy", false, 300, 300 } },
    }
    for k, v in pairs(extra or {}) do o[k] = v end
    return H.Client.new(net, o)
end

local function login(net, c)
    c.clock = net.clients[1] and net.clients[1] ~= c and net.clients[1].clock or c.clock
    c:Load()
    c:Fire("GUILD_ROSTER_UPDATE")
end

test("sync: a member's data reaches someone they were never online with", function()
    local net = H.Network.new()
    local a, b = aria(net), bram(net)
    boot(net)
    net:Remove(b) -- Bram logs off
    local c = cobb(net)
    login(net, c)
    net:Advance(120)
    local seen = c:Guild().members["Bram-Forever"]
    eq(seen.spec and seen.spec.name, "Frost", "Bram's spec reached Cobb through Aria")
    eq(seen.professions[1].name, "Tailoring", "Bram's profession reached Cobb")
    eq(a:Guild().members["Cobb-Forever"].spec.name, "Holy", "Cobb's own record reached Aria")
end)

test("sync: members who already agree send no session traffic", function()
    local net = H.Network.new()
    local a, b = aria(net), bram(net)
    boot(net)
    net:Advance(60)
    local before = #net.log
    a.ns.Sync:Hello(false, true)
    net:Advance(30)
    eq(a.ns.Sync:Digest(), b.ns.Sync:Digest(), "same digest")
    eq(#net.log - before, 1, "just the hello")
end)

test("sync: the background resync spreads data between members already online", function()
    local net = H.Network.new()
    local a, b, c = aria(net), bram(net), cobb(net)
    boot(net)
    -- Cobb learns something only Cobb has (as if from someone now offline).
    local m = c.ns:Member("Dusk-Forever", true)
    m.spec, m.dataTime = { name = "Combat", points = "0/30/0" }, c.clock - 50
    net:Advance(1200)
    eq(a:Guild().members["Dusk-Forever"].spec.name, "Combat", "reached Aria")
    eq(b:Guild().members["Dusk-Forever"].spec.name, "Combat", "reached Bram")
end)

test("sync: a late joiner gets a large guild in chunks, every message under 255 bytes", function()
    local net = H.Network.new()
    local big = roster()
    for i = 1, 80 do
        big[#big + 1] = { name = "Member Number" .. i .. "-Forever", level = 60, class = "Mage", classFile = "MAGE", online = false }
    end
    local a = aria(net, { roster = big })
    boot(net)
    for i = 1, 80 do
        local m = a.ns:Member("Member Number" .. i .. "-Forever", false)
        m.dataTime = a.clock - 1000 - i
        m.spec = { name = "Frost", points = "0/0/" .. i }
        m.professions = { { name = "Tailoring", rank = i, max = 300 }, { name = "Enchanting", rank = 300, max = 300 } }
    end
    local b = bram(net, { roster = big })
    login(net, b)
    net:Advance(400)
    local n = 0
    for name, m in pairs(b:Guild().members) do
        if string.find(name, "^Member Number") and m.spec then n = n + 1 end
    end
    eq(n, 80, "all 80 records arrived")
    eq(b:Guild().members["Member Number17-Forever"].professions[1].rank, 17, "record content")
    for _, e in ipairs(net.log) do assert(#e.msg <= 255, "message too long: " .. #e.msg) end
    assert(net:Count("R") >= 80, "one record each")
    -- Now Aria greets: her key list is long enough to need several messages.
    local dusk = b.ns:Member("Dusk-Forever", true)
    dusk.spec, dusk.dataTime = { name = "Combat", points = "" }, b.clock - 10
    local before = net:Count("S")
    a.ns.Sync:Hello(false, true)
    net:Advance(60)
    assert(net:Count("S") - before >= 2, "key list came in more than one chunk")
    eq(a:Guild().members["Dusk-Forever"].spec.name, "Combat", "Bram's newer record reached Aria")
end)

test("sync: a relayed copy of you can't replace your own record", function()
    local net = H.Network.new()
    local a, b = aria(net), bram(net)
    boot(net)
    -- Aria forges a "newer" copy of Bram's record and broadcasts it.
    local S = a.ns.Sync
    local fake = a:Guild().members["Bram-Forever"]
    fake.spec = { name = "Fire", points = "0/31/0" }
    fake.dataTime = a.clock + 100
    S:SendRecord("mBram-Forever", "GUILD")
    net:Advance(5)
    eq(b:Guild().members["Bram-Forever"].spec.name, "Frost", "Bram keeps his own spec")
    net:Advance(70)
    eq(a:Guild().members["Bram-Forever"].spec.name, "Frost", "and re-sends it, so Aria's copy is fixed")
    -- Records from the far future are refused outright.
    fake = a:Guild().members["Cobb-Forever"]
    fake.spec, fake.dataTime = { name = "Shadow", points = "" }, a.clock + 99999
    S:SendRecord("mCobb-Forever", "GUILD")
    net:Advance(5)
    eq(b:Guild().members["Cobb-Forever"].spec, nil, "future record refused")
end)

test("sync: whispers from outside the guild are ignored", function()
    local net = H.Network.new()
    local a = aria(net)
    local x = H.Client.new(net, { name = "Stranger", guild = "Other Guild", race = "Orc", raceFile = "Orc",
        class = "Warrior", classFile = "WARRIOR", level = 60, roster = {}, skills = {} })
    boot(net)
    x.env.C_ChatInfo.SendAddonMessage("SMLedger", "R^mAria-Forever^zzzz^1^1^Orc^Orc^WARRIOR^60^Fake^^^^^^0", "WHISPER", "Aria-Forever")
    x.env.C_ChatInfo.SendAddonMessage("SMLedger", "R^d^1^1^1^Stranger:2bi:" .. a.ns.Sync.B36(a.clock) .. ":" .. a.ns.Sync.B36(a.clock), "WHISPER", "Aria-Forever")
    eq(a:Guild().members["Aria-Forever"].spec.name, "Arms", "unchanged")
    eq(#a.ns.Lottery:State().deposits, 0, "no deposit from a stranger")
end)

test("sync: encoding helpers", function()
    local net = H.Network.new()
    local a = aria(net)
    boot(net)
    local S = a.ns.Sync
    for _, n in ipairs({ 0, 1, 35, 36, 1800000000, 4799999999 }) do eq(S.N36(S.B36(n)), n, "base 36 " .. n) end
    local text = string.rep("Brötchen ", 60)
    local pieces = S.SplitBytes(text, 50)
    eq(table.concat(pieces), text, "split joins back")
    for _, p in ipairs(pieces) do
        assert(#p <= 50, "piece size")
        local last = string.byte(p, #p)
        assert(not (last >= 0xC0), "no piece ends inside a character")
    end
end)

test("lottery: the week closes Sunday 9 PM Pacific, across daylight saving", function()
    local net = H.Network.new()
    local a = aria(net)
    boot(net)
    local L = a.ns.Lottery
    local w = L:WeekAt(1796619600 - 1) -- Sun 6 Dec 2026, 8:59:59 PM PST
    eq(w.week, "2026-12-06", "week id")
    eq(w["end"], 1796619600, "closes 9 PM PST (05:00 UTC)")
    eq(w.drawAt, 1796619600 + 3600, "drawn an hour later")
    eq(L:WeekAt(1796619600).week, "2026-12-13", "at the close, the next week is open")
    eq(L:WeekAt(1812340800 - 10)["end"], 1812340800, "summer: 9 PM PDT (04:00 UTC)")
    eq(L:WeekAt(1805083200 - 10)["end"], 1805083200, "the day daylight saving starts")
    eq(L:WeekAt(1825650000 - 10)["end"], 1825650000, "the day it ends")
    eq(L:WeekAt(1812340800 - 10).start, 1812340800 - 7 * 86400, "a week long")
end)

local function lotteryGuild(net, logEntries)
    local o = orsten(net, { money = 100, guildBank = bankWithLog(logEntries or {}, 9000000) })
    local b = bonky(net, { officer = false })
    return o, b
end

test("lottery: deposits spread to members who weren't online for them", function()
    local net = H.Network.new()
    local o, b = lotteryGuild(net, {
        { "deposit", "Brother Bonky", 1000000, 0, 0, 0, 2 },
        { "deposit", "Lil Glen", 50000, 0, 0, 0, 1 },
    })
    boot(net)
    o:Fire("GUILDBANKFRAME_OPENED")
    net:Advance(5)
    eq(#b.ns.Lottery:State().deposits, 2, "broadcast to Bonky while online")
    net:Remove(o)
    local g = H.Client.new(net, { name = "Lil Glen", realm = "", guild = GUILD, race = "Gnome", raceFile = "Gnome",
        class = "Rogue", classFile = "ROGUE", level = 17, roster = foreverRoster(), skills = {} })
    login(net, g)
    net:Advance(120)
    eq(#g.ns.Lottery:State().deposits, 2, "Glen got them from Bonky")
    eq(#g.ns.Lottery:CurrentEntries(), 2, "two entries this week")
end)

test("lottery: the Banker's addon draws after the week closes, and everyone gets the result", function()
    local net = H.Network.new()
    local o, b = lotteryGuild(net)
    boot(net)
    o:Slash("banker")
    net:Advance(3)
    -- Deposits during the week that closes Sun 17 Jan 2027, 9 PM Pacific.
    local t = o.clock
    o.ns.Lottery:MergeSightings({
        { name = "Brother Bonky", amount = 1000000, lo = t - 3600, hi = t },
        { name = "Lil Glen", amount = 200000, lo = t, hi = t },
        { name = "Brother Bonky", amount = 300000, lo = t + 10, hi = t + 10 },
    })
    o.ns.Sync:Broadcast("d")
    net:Advance(5)
    net:Jump(1800248400 + 3600 + 30 - t) -- past the close and the hour's delay
    net:Advance(120)
    local d = o.ns.Lottery:State().draws["2027-01-17"]
    assert(d, "Orsten (the Banker) drew")
    eq(d.deposited, 1500000, "deposited")
    eq(d.prize, 75000, "5% prize")
    eq(#d.entries, 2, "one entry per character")
    eq(d.entries[1], "Brother Bonky", "first depositor first")
    eq(d.winner, o.ns.Lottery.Pick("2027-01-17", d.entries), "winner from the hash")
    local seen = b.ns.Lottery:State().draws["2027-01-17"]
    assert(seen, "Bonky has the result")
    eq(seen.winner, d.winner, "same winner")
    eq(b.ns.Lottery:State().draws["2027-01-24"], nil, "the open week isn't drawn")
    assert(o.ns.Lottery.window and o.ns.Lottery.window:IsShown(), "Banker asked to pay")
    assert(not (b.ns.Lottery.window and b.ns.Lottery.window:IsShown()), "nobody else is")
    assert(string.find(table.concat(b.chat, "\n"), "wins 7g 50s"), table.concat(b.chat, "\n"))
end)

test("lottery: only the Banker draws on its own; an officer can draw by hand", function()
    local net = H.Network.new()
    local o, b = lotteryGuild(net)
    boot(net)
    b.ns.Lottery:MergeSightings({ { name = "Lil Glen", amount = 200000, lo = b.clock, hi = b.clock } })
    net:Jump(1800248400 + 7200 - o.clock)
    b:Slash("draw")
    assert(string.find(table.concat(b.chat, "\n"), "Only the Guild Banker or an officer"), "member refused")
    eq(b.ns.Lottery:State().draws["2027-01-17"], nil, "no draw by a member")
    b.ns.Sync:Broadcast("d")
    net:Advance(5)
    o:Slash("draw")
    net:Advance(5)
    eq(b.ns.Lottery:State().draws["2027-01-17"].winner, "Lil Glen", "officer drew, result synced")
end)

test("lottery: when two draws for one week meet, a paid one wins, then the earlier one", function()
    local net = H.Network.new()
    local o, b = lotteryGuild(net)
    boot(net)
    local week = "2027-01-10"
    local base = { week = week, start = 1799643600 - 7 * 86400, ["end"] = 1799643600, deposited = 100000,
        percent = 5, prize = 5000, entries = { "Lil Glen", "Brother Bonky" } }
    local function draw(extra)
        local d = {}
        for k, v in pairs(base) do d[k] = v end
        for k, v in pairs(extra) do d[k] = v end
        return d
    end
    o.ns.Lottery:State().draws[week] = draw({ winner = "Lil Glen", drawn = o.clock - 500 })
    b.ns.Lottery:State().draws[week] = draw({ winner = "Brother Bonky", drawn = o.clock - 100 })
    o.ns.Sync:Broadcast("w" .. week)
    b.ns.Sync:Broadcast("w" .. week)
    net:Advance(5)
    eq(b.ns.Lottery:State().draws[week].winner, "Lil Glen", "earlier draw wins on Bonky")
    eq(o.ns.Lottery:State().draws[week].winner, "Lil Glen", "and Orsten keeps it")
    b.ns.Lottery:State().draws[week] = draw({ winner = "Brother Bonky", drawn = o.clock - 100, paid = o.clock - 50 })
    b.ns.Sync:Broadcast("w" .. week)
    net:Advance(5)
    eq(o.ns.Lottery:State().draws[week].winner, "Brother Bonky", "a paid draw beats an unpaid one")
end)

test("lottery: officers change the rules in game, and they sync", function()
    local net = H.Network.new()
    local o, b = lotteryGuild(net)
    boot(net)
    b:Slash("lottery percent 50")
    eq(b.ns.Lottery:Rules().percent, 5, "member refused")
    o:Slash("lottery percent 10")
    o:Slash("lottery day saturday")
    o:Slash("lottery time 18:30")
    o:Slash("lottery zone eastern")
    o:Slash("lottery repeat off")
    o:Slash("lottery zone mars")
    net:Advance(10)
    local r = b.ns.Lottery:Rules()
    eq(r.percent, 10, "percent")
    eq(r.day, 7, "Saturday")
    eq(r.at, "18:30", "time")
    eq(r.zone, "Eastern", "zone")
    eq(r.repeatWinners, false, "no repeat winners")
    local w = b.ns.Lottery:WeekAt(b.clock)
    eq(w.week, "2027-01-16", "the week now closes on Saturday")
    eq(w["end"], 1800142200, "6:30 PM Eastern")
    -- A member who logs in later gets the rules through sync.
    net:Remove(o)
    local g = H.Client.new(net, { name = "Lil Glen", realm = "", guild = GUILD, race = "Gnome", raceFile = "Gnome",
        class = "Rogue", classFile = "ROGUE", level = 17, roster = foreverRoster(), skills = {} })
    login(net, g)
    net:Advance(120)
    eq(g.ns.Lottery:Rules().percent, 10, "late member has the rules")
    eq(g.ns.Lottery:Banker(), nil, "no banker was set")
    o:Slash("lottery off")
    eq(o.ns.Lottery:Rules().enabled, false, "turned off")
end)

test("lottery: the Banker setting reaches members who log in later", function()
    local net = H.Network.new()
    local o, b = lotteryGuild(net)
    boot(net)
    o:Slash("banker")
    net:Advance(3)
    net:Remove(o)
    local g = H.Client.new(net, { name = "Lil Glen", realm = "", guild = GUILD, race = "Gnome", raceFile = "Gnome",
        class = "Rogue", classFile = "ROGUE", level = 17, roster = foreverRoster(), skills = {} })
    login(net, g)
    net:Advance(120)
    eq(g.ns.Lottery:Banker(), "Orsten Vahlamed", "Banker relayed by Bonky")
end)

test("lottery: a week with many entries syncs in several messages", function()
    local net = H.Network.new()
    local o, b = lotteryGuild(net)
    boot(net)
    o:Slash("banker")
    local s = {}
    for i = 1, 40 do
        s[#s + 1] = { name = "Depositor Number" .. i, amount = 10000 + i, lo = o.clock + i, hi = o.clock + i }
    end
    o.ns.Lottery:MergeSightings(s)
    net:Jump(1800248400 + 3700 - o.clock)
    net:Advance(200)
    local d = b.ns.Lottery:State().draws["2027-01-17"]
    assert(d, "draw arrived")
    eq(#d.entries, 40, "all entries")
    eq(d.winner, o.ns.Lottery:State().draws["2027-01-17"].winner, "same winner")
    for _, e in ipairs(net.log) do assert(#e.msg <= 255, "message too long: " .. #e.msg) end
end)

print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
