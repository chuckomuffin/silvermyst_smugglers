-- Silvermyst Smugglers: sending text of any length between copies.
--
-- The game carries addon messages of up to 255 bytes and allows each prefix a
-- burst of 10, then one a second. Longer text is cut into numbered parts and
-- put back together here. Whispers aren't held to that allowance outside
-- instances, so they go faster, though still slowly enough for the server.
-- During a boss fight the game refuses addon messages; they wait.
--
-- A part is: id, part number, part count, each ending in a space, then text.

local _, ns = ...
local Util = ns.Util

local Comm = { PREFIX = "SMSmugglers" }
ns.Comm = Comm

local ROOM = 236          -- text per part, leaving space for the header
local BURST, REFILL = 8, 1
local BYTES_PER_SECOND, BYTES_BURST = 700, 2000
local MAX_PARTS = 80
local STALE = 120         -- seconds before a half-received text is dropped

local queue = {}
local tokens, bytes, pausedUntil = BURST, BYTES_BURST, 0
local clock = 0
local nextID = 0

local OK, THROTTLED, CHANNEL_THROTTLED, LOCKED = 0, 3, 8, 11

-- The result as one of the game's codes; older clients answer true or false.
local function SendPart(item)
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, Comm.PREFIX, item.text, item.channel, item.target)
    if not ok then return 9 end
    if result == nil or result == true then return OK end
    if result == false then return THROTTLED end
    return Util.Plain(result) or OK
end

local pump = CreateFrame("Frame")
pump:Hide()
pump:SetScript("OnUpdate", function(_, elapsed)
    clock = clock + elapsed
    tokens = math.min(BURST, tokens + elapsed * REFILL)
    bytes = math.min(BYTES_BURST, bytes + elapsed * BYTES_PER_SECOND)
    if clock < pausedUntil then return end
    local inInstance = Util.Try(IsInInstance)
    local i = 1
    while queue[i] do
        local item = queue[i]
        local metered = item.channel ~= "WHISPER" or inInstance
        local cost = #item.text + 40
        if bytes < cost then return end
        if metered and tokens < 1 then
            i = i + 1 -- (a whisper behind it can still go)
        else
            local result = SendPart(item)
            if result == THROTTLED or result == CHANNEL_THROTTLED then
                pausedUntil = clock + 1.5
                tokens = 0
                return
            elseif result == LOCKED then
                pausedUntil = clock + 5
                return
            end
            table.remove(queue, i)
            bytes = bytes - cost
            if metered then tokens = tokens - 1 end
            if result ~= OK then Comm:Drop(item.id) i = 1 end
        end
    end
    if #queue == 0 then pump:Hide() end
end)

-- Forgets the rest of a text that can't arrive (they went offline).
function Comm:Drop(id)
    for i = #queue, 1, -1 do
        if queue[i].id == id then table.remove(queue, i) end
    end
end

function Comm:Waiting() return #queue end

function Comm:Send(text, channel, target)
    if not ns:Active() then return end
    nextID = nextID % 9999 + 1
    local parts, from = {}, 1
    while from <= #text do
        local piece = Util.Cut(text:sub(from, from + ROOM), ROOM)
        if piece == "" then piece = text:sub(from, from + ROOM - 1) end
        parts[#parts + 1] = piece
        from = from + #piece
    end
    if #parts > MAX_PARTS then return end
    for i, piece in ipairs(parts) do
        queue[#queue + 1] = {
            id = nextID, channel = channel, target = target,
            text = nextID .. " " .. i .. " " .. #parts .. " " .. piece,
        }
    end
    pump:Show()
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------

local partial = {} -- [sender .. id] = { got, count, total, at }

local function Receive(prefix, text, channel, sender)
    prefix, text, sender = Util.Plain(prefix), Util.Plain(text), Util.Plain(sender)
    if prefix ~= Comm.PREFIX or not text or not sender or not ns:Active() then return end
    local name = Util.Name(sender)
    if name == Util.Me() then return end
    -- (Only the guild's own channel, or a whisper from someone on the roster.)
    if channel ~= "GUILD" and not (channel == "WHISPER" and ns:IsGuildmate(name)) then return end
    local id, part, total, piece = text:match("^(%d+) (%d+) (%d+) (.*)$")
    part, total = tonumber(part), tonumber(total)
    if not part or part < 1 or part > total or total > MAX_PARTS then return end
    if total == 1 then
        ns.Sync:OnText(piece, channel, sender, name)
        return
    end
    local now = Util.Now()
    for key, p in pairs(partial) do
        if now - p.at > STALE then partial[key] = nil end
    end
    local key = name .. " " .. id .. " " .. channel
    local p = partial[key]
    if not p or p.total ~= total then
        p = { got = {}, count = 0, total = total }
        partial[key] = p
    end
    p.at = now
    if p.got[part] then return end
    p.got[part] = piece
    p.count = p.count + 1
    if p.count == total then
        partial[key] = nil
        ns.Sync:OnText(table.concat(p.got), channel, sender, name)
    end
end

ns:On("CHAT_MSG_ADDON", Receive)

ns:Listen("ready", function()
    Util.Try(C_ChatInfo.RegisterAddonMessagePrefix, Comm.PREFIX)
end)
