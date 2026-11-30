-- Silvermyst Ledger: saved data, event dispatch and slash commands.

local ADDON, ns = ...
local Util = ns.Util

ns.VERSION = "0.3.0"
ns.DB_VERSION = 1

local frame = CreateFrame("Frame")
ns.frame = frame
local handlers = {}

-- Register a handler for a game event. Several modules can listen to one event.
function ns:On(event, fn)
    if not handlers[event] then
        handlers[event] = {}
        frame:RegisterEvent(event)
    end
    table.insert(handlers[event], fn)
end

frame:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], event, ...)
        if not ok then geterrorhandler()(err) end
    end
end)

-- Simple timers that work even where C_Timer is missing.
function ns:After(seconds, fn)
    if C_Timer and C_Timer.After then
        C_Timer.After(seconds, fn)
        return
    end
    local f = CreateFrame("Frame")
    local t = 0
    f:SetScript("OnUpdate", function(self, elapsed)
        t = t + elapsed
        if t >= seconds then
            self:SetScript("OnUpdate", nil)
            fn()
        end
    end)
end

local function InitDB()
    SilvermystLedgerDB = SilvermystLedgerDB or {}
    local db = SilvermystLedgerDB
    db.version = db.version or ns.DB_VERSION
    db.guilds = db.guilds or {}
    db.settings = db.settings or {}
    if db.settings.autoSync == nil then db.settings.autoSync = true end
    db.ui = db.ui or {}
    ns.db = db
end

-- Data for the guild the player is currently in, or nil when unguilded.
function ns:Guild()
    local key = Util.GuildKey()
    if not key or not ns.db then return nil end
    local g = ns.db.guilds[key]
    if not g then
        g = { members = {}, bank = nil, rosterScanned = 0 }
        ns.db.guilds[key] = g
    end
    g.members = g.members or {}
    return g, key
end

-- Find a member's record. Names can reach us in different spellings (with or
-- without realm, realm written another way, different case), so after an exact
-- match we fall back to the character name, as long as only one record has it.
function ns:Member(fullName, create)
    local g = ns:Guild()
    if not g or not fullName then return nil end
    fullName = Util.FullName(fullName)
    if not fullName then return nil end
    local m = g.members[fullName]
    if m then return m end

    local lowerFull = string.lower(fullName)
    local lowerShort = string.lower(Util.ShortName(fullName))
    local byShort, shortCount = nil, 0
    for key, rec in pairs(g.members) do
        if string.lower(key) == lowerFull then return rec end
        if string.lower(Util.ShortName(key)) == lowerShort then
            byShort, shortCount = rec, shortCount + 1
        end
    end
    if shortCount == 1 then return byShort end

    if create then
        m = { name = fullName }
        g.members[fullName] = m
    end
    return m
end

local ADDON_FIELDS = { "spec", "spec2", "professions", "dataTime", "addonVersion" }

-- Copy what `other` knows into `target` (both are the same character).
local function MergeInto(target, other)
    if (other.dataTime or 0) > (target.dataTime or 0) then
        for _, f in ipairs(ADDON_FIELDS) do target[f] = other[f] end
    end
    if not target.race and other.race then target.race, target.raceFile = other.race, other.raceFile end
    if not target.rank and other.rank then
        for k, v in pairs(other) do if target[k] == nil then target[k] = v end end
    end
    if (other.lastSeen or 0) > (target.lastSeen or 0) then target.lastSeen = other.lastSeen end
end

-- Merge records that are really the same character, left over from older
-- versions or from names that arrived in two spellings. The record the guild
-- roster uses wins; addon data comes from whichever copy is newest.
function ns:MergeDuplicates()
    local g = ns:Guild()
    if not g then return 0 end
    local merged = 0

    -- 1. Re-key records saved under an older spelling (such as "Name-").
    local rekey = {}
    for key in pairs(g.members) do
        local canon = Util.FullName(key)
        if canon and canon ~= key then rekey[#rekey + 1] = key end
    end
    for _, key in ipairs(rekey) do
        local rec, canon = g.members[key], Util.FullName(key)
        g.members[key] = nil
        local existing = g.members[canon]
        if existing then
            -- Prefer the record that is on the roster as the base.
            if rec.rank and not existing.rank then rec, existing = existing, rec end
            MergeInto(existing, rec)
            g.members[canon] = existing
            merged = merged + 1
        else
            g.members[canon] = rec
        end
        g.members[canon].name = canon
    end

    -- 2. Same character name under different realm spellings.
    local groups = {}
    for key in pairs(g.members) do
        local short = string.lower(Util.ShortName(key))
        groups[short] = groups[short] or {}
        table.insert(groups[short], key)
    end
    for _, keys in pairs(groups) do
        if #keys > 1 then
            -- Distinct roster entries on different realms are genuinely
            -- different people; only merge when at most one is on the roster.
            local onRoster, keep = 0, nil
            for _, k in ipairs(keys) do
                if g.members[k].rank then onRoster = onRoster + 1; keep = k end
            end
            if onRoster <= 1 then
                keep = keep or keys[1]
                for _, k in ipairs(keys) do
                    if k ~= keep then
                        MergeInto(g.members[keep], g.members[k])
                        g.members[k] = nil
                        merged = merged + 1
                    end
                end
            end
        end
    end
    return merged
end

-- Modules call this when data changes so the window can redraw.
function ns:Changed(what)
    if ns.UI and ns.UI.Refresh then ns.UI:Refresh(what) end
end

ns:On("ADDON_LOADED", function(_, name)
    if name ~= ADDON then return end
    InitDB()
end)

ns:On("PLAYER_LOGIN", function()
    if not ns.db then InitDB() end
    if ns.Sync and ns.Sync.Init then ns.Sync:Init() end
    -- Give the guild info a moment to arrive before the first scan.
    ns:After(5, function()
        if not IsInGuild() then return end
        ns:MergeDuplicates()
        Util.RequestGuildRoster()
        if ns.Self then ns.Self:Update() end
        if ns.Sync and ns.db.settings.autoSync then ns.Sync:Hello() end
    end)
end)

local function Help()
    Util.Print("v" .. ns.VERSION .. " commands:")
    print("  /sml - open or close the ledger window")
    print("  /sml roster - show the roster tab")
    print("  /sml bank - show the guild bank tab")
    print("  /sml who <name> - print what is recorded for a member")
    print("  /sml sync - ask online members for their data and share yours")
    print("  /sml bankalt - mark this character as a guild bank alt (toggle)")
    print("  /sml lottery - this week's lottery and past winners")
    print("  /sml lottery <setting> <value> - officers: change the lottery rules (/sml lottery help)")
    print("  /sml draw - Banker or officers: draw any week that is due now")
    print("  /sml banker [name|clear] - officers: choose the Guild Banker who pays lottery winners")
    print("  /sml export - copyable CSV of the roster")
    print("  /sml exportbank - copyable CSV of the guild bank")
    print("  /sml prune - forget members who have left the guild")
    print("  /sml debug - print what the game reports for your name and talents")
end

local function Who(query)
    local g = ns:Guild()
    if not g then Util.Print("You are not in a guild.") return end
    query = string.lower(query or "")
    for full, m in pairs(g.members) do
        if string.lower(full) == query or string.lower(Util.ShortName(full)) == query then
            Util.Print(full)
            print(string.format("  Level %s %s %s, rank %s", m.level or "?", m.race or "?", m.class or "?", m.rank or "?"))
            if m.spec then
                print(string.format("  Spec: %s (%s)", m.spec.name or "?", m.spec.points or ""))
            end
            if m.spec2 then
                print(string.format("  Off spec: %s (%s)", m.spec2.name or "?", m.spec2.points or ""))
            end
            if m.professions and #m.professions > 0 then
                local parts = {}
                for _, p in ipairs(m.professions) do
                    parts[#parts + 1] = string.format("%s %d/%d", p.name, p.rank or 0, p.max or 0)
                end
                print("  Professions: " .. table.concat(parts, ", "))
            else
                print("  Professions: unknown (they need the addon installed)")
            end
            print("  Addon data: " .. Util.Ago(m.dataTime))
            return
        end
    end
    Util.Print("No member named " .. query .. " recorded.")
end

SLASH_SILVERMYSTLEDGER1 = "/sml"
SLASH_SILVERMYSTLEDGER2 = "/ledger"
SlashCmdList.SILVERMYSTLEDGER = function(input)
    input = input or ""
    local cmd, rest = string.match(input, "^%s*(%S*)%s*(.-)%s*$")
    cmd = string.lower(cmd or "")
    if cmd == "" then
        ns.UI:Toggle()
    elseif cmd == "roster" then
        ns.UI:Show("roster")
    elseif cmd == "bank" then
        ns.UI:Show("bank")
    elseif cmd == "who" then
        Who(rest)
    elseif cmd == "sync" then
        Util.RequestGuildRoster()
        ns.Self:Update()
        ns.Sync:Hello(true)
        Util.Print("Sync requested from online guild members.")
    elseif cmd == "lottery" then
        if rest ~= "" then
            ns.Lottery:Configure(rest)
        else
            ns.Lottery:PrintStatus()
            ns.UI:Show("lottery")
        end
    elseif cmd == "draw" then
        ns.Lottery:DrawNow()
    elseif cmd == "banker" then
        ns.Lottery:SetBanker(rest)
    elseif cmd == "bankalt" then
        ns.Bank:ToggleBankAlt()
    elseif cmd == "export" then
        ns.UI:ShowExport(ns.Roster:ExportCSV())
    elseif cmd == "exportbank" then
        ns.UI:ShowExport(ns.Bank:ExportCSV())
    elseif cmd == "debug" then
        ns.Self:Debug()
    elseif cmd == "prune" then
        ns.Roster:Prune()
    else
        Help()
    end
end
