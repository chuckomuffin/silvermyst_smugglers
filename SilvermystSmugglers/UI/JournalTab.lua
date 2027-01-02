-- Silvermyst Smugglers: the RP Journal tab.

local _, ns = ...
local W, Journal = ns.Widgets, ns.Journal
local COLORS, UI = W.COLORS, ns.UI

local list, reader, writer, picked
local writing -- nil, or { key } (key nil: a new entry)

local Refresh

local function Write(key)
    writing = { key = key }
    local rec = key and ns.Store:Get("journal", key)
    writer.heading:SetText(rec and "Change your entry" or "A new entry, as " .. (ns.Util.Me() or "you"))
    writer.title:SetText(rec and rec.title or "")
    writer.text:SetText(rec and rec.text or "")
    writer.error:SetText("")
    Refresh()
    if not rec then writer.title:SetFocus() end
end

local function BuildReader(page)
    reader = W.Panel(page, "panel")
    reader:SetPoint("TOPLEFT", 300, 0)
    reader:SetPoint("BOTTOMRIGHT")
    reader.title = W.Title(reader, 22)
    reader.title:SetPoint("TOPLEFT", 18, -16)
    reader.title:SetWidth(500)
    reader.by = W.Text(reader, 11, "soft")
    reader.by:SetPoint("TOPLEFT", 18, -44)
    reader.text = W.TextArea(reader, 14)
    reader.text:SetPoint("TOPLEFT", 14, -64)
    reader.text:SetPoint("BOTTOMRIGHT", -14, 48)
    reader.text:SetEditable(false)
    reader.edit = W.Button(reader, "Change", 80, function() Write(picked) end)
    reader.edit:SetPoint("BOTTOMLEFT", 14, 14)
    reader.remove = W.SureButton(reader, "Remove", 80, function() Journal:Delete(picked) end)
    reader.remove:SetPoint("BOTTOMRIGHT", -14, 14)
end

local function BuildWriter(page)
    writer = W.Panel(page, "panel")
    writer:SetPoint("TOPLEFT", 300, 0)
    writer:SetPoint("BOTTOMRIGHT")
    writer.heading = W.Text(writer, 12, "soft")
    writer.heading:SetPoint("TOPLEFT", 16, -14)
    writer.title = W.Input(writer, 508, Journal.MAX_TITLE)
    writer.title:SetPoint("TOPLEFT", 16, -34)
    writer.text = W.TextArea(writer, 14, Journal.MAX_TEXT)
    writer.text:SetPoint("TOPLEFT", 16, -68)
    writer.text:SetPoint("BOTTOMRIGHT", -16, 48)
    writer.title:SetScript("OnEnterPressed", function() writer.text.box:SetFocus() end)
    local save = W.Button(writer, "Save entry", 100, function()
        local key, why = Journal:Save(writing.key, writer.title:GetText(), writer.text.box:GetText())
        if not key then writer.error:SetText(why) return end
        writing, picked = nil, key
        Refresh()
    end)
    save:SetPoint("BOTTOMLEFT", 16, 14)
    local cancel = W.SureButton(writer, "Cancel", 80, function() writing = nil Refresh() end)
    cancel:SetPoint("LEFT", save, "RIGHT", 8, 0)
    writer.error = W.Text(writer, 12, "bad")
    writer.error:SetPoint("LEFT", cancel, "RIGHT", 12, 0)
end

function Refresh()
    local items = Journal:List()
    local item
    for _, i in ipairs(items) do if i.key == picked then item = i end end
    if not item then item = items[1] picked = item and item.key end
    list:SetItems(items)
    writer:SetShown(writing ~= nil)
    reader:SetShown(writing == nil and item ~= nil)
    if not reader:IsShown() then return end
    local rec = item.rec
    reader.title:SetText(rec.title)
    reader.by:SetText(rec.author .. "  ·  " .. date("%B %d, %Y", rec.time) .. (rec.zone ~= "" and ("  ·  " .. rec.zone) or ""))
    if reader.showing ~= item.key .. rec.ver then
        reader.showing = item.key .. rec.ver
        reader.text:SetText(rec.text)
    end
    reader.edit:SetShown(Journal:CanEdit(rec))
    reader.remove:SetShown(Journal:CanDelete(rec))
end

local function Build(page)
    local new = W.Button(page, "Write an entry", 130, function() Write(nil) end)
    new:SetPoint("TOPLEFT")
    list = W.List(page, 46, function(row)
        W.Fill(row, "panel", "edge")
        row.title = W.Text(row, 13, "text")
        row.title:SetPoint("TOPLEFT", 12, -8)
        row.title:SetPoint("RIGHT", -8, 0)
        row.by = W.Text(row, 11, "soft")
        row.by:SetPoint("BOTTOMLEFT", 12, 7)
        row:SetScript("OnClick", function(self)
            if writing then return end -- (finish or cancel first: a click here won't lose your words)
            picked = self.item.key
            Refresh()
        end)
    end, function(row, item)
        row.title:SetText(item.rec.title)
        row.by:SetText(item.rec.author .. "  ·  " .. date("%b %d", item.rec.time))
        row:SetBackdropBorderColor(unpack(COLORS[item.key == picked and "gold" or "edge"]))
    end)
    list:SetPoint("TOPLEFT", 0, -34)
    list:SetPoint("BOTTOM")
    list:SetWidth(286)
    list.empty:SetText("The journal is empty. Write the first entry.")
    BuildReader(page)
    BuildWriter(page)
end

function UI:ShowEntry(key)
    if not writing then picked = key end
    self:Open(4)
end

UI:AddTab(4, Build, Refresh, { "journal" })
