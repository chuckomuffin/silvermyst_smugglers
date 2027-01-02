-- Silvermyst Smugglers: the window and its tabs, and the minimap's addon menu.

local _, ns = ...
local W = ns.Widgets

local UI = { tabs = {} }
ns.UI = UI

local TABS = { "Guild Bank", "Locales", "Guild Log", "RP Journal", "Items", "Roster", "Options" }
local window, current

-- Each tab's file adds itself: build(page) makes it, refresh() fills it, and
-- topics are the stores it shows.
function UI:AddTab(index, build, refresh, topics)
    self.tabs[index] = { build = build, refresh = refresh }
    for _, topic in ipairs(topics) do
        ns:Listen(topic, function() UI:Refresh(index) end)
    end
end

-- "Version 2.3.0 is available" next to the title, and the button to where to
-- get it. Nothing at all while there's no newer version.
local function ShowNews()
    local newest = ns.Update:Available()
    local text = newest and ("Version " .. newest .. " is available") or ""
    window.news:SetShown(newest ~= nil)
    window.newer:SetText(text)
    window.newer:SetShown(not W.style.native)
    if window.chrome and window.chrome.SetTitle then
        window.chrome:SetTitle("Silvermyst Smugglers" .. (newest and ("   |cffffffff" .. text .. "|r") or ""))
    end
end

local function Build()
    window = CreateFrame("Frame", "SilvermystSmugglersWindow", UIParent, "BackdropTemplate")
    window:SetSize(880, 580)
    window:SetPoint("CENTER")
    window:SetFrameStrata("HIGH")
    window:SetToplevel(true)
    window:SetClampedToScreen(true)
    window:EnableMouse(true)
    window:SetMovable(true)
    window:RegisterForDrag("LeftButton")
    window:SetScript("OnDragStart", window.StartMoving)
    window:SetScript("OnDragStop", window.StopMovingOrSizing)
    W.Fill(window, "bg", "edge")
    window:SetScale(ns.db.settings.scale)
    tinsert(UISpecialFrames, "SilvermystSmugglersWindow")

    local title = W.Title(window, 24)
    title:SetPoint("TOPLEFT", 20, -14)
    title:SetText("Silvermyst Smugglers")
    local close = W.Button(window, "Close", 60, function() window:Hide() end)
    close:SetPoint("TOPRIGHT", -16, -14)
    window.newer = W.Text(window, 13, "text")
    window.newer:SetPoint("BOTTOMLEFT", title, "BOTTOMRIGHT", 14, 3)
    window.news = W.Button(window, "Get the update", 130, function() UI:Open(7) end)

    window.buttons, window.pages = {}, {}
    for i, name in ipairs(TABS) do
        local b = W.Button(window, name, 97, function() UI:Open(i) end)
        b:SetFrameLevel(window:GetFrameLevel() + 10) -- (above the game's window art, below)
        window.buttons[i] = b
    end
    window.news:SetFrameLevel(window:GetFrameLevel() + 10)
    window.notice = W.Text(window, 13, "soft", "CENTER")
    window.notice:SetPoint("CENTER")
    window.notice:SetText("This window works on characters in the guild " .. ns.GUILD .. ".")
    -- The game's look: its own window frame behind everything, with its title
    -- bar and close button in place of ours.
    local chrome
    W.Skin(function(style)
        if style.native and not chrome then
            chrome = CreateFrame("Frame", nil, window, "ButtonFrameTemplate")
            chrome:SetAllPoints(window)
            chrome:SetFrameLevel(window:GetFrameLevel())
            chrome:EnableMouse(false)
            if ButtonFrameTemplate_HidePortrait then ButtonFrameTemplate_HidePortrait(chrome) end
            if ButtonFrameTemplate_HideButtonBar then ButtonFrameTemplate_HideButtonBar(chrome) end
            window.chrome = chrome
            if chrome.CloseButton then chrome.CloseButton:SetScript("OnClick", function() window:Hide() end) end
            if chrome.Inset then
                chrome.Inset:ClearAllPoints()
                chrome.Inset:SetPoint("TOPLEFT", 10, style.pageTop + 8)
                chrome.Inset:SetPoint("BOTTOMRIGHT", -10, 10)
            end
        end
        if chrome then chrome:SetShown(style.native) end
        title:SetShown(not style.native)
        close:SetShown(not style.native)
        if style.native then window:SetBackdrop(nil) end
        local top = style.tabsTop or -50
        for i, b in ipairs(window.buttons) do b:SetPoint("TOPLEFT", 20 + (i - 1) * 100, top) end
        window.news:SetPoint("TOPRIGHT", -20, top)
        for _, page in pairs(window.pages) do page:SetPoint("TOPLEFT", 20, style.pageTop or -86) end
        ShowNews()
    end)
    window:HookScript("OnHide", W.ClosePopup)
    window:Hide()
    -- (Hiding the whole interface runs these too, but leaves the window shown in itself.)
    local opened = false
    local function Sound(name)
        if ns.db.settings.sounds and SOUNDKIT and SOUNDKIT[name] then PlaySound(SOUNDKIT[name]) end
    end
    window:HookScript("OnShow", function()
        if not opened then Sound("IG_SPELLBOOK_OPEN") end
        opened = true
    end)
    window:HookScript("OnHide", function()
        if window:IsShown() then return end
        if opened then Sound("IG_SPELLBOOK_CLOSE") end
        opened = false
    end)
end

function UI:SetScale(scale)
    ns.db.settings.scale = scale
    if window then window:SetScale(scale) end
end

function UI:Open(index)
    if not window then Build() end
    current = index or current or 1
    local active = ns:Active()
    window.notice:SetShown(not active)
    for i, b in ipairs(window.buttons) do
        b:SetPicked(i == current)
        if window.pages[i] then window.pages[i]:SetShown(active and i == current) end
    end
    if active and not window.pages[current] then
        local page = CreateFrame("Frame", nil, window)
        page:SetPoint("TOPLEFT", 20, W.style.pageTop or -86)
        page:SetPoint("BOTTOMRIGHT", -20, 18)
        page:SetFrameLevel(window:GetFrameLevel() + 10)
        window.pages[current] = page
        self.tabs[current].build(page)
    end
    ShowNews()
    window:Show()
    if active then self.tabs[current].refresh() end
end

function UI:Toggle()
    if window and window:IsShown() then window:Hide() else self:Open() end
end

ns:Listen("version", function() if window and window:IsShown() then UI:Open() end end)

local due = {}
-- (Many records can arrive at once: one redraw for all of them.)
function UI:Refresh(index)
    if due[index] then return end
    if not (window and window:IsShown() and current == index and window.pages[index]) then return end
    due[index] = true
    ns:After(0.3, function()
        due[index] = nil
        if window:IsShown() and current == index and ns:Active() then UI.tabs[index].refresh() end
    end)
end

function UI:MarkHere()
    local map, x, y = ns.Locales:Here()
    if not ns:Active() then
        ns:Print("Only characters in " .. ns.GUILD .. " can mark Locales.")
    elseif not map then
        ns:Print("The game doesn't tell addons where you are in here, so this place can't be marked.")
    else
        self:EditLocale(nil, { map = map, x = x, y = y })
    end
end

ns:On("PLAYER_LOGIN", function()
    if AddonCompartmentFrame and AddonCompartmentFrame.RegisterAddon then
        pcall(AddonCompartmentFrame.RegisterAddon, AddonCompartmentFrame, {
            text = "Silvermyst Smugglers", icon = "Interface\\Icons\\INV_Misc_Coin_02", notCheckable = true,
            func = function() UI:Toggle() end,
        })
    end
end)
