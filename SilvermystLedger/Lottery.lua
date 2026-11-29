-- Silvermyst Ledger: the weekly guild bank lottery.
--
-- The draw itself runs on the guild server (ledger-sync). The addon's part:
--   * Record gold deposits. Whoever opens the guild bank reads its money log,
--     and each member's addon also notes its own deposits as they happen. The
--     log only says "N hours ago", so a deposit is stored as a time window
--     (lo..hi). Sightings of the same deposit are merged the same way the
--     server merges them: same name and amount, overlapping windows.
--   * Load the server's results (ServerData.lua) and show them: the open
--     week's entries and prize, and past winners.
--   * The Guild Banker: one officer character chosen with /sml banker. When
--     the Banker is logged in and a prize is unpaid, a window opens that stays
--     until both steps are done: "Withdraw Winnings" at the guild bank, then
--     "Mail Winnings" at a mailbox. Addons can't send mail or take gold out on
--     their own, so each step is a click. Then the prize is marked paid,
--     synced and announced in guild chat.
--
-- Messages (prefix "SMLedger"):
--   LB ^ver ^name ^time ^by                the Guild Banker setting
--   LP ^ver ^week ^winner ^amount ^time ^by  a prize was paid

local ADDON, ns = ...
local Util = ns.Util
local F = Util.FIELD

local Lottery = {}
ns.Lottery = Lottery

Lottery.PROTOCOL = "1"
local KEEP = 15 * 86400        -- forget deposits after this long
local MAX_DEPOSITS = 2000
local POSTAGE = 30             -- copper, the cost of sending one letter
local LOG_TAB = (MAX_GUILDBANK_TABS or 6) + 1 -- QueryGuildBankLog's tab for the money log
local SUBJECT = "Silvermyst lottery winnings"

local function lower(s) return string.lower(s or "") end

-- The addon's own lottery table, which the uploader sends to the server.
function Lottery:State()
    local g = ns:Guild()
    if not g then return nil end
    g.lottery = g.lottery or {}
    local l = g.lottery
    l.deposits = l.deposits or {}
    l.paid = l.paid or {}
    l.payout = l.payout or {}
    return l, g
end

-- Forget paid marks and payout progress older than half a year.
local function PruneOld(l)
    local cutoff = Util.Now() - 180 * 86400
    for week, p in pairs(l.paid) do
        if (tonumber(p.time) or 0) < cutoff then l.paid[week] = nil end
    end
    for week, p in pairs(l.payout) do
        if (tonumber(p.mailed or p.withdrawn) or 0) < cutoff then l.payout[week] = nil end
    end
end

-- The server's lottery results, as last loaded from ServerData.lua.
function Lottery:Server()
    local g = ns:Guild()
    return g and g.lotteryServer
end

---------------------------------------------------------------------------
-- Deposits
---------------------------------------------------------------------------

-- Fold sightings ({name, amount, lo, hi}) into the stored deposits. Returns
-- how many new deposits were added.
function Lottery:MergeSightings(sightings)
    local l = self:State()
    if not l then return 0 end
    table.sort(sightings, function(a, b) return (a.hi - a.lo) < (b.hi - b.lo) end)
    local used, added = {}, 0
    for _, d in ipairs(sightings) do
        local best, bestOverlap
        for i, k in ipairs(l.deposits) do
            if not used[i] and k.amount == d.amount and lower(k.name) == lower(d.name) then
                local o = math.min(k.hi, d.hi) - math.max(k.lo, d.lo)
                if o >= 0 and (not bestOverlap or o > bestOverlap) then best, bestOverlap = i, o end
            end
        end
        if best then
            used[best] = true
            local k = l.deposits[best]
            k.lo, k.hi = math.max(k.lo, d.lo), math.min(k.hi, d.hi)
        elseif #l.deposits < MAX_DEPOSITS then
            l.deposits[#l.deposits + 1] = { name = d.name, amount = d.amount, lo = d.lo, hi = d.hi }
            used[#l.deposits] = true
            added = added + 1
        end
    end
    -- Forget old deposits.
    local cutoff, kept = Util.Now() - KEEP, {}
    for _, d in ipairs(l.deposits) do
        if d.hi >= cutoff then kept[#kept + 1] = d end
    end
    l.deposits = kept
    if added > 0 then ns:Changed("lottery") end
    return added
end

-- Read the guild bank money log. It must have been requested with
-- QueryGuildBankLog and arrived (GUILDBANKLOG_UPDATE) while the vault is open.
function Lottery:ScanLog()
    if not GetNumGuildBankMoneyTransactions or not GetGuildBankMoneyTransaction then return 0 end
    local n = GetNumGuildBankMoneyTransactions() or 0
    local now = Util.Now()
    local sightings = {}
    for i = 1, n do
        local kind, name, amount, years, months, days, hours = GetGuildBankMoneyTransaction(i)
        amount = tonumber(amount)
        if kind == "deposit" and name and name ~= "" and amount and amount > 0
            and (years or 0) == 0 and (months or 0) == 0 then
            local ago = ((days or 0) * 24 + (hours or 0)) * 3600
            sightings[#sightings + 1] = {
                name = Util.FullName(name), amount = amount, lo = now - ago - 3600, hi = now - ago,
            }
        end
    end
    self.lastLogScan = now
    return self:MergeSightings(sightings)
end

-- Note our own deposit the moment it goes through, so it counts even if the
-- money log has scrolled past it before anyone reads the log.
local pendingDeposit
if hooksecurefunc and DepositGuildBankMoney then
    hooksecurefunc("DepositGuildBankMoney", function(amount)
        amount = tonumber(amount)
        if amount and amount > 0 then
            pendingDeposit = { amount = amount, before = GetMoney(), t = Util.Now() }
        end
    end)
end

---------------------------------------------------------------------------
-- Week view
---------------------------------------------------------------------------

-- The open week's entries: the server's, plus deposits this addon saw that
-- the server doesn't know about yet. Each row is { name, first, local }.
function Lottery:CurrentEntries()
    local srv = self:Server()
    local cur = srv and srv.current
    local l = self:State()
    local rows, seen = {}, {}
    for _, name in ipairs(cur and cur.entries or {}) do
        rows[#rows + 1] = { name = name }
        seen[lower(name)] = rows[#rows]
    end
    local start = cur and cur.start or (Util.Now() - 7 * 86400)
    local finish = cur and cur["end"] or math.huge
    local deps = {}
    for _, d in ipairs(l and l.deposits or {}) do
        local w = d.lo + math.floor((d.hi - d.lo) / 2)
        if w >= start and w < finish then deps[#deps + 1] = { d = d, w = w } end
    end
    table.sort(deps, function(a, b) return a.w < b.w end)
    for _, x in ipairs(deps) do
        local row = seen[lower(x.d.name)]
        if not row then
            row = { name = x.d.name, pending = true }
            rows[#rows + 1] = row
            seen[lower(x.d.name)] = row
        end
        row.first = row.first or x.w
        row.total = (row.total or 0) + x.d.amount
    end
    return rows
end

local function WeekLabel(d)
    local t = d and d["end"]
    if not t then return d and d.week or "?" end
    return date("%a %b %d", t)
end
Lottery.WeekLabel = WeekLabel

function Lottery:StatusText()
    local srv = self:Server()
    if not srv or not srv.rules then
        return "No lottery results from the guild server yet. The weekly draw runs on the server, so it needs the uploader."
    end
    if not srv.rules.enabled then return "The weekly lottery is turned off on the guild server." end
    local parts = {}
    local cur = srv.current
    if cur then
        parts[#parts + 1] = string.format("This week: %d %s, %s deposited, prize %s. Draw %s.",
            #(cur.entries or {}), #(cur.entries or {}) == 1 and "entry" or "entries",
            Util.FormatGold(cur.deposited), Util.FormatGold(cur.prize), date("%a %b %d %I:%M %p", cur.drawAt or cur["end"]))
    end
    local last = srv.draws and srv.draws[#srv.draws]
    if last then
        if last.winner and last.winner ~= "" then
            parts[#parts + 1] = string.format("Last winner: %s, %s (%s).", Util.ShortName(last.winner),
                Util.FormatGold(last.prize), self:IsPaid(last) and "paid" or "not paid yet")
        else
            parts[#parts + 1] = "Last week had no entries."
        end
    end
    local banker = self:Banker()
    parts[#parts + 1] = "Banker: " .. (banker and Util.ShortName(banker) or "not set (/sml banker)")
    return table.concat(parts, "  ")
end

function Lottery:IsPaid(d)
    local l = self:State()
    return (d.paid and d.paid > 0) or (l and l.paid[d.week] ~= nil) or false
end

function Lottery:PrintStatus()
    Util.Print(self:StatusText())
    local srv = self:Server()
    local draws = srv and srv.draws or {}
    for i = #draws, math.max(1, #draws - 4), -1 do
        local d = draws[i]
        print(string.format("  Week ending %s: %s, %s of %s deposited, %d %s%s", WeekLabel(d),
            (d.winner and d.winner ~= "") and Util.ShortName(d.winner) or "no winner",
            Util.FormatGold(d.prize), Util.FormatGold(d.deposited), #(d.entries or {}),
            #(d.entries or {}) == 1 and "entry" or "entries",
            (d.winner and d.winner ~= "") and (self:IsPaid(d) and ", paid" or ", unpaid") or ""))
    end
end

function Lottery:ExportCSV()
    local lines = { "Week,Winner,Prize (copper),Deposited (copper),Entries,Paid" }
    local srv = self:Server()
    for _, d in ipairs(srv and srv.draws or {}) do
        lines[#lines + 1] = string.format("%s,\"%s\",%d,%d,%d,%s", d.week or "", d.winner or "",
            d.prize or 0, d.deposited or 0, #(d.entries or {}), self:IsPaid(d) and "yes" or "no")
    end
    return table.concat(lines, "\n")
end

---------------------------------------------------------------------------
-- Server results
---------------------------------------------------------------------------

local function Copy(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, x in pairs(v) do t[k] = Copy(x) end
    return t
end

-- Called by ServerImport with the lottery part of ServerData.lua.
function Lottery:Import(data)
    if type(data) ~= "table" then return end
    local l, g = self:State()
    if not l then return end
    PruneOld(l)
    g.lotteryServer = Copy(data)
    local b = data.banker
    if type(b) == "table" and (tonumber(b.time) or 0) > (l.banker and l.banker.time or 0) then
        l.banker = { name = b.name, time = b.time, by = b.by }
    end
    local last = data.draws and data.draws[#data.draws]
    if last and last.week ~= g.lotteryAnnounced then
        g.lotteryAnnounced = last.week
        if last.winner and last.winner ~= "" then
            Util.Print(string.format("Lottery for the week ending %s: %s wins %s (%d entries).",
                WeekLabel(last), Util.ShortName(last.winner), Util.FormatGold(last.prize), #(last.entries or {})))
        end
    end
    ns:Changed("lottery")
    self:CheckPayout()
end

---------------------------------------------------------------------------
-- Guild Banker
---------------------------------------------------------------------------

function Lottery:Banker()
    local l = self:State()
    local b = l and l.banker
    if b and b.name and b.name ~= "" then return b.name end
    return nil
end

function Lottery:IsBanker()
    local b = self:Banker()
    return b ~= nil and lower(Util.FullName(b)) == lower(Util.PlayerFullName())
end

function Lottery:CanChooseBanker()
    if C_GuildInfo and C_GuildInfo.CanEditOfficerNote then return C_GuildInfo.CanEditOfficerNote() end
    if CanEditOfficerNote then return CanEditOfficerNote() end
    return true
end

-- /sml banker [name | clear]
function Lottery:SetBanker(arg)
    local l = self:State()
    if not l then Util.Print("You are not in a guild.") return end
    if not self:CanChooseBanker() then
        Util.Print("Only officers can choose the Guild Banker.")
        return
    end
    arg = arg or ""
    local name
    if lower(arg) == "clear" or lower(arg) == "none" then
        name = ""
    elseif arg == "" then
        name = Util.PlayerFullName()
    else
        name = Util.FullName(arg)
    end
    l.banker = { name = name, time = Util.Now(), by = Util.PlayerFullName() }
    ns.Sync:Send(table.concat({ "LB", Lottery.PROTOCOL, Util.Clean(name), l.banker.time, Util.Clean(l.banker.by) }, F), "GUILD")
    if name == "" then
        Util.Print("No Guild Banker is set now. Lottery prizes won't be paid until one is.")
    else
        Util.Print(Util.ShortName(name) .. " is now the Guild Banker and will be asked to pay lottery winners.")
    end
    ns:Changed("lottery")
    self:CheckPayout()
end

local function HandleBanker(sender, fields)
    local l = Lottery:State()
    if not l then return end
    local t = tonumber(fields[3]) or 0
    if t > Util.Now() + 86400 or t <= (l.banker and l.banker.time or 0) then return end
    l.banker = { name = fields[2] or "", time = t, by = fields[4] ~= "" and fields[4] or sender }
    ns:Changed("lottery")
    Lottery:CheckPayout()
end

local function HandlePaid(sender, fields)
    local srv = Lottery:Server()
    local week, winner = fields[2], fields[3]
    for _, d in ipairs(srv and srv.draws or {}) do
        if d.week == week and lower(d.winner) == lower(winner) and not (d.paid and d.paid > 0) then
            d.paid = tonumber(fields[5]) or Util.Now()
            d.paidBy = fields[6] ~= "" and fields[6] or sender
            ns:Changed("lottery")
        end
    end
end

-- A member who just logged in asks for data; the Banker tells them who the
-- Banker is, so the setting spreads without the server.
local function HandleHello(sender)
    local l = Lottery:State()
    if not l or not l.banker or not Lottery:IsBanker() then return end
    ns:After(2 + math.random() * 4, function()
        ns.Sync:Send(table.concat({ "LB", Lottery.PROTOCOL, Util.Clean(l.banker.name), l.banker.time,
            Util.Clean(l.banker.by) }, F), "WHISPER", sender)
    end)
end

---------------------------------------------------------------------------
-- Paying the winner
---------------------------------------------------------------------------

local vaultOpen, mailOpen = false, false
local pendingWithdraw, pendingMail

-- The oldest drawn prize that nobody has paid yet.
function Lottery:Due()
    local srv = self:Server()
    for _, d in ipairs(srv and srv.draws or {}) do
        if d.winner and d.winner ~= "" and (tonumber(d.prize) or 0) > 0 and not self:IsPaid(d) then
            return d
        end
    end
    return nil
end

function Lottery:Progress(d)
    local l = self:State()
    l.payout[d.week] = l.payout[d.week] or {}
    local p = l.payout[d.week]
    -- Without a guild vault (bank alt mode) the Banker pays from their own bags.
    if not p.withdrawn and not WithdrawGuildBankMoney then
        p.withdrawn, p.noVault = Util.Now(), true
    end
    return p
end

-- Where to send the mail: bare name on our own realm, Name-Realm elsewhere.
function Lottery:Recipient(winner)
    local short = Util.ShortName(winner)
    local realm = string.match(winner, "^[^%-]+%-(.+)$")
    if not realm or Util.CanonRealm(realm) == Util.CanonRealm(Util.RealmName()) then return short end
    return short .. "-" .. realm
end

function Lottery:CheckPayout()
    local d = self:IsBanker() and self:Due() or nil
    self.due = d
    if not d then
        if self.window then self.window:Hide() end
        return
    end
    self:BuildWindow()
    self.window:Show()
    self:RefreshWindow()
end

function Lottery:Withdraw()
    local d = self.due
    if not d then return end
    local p = self:Progress(d)
    if p.withdrawn or pendingWithdraw then return end
    if not vaultOpen then Util.Print("Open the guild bank first.") return end
    local amount = tonumber(d.prize)
    if CanWithdrawGuildBankMoney and not CanWithdrawGuildBankMoney() then
        Util.Print("Your guild rank can't withdraw gold from the guild bank.")
        return
    end
    local bankMoney = GetGuildBankMoney and GetGuildBankMoney()
    if bankMoney and bankMoney < amount then
        Util.Print("The guild bank only has " .. Util.FormatGold(bankMoney) .. ", not enough for the prize.")
        return
    end
    local limit = GetGuildBankWithdrawMoney and GetGuildBankWithdrawMoney()
    if limit and limit >= 0 and limit < amount then
        Util.Print("You can withdraw only " .. Util.FormatGold(limit) .. " more today. Ask the Guild Master to raise the limit, or try again tomorrow.")
        return
    end
    pendingWithdraw = { week = d.week, before = GetMoney(), amount = amount, t = Util.Now() }
    WithdrawGuildBankMoney(amount)
    self:RefreshWindow()
end

function Lottery:Mail()
    local d = self.due
    if not d then return end
    local p = self:Progress(d)
    if not p.withdrawn or p.mailed or pendingMail then return end
    if not mailOpen then Util.Print("Open a mailbox first.") return end
    local amount = tonumber(d.prize)
    if GetMoney() < amount + POSTAGE then
        Util.Print("You need " .. Util.FormatGold(amount + POSTAGE) .. " on you (the prize plus postage).")
        return
    end
    if ClearSendMail then ClearSendMail() end -- nothing else should ride along
    if SetSendMailMoney(amount) == false then
        Util.Print("The game refused the mail amount.")
        return
    end
    pendingMail = { week = d.week, t = Util.Now() }
    local body = string.format("Congratulations! You won the Silvermyst Smugglers guild bank lottery for the week ending %s: %s.",
        WeekLabel(d), Util.FormatGold(amount))
    SendMail(self:Recipient(d.winner), SUBJECT, body)
    self:RefreshWindow()
end

function Lottery:Finish(d)
    local l = self:State()
    local now, me = Util.Now(), Util.PlayerFullName()
    l.paid[d.week] = { winner = d.winner, amount = d.prize, by = me, time = now }
    d.paid, d.paidBy = now, me
    ns.Sync:Send(table.concat({ "LP", Lottery.PROTOCOL, d.week, Util.Clean(d.winner), d.prize, now, Util.Clean(me) }, F), "GUILD")
    if SendChatMessage then
        SendChatMessage(string.format("Silvermyst lottery: %s won %s for the week ending %s, out of %d %s. Winnings sent by mail. Congratulations!",
            Util.ShortName(d.winner), Util.FormatGold(d.prize), WeekLabel(d), #(d.entries or {}),
            #(d.entries or {}) == 1 and "entry" or "entries"), "GUILD")
    end
    Util.Print("Lottery prize for the week ending " .. WeekLabel(d) .. " is paid.")
    ns:Changed("lottery")
    self:CheckPayout() -- closes the window, or moves on to an older unpaid week
end

local function OnMoney()
    local money = GetMoney()
    if pendingDeposit then
        if money <= pendingDeposit.before - pendingDeposit.amount then
            local t = pendingDeposit.t
            Lottery:MergeSightings({ { name = Util.PlayerFullName(), amount = pendingDeposit.amount, lo = t, hi = t } })
            pendingDeposit = nil
        elseif Util.Now() - pendingDeposit.t > 15 then
            pendingDeposit = nil
        end
    end
    if pendingWithdraw then
        if money >= pendingWithdraw.before + pendingWithdraw.amount then
            local d = Lottery.due
            if d and d.week == pendingWithdraw.week then
                Lottery:Progress(d).withdrawn = Util.Now()
            end
            pendingWithdraw = nil
            Lottery:RefreshWindow()
        elseif Util.Now() - pendingWithdraw.t > 15 then
            pendingWithdraw = nil
            Lottery:RefreshWindow()
        end
    end
end

---------------------------------------------------------------------------
-- Payout window
---------------------------------------------------------------------------

function Lottery:BuildWindow()
    if self.window then return end
    local f = CreateFrame("Frame", "SilvermystLedgerPayout", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(400, 210)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 140)
    f:SetFrameStrata("DIALOG")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    -- No close button and no Escape: it stays until the prize is paid.
    local close = f.CloseButton
    if type(close) ~= "table" then close = _G["SilvermystLedgerPayoutCloseButton"] end
    if type(close) == "table" and close.Hide then close:Hide() end
    f:SetScript("OnHide", function()
        if Lottery.due then
            ns:After(0.5, function() if Lottery.due then f:Show() end end)
        end
    end)

    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.title:SetPoint("TOP", f, "TOP", 0, -5)
    f.title:SetText("Pay the lottery winner")

    f.body = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.body:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -34)
    f.body:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -34)
    f.body:SetJustifyH("LEFT")

    local function Step(y, label, onClick)
        local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(150, 24)
        b:SetPoint("TOPLEFT", f, "TOPLEFT", 16, y)
        b:SetText(label)
        b:SetScript("OnClick", onClick)
        local s = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        s:SetPoint("LEFT", b, "RIGHT", 10, 0)
        s:SetPoint("RIGHT", f, "RIGHT", -14, 0)
        s:SetJustifyH("LEFT")
        b.status = s
        return b
    end
    f.withdraw = Step(-110, "Withdraw Winnings", function() Lottery:Withdraw() end)
    f.mail = Step(-145, "Mail Winnings", function() Lottery:Mail() end)

    f.foot = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.foot:SetPoint("BOTTOM", f, "BOTTOM", 0, 12)
    f.foot:SetText("This window stays open until both steps are done.")
    self.window = f
end

local DONE = "|cff40ff40Done|r"

function Lottery:RefreshWindow()
    local f, d = self.window, self.due
    if not f or not d then return end
    -- Neither mail event came back: let the Banker try again.
    if pendingMail and Util.Now() - pendingMail.t > 30 then pendingMail = nil end
    local p = self:Progress(d)
    f.body:SetText(string.format("%s won the lottery for the week ending %s.\nPrize: %s (%g%% of %s deposited by %d %s).",
        Util.ShortName(d.winner), WeekLabel(d), Util.FormatGold(d.prize), d.percent or 5,
        Util.FormatGold(d.deposited), #(d.entries or {}), #(d.entries or {}) == 1 and "member" or "members"))

    if p.withdrawn then
        f.withdraw:SetEnabled(false)
        f.withdraw.status:SetText(p.noVault and (DONE .. ": no guild vault, paying from your own gold") or DONE)
    elseif pendingWithdraw then
        f.withdraw:SetEnabled(false)
        f.withdraw.status:SetText("Withdrawing...")
    else
        f.withdraw:SetEnabled(vaultOpen)
        f.withdraw.status:SetText(vaultOpen and ("Take " .. Util.FormatGold(d.prize) .. " from the guild bank")
            or "Open the guild bank to use this")
    end

    if p.mailed then
        f.mail:SetEnabled(false)
        f.mail.status:SetText(DONE)
    elseif pendingMail then
        f.mail:SetEnabled(false)
        f.mail.status:SetText("Sending...")
    elseif not p.withdrawn then
        f.mail:SetEnabled(false)
        f.mail.status:SetText("Withdraw the winnings first")
    else
        f.mail:SetEnabled(mailOpen)
        f.mail.status:SetText(mailOpen and ("Send " .. Util.FormatGold(d.prize) .. " to " .. self:Recipient(d.winner))
            or "Open a mailbox to use this")
    end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local function Listen(ev, fn) pcall(ns.On, ns, ev, fn) end
local PIT = Enum and Enum.PlayerInteractionType
local GUILD_BANKER = PIT and PIT.GuildBanker
local MAIL_INFO = PIT and PIT.MailInfo

local logPending = false
local function QueryLogSoon(delay)
    if logPending or not QueryGuildBankLog then return end
    logPending = true
    ns:After(delay or 1, function()
        logPending = false
        if vaultOpen then QueryGuildBankLog(LOG_TAB) end
    end)
end

local function VaultOpened()
    if vaultOpen then return end
    vaultOpen = true
    QueryLogSoon(1)
    Lottery:RefreshWindow()
end
local function VaultClosed()
    vaultOpen = false
    Lottery:RefreshWindow()
end
local function MailOpened() mailOpen = true Lottery:RefreshWindow() end
local function MailClosed() mailOpen = false Lottery:RefreshWindow() end

Listen("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(_, kind)
    if GUILD_BANKER and kind == GUILD_BANKER then VaultOpened() end
    if MAIL_INFO and kind == MAIL_INFO then MailOpened() end
end)
Listen("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
    if GUILD_BANKER and kind == GUILD_BANKER then VaultClosed() end
    if MAIL_INFO and kind == MAIL_INFO then MailClosed() end
end)
Listen("GUILDBANKFRAME_OPENED", VaultOpened)
Listen("GUILDBANKFRAME_CLOSED", VaultClosed)
Listen("GUILDBANKLOG_UPDATE", function() if vaultOpen then Lottery:ScanLog() end end)
Listen("GUILDBANK_UPDATE_MONEY", function() if vaultOpen then QueryLogSoon(2) end end)
Listen("MAIL_SHOW", MailOpened)
Listen("MAIL_CLOSED", MailClosed)
Listen("PLAYER_MONEY", OnMoney)
Listen("MAIL_SEND_SUCCESS", function()
    if not pendingMail then return end
    local d = Lottery.due
    pendingMail = nil
    if d then
        Lottery:Progress(d).mailed = Util.Now()
        Lottery:Finish(d)
    end
end)
Listen("MAIL_FAILED", function()
    if not pendingMail then return end
    pendingMail = nil
    Util.Print("Sending the lottery winnings failed. Check the name and your gold, then try again.")
    Lottery:RefreshWindow()
end)

ns.Sync:Listen("LB", HandleBanker)
ns.Sync:Listen("LP", HandlePaid)
ns.Sync:Listen("H", HandleHello)

ns:On("PLAYER_LOGIN", function()
    -- Server data loads 6 seconds after login; check again after it.
    ns:After(8, function() if IsInGuild() then Lottery:CheckPayout() end end)
end)
