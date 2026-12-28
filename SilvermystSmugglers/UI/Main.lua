-- Silvermyst Smugglers: the window and its tabs, and the minimap's addon menu.

local _, ns = ...
local W = ns.Widgets

local UI = { tabs = {} }
ns.UI = UI

local TABS = { "Guild Bank", "Locales", "Guild Log", "RP Journal" }
local window, current

-- Each tab's file adds itself: build(page) makes it, refresh() fills it, and
-- topics are the stores it shows.
function UI:AddTab(index, build, refresh, topics)
    self.tabs[index] = { build = build, refresh = refresh }
    for _, topic in ipairs(topics) do
        ns:Listen(topic, function() UI:Refresh(index) end)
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
    tinsert(UISpecialFrames, "SilvermystSmugglersWindow")

    local title = W.Title(window, 24)
    title:SetPoint("TOPLEFT", 20, -14)
    title:SetText("Silvermyst Smugglers")
    local close = W.Button(window, "Close", 60, function() window:Hide() end)
    close:SetPoint("TOPRIGHT", -16, -14)

    window.buttons, window.pages = {}, {}
    for i, name in ipairs(TABS) do
        local b = W.Button(window, name, 120, function() UI:Open(i) end)
        b:SetPoint("TOPLEFT", 20 + (i - 1) * 126, -50)
        window.buttons[i] = b
    end
    window.notice = W.Text(window, 13, "soft", "CENTER")
    window.notice:SetPoint("CENTER")
    window.notice:SetText("This window works on characters in the guild " .. ns.GUILD .. ".")
    window:Hide()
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
        page:SetPoint("TOPLEFT", 20, -86)
        page:SetPoint("BOTTOMRIGHT", -20, 18)
        window.pages[current] = page
        self.tabs[current].build(page)
    end
    window:Show()
    if active then self.tabs[current].refresh() end
end

function UI:Toggle()
    if window and window:IsShown() then window:Hide() else self:Open() end
end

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
