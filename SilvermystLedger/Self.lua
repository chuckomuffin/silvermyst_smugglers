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

function Self:ReadSpecs()
    local active = GetActiveTalentGroup and GetActiveTalentGroup(false, false) or 1
    local numGroups = GetNumTalentGroups and GetNumTalentGroups(false, false) or 1
    local primary = self:ReadSpec(active)
    local secondary
    if numGroups and numGroups > 1 then
        secondary = self:ReadSpec(active == 1 and 2 or 1)
    end
    return primary, secondary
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
}) do
    -- Some of these events do not exist on every client branch.
    pcall(ns.On, ns, ev, Soon)
end
