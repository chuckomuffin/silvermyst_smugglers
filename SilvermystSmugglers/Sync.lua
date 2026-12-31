-- Silvermyst Smugglers: keeping every member's copy the same.
--
-- At login, on joining a group with a guildmate, and every 15 minutes, a copy
-- says hello on the hidden guild channel with one digest per store. Copies
-- that hold the same stay silent. One that differs offers itself, the first
-- offer is taken, and those two trade only what differs, both ways:
--
--   H  digests           guild    hello (names: only these should answer)
--   O                    whisper  "mine differ, sync with me"
--   B  store sums        whisper  the bucket sums of each store
--   V  store buckets..   whisper  key/version/hash of all in the buckets that differ
--   Q  store keys        whisper  "send me these"
--   R  records           whisper  records
--   N  records           guild    something just made or changed
--   U  version           guild    "there is a newer version" (Update.lua)
--
-- After a trade that brought something in, the copy says hello again, so what
-- two members learned reaches the others. A round that brings nothing ends it.

local _, ns = ...
local Util = ns.Util
local Store = ns.Store

local Sync = { PROTOCOL = "1" }
ns.Sync = Sync

local A, B, C = "\1", "\2", "\5" -- message fields, items, parts of an item
local EVERY = 900        -- seconds between hellos
local BATCH = 3500       -- bytes of records in one text
local MAX_ROUNDS = 6     -- hellos in a row that follow from trades
local GROUP_GAP = 60     -- seconds between hellos for joining groups

local partner, partnerAt     -- who we're trading with (as the game wrote the name)
local offered = {}           -- [name] = when we last offered
local rounds, gained, others = 0, 0, false
local lastSync, lastWith, lastGroup

function Sync:Describe()
    return (lastSync and ("last traded " .. (Util.Now() - lastSync) .. " s ago with " .. lastWith) or "no trade yet")
        .. ", " .. ns.Comm:Waiting() .. " messages waiting"
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------

local function Digests()
    local out = {}
    for i = 1, Store.FIRST do out[i] = Util.Hex(Store:Digest(Store.ORDER[i])) end
    return table.concat(out, B)
end

-- Each store added since has a field of its own at the end of the hello. A copy
-- skips those it has never heard of, so it doesn't seem to differ over them.
local LATER = 4 -- the fields before them: protocol, digests, names, version

local function Same(fields)
    if fields[2] ~= Digests() then return false end
    for i = Store.FIRST + 1, #Store.ORDER do
        local theirs = fields[LATER + i - Store.FIRST]
        if theirs and theirs ~= Util.Hex(Store:Digest(Store.ORDER[i])) then return false end
    end
    return true
end

function Sync:Hello(fresh, names)
    if not ns:Active() then return end
    if fresh then rounds = 0 end
    partner = nil
    local out = { "H", self.PROTOCOL, Digests(), names and table.concat(names, B) or "", ns.VERSION }
    for i = Store.FIRST + 1, #Store.ORDER do out[#out + 1] = Util.Hex(Store:Digest(Store.ORDER[i])) end
    ns.Comm:Send(table.concat(out, A), "GUILD")
end

local function Item(store, key)
    local rec = Store:Get(store, key)
    return rec and table.concat({ store, key, string.format("%.0f", rec.ver), Store:Encode(store, rec) }, C)
end

local function SendRecords(tag, items, channel, target)
    local batch, size = {}, 0
    local function Flush()
        if #batch > 0 then ns.Comm:Send(tag .. A .. table.concat(batch, B), channel, target) end
        batch, size = {}, 0
    end
    for _, item in ipairs(items) do
        if size + #item > BATCH then Flush() end
        batch[#batch + 1] = item
        size = size + #item + 1
    end
    Flush()
end

-- Something was just made here: everyone online gets it at once.
function Sync:Share(store, key)
    if ns:Active() then SendRecords("N", { Item(store, key) }, "GUILD") end
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------

local on = {}

function on.H(fields, sender, name)
    ns.Update:Heard(fields[4], name)
    if fields[1] ~= Sync.PROTOCOL then return end
    if Same(fields) then return end
    local delay = 0.5 + math.random() * 5
    if fields[3] and fields[3] ~= "" then
        local mine = false
        for _, wanted in ipairs(Util.Split(fields[3], B)) do
            if wanted == Util.Me() then mine = true end
        end
        if not mine then return end
        delay = 0.2
    end
    local now = Util.Now()
    if offered[name] and now - offered[name] < 5 then return end
    offered[name] = now
    ns:After(delay, function() ns.Comm:Send("O" .. A .. Sync.PROTOCOL, "WHISPER", sender) end)
end

function on.O(fields, sender, name)
    if fields[1] ~= Sync.PROTOCOL then return end
    if partner and Util.Now() - partnerAt < 60 then others = true return end -- (one at a time)
    partner, partnerAt, gained, others = sender, Util.Now(), 0, false
    lastWith = name
    local out = {}
    for _, store in ipairs(Store.ORDER) do
        local sums = {}
        for b = 0, Store.BUCKETS - 1 do sums[#sums + 1] = Util.Hex(Store:BucketSum(store, b)) end
        out[#out + 1] = store .. C .. table.concat(sums)
    end
    ns.Comm:Send("B" .. A .. table.concat(out, B), "WHISPER", sender)
    Sync:WatchForEnd()
end

function on.B(fields, sender)
    for _, item in ipairs(Util.Split(fields[1] or "", B)) do
        local store, sums = item:match("^(%w+)" .. C .. "(%x*)$")
        if store and Store.SCHEMA[store] and #sums == Store.BUCKETS * 8 then
            local buckets, wanted = {}, {}
            for b = 0, Store.BUCKETS - 1 do
                if sums:sub(b * 8 + 1, b * 8 + 8) ~= Util.Hex(Store:BucketSum(store, b)) then
                    buckets[#buckets + 1], wanted[b] = b, true
                end
            end
            if #buckets > 0 then
                local by = {}
                for key, rec in pairs(Store:All(store)) do
                    local b = Store.BucketOf(key)
                    if wanted[b] then
                        by[b] = by[b] or {}
                        table.insert(by[b], key .. C .. string.format("%.0f", rec.ver) .. C .. Util.Hex(Store:HashOf(store, key)))
                    end
                end
                -- (Each text lists whole buckets, so it stands on its own.)
                local head, list, size = {}, {}, 0
                local function Flush()
                    if #head == 0 then return end
                    ns.Comm:Send(table.concat({ "V", store, table.concat(head, B), table.concat(list, B) }, A), "WHISPER", sender)
                    head, list, size = {}, {}, 0
                end
                for _, b in ipairs(buckets) do
                    head[#head + 1] = tostring(b)
                    for _, entry in ipairs(by[b] or {}) do
                        list[#list + 1] = entry
                        size = size + #entry + 1
                    end
                    if size > BATCH then Flush() end
                end
                Flush()
            end
        end
    end
end

function on.V(fields, sender)
    local store = fields[1]
    if not Store.SCHEMA[store] then return end
    if sender == partner then partnerAt = Util.Now() end
    local theirs, ask, give = {}, {}, {}
    for _, entry in ipairs(Util.Split(fields[3] or "", B)) do
        local key, ver, hash = entry:match("^([%w%-]+)" .. C .. "(%d+)" .. C .. "(%x+)$")
        if key then
            theirs[key] = { ver = tonumber(ver), hash = tonumber(hash, 16) }
            if Store:Wants(store, key, tonumber(ver), tonumber(hash, 16)) then ask[#ask + 1] = key end
        end
    end
    local covered = {}
    for _, b in ipairs(Util.Split(fields[2] or "", B)) do covered[tonumber(b) or -1] = true end
    for key, rec in pairs(Store:All(store)) do
        if covered[Store.BucketOf(key)] then
            local t = theirs[key]
            if not t or rec.ver > t.ver or (rec.ver == t.ver and Store:HashOf(store, key) > t.hash) then
                give[#give + 1] = Item(store, key)
            end
        end
    end
    if #ask > 0 then
        for from = 1, #ask, 150 do
            ns.Comm:Send(table.concat({ "Q", store, table.concat(ask, B, from, math.min(#ask, from + 149)) }, A), "WHISPER", sender)
        end
    end
    SendRecords("R", give, "WHISPER", sender)
end

function on.Q(fields, sender)
    local store, items = fields[1], {}
    if not Store.SCHEMA[store] then return end
    for _, key in ipairs(Util.Split(fields[2] or "", B)) do
        items[#items + 1] = Item(store, key)
    end
    SendRecords("R", items, "WHISPER", sender)
end

local function TakeRecords(text)
    local new = 0
    for _, item in ipairs(Util.Split(text or "", B)) do
        local store, key, ver, body = item:match("^(%w+)" .. C .. "([%w%-]+)" .. C .. "(%d+)" .. C .. "(.*)$")
        if store and Store:Receive(store, key, tonumber(ver), body) then new = new + 1 end
    end
    return new
end

function on.R(fields, sender)
    local new = TakeRecords(fields[1])
    if sender == partner then
        partnerAt = Util.Now()
        gained = gained + new
    end
    lastSync, lastWith = Util.Now(), Util.Name(sender)
end

function on.N(fields) TakeRecords(fields[1]) end

function on.U(fields, _, name) ns.Update:Heard(fields[1], name, true) end

function Sync:OnText(text, channel, sender, name)
    local fields = Util.Split(text, A)
    local tag = table.remove(fields, 1)
    if not on[tag] then return end
    -- (Only hellos and news travel on the guild channel; the rest is between two.)
    if (channel == "GUILD") ~= (tag == "H" or tag == "N" or tag == "U") then return end
    on[tag](fields, sender, name)
end

-- A trade is over once nothing has come for a while. If it brought something
-- in, or another copy still differs, one more hello finds the next partner.
function Sync:WatchForEnd()
    local who = partner
    ns:After(10, function()
        if partner ~= who then return end
        if Util.Now() - partnerAt < 10 or ns.Comm:Waiting() > 0 then
            Sync:WatchForEnd()
            return
        end
        partner = nil
        lastSync = Util.Now()
        rounds = rounds + 1
        if (gained > 0 or others) and rounds < MAX_ROUNDS then Sync:Hello(false) end
    end)
end

---------------------------------------------------------------------------
-- When
---------------------------------------------------------------------------

ns:Listen("ready", function()
    ns:After(6 + math.random() * 4, function() Sync:Hello(true) end)
    local function Again()
        ns:After(EVERY + math.random() * 60, function()
            Sync:Hello(true)
            Again()
        end)
    end
    Again()
end)

-- Joining a group with guildmates: sync with them, ahead of anyone else.
ns:Listen("group", function()
    local now = Util.Now()
    if lastGroup and now - lastGroup < GROUP_GAP then return end
    lastGroup = now
    ns:After(3, function()
        local names = {}
        for _, name in ipairs(ns:GuildGroup()) do
            if name ~= Util.Me() then names[#names + 1] = name end
        end
        if #names > 0 then Sync:Hello(true, names) end
    end)
end)
