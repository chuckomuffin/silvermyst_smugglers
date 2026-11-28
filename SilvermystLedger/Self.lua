-- Silvermyst Ledger: reads the logged-in character's own race, spec and
-- professions. Other members' spec and professions are not exposed by the
-- game API, so each member's copy of the addon reports its own and shares it
-- over the guild addon channel (see Sync.lua).

local ADDON, ns = ...
local Util = ns.Util

local Self = {}
ns.Self = Self

-- Profession names used as a fallback on clients without GetProfessions().
local KNOWN_PROFESSIONS = {
    ["Alchemy"] = true, ["Blacksmithing"] = true, ["Enchanting"] = true,
    ["Engineering"] = true, ["Herbalism"] = true, ["Leatherworking"] = true,
    ["Mining"] = true, ["Skinning"] = true, ["Tailoring"] = true,
    ["Jewelcrafting"] = true, ["Inscription"] = true,
    ["Cooking"] = true, ["First Aid"] = true, ["Fishing"] = true,
}

-- GetTalentTabInfo returns different shapes on different client branches:
--   old:    name, icon, pointsSpent, background
--   modern: id, name, description, icon, pointsSpent, background, ...
local function TabInfo(tab, group)
    local r = { GetTalentTabInfo(tab, false, false, group) }
    if type(r[1]) == "number" and type(r[2]) == "string" then
        return r[2], tonumber(r[5]) or 0
    end
    return r[1], tonumber(r[3]) or 0
end

-- Returns { name = "Fury", points = "8/31/12" } for a talent group.
function Self:ReadSpec(group)
    if not GetNumTalentTabs then return nil end
    local numTabs = GetNumTalentTabs(false, false) or 0
    if numTabs == 0 then return nil end
    local bestName, bestPts, total = nil, -1, 0
    local pts = {}
    for tab = 1, numTabs do
        local name, spent = TabInfo(tab, group)
        pts[#pts + 1] = tostring(spent or 0)
        total = total + (spent or 0)
        if spent and spent > bestPts then
            bestName, bestPts = name, spent
        end
    end
    if total == 0 then bestName = "None" end
    return { name = Util.Clean(bestName or "?"), points = table.concat(pts, "/") }
end

-- Spec-based clients (one chosen specialization per talent group).
local function SpecByID(group)
    if not GetSpecialization or not GetSpecializationInfo then return nil end
    local idx = GetSpecialization(false, false, group)
    if not idx or idx == 0 then return nil end
    local _, name = GetSpecializationInfo(idx, false, false, nil, nil, group)
    if not name or name == "" then return nil end
    return { name = Util.Clean(name), points = "" }
end

function Self:ReadSpecs()
    local active = (GetActiveTalentGroup and GetActiveTalentGroup(false, false))
        or (GetActiveSpecGroup and GetActiveSpecGroup(false, false)) or 1
    local numGroups = (GetNumTalentGroups and GetNumTalentGroups(false, false))
        or (GetNumSpecGroups and GetNumSpecGroups(false, false)) or 1
    local other = active == 1 and 2 or 1

    local primary = self:ReadSpec(active)
    local secondary = (numGroups or 1) > 1 and self:ReadSpec(other) or nil
    -- A tree with no points tells us nothing; try the specialization API.
    if not primary or primary.name == "None" then
        primary = SpecByID(active) or primary
        if numGroups and numGroups > 1 then secondary = SpecByID(other) or secondary end
    end
    return primary, secondary
end

-- Print what the talent and name APIs return on this client, so problems on
-- a new client (such as WoW Forever) can be diagnosed from one paste.
function Self:Debug()
    local function show(label, ...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        print("  " .. label .. ": " .. table.concat(parts, ", "))
    end
    local function exists(name) return _G[name] ~= nil and "yes" or "no" end
    Util.Print("debug v" .. ns.VERSION)
    if GetBuildInfo then show("build", GetBuildInfo()) end
    show("UnitFullName", UnitFullName and UnitFullName("player"))
    show("GetNormalizedRealmName", GetNormalizedRealmName and GetNormalizedRealmName())
    show("GetRealmName", GetRealmName and GetRealmName())
    show("stored as", Util.PlayerFullName())
    show("GetNumTalentTabs exists", exists("GetNumTalentTabs"))
    if GetNumTalentTabs then show("GetNumTalentTabs()", GetNumTalentTabs()) end
    if GetTalentTabInfo then
        for t = 1, 3 do show("GetTalentTabInfo(" .. t .. ")", GetTalentTabInfo(t)) end
    end
    show("GetActiveTalentGroup", GetActiveTalentGroup and GetActiveTalentGroup())
    show("GetNumTalentGroups", GetNumTalentGroups and GetNumTalentGroups())
    show("GetSpecialization", GetSpecialization and GetSpecialization())
    if GetSpecialization and GetSpecializationInfo and GetSpecialization() then
        show("GetSpecializationInfo", GetSpecializationInfo(GetSpecialization()))
    end
    show("C_SpecializationInfo", exists("C_SpecializationInfo"))
    show("C_ClassTalents", exists("C_ClassTalents"))
    show("C_Traits", exists("C_Traits"))
    show("GetProfessions", exists("GetProfessions"))
    local spec, spec2 = self:ReadSpecs()
    show("spec read", spec and spec.name, spec and spec.points, spec2 and spec2.name)
end

function Self:ReadProfessions()
    local list = {}
    if GetProfessions and GetProfessionInfo then
        local indexes = { GetProfessions() }
        for i = 1, 6 do
            local idx = indexes[i]
            if idx then
                local name, _, rank, max = GetProfessionInfo(idx)
                if name then
                    list[#list + 1] = { name = Util.Clean(name), rank = rank or 0, max = max or 0 }
                end
            end
        end
        return list
    end

    if not GetNumSkillLines then return list end
    local header
    for i = 1, GetNumSkillLines() do
        local name, isHeader, _, rank, _, _, max = GetSkillLineInfo(i)
        if isHeader then
            header = name or ""
        elseif name then
            local underProfHeader = header and (string.find(header, "Profession") or string.find(header, "Secondary"))
            if KNOWN_PROFESSIONS[name] or underProfHeader then
                list[#list + 1] = { name = Util.Clean(name), rank = rank or 0, max = max or 0 }
            end
        end
    end
    return list
end

-- Refresh the player's own record and broadcast it if anything changed.
function Self:Update()
    if not IsInGuild() then return end
    local full = Util.PlayerFullName()
    local m = ns:Member(full, true)
    if not m then return end

    local _, raceFile = UnitRace("player")
    local race = UnitRace("player")
    local className, classFile = UnitClass("player")
    local spec, spec2 = self:ReadSpecs()

    local before = ns.Sync and ns.Sync:EncodeMember(m) or nil

    m.race = Util.Clean(race)
    m.raceFile = raceFile
    m.class = className
    m.classFile = classFile
    m.level = UnitLevel("player")
    m.spec = spec
    m.spec2 = spec2
    m.professions = self:ReadProfessions()
    m.addonVersion = ns.VERSION
    m.inGuild = true

    local after = ns.Sync and ns.Sync:EncodeMember(m) or nil
    if before ~= after then
        m.dataTime = Util.Now()
        if ns.Sync then ns.Sync:QueueSelf() end
    end
    m.dataTime = m.dataTime or Util.Now()
    ns:Changed("roster")

    -- Talent data can arrive a little after login; try again a few times.
    if not spec and (self.specRetries or 0) < 6 then
        self.specRetries = (self.specRetries or 0) + 1
        ns:After(10 * self.specRetries, function() Self:Update() end)
    end
end

local pending = false
local function Soon()
    if pending then return end
    pending = true
    ns:After(2, function()
        pending = false
        Self:Update()
    end)
end

for _, ev in ipairs({
    "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED",
    "SKILL_LINES_CHANGED", "PLAYER_LEVEL_UP", "TRADE_SKILL_SHOW", "PLAYER_GUILD_UPDATE",
    "PLAYER_SPECIALIZATION_CHANGED", "SPELLS_CHANGED", "TRAIT_CONFIG_UPDATED",
}) do
    -- Some of these events do not exist on every client branch.
    pcall(ns.On, ns, ev, Soon)
end
