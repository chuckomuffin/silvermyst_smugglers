-- A small stand-in for the WoW client, for running the addon outside the game.
-- Each Client loads the files the TOC lists into its own globals; a Network
-- carries addon messages between clients under the game's rules (255 bytes,
-- 10 at once then 1 a second per prefix, refused during a boss fight).
-- Frames know their anchors, so the window can be laid out and drawn
-- (tests/render.lua). A method a frame doesn't have is an error here too.

local H = {}
local DIR = "SilvermystSmugglers/"

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

local Region = {}
local function StripCodes(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

local quiet = {} -- (methods whose effect the tests don't look at)
for name in ([[SetFrameStrata SetToplevel SetClampedToScreen SetMovable RegisterForDrag StartMoving StopMovingOrSizing
    EnableMouse EnableMouseWheel SetAutoFocus SetTextInsets SetMaxBytes SetSpacing SetShadowColor SetShadowOffset
    SetMaxLines SetTexCoord SetFrameLevel RegisterForClicks ClearFocus SetEnabled
    LockHighlight UnlockHighlight HighlightText SetBlendMode SetHighlightTexture]]):gmatch("%S+") do
    quiet[name] = true
    Region[name] = function() end
end

function Region:SetScript(name, fn) self.scripts[name] = fn end
function Region:GetScript(name) return self.scripts[name] end
function Region:HookScript(name, fn)
    local old = self.scripts[name]
    self.scripts[name] = function(...) if old then old(...) end fn(...) end
end
function Region:Run(name, ...) if self.scripts[name] then return self.scripts[name](self, ...) end end
function Region:RegisterEvent(ev)
    if self.client.unknownEvents[ev] then error("Attempt to register unknown event " .. ev) end
    self.events[ev] = true
end
function Region:Show()
    local was = self.shown
    self.shown = true
    if not was then self:Run("OnShow") end
end
function Region:Hide()
    local was = self.shown
    self.shown = false
    if was then self:Run("OnHide") end
end
function Region:SetShown(on) if on then self:Show() else self:Hide() end end
function Region:IsShown() return self.shown end
function Region:IsMouseOver() return self.mouseOver or false end
function Region:SetText(t) self.text = t end
function Region:GetText() return self.text or "" end
function Region:SetFont(_, size) self.fontSize = size end
function Region:SetTextColor(r, g, b) self.color = { r, g, b } end
function Region:SetJustifyH(j) self.justify = j end
function Region:SetWordWrap(on) self.wrap = on end
function Region:SetSize(w, h) self.w, self.h = w, h end
function Region:SetWidth(w) self.w = w end
function Region:SetHeight(h) self.h = h end
function Region:SetAlpha(a) self.alpha = a end
function Region:SetColorTexture(r, g, b, a) self.fill = { r, g, b, a or 1 } end
function Region:SetTexture(t) self.texture = t end
function Region:IsVisible() return self.shown and (not self.parent or not self.parent.IsVisible or self.parent:IsVisible()) end
function Region:SetGradient(_, a, b) self.gradient = { a, b } end
function Region:SetScale(s) self.scale = s end
function Region:GetHighlightTexture() return self.glow end
-- (As in the game: no backdrop, no colors.)
function Region:SetBackdrop(b) self.backdrop, self.fill, self.border = b, nil, nil end
function Region:SetBackdropColor(r, g, b, a) if self.backdrop then self.fill = { r, g, b, a or 1 } end end
function Region:SetBackdropBorderColor(r, g, b) if self.backdrop then self.border = { r, g, b } end end
function Region:SetThickness(t) self.thickness = t end
function Region:SetStartPoint(_, rel, x, y) self.from = { rel, x, y } end
function Region:SetEndPoint(_, rel, x, y) self.to = { rel, x, y } end
function Region:SetMultiLine() self.multi = true end
function Region:SetClipsChildren(on) self.clips = on end
function Region:SetScrollChild(child)
    self.child = child
    child.parent = self
    child:SetPoint("TOPLEFT", self, "TOPLEFT")
end
function Region:SetVerticalScroll(v) self.scroll = v end
function Region:GetVerticalScroll() return self.scroll or 0 end
function Region:GetVerticalScrollRange() return 0 end
function Region:GetFrameLevel() return 1 end
function Region:GetEffectiveScale() return 1 end
function Region:IsEnabled() return true end
function Region:HasFocus() return false end
function Region:SetFocus() self.client.focus = self end
function Region:Click(button) self:Run("OnClick", button or "LeftButton") end
function Region:GetPrimaryTooltipInfo() return self.info end
function Region:SetOwner() self.lines = {} self.shown = true end
function Region:AddLine(t) table.insert(self.lines, t) end
function Region:ClearAllPoints() self.points = {} end
function Region:SetAllPoints(rel)
    self.points = {}
    self:SetPoint("TOPLEFT", rel or self.parent, "TOPLEFT")
    self:SetPoint("BOTTOMRIGHT", rel or self.parent, "BOTTOMRIGHT")
end
function Region:SetPoint(point, a, b, c, d)
    local rel, relPoint, x, y = self.parent, point, 0, 0
    if type(a) == "number" then
        x, y = a, b
    elseif a then
        rel = a
        if type(b) == "number" then x, y = b, c else relPoint, x, y = b or point, c or 0, d or 0 end
    end
    for i, p in ipairs(self.points) do if p[1] == point then table.remove(self.points, i) break end end
    table.insert(self.points, { point, rel, relPoint, x or 0, y or 0 })
end

local function Along(point, low, high)
    if point:find(low) then return 0 elseif point:find(high) then return 1 end
    return 0.5
end

local function TextSize(r)
    local size, text = r.fontSize or 12, StripCodes(tostring(r.text or ""))
    local width = 0
    for _ in text:gmatch("[^\128-\191]") do width = width + size * 0.52 end
    return width, size * 1.25
end

-- left, bottom, right, top; the screen's bottom left is 0, 0.
function Region:Rect()
    if self.screen then return 0, 0, self.w, self.h end
    if #self.points == 0 then return nil end
    local tw, th
    if self.kind == "FontString" then tw, th = TextSize(self) end
    local xs, ys = {}, {}
    for _, p in ipairs(self.points) do
        local l, b, r, t = p[2]:Rect()
        if not l then return nil end
        local rx, ry = Along(p[3], "LEFT", "RIGHT"), Along(p[3], "BOTTOM", "TOP")
        local mx, my = Along(p[1], "LEFT", "RIGHT"), Along(p[1], "BOTTOM", "TOP")
        xs[mx], ys[my] = l + (r - l) * rx + p[4], b + (t - b) * ry + p[5]
    end
    local function Span(at, size)
        if at[0] and at[1] then return at[0], at[1] end
        size = size or 0
        if at[0] then return at[0], at[0] + size end
        if at[1] then return at[1] - size, at[1] end
        return at[0.5] - size / 2, at[0.5] + size / 2
    end
    local l, r = Span(xs, self.w or tw)
    if self.kind == "FontString" and self.wrap and r > l then
        th = th * math.max(1, math.ceil((tw or 0) / (r - l)))
    end
    local b, t = Span(ys, self.h or th)
    return l, b, r, t
end
function Region:GetWidth() local l, _, r = self:Rect() return l and r - l or self.w or 0 end
function Region:GetHeight() local _, b, _, t = self:Rect() return b and t - b or self.h or 0 end
function Region:GetLeft() return (self:Rect()) end

local function New(client, kind, parent, name)
    local r = setmetatable({ client = client, kind = kind, parent = parent, scripts = {}, events = {}, points = {},
        children = {}, shown = true }, { __index = function(_, key)
            local m = Region[key]
            if m == nil and type(key) == "string" and key:find("^[SGECRI][a-z]+%u") then
                error("no such frame method: " .. key, 2)
            end
            return m
        end })
    if parent and parent.children then table.insert(parent.children, r) end
    if name then client.env[name] = r end
    if kind ~= "FontString" and kind ~= "Texture" and kind ~= "Line" then table.insert(client.frames, r) end
    return r
end
function Region:CreateTexture(name, layer, _, sub)
    local t = New(self.client, "Texture", self, name)
    t.layer, t.sub = layer, sub or 0
    return t
end
function Region:CreateLine(_, layer) local t = New(self.client, "Line", self) t.layer = layer return t end
function Region:CreateFontString(_, layer) local t = New(self.client, "FontString", self) t.layer = layer return t end

---------------------------------------------------------------------------
-- Network
---------------------------------------------------------------------------

local Net = {}
Net.__index = Net
function H.Network() return setmetatable({ clients = {}, mail = {}, sent = 0, refused = 0 }, Net) end

function Net:Send(from, prefix, text, channel, target)
    assert(#prefix <= 16 and #text <= 255, "message too long: " .. #text)
    assert(not text:find("%z"), "message holds a zero byte")
    if from.bossFight then self.refused = self.refused + 1 return 11 end
    if channel ~= "WHISPER" or from.instance then
        if from.allowance < 1 then self.refused = self.refused + 1 return 3 end
        from.allowance = from.allowance - 1
    end
    self.sent = self.sent + 1
    local found = false
    for _, c in ipairs(self.clients) do
        if c.online and ((channel == "GUILD" and c.guild == from.guild) or (channel == "WHISPER" and c.sendName == target)) then
            found = true
            table.insert(self.mail, { to = c, args = { prefix, text, channel, from.sendName } })
        end
    end
    return (channel == "WHISPER" and not found) and 12 or 0
end

function Net:Advance(seconds, step)
    step = step or 0.1
    for _ = 1, math.floor(seconds / step + 0.5) do
        local mail = self.mail
        self.mail = {}
        for _, m in ipairs(mail) do
            if m.to.online and m.to.prefixes[m.args[1]] then m.to:Fire("CHAT_MSG_ADDON", unpack(m.args)) end
        end
        for _, c in ipairs(self.clients) do if c.online then c:Tick(step) end end
    end
end

---------------------------------------------------------------------------
-- Client
---------------------------------------------------------------------------

local Client = {}
Client.__index = Client
H.START = 1798495200

-- opts: first, surname, guild, roster (list of names), officer, db (saved data)
function H.Client(net, opts)
    local c = setmetatable({
        net = net, opts = opts, first = opts.first, surname = opts.surname, name = opts.first .. " " .. opts.surname,
        sendName = opts.sendName or (opts.first .. "-" .. opts.surname),
        guild = opts.guild == nil and "Silvermyst Smugglers" or opts.guild or nil,
        frames = {}, timers = {}, prefixes = {}, chat = {}, unknownEvents = opts.unknownEvents or {},
        clock = net.clients[1] and net.clients[1].clock or H.START, allowance = 10, group = {}, online = false,
        bank = opts.bank, pos = { map = 1, x = 0.5, y = 0.5 },
    }, Client)
    table.insert(net.clients, c)
    c:Env()
    return c
end

-- Two maps 1000 yards square side by side on continent 0, and that continent.
local MAPS = { [1] = { 0, 0, 1000, "Elwynn Forest" }, [2] = { 1000, 0, 1000, "Westfall" }, [10] = { 0, 0, 2000, "Azeroth" } }
local function Vec(x, y) return { x = x, y = y, GetXY = function(v) return v.x, v.y end } end

function Client:Env()
    local c = self
    local env = setmetatable({}, { __index = _G })
    c.env, env._G = env, env
    env.UIParent = New(c, "Frame", nil)
    env.UIParent.screen, env.UIParent.w, env.UIParent.h = true, 1280, 760
    env.CreateFrame = function(kind, name, parent, template)
        local f = New(c, kind, parent, name)
        for t in (template or ""):gmatch("[^, ]+") do
            if t == "UIPanelButtonTemplate" then
                f.Left, f.Middle, f.Right, f.glow = f:CreateTexture(), f:CreateTexture(), f:CreateTexture(), f:CreateTexture()
                f.panelButton = true
            elseif t == "ButtonFrameTemplate" then
                f.window, f.Inset, f.CloseButton = true, New(c, "Frame", f), New(c, "Button", f)
                f.SetTitle = function(_, text) f.title = text end
            else
                assert(t == "BackdropTemplate", "unknown template " .. t)
            end
        end
        return f
    end
    env.ButtonFrameTemplate_HidePortrait, env.ButtonFrameTemplate_HideButtonBar = function() end, function() end
    env.UnitClass = function() return "Shaman", "SHAMAN", 7 end
    env.RAID_CLASS_COLORS = { SHAMAN = { r = 0, g = 0.44, b = 0.87 }, WARRIOR = { r = 0.78, g = 0.61, b = 0.43 },
        PRIEST = { r = 1, g = 1, b = 1 }, MAGE = { r = 0.25, g = 0.78, b = 0.92 }, ROGUE = { r = 1, g = 0.96, b = 0.41 },
        HUNTER = { r = 0.67, g = 0.83, b = 0.45 } }
    env.ERR_GUILD_JOIN_S = "%s has joined the guild."
    env.Settings = {
        RegisterCanvasLayoutCategory = function(frame, name) c.category = { frame, name } return c.category, {} end,
        RegisterAddOnCategory = function(category) assert(category == c.category) end,
    }
    env.Mixin = function(t, ...) for _, m in ipairs({ ... }) do for k, v in pairs(m) do t[k] = v end end return t end
    env.CreateFromMixins = function(...) return env.Mixin({}, ...) end
    env.CreateColor = function(...) return { ... } end
    env.CreateVector2D = Vec
    env.GameTooltip = New(c, "GameTooltip", env.UIParent)
    env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) table.insert(c.chat, m) end }
    env.UISpecialFrames, env.SlashCmdList, env.tinsert = {}, {}, table.insert
    env.geterrorhandler = function() return function(e) error(e, 0) end end
    env.time = function(t) return t and os.time(t) or math.floor(c.clock) end
    env.GetServerTime = function() return math.floor(c.clock) end
    env.GetTime = function() return c.clock - H.START end
    env.date = os.date
    env.GetBuildInfo = function() return "1.60.1", "71139", "Dec 9 2026", 16001 end
    env.GetCursorPosition = function() return c.cursor or 0, 300 end
    env.SECRET = {}
    env.issecretvalue = function(v) return v == env.SECRET end
    env.hooksecurefunc = function(on, name, fn)
        if type(on) == "string" then on, name, fn = env, on, name end
        local old = on[name]
        on[name] = function(...) old(...) fn(...) end
    end
    env.C_Timer = { After = function(s, fn) table.insert(c.timers, { at = c.clock + s, fn = fn }) end }
    env.C_ChatInfo = {
        RegisterAddonMessagePrefix = function(p) c.prefixes[p] = true return 0 end,
        SendAddonMessage = function(...) return c.net:Send(c, ...) end,
    }
    env.IsInGuild = function() return c.guild ~= nil end
    env.GetGuildInfo = function() return c.guild, "Deckhand", 3 end
    env.IsGuildLeader = function() return false end
    env.C_GuildInfo = { GuildRoster = function() end, CanEditOfficerNote = function() return c.opts.officer or false end,
        GetGuildTabardInfo = function() return c.net.tabard end }
    env.GetNumGuildMembers = function() return #c.opts.roster end
    env.GetGuildRosterInfo = function(i)
        local name = c.opts.roster[i]
        local m = (c.opts.info or {})[name] or {}
        return name .. "-", m.rank or "Deckhand", m.rankIndex or 5, (c.levels or {})[name] or m.level or 30, m.class or "Shaman",
            m.zone or "Westfall", "", "", m.online or false, 0, (m.class or "Shaman"):upper()
    end
    -- opts.club: { { name =, profession1Name =, ... } }; opts.talents: per talent set, { { "Arms", 31 }, ... };
    -- opts.profs: { [slot] = { name, rank, max } }.
    env.C_Club = {
        GetGuildClubId = function() return c.opts.club and "77" end,
        GetClubMembers = function() local t = {} for i in ipairs(c.opts.club) do t[i] = i end return t end,
        GetMemberInfo = function(_, i) return c.opts.club[i] end,
    }
    env.GetClassInfo = function(id) if id == 1 then return "Warrior", "WARRIOR", 1 end end
    local function Set(id) return (c.opts.talents or {})[id - 500] end
    env.C_SpecializationInfo = {
        GetActiveSpecGroup = function() return c.spec or 1 end,
        GetCombatConfigIDForSpecGroup = function(g) return (c.opts.talents or {})[g] and 500 + g end,
    }
    env.C_Traits = {
        GetConfigInfo = function(id) assert(Set(id)) return { treeIDs = { 9 } } end,
        GetGroupDisplayInfoByTreeID = function(tree)
            assert(tree == 9)
            local t = {}
            for i, tr in ipairs(c.opts.talents[1]) do t[i] = { groupID = 40 + i, displayName = tr[1] } end
            return t
        end,
        GetGroupCurrencyInfo = function(id, groups)
            local t = {}
            for i = #groups, 1, -1 do -- (in no promised order)
                t[#t + 1] = { traitNodeGroupID = groups[i], currencyInfos = { { spent = Set(id)[groups[i] - 40][2] } } }
            end
            return t
        end,
    }
    env.GetProfessions = function()
        local p = c.opts.profs or {}
        return p[1] and 1, p[2] and 2, p[3] and 3, p[4] and 4, p[5] and 5
    end
    env.GetProfessionInfo = function(i) local p = c.opts.profs[i] return p[1], 1, p[2], p[3], 0, 0, 1 end
    c.macros = {}
    env.GetNumMacros = function() return #c.macros, 0 end
    env.GetMacroIndexByName = function(name) for i, m in ipairs(c.macros) do if m[1] == name then return i end end return 0 end
    env.CreateMacro = function(name, icon, body, own)
        assert(not c.combat and #name <= 16 and not own)
        table.insert(c.macros, { name, icon, body })
        return #c.macros
    end
    env.PickupMacro = function(i) assert(not c.combat and c.macros[i]) c.held = i end -- (as seen in game: a bare dash)
    env.QueryGuildEventLog = function() env.C_Timer.After(0.3, function() c:Fire("GUILD_EVENT_LOG_UPDATE") end) end
    env.GetNumGuildEvents = function() return #(c.opts.events or {}) end
    env.GetNumGuildNews = function() return 0 end -- (as Forever's server answers)
    -- opts.events: { kind, one, two, rank, at }; ages are in whole hours, as in the bank's log.
    env.GetGuildEventInfo = function(i)
        local e = c.opts.events[i]
        local hours = math.floor((c.clock - e[5]) / 3600)
        return e[1], e[2], e[3], e[4], math.floor(hours / 8760), math.floor(hours % 8760 / 720), math.floor(hours % 720 / 24), hours % 24
    end
    env.GetNumGroupMembers = function() return #c.group > 0 and #c.group + 1 or 0 end
    env.IsInRaid = function() return false end
    env.UnitName = function(unit)
        if unit == "player" then return c.first, c.surname end
        if unit == "NPC" or unit == "target" then
            local other = unit == "NPC" and c.trading or c.target
            if other then return other.first, other.surname end
            return
        end
        local who = c.group[tonumber(unit:match("^party(%d)$"))]
        if who == "secret" then return env.SECRET end
        if who then return who:match("^(%S+) (.+)$") end
    end
    env.UnitAffectingCombat = function() return c.combat or false end
    env.InCombatLockdown = env.UnitAffectingCombat
    env.UnitOnTaxi = function() return c.taxi or false end
    env.IsInInstance = function() return c.instance ~= nil end
    env.GetInstanceInfo = function()
        if c.instance then return c.instance.name, c.instance.kind, 1, "Normal", 5, 0, false, c.instance.id end
        return "Eastern Kingdoms", "none", 0, "", 0, 0, false, 0
    end
    env.GetRealZoneText = function() return MAPS[c.pos.map][4] end
    env.GetQuestID = function() return c.quest and c.quest[1] end
    env.GetTitleText = function() return c.quest and c.quest[2] end
    env.C_QuestLog = { GetTitleForQuestID = function() end }
    env.C_Map = {
        GetBestMapForUnit = function() return c.pos.map end,
        GetPlayerMapPosition = function() if not c.instance then return Vec(c.pos.x, c.pos.y) end end,
        GetMapInfo = function(m) return MAPS[m] and { name = MAPS[m][4] } end,
        GetWorldPosFromMapPos = function(m, v)
            local at = MAPS[m]
            if at then return 0, Vec(at[1] + v.x * at[3], at[2] + v.y * at[3]) end
        end,
        GetMapPosFromWorldPos = function(_, v, m)
            local at = MAPS[m]
            return m, Vec((v.x - at[1]) / at[3], (v.y - at[2]) / at[3])
        end,
    }
    env.C_AddOns = { IsAddOnLoaded = function(name) return c.addons and c.addons[name] or false end }
    env.Enum = { PlayerInteractionType = { GuildBanker = 10 }, TooltipDataType = { Item = 0 } }
    self:ItemEnv(env)
    env.MAX_GUILDBANK_TABS = 8
    env.GetGuildBankMoney = function() return c.bank.money end
    env.QueryGuildBankLog = function(tab)
        assert(tab == 9, "the money log is the tab after the last")
        env.C_Timer.After(0.3, function() c:Fire("GUILDBANKLOG_UPDATE") end)
    end
    env.GetNumGuildBankTabs = function() return c.bank.tabs or 0 end
    env.GetGuildBankTabCost = function() return 1000000 end
    env.BuyGuildBankTab = function() end
    env.GetNumGuildBankMoneyTransactions = function() return #c.bank.log end
    -- c.bank.log: { kind, name, amount, at }; the game tells whole hours of age.
    env.GetGuildBankMoneyTransaction = function(i)
        local l = c.bank.log[i]
        local hours = math.floor((c.clock - l[4]) / 3600)
        return l[1], l[2], l[3], math.floor(hours / 8760), math.floor(hours % 8760 / 720), math.floor(hours % 720 / 24), hours % 24
    end
    for _, name in ipairs({ "ZoneTextFrame", "SubZoneTextFrame" }) do New(c, "Frame", env.UIParent, name).shown = false end
    env.ZoneTextString = New(c, "FontString", env.ZoneTextFrame)
    env.SubZoneTextString = New(c, "FontString", env.SubZoneTextFrame)
    env.FadingFrame_Show = function(f) f:Show() end
    env.MapCanvasPinMixin = { SetPosition = function(p, x, y) p.at = { x, y } end, UseFrameLevelType = function() end,
        SetScalingLimits = function() end }
    env.MapCanvasDataProviderMixin = { GetMap = function() return env.WorldMapFrame end }
    env.tremove = table.remove
    local map = New(c, "Frame", env.UIParent, "WorldMapFrame")
    map:SetSize(700, 500) map:SetPoint("CENTER")
    map.shown, map.pins, map.mapID = true, {}, 1
    map.ScrollContainer = New(c, "Frame", map)
    map.ScrollContainer:SetAllPoints()
    map.ScrollContainer.GetNormalizedCursorPosition = function() return 0.25, 0.75 end
    map.AddDataProvider = function(_, p) map.provider = p end
    map.GetCanvasContainer = function() return map.ScrollContainer end
    map.OnMapChanged = function() end
    env.WorldMapTrackingPinButtonMixin = { OnLoad = function() end }
    local pin = New(c, "Button", map) -- (the game's own button, as Forever places it)
    pin.OnLoad = env.WorldMapTrackingPinButtonMixin.OnLoad
    pin:SetSize(32, 32)
    pin:SetPoint("TOPLEFT", map.ScrollContainer, "TOPLEFT", 3, 0)
    pin.relativeFrame = map.ScrollContainer
    map.overlayFrames = { pin }
    c.sounds = {}
    env.SOUNDKIT = { IG_SPELLBOOK_OPEN = 829, IG_SPELLBOOK_CLOSE = 830 }
    env.PlaySound = function(id) table.insert(c.sounds, id) end
    map.GetMapID = function() return map.mapID end
    map.RemoveAllPinsByTemplate = function() map.pins = {} end
    map.AcquirePin = function(_, _, ...)
        local pin = env.Mixin({ Rim = New(c, "Texture", map), Icon = New(c, "Texture", map) }, env.SilvermystLocalePinMixin)
        pin:OnAcquired(...)
        table.insert(map.pins, pin)
    end
end

---------------------------------------------------------------------------
-- Items: bags of { id =, guid =, locked = }, trades and mail. An item gets a
-- new guid when it changes hands, unless the network's keepIds is set.
---------------------------------------------------------------------------

H.ITEMS = { [1] = { "Shirt", 1 }, [10] = { "Worn Cutlass", 1 }, [11] = { "Oak Pipe", 1 }, [20] = { "Linen Cloth", 20 } }
local serial = 0
local function Guid() serial = serial + 1 return ("Item-1-0-%08X"):format(serial) end

function Client:Loot(id, item)
    item = item or { id = id, guid = Guid() }
    item.locked = nil
    for slot = 1, 16 do
        if not self.bags[slot] then self.bags[slot] = item self:Fire("BAG_UPDATE_DELAYED") return slot end
    end
end
function Client:Drop(slot)
    local item = self.bags[slot]
    self.bags[slot] = nil
    self:Fire("BAG_UPDATE_DELAYED")
    return item
end
function Client:Find(guid) for slot, item in pairs(self.bags) do if item.guid == guid then return slot end end end
local function Pass(net, item) if not net.keepIds then item.guid = Guid() end return item end

function H.Trade(a, b)
    a.trading, b.trading, a.offer, b.offer = b, a, {}, {}
    a:Fire("TRADE_SHOW") b:Fire("TRADE_SHOW")
end
function Client:Offer(slot)
    self.bags[slot].locked = true
    table.insert(self.offer, slot)
    self:Fire("TRADE_PLAYER_ITEM_CHANGED", #self.offer)
end
function H.EndTrade(a, b, done)
    local gone = {}
    for _, c in ipairs({ a, b }) do
        for _, slot in ipairs(c.offer) do
            c.bags[slot].locked = nil
            if done then gone[#gone + 1] = { c == a and b or a, c:Drop(slot) } end
        end
        c:Fire("TRADE_CLOSED") c:Fire("TRADE_CLOSED")
    end
    for _, g in ipairs(gone) do g[1]:Loot(nil, Pass(a.net, g[2])) end
    a.trading, b.trading, a.offer, b.offer = nil, nil, nil, nil
end

-- Attach the slots, then env.SendMail. The mail is in the other's inbox at once.
function Client:Attach(...)
    self.letter = { ... }
    for _, slot in ipairs(self.letter) do self.bags[slot].locked = true end
    self:Fire("MAIL_SEND_INFO_UPDATE")
end

function Client:ItemEnv(env)
    local c = self
    c.bags, c.worn, c.inbox, c.tips = {}, { [4] = { id = 1, guid = Guid() } }, {}, {}
    local function At(l)
        if l.bag then return l.bag == 0 and c.bags[l.slot] or nil end
        return c.worn[l.slot]
    end
    env.ItemLocation = {
        CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end,
        CreateFromEquipmentSlot = function(_, slot) return { slot = slot } end,
    }
    env.C_Item = {
        GetItemGUID = function(l) return At(l).guid end,
        IsLocked = function(l) return At(l).locked or false end,
        GetItemMaxStackSize = function(l) return H.ITEMS[At(l).id][2] end,
        GetItemName = function(l) return H.ITEMS[At(l).id][1] end,
        GetItemInfoInstant = function(id) return id, "", "", "", "Interface\\Icons\\item" .. id end,
    }
    env.C_Container = {
        GetContainerNumSlots = function(bag) return bag == 0 and 16 or 0 end,
        GetContainerItemInfo = function(bag, slot)
            local item = At({ bag = bag, slot = slot })
            return item and { itemID = item.id, isLocked = item.locked or false }
        end,
    }
    env.GetInventoryItemID = function(_, slot) return c.worn[slot] and c.worn[slot].id end
    env.C_Cursor = { GetCursorItem = function() return c.heldItem end }
    env.ClearCursor = function() c.heldItem = nil end
    env.GetTradePlayerItemInfo = function(i)
        local item = c.offer and c.bags[c.offer[i]]
        if item then return H.ITEMS[item.id][1], 1, 1, 2, nil, false, false, item.id end
    end
    env.GetSendMailItem = function(i)
        local item = c.letter and c.bags[c.letter[i]]
        if item then return H.ITEMS[item.id][1], item.id, 1, 1, 2 end
    end
    env.SendMail = function(to)
        local letter = c.letter
        c.letter = nil
        env.C_Timer.After(0.5, function()
            local who
            for _, o in ipairs(c.net.clients) do if o.name:lower() == to:lower() then who = o end end
            for _, slot in ipairs(letter) do c.bags[slot].locked = nil end
            if not who then c:Fire("MAIL_FAILED") return end
            local mail = { from = c.name, items = {} }
            for i, slot in ipairs(letter) do mail.items[i] = Pass(c.net, c:Drop(slot)) end
            table.insert(who.inbox, mail)
            c:Fire("MAIL_SEND_SUCCESS")
        end)
    end
    env.GetInboxNumItems = function() return #c.inbox, #c.inbox end
    env.GetInboxHeaderInfo = function(i)
        local m = c.inbox[i]
        if m then return 1, 1, m.from, "", 0, 0, 29, #m.items, false, m.back or false, false, true, false end
    end
    env.GetInboxItem = function(i, a)
        local item = c.inbox[i] and c.inbox[i].items[a]
        if item then return H.ITEMS[item.id][1], item.id, 1, 1 end
    end
    env.TakeInboxItem = function(i, a)
        local mail = c.inbox[i]
        env.C_Timer.After(0.4, function()
            c:Loot(nil, mail.items[a])
            mail.items[a] = nil
        end)
    end
    env.AutoLootMailItem = function(i) for a in pairs(c.inbox[i].items) do
        local mail = c.inbox[i]
        env.C_Timer.After(0.4, function() c:Loot(nil, mail.items[a]) mail.items[a] = nil end)
    end end
    env.TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) assert(kind == 0) table.insert(c.tips, fn) end }
end

-- The tooltip's text for an item: Tip(guid) or Tip(nil, id, getter, ...).
function Client:Tip(guid, id, getter, ...)
    local tip, data = self.env.GameTooltip, { guid = guid, id = id }
    tip:SetOwner()
    tip.info = getter and { getterName = getter, getterArgs = { ... }, tooltipData = data }
    for _, fn in ipairs(self.tips) do fn(tip, data) end
    return table.concat(tip.lines, "\n")
end

function Client:Files()
    local out = {}
    for line in io.lines(DIR .. "SilvermystSmugglers.toc") do
        line = line:gsub("%s+$", "")
        if line == "MapPins.xml" then
            for x in io.lines(DIR .. line) do
                local file = x:match('<Script file="([^"]+)"')
                if file then table.insert(out, file) end
            end
        elseif line ~= "" and line:sub(1, 1) ~= "#" then
            table.insert(out, (line:gsub("\\", "/")))
        end
    end
    return out
end

function Client:Login()
    self.ns = {}
    self.online = true
    self.env.SilvermystSmugglersDB = self.opts.db
    for _, file in ipairs(self:Files()) do
        local chunk = assert(loadfile(DIR .. file))
        setfenv(chunk, self.env)
        chunk("SilvermystSmugglers", self.ns)
    end
    self:Fire("ADDON_LOADED", "SilvermystSmugglers")
    self:Fire("PLAYER_LOGIN")
    self:Fire("PLAYER_ENTERING_WORLD")
    return self
end

function Client:Logout() self.online = false end

function Client:Fire(event, ...)
    for i = 1, #self.frames do
        local f = self.frames[i]
        if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
    end
end

function Client:Tick(dt)
    self.clock = self.clock + dt
    self.allowance = math.min(10, self.allowance + dt)
    local due, later = {}, {}
    for _, t in ipairs(self.timers) do table.insert(t.at <= self.clock + 1e-6 and due or later, t) end
    self.timers = later
    for _, t in ipairs(due) do t.fn() end
    for i = 1, #self.frames do
        local f = self.frames[i]
        if f.shown and f.scripts.OnUpdate then f.scripts.OnUpdate(f, dt) end
    end
end

function Client:Slash(text) self.env.SlashCmdList.SILVERMYSTSMUGGLERS(text) end
function Client:OpenBank() self:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 10) end
function Client:CloseBank() self:Fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 10) end
function Client:Said(text)
    for _, line in ipairs(self.chat) do if line:find(text, 1, true) then return true end end
    return false
end

return H
