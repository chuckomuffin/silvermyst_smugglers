-- Silvermyst Smugglers: one member's page, opened from the Roster.

local _, ns = ...
local W, Roster, Info = ns.Widgets, ns.Roster, ns.MemberInfo
local UI = ns.UI

local Page = {}
ns.MemberPage = Page

local frame, head, bio, journal, items
local who                       -- the member shown
local editing = false

local function Member()
    for _, m in ipairs(Roster:Members()) do if m.name == who then return m end end
    return who and { name = who, level = 0, rank = "", class = "", gone = true } or nil
end

---------------------------------------------------------------------------

local function DrawHead(m)
    head.name:SetText(m.name)
    local about = {}
    if m.level > 0 then about[#about + 1] = "Level " .. m.level .. " " .. m.class end
    if m.rank ~= "" then about[#about + 1] = m.rank end
    if m.online then about[#about + 1] = (m.zone or "") ~= "" and "In " .. m.zone or "Online" end
    head.about:SetText(m.gone and "No longer in the guild" or table.concat(about, "  ·  "))
    local lines, profs = {}, {}
    for i, p in ipairs(m.profs or {}) do profs[i] = p.name .. " " .. p.rank end
    if #profs > 0 then lines[1] = table.concat(profs, ", ") end
    if m.talents then lines[#lines + 1] = "Talents " .. Roster:TalentText(m.talents) end
    head.facts:SetText(table.concat(lines, "\n"))
end

local function DrawBio()
    local own = Info:CanEdit(who)
    local text = Info:Bio(who)
    bio.title:SetText(own and "About you" or "About " .. who)
    bio.text:SetEditable(editing)
    if not editing then
        local show = text ~= "" and text or own and "Nothing yet. Write a few words for your guildmates."
            or "They haven't written anything yet."
        if bio.shown ~= who .. show then
            bio.shown = who .. show
            bio.text:SetText(show)
        end
    end
    bio.edit:SetShown(own and not editing)
    bio.edit:SetLabel(text ~= "" and "Change" or "Write")
    bio.save:SetShown(editing)
    bio.cancel:SetShown(editing)
    bio.clear:SetShown(not editing and not own and Info:CanClear(who))
    frame.back:SetShown(not editing) -- (finish or cancel first, so your words aren't lost)
end

function Page:Refresh()
    local m = frame and Member()
    if not m then return end
    DrawHead(m)
    DrawBio()
    local written, carried = {}, {}
    for _, e in ipairs(ns.Journal:List()) do if e.rec.author == who then written[#written + 1] = e end end
    for _, i in ipairs(ns.Items:List()) do if i.hold.owner == who then carried[#carried + 1] = i end end
    journal:SetItems(written)
    items:SetItems(carried)
end

function Page:Show(name)
    who, editing = name, false
    bio.shown = nil
    frame:Show()
    self:Refresh()
end

---------------------------------------------------------------------------

local function Row(row)
    W.Fill(row, "panel", "edge")
    row.title = W.Text(row, 13, "text")
    row.title:SetPoint("TOPLEFT", 10, -6)
    row.title:SetPoint("RIGHT", -8, 0)
    row.sub = W.Text(row, 11, "soft")
    row.sub:SetPoint("BOTTOMLEFT", 10, 6)
    row.sub:SetPoint("RIGHT", -8, 0)
end

-- back() is run by the button that leaves the page.
function Page:Build(parent, back)
    frame = CreateFrame("Frame", nil, parent)
    frame:SetAllPoints()
    frame.back = W.Button(frame, "All members", 110, back)
    frame.back:SetPoint("TOPLEFT")

    head = W.Panel(frame, "panel")
    head:SetPoint("TOPLEFT", 0, -34)
    head:SetPoint("RIGHT")
    head:SetHeight(66)
    head.name = W.Title(head, 20)
    head.name:SetPoint("TOPLEFT", 14, -11)
    head.about = W.Text(head, 12, "soft")
    head.about:SetPoint("BOTTOMLEFT", 14, 12)
    head.about:SetWidth(430)
    head.facts = W.Text(head, 12, "text")
    head.facts:SetPoint("TOPLEFT", 460, -14)
    head.facts:SetPoint("RIGHT", -14, 0)
    head.facts:SetWordWrap(true)
    head.facts:SetSpacing(5)

    bio = W.Panel(frame, "panel")
    bio:SetPoint("TOPLEFT", 0, -108)
    bio:SetPoint("RIGHT")
    bio:SetHeight(188)
    bio.title = W.Title(bio, 17)
    bio.title:SetPoint("TOPLEFT", 14, -12)
    bio.text = W.TextArea(bio, 13, Info.MAX_BIO)
    bio.text:SetPoint("TOPLEFT", 12, -38)
    bio.text:SetPoint("BOTTOMRIGHT", -12, 44)
    local function Stop() editing, bio.shown = false, nil Page:Refresh() end
    bio.edit = W.Button(bio, "Write", 80, function()
        editing = true
        bio.text:SetText(Info:Bio(who))
        Page:Refresh()
        bio.text.box:SetFocus()
    end)
    bio.save = W.Button(bio, "Save", 80, function() Info:SaveBio(bio.text.box:GetText()) Stop() end)
    bio.cancel = W.SureButton(bio, "Cancel", 80, Stop)
    bio.clear = W.SureButton(bio, "Remove", 80, function() Info:ClearBio(who) end)
    bio.edit:SetPoint("BOTTOMLEFT", 12, 12)
    bio.save:SetPoint("BOTTOMLEFT", 12, 12)
    bio.cancel:SetPoint("BOTTOMLEFT", 100, 12)
    bio.clear:SetPoint("BOTTOMRIGHT", -12, 12)

    local function List(title, x, fill, click, empty)
        local heading = W.Title(frame, 17)
        heading:SetPoint("TOPLEFT", x, -308)
        heading:SetText(title)
        local list = W.List(frame, 44, function(row)
            Row(row)
            row:SetScript("OnClick", function(r) if not editing then click(r.item.key) end end)
        end, fill)
        list:SetPoint("TOPLEFT", x, -332)
        list:SetPoint("BOTTOM")
        list:SetWidth(414)
        list.empty:SetText(empty)
        return list
    end
    journal = List("Journal entries", 0, function(row, e)
        row.title:SetText(e.rec.title)
        row.sub:SetText(date("%B %d, %Y", e.rec.time) .. (e.rec.zone ~= "" and "  ·  " .. e.rec.zone or ""))
    end, function(key) UI:ShowEntry(key) end, "No journal entries.")
    items = List("Storied items", 426, function(row, i)
        row.title:SetText(i.rec.name)
        row.sub:SetText(i.hold.open == 1 and "On its way to them" or i.rec.base)
    end, function(key) UI:ShowItem(key) end, "None with them.")
    return frame
end
