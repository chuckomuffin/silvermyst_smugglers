-- Silvermyst Smugglers: the Guild Bank tab. The balance over time, and what
-- went in and out by month, by year, by member and in all.

local _, ns = ...
local W, Util, Bank = ns.Widgets, ns.Util, ns.Bank
local COLORS = W.COLORS

local DAY = 86400
local RANGES = { { "30 days", 30 }, { "90 days", 90 }, { "1 year", 365 }, { "All", nil } }
local page, range, view = nil, 1, 1
local headline, seen, plot, tiles, tableList, rangeButtons, viewButtons

---------------------------------------------------------------------------
-- The graph: a stepped line, since a balance stays put between changes
---------------------------------------------------------------------------

-- Round gridline values covering lo to hi: about four of them.
local function Grid(lo, hi)
    local span = math.max(hi - lo, 1)
    local step = 10 ^ math.floor(math.log10(span / 4))
    for _, m in ipairs({ 1, 2, 5, 10 }) do
        if span / (step * m) <= 5 then step = step * m break end
    end
    local out, v = {}, math.floor(lo / step) * step
    repeat
        out[#out + 1] = v
        v = v + step
    until out[#out] >= hi
    return out
end

local LEFT, BOTTOM, TOP, RIGHT = 74, 24, 10, 12

local function Pool(make)
    local pool, used = {}, 0
    return function()
        used = used + 1
        pool[used] = pool[used] or make()
        pool[used]:Show()
        return pool[used]
    end, function()
        for _, item in ipairs(pool) do item:Hide() end
        used = 0
    end
end

local function BuildPlot(parent)
    plot = W.Panel(parent, "panel")
    plot.line, plot.noLines = Pool(function()
        local l = plot:CreateLine(nil, "ARTWORK")
        l:SetThickness(2)
        l:SetColorTexture(unpack(COLORS.gold))
        return l
    end)
    plot.rule, plot.noRules = Pool(function()
        local t = plot:CreateTexture(nil, "BORDER")
        t:SetHeight(1)
        t:SetColorTexture(COLORS.edge[1], COLORS.edge[2], COLORS.edge[3], 0.7)
        return t
    end)
    plot.label, plot.noLabels = Pool(function() return W.Text(plot, 11, "soft") end)
    plot.message = W.Text(plot, 13, "soft", "CENTER")
    plot.message:SetPoint("CENTER")
    plot.hair = plot:CreateTexture(nil, "OVERLAY")
    plot.hair:SetWidth(1)
    plot.hair:SetColorTexture(COLORS.soft[1], COLORS.soft[2], COLORS.soft[3], 0.8)
    plot.hair:Hide()
    plot.dot = plot:CreateTexture(nil, "OVERLAY", nil, 2)
    plot.dot:SetSize(8, 8)
    plot.dot:SetColorTexture(unpack(COLORS.text))
    plot.dot:Hide()
    plot:EnableMouse(true)
    plot:SetScript("OnLeave", function()
        plot.hair:Hide()
        plot.dot:Hide()
        GameTooltip:Hide()
    end)
    plot:SetScript("OnUpdate", function()
        if not plot.spots or not plot:IsMouseOver() then return end
        local x = GetCursorPosition() / plot:GetEffectiveScale() - plot:GetLeft()
        if x < LEFT or x > plot:GetWidth() - RIGHT then plot:GetScript("OnLeave")() return end
        -- (The balance held from each reading to the next.)
        local spot = plot.spots[1]
        for _, s in ipairs(plot.spots) do if s.x <= x then spot = s end end
        plot.hair:ClearAllPoints()
        plot.hair:SetPoint("TOP", plot, "TOPLEFT", spot.x, -TOP)
        plot.hair:SetPoint("BOTTOM", plot, "BOTTOMLEFT", spot.x, BOTTOM)
        plot.hair:Show()
        plot.dot:ClearAllPoints()
        plot.dot:SetPoint("CENTER", plot, "BOTTOMLEFT", spot.x, spot.y)
        plot.dot:Show()
        GameTooltip:SetOwner(plot, "ANCHOR_NONE")
        GameTooltip:ClearAllPoints()
        if spot.x > plot:GetWidth() * 0.65 then
            GameTooltip:SetPoint("TOPRIGHT", plot, "TOPLEFT", spot.x - 10, -TOP)
        else
            GameTooltip:SetPoint("TOPLEFT", plot, "TOPLEFT", spot.x + 10, -TOP)
        end
        GameTooltip:SetText(Util.Money(spot.money), 1, 1, 1)
        GameTooltip:AddLine(date("%b %d, %Y  %H:%M", spot.time), 0.6, 0.67, 0.71)
        if spot.worked then
            GameTooltip:AddLine("Worked out from the money log", 0.6, 0.67, 0.71)
        elseif spot.by and spot.by ~= "" then GameTooltip:AddLine("Read by " .. spot.by, 0.6, 0.67, 0.71) end
        GameTooltip:Show()
    end)
end

local function DrawPlot()
    plot.noLines() plot.noRules() plot.noLabels()
    plot.hair:Hide() plot.dot:Hide()
    plot.spots = nil
    local all, now = Bank:History(), Util.Now()
    local days = RANGES[range][2]
    local from = days and now - days * DAY or (all[1] and all[1].time or now)
    if now - from < DAY then from = now - DAY end
    local shown, before = {}, nil
    for _, b in ipairs(all) do
        if b.time >= from then shown[#shown + 1] = b else before = b end
    end
    -- (The balance as the range opens is the last one read before it.)
    if before then table.insert(shown, 1, { time = from, money = before.money, by = before.by, worked = before.worked }) end
    plot.message:SetShown(#shown == 0)
    if #shown == 0 then
        plot.message:SetText("No balance recorded yet. Open the guild bank and it starts here.")
        return
    end
    local lo, hi = shown[1].money, shown[1].money
    for _, b in ipairs(shown) do lo, hi = math.min(lo, b.money), math.max(hi, b.money) end
    if hi == lo then lo, hi = math.max(0, lo * 0.9), math.max(hi * 1.1, 10000) end
    local grid = Grid(lo, hi)
    lo, hi = grid[1], grid[#grid]
    local width, height = plot:GetWidth() - LEFT - RIGHT, plot:GetHeight() - TOP - BOTTOM
    local function X(t) return LEFT + (t - from) / (now - from) * width end
    local function Y(m) return BOTTOM + (m - lo) / (hi - lo) * height end
    for _, v in ipairs(grid) do
        local rule = plot.rule()
        rule:ClearAllPoints()
        rule:SetPoint("LEFT", plot, "BOTTOMLEFT", LEFT, Y(v))
        rule:SetPoint("RIGHT", plot, "BOTTOMRIGHT", -RIGHT, Y(v))
        local label = plot.label()
        label:ClearAllPoints()
        label:SetPoint("RIGHT", plot, "BOTTOMLEFT", LEFT - 8, Y(v))
        label:SetText(Util.Money(v, true))
    end
    local long = now - from > 300 * DAY
    for i = 0, 4 do
        local t = from + (now - from) * i / 4
        local label = plot.label()
        label:ClearAllPoints()
        label:SetPoint(i == 0 and "BOTTOMLEFT" or i == 4 and "BOTTOMRIGHT" or "BOTTOM", plot, "BOTTOMLEFT", X(t), 6)
        label:SetText(date(long and "%b %Y" or "%b %d", t))
    end
    local function Segment(x1, y1, x2, y2)
        if math.abs(x1 - x2) < 0.05 and math.abs(y1 - y2) < 0.05 then return end
        local line = plot.line()
        line:SetStartPoint("BOTTOMLEFT", plot, x1, y1)
        line:SetEndPoint("BOTTOMLEFT", plot, x2, y2)
    end
    -- (More readings than pixels: one per two pixels is all that can be seen.)
    local spots, lastX = {}, -10
    for i, b in ipairs(shown) do
        local x = X(b.time)
        if x - lastX < 2 and i > 1 then
            local s = spots[#spots]
            s.y, s.money, s.time, s.by, s.worked = Y(b.money), b.money, b.time, b.by, b.worked
        else
            spots[#spots + 1] = { x = x, y = Y(b.money), money = b.money, time = b.time, by = b.by, worked = b.worked }
            lastX = x
        end
    end
    for i, s in ipairs(spots) do
        local nextX = spots[i + 1] and spots[i + 1].x or X(now)
        Segment(s.x, s.y, nextX, s.y)
        if spots[i + 1] then Segment(nextX, s.y, nextX, spots[i + 1].y) end
    end
    plot.spots = spots
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------

local function Tile(parent)
    local t = W.Panel(parent, "panel")
    t.label = W.Text(t, 12, "gold")
    t.label:SetPoint("TOPLEFT", 12, -10)
    for i, name in ipairs({ "In", "Out", "Net" }) do
        local l = W.Text(t, 11, "soft")
        l:SetPoint("TOPLEFT", 12, -11 - i * 17)
        l:SetText(name)
        local v = W.Text(t, 13, "text", "RIGHT")
        v:SetPoint("TOPRIGHT", -12, -10 - i * 17)
        t[name] = v
    end
    function t:Fill(sum, label)
        self.label:SetText(label or sum.label)
        self.In:SetText(Util.Money(sum.into, true))
        self.Out:SetText(Util.Money(sum.out, true))
        self.Net:SetText(Util.Money(sum.into - sum.out, true))
    end
    return t
end

local COLUMNS = {
    { "TOPLEFT", 10, 190 }, { "TOPLEFT", 300, 150 }, { "TOPLEFT", 460, 150 }, { "TOPLEFT", 620, 150 },
}
local VIEWS = {
    { "Monthly", { "Month", "Deposits", "Withdrawals", "Net" } },
    { "Yearly", { "Year", "Deposits", "Withdrawals", "Net" } },
    { "All lines", { "Who", "What", "Amount", "When (to the hour)" } },
    { "By member", { "Member", "Deposits", "Withdrawals", "Net" } },
}
-- The time the member view covers: "all", a year ("2026") or a month ("2026-12").
local period, stepper = "all", nil

-- Every period there is, widest first.
local function Periods(t)
    local out = { t.all }
    for _, sum in ipairs(t.years) do out[#out + 1] = sum end
    for _, sum in ipairs(t.months) do out[#out + 1] = sum end
    return out
end
local heads, hint = {}, nil

local function Cells(parent, size, color)
    local cells = {}
    for i, c in ipairs(COLUMNS) do
        cells[i] = W.Text(parent, size, color)
        cells[i]:SetPoint("LEFT", c[2], 0)
        cells[i]:SetWidth(c[3])
    end
    return cells
end

local function Refresh()
    local balances = Bank:Balances()
    local last = balances[#balances]
    headline:SetText(last and Util.Money(last.money) or "Not read yet")
    seen:SetText(last and ("as of " .. date("%b %d, %H:%M", last.time) .. ", read by " .. last.by) or "")
    for i, b in ipairs(rangeButtons) do b:SetPicked(i == range) end
    for i, b in ipairs(viewButtons) do b:SetPicked(i == view) end
    DrawPlot()
    local t = Bank:Totals()
    tiles[1]:Fill(t.thisMonth)
    tiles[2]:Fill(t.thisYear)
    tiles[3]:Fill(t.all, t.since and ("All time, since " .. date("%b %d, %Y", t.since)) or "All time")
    stepper:SetShown(view == 4)
    hint:SetShown(view <= 2 and #t.months > 0)
    for i, text in ipairs(VIEWS[view][2]) do heads[i]:SetText(text) end
    if view == 3 then
        local lines, out = Bank:Lines(), {}
        for i = #lines, 1, -1 do out[#out + 1] = lines[i] end
        tableList:SetItems(out)
    elseif view == 4 then
        local list, at = Periods(t), 1
        for i, sum in ipairs(list) do if sum.id == period then at = i end end
        stepper.list, stepper.at = list, at
        stepper.label:SetText(list[at].label)
        tableList:SetItems(Bank:Members(list[at]))
    else
        tableList:SetItems(view == 1 and t.months or t.years)
    end
end

local function Build(parent)
    page = parent
    headline = W.Text(page, 22, "text")
    headline:SetPoint("TOPLEFT", 0, -4)
    seen = W.Text(page, 11, "soft")
    seen:SetPoint("LEFT", headline, "RIGHT", 12, -2)
    rangeButtons, viewButtons = {}, {}
    for i, r in ipairs(RANGES) do
        local b = W.Button(page, r[1], 66, function() range = i Refresh() end)
        b:SetPoint("TOPRIGHT", -(#RANGES - i) * 70, 0)
        rangeButtons[i] = b
    end
    BuildPlot(page)
    plot:SetPoint("TOPLEFT", 0, -34)
    plot:SetPoint("TOPRIGHT", 0, -34)
    plot:SetHeight(178)
    tiles = {}
    for i = 1, 3 do
        tiles[i] = Tile(page)
        tiles[i]:SetSize(274, 82)
        tiles[i]:SetPoint("TOPLEFT", (i - 1) * 283, -220)
    end
    for i, v in ipairs(VIEWS) do
        local b = W.Button(page, v[1], 80, function() view = i tableList:SetItems({}, true) Refresh() end)
        b:SetPoint("TOPLEFT", (i - 1) * 84, -311)
        viewButtons[i] = b
    end
    -- "< December 2026 >", for the member view.
    stepper = CreateFrame("Frame", nil, page)
    stepper:SetSize(220, 24)
    stepper:SetPoint("TOPRIGHT", 0, -311)
    local function Step(by)
        local sum = stepper.list and stepper.list[stepper.at + by]
        if not sum then return end
        period = sum.id
        tableList:SetItems({}, true)
        Refresh()
    end
    local wider = W.Button(stepper, "<", 26, function() Step(-1) end)
    wider:SetPoint("LEFT")
    local later = W.Button(stepper, ">", 26, function() Step(1) end)
    later:SetPoint("RIGHT")
    stepper.label = W.Text(stepper, 13, "text", "CENTER")
    stepper.label:SetPoint("CENTER")
    hint = W.Text(page, 11, "soft", "RIGHT")
    hint:SetPoint("TOPRIGHT", 0, -317)
    hint:SetText("Click a row to see it by member")
    local head = CreateFrame("Frame", nil, page)
    head:SetPoint("TOPLEFT", 0, -338)
    head:SetPoint("TOPRIGHT", 0, -338)
    head:SetHeight(18)
    heads = Cells(head, 11, "soft")
    tableList = W.List(page, 22, function(row)
        W.Fill(row, "panel")
        row.cells = Cells(row, 12, "text")
        row:SetScript("OnClick", function(self)
            if view > 2 then return end
            period, view = self.item.id, 4
            tableList:SetItems({}, true)
            Refresh()
        end)
    end, function(row, item)
        local c = row.cells
        if view == 3 then
            c[1]:SetText(item.name)
            c[2]:SetText(Bank.KIND_NAMES[item.kind])
            c[3]:SetText((item.kind == "d" and "+ " or "- ") .. Util.Money(item.amount))
            c[3]:SetTextColor(unpack(COLORS[item.kind == "d" and "into" or "out"]))
            c[4]:SetText(date("%b %d, %Y  %H:00", item.lo))
        else
            c[1]:SetText(item.label)
            c[2]:SetText(Util.Money(item.into))
            c[3]:SetText(Util.Money(item.out))
            c[3]:SetTextColor(unpack(COLORS.text))
            c[4]:SetText(Util.Money(item.into - item.out))
        end
    end)
    tableList:SetPoint("TOPLEFT", 0, -358)
    tableList:SetPoint("BOTTOMRIGHT", 0, 0)
    tableList.empty:SetText("Nothing recorded yet. Whoever opens the guild bank with this addon on adds its money log for everyone.")
end

ns.UI:AddTab(1, Build, Refresh, { "tx", "bal" })
