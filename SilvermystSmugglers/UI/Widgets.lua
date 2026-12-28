-- Silvermyst Smugglers: the window's building blocks and colors.

local _, ns = ...

local W = {}
ns.Widgets = W

W.COLORS = {
    bg = { 0.055, 0.082, 0.106 }, panel = { 0.086, 0.122, 0.153 }, raised = { 0.125, 0.169, 0.208 },
    edge = { 0.20, 0.26, 0.31 }, gold = { 0.86, 0.72, 0.42 }, text = { 0.90, 0.92, 0.91 },
    soft = { 0.60, 0.67, 0.71 }, into = { 0.36, 0.72, 0.60 }, out = { 0.88, 0.48, 0.40 }, bad = { 0.95, 0.45, 0.40 },
}
local COLORS = W.COLORS
local FLAT = "Interface\\Buttons\\WHITE8X8"

function W.Fill(frame, color, edge)
    if not frame.SetBackdrop then Mixin(frame, BackdropTemplateMixin) end
    frame:SetBackdrop({ bgFile = FLAT, edgeFile = edge and FLAT or nil, edgeSize = edge and 1 or nil })
    local c = COLORS[color]
    frame:SetBackdropColor(c[1], c[2], c[3], 1)
    if edge then frame:SetBackdropBorderColor(unpack(COLORS[edge])) end
end

function W.Panel(parent, color, edge)
    local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    W.Fill(f, color or "panel", edge)
    return f
end

function W.Text(parent, size, color, justify)
    local s = parent:CreateFontString(nil, "OVERLAY")
    s:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", size or 12, "")
    s:SetTextColor(unpack(COLORS[color or "text"]))
    s:SetJustifyH(justify or "LEFT")
    s:SetWordWrap(false)
    return s
end

function W.Title(parent, size)
    local s = W.Text(parent, size or 20, "gold")
    s:SetFont("Fonts\\MORPHEUS.TTF", size or 20, "")
    return s
end

function W.Button(parent, label, width, onClick)
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(width, 24)
    W.Fill(b, "raised", "edge")
    b.text = W.Text(b, 12, "text", "CENTER")
    b.text:SetPoint("CENTER")
    b.text:SetText(label)
    function b:SetLabel(text) self.text:SetText(text) end
    -- picked: the chosen one of a row of choices.
    function b:SetPicked(on)
        self.picked = on
        self:SetBackdropBorderColor(unpack(COLORS[on and "gold" or "edge"]))
        self.text:SetTextColor(unpack(COLORS[on and "gold" or "text"]))
    end
    b:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(unpack(COLORS.gold)) end)
    b:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(COLORS[self.picked and "gold" or "edge"])) end)
    b:SetScript("OnClick", onClick)
    return b
end

-- A button that asks to be pressed twice, for what can't be undone.
function W.SureButton(parent, label, width, onSure)
    local b
    b = W.Button(parent, label, width, function()
        if b.sure then
            b:Calm()
            onSure()
        else
            b.sure = true
            b:SetLabel("Sure?")
            b.text:SetTextColor(unpack(COLORS.bad))
        end
    end)
    function b:Calm()
        self.sure = false
        self:SetLabel(label)
        self.text:SetTextColor(unpack(COLORS.text))
    end
    b:HookScript("OnLeave", function() b:Calm() end)
    b:HookScript("OnHide", function() b:Calm() end)
    return b
end

function W.Input(parent, width, max)
    local box = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
    box:SetSize(width, 26)
    W.Fill(box, "bg", "edge")
    box:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 13, "")
    box:SetTextColor(unpack(COLORS.text))
    box:SetTextInsets(8, 8, 0, 0)
    box:SetAutoFocus(false)
    box:SetMaxBytes((max or 60) + 1)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    box:SetScript("OnEnterPressed", box.ClearFocus)
    return box
end

-- A scrolling box of text; editable: to write in, else to read.
function W.TextArea(parent, size, max)
    local holder = W.Panel(parent, "bg", "edge")
    local scroll = CreateFrame("ScrollFrame", nil, holder)
    scroll:SetPoint("TOPLEFT", 10, -10)
    scroll:SetPoint("BOTTOMRIGHT", -10, 10)
    local box = CreateFrame("EditBox", nil, scroll)
    box:SetMultiLine(true)
    box:SetAutoFocus(false)
    box:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", size or 13, "")
    box:SetTextColor(unpack(COLORS.text))
    box:SetSpacing(4)
    if max then box:SetMaxBytes(max + 1) end
    box:SetScript("OnEscapePressed", box.ClearFocus)
    scroll:SetScrollChild(box)
    scroll:SetScript("OnSizeChanged", function(_, width) box:SetWidth(width) end)
    local function Move(to)
        scroll:SetVerticalScroll(math.max(0, math.min(scroll:GetVerticalScrollRange(), to)))
    end
    holder:EnableMouseWheel(true)
    holder:SetScript("OnMouseWheel", function(_, delta) Move(scroll:GetVerticalScroll() - delta * 40) end)
    holder:SetScript("OnMouseDown", function() if box:IsEnabled() then box:SetFocus() end end)
    -- (Keeps the line being written in sight.)
    box:SetScript("OnCursorChanged", function(_, _, y, _, height)
        if not box:HasFocus() then return end
        local top, view = -y, scroll:GetHeight()
        if top < scroll:GetVerticalScroll() then
            Move(top)
        elseif top + height > scroll:GetVerticalScroll() + view then
            scroll:SetVerticalScroll(top + height - view)
        end
    end)
    function holder:SetEditable(on)
        box:SetEnabled(on)
        box:EnableMouse(on)
    end
    function holder:SetText(text)
        box:SetText(text or "")
        scroll:SetVerticalScroll(0)
    end
    holder.box = box
    return holder
end

-- A list that makes only the rows that fit. make(row) builds one;
-- fill(row, item, index) writes it; items come from list:SetItems.
function W.List(parent, rowHeight, make, fill)
    local list = CreateFrame("Frame", nil, parent)
    local rows, items, offset = {}, {}, 0
    list:SetClipsChildren(true)
    list:EnableMouseWheel(true)
    local track = list:CreateTexture(nil, "BACKGROUND")
    track:SetColorTexture(unpack(COLORS.raised))
    track:SetWidth(3)
    track:SetPoint("TOPRIGHT")
    track:SetPoint("BOTTOMRIGHT")
    local thumb = list:CreateTexture(nil, "ARTWORK")
    thumb:SetColorTexture(unpack(COLORS.soft))
    thumb:SetWidth(3)
    list.empty = W.Text(list, 13, "soft", "CENTER")
    list.empty:SetPoint("TOPLEFT", 20, -40)
    list.empty:SetPoint("TOPRIGHT", -20, -40)
    list.empty:SetWordWrap(true)
    list.empty:SetSpacing(4)

    local function Draw()
        local height = list:GetHeight()
        local fit = math.max(1, math.floor(height / rowHeight))
        offset = math.max(0, math.min(offset, #items - fit))
        for i = 1, fit do
            local row = rows[i]
            if not row then
                row = CreateFrame("Button", nil, list, "BackdropTemplate")
                row:SetHeight(rowHeight - 2)
                row:SetPoint("TOPLEFT", 0, -(i - 1) * rowHeight)
                row:SetPoint("RIGHT", -8, 0)
                make(row)
                rows[i] = row
            end
            local item = items[i + offset]
            row:SetShown(item ~= nil)
            if item then
                row.item = item
                fill(row, item, i + offset)
            end
        end
        for i = fit + 1, #rows do rows[i]:Hide() end
        local more = #items > fit
        track:SetShown(more)
        thumb:SetShown(more)
        if more then
            thumb:SetHeight(math.max(20, height * fit / #items))
            thumb:ClearAllPoints()
            thumb:SetPoint("TOPRIGHT", 0, -(height - thumb:GetHeight()) * offset / (#items - fit))
        end
        list.empty:SetShown(#items == 0)
    end
    list:SetScript("OnMouseWheel", function(_, delta) offset = offset - delta * 2 Draw() end)
    list:SetScript("OnSizeChanged", Draw)
    function list:SetItems(new, fromTop)
        items = new
        if fromTop then offset = 0 end
        Draw()
    end
    list.Redraw = Draw
    return list
end
