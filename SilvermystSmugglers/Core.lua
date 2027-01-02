-- Silvermyst Smugglers: saved data, events, guild membership, chat commands.

local ADDON, ns = ...
local Util = ns.Util

ns.GUILD = "Silvermyst Smugglers"
ns.VERSION = "2.8.0"

local DEFAULTS = {
    cards = "auto",        -- auto: Cinematic's card when it can, else ours; own; off
    mapPins = true,
    style = "forever",     -- UI/Styles.lua
    scale = 1,             -- the window's size
    sounds = true,         -- a book's as the window opens and closes
    cardSeconds = 5,       -- how long our own card stays
    -- A chat line when something new arrives from a guildmate:
    sayLocale = true, sayJournal = true, sayLog = true, sayEvent = true,
    sayUpdate = true,      -- a chat line when a newer version is about
}

---------------------------------------------------------------------------
-- Events. Forever raises an error when an addon registers an event the
-- client doesn't have, so a missing one is skipped.
---------------------------------------------------------------------------

local frame = CreateFrame("Frame")
local handlers = {}

function ns:On(event, fn)
    if not handlers[event] then
        handlers[event] = {}
        pcall(frame.RegisterEvent, frame, event)
    end
    table.insert(handlers[event], fn)
end

frame:SetScript("OnEvent", function(_, event, ...)
    for _, fn in ipairs(handlers[event] or {}) do
        local ok, err = pcall(fn, ...)
        if not ok then geterrorhandler()(err) end
    end
end)

function ns:After(seconds, fn)
    C_Timer.After(seconds, fn)
end

-- In-addon notices: "locale", "log", "journal", "tx", "bal", "ready", "group".
local listeners = {}
function ns:Listen(topic, fn)
    listeners[topic] = listeners[topic] or {}
    table.insert(listeners[topic], fn)
end
function ns:Tell(topic, ...)
    for _, fn in ipairs(listeners[topic] or {}) do
        local ok, err = pcall(fn, ...)
        if not ok then geterrorhandler()(err) end
    end
end

function ns:Print(text)
    DEFAULT_CHAT_FRAME:AddMessage("|cff5fc7d9Smugglers:|r " .. text)
end

---------------------------------------------------------------------------
-- Guild
---------------------------------------------------------------------------

function ns:GuildName()
    if not IsInGuild() then return nil end
    return (Util.Try(GetGuildInfo, "player"))
end

-- Everything the addon does is for one guild. On any other character it stays
-- quiet: nothing is recorded, sent, or accepted.
function ns:Active()
    local name = self:GuildName()
    return ns.db ~= nil and name ~= nil and name:lower() == ns.GUILD:lower()
end

local roster, rosterCount = {}, 0
local function ReadRoster()
    if not IsInGuild() then roster, rosterCount = {}, 0 return end
    local n = Util.Try(GetNumGuildMembers) or 0
    if n == 0 then return end -- (not loaded yet: keep what we have)
    local new, count, levels = {}, 0, {}
    for i = 1, n do
        local name, rank, rankIndex, level, class, zone, _, _, online, _, file = Util.Try(GetGuildRosterInfo, i)
        name = Util.Name(name)
        if name then
            level = tonumber(level)
            levels[name] = level
            new[name] = { rank = rank, rankIndex = rankIndex, level = level, class = class, classFile = file,
                zone = zone, online = online and true or false }
            count = count + 1
        end
    end
    if count > 0 then
        roster, rosterCount = new, count
        ns:Tell("roster", levels)
    end
end

function ns:IsGuildmate(name)
    name = Util.Name(name)
    return name ~= nil and (roster[name] ~= nil or name == Util.Me())
end

function ns:Members() return roster end
function ns:RosterCount() return rosterCount end

-- Who may edit or remove other people's Locales: the guild master and anyone
-- whose rank can write officer notes.
function ns:IsOfficer()
    if not self:Active() then return false end
    if Util.Try(IsGuildLeader) then return true end
    local can = C_GuildInfo and C_GuildInfo.CanEditOfficerNote or CanEditOfficerNote
    return Util.Try(can) and true or false
end

---------------------------------------------------------------------------
-- Group: which guild members are with you
---------------------------------------------------------------------------

local companions = {}

-- Everyone from the guild in your group, you included, sorted.
function ns:GuildGroup()
    local out = {}
    for _, name in ipairs(companions) do out[#out + 1] = name end
    return out
end

function ns:ReadGroup()
    local n = Util.Try(GetNumGroupMembers) or 0
    local names, seen, hidden = {}, {}, false
    if n > 0 and self:Active() then
        local raid = Util.Try(IsInRaid)
        local units = { "player" }
        for i = 1, (raid and n or n - 1) do units[#units + 1] = (raid and "raid" or "party") .. i end
        for _, unit in ipairs(units) do
            local name = Util.UnitName(unit)
            if not name then
                hidden = true
            elseif not seen[name] and (unit == "player" or self:IsGuildmate(name)) then
                seen[name] = true
                names[#names + 1] = name
            end
        end
    end
    -- (Names are hidden from addons at times inside instances. The group read
    -- just before still stands then.)
    if hidden and #names < #companions then return end
    table.sort(names)
    local before = {}
    for _, name in ipairs(companions) do before[name] = true end
    companions = names
    local joined = false
    for _, name in ipairs(names) do
        if name ~= Util.Me() and not before[name] then joined = true end
    end
    if joined then self:Tell("group") end
end

---------------------------------------------------------------------------
-- Start
---------------------------------------------------------------------------

local ready = false
local function TryReady()
    if ready or not ns:Active() then return end
    ready = true
    ns:Tell("ready")
    ns:ReadGroup()
end

ns:On("ADDON_LOADED", function(name)
    if name ~= ADDON then return end
    SilvermystSmugglersDB = SilvermystSmugglersDB or {}
    ns.db = SilvermystSmugglersDB
    ns.db.settings = ns.db.settings or {}
    if ns.db.settings.announce == false then -- (version 2.1's one switch for all of them)
        for _, key in ipairs({ "sayLocale", "sayJournal", "sayLog" }) do ns.db.settings[key] = false end
    end
    ns.db.settings.announce = nil
    for key, value in pairs(DEFAULTS) do
        if ns.db.settings[key] == nil then ns.db.settings[key] = value end
    end
    ns.Store:Load()
    ns.Widgets.SetStyle(ns.db.settings.style)
end)

ns:On("PLAYER_LOGIN", function()
    if IsInGuild() then
        Util.Try(C_GuildInfo and C_GuildInfo.GuildRoster or GuildRoster)
    end
    ReadRoster()
    TryReady()
end)
ns:On("GUILD_ROSTER_UPDATE", function() ReadRoster() TryReady() ns:ReadGroup() end)
ns:On("PLAYER_GUILD_UPDATE", function() ReadRoster() TryReady() end)
ns:On("GROUP_ROSTER_UPDATE", function() ns:ReadGroup() end)

---------------------------------------------------------------------------
-- Chat commands
---------------------------------------------------------------------------

local TABS = { bank = 1, locales = 2, log = 3, journal = 4, items = 5, roster = 6, options = 7 }

local function Slash(text)
    local cmd, rest = (text or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
    if cmd == "" then
        ns.UI:Toggle()
    elseif TABS[cmd] then
        ns.UI:Open(TABS[cmd])
    elseif cmd == "timeline" then
        ns.UI:ShowTimeline()
    elseif cmd == "mark" then
        ns.UI:MarkHere()
    elseif cmd == "sync" then
        if not ns:Active() then ns:Print("Syncing only runs on characters in " .. ns.GUILD .. ".") return end
        ns.Sync:Hello(true)
        ns:Print("Asking online guildmates for anything new.")
    elseif cmd == "card" then
        ns.Card:Test()
    elseif cmd == "cards" then
        if rest == "auto" or rest == "own" or rest == "off" then
            ns.db.settings.cards = rest
        end
        ns:Print("Locale cards: " .. ns.db.settings.cards .. ". Choose with /smugglers cards auto, own or off.")
    elseif cmd == "pins" then
        ns.db.settings.mapPins = not ns.db.settings.mapPins
        ns:Tell("locale")
        ns:Print("Locale pins on the map are " .. (ns.db.settings.mapPins and "on." or "off."))
    elseif cmd == "quiet" then
        local on = not ns.db.settings.sayLocale
        for _, key in ipairs({ "sayLocale", "sayJournal", "sayLog", "sayEvent" }) do ns.db.settings[key] = on end
        ns:Print("Chat notices about new entries are " .. (on and "on." or "off."))
    elseif cmd == "status" then
        ns:Status()
    else
        ns:Print("/smugglers opens the window. Also: bank, locales, log, timeline, journal, items, roster, options, mark, sync, card, "
            .. "cards auto/own/off, pins, quiet, status.")
    end
end

-- What to paste when something looks wrong.
function ns:Status()
    ns:Print("Version " .. ns.VERSION .. ", client " .. tostring((select(4, GetBuildInfo()))))
    ns:Print("You are " .. tostring(Util.Me()) .. ", guild " .. tostring(self:GuildName())
        .. (self:Active() and " (active)" or " (addon is only for " .. ns.GUILD .. ")"))
    ns:Print("Guild members known: " .. rosterCount .. ". In your group: " .. #companions)
    local counts = {}
    for _, store in ipairs(ns.Store.ORDER) do counts[#counts + 1] = store .. " " .. ns.Store:Count(store) end
    ns:Print("Records: " .. table.concat(counts, ", "))
    ns:Print("Sync: " .. ns.Sync:Describe())
    ns:Print("Guild bank: " .. ns.Bank:Describe())
    ns:Print("Game's guild log: " .. ns.GameLog:Describe())
    ns:Print("Your character: " .. ns.Roster:Describe())
    ns:Print("Storied items: " .. ns.Items:Describe())
    ns:Print("Guild tabard: " .. ns.Tabard:Describe())
    ns:Print("Cinematic: " .. ns.Card:Describe())
end

SLASH_SILVERMYSTSMUGGLERS1 = "/smugglers"
SLASH_SILVERMYSTSMUGGLERS2 = "/sms"
SlashCmdList.SILVERMYSTSMUGGLERS = Slash
