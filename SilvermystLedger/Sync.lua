-- Silvermyst Ledger: in-game sync over hidden addon messages.
--
-- Addons can't reach the internet, so everything travels between members'
-- addons while they are online at the same time, and every member keeps a
-- full copy. Data hops from member to member: if Aria plays in the morning
-- and Cobb in the evening, Bram (online for both) carries Aria's data to Cobb.
--
-- Each kind of data is a "store" of records with a key and a version number
-- (see Sync:Register). Members compare what they hold and swap whatever the
-- other side is missing or has older:
--
--   1. On login and every 15 minutes, a member says hello on the guild
--      channel with a digest (a hash) of every key and version it holds.
--   2. Online members whose digest differs whisper back "HA". The first
--      answer wins and the two start a session.
--   3. The greeter whispers its full list of keys and versions ("S").
--   4. The other side whispers the records it has newer ("R"), and asks for
--      the ones the greeter has newer ("Q"), which the greeter then sends.
-- Changes made while online (a respec, a new Banker, a drawn or paid lottery
-- week, a deposit) are also broadcast to the guild at once as "R" records.
--
-- Messages (prefix "SMLedger", fields separated by "^"):
--   H  ^ver ^bankTimes ^digest ^login   hello (GUILD). bankTimes is
--                                       "key=time,..." for bank snapshots held.
--   HA ^digest                          whisper: "my data differs, sync with me"
--   S  ^sid ^seq ^total ^key=ver,...    whisper: key list, in chunks
--   Q  ^key,key,...                     whisper: "send me these records"
--   R  ^key ^ver ^seq ^total ^data      a record, in chunks (GUILD or whisper)
--   M  ^ver ^dataTime ^race ^raceFile ^classFile ^level ^spec ^specPts
--          ^spec2 ^spec2Pts ^profs      a member's own record (GUILD)
--   BI/BR/BD                            guild bank snapshots (see below)
-- Versions in S and R are written in base 36 to save space.
--
-- A member's own record is authoritative: anyone may relay it, but if a
-- relayed copy ever claims to be newer than what the member itself holds,
-- the member's addon re-stamps its record and broadcasts it again.

local ADDON, ns = ...
local Util = ns.Util
local F, L, P = Util.FIELD, Util.LIST, Util.PAIR

local Sync = {}
ns.Sync = Sync

Sync.PREFIX = "SMLedger"
Sync.PROTOCOL = "2"
local MAX_MSG = 250
local SEND_INTERVAL = 1.0  -- seconds between messages; the game throttles bursts
local SELF_COOLDOWN = 60   -- don't rebroadcast our own record more often than this
local RESYNC = 15 * 60     -- seconds between background hellos
local SESSION_TIMEOUT = 120
local FUTURE_SLACK = 300   -- records claiming to be from the future are refused

---------------------------------------------------------------------------
-- Encoding helpers (pure functions, exercised by tests/run.lua)
---------------------------------------------------------------------------

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"

-- Base 36 by hand: tonumber(s, 36) overflows above 2^32 on some clients.
function Sync.B36(n)
    n = math.floor(tonumber(n) or 0)
    if n <= 0 then return "0" end
    local s = ""
    while n > 0 do
        local r = n % 36
        s = string.sub(DIGITS, r + 1, r + 1) .. s
        n = (n - r) / 36
    end
    return s
end

function Sync.N36(s)
    if type(s) ~= "string" or s == "" then return nil end
    local n = 0
    for i = 1, #s do
        local d = string.find(DIGITS, string.sub(s, i, i), 1, true)
        if not d then return nil end
        n = n * 36 + d - 1
    end
    return n
end

-- 32-bit djb2 hash, using only arithmetic (no bit library needed).
function Sync.Hash(str)
    local h = 5381
    for i = 1, #str do
        h = (h * 33 + string.byte(str, i)) % 4294967296
    end
    return h
end

-- Split text into pieces of at most `room` bytes without cutting a
-- multi-byte (UTF-8) character in half.
function Sync.SplitBytes(text, room)
    local out, i = {}, 1
    if text == "" then return { "" } end
    while i <= #text do
        local j = math.min(i + room - 1, #text)
        while j < #text and j > i do
            local b = string.byte(text, j + 1)
            if b < 128 or b >= 192 then break end -- next byte starts a character
            j = j - 1
        end
        out[#out + 1] = string.sub(text, i, j)
        i = j + 1
    end
    return out
end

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
        race = fields[3] or "", raceFile = fields[4] or "", classFile = fields[5] or "",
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

-- True when the game refused the message because we sent too much. Newer
-- clients return a result code (0 = sent), older ones true/false.
local function Refused(r)
    if r == false then return true end
    return type(r) == "number" and r ~= 0
end

local function Pump(_, elapsed)
    sinceLast = sinceLast + elapsed
    if sinceLast < SEND_INTERVAL then return end
    local item = table.remove(queue, 1)
    if not item then
        sendFrame:Hide()
        return
    end
    sinceLast = 0
    local r = Util.SendAddon(Sync.PREFIX, item.msg, item.channel, item.target)
    if Refused(r) and (item.tries or 0) < 3 then
        item.tries = (item.tries or 0) + 1
        table.insert(queue, 1, item)
        sinceLast = -2 -- back off before retrying
    end
end
sendFrame:SetScript("OnUpdate", Pump)
sendFrame:Hide()

function Sync:Send(msg, channel, target, urgent)
    if channel == "GUILD" and not IsInGuild() then return end
    local item = { msg = msg, channel = channel, target = target }
    if urgent then table.insert(queue, 1, item) else queue[#queue + 1] = item end
    sendFrame:Show()
end

function Sync:QueueLength() return #queue end

---------------------------------------------------------------------------
-- Stores
---------------------------------------------------------------------------

-- A store holds one kind of record. `code` is the single character that
-- starts its keys. The store provides:
--   Keys()                -> { [key] = version }   everything it holds
--   Encode(key)           -> data string, or nil
--   Apply(key, ver, data, sender) -> true if anything changed
--   set = true            versions are hashes of a set that merges, rather
--                         than "higher is newer": when they differ both
--                         sides send theirs.
local stores = {}
function Sync:Register(code, store)
    stores[code] = store
end

local function StoreFor(key)
    return stores[string.sub(key or "", 1, 1)]
end

function Sync:Summary()
    local all = {}
    if not ns:Guild() then return all end
    for _, store in pairs(stores) do
        for key, ver in pairs(store.Keys() or {}) do all[key] = ver end
    end
    return all
end

local function SummaryEntries(summary)
    local entries = {}
    for key, ver in pairs(summary) do
        entries[#entries + 1] = key .. "=" .. Sync.B36(ver)
    end
    table.sort(entries)
    return entries
end

function Sync:Digest(summary)
    return Sync.B36(Sync.Hash(table.concat(SummaryEntries(summary or self:Summary()), L)))
end

-- Send one record. `data` replaces the store's own encoding (used to
-- broadcast just the new part of a set, such as one deposit).
function Sync:SendRecord(key, channel, target, data)
    local store = StoreFor(key)
    if not store then return end
    local ver = store.Keys()[key]
    if not ver then return end
    data = data or store.Encode(key)
    if not data then return end
    local head = "R" .. F .. key .. F .. Sync.B36(ver) .. F
    local room = MAX_MSG - #head - 10
    local pieces = Sync.SplitBytes(data, room)
    for i, piece in ipairs(pieces) do
        self:Send(head .. i .. F .. #pieces .. F .. piece, channel, target)
    end
end

function Sync:Broadcast(key, data)
    if ns.db and ns.db.settings.autoSync then self:SendRecord(key, "GUILD", nil, data) end
end

---------------------------------------------------------------------------
-- Members' own records (store "m")
---------------------------------------------------------------------------

local function IsMe(name)
    return string.lower(Util.FullName(name) or "") == string.lower(Util.PlayerFullName() or "")
end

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

-- Fold a member's addon data into our record of them. Returns true on change.
local function MergeMemberData(m, d, ver, force)
    local changed = false
    if force or ver > (m.dataTime or 0) then
        m.spec, m.spec2, m.professions = d.spec, d.spec2, d.professions
        m.dataTime = ver
        m.addonVersion = d.version
        if d.race ~= "" then m.race, m.raceFile = d.race, d.raceFile end
        if d.classFile ~= "" and not m.classFile then m.classFile = d.classFile end
        -- The live roster is more current for level; use this only for
        -- members we haven't seen on our roster yet.
        if d.level and d.level > 0 and not m.rank then m.level = d.level end
        changed = true
    end
    if not m.race and d.race ~= "" then
        m.race, m.raceFile = d.race, d.raceFile
        changed = true
    end
    return changed
end

Sync:Register("m", {
    Keys = function()
        local g = ns:Guild()
        local keys = {}
        for name, m in pairs(g and g.members or {}) do
            if (m.dataTime or 0) > 0 and m.inGuild ~= false then keys["m" .. name] = m.dataTime end
        end
        return keys
    end,
    Encode = function(key)
        local g = ns:Guild()
        local m = g and g.members[string.sub(key, 2)]
        if not m then return nil end
        return Sync:EncodeMember(m) .. F .. Util.Clean(m.addonVersion) .. F .. Sync.B36(m.lastSeen or 0)
    end,
    Apply = function(key, ver, data)
        local name = string.sub(key, 2)
        if ver > Util.Now() + FUTURE_SLACK then return false end
        if IsMe(name) then
            -- Somebody holds a copy of us that claims to be newer than ours
            -- (a clock error or a forgery). Ours wins: re-stamp and resend.
            local me = ns:Member(Util.PlayerFullName(), false)
            if me and ver > (me.dataTime or 0) then
                me.dataTime = math.max(Util.Now(), ver + 1)
                Sync:SendSelf(true)
            end
            return false
        end
        local f = Util.Split(data, F)
        local d = Sync:DecodeMember({ f[10], ver, f[1], f[2], f[3], f[4], f[5], f[6], f[7], f[8], f[9] })
        local m = ns:Member(name, true)
        if not m then return false end
        local changed = MergeMemberData(m, d, ver)
        local seen = Sync.N36(f[11]) or 0
        if seen > (m.lastSeen or 0) and seen <= Util.Now() + FUTURE_SLACK then
            m.lastSeen = seen
            changed = true
        end
        if changed then ns:Changed("roster") end
        return changed
    end,
})

local function HandleMember(sender, fields)
    local d = Sync:DecodeMember(fields)
    if d.dataTime > Util.Now() + FUTURE_SLACK then return end
    local m = ns:Member(sender, true)
    if not m then return end
    -- The member is speaking for itself, so it always wins.
    if d.level and d.level > 0 then m.level = d.level end
    if d.classFile ~= "" then m.classFile = d.classFile end
    if d.dataTime >= (m.dataTime or 0) then MergeMemberData(m, d, d.dataTime, true) end
    m.lastSeen = math.max(m.lastSeen or 0, Util.Now())
    ns:Changed("roster")
end

---------------------------------------------------------------------------
-- Hello and sessions
---------------------------------------------------------------------------

local lastHello = 0
local session          -- { peer, started } while we are syncing with someone
local summaries = {}   -- incoming key lists, by sender .. sid
local records = {}     -- incoming chunked records, by sender .. key .. ver

local function SessionBusy()
    return session and Util.Now() - session.started < SESSION_TIMEOUT
end

function Sync:Hello(force, quiet)
    local g = ns:Guild()
    if not g then return end
    local times = {}
    for key, snap in pairs(g.banks or {}) do
        times[#times + 1] = Util.Clean(key) .. "=" .. (snap.time or 0)
    end
    local bankTimes = table.concat(times, L)
    local tail = F .. self:Digest() .. F .. (quiet and "0" or "1")
    if #bankTimes + #tail + 4 > MAX_MSG then bankTimes = "" end
    lastHello = Util.Now()
    self:Send("H" .. F .. Sync.PROTOCOL .. F .. bankTimes .. tail, "GUILD")
    if not quiet then self:SendSelf(force) end
end

function Sync:SendSummary(target)
    local sid = Sync.B36(math.random(1, 1679615))
    local head = "S" .. F .. sid .. F .. "999" .. F .. "999" .. F
    local chunks = self:ChunkEntries(SummaryEntries(self:Summary()), MAX_MSG - #head)
    for i, payload in ipairs(chunks) do
        self:Send(table.concat({ "S", sid, i, #chunks, payload }, F), "WHISPER", target)
    end
end

local function HandleHello(sender, fields)
    local login = fields[4] ~= "0"
    if login then
        -- Spread replies out so a hello doesn't make the whole guild answer at once.
        ns:After(1 + math.random() * 8, function() Sync:SendSelf(false) end)
    end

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

    local digest = fields[3]
    if digest and digest ~= "" then
        ns:After(1 + math.random() * 5, function()
            if Sync:Digest() ~= digest then Sync:Send("HA" .. F .. Sync:Digest(), "WHISPER", sender) end
        end)
    end
end

local function HandleHelloAnswer(sender)
    -- Only the first answer to our own recent hello starts a session.
    if Util.Now() - lastHello > 60 or SessionBusy() then return end
    session = { peer = sender, started = Util.Now() }
    Sync:SendSummary(sender)
end

-- Compare a peer's key list with ours: send what we have newer, ask for
-- what they have newer.
function Sync:Compare(peer, theirs)
    local mine = self:Summary()
    local want = {}
    for key, ver in pairs(mine) do
        local store = StoreFor(key)
        local tv = theirs[key]
        if store and store.set then
            if tv ~= ver then
                self:SendRecord(key, "WHISPER", peer)
                if tv then want[#want + 1] = key end
            end
        elseif not tv or ver > tv then
            self:SendRecord(key, "WHISPER", peer)
        end
    end
    for key, tv in pairs(theirs) do
        local store = StoreFor(key)
        if store and not store.set and tv > (mine[key] or -1) then want[#want + 1] = key end
        if store and store.set and not mine[key] then want[#want + 1] = key end
    end
    if #want > 0 then
        table.sort(want)
        local head = "Q" .. F
        for _, chunk in ipairs(self:ChunkEntries(want, MAX_MSG - #head)) do
            self:Send(head .. chunk, "WHISPER", peer)
        end
    end
    return want
end

local function HandleSummary(sender, fields)
    local sid, seq, total = fields[1], tonumber(fields[2]), tonumber(fields[3])
    if not sid or not seq or not total or total > 200 then return end
    local id = sender .. "|" .. sid
    local s = summaries[id]
    if not s then
        s = { got = {}, count = 0, t = Util.Now() }
        summaries[id] = s
    end
    if s.got[seq] then return end
    s.got[seq] = fields[4] or ""
    s.count = s.count + 1
    if s.count < total then return end
    summaries[id] = nil
    local theirs = {}
    for i = 1, total do
        for _, kv in ipairs(Util.Split(s.got[i], L)) do
            local key, v = string.match(kv, "^(.+)=(%w+)$")
            local ver = Sync.N36(v)
            if key and ver then theirs[key] = ver end
        end
    end
    Sync:Compare(sender, theirs)
end

local function HandleQuery(sender, fields)
    for _, key in ipairs(Util.Split(fields[1] or "", L)) do
        if key ~= "" then Sync:SendRecord(key, "WHISPER", sender) end
    end
end

local function Forget(t, age)
    local cutoff = Util.Now() - age
    for k, v in pairs(t) do
        if (v.t or 0) < cutoff then t[k] = nil end
    end
end

-- R messages are parsed from the raw text, because record data may itself
-- contain "^".
function Sync:HandleRecord(sender, msg)
    local key, v, seq, total, data = string.match(msg, "^R%^([^%^]+)%^(%w+)%^(%d+)%^(%d+)%^(.*)$")
    local ver = Sync.N36(v)
    seq, total = tonumber(seq), tonumber(total)
    if not key or not ver or not seq or not total or total > 100 or seq > total then return end
    local store = StoreFor(key)
    if not store then return end
    local data_
    if total == 1 then
        data_ = data
    else
        Forget(records, SESSION_TIMEOUT)
        local id = sender .. "|" .. key .. "|" .. v
        local r = records[id]
        if not r then
            r = { got = {}, count = 0, t = Util.Now() }
            records[id] = r
        end
        if r.got[seq] then return end
        r.got[seq] = data
        r.count = r.count + 1
        if r.count < total then return end
        records[id] = nil
        data_ = table.concat(r.got, "", 1, total)
    end
    return store.Apply(key, ver, data_, sender)
end

---------------------------------------------------------------------------
-- Guild bank snapshots
--   BI ^key ^time ^source ^scannedBy ^money ^tabNames  "I have this snapshot"
--   BR ^key ^time                 whisper: "send me that snapshot"
--   BD ^key ^time ^seq ^total ^payload               whisper: snapshot chunk
---------------------------------------------------------------------------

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

local incoming = {}   -- partial bank transfers, keyed by sender .. key .. time
local requested = {}  -- key .. time -> true once we've asked someone for it

local function HandleBankInfo(sender, fields)
    local key, t = fields[1], tonumber(fields[2]) or 0
    if t > Util.Now() + FUTURE_SLACK then return end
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

---------------------------------------------------------------------------
-- Incoming
---------------------------------------------------------------------------

local function IsGuildmate(sender)
    local m = ns:Member(sender, false)
    return m and m.inGuild ~= false
end

function Sync:OnMessage(prefix, msg, channel, sender)
    if prefix ~= Sync.PREFIX or not msg then return end
    sender = Util.FullName(sender)
    if not sender or sender == Util.PlayerFullName() then return end
    if not ns:Guild() then return end
    -- Whispers are only accepted from current guild members.
    if channel ~= "GUILD" and not IsGuildmate(sender) then return end

    local tag = string.match(msg, "^(%u+)")
    if tag == "R" then
        Sync:HandleRecord(sender, msg)
        return
    end
    local fields = Util.Split(msg, F)
    table.remove(fields, 1)

    if tag == "M" and channel == "GUILD" then
        HandleMember(sender, fields)
    elseif tag == "H" and channel == "GUILD" then
        HandleHello(sender, fields)
    elseif tag == "HA" then
        HandleHelloAnswer(sender)
    elseif tag == "S" then
        HandleSummary(sender, fields)
    elseif tag == "Q" then
        HandleQuery(sender, fields)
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

-- Background resync, so data keeps spreading while members stay online.
local function ScheduleResync()
    ns:After(RESYNC + math.random() * 120, function()
        if IsInGuild() and ns.db and ns.db.settings.autoSync and not SessionBusy() then
            Sync:Hello(false, true)
        end
        ScheduleResync()
    end)
end

ns:On("PLAYER_LOGIN", function() ScheduleResync() end)

ns:On("CHAT_MSG_ADDON", function(_, prefix, msg, channel, sender)
    Sync:OnMessage(prefix, msg, channel, sender)
end)
