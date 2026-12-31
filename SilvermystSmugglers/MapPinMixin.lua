-- Silvermyst Smugglers: one Locale's pin on the world map.

local _, ns = ...
local Util = ns.Util

SilvermystLocalePinMixin = MapCanvasPinMixin and CreateFromMixins(MapCanvasPinMixin) or {}
local Pin = SilvermystLocalePinMixin

-- The map asks each pin to let clicks through with a call addons may not make
-- in combat. Our pins don't need it.
function Pin:SetPassThroughButtons() end
function Pin:CheckMouseButtonPassthrough() end

function Pin:DisableInheritedMotionScriptsWarning() return true end

function Pin:OnAcquired(item, x, y)
    self:UseFrameLevelType("PIN_FRAME_LEVEL_AREA_POI")
    self:SetScalingLimits(1, 1.0, 1.2)
    self.item = item
    self.Rim:SetColorTexture(0.86, 0.72, 0.42)
    self.Icon:SetTexture(Util.Icon(item.rec.icon))
    self:SetPosition(x, y)
end

function Pin:OnMouseEnter()
    local rec = self.item.rec
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(rec.name, 0.95, 0.85, 0.6)
    if rec.desc ~= "" then GameTooltip:AddLine(rec.desc, 0.85, 0.88, 0.9, true) end
    GameTooltip:AddLine("Guild Locale, marked by " .. rec.author, 0.55, 0.62, 0.66)
    GameTooltip:Show()
end

function Pin:OnMouseLeave() GameTooltip:Hide() end

function Pin:OnMouseClickAction(button)
    if button == "LeftButton" then ns.UI:ShowLocale(self.item.key) end
end
