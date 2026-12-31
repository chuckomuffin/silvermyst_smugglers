-- Silvermyst Smugglers: the Guild Log tab: every entry with filters, and the
-- Timeline of major events.

local _, ns = ...
local W, Util, Log, Timeline = ns.Widgets, ns.Util, ns.Log, ns.Timeline
local UI = ns.UI

local DAY = 86400
local KINDS = { { "Everything" }, { "Quests", "q" }, { "Dungeons", "d" }, { "Raids", "r" }, { "Members", "g" } }
local ICONS = { q = "INV_Misc_Note_01", d = "INV_Misc_Key_03", r = "INV_Misc_Head_Dragon_01" }
local ROSTER = { i = "INV_Letter_15", j = "INV_Banner_02", p = "Spell_ChargePositive", d = "Spell_ChargeNegative",
    r = "Ability_Rogue_FeignDeath", x = "Ability_Rogue_Sprint" }
local TIMES = { { text = "Any time" }, { value = 1, text = "Last 24 hours" }, { value = 7, text = "Last 7 days" },
    { value = 30, text = "Last 30 days" }, { value = 90, text = "Last 90 days" }, { value = 365, text = "Last year" } }
local GROUPS = { { "Everything" }, { "Firsts", "first" }, { "Milestones", "mile" }, { "Members", "member" }, { "Written", "written" } }

local showing = "log" -- or "time"
local views, logPage, timePage = {}, nil, nil
local list, kinds, count, member, when, place, search, clear
local want = {} -- the filters picked: kind, member, days, zone, text
local line, groups, group, form, editing = nil, {}, nil, nil, nil
local Refresh

local function Row(row)
    W.Fill(row, "panel")
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.text = W.Text(row, 13, "text")
    row.sub = W.Text(row, 11, "soft")
    row.when = W.Text(row, 11, "soft", "RIGHT")
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function Tip(row, title, ...)
    GameTooltip:SetOwner(row, "ANCHOR_CURSOR")
    GameTooltip:SetText(title, 0.95, 0.85, 0.6, 1, true)
    for _, text in ipairs({ ... }) do
        if text ~= "" then GameTooltip:AddLine(text, 0.85, 0.87, 0.88, true) end
    end
    GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Entries
---------------------------------------------------------------------------

local function FromTop() list:SetItems({}, true) Refresh() end

local function Names(first, which)
    return function()
        local out = { { text = first } }
        for _, name in ipairs((select(which, Log:Names()))) do out[#out + 1] = { value = name, text = name } end
        return out
    end
end

local function BuildLog(page)
    kinds = {}
    for i, f in ipairs(KINDS) do
        local b = W.Button(page, f[1], 86, function() want.kind = f[2] FromTop() end)
        b:SetPoint("TOPLEFT", (i - 1) * 90, 0)
        kinds[i] = b
    end
    count = W.Text(page, 11, "soft", "RIGHT")
    count:SetPoint("TOPRIGHT", 0, -6)
    member = W.Dropdown(page, 170, Names("Any member", 1), function(v) want.member = v FromTop() end)
    member:SetPoint("TOPLEFT", 0, -30)
    when = W.Dropdown(page, 130, function() return TIMES end, function(v) want.days = v FromTop() end)
    when:SetPoint("LEFT", member, "RIGHT", 6, 0)
    place = W.Dropdown(page, 180, Names("Any place", 2), function(v) want.zone = v FromTop() end)
    place:SetPoint("LEFT", when, "RIGHT", 6, 0)
    local label = W.Text(page, 11, "soft")
    label:SetPoint("LEFT", place, "RIGHT", 12, 0)
    label:SetText("Search")
    search = W.Input(page, 170, 60)
    search:SetPoint("LEFT", label, "RIGHT", 6, 0)
    search:SetScript("OnTextChanged", function(self)
        local text = self:GetText():gsub("|", "")
        if text ~= (want.text or "") then want.text = text FromTop() end
    end)
    clear = W.Button(page, "Clear", 60, function()
        want = {}
        search:SetText("")
        search:ClearFocus()
        FromTop()
    end)
    clear:SetPoint("LEFT", search, "RIGHT", 6, 0)
    list = W.List(page, 44, function(row)
        Row(row)
        row.icon:SetSize(26, 26)
        row.icon:SetPoint("LEFT", 10, 0)
        row.text:SetPoint("TOPLEFT", 48, -7)
        row.text:SetPoint("RIGHT", -130, 0)
        row.sub:SetPoint("BOTTOMLEFT", 48, 7)
        row.sub:SetPoint("RIGHT", -130, 0)
        row.when:SetPoint("RIGHT", -10, 0)
        row:SetScript("OnEnter", function(self)
            local e = self.item
            local who = e.kind == "g" and "From the game's guild log." or Util.List(e.members)
            Tip(self, e.title, who, e.detail ~= "" and ("Defeated: " .. e.detail) or "")
        end)
    end, function(row, e)
        row.icon:SetTexture(Util.Icon(ICONS[e.kind] or ROSTER[e.what]))
        row.text:SetText(Log:Sentence(e))
        row.sub:SetText(e.kind == "g" and "Guild roster"
            or e.kind == "q" and e.zone or e.detail ~= "" and ("Defeated " .. e.detail) or e.zone)
        -- (The game's log is to the hour, and to the day or worse for old lines.)
        local how = e.rough and "%b %d, %Y" or e.kind == "g" and "%b %d, %Y  ~%H:00" or "%b %d, %Y  %H:%M"
        row.when:SetText(date(how, e.time))
    end)
    list:SetPoint("TOPLEFT", 0, -62)
    list:SetPoint("BOTTOMRIGHT")
end

local function RefreshLog()
    local filter = { kind = want.kind, member = want.member, zone = want.zone, text = want.text,
        since = want.days and Util.Now() - want.days * DAY }
    local found, all = Log:Filter(filter), #Log:Entries()
    for i, b in ipairs(kinds) do b:SetPicked(KINDS[i][2] == want.kind) end
    member:SetValue(want.member)
    when:SetValue(want.days)
    place:SetValue(want.zone)
    clear:SetShown((want.kind or want.member or want.zone or want.days or (want.text or "") ~= "") and true or false)
    count:SetText(#found == all and (all .. (all == 1 and " entry" or " entries")) or (#found .. " of " .. all .. " entries"))
    list.empty:SetText(all > 0 and "Nothing in the log fits these filters."
        or "Nothing yet. When two or more guild members are grouped and finish a quest, dungeon or raid, it is written here, "
        .. "along with who joins, leaves or changes rank.")
    list:SetItems(found)
end

---------------------------------------------------------------------------
-- Timeline: a line down the page, a dot for each event, years between
---------------------------------------------------------------------------

local function Edit(key)
    local rec = key and ns.Store:Get("event", key)
    editing = { key = key }
    form.heading:SetText(rec and "Change this event" or "Add an event to the Timeline")
    form.title:SetText(rec and rec.title or "")
    form.day:SetText(date("%Y-%m-%d", rec and rec.time or Util.Now()))
    form.desc:SetText(rec and rec.desc or "")
    form.error:SetText("")
    form.save:SetShown(not rec or Timeline:CanEdit(rec))
    form.remove:SetShown(rec ~= nil and Timeline:CanDelete(rec))
    Refresh()
    if not rec then form.title:SetFocus() end
end

local function BuildForm(page)
    form = W.Panel(page, "panel")
    form:SetPoint("TOPLEFT", 0, -34)
    form:SetPoint("BOTTOMRIGHT")
    form.heading = W.Title(form, 18)
    form.heading:SetPoint("TOPLEFT", 18, -16)
    local function Label(text, x, y)
        local l = W.Text(form, 11, "soft")
        l:SetPoint("TOPLEFT", x, y)
        l:SetText(text)
    end
    Label("What happened", 18, -50)
    form.title = W.Input(form, 520, 100)
    form.title:SetPoint("TOPLEFT", 18, -66)
    Label("Day (year-month-day)", 554, -50)
    form.day = W.Input(form, 130, 10)
    form.day:SetPoint("TOPLEFT", 554, -66)
    Label("More about it, if you like", 18, -104)
    form.desc = W.TextArea(form, 13, 400)
    form.desc:SetPoint("TOPLEFT", 18, -120)
    form.desc:SetSize(666, 120)
    form.save = W.Button(form, "Save event", 110, function()
        local key, why = Timeline:Save(editing.key, form.title:GetText(), form.day:GetText(), form.desc.box:GetText())
        if not key then form.error:SetText(why) return end
        editing = nil
        Refresh()
    end)
    form.save:SetPoint("TOPLEFT", 18, -254)
    local cancel = W.Button(form, "Cancel", 80, function() editing = nil Refresh() end)
    cancel:SetPoint("LEFT", form.save, "RIGHT", 8, 0)
    form.remove = W.SureButton(form, "Remove", 80, function()
        Timeline:Delete(editing.key)
        editing = nil
        Refresh()
    end)
    form.remove:SetPoint("LEFT", cancel, "RIGHT", 8, 0)
    form.error = W.Text(form, 12, "bad")
    form.error:SetPoint("LEFT", form.remove, "RIGHT", 12, 0)
end

local function BuildTime(page)
    for i, g in ipairs(GROUPS) do
        local b = W.Button(page, g[1], 86, function() group = g[2] editing = nil line:SetItems({}, true) Refresh() end)
        b:SetPoint("TOPLEFT", (i - 1) * 90, 0)
        groups[i] = b
    end
    local add = W.Button(page, "Add an event", 120, function() Edit(nil) end)
    add:SetPoint("TOPRIGHT")
    line = W.List(page, 50, function(row)
        Row(row)
        row.rail = W.Tint(row:CreateTexture(nil, "ARTWORK"), "edge")
        row.rail:SetSize(2, 50)
        row.rail:SetPoint("TOP", row, "TOPLEFT", 128, 0)
        row.dot = W.Tint(row:CreateTexture(nil, "OVERLAY"), "gold")
        row.dot:SetSize(10, 10)
        row.dot:SetPoint("CENTER", row, "LEFT", 128, 0)
        row.icon:SetSize(30, 30)
        row.icon:SetPoint("LEFT", 148, 0)
        row.when:SetPoint("RIGHT", row, "LEFT", 112, 0)
        row.text:SetPoint("TOPLEFT", 192, -9)
        row.text:SetPoint("RIGHT", -10, 0)
        row.sub:SetPoint("BOTTOMLEFT", 192, 9)
        row.sub:SetPoint("RIGHT", -10, 0)
        row.year = W.Title(row, 20)
        row.year:SetPoint("LEFT", 148, 0)
        row:SetScript("OnEnter", function(self)
            local e = self.item
            if e.year then return end
            Tip(self, e.title, e.desc, e.kind == "w" and ("Written by " .. e.author .. ". Click to open.") or "")
        end)
        row:SetScript("OnClick", function(self)
            local rec = self.item.key and ns.Store:Get("event", self.item.key)
            if rec and (Timeline:CanEdit(rec) or Timeline:CanDelete(rec)) then Edit(self.item.key) end
        end)
    end, function(row, e)
        local isYear = e.year ~= nil
        row.year:SetText(isYear and e.year or "")
        row.dot:SetShown(not isYear)
        row.icon:SetShown(not isYear)
        row.when:SetText(isYear and "" or date("%b %d", e.time))
        row.text:SetText(isYear and "" or e.title)
        local more = (e.desc or ""):gsub("\n", " ")
        if more == "" and e.kind == "w" then more = "Written by " .. e.author end
        row.sub:SetText(more)
        if not isYear then row.icon:SetTexture(Util.Icon(e.icon)) end
        local c = W.COLORS.panel
        row:SetBackdropColor(c[1], c[2], c[3], isYear and 0 or c[4] or 1)
    end)
    line:SetPoint("TOPLEFT", 0, -34)
    line:SetPoint("BOTTOMRIGHT")
    line.empty:SetText("No major events yet. First clears, raid boss kills, gold milestones, bank tabs, tabards, members reaching level 60 "
        .. "and new members land here by themselves. Add anything else worth remembering, like the day the guild was founded.")
    BuildForm(page)
end

local function RefreshTime()
    for i, b in ipairs(groups) do b:SetPicked(GROUPS[i][2] == group) end
    form:SetShown(editing ~= nil)
    line:SetShown(editing == nil)
    local out, year = {}, nil
    for _, e in ipairs(Timeline:Events()) do
        if not group or Timeline.GROUPS[e.kind] == group then
            local y = date("%Y", e.time)
            if y ~= year then
                year = y
                out[#out + 1] = { year = y }
            end
            out[#out + 1] = e
        end
    end
    line:SetItems(out)
end

---------------------------------------------------------------------------

function Refresh()
    for id, b in pairs(views) do b:SetPicked(id == showing) end
    logPage:SetShown(showing == "log")
    timePage:SetShown(showing == "time")
    if showing == "log" then RefreshLog() else RefreshTime() end
end

function UI:ShowTimeline()
    showing = "time"
    self:Open(3)
end

local function Build(page)
    for i, v in ipairs({ { "log", "All entries" }, { "time", "Timeline" } }) do
        views[v[1]] = W.Button(page, v[2], 110, function() showing = v[1] Refresh() end)
        views[v[1]]:SetPoint("TOPLEFT", (i - 1) * 114, 0)
    end
    local function Page()
        local p = CreateFrame("Frame", nil, page)
        p:SetPoint("TOPLEFT", 0, -34)
        p:SetPoint("BOTTOMRIGHT")
        return p
    end
    logPage, timePage = Page(), Page()
    BuildLog(logPage)
    BuildTime(timePage)
end

UI:AddTab(3, Build, function() ns.GameLog:Ask() Refresh() end, { "log", "event", "tx", "bal", "guild", "roster" })
