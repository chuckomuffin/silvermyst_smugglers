-- Silvermyst Smugglers: the Guild Log tab.

local _, ns = ...
local W, Log = ns.Widgets, ns.Log
local UI = ns.UI

local FILTERS = { { "Everything" }, { "Quests", "q" }, { "Dungeons", "d" }, { "Raids", "r" } }
local ICONS = { q = "INV_Misc_Note_01", d = "INV_Misc_Key_03", r = "INV_Misc_Head_Dragon_01" }
local list, filter, buttons = nil, 1, {}

local function Refresh()
    local out, kind = {}, FILTERS[filter][2]
    for _, e in ipairs(Log:Entries()) do
        if not kind or e.kind == kind then out[#out + 1] = e end
    end
    for i, b in ipairs(buttons) do b:SetPicked(i == filter) end
    list:SetItems(out)
end

local function Build(page)
    for i, f in ipairs(FILTERS) do
        local b = W.Button(page, f[1], 90, function() filter = i list:SetItems({}, true) Refresh() end)
        b:SetPoint("TOPLEFT", (i - 1) * 94, 0)
        buttons[i] = b
    end
    list = W.List(page, 44, function(row)
        W.Fill(row, "panel")
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(26, 26)
        row.icon:SetPoint("LEFT", 10, 0)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.text = W.Text(row, 13, "text")
        row.text:SetPoint("TOPLEFT", 48, -7)
        row.text:SetPoint("RIGHT", -130, 0)
        row.sub = W.Text(row, 11, "soft")
        row.sub:SetPoint("BOTTOMLEFT", 48, 7)
        row.sub:SetPoint("RIGHT", -130, 0)
        row.when = W.Text(row, 11, "soft", "RIGHT")
        row.when:SetPoint("RIGHT", -10, 0)
        row:SetScript("OnEnter", function(self)
            local e = self.item
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
            GameTooltip:SetText(e.title, 0.95, 0.85, 0.6, 1, true)
            GameTooltip:AddLine(ns.Util.List(e.members), 0.9, 0.92, 0.91, true)
            if e.detail ~= "" then GameTooltip:AddLine("Defeated: " .. e.detail, 0.6, 0.67, 0.71, true) end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end, function(row, e)
        row.icon:SetTexture(ns.Util.Icon(ICONS[e.kind]))
        row.text:SetText(Log:Sentence(e))
        row.sub:SetText(e.kind == "q" and e.zone or e.detail ~= "" and ("Defeated " .. e.detail) or e.zone)
        row.when:SetText(date("%b %d, %Y  %H:%M", e.time))
    end)
    list:SetPoint("TOPLEFT", 0, -34)
    list:SetPoint("BOTTOMRIGHT")
    list.empty:SetText("Nothing yet. When two or more guild members are grouped and finish a quest, dungeon or raid, it is written here.")
end

UI:AddTab(3, Build, Refresh, { "log" })
