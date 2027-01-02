-- Draws the window's tabs and the Locale card as web pages, with made-up
-- records, to look at the layout without the game. Fonts and icons are
-- stand-ins. lua5.1 tests/render.lua <folder>

package.path = "tests/?.lua;" .. package.path
local H = require("harness")
local out = assert(arg[1], "a folder to write to")
local DAY, HOUR = 86400, 3600

local function Css(c, a) return ("rgba(%d,%d,%d,%.2f)"):format(c[1] * 255, c[2] * 255, c[3] * 255, a or c[4] or 1) end
local function Html(s)
    s = s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub("\n", "<br>")
    return (s:gsub("|c%x%x(%x%x%x%x%x%x)", '<span style="color:#%1">'):gsub("|r", "</span>"))
end

local function Draw(root, height)
    local html = {}
    local function Box(r, style, inner)
        local l, b, rr, t = r:Rect()
        if not l then return end
        html[#html + 1] = ('<div style="left:%.1fpx;top:%.1fpx;width:%.1fpx;height:%.1fpx;%s">%s</div>')
            :format(l, height - t, math.max(0, rr - l), math.max(0, t - b), style, inner or "")
    end
    local function Paint(r)
        if not r.shown then return end
        local alpha = r.alpha and (";opacity:" .. r.alpha) or ""
        if r.kind == "Texture" then
            if r.gradient then
                Box(r, ("background:linear-gradient(90deg,%s,%s)"):format(Css(r.gradient[1]), Css(r.gradient[2])))
            elseif r.texture and r.texture:find("UI-CheckBox-Check", 1, true) then
                Box(r, "color:#ffd100;font-size:18px;line-height:22px;text-align:center", "&#10004;")
            elseif r.texture then
                local h = 0
                for i = 1, #r.texture do h = (h * 31 + r.texture:byte(i)) % 360 end
                Box(r, ("background:hsl(%d,35%%,42%%)"):format(h))
            elseif r.fill then
                Box(r, "background:" .. Css(r.fill))
            end
        elseif r.kind == "Line" then
            local l, b = r.from[1]:Rect()
            html[#html + 1] = ('<svg style="left:0;top:0;width:100%%;height:100%%"><line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke="%s" stroke-width="2"/></svg>')
                :format(l + r.from[2], height - b - r.from[3], l + r.to[2], height - b - r.to[3], Css(r.fill))
        elseif r.kind == "FontString" or r.kind == "EditBox" then
            local just = (r.justify or "LEFT"):lower()
            if r.kind == "EditBox" and r.fill then Box(r, ("background:%s;border:1px solid %s;box-sizing:border-box"):format(Css(r.fill), Css(r.border))) end
            Box(r, ("color:%s;font-size:%dpx;line-height:1.3;text-align:%s;white-space:%s;overflow:%s;%s"):format(
                Css(r.color or { 1, 1, 1 }), r.fontSize or 12, just, (r.wrap or r.multi) and "normal" or "nowrap",
                r.w and not r.wrap and not r.multi and "hidden" or "visible", r.kind == "EditBox" and not r.multi and "padding:4px 8px" or ""), Html(r:GetText()))
        elseif r.window then -- (stand-ins for the client's own art)
            Box(r, "background:linear-gradient(#2a221b,#1d1712);border:3px solid #8d7a5c;border-radius:5px;box-sizing:border-box")
            Box(r, "height:24px;background:linear-gradient(#4a3a2a,#2c2219);color:#ffd100;font-size:13px;line-height:24px;text-align:center", Html(r.title))
            r.CloseButton:SetSize(22, 22) r.CloseButton:SetPoint("TOPRIGHT", -2, -1)
            Box(r.CloseButton, "background:#7a1712;border:1px solid #c9a35a;color:#ffd100;text-align:center;line-height:18px;box-sizing:border-box", "x")
            Box(r.Inset, "background:rgba(0,0,0,.35);border:1px solid #6b5c46;box-sizing:border-box")
        elseif r.panelButton and r.Left.alpha == 1 then
            Box(r, "background:linear-gradient(" .. (r.picked and "#b3261b,#7a1510" or "#7d1a13,#4a0d09")
                .. ");border:1px solid #a98b52;border-radius:4px;box-sizing:border-box")
        elseif r.fill then
            Box(r, ("background:%s;%s;box-sizing:border-box%s"):format(Css(r.fill), r.border and ("border:1px solid " .. Css(r.border)) or "", alpha))
        end
        local order = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4 }
        local kids = {}
        for i, c in ipairs(r.children) do kids[i] = { c, c.window and 0 or order[c.layer] or (c.kind:find("^[FEBS]") and c.kind ~= "FontString" and 5 or 3), i } end
        table.sort(kids, function(a, b) if a[2] ~= b[2] then return a[2] < b[2] end return a[3] < b[3] end)
        for _, k in ipairs(kids) do Paint(k[1]) end
        if r.child then Paint(r.child) end
    end
    Paint(root)
    return table.concat(html, "\n")
end

local ROSTER = { "Orsten Vahlamed", "Brother Bonky", "Sharon Matitz", "Lil Glen", "Rex Ironsight" }
local now = H.START
local function One(level, class, rank, rankIndex, online) return { level = level, class = class, rank = rank, rankIndex = rankIndex, online = online } end
local INFO = { ["Orsten Vahlamed"] = One(60, "Warrior", "Commodore", 0, true), ["Brother Bonky"] = One(41, "Priest", "Quartermaster", 1, true),
    ["Sharon Matitz"] = One(33, "Mage", "Deckhand", 5), ["Lil Glen"] = One(60, "Rogue", "Quartermaster", 1, true), ["Rex Ironsight"] = One(52, "Hunter", "Corsair", 3) }
local CLUB = { { name = "Sharon Matitz", profession1Name = "Tailoring", profession1Rank = 180, profession2Name = "Enchanting", profession2Rank = 155 },
    { name = "Rex Ironsight", profession1Name = "Skinning", profession1Rank = 240 } }
local log, net = {}, H.Network()
math.randomseed(11)
local balance, series = 1800000, {}
for d = 400, 1, -1 do
    if math.random() < 0.45 then
        local out_ = math.random() < 0.3
        local amount = math.random(20, 180) * (out_ and 1800 or 1500)
        if out_ and amount > balance then amount, out_ = 5000, false end
        local at = now - d * DAY + math.random(0, 20) * HOUR
        log[#log + 1] = { out_ and "withdraw" or "deposit", ROSTER[math.random(5)], amount, at }
        balance = balance + (out_ and -amount or amount)
        series[#series + 1] = { at, balance }
    end
end
local c = H.Client(net, { first = "Orsten", surname = "Vahlamed", roster = ROSTER, bank = { money = balance, log = log }, info = INFO, club = CLUB, profs = { { "Mining", 288, 300 }, { "Blacksmithing", 300, 300 },
    [5] = { "Cooking", 210, 225 } }, talents = { { { "Arms", 31 }, { "Fury", 20 }, { "Protection", 0 } } }, events = {
    { "join", "Rex Ironsight", nil, nil, now - 40 * DAY }, { "invite", "Orsten Vahlamed", "Sharon Matitz", nil, now - 2 * DAY - 7200 },
    { "join", "Sharon Matitz", nil, nil, now - 2 * DAY - 3600 }, { "promote", "Orsten Vahlamed", "Lil Glen", "Quartermaster", now - 20 * HOUR },
    { "quit", "Tam Reed", nil, nil, now - 5 * HOUR }, { "remove", "Orsten Vahlamed", "Old Salt", nil, now - 4 * DAY } } }):Login()
net:Advance(5)
for i, s in ipairs(series) do
    c.ns.Store:Receive("bal", "h" .. math.floor(s[1] / HOUR) .. "x" .. i, s[1], s[2] .. "\3" .. ROSTER[i % 5 + 1])
end
c:OpenBank() net:Advance(4)
local function Mark(name, desc, icon, x)
    return c.ns.Locales:Save(nil, { map = 1, x = x, y = 0.4, name = name, desc = desc, icon = icon })
end
local hold = Mark("The Salty Hold", "Our back room at the inn. Knock twice, and mind the loose step on the way down.", "INV_Drink_04", 0.42)
Mark("Moonrise Landing", "Where the boats come in.", "INV_Misc_Spyglass_03", 0.1)
Mark("The Counting House", "", "INV_Misc_Coin_02", 0.7)
local function Did(kind, title, members, detail, ago, done)
    c.ns.Store:Put("log", c.ns.Store:NewKey(), { author = members:match("^[^,]+"), kind = kind, ref = #title, title = title, zone = "Westfall",
        time = now - ago, members = members, detail = detail or "", done = done and 1 or 0 })
end
Did("q", "Red Silk Bandanas", "Brother Bonky,Lil Glen", nil, 3 * HOUR)
Did("d", "Deadmines", "Brother Bonky,Lil Glen,Orsten Vahlamed,Sharon Matitz", "Rhahk'Zor, Sneed, Gilnid, Mr. Smite, Edwin VanCleef", DAY, true)
Did("r", "Hyjal Summit", "Brother Bonky,Lil Glen,Orsten Vahlamed,Rex Ironsight,Sharon Matitz", "Bandalar, Old Gloomlurker", 3 * DAY)
c.ns.Journal:Save(nil, "Low tide", "The tide was out and the lamps were lit when we reached the landing.\n\nBonky swore he had counted eleven crates. I counted twelve. "
    .. "Neither of us said a word about it until the rowers were gone, and then we both reached for the same lid.")
c.ns.Journal:Save(nil, "A letter I did not send", "You asked where the money comes from.")

c.ns.Timeline:Save(nil, "The guild charter was signed", "2026-11-04", "Eleven signatures, one of them legible.")
c.ns.Store:Put("event", "l1", { author = "Lil Glen", kind = "l", title = "Lil Glen reached level 60", desc = "", icon = "", time = now - 9 * DAY })
c.ns.Store:Put("event", "tab1", { author = c.ns.GUILD, kind = "t", title = "Orsten Vahlamed bought guild bank tab 1", desc = "For 100g", icon = "INV_Misc_Bag_10", time = now - 2 * HOUR })
for i, d in ipairs({ "none", "12.001459.bfbfbf.d9a61a" }) do
    c.ns.Store:Put("event", "c" .. i, { author = c.ns.GUILD, kind = "c", title = i == 2 and "Orsten Vahlamed" or "", desc = "", icon = d, time = now - (3 - i) * HOUR })
end
c.ns.GameLog:Ask()
net:Advance(3)
c.ns.Store:Put("event", "j1", { author = "Rex Ironsight", kind = "j", title = "Rex Ironsight joined the guild", desc = "", icon = "", time = now - 40 * DAY })

local function Char(name, talents, profs)
    c.ns.Store:Put("char", "c" .. c.ns.Util.Hex(c.ns.Util.Hash(name)), { author = name, talents = talents, other = "", profs = profs })
end
Char("Brother Bonky", "Discipline=5/Holy=27/Shadow=0", "Herbalism=190=225/Alchemy=205=225/First Aid=150=225")
Char("Lil Glen", "Assassination=8/Combat=43/Subtlety=0", "Skinning=300=300/Leatherworking=300=300")
net:Advance(30)
local function Page(name, root, note)
    for _, f in ipairs(c.frames) do if f.scripts.OnSizeChanged and f:Rect() and f.shown then f:Run("OnSizeChanged", f:GetWidth(), f:GetHeight()) end end
    local f = assert(io.open(out .. "/" .. name .. ".html", "w"))
    f:write('<!doctype html><meta charset="utf-8"><style>body{margin:0;width:1280px;height:760px;position:relative;overflow:hidden;'
        .. 'background:linear-gradient(#38566a,#4d6b52);font-family:"Liberation Sans Narrow",Arial,sans-serif}div,svg{position:absolute}</style>' .. Draw(root, 760))
    f:close()
end
local blade
for i, t in ipairs({ { "Widow's Kiss", "Taken off a customs man at Moonrise Landing, who had it off a widow, who would not say.\n\nIt has never once been sold. It is only ever handed over, and always at night.", "Worn Cutlass", 10 },
    { "The Quiet Pipe", "Never light it indoors.", "Oak Pipe", 11 }, { "Old Salt's Compass", "It points at whatever you owe.", "Brass Compass", 11 } }) do
    local key = c.ns.Items:Save(nil, t[1], t[2], c.bags[c:Loot(t[4])].guid, t[4], t[3])
    if i == 1 then blade = key c.ns.Store:Put("hold", key, { owner = "Orsten Vahlamed", guid = c.bags[1].guid, open = 0, how = "t", giver = "Lil Glen", sent = now, past = "Brother Bonky,Lil Glen" }) end
    if i == 3 then c.ns.Items:Give(key, "Rex Ironsight") end
end
c.ns.MemberInfo:SaveBio("Three winters on the Commodore's ship before it was mine.\n\nI keep the ledger, the keys and my word, in that order. Ask me about anything but the scar.")
local UI = c.ns.UI
local Seen
function Seen(f) return not f or f.shown and Seen(f.parent) end
local function Click(label)
    for _, f in ipairs(c.frames) do if f.scripts.OnClick and f.label and f.label.text == label and Seen(f) then f:Click() return end end
end
for _, style in ipairs(c.ns.Widgets.STYLES) do
    c.ns.db.settings.style = style.id
    c.ns.Widgets.SetStyle(style.id)
    for i, name in ipairs({ "bank", "locales", "log", "journal", "items", "roster", "options" }) do
        UI:Open(i)
        if i == 2 then UI:ShowLocale(hold) end
        if i == 5 then UI:ShowItem(blade) end
        if i == 3 then Click("All entries") end
        net:Advance(1)
        UI:Open(i)
        Page(style.id .. "-" .. name, c.env.SilvermystSmugglersWindow)
    end
    UI:Open(6)
    for _, f in ipairs(c.frames) do if f.item and f.cells and f.item.name == "Orsten Vahlamed" then f:Click() break end end
    net:Advance(1)
    Page(style.id .. "-member", c.env.SilvermystSmugglersWindow)
    Click("All members")
    UI:ShowTimeline()
    net:Advance(1)
    Page(style.id .. "-timeline", c.env.SilvermystSmugglersWindow)
    Click("Add an event")
    Page(style.id .. "-event-form", c.env.SilvermystSmugglersWindow)
    Click("Cancel")
    UI:EditLocale(hold)
    Page(style.id .. "-locale-form", c.env.SilvermystSmugglersWindow)
    Click("Cancel")
    UI:EditItem(blade)
    Page(style.id .. "-item-form", c.env.SilvermystSmugglersWindow)
    Click("Cancel")
    c.env.SilvermystSmugglersWindow:Hide()
    c.ns.Card:ShowOwn(c.ns.Store:Get("locale", hold))
    c.env.SilvermystLocaleCard.alpha = 1
    Page(style.id .. "-card", c.env.SilvermystLocaleCard)
end
c.ns.db.newest = "2.6.0" -- (last: the title with a newer version about)
for _, style in ipairs(c.ns.Widgets.STYLES) do
    c.ns.Widgets.SetStyle(style.id)
    UI:Open(1)
    Page(style.id .. "-update", c.env.SilvermystSmugglersWindow)
end
