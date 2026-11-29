-- Silvermyst Ledger: addon-to-addon sync over the guild channel.
--
-- The game API only exposes another player's spec and professions while
-- inspecting them up close, so each member's copy of the addon reports its
-- own character and the rest of the guild stores it.
--
-- Messages (prefix "SMLedger", fields separated by "^"):
--   H  ^ver ^bankTimes            hello: "please send your data". bankTimes is
--                                 "key=time,key=time" for banks we already have.
--   M  ^ver ^dataTime ^race ^raceFile ^classFile ^level ^spec ^specPts
--          ^spec2 ^spec2Pts ^profs                    a member's own record.
--   BI ^key ^time ^source ^scannedBy ^money ^tabNames  "I have this bank snapshot".
--   BR ^key ^time                 whisper: "send me that snapshot".
--   BD ^key ^time ^seq ^total ^payload               whisper: snapshot chunk.
--
-- Members can only report their own character (M is keyed by the sender), so
-- nobody can overwrite somebody else's spec or professions.

local ADDON, ns = ...
local Util = ns.Util
local F, L, P = Util.FIELD, Util.LIST, Util.PAIR

local Sync = {}
ns.Sync = Sync

Sync.PREFIX = "SMLedger"
Sync.PROTOCOL = "1"
local MAX_MSG = 250
local SEND_INTERVAL = 1.0 -- seconds between messages; the server throttles bursts
local SELF_COOLDOWN = 60  -- don't rebroadcast our own record more often than this

---------------------------------------------------------------------------
-- Encoding (pure functions, also exercised by tests/sync_test.lua)
---------------------------------------------------------------------------

function Sync:EncodeProfessions(list)
    local parts = {}
    for _, p in ipairs(list or {}) do
        parts[#parts + 1] = Util.Clean(p.name) .. P .. (tonumber(p.rank) or 0) .. P .. (tonumber(p.max) or 0)
    end
    return table.concat(parts, L)
end

function Sync:DecodeProfessions(str)
    local out = {}
    if not str or str == "" then return out end
    for _, entry in ipairs(Util.Split(str, L)) do
        local bits = Util.Split(entry, P)
        if bits[1] and bits[1] ~= "" then
            out[#out + 1] = { name = bits[1], rank = tonumber(bits[2]) or 0, max = tonumber(bits[3]) or 0 }
        end
    end
    return out
end

-- The record body, without dataTime, so it can also be used to detect changes.
function Sync:EncodeMember(m)
    if not m then return nil end
    return table.concat({
        Util.Clean(m.race), Util.Clean(m.raceFile), Util.Clean(m.classFile),
        tostring(tonumber(m.level) or 0),
        Util.Clean(m.spec and m.spec.name), Util.Clean(m.spec and m.spec.points),
        Util.Clean(m.spec2 and m.spec2.name), Util.Clean(m.spec2 and m.spec2.points),
        self:EncodeProfessions(m.professions),
    }, F)
end

function Sync:BuildMemberMessage(m)
    local msg = "M" .. F .. Sync.PROTOCOL .. F .. tostring(m.dataTime or 0) .. F .. self:EncodeMember(m)
    if #msg > MAX_MSG then msg = string.sub(msg, 1, MAX_MSG) end
    return msg
end

-- Parse an M message's fields (after the "M" tag) into a record table.
function Sync:DecodeMember(fields)
    local d = {
        version = fields[1], dataTime = tonumber(fields[2]) or 0,
        race = fields[3], raceFile = fields[4], classFile = fields[5],
        level = tonumber(fields[6]),
        professions = self:DecodeProfessions(fields[11]),
    }
    if fields[7] and fields[7] ~= "" then d.spec = { name = fields[7], points = fields[8] or "" } end
    if fields[9] and fields[9] ~= "" then d.spec2 = { name = fields[9], points = fields[10] or "" } end
    return d
end

-- Bank snapshot items -> list of "tab.itemID:count" entries.
function Sync:EncodeBankEntries(snap)
    local entries = {}
    for t, tab in pairs(snap.tabs or {}) do
        for id, count in pairs(tab.items or {}) do
            entries[#entries + 1] = t .. "." .. id .. P .. count
        end
    end
    table.sort(entries)
    return entries
end

-- Pack entries into payload chunks that fit in one message alongside the header.
function Sync:ChunkEntries(entries, room)
    local chunks, cur = {}, {}
    local len = 0
    for _, e in ipairs(entries) do
        if len + #e + 1 > room and #cur > 0 then
            chunks[#chunks + 1] = table.concat(cur, L)
            cur, len = {}, 0
        end
        cur[#cur + 1] = e
        len = len + #e + 1
    end
    if #cur > 0 or #chunks == 0 then chunks[#chunks + 1] = table.concat(cur, L) end
    return chunks
end

function Sync:ApplyBankPayload(snap, payload)
    if not payload or payload == "" then return end
    for _, e in ipairs(Util.Split(payload, L)) do
        local t, id, count = string.match(e, "^(%d+)%.(%d+):(%d+)$")
        if t then
            t, id, count = tonumber(t), tonumber(id), tonumber(count)
            snap.tabs[t] = snap.tabs[t] or { items = {} }
            snap.tabs[t].items[id] = (snap.tabs[t].items[id] or 0) + count
        end
    end
end

function Sync:EncodeTabNames(snap)
    local names = {}
    local maxTab = 0
    for t in pairs(snap.tabs or {}) do if t > maxTab then maxTab = t end end
    for t = 1, maxTab do
        local tab = snap.tabs[t]
        names[t] = string.sub(Util.Clean(tab and tab.name or ""), 1, 20)
    end
    return table.concat(names, L)
end

---------------------------------------------------------------------------
-- Send queue
---------------------------------------------------------------------------

local queue = {}
local sendFrame = CreateFrame("Frame")
local sinceLast = SEND_INTERVAL

local function Pump(_, elapsed)
    sinceLast = sinceLast + elapsed
    if sinceLast < SEND_INTERVAL then return end
    local item = table.remove(queue, 1)
    if not item then
        sendFrame:Hide()
        return
    end
    sinceLast = 0
    Util.SendAddon(Sync.PREFIX, item.msg, item.channel, item.target)
end
sendFrame:SetScript("OnUpdate", Pump)
sendFrame:Hide()

function Sync:Send(msg, channel, target, urgent)
    if channel == "GUILD" and not IsInGuild() then return end
    local item = { msg = msg, channel = channel, target = target }
    if urgent then table.insert(queue, 1, item) else queue[#queue + 1] = item end
    sendFrame:Show()
end

---------------------------------------------------------------------------
-- Outgoing
---------------------------------------------------------------------------

local lastSelfSent = 0
local selfQueued = false

function Sync:SendSelf(force)
    local m = ns:Member(Util.PlayerFullName(), false)
    if not m then return end
    local now = Util.Now()
    if not force and now - lastSelfSent < SELF_COOLDOWN then
        -- Try again once the cooldown passes, so changes are never lost.
        if not selfQueued then
            selfQueued = true
            ns:After(SELF_COOLDOWN - (now - lastSelfSent) + 1, function()
                selfQueued = false
                Sync:SendSelf(false)
            end)
        end
        return
    end
    lastSelfSent = now
    self:Send(self:BuildMemberMessage(m), "GUILD", nil, true)
end

function Sync:QueueSelf()
    if ns.db and ns.db.settings.autoSync then self:SendSelf(false) end
end

function Sync:Hello(force)
    local g = ns:Guild()
    if not g then return end
    local times = {}
    for key, snap in pairs(g.banks or {}) do
        times[#times + 1] = Util.Clean(key) .. "=" .. (snap.time or 0)
    end
    self:Send("H" .. F .. Sync.PROTOCOL .. F .. table.concat(times, L), "GUILD")
    self:SendSelf(force)
end

function Sync:AnnounceBank(key, channel, target)
    local g = ns:Guild()
    local snap = g and g.banks and g.banks[key]
    if not snap then return end
    local msg = table.concat({
        "BI", Util.Clean(key), snap.time or 0, snap.source or "", Util.Clean(snap.scannedBy),
        snap.money or 0, self:EncodeTabNames(snap),
    }, F)
    if #msg > MAX_MSG then msg = string.sub(msg, 1, MAX_MSG) end
    self:Send(msg, channel or "GUILD", target)
end

function Sync:SendBank(key, target)
    local g = ns:Guild()
    local snap = g and g.banks and g.banks[key]
    if not snap then return end
    local header = "BD" .. F .. Util.Clean(key) .. F .. (snap.time or 0) .. F .. "999" .. F .. "999" .. F
    local chunks = self:ChunkEntries(self:EncodeBankEntries(snap), MAX_MSG - #header)
    for i, payload in ipairs(chunks) do
        self:Send(table.concat({ "BD", Util.Clean(key), snap.time or 0, i, #chunks, payload }, F), "WHISPER", target)
    end
end

---------------------------------------------------------------------------
-- Incoming
---------------------------------------------------------------------------

-- Other modules (the lottery) handle their own message tags.
local listeners = {}
function Sync:Listen(tag, fn)
    listeners[tag] = listeners[tag] or {}
    table.insert(listeners[tag], fn)
end

local incoming = {}   -- partial bank transfers, keyed by sender .. key .. time
local requested = {}  -- key .. time -> true once we've asked someone for it

local function IsGuildmate(sender)
    local m = ns:Member(sender, false)
    return m and m.inGuild ~= false
end

local function HandleMember(sender, fields)
    local d = Sync:DecodeMember(fields)
    local m = ns:Member(sender, true)
    if (m.dataTime or 0) > d.dataTime then return end
    if d.race ~= "" then m.race, m.raceFile = d.race, d.raceFile end
    if d.classFile ~= "" then m.classFile = d.classFile end
    if d.level and d.level > 0 then m.level = d.level end
    m.spec = d.spec
    m.spec2 = d.spec2
    m.professions = d.professions
    m.dataTime = d.dataTime
    m.addonVersion = d.version
    ns:Changed("roster")
end

local function HandleHello(sender, fields)
    -- Spread replies out so a hello doesn't make the whole guild answer at once.
    ns:After(1 + math.random() * 8, function() Sync:SendSelf(false) end)

    local theirs = {}
    for _, kv in ipairs(Util.Split(fields[2] or "", L)) do
        local k, t = string.match(kv, "^(.-)=(%d+)$")
        if k then theirs[k] = tonumber(t) end
    end
    local g = ns:Guild()
    for key, snap in pairs(g and g.banks or {}) do
        if (snap.time or 0) > (theirs[Util.Clean(key)] or 0) then
            ns:After(2 + math.random() * 8, function() Sync:AnnounceBank(key, "WHISPER", sender) end)
        end
    end
end

local function HandleBankInfo(sender, fields)
    local key, t = fields[1], tonumber(fields[2]) or 0
    local g = ns:Guild()
    g.banks = g.banks or {}
    local mine = g.banks[key]
    if mine and (mine.time or 0) >= t then return end
    local id = key .. "@" .. t
    if requested[id] then return end
    requested[id] = true
    incoming[sender .. "|" .. id] = {
        key = key, time = t, source = fields[3], scannedBy = fields[4],
        money = tonumber(fields[5]) or 0, tabNames = Util.Split(fields[6] or "", L),
        got = {}, count = 0,
    }
    Sync:Send("BR" .. F .. key .. F .. t, "WHISPER", sender, true)
    -- Allow asking someone else if this transfer never finishes.
    ns:After(120, function() requested[id] = nil end)
end

local function HandleBankRequest(sender, fields)
    local g = ns:Guild()
    local snap = g and g.banks and g.banks[fields[1]]
    if snap and tostring(snap.time) == fields[2] then Sync:SendBank(fields[1], sender) end
end

local function HandleBankData(sender, fields)
    local key, t = fields[1], tonumber(fields[2]) or 0
    local seq, total = tonumber(fields[3]), tonumber(fields[4])
    local tr = incoming[sender .. "|" .. key .. "@" .. t]
    if not tr or not seq or not total or tr.got[seq] then return end
    tr.got[seq] = fields[5] or ""
    tr.count = tr.count + 1
    if tr.count < total then return end

    local snap = {
        time = tr.time, source = tr.source, scannedBy = tr.scannedBy, money = tr.money,
        receivedFrom = sender, tabs = {},
    }
    for i = 1, total do Sync:ApplyBankPayload(snap, tr.got[i]) end
    for i, name in ipairs(tr.tabNames) do
        snap.tabs[i] = snap.tabs[i] or { items = {} }
        if name ~= "" then snap.tabs[i].name = name end
    end
    incoming[sender .. "|" .. key .. "@" .. t] = nil
    local g = ns:Guild()
    g.banks = g.banks or {}
    local mine = g.banks[key]
    if not mine or (mine.time or 0) < snap.time then
        g.banks[key] = snap
        ns:Changed("bank")
    end
end

function Sync:OnMessage(prefix, msg, channel, sender)
    if prefix ~= Sync.PREFIX or not msg then return end
    sender = Util.FullName(sender)
    if not sender or sender == Util.PlayerFullName() then return end
    if not ns:Guild() then return end
    local fields = Util.Split(msg, F)
    local tag = table.remove(fields, 1)

    if listeners[tag] and (channel == "GUILD" or IsGuildmate(sender)) then
        for _, fn in ipairs(listeners[tag]) do fn(sender, fields, channel) end
    end

    if tag == "M" and channel == "GUILD" then
        HandleMember(sender, fields)
    elseif tag == "H" and channel == "GUILD" then
        HandleHello(sender, fields)
    elseif not IsGuildmate(sender) then
        return -- bank data is only accepted from current guild members
    elseif tag == "BI" then
        HandleBankInfo(sender, fields)
    elseif tag == "BR" then
        HandleBankRequest(sender, fields)
    elseif tag == "BD" then
        HandleBankData(sender, fields)
    end
end

function Sync:Init()
    Util.RegisterPrefix(Sync.PREFIX)
end

ns:On("CHAT_MSG_ADDON", function(_, prefix, msg, channel, sender)
    Sync:OnMessage(prefix, msg, channel, sender)
end)
