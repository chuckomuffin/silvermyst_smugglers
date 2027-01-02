-- Silvermyst Smugglers: Locales on the world map, and marking one there.

local _, ns = ...
local Util = ns.Util

local TEMPLATE = "SilvermystLocalePinTemplate"
local provider, button, catcher

-- The round "Mark Locale" button, in the map's column of them under the game's
-- own pin button. Krowi_WorldMapButtons is the library that Questie, RareScanner
-- and others place theirs with, so each takes the next free spot.
local function AddButton(scroll)
    local buttons = LibStub("Krowi_WorldMapButtons-1.4")
    button = buttons:Add(nil, "Button")
    button:SetSize(32, 32)
    button:SetFrameStrata("HIGH")
    local function Art(layer, sub, file, size, x, y)
        local t = button:CreateTexture(nil, layer, nil, sub)
        t:SetTexture(file)
        t:SetSize(size, size)
        t:SetPoint("TOPLEFT", x, y)
        return t
    end
    -- (The same pieces, in the same places, as the game's pin button.)
    Art("BACKGROUND", 0, "Interface\\Minimap\\UI-Minimap-Background", 25, 3, -4)
    local icon = Art("ARTWORK", 0, Util.Icon("INV_Misc_Map_01"), 20, 7, -6)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    Art("OVERLAY", 1, "Interface\\Minimap\\MiniMap-TrackingBorder", 54, 0, 0)
    local active = Art("OVERLAY", 2, "Interface\\Minimap\\UI-Minimap-ZoomButton-Toggle", 37, -2, 1)
    active:SetBlendMode("ADD")
    active:Hide()
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")

    -- While it's on, the next click on the map picks the spot.
    catcher = CreateFrame("Button", nil, scroll)
    catcher:SetAllPoints(scroll)
    catcher:SetFrameStrata("HIGH")
    catcher:SetFrameLevel(button:GetFrameLevel() + 5)
    button:SetFrameLevel(catcher:GetFrameLevel() + 5) -- (so a second click on it stops)
    catcher:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    catcher:Hide()
    local hint = catcher:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    hint:SetPoint("TOP", 0, -12)
    hint:SetText("Click the spot for your Guild Locale. Right-click to stop.")
    catcher:SetScript("OnShow", function() active:Show() end)
    catcher:SetScript("OnHide", function() active:Hide() end)
    button:SetScript("OnClick", function() catcher:SetShown(not catcher:IsShown()) end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Mark Locale", 0.95, 0.85, 0.6)
        GameTooltip:AddLine("Click here, then click the map where your Guild Locale should be.", 0.85, 0.87, 0.88, true)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    catcher:SetScript("OnClick", function(self, which)
        self:Hide()
        if which ~= "LeftButton" then return end
        local x, y = Util.Try(scroll.GetNormalizedCursorPosition, scroll)
        local map = WorldMapFrame:GetMapID()
        if x and y and map and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
            ns.UI:EditLocale(nil, { map = map, x = x, y = y })
        end
    end)

    function button:Refresh() self:SetShown(ns:Active()) end -- (the library calls it as the map changes)
    local function Place()
        button:Refresh()
        buttons.SetPoints()
    end
    WorldMapFrame:HookScript("OnHide", function() catcher:Hide() end)
    WorldMapFrame:HookScript("OnShow", Place)
    Place()
end

local function Attach()
    if provider or not WorldMapFrame or not MapCanvasDataProviderMixin
        or not WorldMapFrame.AddDataProvider or not SilvermystLocalePinMixin.SetPosition then return end
    provider = CreateFromMixins(MapCanvasDataProviderMixin)
    function provider:RemoveAllData()
        self:GetMap():RemoveAllPinsByTemplate(TEMPLATE)
    end
    function provider:RefreshAllData()
        self:RemoveAllData()
        if not ns:Active() or not ns.db.settings.mapPins then return end
        local map = self:GetMap():GetMapID()
        if not map then return end
        for _, item in ipairs(ns.Locales:List()) do
            local x, y = ns.Locales:OnMap(item, map)
            if x then self:GetMap():AcquirePin(TEMPLATE, item, x, y) end
        end
    end
    WorldMapFrame:AddDataProvider(provider)

    local scroll = WorldMapFrame.ScrollContainer
    if scroll and scroll.GetNormalizedCursorPosition and WorldMapFrame.GetCanvasContainer then AddButton(scroll) end
end

ns:Listen("ready", Attach)
ns:On("ADDON_LOADED", function(name) if name == "Blizzard_WorldMap" and ns:Active() then Attach() end end)
ns:Listen("locale", function()
    if provider and WorldMapFrame:IsShown() then provider:RefreshAllData() end
end)
