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
    for _, f in ipairs({ "Util", "Core", "Self", "Roster", "Sync", "Bank", "ServerData", "ServerImport", "UI" }) do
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


-- Guild server: ServerData.lua is written by the uploader (ledger-sync) and
-- loaded by the game with the addon. tests/fixtures/ServerData.lua comes from
-- the uploader's own tests, so both sides are checked against one file.
local function loadServerData(client)
    local chunk = assert(loadfile("tests/fixtures/ServerData.lua"))
    setfenv(chunk, client.env)
    chunk()
end

test("server data fills in members whose addon we have never heard from", function()
    local net = H.Network.new()
    local a = orsten(net) -- alone online: no in-game sync with Bonky
    loadServerData(a)
    boot(net)
    local members = a:Guild().members
    eq(count(members), 3, "no duplicates")
    eq(members["Brother Bonky"].spec.name, "Retribution", "Bonky's spec from the server")
    eq(members["Brother Bonky"].professions[1].name, "Mining", "Bonky's profession from the server")
    eq(members["Brother Bonky"].rank, "Member", "own roster scan still wins for rank")
    eq(members["Lil Glen"].officerNote, "", "officer note comes only from our own roster")
    local snap = a:Guild().banks["Guild Bank"]
    eq(snap.tabs[1].items[2589], 27, "bank items")
    eq(snap.receivedFrom, "server", "bank source")
    local said = table.concat(a.chat, "\n")
    assert(string.find(said, "Loaded guild data from the server"), said)
end)

test("older server data never replaces newer data", function()
    local net = H.Network.new()
    local a = orsten(net)
    loadServerData(a)
    a.env.SilvermystLedgerDB = { guilds = { [GUILD] = { members = {
        ["Brother Bonky"] = { name = "Brother Bonky", spec = { name = "Holy", points = "22/5/0" },
            dataTime = 1799999999, race = "Dwarf" },
    }, banks = { ["Guild Bank"] = { time = 1799999999, money = 1, tabs = {} } } } } }
    boot(net)
    eq(a:Guild().members["Brother Bonky"].spec.name, "Holy", "kept newer spec")
    eq(a:Guild().banks["Guild Bank"].money, 1, "kept newer bank")
end)

test("server data for another guild is ignored, and each version merges once", function()
    local net = H.Network.new()
    local a = orsten(net, { guild = "Some Other Guild" })
    loadServerData(a)
    boot(net)
    eq(a:Guild().members["Brother Bonky"].spec, nil, "nothing imported")
    eq(a:Guild().banks, nil, "no bank imported")

    local net2 = H.Network.new()
    local b = orsten(net2)
    loadServerData(b)
    boot(net2)
    eq(b.ns.ServerImport:Run(), nil, "second run of the same file does nothing")
end)

test("guild key with a realm still matches the server's guild name", function()
    local net = H.Network.new()
    local a = orsten(net)
    boot(net)
    local I = a.ns.ServerImport
    assert(I:Matches({ guild = "Silvermyst Smugglers" }, "Silvermyst Smugglers-Forever"))
    assert(not I:Matches({ guild = "Silvermyst" }, "Silvermyst Smugglers"))
end)

print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
