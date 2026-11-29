-- Silvermyst Ledger: the ledger window (roster, guild bank and lottery tabs) and the
-- CSV export window.

local ADDON, ns = ...
local Util = ns.Util

local UI = {}
ns.UI = UI

local ROW_H = 18
local NUM_ROWS = 20
local WIDTH, HEIGHT = 760, 500

local ROSTER_COLS = {
    { key = "name", title = "Name", width = 140 },
    { key = "level", title = "Lvl", width = 32 },
    { key = "race", title = "Race", width = 80 },
    { key = "spec", title = "Spec", width = 150 },
    { key = "profs", title = "Professions", width = 230 },
    { key = "data", title = "Addon data", width = 80 },
}
local BANK_COLS = {
    { key = "item", title = "Item", width = 300 },
    { key = "count", title = "Count", width = 60 },
    { key = "where", title = "Where", width = 352 },
}

local LOTTERY_COLS = {
    { key = "name", title = "Entered this week", width = 240 },
    { key = "first", title = "First deposit", width = 140 },
    { key = "seen", title = "Deposits seen here", width = 150 },
    { key = "state", title = "", width = 182 },
}

local function ClassColor(classFile)
    local c = classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
    if not c then return "ffffffff" end
    if c.colorStr then return c.colorStr end
    return string.format("ff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255)
end

local function QualityColor(q)
    if ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q] and ITEM_QUALITY_COLORS[q].hex then
        return ITEM_QUALITY_COLORS[q].hex
    end
    return "|cffffffff"
end

local function SetupColumns(row, cols)
    row.cells = row.cells or {}
    local x = 0
    for i, col in ipairs(cols) do
        local fs = row.cells[i]
        if not fs then
            fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            fs:SetJustifyH("LEFT")
            fs:SetWordWrap(false)
            row.cells[i] = fs
        end
        fs:ClearAllPoints()
        fs:SetPoint("LEFT", row, "LEFT", x + 4, 0)
        fs:SetWidth(col.width - 8)
        fs:Show()
        x = x + col.width
    end
    for i = #cols + 1, #row.cells do row.cells[i]:Hide() end
end

function UI:Build()
    if self.frame then return end
    local f = CreateFrame("Frame", "SilvermystLedgerFrame", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(WIDTH, HEIGHT)
    f:SetPoint("CENTER")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetFrameStrata("HIGH")
    f:Hide()
    tinsert(UISpecialFrames, "SilvermystLedgerFrame") -- Escape closes it
    self.frame = f

    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.title:SetPoint("TOP", f, "TOP", 0, -5)
    f.title:SetText("Silvermyst Ledger")

    local function TabButton(label, tab, x)
        local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(110, 22)
        b:SetPoint("TOPLEFT", f, "TOPLEFT", x, -30)
        b:SetText(label)
        b:SetScript("OnClick", function() UI:Show(tab) end)
        return b
    end
    f.rosterBtn = TabButton("Roster", "roster", 12)
    f.bankBtn = TabButton("Guild Bank", "bank", 126)
    f.lotteryBtn = TabButton("Lottery", "lottery", 240)

    local syncBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    syncBtn:SetSize(80, 22)
    syncBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -30)
    syncBtn:SetText("Sync")
    syncBtn:SetScript("OnClick", function() SlashCmdList.SILVERMYSTLEDGER("sync") end)

    local exportBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    exportBtn:SetSize(80, 22)
    exportBtn:SetPoint("RIGHT", syncBtn, "LEFT", -6, 0)
    exportBtn:SetText("Export")
    exportBtn:SetScript("OnClick", function()
        if UI.tab == "bank" then UI:ShowExport(ns.Bank:ExportCSV())
        elseif UI.tab == "lottery" then UI:ShowExport(ns.Lottery:ExportCSV())
        else UI:ShowExport(ns.Roster:ExportCSV()) end
    end)

    local search = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    search:SetSize(180, 20)
    search:SetPoint("LEFT", f.lotteryBtn, "RIGHT", 16, 0)
    search:SetAutoFocus(false)
    search:SetScript("OnTextChanged", function() UI:Refresh() end)
    search:SetScript("OnEscapePressed", search.ClearFocus)
    search:SetScript("OnEnterPressed", search.ClearFocus)
    f.search = search
    local hint = search:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("LEFT", search, "LEFT", 2, 0)
    hint:SetText("Search")
    search:HookScript("OnTextChanged", function(self) hint:SetShown(self:GetText() == "") end)

    f.header = CreateFrame("Frame", nil, f)
    f.header:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -60)
    f.header:SetSize(WIDTH - 44, ROW_H)

    f.scroll = CreateFrame("ScrollFrame", "SilvermystLedgerScroll", f, "FauxScrollFrameTemplate")
    f.scroll:SetPoint("TOPLEFT", f.header, "BOTTOMLEFT", 0, -2)
    f.scroll:SetSize(WIDTH - 44, ROW_H * NUM_ROWS)
    f.scroll:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, ROW_H, function() UI:Refresh() end)
    end)

    f.rows = {}
    for i = 1, NUM_ROWS do
        local row = CreateFrame("Button", nil, f)
        row:SetSize(WIDTH - 44, ROW_H)
        row:SetPoint("TOPLEFT", f.scroll, "TOPLEFT", 0, -(i - 1) * ROW_H)
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)
        if i % 2 == 0 then
            local bg = row:CreateTexture(nil, "BACKGROUND")
            bg:SetAllPoints()
            bg:SetColorTexture(1, 1, 1, 0.03)
        end
        row:SetScript("OnEnter", function(self) UI:RowTooltip(self) end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.rows[i] = row
    end

    f.status = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.status:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 12)
    f.status:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 12)
    f.status:SetJustifyH("LEFT")

    f:SetScript("OnShow", function() UI:Refresh() end)
end

function UI:SetHeader(cols)
    local h = self.frame.header
    SetupColumns(h, cols)
    for i, col in ipairs(cols) do
        h.cells[i]:SetFontObject("GameFontNormalSmall")
        h.cells[i]:SetText(col.title)
    end
    for _, row in ipairs(self.frame.rows) do SetupColumns(row, cols) end
end

function UI:Show(tab)
    self:Build()
    self.tab = tab or self.tab or "roster"
    self.frame.scroll:SetVerticalScroll(0)
    self.frame:Show()
    self:Refresh()
end

function UI:Toggle()
    self:Build()
    if self.frame:IsShown() then self.frame:Hide() else self:Show() end
end

function UI:Refresh()
    local f = self.frame
    if not f or not f:IsShown() then return end
    self.tab = self.tab or "roster"
    f.rosterBtn:SetEnabled(self.tab ~= "roster")
    f.bankBtn:SetEnabled(self.tab ~= "bank")
    f.lotteryBtn:SetEnabled(self.tab ~= "lottery")
    if not IsInGuild() then
        for _, row in ipairs(f.rows) do row:Hide() end
        f.status:SetText("You are not in a guild.")
        return
    end
    if self.tab == "bank" then self:RefreshBank()
    elseif self.tab == "lottery" then self:RefreshLottery()
    else self:RefreshRoster() end
end

local function Fill(f, data, fillRow)
    FauxScrollFrame_Update(f.scroll, #data, NUM_ROWS, ROW_H)
    local offset = FauxScrollFrame_GetOffset(f.scroll)
    for i, row in ipairs(f.rows) do
        local d = data[offset + i]
        if d then
            row.data = d
            fillRow(row, d)
            row:Show()
        else
            row.data = nil
            row:Hide()
        end
    end
end

function UI:RefreshRoster()
    local f = self.frame
    self:SetHeader(ROSTER_COLS)
    local members = ns.Roster:Sorted(f.search:GetText(), false)
    local withAddon = 0
    for _, m in ipairs(members) do if m.addonVersion then withAddon = withAddon + 1 end end
    Fill(f, members, function(row, m)
        local c = row.cells
        local dot = m.online and "|cff40ff40*|r " or "  "
        c[1]:SetText(dot .. "|c" .. ClassColor(m.classFile) .. Util.ShortName(m.name) .. "|r")
        c[2]:SetText(m.level or "")
        c[3]:SetText(m.race or "|cff808080?|r")
        if m.spec then
            c[4]:SetText(string.format("%s |cff808080(%s)|r", m.spec.name, m.spec.points or ""))
        else
            c[4]:SetText("|cff808080-|r")
        end
        local profs = ns.Roster:ProfText(m)
        c[5]:SetText(profs ~= "" and profs or "|cff808080-|r")
        c[6]:SetText(m.addonVersion and Util.Ago(m.dataTime) or "|cff808080no addon|r")
    end)
    local g = ns:Guild()
    f.status:SetText(string.format("%d members, %d with the addon. Roster updated %s.",
        #members, withAddon, Util.Ago(g and g.rosterScanned)))
end

function UI:RefreshBank()
    local f = self.frame
    self:SetHeader(BANK_COLS)
    local rows = ns.Bank:Rows(nil, f.search:GetText())
    Fill(f, rows, function(row, r)
        local c = row.cells
        c[1]:SetText(QualityColor(r.quality) .. r.name .. "|r")
        c[2]:SetText(r.count)
        c[3]:SetText(r.where)
    end)

    local parts = {}
    for key, snap in pairs(ns.Bank.All() or {}) do
        local label = key == ns.Bank.GUILD_KEY and "Guild Bank" or (Util.ShortName(key) .. " (bank alt)")
        parts[#parts + 1] = string.format("%s: %s, %s by %s", label, Util.FormatMoney(snap.money),
            Util.Ago(snap.time), Util.ShortName(snap.scannedBy))
    end
    if #parts == 0 then
        f.status:SetText("No bank recorded yet. Open the guild bank, or use /sml bankalt on a bank character.")
    else
        f.status:SetText(table.concat(parts, "   "))
    end
end

function UI:RefreshLottery()
    local f = self.frame
    self:SetHeader(LOTTERY_COLS)
    local filter = string.lower(f.search:GetText() or "")
    local rows = {}
    for _, r in ipairs(ns.Lottery:CurrentEntries()) do
        if filter == "" or string.find(string.lower(r.name), filter, 1, true) then rows[#rows + 1] = r end
    end
    Fill(f, rows, function(row, r)
        local c = row.cells
        local m = ns:Member(r.name, false)
        c[1]:SetText("|c" .. ClassColor(m and m.classFile) .. Util.ShortName(r.name) .. "|r")
        c[2]:SetText(r.first and date("%a %I:%M %p", r.first) or "|cff808080-|r")
        c[3]:SetText(r.total and Util.FormatGold(r.total) or "|cff808080-|r")
        c[4]:SetText(r.pending and "|cffffd100not on the server yet|r" or "")
    end)
    f.status:SetText(ns.Lottery:StatusText())
end

function UI:RowTooltip(row)
    local d = row.data
    if not d then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    if self.tab == "lottery" then
        GameTooltip:SetText(Util.ShortName(d.name), 1, 1, 1)
        GameTooltip:AddLine("One entry in this week's drawing.", 0.8, 0.8, 0.8)
        if d.pending then
            GameTooltip:AddLine("Seen in the guild bank log here, but not on the server yet. It counts once someone's uploader sends it.", 1, 0.82, 0, true)
        end
    elseif self.tab == "bank" then
        if d.link then GameTooltip:SetHyperlink(d.link)
        elseif GameTooltip.SetItemByID then GameTooltip:SetItemByID(d.id)
        else GameTooltip:SetText(d.name) end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("In the bank: " .. d.count, 1, 1, 1)
        GameTooltip:AddLine(d.where, 0.7, 0.7, 0.7, true)
    else
        GameTooltip:SetText(d.name, 1, 1, 1)
        GameTooltip:AddLine(string.format("Level %s %s %s", d.level or "?", d.race or "", d.class or ""))
        if d.rank then GameTooltip:AddLine("Rank: " .. d.rank, 0.8, 0.8, 0.8) end
        if d.zone and d.zone ~= "" then GameTooltip:AddLine("Zone: " .. d.zone, 0.8, 0.8, 0.8) end
        if d.spec then GameTooltip:AddLine("Spec: " .. d.spec.name .. " (" .. (d.spec.points or "") .. ")") end
        if d.spec2 then GameTooltip:AddLine("Off spec: " .. d.spec2.name .. " (" .. (d.spec2.points or "") .. ")") end
        for _, p in ipairs(d.professions or {}) do
            GameTooltip:AddDoubleLine(p.name, string.format("%d / %d", p.rank or 0, p.max or 0), 1, 0.82, 0, 1, 1, 1)
        end
        if d.note and d.note ~= "" then GameTooltip:AddLine("Note: " .. d.note, 0.6, 0.8, 1, true) end
        if not d.online then GameTooltip:AddLine("Last seen online: " .. Util.Ago(d.lastSeen), 0.6, 0.6, 0.6) end
    end
    GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Export window
---------------------------------------------------------------------------

function UI:ShowExport(text)
    if not self.export then
        local e = CreateFrame("Frame", "SilvermystLedgerExport", UIParent, "BasicFrameTemplateWithInset")
        e:SetSize(600, 400)
        e:SetPoint("CENTER")
        e:SetFrameStrata("DIALOG")
        e:SetMovable(true)
        e:EnableMouse(true)
        e:RegisterForDrag("LeftButton")
        e:SetScript("OnDragStart", e.StartMoving)
        e:SetScript("OnDragStop", e.StopMovingOrSizing)
        tinsert(UISpecialFrames, "SilvermystLedgerExport")
        local title = e:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        title:SetPoint("TOP", 0, -5)
        title:SetText("Export: press Ctrl+C to copy")
        local sf = CreateFrame("ScrollFrame", "SilvermystLedgerExportScroll", e, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 12, -30)
        sf:SetPoint("BOTTOMRIGHT", -32, 12)
        local box = CreateFrame("EditBox", nil, sf)
        box:SetMultiLine(true)
        box:SetFontObject("ChatFontNormal")
        box:SetWidth(550)
        box:SetAutoFocus(true)
        box:SetScript("OnEscapePressed", function() e:Hide() end)
        sf:SetScrollChild(box)
        e.box = box
        self.export = e
    end
    self.export.box:SetText(text or "")
    self.export:Show()
    self.export.box:SetFocus()
    self.export.box:HighlightText()
end

-- Item names arrive asynchronously; redraw the bank list when they do.
local itemPending = false
ns:On("GET_ITEM_INFO_RECEIVED", function()
    if itemPending or UI.tab ~= "bank" or not (UI.frame and UI.frame:IsShown()) then return end
    itemPending = true
    ns:After(0.5, function()
        itemPending = false
        UI:Refresh()
    end)
end)
