-- Silvermyst Smugglers: the Roster tab.

local _, ns = ...
local W, Util, Roster = ns.Widgets, ns.Util, ns.Roster
local UI = ns.UI

local list, count, search, classes, online
local want = {} -- the filters picked: text, class, online
local sortBy, backwards = "level", false
local heads = {}
local Refresh
local all, member               -- the list of everyone, and one member's page

local function Talent(m)
    local tree = Roster:TalentText(m.talents):match("%a.*$") -- (by main tree; those without one last)
    return tree and tree .. " " .. Roster:TalentText(m.talents) or m.talents and "~" or "~~"
end

-- key: what a column sorts by, smallest first.
local COLUMNS = {
    { id = "name", text = "Name", x = 12, width = 160, key = function(m) return m.name:lower() end },
    { id = "level", text = "Level", x = 178, width = 40, key = function(m) return -m.level end },
    { id = "class", text = "Class", x = 226, width = 76, key = function(m) return m.class end },
    { id = "rank", text = "Rank", x = 308, width = 100, key = function(m) return m.rankIndex end },
    { id = "profs", text = "Professions", x = 414, width = 222,
        key = function(m) local t = Roster:ProfText(m) return t == "" and "~" or t end },
    { id = "talents", text = "Talents", x = 642, width = 180, key = Talent },
}
local BY = {}
for _, c in ipairs(COLUMNS) do BY[c.id] = c end

local function Tip(row)
    local m = row.item
    local function Line(text) GameTooltip:AddLine(text, 0.85, 0.87, 0.88, true) end
    local function Trees(label, trees)
        local out = {}
        for i, t in ipairs(trees) do out[i] = t.name .. " " .. t.rank end
        Line(label .. table.concat(out, ", "))
    end
    GameTooltip:SetOwner(row, "ANCHOR_CURSOR")
    GameTooltip:SetText(m.name, 0.95, 0.85, 0.6, 1, true)
    Line("Level " .. m.level .. " " .. m.class .. ", " .. m.rank .. (m.online and (m.zone or "") ~= "" and ", in " .. m.zone or ""))
    for _, p in ipairs(m.profs or {}) do
        Line(p.name .. " " .. p.rank .. ((p.max or 0) > 0 and " of " .. p.max or ""))
    end
    if m.talents then Trees("Talents: ", m.talents) end
    if m.other then Trees("Second talent set: ", m.other) end
    if m.shared then
        Line("Shared by their addon on " .. date("%b %d, %Y", m.shared) .. ".")
    else
        Line("Talents, cooking, fishing and first aid show once this member has run the addon.")
    end
    GameTooltip:AddLine("Click for their page.", 0.65, 0.65, 0.62, true)
    GameTooltip:Show()
end

local function Build(tab)
    local page = CreateFrame("Frame", nil, tab)
    page:SetAllPoints()
    all = page
    member = ns.MemberPage:Build(tab, function()
        member:Hide()
        all:Show()
        Refresh()
    end)
    member:Hide()
    local function Ask() if C_GuildInfo then Util.Try(C_GuildInfo.GuildRoster) end end
    page:SetScript("OnShow", Ask)
    Ask()
    local label = W.Text(page, 11, "soft")
    label:SetPoint("TOPLEFT", 0, -7)
    label:SetText("Search")
    search = W.Input(page, 190, 60)
    search:SetPoint("LEFT", label, "RIGHT", 6, 0)
    search:SetScript("OnTextChanged", function(self)
        local text = self:GetText():lower()
        if text ~= (want.text or "") then want.text = text Refresh(true) end
    end)
    classes = W.Dropdown(page, 140, function()
        local out, seen = {}, {}
        for _, m in ipairs(Roster:Members()) do
            if m.class ~= "" and not seen[m.class] then
                seen[m.class] = true
                out[#out + 1] = { value = m.class, text = m.class }
            end
        end
        table.sort(out, function(a, b) return a.text < b.text end)
        table.insert(out, 1, { text = "Any class" })
        return out
    end, function(v) want.class = v Refresh(true) end)
    classes:SetPoint("LEFT", search, "RIGHT", 8, 0)
    online = W.Check(page, "Online only", function() return want.online end, function(on) want.online = on Refresh(true) end)
    online:SetPoint("LEFT", classes, "RIGHT", 14, 0)
    count = W.Text(page, 11, "soft", "RIGHT")
    count:SetPoint("TOPRIGHT", 0, -7)

    for _, c in ipairs(COLUMNS) do
        local b = CreateFrame("Button", nil, page)
        b:SetSize(c.width, 20)
        b:SetPoint("TOPLEFT", c.x, -34)
        b.text = W.Text(b, 11, "soft")
        b.text:SetPoint("LEFT")
        b.text:SetText(c.text)
        b:SetScript("OnClick", function()
            if sortBy == c.id then backwards = not backwards else sortBy, backwards = c.id, false end
            Refresh(true)
        end)
        heads[c.id] = b
    end
    list = W.List(page, 25, function(row)
        W.Fill(row, "panel")
        row.mark = row:CreateTexture(nil, "ARTWORK") -- (in the class's color)
        row.mark:SetPoint("TOPLEFT")
        row.mark:SetPoint("BOTTOMLEFT")
        row.mark:SetWidth(4)
        row.cells = {}
        for _, c in ipairs(COLUMNS) do
            local t = W.Text(row, 12, "text")
            t:SetPoint("LEFT", c.x, 0)
            t:SetWidth(c.width)
            row.cells[c.id] = t
        end
        row:SetScript("OnEnter", Tip)
        row:SetScript("OnClick", function(self)
            GameTooltip:Hide()
            all:Hide()
            ns.MemberPage:Show(self.item.name)
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end, function(row, m)
        local color = m.classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[m.classFile]
        row.mark:SetShown(color ~= nil)
        if color then row.mark:SetColorTexture(color.r, color.g, color.b, 1) end
        local profs, talents = Roster:ProfText(m), Roster:TalentText(m.talents)
        row.cells.name:SetText(m.name)
        row.cells.level:SetText(m.level > 0 and tostring(m.level) or "")
        row.cells.class:SetText(m.class)
        row.cells.rank:SetText(m.rank)
        row.cells.profs:SetText(profs ~= "" and profs or "-")
        row.cells.talents:SetText(talents ~= "" and talents or "-")
        for _, t in pairs(row.cells) do t:Color(m.online and "text" or "soft") end
    end)
    list:SetPoint("TOPLEFT", 0, -56)
    list:SetPoint("BOTTOMRIGHT")
end

function Refresh(fromTop)
    if member:IsShown() then ns.MemberPage:Refresh() return end
    local out, here, everyone = {}, 0, Roster:Members()
    for _, m in ipairs(everyone) do
        if m.online then here = here + 1 end
        local ok = (not want.class or m.class == want.class) and (not want.online or m.online)
        if ok and (want.text or "") ~= "" then
            local words = { m.name, m.class, m.rank, Roster:TalentText(m.talents) }
            for _, p in ipairs(m.profs or {}) do words[#words + 1] = p.name end
            ok = table.concat(words, " "):lower():find(want.text, 1, true) ~= nil
        end
        if ok then out[#out + 1] = m end
    end
    local key = BY[sortBy].key
    for _, m in ipairs(out) do m.key = key(m) end
    table.sort(out, function(a, b)
        if a.key ~= b.key then
            if backwards then return a.key > b.key end
            return a.key < b.key
        end
        return a.name < b.name
    end)
    for id, b in pairs(heads) do b.text:Color(id == sortBy and "gold" or "soft") end
    classes:SetValue(want.class)
    online:Refresh()
    count:SetText((#out == #everyone and "" or #out .. " shown, ") .. here .. " online of " .. #everyone .. " members")
    list.empty:SetText(#everyone > 0 and "Nobody fits these filters." or "The game hasn't sent the guild's roster yet.")
    list:SetItems(out, fromTop)
end

UI:AddTab(6, Build, function() Refresh() end, { "roster", "char", "bio", "journal", "item", "hold" })
