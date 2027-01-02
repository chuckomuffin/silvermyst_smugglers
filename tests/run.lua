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
    same(#a.ns.Bank:Lines(), 7, "lines a read")
    a:CloseBank() a:Logout()
    -- b, who never met a, reads the same log 50 minutes later, after one more.
    b.clock = now + 3000
    table.insert(bank.log, { "deposit", "Rex Ironsight", 5000, now + 2500 })
    bank.money = 5005000
    b:Login() b:OpenBank()
    net:Advance(4)
    same(#b.ns.Bank:Lines(), 8, "lines b read")
    b:Fire("GUILDBANK_UPDATE_MONEY")
    net:Advance(4)
    same(#b.ns.Bank:Lines(), 8, "reading again adds nothing")
    b:CloseBank()
    Back(a)
    net:Advance(60)
    check(Alike(a, b), "same records")
    same(#a.ns.Bank:Lines(), 8, "merged for a")
    same(#b.ns.Bank:Lines(), 8, "merged for b")
    local t = a.ns.Bank:Totals()
    same(t.all.into, 215000, "all in")
    same(t.all.out, 1040700, "all out")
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
    a.env.SilvermystSmugglersWindow:Hide()
    local round = a.env.Krowi_WorldMapButtons2
    round:Click() check(catcher:IsShown(), "waiting for the spot") round:Click() check(not catcher:IsShown(), "and not")
    round:Run("OnEnter") round:Click() catcher:Click("RightButton") check(not catcher:IsShown(), "stopped")
    round:Click() catcher:Click("LeftButton")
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

test("the map button joins the column of round buttons", function()
    local a = Player(H.Network(), 1)
    -- Another addon with the same library, before us and after us.
    local function Other()
        local b = a.env.LibStub("Krowi_WorldMapButtons-1.4"):Add(nil, "Button")
        b.Refresh = function() end
        b:SetSize(32, 32)
        return b
    end
    for _, file in ipairs({ "LibStub/LibStub.lua", "Krowi_WorldMapButtons/Krowi_WorldMapButtons.lua" }) do
        local chunk = assert(loadfile("SilvermystSmugglers/Libs/" .. file)) setfenv(chunk, a.env) chunk()
    end
    local one = Other()
    a:Login()
    local two, map = Other(), a.env.WorldMapFrame
    local ours = a.env.Krowi_WorldMapButtons3
    local function Tops()
        local _, _, _, edge = map.ScrollContainer:Rect()
        local out = {}
        for i, b in ipairs({ map.overlayFrames[1], one, ours, two }) do
            local l, _, _, t = b:Rect()
            out[i] = b.shown and (l - (map:Rect())) .. ":" .. edge - t or "-"
        end
        return table.concat(out, " ")
    end
    map:OnMapChanged() same(Tops(), "3:0 3:32 3:64 3:96", "one below the other")
    one:Hide() map:OnMapChanged() same(Tops(), "3:0 - 3:32 3:64", "closing the gap")
    a.guild = "Somebody Else" map:OnMapChanged() same(Tops(), "3:0 - - 3:32", "not for other guilds")
end)

test("the window opens and closes with a sound, if wanted", function()
    local a = Player(H.Network(), 1):Login()
    local function Heard() local s = table.concat(a.sounds, " ") a.sounds = {} a.env.PlaySound = function(id) table.insert(a.sounds, id) end return s end
    a:Slash("") same(Heard(), "829", "open") a.ns.UI:Open(3) same(Heard(), "", "another tab")
    local w = a.env.SilvermystSmugglersWindow
    w:Run("OnHide") w:Run("OnShow") same(Heard(), "", "the interface hidden and back")
    a:Slash("") same(Heard(), "830", "close")
    a.ns.db.settings.sounds = false a:Slash("") a:Slash("") same(Heard(), "", "off")
end)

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
    for i = 1, 7 do a.ns.UI:Open(i) net:Advance(1) end
    a:OpenBank() net:Advance(4)
    a.ns.Locales:Save(nil, { map = 1, x = 0.2, y = 0.2, name = "Cove" })
    a.ns.Journal:Save(nil, "One", LONG)
    for i = 1, 7 do a.ns.UI:Open(i) net:Advance(1) end
    a:Slash("mark")
    a.ns.UI:ShowLocale(a.ns.Locales:List()[1].key)
    a:Slash("timeline") a:Slash("options") a:Slash("status") a:Slash("help") a:Slash("pins") a:Slash("quiet") a:Slash("cards own") a:Slash("sync") a:Slash("card")
    check(a:Said("Guild bank: read"), "status")
    a:Slash("") check(not a.env.SilvermystSmugglersWindow:IsShown(), "closes")
    local x = Player(net, 5, { guild = false }):Login()
    x:Slash("") x:Slash("mark") x:Slash("sync")
    check(x:Said("Only characters in"), "says why")
end)

test("every style repaints an open window and keeps what's being written", function()
    local net = H.Network()
    local a = Player(net, 1):Login()
    same(a.ns.Widgets.style.id, "forever", "the default")
    a.ns.UI:Open(4) a.ns.UI:Open(3) a.ns.UI:ShowTimeline() a.ns.UI:Open(7)
    a.ns.UI:EditLocale(nil, { map = 1, x = 0.5, y = 0.5 })
    local box
    for _, f in ipairs(a.frames) do if f.kind == "EditBox" and f:GetText() == "" then box = box or f end end
    box:SetText("half a name")
    local seen = {}
    for _, style in ipairs(a.ns.Widgets.STYLES) do
        a.ns.Widgets.SetStyle(style.id)
        seen[table.concat(box.color, ",")] = true
        same(a.env.SilvermystSmugglersWindow.fill == nil, style.native or false, style.id .. " window")
        for i = 1, 7 do a.ns.UI:Open(i) end
    end
    same(box:GetText(), "half a name", "kept")
    check(Count(seen) >= 3, "texts recolored")
    a.ns.Widgets.SetStyle("nonsense") same(a.ns.Widgets.style.id, "forever", "unknown falls back")
    -- Text must be readable on everything it is written on.
    local function Lum(c)
        local v = {}
        for i = 1, 3 do v[i] = c[i] <= 0.03928 and c[i] / 12.92 or ((c[i] + 0.055) / 1.055) ^ 2.4 end
        return 0.2126 * v[1] + 0.7152 * v[2] + 0.0722 * v[3]
    end
    for _, style in ipairs(a.ns.Widgets.STYLES) do
        a.ns.Widgets.SetStyle(style.id)
        local C = a.ns.Widgets.COLORS
        for _, ink in ipairs({ "text", "soft", "gold", "into", "out", "bad" }) do
            for _, paper in ipairs({ "bg", "panel", "field", "menu", "raised" }) do
                local p, k = C[paper], C[paper][4] or 1
                local x = Lum({ p[1] * k + C.bg[1] * (1 - k), p[2] * k + C.bg[2] * (1 - k), p[3] * k + C.bg[3] * (1 - k) })
                local y = Lum(C[ink])
                local ratio = (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05)
                check(ratio >= 4.5, ("%s: %s on %s is %.1f"):format(style.id, ink, paper, ratio))
            end
        end
    end
end)

test("options are saved, and the old notice switch carries over", function()
    local net = H.Network()
    local a = Player(net, 1, { db = { settings = { announce = false } } }):Login()
    local s = a.ns.db.settings
    check(not s.sayLocale and not s.sayLog and s.sayEvent and s.announce == nil, "carried over")
    a.ns.UI:Open(7)
    local function Click(label)
        for _, f in ipairs(a.frames) do if f.label and f.label.text == label then f:Click() return end end
        error("no button " .. label)
    end
    Click("115%") Click("12 s") Click("Our own")
    same(s.scale, 1.15, "size") same(a.env.SilvermystSmugglersWindow.scale, 1.15, "applied")
    same(s.cardSeconds, 12, "card") same(s.cards, "own", "cards")
    s.style = "parchment"
    local b = Back(a)
    same(b.ns.Widgets.style.id, "parchment", "style after a login")
    check(b.category, "listed in the game's options")
end)

local function Did(c, kind, title, zone, members, detail, ago, done)
    c.ns.Store:Put("log", c.ns.Store:NewKey(), { author = members:match("^[^,]+"), kind = kind, ref = 1, title = title, zone = zone,
        time = c.ns.Util.Now() - ago, members = members, detail = detail, done = done and 1 or 0 }, true)
end

test("the log is filtered by every filter at once", function()
    local a = Player(H.Network(), 1):Login()
    Did(a, "q", "Red Bandanas", "Westfall", "Lil Glen,Rex Ironsight", "", 100)
    Did(a, "q", "Wolves [100%]", "Elwynn Forest", "Lil Glen,Brother Bonky", "", 40 * 86400)
    Did(a, "d", "Deadmines", "Deadmines", "Lil Glen,Brother Bonky", "Sneed, Mr. Smite", 3 * 86400, true)
    local function N(want) return #a.ns.Log:Filter(want) end
    same(N({}), 3, "all") same(N({ kind = "q" }), 2, "kind") same(N({ member = "Rex Ironsight" }), 1, "member")
    same(N({ member = "Rex" }), 0, "whole names only") same(N({ zone = "Westfall" }), 1, "place")
    same(N({ since = a.ns.Util.Now() - 7 * 86400 }), 2, "time") same(N({ text = "SMITE" }), 1, "boss")
    same(N({ text = "[100%" }), 1, "signs are plain text") same(N({ text = "bonky" }), 2, "name in search")
    same(N({ kind = "q", member = "Brother Bonky", text = "wol" }), 1, "together")
    local people, places = a.ns.Log:Names()
    same(#people, 3, "people") same(#places, 3, "places")
    -- By hand, through the window.
    a.ns.UI:Open(3)
    local function Button(label)
        for _, f in ipairs(a.frames) do if f.label and f.label.text == label then return f end end
    end
    Button("Any member"):Click()
    local row
    for _, f in ipairs(a.frames) do if f.item and f.item.value == "Rex Ironsight" then row = f end end
    row:Click()
    check(Button("Rex Ironsight"), "picked") check(Button("Clear"):IsShown(), "can be cleared")
    Button("Clear"):Click()
    check(Button("Any member") and not Button("Clear"):IsShown(), "cleared")
end)

test("the Timeline finds firsts and milestones", function()
    local net = H.Network()
    local a = Player(net, 1):Login()
    Did(a, "d", "Deadmines", "Deadmines", "Lil Glen,Brother Bonky", "Sneed", 5000, true)
    Did(a, "d", "Deadmines", "Deadmines", "Lil Glen,Rex Ironsight", "Sneed", 4000, true)
    Did(a, "d", "Stockade", "Stockade", "Lil Glen,Rex Ironsight", "", 3900, false)
    Did(a, "r", "Hyjal", "Hyjal", "Lil Glen,Rex Ironsight", "Bandalar, a boss", 3000, false)
    Did(a, "r", "Hyjal", "Hyjal", "Lil Glen,Rex Ironsight", "Bandalar, Gloom", 2000, false)
    for i = 1, 50 do Did(a, "q", "Q" .. i, "Westfall", "Lil Glen,Rex Ironsight", "", 1000 - i) end
    a.ns.Store:Put("bal", "x1", { money = 900000, by = "Lil Glen" })
    net:Advance(3700, 1)
    a.ns.Store:Put("bal", "x2", { money = 6000000, by = "Lil Glen" })
    net:Advance(3700, 1)
    a.ns.Store:Put("bal", "x3", { money = 900000, by = "Lil Glen" })
    net:Advance(3700, 1)
    a.ns.Store:Put("bal", "x4", { money = 6000000, by = "Lil Glen" })
    local have, n = {}, 0
    for _, e in ipairs(a.ns.Timeline:Events()) do have[e.title] = e n = n + 1 end
    check(have["First clear of Deadmines"] and have["First clear of Deadmines"].desc:find("Bonky"), "first clear, by the first")
    check(have["First kill in Hyjal"], "boss") check(have["50 quests finished together"], "quests")
    check(have["The guild bank reached 500 gold"], "gold, once")
    same(n, 5, "nothing more")
end)

test("events: level 60 and joining are kept once, written ones by their writer", function()
    local net = H.Network()
    local a, b, o = Player(net, 1), Player(net, 2), Player(net, 3, { officer = true })
    for _, c in ipairs({ a, b, o }) do c.levels = { ["Lil Glen"] = 59, ["Rex Ironsight"] = 60 } c:Login() c:Fire("GUILD_ROSTER_UPDATE") end
    net:Advance(20)
    for _, c in ipairs({ a, b, o }) do
        c.levels["Lil Glen"] = 60
        c:Fire("GUILD_ROSTER_UPDATE")
        c:Fire("CHAT_MSG_SYSTEM", "Lil Glen has joined the guild.")
        c:Fire("CHAT_MSG_SYSTEM", c.env.SECRET)
    end
    net:Advance(150)
    same(#a.ns.Timeline:Events(), 2, "both, once") check(Alike(a, b) and Alike(a, o), "same everywhere")
    local T = a.ns.Timeline
    check(not T:Save(nil, "", "", ""), "needs words") check(not T:Save(nil, "x", "2026-02-30", ""), "no such day")
    check(not T:Save(nil, "x", "2099-01-01", ""), "not yet") check(not T:Save(nil, "x", "tuesday", ""), "not a day")
    local key = T:Save(nil, "Founded", "2026-11-04", "At the\ndocks")
    net:Advance(5)
    local rec = b.ns.Store:Get("event", key)
    same(os.date("%Y-%m-%d", rec.time), "2026-11-04", "the day") check(b:Said("added to the Timeline: Founded"), "told")
    check(not b.ns.Timeline:Save(key, "Mine now", "", ""), "not another's") check(not b.ns.Timeline:Delete(key), "nor removed")
    a.ns.UI:ShowTimeline() net:Advance(1)
    check(o.ns.Timeline:Delete(key), "an officer may") net:Advance(5)
    same(#a.ns.Timeline:Events(), 2, "gone")
end)

local TREES = { { { "Arms", 31 }, { "Fury", 20 }, { "Protection", 0 } }, { { "Arms", 0 }, { "Fury", 5 }, { "Protection", 41 } } }

test("the roster joins what the game tells with what members share", function()
    local net = H.Network()
    local club = {
        { name = "Orsten Vahlamed", profession1Name = "Mining", profession1Rank = 210, profession2Name = "Smithing", profession2Rank = 240 },
        { name = "Brother Bonky", profession1Name = "Alchemy", profession1Rank = 120 }, {},
        { name = "Far Away", level = 44, guildRank = "Corsair", guildRankOrder = 3, classID = 1 },
    }
    local info = { ["Orsten Vahlamed"] = { level = 60, class = "Warrior", rank = "Commodore", rankIndex = 0, online = true } }
    local profs = { [1] = { "Mining", 200, 225 }, [2] = { "Smithing", 240, 300 }, [5] = { "Cooking", 150, 225 } }
    local a = Player(net, 1, { talents = TREES, profs = profs, info = info, club = club }):Login()
    local b = Player(net, 2, { info = info, club = club }):Login()
    net:Advance(60)
    local function Of(c, name) for _, m in ipairs(c.ns.Roster:Members()) do if m.name == name then return m end end end
    same(#b.ns.Roster:Members(), 6, "everyone, and who only the guild window lists")
    local m, R = Of(b, "Orsten Vahlamed"), b.ns.Roster
    same(R:TalentText(m.talents), "31/20/0  Arms", "talents shared") same(R:TalentText(m.other), "0/5/41  Protection", "second set")
    same(R:ProfText(m), "Mining 210, Smithing 240", "the higher skill") same(m.profs[3].name .. m.profs[3].rank, "Cooking150", "cooking")
    same(m.level .. m.class .. m.rank, "60WarriorCommodore", "from the game")
    same(R:ProfText(Of(b, "Brother Bonky")), "Alchemy 120", "without their addon's word") check(not Of(b, "Brother Bonky").talents, "no talents")
    same(Of(b, "Far Away").class .. Of(b, "Far Away").level, "Warrior44", "offline member")
    -- Skills going up one by one are not a message each.
    local before = a.ns.Store:Get("char", next(a.ns.Store:All("char"))).ver
    for i = 1, 20 do profs[1][2] = 210 + i a:Fire("SKILL_LINES_CHANGED") net:Advance(5) end
    net:Advance(130)
    local rec = a.ns.Store:Get("char", next(a.ns.Store:All("char")))
    check(rec.ver > before and rec.profs:find("Mining=230", 1, true), "the last one is told")
    a.spec = 2 a:Fire("ACTIVE_TALENT_GROUP_CHANGED") net:Advance(130)
    same(R:TalentText(Of(b, "Orsten Vahlamed").talents), "0/5/41  Protection", "switched")
    check(Alike(a, b), "same everywhere")
    a:Slash("status") check(a:Said("talents Arms=0/Fury=5/Protection=41; professions Mining=230=225"), "status")
    -- The tab.
    b.ns.UI:Open(6) net:Advance(1)
    local function Rows()
        local out = {}
        for _, f in ipairs(b.frames) do if f.item and f.cells and f.shown then out[#out + 1] = f.item.name end end
        return out
    end
    same(#Rows(), 6, "rows") same(Rows()[1], "Orsten Vahlamed", "highest level first")
    for _, f in ipairs(b.frames) do if f.text and type(f.text) == "table" and f.text.text == "Name" then f:Click() end end
    same(Rows()[1], "Brother Bonky", "by name")
    for _, f in ipairs(b.frames) do
        if f.kind == "EditBox" and f.scripts.OnTextChanged and f.w == 190 then f:SetText("COOK") f:Run("OnTextChanged") end
    end
    same(table.concat(Rows(), ","), "Orsten Vahlamed", "search finds a profession")
end)

test("the action bar shortcut is made once and put on the cursor", function()
    local a = Player(H.Network(), 1):Login()
    a.ns.UI:Open(7)
    local function Press() for _, f in ipairs(a.frames) do if f.label and f.label.text == "Make a shortcut" then f:Click() end end end
    a.combat = true Press() same(#a.macros, 0, "not in a fight") check(a:Said("during a fight"), "says so")
    a.combat = false Press() Press()
    same(#a.macros, 1, "one") same(a.macros[1][3], "/sms", "opens the window") same(a.held, 1, "on the cursor")
    a.macros, a.held = {}, nil
    for i = 1, 120 do a.macros[i] = { "m" .. i } end
    Press() check(a:Said("macros are full") and not a.held, "full")
end)

test("the game's guild log is read by many and listed once", function()
    local net, T = H.Network(), H.START
    local events = {
        { "join", "Orsten Vahlamed-", nil, nil, T - 70 * 86400 },
        { "invite", "Orsten Vahlamed-", "Lil Glen", nil, T - 5000 }, { "join", "Lil Glen", nil, nil, T - 4900 },
        { "promote", "Orsten Vahlamed", "Lil Glen", "Corsair", T - 3000 }, { "demote", "Orsten Vahlamed", "Lil Glen", "Deckhand", T - 2000 },
        { "remove", "Orsten Vahlamed", "Old Salt", nil, T - 1500 }, { "quit", "Tam Reed", nil, nil, T - 1000 },
        { "motd", "x", nil, nil, T - 900 }, { "join", nil, nil, nil, T - 800 },
    }
    for i = 1, 6 do table.insert(events, { "join", "New Hand" .. string.char(64 + i), nil, nil, T - 10 * 86400 + i }) end
    local a, b = Player(net, 1, { events = events }), Player(net, 2, { events = events })
    a:Login() net:Advance(1700, 1)
    b.clock = a.clock b:Login() net:Advance(9000, 1)
    local late = Player(net, 3) -- (whose own list is empty)
    late:Login() net:Advance(120)
    for _, c in ipairs({ a, b, late }) do
        same(#c.ns.Log:Filter({ kind = "g" }), 13, c.first .. " lists each once")
    end
    check(Alike(a, b) and Alike(a, late), "same everywhere")
    -- Weeks later, read again.
    a.clock, b.clock, late.clock = a.clock + 40 * 86400, b.clock + 40 * 86400, late.clock + 40 * 86400
    net:Advance(2000, 1)
    same(#a.ns.Log:Filter({ kind = "g" }), 13, "still once")
    local titles = {}
    for _, e in ipairs(a.ns.Log:Entries()) do titles[#titles + 1] = e.title end
    same(titles[1], "Tam Reed left the guild", "newest first")
    local all = table.concat(titles, "\n")
    check(all:find("Orsten Vahlamed promoted Lil Glen to Corsair", 1, true), "promoted") check(all:find("removed Old Salt from", 1, true), "removed")
    same(#a.ns.Log:Filter({ member = "Lil Glen" }), 4, "by member") same(#a.ns.Log:Filter({ text = "corsair" }), 1, "search")
    local joins = {}
    for _, e in ipairs(a.ns.Timeline:Events()) do joins[e.title] = e end
    check(joins["6 members joined the guild"] and joins["Lil Glen joined the guild"], "joins on the Timeline")
    same(Count(joins), 3, "and nothing else there")
    a:Slash("status") check(a:Said("15 lines at the last reading, guild news items: 0"), "status")
    a.ns.UI:Open(3) net:Advance(2)
end)

test("a 2.2 copy doesn't chatter over the guild log", function()
    local net = H.Network()
    local a = Player(net, 1, { events = { { "join", "Lil Glen", nil, nil, H.START - 9000 } } }):Login()
    local b = Player(net, 2):Login()
    b.ns.Store.ORDER, b.ns.Store.SCHEMA.guild = { "locale", "log", "journal", "tx", "bal", "event" }, nil
    a.ns.Timeline:Save(nil, "Founded", "", "")
    net:Advance(120)
    same(Count(b.ns.Store:All("event")), 1, "events still sync")
    same(Count(a.ns.Store:All("guild")), 1, "read")
    local before = net.sent
    a.ns.Sync:Hello(true) b.ns.Sync:Hello(true) net:Advance(30)
    same(net.sent - before, 2, "two hellos and no more")
end)

test("a newer version is noticed, both ways, once", function()
    local net = H.Network()
    local a, b, d = Player(net, 1), Player(net, 2), Player(net, 4)
    a:Login() b:Login() d:Login()
    b.ns.VERSION, d.ns.VERSION = "2.10.0", "2.10.0"
    net:Advance(40)
    same(a.ns.Update:Available(), "2.10.0", "seen (10 is more than 2)")
    check(not b.ns.Update:Available(), "not the other way")
    local told = 0
    a.ns.Sync:Hello(true) net:Advance(20) b.ns.Sync:Hello(true) net:Advance(20)
    for _, line in ipairs(a.chat) do if line:find("2.10.0 is out", 1, true) then told = told + 1 end end
    same(told, 1, "told once")
    for _, c in ipairs({ a, b }) do
        for _, style in ipairs(c.ns.Widgets.STYLES) do
            c.ns.UI:Open(1)
            c.ns.Widgets.SetStyle(style.id)
            local w = c.env.SilvermystSmugglersWindow
            local shown = style.native and w.chrome.title or w.newer.shown and w.newer:GetText() or ""
            same(shown:find("Version 2.10.0 is available", 1, true) ~= nil, c == a, style.id .. " title")
            same(w.news:IsShown(), c == a, style.id .. " button")
        end
    end
    a.ns.UI:Open(7)
    for _, bad in ipairs({ "9", "9.9", "9.9.9x", "99999.0.0", "|cff.1.1", "" }) do a.ns.Update:Heard(bad, "x") end
    same(a.ns.Update:Available(), "2.10.0", "nonsense ignored")
    local later = Back(a) net:Advance(20)
    check(later:Said("2.10.0 is out"), "reminded at the next login")
    later.opts.db = later.env.SilvermystSmugglersDB
end)

-- Two guildmates, the first with a storied cutlass in slot 1.
local function Storied(keep, opts)
    local net = H.Network()
    net.keepIds = keep
    local a, b = Player(net, 1, opts), Player(net, 2, opts)
    a:Login() b:Login()
    local guid = a.bags[a:Loot(10)].guid
    net:Advance(15)
    local key = assert(a.ns.Items:Save(nil, "Widow's Kiss", "It was hers.\nThen it was mine.", guid, 10, "Worn Cutlass"))
    net:Advance(25)
    return net, a, b, key
end
local function Shows(c, slot) return c:Tip(c.bags[slot].guid, c.bags[slot].id):find("Widow's Kiss", 1, true) ~= nil end

local function Titles(c, kind)
    local out = {}
    for _, e in ipairs(c.ns.Timeline:Events()) do if e.kind == kind then out[#out + 1] = e.title end end
    return table.concat(out, "; ")
end

test("bank tabs bought are in the Timeline, once each", function()
    local net, now = H.Network(), H.START
    local bank = { money = 5000000, tabs = 3, log = {
        { "buyTab", "Rex Ironsight", 0, now - 60 * HOUR },
        { "deposit", "Lil Glen", 100000, now - 30 * HOUR },
        { "withdrawForTab", "Orsten Vahlamed", 2500000, now - 5 * HOUR }, { "buyTab", "Orsten Vahlamed", 0, now - 5 * HOUR },
        { "withdrawForTab", "Orsten Vahlamed", 5000000, now - 5 * HOUR }, { "buyTab", "Orsten Vahlamed", 5000000, now - 5 * HOUR },
    } }
    local a, b = Player(net, 1, { bank = bank, officer = true }), Player(net, 2, { bank = bank })
    a:Login() b:Login() a:OpenBank() net:Advance(4)
    local WANT = "Orsten Vahlamed bought guild bank tab 3; Orsten Vahlamed bought guild bank tab 2; Rex Ironsight bought guild bank tab 1"
    local function Sorted(c) local t = c.ns.Util.Split(Titles(c, "t"), "; ") table.sort(t) return table.concat(t, "; ") end
    local want = a.ns.Util.Split(WANT, "; ") table.sort(want) want = table.concat(want, "; ")
    same(Sorted(a), want, "bought before the addon looked")
    same(math.floor((now - a.ns.Store:Get("event", "tab1").time) / HOUR), 59, "on its day")
    same(a.ns.Bank:Totals().all.out, 7500000, "each cost counted once")
    net:Advance(20) b:OpenBank() net:Advance(20)
    same(Sorted(b), want, "read by another too: once") check(Alike(a, b), "alike")
    -- Bought in front of us, with the log slow or silent about it.
    a.env.BuyGuildBankTab() bank.tabs = 4 a:Fire("GUILDBANK_UPDATE_TABS") net:Advance(20)
    check(Titles(b, "t"):find("Orsten Vahlamed bought guild bank tab 4", 1, true), "by its buyer at once")
    -- Bought unseen, and gone from the log.
    b:CloseBank() bank.tabs = 5 net:Advance(5) b:OpenBank() net:Advance(5)
    check(Titles(b, "t"):find("Guild bank tab 5 was bought", 1, true), "noticed")
    table.insert(bank.log, { "buyTab", "Lil Glen", 100, a.clock - 10 }) a:Fire("GUILDBANK_UPDATE_MONEY") net:Advance(20)
    check(Titles(b, "t"):find("Lil Glen bought guild bank tab 5", 1, true) and not Titles(b, "t"):find("was bought", 1, true), "the log knows better")
    check(a.ns.Timeline:Delete("tab5"), "an officer removes one") b:Fire("GUILDBANK_UPDATE_MONEY") net:Advance(20)
    check(not Titles(a, "t"):find("tab 5", 1, true), "and it stays removed")
    a:Slash("status") check(a:Said("5 tabs, tab lines: buyTab 0; withdrawForTab 2500000"), "status")
    a.ns.UI:ShowTimeline()
end)

test("the tabard's designs and changes are in the Timeline", function()
    local function Design(style, shade)
        return { emblemStyle = style, emblemFileID = 5, backgroundColor = { r = 0, g = 0.08, b = shade or 0.35 },
            borderColor = { r = 0.75, g = 0.75, b = 0.75 }, emblemColor = { r = 0.85, g = 0.65, b = 0.1 } }
    end
    local net = H.Network()
    local a, b = Player(net, 1, { officer = true }), Player(net, 2)
    a:Login() b:Login() net:Advance(400, 0.5)
    local function New(d, by)
        if by then by:Fire("TABARD_SAVE_PENDING") net:Advance(1) end
        net.tabard = d
        a:Fire("GUILDTABARD_UPDATE") b:Fire("GUILDTABARD_UPDATE") net:Advance(100, 0.5)
    end
    same(Titles(a, "c"), "", "none yet")
    New(Design(12), a)
    same(Titles(b, "c"), "Orsten Vahlamed designed the guild tabard", "made")
    for _, e in ipairs(b.ns.Timeline:Events()) do
        if e.kind == "c" then same(e.desc, "Emblem 12 in gold on dark blue, with a silver border", "in words") end
    end
    New(Design(13)) New(Design(13))
    same(Titles(b, "c"), "The guild tabard was changed; Orsten Vahlamed designed the guild tabard", "changed, by nobody we saw")
    New(Design(12), a) New(Design(13), a)
    local _, n = Titles(b, "c"):gsub("Orsten Vahlamed changed", "") same(n, 2, "back and forth: both") check(Alike(a, b), "alike")
    local top = a.ns.Timeline:Events()[1]
    check(a.ns.Timeline:Delete(top.key), "removed") New(Design(13))
    _, n = Titles(b, "c"):gsub("changed", "") same(n, 2, "and stays removed")
    net.tabard = nil a:Fire("GUILDTABARD_UPDATE") net:Advance(100, 0.5)
    _, n = Titles(a, "c"):gsub("changed", "") same(n, 2, "no answer isn't a change")
    a:Slash("status") check(a:Said("no design told"), "status")

    -- A design from before the addon isn't an event; the change after it is, even seen by two apart.
    net = H.Network() net.tabard = Design(20)
    a, b = Player(net, 1), Player(net, 2)
    a:Login() b:Login() net:Advance(200, 0.5)
    same(Titles(a, "c"), "", "its day isn't known")
    b:Logout() New(Design(21)) a:Logout()
    b.clock = a.clock b.ns = nil b = Back(b) net:Advance(200, 0.5)
    a = Back(a) net:Advance(200, 0.5)
    same(Titles(a, "c"), "The guild tabard was changed", "one") same(Titles(b, "c"), "The guild tabard was changed", "for both")
end)

test("a member's page: bio, journal entries and storied items", function()
    local net = H.Network()
    local a, b, w = Player(net, 1, { officer = true }), Player(net, 2), Player(net, 3)
    a:Login() b:Login() w:Login()
    b:Loot(10) net:Advance(10)
    b.ns.Items:Save(nil, "Widow's Kiss", "", b.bags[1].guid, 10, "Worn Cutlass")
    b.ns.Journal:Save(nil, "Low tide", "words") a.ns.Journal:Save(nil, "Mine alone", "other")
    net:Advance(60)
    local function Press(c, label) for _, f in ipairs(c.frames) do
        if f.label and f.label.text == label and f:IsVisible() then f:Click() return true end end return false end
    local function Row(c, name) for _, f in ipairs(c.frames) do
        if f.item and f.cells and f.item.name == name and f:IsVisible() then f:Click() return end end error("no row " .. name) end
    local function Texts(c) local out = {} local function Walk(f) if f.shown then out[#out + 1] = type(f.text) == "string" and f.text or ""
        for _, k in ipairs(f.children) do Walk(k) end if f.child then Walk(f.child) end end end
        Walk(c.env.SilvermystSmugglersWindow) return table.concat(out, "\n") end
    local function Open(c, title) for _, f in ipairs(c.frames) do local r = f.item and f.item.rec
        if r and (r.title == title or r.name == title) and f:IsVisible() then f:Click() return end end error("no " .. title) end
    -- Your own page, and writing on it.
    b:Slash("roster") Row(b, "Brother Bonky")
    check(Press(b, "Write"), "write") check(not Press(b, "All members"), "no way off while writing")
    for _, f in ipairs(b.frames) do if f.kind == "EditBox" and f.multi and f:IsVisible() then f:SetText("Born at sea.\nDied twice.") end end
    b.ns:Tell("roster", {}) check(Texts(b):find("Died twice", 1, true), "an update leaves your words alone")
    check(Press(b, "Save"), "save") net:Advance(10)
    same(a.ns.MemberInfo:Bio("Brother Bonky"), "Born at sea.\nDied twice.", "shared")
    -- Somebody else's.
    a:Slash("roster") Row(a, "Brother Bonky")
    local text = Texts(a)
    for _, want in ipairs({ "About Brother Bonky", "Born at sea", "Low tide", "Widow's Kiss", "Level 30" }) do
        check(text:find(want, 1, true), want)
    end
    check(not text:find("Mine alone", 1, true), "only their entries")
    check(not Press(a, "Write") and not Press(a, "Change"), "only they write it")
    Open(a, "Low tide") check(Texts(a):find("words", 1, true), "the entry opens")
    a:Slash("roster") Open(a, "Widow's Kiss") check(Texts(a):find("Worn Cutlass", 1, true), "the item opens")
    -- An officer may remove a bio, others may not.
    check(not w.ns.MemberInfo:ClearBio("Brother Bonky"), "not by others")
    a:Slash("roster") check(Press(a, "Remove") and Press(a, "Sure?"), "removed")
    net:Advance(5) same(b.ns.MemberInfo:Bio("Brother Bonky"), "", "gone for all")
    check(Press(a, "All members"), "back") Row(a, "Sharon Matitz") check(Texts(a):find("haven't written", 1, true), "an empty page")
end)

test("a 2.7 copy doesn't chatter over bios", function()
    local net = H.Network()
    local a, b = Player(net, 1), Player(net, 2)
    a:Login() b:Login()
    local S = b.ns.Store
    for i = #S.ORDER, 1, -1 do if S.ORDER[i] == "bio" then table.remove(S.ORDER, i) end end
    net:Advance(15) a.ns.MemberInfo:SaveBio("Me.") b.ns.Journal:Save(nil, "Old", "words") net:Advance(90)
    same(Count(a.ns.Store:All("journal")), 1, "the entry came")
    local before = net.sent
    a.ns.Sync:Hello(true) b.ns.Sync:Hello(true) net:Advance(60)
    check(net.sent - before <= 4, "quiet: " .. (net.sent - before))
end)

test("a story is written in the window and shows in the tooltip", function()
    local net = H.Network()
    local a, b = Player(net, 1), Player(net, 2)
    a:Login() b:Login()
    local slot, cloth = a:Loot(10), a:Loot(20)
    net:Advance(15)
    a.ns.UI:EditItem(nil)
    local function Press(label)
        for _, f in ipairs(a.frames) do if f.label and f.label.text == label then f:Click() return end end
    end
    local place
    for _, f in ipairs(a.frames) do if not place and f.scripts.OnReceiveDrag then place = f end end
    Press("Save story") same(#a.ns.Items:List(), 0, "nothing yet")
    a.heldItem = { bag = 0, slot = cloth } place:Run("OnReceiveDrag")
    check(not a.ns.Items:Look({ bag = 0, slot = cloth }), "stacks are refused")
    a.heldItem = { bag = 0, slot = slot } place:Run("OnReceiveDrag")
    same(a.heldItem, nil, "the cursor is let go")
    for _, f in ipairs(a.frames) do
        if f.kind == "EditBox" and f.parent == place.parent then f:SetText("Widow's Kiss") end
    end
    Press("Save story")
    same(#a.ns.Items:List(), 1, "written")
    check(Shows(a, slot), "in the tooltip") same(a:Tip("Item-other", 10), "", "not on another")
    check(not a.ns.Items:Save(nil, "Again", "", a.bags[slot].guid, 10, ""), "one story an item")
    net:Advance(25)
    same(#b.ns.Items:List(), 1, "the other has it too")
    b.target = a
    check(b:Tip(nil, 10, "GetInventoryItem", "target", 16):find("Matched by who has it", 1, true), "seen on its keeper, and says how")
    same(b:Tip(nil, 10, "GetInventoryItem", "player", 16), "", "not on their own")
    a:Slash("status") check(a:Said("1 stories, 1 with you, 1 of them"), "status")
end)

for _, keep in ipairs({ false, true }) do
    local ids = keep and " (ids kept)" or " (new ids)"
    test("a trade passes the story on, and back" .. ids, function()
        local net, a, b, key = Storied(keep)
        b:Loot(10) net:Advance(2) -- (they own a plain one already)
        H.Trade(a, b) a:Offer(1) net:Advance(3)
        check(b:Tip(nil, 10, "GetTradeTargetItem", 1):find("Widow's Kiss", 1, true), "in the trade window")
        H.EndTrade(a, b, true) net:Advance(30)
        check(Shows(b, 2), "came with it") check(not Shows(b, 1), "not on their own")
        local hold = a.ns.Store:Get("hold", key)
        same(hold.owner, "Brother Bonky", "keeper") same(hold.open, 0, "settled") same(hold.past, "Orsten Vahlamed", "past")
        check(b:Tip(b.bags[2].guid, 10):find("Once carried by Orsten Vahlamed", 1, true), "past in the tooltip")
        check(Alike(a, b), "alike")
        H.Trade(b, a) b:Offer(2) net:Advance(3) H.EndTrade(b, a, true) net:Advance(30)
        check(Shows(a, 1), "back again") same(a.ns.Store:Get("hold", key).past, "Orsten Vahlamed,Brother Bonky", "both")
    end)
    test("a mail passes the story on" .. ids, function()
        local net, a, b, key = Storied(keep)
        a:Attach(1) a.env.SendMail("brother bonky", "", "") net:Advance(30)
        local hold = b.ns.Store:Get("hold", key)
        same(hold.owner, "Brother Bonky", "on its way, name as the roster has it") same(hold.open, 1, "not there yet")
        check(b:Tip(nil, 10, "GetInboxItem", 1, 1):find("Widow's Kiss", 1, true), "seen in the mailbox")
        net:Advance(7200, 1)
        b.env.TakeInboxItem(1, 1) net:Advance(30)
        check(Shows(b, 1), "arrived") same(a.ns.Store:Get("hold", key).open, 0, "settled")
    end)
    test("a mail that comes back brings its story" .. ids, function()
        local net, a, b, key = Storied(keep)
        a:Attach(1) a.env.SendMail("Brother Bonky", "", "") net:Advance(30)
        local mail = table.remove(b.inbox)
        mail.from, mail.back = "Brother Bonky", true
        a.inbox[1] = mail
        a.env.AutoLootMailItem(1) net:Advance(30)
        check(Shows(a, 1), "ours again")
        local hold = b.ns.Store:Get("hold", key)
        same(hold.owner, "Orsten Vahlamed", "keeper") same(hold.past, "", "never left")
    end)
end

test("a trade or mail that fails changes nothing", function()
    local net, a, b, key = Storied()
    H.Trade(a, b) a:Offer(1) net:Advance(3) H.EndTrade(a, b, false) net:Advance(20)
    same(b.ns.Store:Get("hold", key).owner, "Orsten Vahlamed", "still theirs")
    a:Attach(1) a.env.SendMail("Nobody Here", "", "") net:Advance(20)
    same(a.ns.Store:Get("hold", key).owner, "Orsten Vahlamed", "still theirs") check(Shows(a, 1), "still shows")
    a:Loot(10) net:Advance(1)
    H.Trade(a, b) a:Offer(2) net:Advance(3) H.EndTrade(a, b, true) net:Advance(20)
    check(Shows(a, 1), "a plain one leaves the story behind") check(not Shows(b, 1), "and brings none")
end)

test("two alike at once are asked about, never guessed", function()
    local net, a, b, key = Storied()
    a:Loot(10) net:Advance(1)
    H.Trade(a, b) a:Offer(1) a:Offer(2) net:Advance(3) H.EndTrade(a, b, true) net:Advance(20)
    check(b:Said("isn't clear which"), "asked") check(not Shows(b, 1) and not Shows(b, 2), "no guess")
    b.ns.UI:ShowItem(key)
    check(not b.ns.Items:Pick(key, { bag = 0, slot = b:Loot(11) }), "another kind is refused")
    check(b.ns.Items:Pick(key, { bag = 0, slot = 2 }), "chosen") check(Shows(b, 2), "shows")
    check(not a.ns.Items:Pick(key, { bag = 0, slot = a:Loot(10) }), "only its keeper chooses")

    net, a, b, key = Storied()
    a:Loot(10) net:Advance(1)
    a:Attach(2) a.env.SendMail("Brother Bonky") net:Advance(5) a:Attach(1) a.env.SendMail("Brother Bonky") net:Advance(20)
    b.env.TakeInboxItem(1, 1) net:Advance(5)
    check(b:Said("isn't clear which") and not Shows(b, 1), "the plain one, taken first, isn't mistaken for it")
    b.env.TakeInboxItem(2, 1) net:Advance(5)
    check(not Shows(b, 2), "still open") check(b.ns.Items:Pick(key, { bag = 0, slot = 2 }), "chosen")
end)

test("the item is there before the giver's word, and across a login", function()
    local net, a, b, key = Storied()
    H.Trade(a, b) a:Offer(1) net:Advance(3)
    a.bossFight = true
    H.EndTrade(a, b, true) net:Advance(10)
    check(not Shows(b, 1), "not known yet")
    b:Logout()
    local bags = b.bags
    b = Player(net, 2, { db = b.env.SilvermystSmugglersDB })
    table.remove(net.clients, 2)
    b.bags = bags
    b:Login() a.bossFight = false net:Advance(60)
    check(Shows(b, 1), "found at the next login") same(a.ns.Store:Get("hold", key).open, 0, "settled")
end)

test("a relog with new ids finds the item again when there is only one", function()
    for _, two in ipairs({ false, true }) do
        local net, a, _, key = Storied()
        if two then a:Loot(10) end
        net:Advance(2) a:Logout()
        local bags = a.bags
        for i, item in pairs(bags) do item.guid = "Item-new-" .. i end
        a = Player(net, 1, { db = a.env.SilvermystSmugglersDB })
        a.bags = bags
        a:Login() net:Advance(20)
        same(Shows(a, 1), not two, two and "two: not guessed" or "one: found")
        if two then check(a.ns.Items:Pick(key, { bag = 0, slot = 1 }), "by hand") check(Shows(a, 1), "shows") end
    end
end)

test("an item that leaves the guild keeps its story, and can be given back", function()
    local net, a, b, key = Storied(false)
    local x = H.Client(net, { first = "Far", surname = "Stranger", guild = false, roster = {}, bank = { money = 0, log = {} } }):Login()
    x.clock = a.clock
    H.Trade(a, x) a:Offer(1) net:Advance(3) H.EndTrade(a, x, true) net:Advance(20)
    check(a:Said("isn't in the guild, so its story stays"), "told") same(x:Tip(x.bags[1].guid, 10), "", "nothing for a stranger")
    same(#x.ns.Items:List(), 0, "nor a record")
    b:Loot(nil, x:Drop(1)) net:Advance(2)
    check(not b.ns.Items:Give(key, "Brother Bonky"), "not by just anybody")
    check(not a.ns.Items:Give(key, "Nobody"), "a guildmate only")
    check(a.ns.Items:Give(key, "brother bonky"), "its writer can") net:Advance(20)
    check(b:Said("isn't clear which"), "asked") check(b.ns.Items:Pick(key, { bag = 0, slot = 1 }), "chosen") check(Shows(b, 1), "shows")
    same(b.ns.Store:Get("hold", key).past, "Orsten Vahlamed,Far Stranger", "the stranger is in its past")
end)

test("who may change and remove a story", function()
    local net, a, b, key = Storied()
    check(not b.ns.Items:Save(key, "Mine", ""), "not anybody") check(not b.ns.Items:Delete(key), "nor remove")
    b.opts.officer = true
    check(b.ns.Items:Save(key, "Widow's Kiss II", "x"), "an officer") net:Advance(20)
    local rec = a.ns.Store:Get("item", key)
    same(rec.name, "Widow's Kiss II", "synced") same(rec.author, "Orsten Vahlamed", "its writer stays") same(rec.base, "Worn Cutlass", "and its item")
    check(a.ns.Items:Delete(key), "its writer") net:Advance(20)
    same(#b.ns.Items:List(), 0, "gone everywhere") same(a:Tip(a.bags[1].guid, 10), "", "and from the tooltip")
    check(a.ns.Items:Save(nil, "New", "", a.bags[1].guid, 10, ""), "free for another")
end)

test("a 2.4 copy doesn't chatter over items", function()
    local net = H.Network()
    local a, b = Player(net, 1), Player(net, 2)
    a:Login() b:Login()
    local S = b.ns.Store
    for i = #S.ORDER, 1, -1 do if S.ORDER[i] == "item" or S.ORDER[i] == "hold" or S.ORDER[i] == "bio" then table.remove(S.ORDER, i) end end
    net:Advance(15)
    a.ns.Items:Save(nil, "Kept", "", a.bags[a:Loot(10)].guid, 10, "") b.ns.Journal:Save(nil, "Old", "words")
    net:Advance(60)
    same(Count(a.ns.Store:All("journal")), 1, "the entry came")
    local before = net.sent
    a.ns.Sync:Hello(true) b.ns.Sync:Hello(true) net:Advance(60)
    check(net.sent - before <= 4, "quiet: " .. (net.sent - before))
end)

test("copies from before the Timeline still sync, and don't chatter over it", function()
    local net = H.Network()
    local a, b = Player(net, 1), Player(net, 2)
    a:Login() b:Login()
    -- b as version 2.1: no version, no event store, reads only three fields.
    b.ns.VERSION = nil
    b.ns.Store.ORDER, b.ns.Store.SCHEMA.event = { "locale", "log", "journal", "tx", "bal" }, nil
    local real = b.ns.Sync.OnText
    b.ns.Sync.OnText = function(self, text, ...)
        if text:sub(1, 1) == "U" then return end
        if text:sub(1, 1) == "H" then text = table.concat(b.ns.Util.Split(text, "\1"), "\1", 1, 4) end
        return real(self, text, ...)
    end
    b.ns.Sync.Hello = function() local h = {} for i, s in ipairs(b.ns.Store.ORDER) do h[i] = b.ns.Util.Hex(b.ns.Store:Digest(s)) end
        b.ns.Comm:Send(table.concat({ "H", "1", table.concat(h, "\2"), "" }, "\1"), "GUILD") end
    a.ns.Timeline:Save(nil, "Founded", "", "") b.ns.Journal:Save(nil, "Old", "words")
    net:Advance(60)
    same(Count(a.ns.Store:All("journal")), 1, "the entry came")
    local before = net.sent
    a.ns.Sync:Hello(true) b.ns.Sync:Hello(true) net:Advance(60)
    check(net.sent - before <= 4, "quiet: " .. (net.sent - before))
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
