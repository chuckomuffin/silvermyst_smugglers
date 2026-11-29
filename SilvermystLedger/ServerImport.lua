-- Silvermyst Ledger: load the guild record downloaded from the guild server.
--
-- Addons can't reach the network, so the uploader app on the member's PC
-- writes the server's merged guild data into ServerData.lua, which the game
-- loads with the addon on login or /reload. This folds it into the saved
-- data using the same rules as in-game sync: addon data (spec, professions)
-- only when newer, the live guild roster always wins for rank and level, and
-- bank snapshots only when newer.

local ADDON, ns = ...
local Util = ns.Util

local Import = {}
ns.ServerImport = Import

local ADDON_FIELDS = { "spec", "spec2", "professions", "dataTime", "addonVersion" }

local function Copy(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, x in pairs(v) do t[k] = Copy(x) end
    return t
end

-- True when the downloaded data is for the guild the player is in now. The
-- server knows the guild by name; the addon adds "-Realm" on realms that report one.
function Import:Matches(data, guildKey)
    if type(data) ~= "table" or type(data.guild) ~= "string" or not guildKey then return false end
    local want, have = string.lower(data.guild), string.lower(guildKey)
    return want == have or string.sub(have, 1, #want + 1) == want .. "-"
end

-- Merge one downloaded member record into ours. Returns true if anything changed.
function Import:MergeMember(name, rec)
    if type(rec) ~= "table" then return false end
    local m = ns:Member(name, true)
    if not m then return false end
    local changed = false
    if (tonumber(rec.dataTime) or 0) > (m.dataTime or 0) then
        for _, f in ipairs(ADDON_FIELDS) do m[f] = Copy(rec[f]) end
        if rec.race then m.race, m.raceFile = rec.race, rec.raceFile end
        changed = true
    end
    if not m.race and rec.race then
        m.race, m.raceFile = rec.race, rec.raceFile
        changed = true
    end
    if (tonumber(rec.lastSeen) or 0) > (m.lastSeen or 0) then
        m.lastSeen = rec.lastSeen
        changed = true
    end
    -- Fill in what we have never seen (a member who hasn't been on our roster
    -- yet). Our own roster scan overwrites these as soon as it runs.
    for k, v in pairs(rec) do
        if m[k] == nil and k ~= "officerNote" then
            m[k] = Copy(v)
            changed = true
        end
    end
    m.name = m.name or name
    return changed
end

function Import:Run()
    local data = SilvermystLedgerServerData
    if type(data) ~= "table" then return nil end
    local g, key = ns:Guild()
    if not g or not self:Matches(data, key) then return nil end
    -- The same file is loaded on every login; skip versions already merged.
    local version = tonumber(data.version) or 0
    if g.serverVersion == version and g.serverFetched == data.fetched then return nil end

    local members, banks = 0, 0
    for name, rec in pairs(data.members or {}) do
        if self:MergeMember(name, rec) then members = members + 1 end
    end
    g.banks = g.banks or {}
    for bankKey, snap in pairs(data.banks or {}) do
        local mine = g.banks[bankKey]
        if type(snap) == "table" and (tonumber(snap.time) or 0) > (mine and mine.time or 0) then
            local copy = Copy(snap)
            copy.receivedFrom = "server"
            g.banks[bankKey] = copy
            banks = banks + 1
        end
    end
    g.serverVersion = version
    g.serverFetched = data.fetched
    if ns.Lottery and type(data.lottery) == "table" then ns.Lottery:Import(data.lottery) end
    ns:MergeDuplicates()
    if members > 0 or banks > 0 then
        ns:Changed("roster")
        ns:Changed("bank")
        Util.Print(string.format("Loaded guild data from the server (downloaded %s): %d member%s and %d bank%s updated.",
            Util.Ago(tonumber(data.fetched)), members, members == 1 and "" or "s", banks, banks == 1 and "" or "s"))
    end
    return members, banks
end

ns:On("PLAYER_LOGIN", function()
    -- Core does its first scan 5 seconds after login, once guild info has arrived.
    ns:After(6, function()
        if IsInGuild() then Import:Run() end
    end)
end)
