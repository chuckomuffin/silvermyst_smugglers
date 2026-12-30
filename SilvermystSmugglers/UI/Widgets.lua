-- Silvermyst Smugglers: the window's building blocks and colors.

local _, ns = ...

local W = ns.Widgets
local COLORS = W.COLORS
local FLAT = "Interface\\Buttons\\WHITE8X8"
local TIP_EDGE = "Interface\\Tooltips\\UI-Tooltip-Border"

local function FontFile() return STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF" end

-- Paints a frame's box: color and edge are names of colors. The game's look
-- has the tooltips' rounded border, the others a plain line.
function W.Fill(frame, color, edge)
    if not frame.SetBackdrop then Mixin(frame, BackdropTemplateMixin) end
    W.Skin(function(style)
        local soft = style.native and edge
        frame:SetBackdrop({ bgFile = FLAT, edgeFile = edge and (soft and TIP_EDGE or FLAT) or nil,
            edgeSize = edge and (soft and 12 or 1) or nil,
            insets = soft and { left = 2, right = 2, top = 2, bottom = 2 } or nil })
        local c = COLORS[color]
        frame:SetBackdropColor(c[1], c[2], c[3], c[4] or 1)
        if edge then frame:SetBackdropBorderColor(unpack(COLORS[edge])) end
    end)
end

function W.Panel(parent, color, edge)
    local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    W.Fill(f, color or "panel", edge)
    return f
end

-- A texture in one of the style's colors.
function W.Tint(texture, color, alpha)
    W.Skin(function()
        local c = COLORS[color]
        texture:SetColorTexture(c[1], c[2], c[3], alpha or 1)
    end)
    return texture
end

function W.Text(parent, size, color, justify, title)
    local s = parent:CreateFontString(nil, "OVERLAY")
    s:SetJustifyH(justify or "LEFT")
    s.tone = color or "text"
    function s:Color(name)
        self.tone = name
        self:SetTextColor(unpack(COLORS[name]))
    end
    W.Skin(function(style)
        s:SetFont(title and not style.plain and "Fonts\\MORPHEUS.TTF" or FontFile(), size or 12, "")
        s:SetShadowColor(0, 0, 0, style.shadow)
        s:SetShadowOffset(1, -1)
        s:Color(s.tone)
    end)
    s:SetWordWrap(false)
    return s
end

function W.Title(parent, size) return W.Text(parent, size or 20, "gold", "LEFT", true) end

function W.Button(parent, label, width, onClick)
    -- (Made from the game's button; the other styles put its art away.)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate, BackdropTemplate")
    b:SetSize(width, 24)
    b.label = W.Text(b, 12, "text", "CENTER")
    b.label:SetPoint("CENTER")
    b.label:SetText(label)
    function b:SetLabel(text) self.label:SetText(text) end
    function b:Paint()
        local native = W.style.native
        local lit = self.picked or (self.over and not native)
        self:SetBackdropBorderColor(unpack(COLORS[lit and "gold" or "edge"]))
        if self.sure then
            self.label:Color("bad")
        elseif native then
            self.label:Color((self.picked or self.over) and "text" or "gold")
        else
            self.label:Color(self.picked and "gold" or "text")
        end
        if native and self.picked then self:LockHighlight() else self:UnlockHighlight() end
    end
    W.Skin(function(style)
        local art = style.native and 1 or 0
        for _, part in ipairs({ "Left", "Middle", "Right" }) do
            if b[part] then b[part]:SetAlpha(art) end
        end
        local glow = b:GetHighlightTexture()
        if glow then glow:SetAlpha(art) end
        if style.native then
            b:SetBackdrop(nil)
        else
            b:SetBackdrop({ bgFile = FLAT, edgeFile = FLAT, edgeSize = 1 })
            b:SetBackdropColor(unpack(COLORS.raised))
        end
        b:Paint()
    end)
    -- picked: the chosen one of a row of choices.
    function b:SetPicked(on)
        self.picked = on
        self:Paint()
    end
    b:HookScript("OnEnter", function(self) self.over = true self:Paint() end)
    b:HookScript("OnLeave", function(self) self.over = false self:Paint() end)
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
            b:Paint()
        end
    end)
    function b:Calm()
        self.sure = false
        self:SetLabel(label)
        self:Paint()
    end
    b:HookScript("OnLeave", function() b:Calm() end)
    b:HookScript("OnHide", function() b:Calm() end)
    return b
end

function W.Input(parent, width, max)
    local box = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
    box:SetSize(width, 26)
    W.Fill(box, "field", "edge")
    W.Skin(function()
        box:SetFont(FontFile(), 13, "")
        box:SetTextColor(unpack(COLORS.text))
    end)
    box:SetTextInsets(8, 8, 0, 0)
    box:SetAutoFocus(false)
    box:SetMaxBytes((max or 60) + 1)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    box:SetScript("OnEnterPressed", box.ClearFocus)
    return box
end

-- A scrolling box of text; editable: to write in, else to read.
function W.TextArea(parent, size, max)
    local holder = W.Panel(parent, "field", "edge")
    local scroll = CreateFrame("ScrollFrame", nil, holder)
    scroll:SetPoint("TOPLEFT", 10, -10)
    scroll:SetPoint("BOTTOMRIGHT", -10, 10)
    local box = CreateFrame("EditBox", nil, scroll)
    box:SetMultiLine(true)
    box:SetAutoFocus(false)
    W.Skin(function()
        box:SetFont(FontFile(), size or 13, "")
        box:SetTextColor(unpack(COLORS.text))
    end)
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
    W.Tint(track, "raised")
    track:SetWidth(3)
    track:SetPoint("TOPRIGHT")
    track:SetPoint("BOTTOMRIGHT")
    local thumb = list:CreateTexture(nil, "ARTWORK")
    W.Tint(thumb, "soft")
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

-- A tick box with its words. get and set read and change the setting.
function W.Check(parent, label, get, set)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(22)
    local box = W.Panel(b, "field", "edge")
    box:SetSize(18, 18)
    box:SetPoint("LEFT")
    local mark = box:CreateTexture(nil, "OVERLAY")
    mark:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    mark:SetSize(22, 22)
    mark:SetPoint("CENTER")
    local text = W.Text(b, 12, "text")
    text:SetPoint("LEFT", 26, 0)
    text:SetText(label)
    b:SetWidth(26 + math.max(60, text:GetWidth()))
    function b:Refresh() mark:SetShown(get() and true or false) end
    b:SetScript("OnClick", function(self) set(not get()) self:Refresh() end)
    b:Refresh()
    return b
end

---------------------------------------------------------------------------
-- A drop-down: a button that opens a list to pick from. One list serves all.
---------------------------------------------------------------------------

local popup

local function Popup()
    if popup then return popup end
    local catcher = CreateFrame("Button", nil, UIParent) -- (a click anywhere else closes it)
    catcher:SetAllPoints(UIParent)
    catcher:SetFrameStrata("FULLSCREEN_DIALOG")
    catcher:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    popup = W.Panel(catcher, "menu", "edge")
    popup:SetFrameLevel(catcher:GetFrameLevel() + 5)
    popup:EnableMouse(true)
    popup.list = W.List(popup, 22, function(row)
        row.text = W.Text(row, 12, "text")
        row.text:SetPoint("LEFT", 8, 0)
        row.text:SetPoint("RIGHT", -4, 0)
        W.Fill(row, "menu")
        row:SetScript("OnEnter", function(self) self:SetBackdropColor(unpack(COLORS.raised)) end)
        row:SetScript("OnLeave", function(self) self:SetBackdropColor(unpack(COLORS.menu)) end)
        row:SetScript("OnClick", function(self)
            local pick = popup.pick
            catcher:Hide()
            pick(self.item.value)
        end)
    end, function(row, item)
        row:SetBackdropColor(unpack(COLORS.menu))
        row.text:SetText(item.text)
        row.text:Color(item.value == popup.value and "gold" or "text")
    end)
    popup.list:SetPoint("TOPLEFT", 5, -5)
    popup.list:SetPoint("BOTTOMRIGHT", -5, 5)
    popup.catcher = catcher
    catcher:SetScript("OnClick", catcher.Hide)
    catcher:Hide()
    return popup
end
function W.ClosePopup() if popup then popup.catcher:Hide() end end

-- choices() gives { value, text } in order; the first is "no filter".
function W.Dropdown(parent, width, choices, onPick)
    local b
    b = W.Button(parent, "", width, function()
        local p, items = Popup(), choices()
        p.value, p.pick = b.value, onPick
        p:SetSize(math.max(width, 150), math.min(#items, 12) * 22 + 10)
        p:ClearAllPoints()
        p:SetPoint("TOPLEFT", b, "BOTTOMLEFT", 0, -2)
        p.catcher:Show()
        p.list:SetItems(items, true)
    end)
    b.label:ClearAllPoints()
    b.label:SetPoint("LEFT", 10, 0)
    b.label:SetPoint("RIGHT", -20, 0)
    b.label:SetJustifyH("LEFT")
    local arrow = W.Text(b, 10, "soft", "RIGHT")
    arrow:SetPoint("RIGHT", -8, 0)
    arrow:SetText("v")
    function b:SetValue(value)
        self.value = value
        local items = choices()
        local text = items[1].text
        for _, item in ipairs(items) do if item.value == value then text = item.text end end
        self:SetLabel(text)
        self:SetPicked(value ~= items[1].value)
    end
    return b
end
