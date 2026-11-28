-- Silvermyst Ledger: guild roster scan. The roster API gives name, rank,
-- level, class, zone and online state for every member. Race comes from the
-- member's GUID when the client has it cached, from units we see (target,
-- mouseover, group), or from the member's own addon via sync.

local ADDON, ns = ...
local Util = ns.Util

local Roster = {}
ns.Roster = Roster

function Roster:Scan()
    if not IsInGuild() then return end
    local g = ns:Guild()
    if not g then return end
    local total = GetNumGuildMembers() or 0
    if total == 0 then return end -- roster not loaded yet

    local seen = {}
    local now = Util.Now()
    for i = 1, total do
        local name, rankName, rankIndex, level, classDisplay, zone, note, officerNote,
              online, _, classFile, _, _, _, _, _, guid = GetGuildRosterInfo(i)
        local full = Util.FullName(name)
        if full then
            local m = ns:Member(full, true)
            seen[m] = true
            m.rank = rankName
            m.rankIndex = rankIndex
            m.level = level
            m.class = classDisplay
            m.classFile = classFile or m.classFile
            m.zone = zone
            m.note = note
            m.officerNote = officerNote
            m.online = online and true or false
            m.inGuild = true
            m.leftTime = nil
            if online then m.lastSeen = now end
            if guid and guid ~= "" then
                m.guid = guid
                if not m.race and GetPlayerInfoByGUID then
                    local _, _, race, raceFile = GetPlayerInfoByGUID(guid)
                    if race and race ~= "" then
                        m.race = Util.Clean(race)
                        m.raceFile = raceFile
                    end
                end
            end
        end
    end

    for _, m in pairs(g.members) do
        if not seen[m] and m.inGuild ~= false then
            m.inGuild = false
            m.online = false
            m.leftTime = now
        end
    end
    ns:MergeDuplicates()
    g.rosterScanned = now
    ns:Changed("roster")
end

-- Record race for a guild member we can see directly.
function Roster:FromUnit(unit)
    if not UnitExists(unit) or not UnitIsPlayer(unit) then return end
    if not UnitIsInMyGuild or not UnitIsInMyGuild(unit) then return end
    local name, realm = UnitName(unit)
    if realm and realm ~= "" then name = name .. "-" .. realm end
    local m = ns:Member(Util.FullName(name), false)
    if not m or m.race then return end
    local race, raceFile = UnitRace(unit)
    if race then
        m.race = Util.Clean(race)
        m.raceFile = raceFile
        ns:Changed("roster")
    end
end

function Roster:Prune()
    local g = ns:Guild()
    if not g then return end
    local n = 0
    for full, m in pairs(g.members) do
        if m.inGuild == false then
            g.members[full] = nil
            n = n + 1
        end
    end
    Util.Print("Removed " .. n .. " former member(s).")
    ns:Changed("roster")
end

-- Members in display order: in-guild first, then by level, then name.
function Roster:Sorted(filter, includeFormer)
    local g = ns:Guild()
    local out = {}
    if not g then return out end
    filter = filter and string.lower(filter) or ""
    for full, m in pairs(g.members) do
        if includeFormer or m.inGuild ~= false then
            local hay = string.lower(table.concat({
                full, m.class or "", m.race or "", m.rank or "",
                m.spec and m.spec.name or "", Roster:ProfText(m),
            }, " "))
            if filter == "" or string.find(hay, filter, 1, true) then
                out[#out + 1] = m
            end
        end
    end
    table.sort(out, function(a, b)
        local la, lb = a.level or 0, b.level or 0
        if la ~= lb then return la > lb end
        return a.name < b.name
    end)
    return out
end

function Roster:ProfText(m)
    if not m.professions or #m.professions == 0 then return "" end
    local parts = {}
    for _, p in ipairs(m.professions) do
        parts[#parts + 1] = string.format("%s %d", p.name, p.rank or 0)
    end
    return table.concat(parts, ", ")
end

local function csv(v)
    v = tostring(v == nil and "" or v)
    if string.find(v, "[,\"]") then
        v = "\"" .. string.gsub(v, "\"", "\"\"") .. "\""
    end
    return v
end

function Roster:ExportCSV()
    local lines = { "Name,Level,Class,Race,Rank,Spec,SpecPoints,OffSpec,OffSpecPoints,Professions,LastSeen,AddonData" }
    for _, m in ipairs(self:Sorted("", false)) do
        lines[#lines + 1] = table.concat({
            csv(m.name), csv(m.level), csv(m.class), csv(m.race), csv(m.rank),
            csv(m.spec and m.spec.name), csv(m.spec and m.spec.points),
            csv(m.spec2 and m.spec2.name), csv(m.spec2 and m.spec2.points),
            csv(self:ProfText(m)),
            csv(m.lastSeen and date("%Y-%m-%d", m.lastSeen) or ""),
            csv(m.dataTime and date("%Y-%m-%d", m.dataTime) or ""),
        }, ",")
    end
    return table.concat(lines, "\n")
end

local scanPending = false
ns:On("GUILD_ROSTER_UPDATE", function()
    if scanPending then return end
    scanPending = true
    ns:After(1, function()
        scanPending = false
        Roster:Scan()
    end)
end)

ns:On("PLAYER_TARGET_CHANGED", function() Roster:FromUnit("target") end)
ns:On("UPDATE_MOUSEOVER_UNIT", function() Roster:FromUnit("mouseover") end)
ns:On("GROUP_ROSTER_UPDATE", function()
    local prefix = IsInRaid() and "raid" or "party"
    local n = IsInRaid() and GetNumGroupMembers() or (GetNumGroupMembers() - 1)
    for i = 1, n do Roster:FromUnit(prefix .. i) end
end)

-- Keep the roster fresh while logged in (the server throttles requests itself).
local ticker = CreateFrame("Frame")
local acc = 0
ticker:SetScript("OnUpdate", function(_, elapsed)
    acc = acc + elapsed
    if acc >= 120 then
        acc = 0
        if IsInGuild() then Util.RequestGuildRoster() end
    end
end)
