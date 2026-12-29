-- Run from the repository's root: lua5.1 tests/run.lua

package.path = "tests/?.lua;" .. package.path
local H = require("harness")
local failed, passed = 0, 0

local function check(ok, what)
    if ok then passed = passed + 1 else
        failed = failed + 1
        print("  FAIL " .. what .. "  (line " .. debug.getinfo(2, "l").currentline .. ")")
    end
end
local function same(a, b, what) check(a == b, what .. ": " .. tostring(a) .. " is not " .. tostring(b)) end
local function test(name, fn)
    local before = failed
    local ok, err = xpcall(fn, debug.traceback)
    if not ok then failed = failed + 1 print("  ERROR " .. tostring(err)) end
    print((failed == before and "ok    " or "FAIL  ") .. name)
end

local ROSTER = { "Orsten Vahlamed", "Brother Bonky", "Sharon Matitz", "Lil Glen", "Rex Ironsight" }
local function Player(net, i, opts)
    opts = opts or {}
    opts.first, opts.surname = ROSTER[i]:match("^(%S+) (.+)$")
    opts.roster = opts.roster or ROSTER
    opts.bank = opts.bank or { money = 0, log = {} }
    return H.Client(net, opts)
end
local function Alike(a, b)
    for _, store in ipairs(a.ns.Store.ORDER) do
        if a.ns.Store:Digest(store) ~= b.ns.Store:Digest(store) then return false, store end
    end
    return true
end
local function Count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
local LONG = ("The tide was out and the lamps were lit. 'Quiet now,' I said.\n\nÆther & rum… "):rep(30)

test("text is cleaned, cut and hashed safely", function()
    local U = Player(H.Network(), 1):Login().ns.Util
    same(U.Name("Brother-Bonky"), "Brother Bonky", "dash")
    same(U.Name("Orsten Vahlamed-"), "Orsten Vahlamed", "bare dash")
    same(U.Clean("a|cffff0000b\1c\nd", 50), "a/cffff0000b c d", "codes and separators go")
    same(U.Clean("a\nb", 50, true), "a\nb", "lines kept")
    same(U.Cut("aé", 2), "a", "a character is never split")
    same(U.Money(1234567), "|cffffd100123g|r |cffc7c7cf45s|r |cffeda55f67c|r", "money")
    check(U.Money(12345678901, true):find("1,234,567g"), "commas")
end)

-- (Coming back online with what was saved, as a new session.)
local function Back(c)
    c.opts.db = c.env.SilvermystSmugglersDB
    c.frames, c.timers = {}, {}
    c:Env()
    c.env.SilvermystSmugglersDB = c.opts.db
    for _, other in ipairs(c.net.clients) do if other.clock > c.clock then c.clock = other.clock end end
    return c:Login()
end

test("a login brings everything over, both ways, and spreads on", function()
    local net = H.Network()
    local a, b, c = Player(net, 1), Player(net, 2), Player(net, 3)
    a:Login()
    local key = a.ns.Journal:Save(nil, "Low tide", LONG)
    a.ns.Locales:Save(nil, { map = 1, x = 0.2, y = 0.2, name = "The Salty Hold", desc = "Mind the step." })
    net:Advance(30)
    a:Logout()
    b:Login()
    for i = 1, 60 do b.ns.Journal:Save(nil, "Night " .. i, "Entry " .. i .. " " .. ("x"):rep(150)) end
    net:Advance(250)
    c.clock = b.clock
    c:Login()
    Back(a)
    net:Advance(120)
    check(Alike(a, b), "a and b")
    check(Alike(b, c), "b and c")
    same(#c.ns.Journal:List(), 61, "entries c holds")
    local got = c.ns.Store:Get("journal", key)
    same(got and got.text, a.ns.Util.Clean(LONG, 3000, true), "long text arrives whole")
    local before = net.sent
    a.ns.Sync:Hello(true)
    net:Advance(20)
    same(net.sent - before, 1, "copies that agree answer a hello with silence")
end)

test("news reaches everyone online at once; newest change wins; removed stays removed", function()
    local net = H.Network()
    local a, b, c = Player(net, 1):Login(), Player(net, 2):Login(), Player(net, 3)
    net:Advance(30)
    local key = a.ns.Locales:Save(nil, { map = 1, x = 0.5, y = 0.5, name = "Smuggler's Cove", icon = "INV_Drink_04", radius = 60 })
    net:Advance(3)
    same(b.ns.Store:Get("locale", key).name, "Smuggler's Cove", "arrived")
    check(b:Said("marked a new Locale: Smuggler's Cove"), "said so")
    check(not b.ns.Locales:Save(key, { name = "Mine" }), "a member can't change another's Locale")
    c.clock = a.clock
    c:Login()
    net:Advance(30)
    c:Logout()
    a.ns.Locales:Delete(key)
    net:Advance(3)
    same(#b.ns.Locales:List(), 0, "removed for b")
    Back(c)
    net:Advance(40)
    same(#c.ns.Locales:List(), 0, "removed for c, who was away")
    same(#a.ns.Locales:List(), 0, "and it did not come back")
end)

test("joining a group syncs with those guildmates", function()
    local net = H.Network()
    local a, b = Player(net, 1):Login(), Player(net, 2):Login()
    net:Advance(30)
    -- (Made while b couldn't hear.)
    b.online = false
    a.ns.Journal:Save(nil, "Alone", "Nobody heard this.")
    net:Advance(5)
    b.online, b.clock = true, a.clock
    a.group, b.group = { b.name }, { a.name }
    a:Fire("GROUP_ROSTER_UPDATE") b:Fire("GROUP_ROSTER_UPDATE")
    net:Advance(25)
    check(Alike(a, b), "same after grouping")
end)

test("boss fights and the server's limits only delay things", function()
    local net = H.Network()
    local a, b = Player(net, 1):Login(), Player(net, 2):Login()
    net:Advance(30)
    a.instance = { id = 36, name = "Deadmines", kind = "party" }
    a.bossFight = true
    a.ns.Journal:Save(nil, "Mid-fight", LONG)
    net:Advance(20)
    same(b.ns.Store:Count("journal"), 0, "held back")
    a.bossFight = false
    net:Advance(40)
    same(b.ns.Store:Count("journal"), 1, "sent after")
end)

test("outsiders are neither heard nor told", function()
    local net = H.Network()
    local a = Player(net, 1):Login()
    local x = Player(net, 5, { guild = "Some Other Guild" }):Login()
    net:Advance(20)
    check(not x.ns:Active(), "inactive in another guild")
    same(x.ns.Journal:Save(nil, "Hi", "Hi"), nil, "can't write there")
    same(next(x.prefixes), nil, "doesn't listen")
    a.opts.roster = { ROSTER[1] }
    a:Fire("GUILD_ROSTER_UPDATE")
    local C = "\5"
    local now = a.clock
    local rec = "R\1journal" .. C .. "k1" .. C .. math.floor(now) .. C .. "Rex Ironsight\3T\3Text\3\3" .. math.floor(now) .. "\3"
    a:Fire("CHAT_MSG_ADDON", "SMSmugglers", "1 1 1 " .. rec, "WHISPER", "Rex-Ironsight")
    a:Fire("CHAT_MSG_ADDON", "SMSmugglers", "2 1 1 " .. rec, "PARTY", "Rex-Ironsight")
    a:Fire("CHAT_MSG_ADDON", a.env.SECRET, a.env.SECRET, "GUILD", a.env.SECRET)
    same(a.ns.Store:Count("journal"), 0, "nothing taken")
end)

test("bad, future and garbled records are refused", function()
    local a = Player(H.Network(), 1):Login()
    local S, now = a.ns.Store, math.floor(a.clock)
    check(not S:Receive("bal", "h1", now + 99999, "5\3X"), "future")
    check(not S:Receive("bal", "h1", now, "\3X"), "no money")
    check(not S:Receive("nope", "h1", now, "5"), "unknown store")
    check(not S:Receive("bal", "h 1|", now, "5\3X"), "bad key")
    check(S:Receive("bal", "h1", now, "5\3X"), "a good one")
    local key = a.ns.Journal:Save(nil, "T", "Mine")
    check(not S:Receive("journal", key, now + 5, "Lil Glen\3T\3Stolen\3\3" .. now .. "\3"), "an entry can't change writer")
    a:Fire("CHAT_MSG_ADDON", "SMSmugglers", "1 1 1 V\1zzz\1x\1\2\2", "GUILD", "Lil-Glen")
    a:Fire("CHAT_MSG_ADDON", "SMSmugglers", "junk", "GUILD", "Lil-Glen")
end)

local HOUR = 3600
test("the money log is read once per line, whoever reads it", function()
    local net = H.Network()
    local now = H.START
    local bank = { money = 5000000, log = {
        { "deposit", "Lil Glen", 100000, now - 200 * 24 * HOUR },
        { "deposit", "Lil Glen", 100000, now - 5 * HOUR },
        { "withdraw", "Brother Bonky", 40000, now - 3 * HOUR },
        { "deposit", "Rex Ironsight", 5000, now - 600 },
        { "deposit", "Rex Ironsight", 5000, now - 500 },
        { "repair", "Rex Ironsight", 700, now - 400 },
        { "buyTab", "Orsten Vahlamed", 1000000, now - 300 },
        { "deposit", nil, 1, now - 100 },
    } }
    local a, b = Player(net, 1, { bank = bank }), Player(net, 2, { bank = bank })
    a:Login() a:OpenBank()
    net:Advance(4)
    same(#a.ns.Bank:Lines(), 6, "lines a read")
    a:CloseBank() a:Logout()
    -- b, who never met a, reads the same log 50 minutes later, after one more.
    b.clock = now + 3000
    table.insert(bank.log, { "deposit", "Rex Ironsight", 5000, now + 2500 })
    bank.money = 5005000
    b:Login() b:OpenBank()
    net:Advance(4)
    same(#b.ns.Bank:Lines(), 7, "lines b read")
    b:Fire("GUILDBANK_UPDATE_MONEY")
    net:Advance(4)
    same(#b.ns.Bank:Lines(), 7, "reading again adds nothing")
    b:CloseBank()
    Back(a)
    net:Advance(60)
    check(Alike(a, b), "same records")
    same(#a.ns.Bank:Lines(), 7, "merged for a")
    same(#b.ns.Bank:Lines(), 7, "merged for b")
    local t = a.ns.Bank:Totals()
    same(t.all.into, 215000, "all in")
    same(t.all.out, 40700, "all out")
    check(#t.months >= 2, "months apart")
    local into = 0
    for _, y in ipairs(t.years) do into = into + y.into end
    same(into, 215000, "years add up")
    same(#a.ns.Bank:Balances(), 1, "one balance for the hour")
    same(a.ns.Bank:Balances()[1].money, 5005000, "the newest")
end)

test("the graph reaches back through the money log, and members are told apart", function()
    local net = H.Network()
    local now = H.START
    local bank = { money = 100000, log = {
        { "deposit", "Lil Glen", 50000, now - 40 * 24 * HOUR },
        { "withdraw", "Rex Ironsight", 20000, now - 10 * 24 * HOUR },
        { "deposit", "Rex Ironsight", 30000, now - 600 },
    } }
    local a = Player(net, 1, { bank = bank }):Login()
    same(#a.ns.Bank:History(), 0, "nothing before the first reading")
    a:OpenBank() net:Advance(4) a:CloseBank()
    local function Money() local m = {} for _, h in ipairs(a.ns.Bank:History()) do m[#m + 1] = h.money end return table.concat(m, " ") end
    same(Money(), "40000 90000 70000 100000 100000", "worked back")
    local h = a.ns.Bank:History()
    check(h[1].worked and not h[#h].worked, "marked as worked out")
    check(now - h[1].time > 39 * 24 * HOUR, "from 40 days back")
    for i = 2, #h do check(h[i].time >= h[i - 1].time, "in order " .. i) end
    -- Two more while nobody looked, then a reading that they explain.
    net:Advance(3 * HOUR, 50)
    table.insert(bank.log, { "deposit", "Lil Glen", 7000, a.clock })
    net:Advance(3 * HOUR, 50)
    table.insert(bank.log, { "withdraw", "Lil Glen", 2000, a.clock })
    bank.money = 105000
    net:Advance(3 * HOUR, 50)
    a:OpenBank() net:Advance(4) a:CloseBank()
    same(Money(), "40000 90000 70000 100000 100000 107000 105000 105000", "filled in between")
    -- Something the log doesn't show: no guessing.
    bank.money = 1000000
    net:Advance(3 * HOUR, 50)
    a:OpenBank() net:Advance(4) a:CloseBank()
    same(a.ns.Bank:History()[9].money, 1000000, "only what was read")
    local t = a.ns.Bank:Totals()
    local who = a.ns.Bank:Members(t.all)
    same(#who, 2, "members")
    same(who[1].label .. " " .. who[1].into .. " " .. who[1].out, "Lil Glen 57000 2000", "biggest depositor first")
    same(who[2].label .. " " .. who[2].into .. " " .. who[2].out, "Rex Ironsight 30000 20000", "then the next")
    for _, list in ipairs({ t.months, t.years }) do
        local into = 0
        for _, sum in ipairs(list) do for _, m in ipairs(a.ns.Bank:Members(sum)) do into = into + m.into end end
        same(into, 87000, "periods add up by member")
    end
    a.ns.UI:Open(1) net:Advance(1)
    for _, f in ipairs(a.frames) do if f.item and f.item.id == t.months[1].id then f:Click() break end end
    local shown = false
    for _, f in ipairs(a.frames) do if f.shown and f.item and f.item.label == "Lil Glen" then shown = true end end
    check(shown, "a month's row opens it by member")
end)

test("a log that can't add up stops the graph where it stops making sense", function()
    local net = H.Network()
    local bank = { money = 1000, log = {
        { "deposit", "Lil Glen", 500, H.START - 9 * HOUR }, { "deposit", "Lil Glen", 5000, H.START - 6 * HOUR },
        { "deposit", "Lil Glen", 400, H.START - 3 * HOUR } } }
    local a = Player(net, 1, { bank = bank }):Login()
    a:OpenBank() net:Advance(4)
    for _, h in ipairs(a.ns.Bank:History()) do check(h.money >= 0, "never below nothing") end
    same(a.ns.Bank:History()[1].money, 600, "starts after the gap")
end)

test("random deposits read by random members are all counted, once", function()
    math.randomseed(7)
    local off, total = 0, 0
    for _ = 1, 25 do
        local net = H.Network()
        local bank = { money = 0, log = {} }
        local players = {}
        for i = 1, 3 do players[i] = Player(net, i, { bank = bank }) players[i]:Login() end
        net:Advance(15)
        local count = 0
        for _ = 1, 12 do
            for _ = 1, math.random(0, 2) do
                table.insert(bank.log, { "deposit", ROSTER[math.random(4, 5)], 10000 * math.random(1, 2), players[1].clock })
                if #bank.log > 25 then table.remove(bank.log, 1) end
                count = count + 1
                net:Advance(math.random(1, 9) * 100, 50)
            end
            local p = players[math.random(3)]
            p:OpenBank()
            net:Advance(4)
            p:CloseBank()
            net:Advance(math.random(1, 9) * 300, 50)
        end
        players[1]:OpenBank() net:Advance(60) players[1]:CloseBank()
        total = total + count
        off = off + math.abs(#players[2].ns.Bank:Lines() - count)
    end
    same(off, 0, "miscounted of " .. total)
end)

test("walking into a Locale shows our card once", function()
    local net = H.Network()
    local a = Player(net, 1):Login()
    a.ns.Locales:Save(nil, { map = 1, x = 0.5, y = 0.5, name = "The Salty Hold", desc = "Mind the step.", radius = 40 })
    a.pos = { map = 1, x = 0.8, y = 0.5 }
    net:Advance(10)
    check(not a.env.SilvermystLocaleCard, "not from afar")
    a.pos.x, a.combat = 0.53, true
    net:Advance(5)
    check(not a.env.SilvermystLocaleCard, "not in a fight")
    a.combat = false
    net:Advance(2)
    local card = a.env.SilvermystLocaleCard
    check(card and card:IsShown(), "shown")
    same(card.name:GetText(), "The Salty Hold", "its name")
    net:Advance(10)
    check(not card:IsShown(), "gone after")
    a.pos.x = 0.8 net:Advance(3) a.pos.x = 0.5 net:Advance(3)
    check(not card:IsShown(), "not again so soon")
    a.pos.x = 0.8 net:Advance(700, 0.5) a.pos.x = 0.5 net:Advance(3)
    check(card:IsShown(), "again later")
    a:Slash("cards off")
    same(a.ns.db.settings.cards, "off", "off")
end)

-- A stand-in for what Cinematic does with the game's zone text: a frame
-- later, its Subzone card shows the two lines, unless one came just before.
local function Cinematic(c, settings)
    local env, cards = c.env, {}
    c.addons, env.CinematicDB = { Cinematic = true }, settings or {}
    local frame = env.CreateFrame("Frame", "CinematicCard", env.UIParent)
    local last = -100
    env.hooksecurefunc("FadingFrame_Show", function()
        env.C_Timer.After(0, function()
            local name, under = env.SubZoneTextString:GetText(), env.ZoneTextString:GetText()
            env.C_Timer.After(0.5, function()
                if c.noCard or env.GetTime() - last < 10 then return end
                last = env.GetTime()
                table.insert(cards, { name, under })
                frame:SetScript("OnUpdate", function() end)
                env.C_Timer.After(4, function() frame:SetScript("OnUpdate", nil) end)
            end)
        end)
    end)
    return cards
end

test("with Cinematic on, the card is Cinematic's", function()
    local net = H.Network()
    local a = Player(net, 1)
    local cards = Cinematic(a)
    a:Login()
    a.ns.Locales:Save(nil, { map = 1, x = 0.5, y = 0.5, name = "The Salty Hold", desc = "Mind the step.", radius = 40 })
    a.pos.x = 0.8
    net:Advance(20)
    -- The game names the subzone as we walk in: its card first, then ours.
    a.env.ZoneTextString:SetText("Elwynn Forest") a.env.SubZoneTextString:SetText("Goldshire")
    a.env.FadingFrame_Show(a.env.SubZoneTextFrame)
    a.pos.x = 0.5
    net:Advance(25)
    same(#cards, 2, "cards")
    same(cards[1][1], "Goldshire", "first")
    same(cards[2] and cards[2][1], "The Salty Hold", "then the Locale")
    same(cards[2] and cards[2][2], "Mind the step.", "with its description")
    same(a.env.ZoneTextString:GetText(), "Elwynn Forest", "the game's words put back")
    same(a.env.SubZoneTextString:GetText(), "Goldshire", "both of them")
    check(not a.env.SilvermystLocaleCard, "ours stayed away")
end)

test("our card steps in when Cinematic's can't", function()
    for _, how in ipairs({ "off", "silent" }) do
        local net = H.Network()
        local a = Player(net, 1)
        local cards = Cinematic(a, how == "off" and { storyZoneSubzones = false } or {})
        a.noCard = true
        a:Login()
        a.ns.Locales:Save(nil, { map = 1, x = 0.5, y = 0.5, name = "The Salty Hold", radius = 40 })
        net:Advance(16)
        same(#cards, 0, "none from Cinematic")
        check(a.env.SilvermystLocaleCard, "ours was shown (" .. how .. ")")
    end
end)

test("Locales show on their map and the continent, and can be marked there", function()
    local net = H.Network()
    local a = Player(net, 1):Login()
    local key = a.ns.Locales:Save(nil, { map = 1, x = 0.5, y = 0.4, name = "The Salty Hold" })
    local map = a.env.WorldMapFrame
    same(#map.pins, 1, "on its map")
    map.mapID = 10 map.provider:RefreshAllData()
    same(#map.pins, 1, "on the continent")
    same(map.pins[1].at[1], 0.25, "in the right place")
    map.mapID = 2 map.provider:RefreshAllData()
    same(#map.pins, 0, "not next door")
    map.pins = {} map.mapID = 1 map.provider:RefreshAllData()
    map.pins[1]:OnMouseEnter()
    map.pins[1]:OnMouseClickAction("LeftButton")
    check(a.env.SilvermystSmugglersWindow:IsShown(), "a click opens it")
    local catcher
    for _, f in ipairs(map.ScrollContainer.children) do if f.kind == "Button" then catcher = f end end
    catcher:Click("LeftButton")
    same(a.env.SilvermystSmugglersWindow.shown, true, "the form opens")
    check(a.ns.Store:Get("locale", key), "still there")
end)

local function Grouped(net, ...)
    local all = { ... }
    for _, p in ipairs(all) do
        p.group = {}
        for _, q in ipairs(all) do if q ~= p then table.insert(p.group, q.name) end end
        p:Fire("GROUP_ROSTER_UPDATE")
    end
end
local function TurnIn(p, id, title)
    p.quest = { id, title }
    p:Fire("QUEST_COMPLETE")
    p:Fire("QUEST_TURNED_IN", id, 100, 100)
end

test("quests done together are logged once", function()
    local net = H.Network()
    local a, b, c = Player(net, 1):Login(), Player(net, 2):Login(), Player(net, 3):Login()
    net:Advance(20)
    TurnIn(a, 9, "Alone")
    same(#a.ns.Log:Entries(), 0, "not alone")
    a.group = { "Some Stranger" } a:Fire("GROUP_ROSTER_UPDATE")
    TurnIn(a, 9, "With a stranger")
    same(#a.ns.Log:Entries(), 0, "not with strangers")
    Grouped(net, a, b)
    TurnIn(a, 11, "Red Silk Bandanas")
    net:Advance(120)
    TurnIn(b, 11, "Red Silk Bandanas")
    net:Advance(20)
    for _, p in ipairs({ a, b, c }) do same(#p.ns.Log:Entries(), 1, p.name .. "'s entries") end
    same(c.ns.Log:Sentence(c.ns.Log:Entries()[1]), 'Brother Bonky and Orsten Vahlamed finished "Red Silk Bandanas"', "reads well")
    net:Advance(600, 1)
    TurnIn(a, 11, "Red Silk Bandanas")
    same(#a.ns.Log:Entries(), 2, "a repeat is a second time")
end)

test("dungeons and raids are logged at the last boss, or on leaving", function()
    local net = H.Network()
    local a, b, c = Player(net, 1):Login(), Player(net, 2):Login(), Player(net, 3):Login()
    net:Advance(20)
    Grouped(net, a, b)
    for _, p in ipairs({ a, b }) do
        p.instance = { id = 36, name = "Deadmines", kind = "party" }
        p.group = { "secret" } -- (names hidden inside)
        p:Fire("GROUP_ROSTER_UPDATE")
        p:Fire("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
        p:Fire("ENCOUNTER_END", 2, "Sneed", 1, 5, 0)
        p:Fire("ENCOUNTER_END", 3, "Edwin VanCleef", 1, 5, 1)
        p:Fire("LFG_COMPLETION_REWARD")
    end
    net:Advance(20)
    same(#c.ns.Log:Entries(), 1, "one entry")
    local e = c.ns.Log:Entries()[1]
    same(c.ns.Log:Sentence(e), "Brother Bonky and Orsten Vahlamed cleared Deadmines", "reads well")
    same(e.detail, "Rhahk'Zor, Edwin VanCleef", "its bosses, not the wipe")
    check(c:Said("cleared Deadmines"), "c hears of it")
    -- A raid nobody finishes: written 10 minutes after leaving, a /reload in between.
    a.instance = { id = 3000, name = "Hyjal Summit", kind = "raid" }
    a:Fire("PLAYER_ENTERING_WORLD")
    net:Advance(35)
    a:Fire("ENCOUNTER_END", 9, "Bandalar", 1, 20, 1)
    a.instance = nil
    local group = a.group
    Back(a) a.group = group
    net:Advance(120, 0.5)
    same(#a.ns.Log:Entries(), 1, "not yet")
    net:Advance(600, 0.5)
    same(#a.ns.Log:Entries(), 2, "after a while")
    same(a.ns.Log:Sentence(a.ns.Log:Entries()[1]), "Brother Bonky and Orsten Vahlamed fought through Hyjal Summit", "reads well")
end)

test("the journal: only its writer changes an entry, an officer may remove it", function()
    local net = H.Network()
    local a, b, o = Player(net, 1):Login(), Player(net, 2):Login(), Player(net, 3, { officer = true }):Login()
    net:Advance(30)
    local key = a.ns.Journal:Save(nil, "", "I took the oars |cffff0000myself|r.")
    net:Advance(5)
    same(b.ns.Store:Get("journal", key).title, "Untitled", "a title is given")
    check(not b.ns.Store:Get("journal", key).text:find("|", 1, true), "no color codes")
    check(not b.ns.Journal:Save(key, "x", "x"), "b can't change it")
    check(not o.ns.Journal:Save(key, "x", "x"), "nor an officer")
    check(not b.ns.Journal:Delete(key), "b can't remove it")
    a.ns.Journal:Save(key, "Oars", "I took the oars.")
    net:Advance(5)
    same(b.ns.Store:Get("journal", key).title, "Oars", "changed")
    check(o.ns.Journal:Delete(key), "an officer can")
    net:Advance(5)
    same(#a.ns.Journal:List(), 0, "gone")
    same(a.ns.Store:Get("journal", key).text, "", "its words too")
end)

test("every tab opens, empty and full, and every command answers", function()
    local net = H.Network()
    local bank = { money = 1234567, log = { { "deposit", "Lil Glen", 100000, H.START - 5 * HOUR } } }
    local a = Player(net, 1, { bank = bank, unknownEvents = { GUILDBANKFRAME_OPENED = true } }):Login()
    for i = 1, 4 do a.ns.UI:Open(i) net:Advance(1) end
    a:OpenBank() net:Advance(4)
    a.ns.Locales:Save(nil, { map = 1, x = 0.2, y = 0.2, name = "Cove" })
    a.ns.Journal:Save(nil, "One", LONG)
    for i = 1, 4 do a.ns.UI:Open(i) net:Advance(1) end
    a:Slash("mark")
    a.ns.UI:ShowLocale(a.ns.Locales:List()[1].key)
    a:Slash("status") a:Slash("help") a:Slash("pins") a:Slash("quiet") a:Slash("cards own") a:Slash("sync") a:Slash("card")
    check(a:Said("Guild bank: read"), "status")
    a:Slash("") check(not a.env.SilvermystSmugglersWindow:IsShown(), "closes")
    local x = Player(net, 5, { guild = false }):Login()
    x:Slash("") x:Slash("mark") x:Slash("sync")
    check(x:Said("Only characters in"), "says why")
end)

test("thousands of records still sync", function()
    local net = H.Network()
    local a, b = Player(net, 1), Player(net, 2)
    a:Login()
    for i = 1, 4000 do a.ns.Store:Put("bal", "h" .. i, { money = i, by = "Lil Glen" }, true) end
    net:Advance(12)
    b.clock = a.clock
    b:Login()
    net:Advance(480, 0.25)
    same(b.ns.Store:Count("bal"), 4000, "all there")
end)

print(("%d checks passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
