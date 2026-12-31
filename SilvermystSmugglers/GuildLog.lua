-- Silvermyst Smugglers: the Guild Log, what members did together.
--
-- Whenever two or more members are in a group and one of their copies sees a
-- quest turned in or a dungeon or raid finished, it writes an entry. Several
-- copies see the same event, so the entries are folded together for reading.
-- What the game's own guild log tells (GameLog.lua) is listed among them.

local _, ns = ...
local Util = ns.Util

local Log = {}
ns.Log = Log

local QUEST_WINDOW, RUN_WINDOW = 3600, 7200
local OUTSIDE = 600 -- seconds outside before a run without its last boss counts as over

-- Encounters that end a dungeon, wing or raid, by id where one is known, and
-- by name. One that isn't here is still logged, as you leave.
local FINAL_ID = {
    [3496] = true, [3354] = true, [3482] = true, [3303] = true, -- Thanes, Lordaeron, Excavation, Dalaran
    [3409] = true, [3334] = true, [3502] = true,                -- Alcaz, Blackmaw, Shaper's Terrace
}
local FINAL_NAME = {}
for _, name in ipairs({
    "Mutanus the Devourer", "Edwin VanCleef", "Archmage Arugal", "Bazil Thredd", "Aku'mai", "Mekgineer Thermaplugg",
    "Charlga Razorflank", "Amnennar the Coldbringer", "Archaedas", "Chief Ukorz Sandscalp", "Princess Theradras",
    "Emperor Dagran Thaurissan", "General Drakkisath", "Overlord Wyrmthalak", "King Gordok", "Baron Rivendare",
    "Darkmaster Gandling", "High Inquisitor Whitemane", "Relic Guardian", "Min'loth the Serpent", "Overlord Mugg",
    "Blazeroar", "Varrox Bleakhoof", "Nanaya", "Durgen Dirgehammer", "Sonya Darkhallow", "Onyxia",
}) do FINAL_NAME[name:lower()] = true end

local function Write(kind, ref, title, zone, members, detail, done)
    if not ns:Active() or #members < 2 then return end
    ns.Store:Put("log", ns.Store:NewKey(), {
        author = Util.Me(), kind = kind, ref = ref, title = Util.Clean(title, 120), zone = Util.Clean(zone or "", 60),
        time = Util.Now(), members = table.concat(members, ","), detail = Util.Clean(detail or "", 600),
        done = done and 1 or 0,
    })
end

---------------------------------------------------------------------------
-- Quests
---------------------------------------------------------------------------

local titles = {}

ns:On("QUEST_COMPLETE", function()
    local id, title = Util.Try(GetQuestID), Util.Try(GetTitleText)
    if id and title and title ~= "" then titles[id] = title end
end)

local function QuestTitle(id)
    if titles[id] then return titles[id] end
    local title = C_QuestLog and Util.Try(C_QuestLog.GetTitleForQuestID, id)
    return title and title ~= "" and title or ("Quest " .. id)
end

ns:On("QUEST_TURNED_IN", function(id)
    id = Util.Plain(id)
    if not id then return end
    Write("q", id, QuestTitle(id), Util.Try(GetRealZoneText), ns:GuildGroup())
end)

---------------------------------------------------------------------------
-- Dungeons and raids. The run is saved as it goes (ns.db.run), so a /reload
-- or a disconnect in the middle doesn't lose it.
---------------------------------------------------------------------------

local function Instance()
    local name, kind, _, _, _, _, _, id = Util.Try(GetInstanceInfo)
    if (kind == "party" or kind == "raid") and id then return id, name or "an instance", kind end
end

local function Finish(done)
    local run = ns.db and ns.db.run
    if not run then return end
    if #run.bosses > 0 then
        local members = {}
        for name in pairs(run.members) do members[#members + 1] = name end
        table.sort(members)
        Write(run.kind == "raid" and "r" or "d", run.id, run.name, run.name, members, table.concat(run.bosses, ", "), done)
    end
    run.bosses, run.members = {}, {}
    if not Instance() then ns.db.run = nil end
end

local function Look()
    if not ns:Active() then return end
    local id, name, kind = Instance()
    local run = ns.db.run
    if run and run.id ~= id then
        run.left = run.left or Util.Now()
        if id or Util.Now() - run.left > OUTSIDE then
            Finish(false)
            ns.db.run = nil
        end
    elseif run then
        run.left = nil
    end
    if id and not ns.db.run then
        ns.db.run = { id = id, name = name, kind = kind, bosses = {}, members = {} }
    end
end

ns:On("ENCOUNTER_END", function(id, name, _, _, success)
    id, name, success = Util.Plain(id), Util.Plain(name), Util.Plain(success)
    if success ~= 1 and success ~= true then return end
    Look()
    local run = ns.db and ns.db.run
    local group = ns:GuildGroup()
    if not run or #group < 2 then return end
    table.insert(run.bosses, name or "a boss")
    for _, member in ipairs(group) do run.members[member] = true end
    if FINAL_ID[id] or (name and FINAL_NAME[name:lower()]) then Finish(true) end
end)

-- (The Dungeon Finder's own word that it's done. After the last boss's entry
-- there are no bosses left in the run, so this adds nothing.)
ns:On("LFG_COMPLETION_REWARD", function() Finish(true) end)
ns:On("SCENARIO_COMPLETED", function() if Instance() then Finish(true) end end)
ns:On("PLAYER_ENTERING_WORLD", function() ns:After(2, Look) end)

ns:Listen("ready", function()
    local function Tick()
        Look()
        ns:After(30, Tick)
    end
    Tick()
end)

---------------------------------------------------------------------------
-- Reading: one entry for each thing done
---------------------------------------------------------------------------

local entries

local function Shares(set, names)
    local n = 0
    for _, name in ipairs(names) do
        if set[name] then n = n + 1 end
    end
    return n >= 2
end

-- { kind, title, zone, time, members (sorted), detail, done }, newest first.
function Log:Entries()
    if entries then return entries end
    local recs = {}
    for key, rec in pairs(ns.Store:All("log")) do recs[#recs + 1] = { key = key, rec = rec } end
    table.sort(recs, function(a, b)
        if a.rec.time ~= b.rec.time then return a.rec.time < b.rec.time end
        return a.key < b.key
    end)
    local out, open = {}, {}
    for _, r in ipairs(recs) do
        local rec = r.rec
        local names = Util.Split(rec.members or "", ",")
        local what = rec.kind .. ":" .. (rec.ref or 0)
        local window = rec.kind == "q" and QUEST_WINDOW or RUN_WINDOW
        open[what] = open[what] or {}
        local home
        for _, e in ipairs(open[what]) do
            -- (One copy writes a thing once: a second entry from it is a second time.)
            if rec.time - e.time <= window and not e.authors[rec.author] and Shares(e.set, names) then
                home = e
                break
            end
        end
        if not home then
            home = { key = r.key, kind = rec.kind, title = rec.title, zone = rec.zone, time = rec.time,
                detail = rec.detail or "", set = {}, authors = {} }
            table.insert(open[what], home)
            out[#out + 1] = home
        end
        home.authors[rec.author] = true
        if rec.done == 1 then home.done = true end
        if #(rec.detail or "") > #home.detail then home.detail = rec.detail end
        if home.title:find("^Quest %d+$") then home.title = rec.title end
        for _, name in ipairs(names) do home.set[name] = true end
    end
    for _, e in ipairs(out) do
        e.members = {}
        for name in pairs(e.set) do e.members[#e.members + 1] = name end
        table.sort(e.members)
    end
    for i, g in ipairs(ns.GameLog:Events()) do
        local rec = g.rec
        local e = { key = g.key, kind = "g", what = rec.kind, title = ns.GameLog:Sentence(rec), zone = "", detail = "",
            time = rec.time, rough = rec.span > 0, order = i, set = { [rec.author] = true }, members = { rec.author } }
        if rec.by ~= "" and rec.by ~= rec.author then
            e.set[rec.by] = true
            e.members[2] = rec.by
        end
        out[#out + 1] = e
    end
    table.sort(out, function(a, b)
        if a.time ~= b.time then return a.time > b.time end
        if a.order and b.order then return a.order > b.order end
        return a.key < b.key
    end)
    entries = out
    return out
end

-- want: any of kind ("q", "d", "r"; "g": the game's guild log), member, zone, since (a time), text (part
-- of a title, place, boss or name). Each one narrows the list.
function Log:Filter(want)
    local out, text = {}, want.text and want.text:lower() or ""
    for _, e in ipairs(self:Entries()) do
        local ok = (not want.kind or e.kind == want.kind) and (not want.member or e.set[want.member])
            and (not want.zone or e.zone == want.zone) and (not want.since or e.time >= want.since)
        if ok and text ~= "" then
            local all = table.concat({ e.title, e.zone or "", e.detail, table.concat(e.members, " ") }, " "):lower()
            ok = all:find(text, 1, true) ~= nil
        end
        if ok then out[#out + 1] = e end
    end
    return out
end

-- Everyone and everywhere in the log, for the filters to offer.
function Log:Names()
    local people, places, seen = {}, {}, {}
    for _, e in ipairs(self:Entries()) do
        for _, name in ipairs(e.members) do
            -- (Not everyone who was ever invited: the game's log names many.)
            if not seen["m" .. name] and (e.kind ~= "g" or ns:IsGuildmate(name)) then
                seen["m" .. name] = true
                people[#people + 1] = name
            end
        end
        if e.zone and e.zone ~= "" and not seen["z" .. e.zone] then
            seen["z" .. e.zone] = true
            places[#places + 1] = e.zone
        end
    end
    table.sort(people)
    table.sort(places)
    return people, places
end

function Log:Sentence(e)
    if e.kind == "g" then return e.title end
    local verb = e.kind == "q" and "finished" or e.done and "cleared" or "fought through"
    local what = e.kind == "q" and ("\"" .. e.title .. "\"") or e.title
    return Util.List(e.members) .. " " .. verb .. " " .. what
end

ns:Listen("guild", function() entries = nil end)
ns:Listen("roster", function() entries = nil end)
ns:Listen("log", function(_, rec, remote, isNew)
    entries = nil
    if remote and isNew and ns.db.settings.sayLog and rec.kind ~= "q" and Util.Now() - rec.ver < 60 then
        local inGroup = false
        for _, name in ipairs(Util.Split(rec.members, ",")) do
            if name == Util.Me() then inGroup = true end
        end
        if not inGroup then
            ns:Print(Log:Sentence({ kind = rec.kind, title = rec.title, done = rec.done == 1,
                members = Util.Split(rec.members, ",") }) .. ".")
        end
    end
end)
