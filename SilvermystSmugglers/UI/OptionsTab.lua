-- Silvermyst Smugglers: the Options tab, and the way to it from the game's
-- own Options window.

local _, ns = ...
local W, Update = ns.Widgets, ns.Update
local UI = ns.UI

local controls = {} -- (each has Refresh)
local version, link

local function Set() return ns.db.settings end

local function Heading(parent, text, x, y)
    local t = W.Title(parent, 17)
    t:SetPoint("TOPLEFT", x, y)
    t:SetText(text)
end

-- A row of buttons, one picked.
local function Choice(parent, x, y, width, options, get, set)
    local c = { buttons = {} }
    for i, o in ipairs(options) do
        local b = W.Button(parent, o[2], width, function() set(o[1]) c:Refresh() end)
        b:SetPoint("TOPLEFT", x + (i - 1) * (width + 4), y)
        c.buttons[i] = b
    end
    function c:Refresh()
        for i, b in ipairs(self.buttons) do b:SetPicked(options[i][1] == get()) end
    end
    controls[#controls + 1] = c
end

local function Check(parent, x, y, label, key, changed)
    local c = W.Check(parent, label, function() return Set()[key] end, function(on)
        Set()[key] = on
        if changed then changed() end
    end)
    c:SetPoint("TOPLEFT", x, y)
    controls[#controls + 1] = c
end

local function StyleRow(parent, style, y)
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(376, 46)
    b:SetPoint("TOPLEFT", 16, y)
    W.Fill(b, "field", "edge")
    -- Three patches of its own colors, whichever style is on.
    for i, name in ipairs({ "bg", "gold", "text" }) do
        local patch = b:CreateTexture(nil, "ARTWORK")
        patch:SetSize(16, 26)
        patch:SetPoint("LEFT", 12 + (i - 1) * 16, 0)
        local c = style.colors[name]
        patch:SetColorTexture(c[1], c[2], c[3], 1)
    end
    local name = W.Text(b, 13, "text")
    name:SetPoint("TOPLEFT", 74, -8)
    name:SetText(style.name .. (style.native and "  (default)" or ""))
    local note = W.Text(b, 11, "soft")
    note:SetPoint("BOTTOMLEFT", 74, 8)
    note:SetText(style.note)
    function b:Refresh() self:SetBackdropBorderColor(unpack(W.COLORS[Set().style == style.id and "gold" or "edge"])) end
    b:SetScript("OnClick", function()
        Set().style = style.id
        W.SetStyle(style.id)
        UI:Open(7)
    end)
    controls[#controls + 1] = b
end

-- A macro that opens this window, put on the cursor for an action bar. The
-- one made before is used again.
local MACRO, BODY = "Smugglers", "/sms"
local function Shortcut()
    if InCombatLockdown() then
        ns:Print("The game doesn't allow this during a fight. Try again afterwards.")
        return
    end
    local index = ns.Util.Try(GetMacroIndexByName, MACRO) or 0
    if index == 0 then
        local most = Constants and Constants.MacroConsts and Constants.MacroConsts.MAX_ACCOUNT_MACROS or 120
        if (ns.Util.Try(GetNumMacros) or 0) >= most then
            ns:Print("Your general macros are full. Delete one in the game's macro window (/macro) and try again.")
            return
        end
        local icon = ns.Util.Try(GetFileIDFromPath, "Interface\\Icons\\INV_Misc_Coin_02") or "INV_Misc_Coin_02"
        index = ns.Util.Try(CreateMacro, MACRO, icon, BODY, false) or 0
    end
    if index == 0 then
        ns:Print("The game didn't let the shortcut be made. You can make a macro with the text " .. BODY .. " in /macro.")
        return
    end
    PickupMacro(index)
    ns:Print("The shortcut is on your cursor. Click a slot on your action bar to put it there.")
end

local function Build(page)
    local left, right = W.Panel(page, "panel"), W.Panel(page, "panel")
    left:SetPoint("TOPLEFT")
    left:SetPoint("BOTTOM")
    left:SetWidth(408)
    right:SetPoint("TOPLEFT", 420, 0)
    right:SetPoint("BOTTOMRIGHT")

    Heading(left, "Visual style", 16, -14)
    for i, style in ipairs(W.STYLES) do StyleRow(left, style, -42 - (i - 1) * 52) end
    Heading(left, "Window size", 16, -262)
    Choice(left, 16, -288, 71, { { 0.8, "80%" }, { 0.9, "90%" }, { 1, "100%" }, { 1.15, "115%" }, { 1.3, "130%" } },
        function() return Set().scale end, function(v) UI:SetScale(v) end)
    Check(left, 16, -318, "Play a sound as the window opens and closes", "sounds")
    Heading(left, "Version", 16, -354)
    version = W.Text(left, 12, "text")
    version:SetPoint("TOPLEFT", 16, -380)
    local about = W.Text(left, 11, "soft")
    about:SetPoint("TOPLEFT", 16, -400)
    about:SetText("Click the address and press Ctrl+C to copy it.")
    link = W.Input(left, 376, 200)
    link:SetPoint("TOPLEFT", 16, -418)
    link:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    link:SetScript("OnTextChanged", function(self) -- (for copying only: typing in it changes nothing)
        if self:GetText() ~= Update.URL then self:SetText(Update.URL) self:HighlightText() end
    end)
    link:SetText(Update.URL)

    Heading(right, "Locale cards", 16, -14)
    Choice(right, 16, -42, 122, { { "auto", "Cinematic's" }, { "own", "Our own" }, { "off", "None" } },
        function() return Set().cards end, function(v) Set().cards = v end)
    local note = W.Text(right, 11, "soft")
    note:SetPoint("TOPLEFT", 16, -72)
    note:SetText("Without Cinematic, the first choice shows our own.")
    local stay = W.Text(right, 12, "text")
    stay:SetPoint("TOPLEFT", 16, -100)
    stay:SetText("Our own card stays for")
    Choice(right, 170, -94, 52, { { 3, "3 s" }, { 5, "5 s" }, { 8, "8 s" }, { 12, "12 s" } },
        function() return Set().cardSeconds end, function(v) Set().cardSeconds = v end)
    local try = W.Button(right, "Show me a card", 130, function() ns.Card:Test() end)
    try:SetPoint("TOPLEFT", 16, -128)
    Check(right, 16, -164, "Show Locales on the world map", "mapPins", function() ns:Tell("locale") end)

    Heading(right, "Tell me in chat about", 16, -206)
    Check(right, 16, -234, "New Locales", "sayLocale")
    Check(right, 16, -260, "New journal entries", "sayJournal")
    Check(right, 16, -286, "Dungeons and raids others finish", "sayLog")
    Check(right, 16, -312, "Events added to the Timeline", "sayEvent")
    Check(right, 16, -338, "A newer version of this addon", "sayUpdate")

    Heading(right, "Action bar", 16, -372)
    local bar = W.Button(right, "Make a shortcut", 130, Shortcut)
    bar:SetPoint("TOPLEFT", 16, -398)
    bar:RegisterForDrag("LeftButton")
    bar:SetScript("OnDragStart", Shortcut)
    local how = W.Text(right, 11, "soft")
    how:SetPoint("LEFT", bar, "RIGHT", 10, 0)
    how:SetText("Then click a slot on your action bar.")

    local sync = W.Button(right, "Sync now", 100, function() ns.Sync:Hello(true) end)
    sync:SetPoint("BOTTOMLEFT", 16, 14)
end

local function Refresh()
    for _, c in ipairs(controls) do c:Refresh() end
    local newest = Update:Available()
    version:SetText(newest and ("Version " .. newest .. " is out. You have " .. ns.VERSION .. ".")
        or ("You have version " .. ns.VERSION .. ". No newer one has been seen in the guild."))
    version:Color(newest and "gold" or "text")
end

UI:AddTab(7, Build, Refresh, {})

ns:On("PLAYER_LOGIN", function()
    if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then return end
    local panel = CreateFrame("Frame")
    local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    b:SetSize(260, 26)
    b:SetPoint("TOPLEFT", 16, -16)
    b:SetText("Open Silvermyst Smugglers options")
    b:SetScript("OnClick", function()
        if SettingsPanel and not InCombatLockdown() then pcall(HideUIPanel, SettingsPanel) end
        UI:Open(7)
    end)
    pcall(function()
        Settings.RegisterAddOnCategory((Settings.RegisterCanvasLayoutCategory(panel, "Silvermyst Smugglers")))
    end)
end)
