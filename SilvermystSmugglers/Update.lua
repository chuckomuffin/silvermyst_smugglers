-- Silvermyst Smugglers: noticing that a newer version is about.
--
-- Addons can't look anything up online, but every hello (Sync.lua) says which
-- version it comes from. Hearing a newer one, we tell the player. Hearing an
-- older one, one of the copies that are ahead says so on the guild channel,
-- so nobody has to wait for the next hello.

local _, ns = ...
local Util = ns.Util

local Update = { URL = "https://github.com/chuckomuffin/silvermyst_smugglers/tree/main" }
ns.Update = Update

local QUIET = 60 -- seconds after one copy has spoken up before another does
local spokenAt, waiting, told = -QUIET, false, nil

local function Number(version)
    if type(version) ~= "string" then return nil end
    local a, b, c = version:match("^(%d%d?%d?)%.(%d%d?%d?)%.(%d%d?%d?)$")
    return a and tonumber(a) * 1000000 + tonumber(b) * 1000 + tonumber(c)
end

function Update:IsNewer(version, than)
    local a, b = Number(version), Number(than)
    return a ~= nil and b ~= nil and a > b
end

-- The newest version known to be about, if it's newer than this one.
function Update:Available()
    local newest = ns.db and ns.db.newest
    return self:IsNewer(newest, ns.VERSION) and newest or nil
end

local function Notify()
    local newest = Update:Available()
    if not newest or told == newest then return end
    told = newest
    if ns.db.settings.sayUpdate then
        ns:Print("Version " .. newest .. " is out, and you have " .. ns.VERSION .. ". Type /sms options for where to get it.")
    end
    ns:Tell("version")
end

function Update:Heard(version, name, spoken)
    if not Number(version) then return end
    if spoken then spokenAt = Util.Now() end
    if self:IsNewer(version, self:Available() or ns.VERSION) then
        ns.db.newest = version
        Notify()
    elseif self:IsNewer(ns.VERSION, version) and not spoken and not waiting then
        waiting = true
        ns:After(2 + math.random() * 8, function()
            waiting = false
            if Util.Now() - spokenAt < QUIET then return end
            spokenAt = Util.Now()
            ns.Comm:Send("U\1" .. ns.VERSION, "GUILD")
        end)
    end
end

-- Learned last session and still not updated: say so once at login.
ns:Listen("ready", function()
    if not Update:Available() then ns.db.newest = nil return end
    ns:After(15, Notify)
end)
