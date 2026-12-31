-- Silvermyst Smugglers: Locales on the world map, and marking one there.

local _, ns = ...
local Util = ns.Util

local TEMPLATE = "SilvermystLocalePinTemplate"
local provider, button, catcher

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

    -- "Mark Locale": the next click on the map picks the spot.
    local scroll = WorldMapFrame.ScrollContainer
    if not scroll or not scroll.GetNormalizedCursorPosition then return end
    button = CreateFrame("Button", nil, scroll, "UIPanelButtonTemplate")
    button:SetSize(120, 22)
    button:SetPoint("BOTTOMLEFT", scroll, "BOTTOMLEFT", 8, 8)
    button:SetFrameStrata("HIGH")
    button:SetText("Mark Locale")
    catcher = CreateFrame("Button", nil, scroll)
    catcher:SetAllPoints(scroll)
    catcher:SetFrameStrata("HIGH")
    catcher:SetFrameLevel(button:GetFrameLevel() + 5)
    catcher:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    catcher:Hide()
    local hint = catcher:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    hint:SetPoint("TOP", 0, -12)
    hint:SetText("Click the spot for your Guild Locale. Right-click to stop.")
    button:SetScript("OnClick", function() catcher:Show() end)
    catcher:SetScript("OnClick", function(self, which)
        self:Hide()
        if which ~= "LeftButton" then return end
        local x, y = Util.Try(scroll.GetNormalizedCursorPosition, scroll)
        local map = WorldMapFrame:GetMapID()
        if x and y and map and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
            ns.UI:EditLocale(nil, { map = map, x = x, y = y })
        end
    end)
    WorldMapFrame:HookScript("OnHide", function() catcher:Hide() end)
    WorldMapFrame:HookScript("OnShow", function() button:SetShown(ns:Active()) end)
end

ns:Listen("ready", Attach)
ns:On("ADDON_LOADED", function(name) if name == "Blizzard_WorldMap" and ns:Active() then Attach() end end)
ns:Listen("locale", function()
    if provider and WorldMapFrame:IsShown() then provider:RefreshAllData() end
end)
