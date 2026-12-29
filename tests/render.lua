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
        elseif r.fill then
            Box(r, ("background:%s;%s;box-sizing:border-box%s"):format(Css(r.fill), r.border and ("border:1px solid " .. Css(r.border)) or "", alpha))
        end
        local order = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4 }
        local kids = {}
        for i, c in ipairs(r.children) do kids[i] = { c, order[c.layer] or (c.kind:find("^[FEBS]") and c.kind ~= "FontString" and 5 or 3), i } end
        table.sort(kids, function(a, b) if a[2] ~= b[2] then return a[2] < b[2] end return a[3] < b[3] end)
        for _, k in ipairs(kids) do Paint(k[1]) end
        if r.child then Paint(r.child) end
    end
    Paint(root)
    return table.concat(html, "\n")
end

local ROSTER = { "Orsten Vahlamed", "Brother Bonky", "Sharon Matitz", "Lil Glen", "Rex Ironsight" }
local now = H.START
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
local c = H.Client(net, { first = "Orsten", surname = "Vahlamed", roster = ROSTER, bank = { money = balance, log = log } }):Login()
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

local function Page(name, root, note)
    for _, f in ipairs(c.frames) do if f.scripts.OnSizeChanged and f:Rect() and f.shown then f:Run("OnSizeChanged", f:GetWidth(), f:GetHeight()) end end
    local f = assert(io.open(out .. "/" .. name .. ".html", "w"))
    f:write('<!doctype html><meta charset="utf-8"><style>body{margin:0;width:1280px;height:760px;position:relative;overflow:hidden;'
        .. 'background:linear-gradient(#38566a,#4d6b52);font-family:"Liberation Sans Narrow",Arial,sans-serif}div,svg{position:absolute}</style>' .. Draw(root, 760))
    f:close()
end
local UI = c.ns.UI
c.ns.UI:Open(1)
for i, name in ipairs({ "bank", "locales", "log", "journal" }) do
    UI:Open(i)
    if i == 2 then UI:ShowLocale(hold) end
    net:Advance(1)
    UI:Open(i)
    Page(name, c.env.SilvermystSmugglersWindow)
end
UI:Open(1)
for _, f in ipairs(c.frames) do if f.scripts.OnClick and f.children[1] and f.children[1].text == "By member" then f:Click() end end
Page("members", c.env.SilvermystSmugglersWindow)
UI:EditLocale(hold)
Page("locale-form", c.env.SilvermystSmugglersWindow)
c.env.SilvermystSmugglersWindow:Hide()
c.ns.Card:ShowOwn(c.ns.Store:Get("locale", hold))
c.env.SilvermystLocaleCard.alpha = 1
Page("card", c.env.SilvermystLocaleCard)
