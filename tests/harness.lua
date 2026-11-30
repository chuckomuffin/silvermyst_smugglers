-- Minimal fake WoW client for running Silvermyst Ledger outside the game.
-- Each Client loads the addon files into its own global environment, and a
-- shared Network delivers addon messages between clients.
-- Run with Lua 5.1 (WoW's Lua version): lua5.1 tests/run.lua

local Harness = {}

local ADDON_DIR = "SilvermystLedger/"
local FILES = { "Util.lua", "Core.lua", "Self.lua", "Roster.lua", "Sync.lua", "Bank.lua", "Lottery.lua", "UI.lua" }

-- Frames accept any method call; only scripts, events and shown state matter.
local function NewFrame(client)
    local f = { scripts = {}, events = {}, shown = true }
    local mt = {
        -- Unknown methods return another fake frame, so chained UI calls work.
        __index = function(t, k)
            if type(k) ~= "string" or not string.find(k, "^%u") then return nil end
            return function() return NewFrame(client) end
        end,
    }
    setmetatable(f, mt)
    f.SetScript = function(self, name, fn) self.scripts[name] = fn end
    f.HookScript = function(self, name, fn) end
    f.GetScript = function(self, name) return self.scripts[name] end
    f.RegisterEvent = function(self, ev)
        if client.unknownEvents[ev] then error("Attempt to register unknown event \"" .. ev .. "\"") end
        self.events[ev] = true
    end
    f.Show = function(self)
        local was = self.shown
        self.shown = true
        if not was and self.scripts.OnShow then self.scripts.OnShow(self) end
    end
    f.Hide = function(self)
        local was = self.shown
        self.shown = false
        if was and self.scripts.OnHide then self.scripts.OnHide(self) end
    end
    f.IsShown = function(self) return self.shown end
    f.SetText = function(self, t) self.text = t end
    f.SetEnabled = function(self, on) self.enabled = on and true or false end
    f.IsEnabled = function(self) return self.enabled ~= false end
    f.Click = function(self) if self.scripts.OnClick then self.scripts.OnClick(self) end end
    f.GetText = function(self) return self.text or "" end
    table.insert(client.frames, f)
    return f
end

Harness.Network = {}
Harness.Network.__index = Harness.Network

function Harness.Network.new()
    return setmetatable({ clients = {}, log = {} }, Harness.Network)
end

function Harness.Network:Deliver(from, prefix, msg, channel, target)
    assert(#msg <= 255, "addon message over 255 bytes: " .. #msg)
    table.insert(self.log, { from = from.fullName, msg = msg, channel = channel, target = target })
    for _, c in ipairs(self.clients) do
        local ok = false
        if channel == "GUILD" then ok = (c.guild == from.guild)
        elseif channel == "WHISPER" then ok = (c.fullName == target or c.name == string.match(target, "^[^%-]+")) end
        if ok and c.prefixes[prefix] then
            c:Fire("CHAT_MSG_ADDON", prefix, msg, channel, from.fullName)
        end
    end
end

-- A client logs off: it stops sending and receiving.
function Harness.Network:Remove(client)
    for i, c in ipairs(self.clients) do
        if c == client then table.remove(self.clients, i) return end
    end
end

-- Jump every client's clock forward without running the time in between
-- (timers that came due fire on the next tick).
function Harness.Network:Jump(seconds)
    for _, c in ipairs(self.clients) do c.clock = c.clock + seconds end
end

-- Messages sent so far whose text starts with `tag` followed by "^".
function Harness.Network:Count(tag)
    local n = 0
    for _, e in ipairs(self.log) do
        if string.sub(e.msg, 1, #tag + 1) == tag .. "^" then n = n + 1 end
    end
    return n
end

-- Advance every client's clock by dt seconds, in small steps.
function Harness.Network:Advance(seconds)
    local step = 0.1
    local t = 0
    while t < seconds do
        for _, c in ipairs(self.clients) do c:Tick(step) end
        t = t + step
    end
end

Harness.Client = {}
Harness.Client.__index = Harness.Client

-- opts: name, realm, guild, race, class, classFile, level, talents = {{name, pts}, ...},
--       talents2, skills = {{name, isHeader, rank, max}}, roster = {...}, guildBank = {...}
function Harness.Client.new(net, opts)
    local c = setmetatable({}, Harness.Client)
    c.net = net
    c.name, c.realm = opts.name, opts.realm or "Forever"
    -- How this character's name appears as the sender of addon messages.
    c.fullName = opts.senderName or (c.realm == "" and c.name or (c.name .. "-" .. c.realm))
    c.guild = opts.guild
    c.opts = opts
    c.frames, c.timers, c.prefixes = {}, {}, {}
    c.unknownEvents = opts.unknownEvents or {}
    c.clock = 1800000000
    c.env = c:BuildEnv()
    table.insert(net.clients, c)
    return c
end

function Harness.Client:BuildEnv()
    local c, o = self, self.opts
    local env = {}
    setmetatable(env, { __index = _G })
    env._G = env
    env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) table.insert(c.chat, m) end }
    c.chat = {}
    env.print = function(...) table.insert(c.chat, table.concat({ ... }, " ")) end
    env.strjoin = function(sep, ...) return table.concat({ ... }, sep) end
    env.tostringall = function(...)
        local t = { ... }
        for i = 1, select("#", ...) do t[i] = tostring(t[i]) end
        return unpack(t, 1, select("#", ...))
    end
    env.geterrorhandler = function() return function(e) error(e, 0) end end
    env.tinsert = table.insert
    env.UISpecialFrames = {}
    env.SlashCmdList = {}
    env.UIParent = {}
    env.time = function() return math.floor(c.clock) end
    env.GetServerTime = function() return math.floor(c.clock) end
    env.date = os.date
    env.CreateFrame = function() return NewFrame(c) end
    env.C_Timer = { After = function(s, fn) table.insert(c.timers, { at = c.clock + s, fn = fn }) end }
    env.C_ChatInfo = {
        RegisterAddonMessagePrefix = function(p) c.prefixes[p] = true return true end,
        SendAddonMessage = function(p, m, ch, tgt) c.net:Deliver(c, p, m, ch, tgt) return true end,
    }
    env.C_GuildInfo = { GuildRoster = function() c.rosterRequested = true end }
    env.GetNormalizedRealmName = function() return c.realm end
    env.GetBuildInfo = function() return "1.60.1", "70790", "Nov 3 2026", 16001 end
    env.GetRealmName = function() return c.realm end
    env.UnitFullName = function(u) if u == "player" then return c.name, c.realm end end
    env.UnitName = function(u) if u == "player" then return c.name end end
    env.UnitRace = function(u) if u == "player" then return o.race, o.raceFile end end
    env.UnitClass = function(u) if u == "player" then return o.class, o.classFile end end
    env.UnitLevel = function(u) if u == "player" then return o.level end end
    env.UnitExists = function() return false end
    env.IsInGuild = function() return c.guild ~= nil end
    env.GetGuildInfo = function() return c.guild, "Member", 3 end
    env.IsInRaid = function() return false end
    env.GetNumGroupMembers = function() return 0 end

    -- Roster: list of { name = "X-Realm", rank, level, class, classFile, online, race }
    env.GetNumGuildMembers = function() return #(o.roster or {}) end
    env.GetGuildRosterInfo = function(i)
        local r = o.roster[i]
        return r.name, r.rank or "Member", 3, r.level, r.class, "Elwynn", "", "", r.online, 0,
            r.classFile, 0, 0, false, false, 4, "Player-1-" .. i
    end
    env.GetPlayerInfoByGUID = function(guid)
        local i = tonumber(string.match(guid, "(%d+)$"))
        local r = o.roster and o.roster[i]
        if r and r.cachedRace then return r.class, r.classFile, r.cachedRace, r.cachedRace end
    end

    -- Talents in the modern shape: id, name, description, icon, pointsSpent, ...
    env.GetNumTalentTabs = function() return o.talents and #o.talents or 0 end
    env.GetActiveTalentGroup = function() return 1 end
    env.GetNumTalentGroups = function() return o.talents2 and 2 or 1 end
    env.GetTalentTabInfo = function(tab, _, _, group)
        local set = (group == 2) and o.talents2 or o.talents
        local t = set[tab]
        return 100 + tab, t[1], "desc", 0, t[2], "bg", 0, true
    end

    if o.specAPI then
        env.GetSpecialization = function() return o.specAPI end
        env.GetSpecializationInfo = function(i) return 60 + i, ({ "Holy", "Discipline", "Shadow" })[i] end
    end

    -- Classic-style skill lines (no GetProfessions).
    env.GetNumSkillLines = function() return #o.skills end
    env.GetSkillLineInfo = function(i)
        local s = o.skills[i]
        return s[1], s[2], true, s[3] or 0, 0, 0, s[4] or 0, false
    end

    -- Guild bank: o.guildBank = { money, tabs = { { name, viewable, slots = { [slot] = {id, count} } } } }
    if o.guildBank then
        local gb = o.guildBank
        env.GetNumGuildBankTabs = function() return #gb.tabs end
        env.GetGuildBankTabInfo = function(t) return gb.tabs[t].name, 0, gb.tabs[t].viewable end
        env.GetGuildBankItemLink = function(t, s)
            local it = gb.tabs[t].viewable and gb.tabs[t].slots[s]
            if it then return "|cffffffff|Hitem:" .. it[1] .. "::::::::60:::::|h[Item]|h|r" end
        end
        env.GetGuildBankItemInfo = function(t, s)
            local it = gb.tabs[t].slots[s]
            if it then return 0, it[2], false end
        end
        env.GetGuildBankMoney = function() return gb.money end
        env.QueryGuildBankTab = function() end

        -- Money log: gb.log = { { kind, name, copper, years, months, days, hours }, ... }
        gb.log = gb.log or {}
        env.MAX_GUILDBANK_TABS = 6
        env.QueryGuildBankLog = function(tab)
            c.queriedLog = tab
            table.insert(c.timers, { at = c.clock + 0.5, fn = function() c:Fire("GUILDBANKLOG_UPDATE") end })
        end
        env.GetNumGuildBankMoneyTransactions = function() return #gb.log end
        env.GetGuildBankMoneyTransaction = function(i)
            local e = assert(gb.log[i], "money log index out of range crashes the real client")
            return e[1], e[2], e[3], e[4] or 0, e[5] or 0, e[6] or 0, e[7] or 0
        end
        env.CanWithdrawGuildBankMoney = function() return o.canWithdraw ~= false end
        env.GetGuildBankWithdrawMoney = function() return o.withdrawLimit or -1 end
        env.WithdrawGuildBankMoney = function(amount)
            c.withdrawn = (c.withdrawn or 0) + amount
            table.insert(c.timers, { at = c.clock + 0.3, fn = function()
                gb.money = gb.money - amount
                o.money = (o.money or 0) + amount
                c:Fire("PLAYER_MONEY")
            end })
        end
        env.DepositGuildBankMoney = function(amount)
            -- Like the real server, the gold moves a moment later.
            table.insert(c.timers, { at = c.clock + 0.3, fn = function()
                gb.money = gb.money + amount
                o.money = (o.money or 0) - amount
                table.insert(gb.log, { "deposit", c.name, amount, 0, 0, 0, 0 })
                c:Fire("PLAYER_MONEY")
            end })
        end
    end

    -- Bags for bank alts: o.bags = { [bag] = { [slot] = {id, count} } }
    env.C_Container = {
        GetContainerNumSlots = function(bag) return (o.bags and o.bags[bag]) and 16 or 0 end,
        GetContainerItemInfo = function(bag, slot)
            local it = o.bags and o.bags[bag] and o.bags[bag][slot]
            if it then return { hyperlink = "|Hitem:" .. it[1] .. ":|h[x]|h", stackCount = it[2] } end
        end,
    }
    env.GetMoney = function() return o.money or 0 end
    env.CanEditOfficerNote = function() return o.officer ~= false end
    env.hooksecurefunc = function(name, fn)
        local orig = env[name]
        env[name] = function(...)
            local r = { orig(...) }
            fn(...)
            return unpack(r)
        end
    end
    c.said, c.mail = {}, {}
    env.SendChatMessage = function(msg, channel) table.insert(c.said, { msg = msg, channel = channel }) end
    env.ClearSendMail = function() c.mailMoney = 0 end
    env.SetSendMailMoney = function(amount) c.mailMoney = amount return true end
    env.SendMail = function(to, subject, body)
        local cost = (c.mailMoney or 0) + 30
        table.insert(c.mail, { to = to, subject = subject, body = body, money = c.mailMoney })
        local fail = (o.money or 0) < cost or o.mailFails
        table.insert(c.timers, { at = c.clock + 0.5, fn = function()
            if fail then c:Fire("MAIL_FAILED") return end
            o.money = o.money - cost
            c:Fire("PLAYER_MONEY")
            c:Fire("MAIL_SEND_SUCCESS")
        end })
    end
    env.FauxScrollFrame_Update = function() end
    env.FauxScrollFrame_GetOffset = function() return 0 end
    env.FauxScrollFrame_OnVerticalScroll = function(_, _, _, fn) fn() end
    env.RAID_CLASS_COLORS = { WARRIOR = { r = 0.78, g = 0.61, b = 0.43, colorStr = "ffc79c6e" } }
    env.GameTooltip = NewFrame(c)
    env.GetItemInfo = function(id) return "Item " .. id, nil, 2 end
    return env
end

function Harness.Client:Load()
    for _, file in ipairs(FILES) do
        local chunk = assert(loadfile(ADDON_DIR .. file))
        setfenv(chunk, self.env)
        if not self.ns then self.ns = {} end
        chunk("SilvermystLedger", self.ns)
    end
    self:Fire("ADDON_LOADED", "SilvermystLedger")
    self:Fire("PLAYER_LOGIN")
end

function Harness.Client:Fire(event, ...)
    for _, f in ipairs(self.frames) do
        if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
    end
end

function Harness.Client:Tick(dt)
    self.clock = self.clock + dt
    local due = {}
    for i = #self.timers, 1, -1 do
        if self.timers[i].at <= self.clock then
            table.insert(due, 1, table.remove(self.timers, i))
        end
    end
    for _, t in ipairs(due) do t.fn() end
    for _, f in ipairs(self.frames) do
        if f.shown and f.scripts.OnUpdate then f.scripts.OnUpdate(f, dt) end
    end
end

function Harness.Client:Slash(cmd)
    self.env.SlashCmdList.SILVERMYSTLEDGER(cmd)
end

function Harness.Client:Guild()
    return self.ns:Guild()
end

return Harness
