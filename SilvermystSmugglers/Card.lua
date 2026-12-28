-- Silvermyst Smugglers: the card shown as you walk into a Guild Locale.
--
-- With the Cinematic addon on, the card is Cinematic's own, in whatever look
-- the player picked there. Cinematic has no way in for other addons, but it
-- draws its Subzone card from the game's own zone text, whenever that shows.
-- So we show a Locale through the game's zone text and Cinematic does the
-- rest. Nothing of Cinematic's is changed. If its card doesn't come (its
-- Subzone card is off, or something kept it away), ours is shown.

local _, ns = ...
local Util = ns.Util

local Card = {}
ns.Card = Card

local HAND_WAIT = 7       -- Cinematic holds a place new to it up to 5 seconds
local GIVE_UP = 45        -- a card that couldn't show by then is dropped
local IN, HOLD, OUT = 0.9, 5, 1.4

---------------------------------------------------------------------------
-- Our own card
---------------------------------------------------------------------------

local card

local function Half(parent, left, r, g, b, a, height, y)
    local t = parent:CreateTexture(nil, "BACKGROUND")
    t:SetTexture("Interface\\Buttons\\WHITE8X8")
    t:SetHeight(height)
    t:SetWidth(330)
    t:SetPoint(left and "RIGHT" or "LEFT", parent, "TOP", 0, y)
    local clear, full = CreateColor(r, g, b, 0), CreateColor(r, g, b, a)
    t:SetGradient("HORIZONTAL", left and clear or full, left and full or clear)
    return t
end

local function Text(parent, font, size, r, g, b)
    local s = parent:CreateFontString(nil, "OVERLAY")
    s:SetFont(font, size, "")
    s:SetTextColor(r, g, b)
    s:SetShadowColor(0, 0, 0, 0.9)
    s:SetShadowOffset(1, -1)
    s:SetJustifyH("CENTER")
    return s
end

local function Build()
    card = CreateFrame("Frame", "SilvermystLocaleCard", UIParent)
    card:SetSize(660, 170)
    card:SetPoint("TOP", UIParent, "TOP", 0, -130)
    card:SetFrameStrata("HIGH")
    card:EnableMouse(false)
    for _, left in ipairs({ true, false }) do
        Half(card, left, 0.03, 0.07, 0.10, 0.82, 150, -95)
        Half(card, left, 0.86, 0.72, 0.42, 0.9, 1, -20)
        Half(card, left, 0.86, 0.72, 0.42, 0.9, 1, -170)
    end
    card.icon = card:CreateTexture(nil, "ARTWORK")
    card.icon:SetSize(40, 40)
    card.icon:SetPoint("CENTER", card, "TOP", 0, -20)
    card.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    local rim = card:CreateTexture(nil, "BORDER")
    rim:SetColorTexture(0.86, 0.72, 0.42)
    rim:SetPoint("TOPLEFT", card.icon, -2, 2)
    rim:SetPoint("BOTTOMRIGHT", card.icon, 2, -2)
    local plain = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
    card.over = Text(card, plain, 11, 0.86, 0.72, 0.42)
    card.over:SetPoint("TOP", 0, -46)
    card.name = Text(card, "Fonts\\MORPHEUS.TTF", 34, 0.97, 0.94, 0.86)
    card.name:SetPoint("TOP", 0, -62)
    card.name:SetWidth(620)
    card.name:SetWordWrap(false)
    card.desc = Text(card, plain, 14, 0.80, 0.84, 0.86)
    card.desc:SetPoint("TOP", 0, -104)
    card.desc:SetWidth(520)
    card.desc:SetMaxLines(3)
    card:Hide()
    card:SetScript("OnUpdate", function(self, elapsed)
        self.age = self.age + elapsed
        local a = self.age
        if a >= IN + HOLD + OUT then
            self:Hide()
        elseif a < IN then
            self:SetAlpha(a / IN)
        elseif a > IN + HOLD then
            self:SetAlpha(1 - (a - IN - HOLD) / OUT)
        else
            self:SetAlpha(1)
        end
    end)
end

function Card:ShowOwn(rec)
    if not card then Build() end
    card.icon:SetTexture(Util.Icon(rec.icon))
    card.over:SetText("GUILD LOCALE  ·  " .. ns.Locales:MapName(rec.map):upper())
    card.name:SetText(rec.name)
    card.desc:SetText(rec.desc or "")
    card.age = 0
    card:SetAlpha(0)
    card:Show()
end

---------------------------------------------------------------------------
-- Cinematic
---------------------------------------------------------------------------

local SPOTS = { "CinematicCard", "CinematicCard_top_left", "CinematicCard_top_center", "CinematicCard_top_right",
    "CinematicCard_bottom_left", "CinematicCard_bottom_center", "CinematicCard_bottom_right" }

-- Whether a card of Cinematic's is on screen (its frames only have an
-- OnUpdate while one plays).
local function CinematicPlaying()
    for _, name in ipairs(SPOTS) do
        local f = _G[name]
        if type(f) == "table" and f.GetScript and f:GetScript("OnUpdate") then return true end
    end
    return false
end

local function CinematicLoaded()
    local loaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
    return Util.Try(loaded, "Cinematic") and true or false
end

-- Whether Cinematic would draw a Subzone card, as far as its settings say.
local function CinematicReady()
    if not CinematicLoaded() or not (SubZoneTextFrame and SubZoneTextString and ZoneTextString) then return false end
    local db = CinematicDB
    if type(db) ~= "table" then return false end
    return db.cards ~= false and db.storyZoneCard ~= false and db.storyZoneSubzones ~= false
end

function Card:Describe()
    if not CinematicLoaded() then return "not installed, using our own card" end
    return CinematicReady() and "on, Locales use its Subzone card" or "on, but its Zone or Subzone card is off"
end

local ours = false        -- (while we are the one showing the game's zone text)
local textAt, playedAt, wasPlaying = -100, -100, false

local function TextShown(frame)
    if not ours and (frame == ZoneTextFrame or frame == SubZoneTextFrame) then textAt = GetTime() end
end

local function ShowThroughGame(rec)
    local under = rec.desc ~= "" and Util.Cut(rec.desc, 90) or ns.Locales:MapName(rec.map)
    if under ~= rec.desc and rec.desc ~= "" then under = under:gsub("%s*%S*$", "") .. "..." end
    local zoneBefore, subBefore = Util.Try(ZoneTextString.GetText, ZoneTextString), Util.Try(SubZoneTextString.GetText, SubZoneTextString)
    SubZoneTextString:SetText(rec.name)
    ZoneTextString:SetText(under)
    ours = true
    if FadingFrame_Show then
        FadingFrame_Show(SubZoneTextFrame)
    else
        SubZoneTextFrame:Hide()
        SubZoneTextFrame:Show()
    end
    ours = false
    -- (Cinematic reads both a frame later. Then the game's words go back.)
    ns:After(0.2, function()
        if ZoneTextString:GetText() == under then ZoneTextString:SetText(zoneBefore or "") end
    end)
    ns:After(8, function()
        if SubZoneTextString:GetText() == rec.name then SubZoneTextString:SetText(subBefore or "") end
    end)
end

---------------------------------------------------------------------------
-- One Locale at a time: waits out fights and other cards
---------------------------------------------------------------------------

local pending -- { key, since, handed }

local function Watch()
    if not pending then return end
    ns:After(0.25, Watch)
    local now = GetTime()
    local playing = CinematicPlaying()
    if playing and not wasPlaying then playedAt = now end
    wasPlaying = playing

    local rec = ns.Store:Get("locale", pending.key)
    if pending.handed then
        if playing and playedAt >= pending.handed then
            pending = nil -- (Cinematic has it)
        elseif now - pending.handed > HAND_WAIT and not playing then
            pending = nil
            if rec then Card:ShowOwn(rec) end
        end
        return
    end
    if not rec or rec.deleted == 1 or now - pending.since > GIVE_UP
        or not (pending.test or ns.Locales:IsInside(pending.key)) then
        pending = nil
        return
    end
    if Util.Try(UnitAffectingCombat, "player") or playing then return end
    if ns.db.settings.cards == "auto" and CinematicReady() then
        -- Its cards keep a gap between places. A zone name just shown will get
        -- its card first; ours follows once the gap is up.
        local gap = tonumber(CinematicDB.storyZoneGap) or 10
        if now - playedAt < gap + 0.5 then return end
        if now - textAt < 5.5 and playedAt < textAt then return end
        pending.handed = now
        ShowThroughGame(rec)
    elseif now - textAt > 4 then
        pending = nil
        Card:ShowOwn(rec)
    end
end

function Card:Enter(key, test)
    if ns.db.settings.cards == "off" and not test then return end
    local running = pending ~= nil
    pending = { key = key, since = GetTime(), test = test }
    if not running then Watch() end
end

-- /smugglers card: the Locale you're in, or the first there is.
function Card:Test()
    local list = ns.Locales:List()
    if #list == 0 then
        ns:Print("There are no Locales yet. Stand somewhere and type /smugglers mark.")
        return
    end
    local pick = list[1]
    for _, item in ipairs(list) do
        if ns.Locales:IsInside(item.key) then pick = item end
    end
    self:Enter(pick.key, true)
end

-- (Cards of Cinematic's own are noticed even with none of ours waiting, for the gap.)
ns:Listen("ready", function()
    if hooksecurefunc and FadingFrame_Show then
        hooksecurefunc("FadingFrame_Show", TextShown)
    elseif ZoneTextFrame and SubZoneTextFrame then
        ZoneTextFrame:HookScript("OnShow", TextShown)
        SubZoneTextFrame:HookScript("OnShow", TextShown)
    end
    if not CinematicLoaded() then return end
    local function Look()
        local playing = CinematicPlaying()
        if playing and not wasPlaying then playedAt = GetTime() end
        wasPlaying = playing
        ns:After(0.5, Look)
    end
    Look()
end)
