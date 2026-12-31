-- Silvermyst Smugglers: the guild's members, for the Roster tab.
--
-- The game tells everyone's level, rank and class, and the skill of their two
-- main professions. It doesn't tell talents, nor cooking, fishing and first
-- aid, so each copy of the addon shares those of its own character.

local _, ns = ...
local Util = ns.Util

local Roster = {}
ns.Roster = Roster

local GAP = 120 -- seconds between two shares of our own character (skills go up one by one)

---------------------------------------------------------------------------
-- Our own character
---------------------------------------------------------------------------

-- Lists travel as "Arms=31/Fury=20/Protection=0" and "Mining=225=300/...".
local function Word(text) return (Util.Clean(text or "", 40):gsub("[/=]", " ")) end

-- The points in each talent tree, the way the game's own talent window finds
-- them. group: the first or second talent set. Nil if there's no telling.
local function Talents(group)
    local config = Util.Try(C_SpecializationInfo and C_SpecializationInfo.GetCombatConfigIDForSpecGroup, group)
    if not config or not C_Traits then return nil end
    local info = Util.Try(C_Traits.GetConfigInfo, config)
    local tree = info and info.treeIDs and info.treeIDs[1]
    local shown = tree and Util.Try(C_Traits.GetGroupDisplayInfoByTreeID, tree)
    if not shown or #shown == 0 then return nil end
    local ids, spent, out = {}, {}, {}
    for i, g in ipairs(shown) do ids[i] = g.groupID end
    for _, g in ipairs(Util.Try(C_Traits.GetGroupCurrencyInfo, config, ids) or {}) do
        spent[g.traitNodeGroupID] = g.currencyInfos and g.currencyInfos[1] and g.currencyInfos[1].spent
    end
    for i, g in ipairs(shown) do out[i] = Word(g.displayName) .. "=" .. (tonumber(spent[g.groupID]) or 0) end
    return table.concat(out, "/")
end

local function Professions()
    local out = {}
    local slots = { Util.Try(GetProfessions) }
    for i = 1, 7 do -- (with gaps: an empty slot is nil)
        if slots[i] then
            local name, _, rank, max = Util.Try(GetProfessionInfo, slots[i])
            if name then out[#out + 1] = Word(name) .. "=" .. (tonumber(rank) or 0) .. "=" .. (tonumber(max) or 0) end
        end
    end
    return table.concat(out, "/")
end

function Roster:Describe()
    local active = Util.Try(C_SpecializationInfo and C_SpecializationInfo.GetActiveSpecGroup) or 1
    local profs = Professions()
    return "talents " .. (Talents(active) or "not found") .. "; professions " .. (profs ~= "" and profs or "none")
end

local function Key(name) return "c" .. Util.Hex(Util.Hash(name)) end

local due, sharedAt = false, -GAP
local function Share()
    if due then return end
    due = true
    ns:After(math.max(5, sharedAt + GAP - Util.Now()), function()
        due = false
        local me = Util.Me()
        if not ns:Active() or not me then return end
        local active = Util.Try(C_SpecializationInfo and C_SpecializationInfo.GetActiveSpecGroup) or 1
        local rec = { author = me, talents = Talents(active) or "", other = Talents(active == 1 and 2 or 1) or "", profs = Professions() }
        local old = ns.Store:Get("char", Key(me))
        if rec.talents == "" and rec.profs == "" and not old then return end
        if old and old.talents == rec.talents and old.other == rec.other and old.profs == rec.profs then return end
        sharedAt = Util.Now()
        ns.Store:Put("char", Key(me), rec)
    end)
end

ns:Listen("ready", function() ns:After(20, Share) end)
for _, event in ipairs({ "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED", "TRAIT_CONFIG_UPDATED", "SKILL_LINES_CHANGED",
    "PLAYER_LEVEL_UP" }) do
    ns:On(event, Share)
end

---------------------------------------------------------------------------
-- Everyone
---------------------------------------------------------------------------

-- "A=1=2/B=3=4" -> { { name = "A", rank = 1, max = 2 }, ... }
local function List(text)
    local out = {}
    for _, part in ipairs(Util.Split(text or "", "/")) do
        local name, rank, max = part:match("^([^=]+)=(%d+)=?(%d*)$")
        if name then out[#out + 1] = { name = name, rank = tonumber(rank), max = tonumber(max) } end
    end
    return out
end

-- What the game's guild window knows: [name] = member info.
local function FromClub()
    local out = {}
    local club = C_Club and Util.Try(C_Club.GetGuildClubId)
    for _, id in ipairs(club and Util.Try(C_Club.GetClubMembers, club) or {}) do
        local info = Util.Try(C_Club.GetMemberInfo, club, id)
        local name = info and Util.Name(info.name)
        if name then out[name] = info end
    end
    return out
end

local function Skill(info, i)
    local name = Util.Plain(info["profession" .. i .. "Name"])
    local rank = tonumber((Util.Plain(info["profession" .. i .. "Rank"])))
    return name and name ~= "" and { name = name, rank = rank or 0 } or nil
end

-- { name, level, rank, rankIndex, class, classFile, online, zone, and where
-- known profs, talents and other (lists as above) }, in no order.
function Roster:Members()
    local out, by = {}, {}
    for name, m in pairs(ns:Members()) do
        local copy = { name = name }
        for k, v in pairs(m) do copy[k] = v end
        out[#out + 1], by[name] = copy, copy
    end
    for name, info in pairs(FromClub()) do
        local m = by[name]
        if not m then -- (the plain roster leaves out who is offline, if so set in the guild window)
            local class, file = Util.Try(GetClassInfo, Util.Plain(info.classID))
            m = { name = name, level = tonumber((Util.Plain(info.level))), rank = Util.Plain(info.guildRank),
                rankIndex = (tonumber((Util.Plain(info.guildRankOrder))) or 1) - 1, class = class, classFile = file, online = false }
            out[#out + 1], by[name] = m, m
        end
        m.profs = { Skill(info, 1) }
        m.profs[#m.profs + 1] = Skill(info, 2)
    end
    for _, m in ipairs(out) do
        local rec = ns.Store:Get("char", Key(m.name))
        if rec and rec.author == m.name then
            local fresh = {}
            for _, p in ipairs(m.profs or {}) do fresh[p.name] = p.rank end
            m.profs = List(rec.profs)
            for _, p in ipairs(m.profs) do p.rank = math.max(p.rank, fresh[p.name] or 0) end
            if rec.talents ~= "" then m.talents = List(rec.talents) end
            if rec.other ~= "" then m.other = List(rec.other) end
            m.shared = rec.ver
        end
        m.level = m.level or 0
        m.rank, m.rankIndex, m.class = m.rank or "", m.rankIndex or 99, m.class or ""
    end
    return out
end

-- The first two, which are the main ones for who has both. "Mining 225, Smithing 240"
function Roster:ProfText(m)
    local out = {}
    for i = 1, math.min(2, #(m.profs or {})) do out[i] = m.profs[i].name .. " " .. m.profs[i].rank end
    return table.concat(out, ", ")
end

-- "31/20/0  Arms"
function Roster:TalentText(trees)
    if not trees then return "" end
    local points, top = {}, nil
    for i, t in ipairs(trees) do
        points[i] = t.rank
        if t.rank > 0 and (not top or t.rank > top.rank) then top = t end
    end
    return table.concat(points, "/") .. (top and "  " .. top.name or "")
end
