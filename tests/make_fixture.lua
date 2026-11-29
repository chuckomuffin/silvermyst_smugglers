-- Regenerates ledger-sync/testdata/SilvermystLedger.lua, a SavedVariables
-- file as the game would write it after a session with guild sync and a
-- guild bank visit. From the repo root: lua5.1 tests/make_fixture.lua
package.path = "tests/?.lua;" .. package.path
local H = require("harness")
local SV = require("savedvars")

local GUILD = "Silvermyst Smugglers"
local roster = {
    { name = "Orsten Vahlamed", level = 23, class = "Priest", classFile = "PRIEST", online = true, rank = "Commodore" },
    { name = "Brother Bonky", level = 36, class = "Paladin", classFile = "PALADIN", online = true, rank = "Corsair" },
    { name = "Lil Glen", level = 17, class = "Rogue", classFile = "ROGUE", online = false, rank = "Deckhand" },
}
local net = H.Network.new()
local a = H.Client.new(net, {
    name = "Orsten Vahlamed", realm = "", guild = GUILD, race = "Human", raceFile = "Human",
    class = "Priest", classFile = "PRIEST", level = 23, roster = roster,
    talents = { { "Discipline", 5 }, { "Holy", 9 }, { "Shadow", 0 } },
    skills = { { "Professions", true }, { "Tailoring", false, 95, 150 }, { "Enchanting", false, 100, 150 } },
    guildBank = { money = 1234567, tabs = {
        { name = "Mats", viewable = true, slots = { [1] = { 2589, 20 }, [2] = { 2589, 7 }, [3] = { 2772, 10 } } },
        { name = "Consumables", viewable = true, slots = { [1] = { 13444, 5 } } },
    }, log = {
        -- The clock below is Monday 21 Sep 2026, 7:13 AM Pacific. Glen's
        -- deposit falls in the week that closed Sunday 20 Sep at 9 PM.
        { "deposit", "Lil Glen", 200000, 0, 0, 1, 2 },
        { "deposit", "Brother Bonky", 1000000, 0, 0, 0, 5 },
        { "withdrawal", "Orsten Vahlamed", 30000, 0, 0, 0, 4 },
    } },
})
H.Client.new(net, {
    name = "Brother Bonky", realm = "", guild = GUILD, race = "Dwarf", raceFile = "Dwarf",
    class = "Paladin", classFile = "PALADIN", level = 36, roster = roster,
    talents = { { "Holy", 0 }, { "Protection", 5 }, { "Retribution", 22 } },
    skills = { { "Professions", true }, { "Mining", false, 150, 225 } },
})
-- Timestamps from the past, so the server doesn't reject them as future ones.
for _, c in ipairs(net.clients) do c.clock = 1790000000 end
for _, c in ipairs(net.clients) do c:Load() end
for _, c in ipairs(net.clients) do c:Fire("GUILD_ROSTER_UPDATE") end
net:Advance(30)
a:Fire("GUILDBANKFRAME_OPENED")
net:Advance(5)
a:Fire("GUILDBANKFRAME_CLOSED")
net:Advance(10)
a:Slash("banker") -- Orsten is the Guild Banker
-- An officer note, which must never leave this PC.
a:Guild().members["Lil Glen"].officerNote = "alt of someone"

local f = assert(io.open("ledger-sync/testdata/SilvermystLedger.lua", "w"))
f:write(SV.Dump("SilvermystLedgerDB", a.env.SilvermystLedgerDB))
f:close()
print("wrote ledger-sync/testdata/SilvermystLedger.lua")
