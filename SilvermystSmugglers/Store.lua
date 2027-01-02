-- Silvermyst Smugglers: the records every member's copy shares.
--
-- Each store is a set of records by key. A record has a version (the server
-- time it was last changed) and named fields. When two copies differ, the
-- newer version wins; on a tie the larger text hash wins, so every copy ends
-- up the same whatever order things arrive in. Nothing is ever dropped from a
-- store: a removed record stays as a marker (deleted = 1), or it would come
-- back from the next guildmate who still had it.

local _, ns = ...
local Util = ns.Util

local Store = {}
ns.Store = Store

local FIELD = "\3"
local LINE = "\4" -- a newline inside a field

-- num: a number; max: longest text kept; lines: may hold newlines.
local SCHEMA = {
    locale = {
        { "author", max = 60 }, { "map", num = true }, { "x", num = true }, { "y", num = true },
        { "radius", num = true }, { "icon", max = 80 }, { "name", max = 60 },
        { "desc", max = 300 }, { "editor", max = 60 }, { "deleted", num = true },
    },
    log = {
        { "author", max = 60 }, { "kind", max = 1 }, { "ref", num = true }, { "title", max = 120 },
        { "zone", max = 60 }, { "time", num = true }, { "members", max = 2600 },
        { "detail", max = 600 }, { "done", num = true },
    },
    journal = {
        { "author", max = 60 }, { "title", max = 80 }, { "text", max = 3000, lines = true },
        { "zone", max = 60 }, { "time", num = true }, { "deleted", num = true },
    },
    tx = {
        { "kind", max = 1 }, { "name", max = 60 }, { "amount", num = true },
        { "lo", num = true }, { "hi", num = true }, { "scan", max = 90 }, { "apart", max = 500 },
    },
    bal = { { "money", num = true }, { "by", max = 60 } },
    event = {
        { "author", max = 60 }, { "kind", max = 1 }, { "title", max = 100 }, { "desc", max = 400, lines = true },
        { "icon", max = 80 }, { "time", num = true }, { "deleted", num = true },
    },
    guild = {
        { "author", max = 60 }, { "kind", max = 1 }, { "by", max = 60 }, { "rank", max = 60 },
        { "time", num = true }, { "span", num = true },
    },
    char = { { "author", max = 60 }, { "talents", max = 200 }, { "other", max = 200 }, { "profs", max = 400 } },
    item = {
        { "author", max = 60 }, { "id", num = true }, { "base", max = 80 }, { "name", max = 60 },
        { "story", max = 500, lines = true }, { "time", num = true }, { "deleted", num = true },
    },
    hold = {
        { "owner", max = 60 }, { "guid", max = 60 }, { "open", num = true }, { "how", max = 1 }, { "giver", max = 60 },
        { "sent", num = true }, { "past", max = 600 },
    },
    bio = { { "author", max = 60 }, { "text", max = 1000, lines = true } },
}
Store.SCHEMA = SCHEMA
Store.ORDER = { "locale", "log", "journal", "tx", "bal", "event", "guild", "char", "item", "hold", "bio" }
Store.FIRST = 5 -- how many of them version 2.1 and older know

Store.BUCKETS = 64
local FUTURE = 600 -- a version further ahead of the server's clock than this is refused

local data            -- ns.db.data: [store][key] = record
local meta = {}       -- [store] = { count, sums = {[bucket]}, hash = {[key]} }

---------------------------------------------------------------------------
-- Text form of a record
---------------------------------------------------------------------------

function Store:Encode(store, rec)
    local out = {}
    for i, f in ipairs(SCHEMA[store]) do
        local v = rec[f[1]]
        if f.num then
            out[i] = v and string.format("%.0f", v) or ""
        else
            out[i] = (v or ""):gsub("\n", LINE)
        end
    end
    return table.concat(out, FIELD)
end

function Store:Decode(store, text)
    local parts, rec = Util.Split(text, FIELD), {}
    for i, f in ipairs(SCHEMA[store]) do
        local v = parts[i] or ""
        if f.num then
            v = tonumber(v)
            if v and (v ~= v or math.abs(v) > 1e14) then return nil end
            rec[f[1]] = v
        else
            rec[f[1]] = Util.Clean(v:gsub(LINE, "\n"), f.max, f.lines)
        end
    end
    return rec
end

local function BucketOf(key) return Util.Hash(key) % Store.BUCKETS end
Store.BucketOf = BucketOf

local function RecordHash(store, key, rec)
    return Util.Hash(key .. "@" .. string.format("%.0f", rec.ver) .. "@" .. Store:Encode(store, rec))
end

---------------------------------------------------------------------------
-- Reading and writing
---------------------------------------------------------------------------

local function Index(store, key, rec)
    local m = meta[store]
    local b = BucketOf(key)
    local old = m.hash[key]
    local new = RecordHash(store, key, rec)
    m.sums[b] = ((m.sums[b] or 0) - (old or 0) + new) % 4294967296
    m.hash[key] = new
    if not old then m.count = m.count + 1 end
end

function Store:Load()
    ns.db.data = ns.db.data or {}
    data = ns.db.data
    for _, store in ipairs(self.ORDER) do
        data[store] = data[store] or {}
        meta[store] = { count = 0, sums = {}, hash = {} }
        for key, rec in pairs(data[store]) do Index(store, key, rec) end
    end
end

function Store:Get(store, key) return data[store][key] end
function Store:All(store) return data and data[store] or {} end
function Store:Count(store) return meta[store] and meta[store].count or 0 end
function Store:HashOf(store, key) return meta[store].hash[key] end
function Store:BucketSum(store, bucket) return meta[store].sums[bucket] or 0 end

function Store:Digest(store)
    local parts = {}
    for b = 0, self.BUCKETS - 1 do parts[#parts + 1] = Util.Hex(self:BucketSum(store, b)) end
    return Util.Hash(table.concat(parts))
end

-- Whether (ver, hash) should replace what we hold under key.
function Store:Wants(store, key, ver, hash)
    local mine = data[store][key]
    if not mine then return true end
    if ver ~= mine.ver then return ver > mine.ver end
    return hash > meta[store].hash[key]
end

local seq = 0
function Store:NewKey()
    seq = seq + 1
    return Util.Hex(Util.Hash((Util.Me() or "?") .. Util.Now() .. ":" .. seq .. ":" .. math.random(1, 1e9)))
        .. string.format("%x", Util.Now() % 1048576)
end

-- Saves a record made or changed on this computer and sends it to the guild.
function Store:Put(store, key, rec, quiet)
    local old = data[store][key]
    rec.ver = math.max(Util.Now(), old and old.ver + 1 or 0)
    -- (Through the text form, so what we keep is exactly what others will.)
    local clean = self:Decode(store, self:Encode(store, rec))
    clean.ver = rec.ver
    data[store][key] = clean
    Index(store, key, clean)
    ns:Tell(store, key, clean, false)
    if not quiet then ns.Sync:Share(store, key) end
    return clean
end

-- Checks that only the game's own rules can't: a record that makes no sense
-- would otherwise spread to everyone.
local REQUIRED = {
    locale = { "author", "map", "x", "y", "radius" },
    log = { "author", "kind", "time" },
    journal = { "author", "time" },
    tx = { "kind", "name", "amount", "lo", "hi", "scan" },
    bal = { "money" },
    event = { "author", "kind", "time" },
    guild = { "author", "kind", "time" },
    char = { "author" },
    item = { "author", "id", "name" },
    hold = { "owner", "sent" },
    bio = { "author" },
}
local function Sound(store, rec)
    for _, field in ipairs(REQUIRED[store]) do
        if rec[field] == nil or rec[field] == "" then return false end
    end
    if store == "tx" then return rec.amount > 0 and rec.hi >= rec.lo end
    return true
end

-- A record from another player's copy. True if it was new to us.
function Store:Receive(store, key, ver, text)
    if not SCHEMA[store] or type(key) ~= "string" or not key:find("^[%w%-]+$") or #key > 40 then return false end
    if not ver or ver > Util.Now() + FUTURE then return false end
    local rec = self:Decode(store, text)
    if not rec or not Sound(store, rec) then return false end
    rec.ver = ver
    local old = data[store][key]
    -- (Whose entry it is can't change hands.)
    if old and rec.author and old.author ~= rec.author then return false end
    if not self:Wants(store, key, ver, RecordHash(store, key, rec)) then return false end
    data[store][key] = rec
    Index(store, key, rec)
    ns:Tell(store, key, rec, true, old == nil)
    return true
end
