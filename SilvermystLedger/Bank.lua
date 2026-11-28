-- Silvermyst Ledger: guild bank records.
--
-- Two sources are supported, because it is not yet confirmed which one WoW
-- Forever offers:
--   * The guild bank vault (GetGuildBankItemLink and friends). Whoever opens
--     the vault with the addon installed records every tab they can view.
--   * Bank alts. A character marked with /sml bankalt records its bags and
--     bank (the bank when it is opened at a banker).
-- Each snapshot is shared with the guild, so everyone sees the latest one.

local ADDON, ns = ...
local Util = ns.Util

local Bank = {}
ns.Bank = Bank

Bank.GUILD_KEY = "Guild Bank"
local SLOTS_PER_TAB = MAX_GUILDBANK_SLOTS_PER_TAB or 98

local function Banks()
    local g = ns:Guild()
    if not g then return nil end
    g.banks = g.banks or {}
    return g.banks
end
Bank.All = Banks

-- Stable text form of a snapshot's items, to tell whether anything changed.
local function Fingerprint(snap)
    if not snap then return "" end
    return table.concat(ns.Sync:EncodeBankEntries(snap), ",") .. "#" .. tostring(snap.money or 0)
end

local function Store(key, snap)
    local banks = Banks()
    if not banks then return end
    local old = banks[key]
    if old and Fingerprint(old) == Fingerprint(snap) then
        old.checked = Util.Now() -- unchanged, just note we looked
        return
    end
    snap.time = Util.Now()
    snap.checked = snap.time
    banks[key] = snap
    ns:Changed("bank")
    if ns.db.settings.autoSync then ns.Sync:AnnounceBank(key) end
end

---------------------------------------------------------------------------
-- Guild bank vault
---------------------------------------------------------------------------

local vaultOpen = false

function Bank:HasVaultAPI()
    return GetNumGuildBankTabs ~= nil and GetGuildBankItemLink ~= nil
end

function Bank:ScanVault()
    if not vaultOpen or not self:HasVaultAPI() then return end
    local banks = Banks()
    if not banks then return end
    local prev = banks[Bank.GUILD_KEY]
    local snap = {
        source = "guildbank", scannedBy = Util.PlayerFullName(),
        money = GetGuildBankMoney and GetGuildBankMoney() or 0, tabs = {},
    }
    local numTabs = GetNumGuildBankTabs() or 0
    for t = 1, numTabs do
        local name, _, isViewable = GetGuildBankTabInfo(t)
        if isViewable then
            local items = {}
            for slot = 1, SLOTS_PER_TAB do
                local link = GetGuildBankItemLink(t, slot)
                local id = Util.ItemIDFromLink(link)
                if id then
                    local _, count = GetGuildBankItemInfo(t, slot)
                    items[id] = (items[id] or 0) + (count or 1)
                end
            end
            snap.tabs[t] = { name = name, items = items }
        elseif prev and prev.tabs and prev.tabs[t] then
            -- Keep what a higher-ranked member saw in tabs we can't view.
            snap.tabs[t] = prev.tabs[t]
        else
            snap.tabs[t] = { name = name, items = {} }
        end
    end
    Store(Bank.GUILD_KEY, snap)
end

local vaultPending = false
local function ScanVaultSoon()
    if vaultPending then return end
    vaultPending = true
    ns:After(1.5, function()
        vaultPending = false
        Bank:ScanVault()
    end)
end

local function OnVaultOpened()
    vaultOpen = true
    if not Bank:HasVaultAPI() then return end
    -- The server only sends a tab's contents when asked, so ask for each one.
    local numTabs = GetNumGuildBankTabs() or 0
    for t = 1, numTabs do
        ns:After(0.4 * t, function()
            if vaultOpen and QueryGuildBankTab then QueryGuildBankTab(t) end
        end)
    end
    ns:After(0.4 * numTabs + 2, function() Bank:ScanVault() end)
end

local function OnVaultClosed()
    if vaultOpen then Bank:ScanVault() end
    vaultOpen = false
end

---------------------------------------------------------------------------
-- Bank alts
---------------------------------------------------------------------------

local bankOpen = false

function Bank:IsBankAlt()
    local list = ns.db and ns.db.settings.bankAlts
    return list and list[Util.PlayerFullName()] or false
end

function Bank:ToggleBankAlt()
    ns.db.settings.bankAlts = ns.db.settings.bankAlts or {}
    local me = Util.PlayerFullName()
    if ns.db.settings.bankAlts[me] then
        ns.db.settings.bankAlts[me] = nil
        Util.Print(Util.ShortName(me) .. " is no longer a bank alt. Its last snapshot is kept.")
    else
        ns.db.settings.bankAlts[me] = true
        Util.Print(Util.ShortName(me) .. " is now a bank alt. Open your bank at a banker to record it.")
        self:ScanAlt()
    end
end

local function ScanBags(firstBag, lastBag, items)
    for bag = firstBag, lastBag do
        for slot = 1, Util.ContainerNumSlots(bag) do
            local link, count = Util.ContainerItem(bag, slot)
            local id = Util.ItemIDFromLink(link)
            if id then items[id] = (items[id] or 0) + (count or 1) end
        end
    end
end

function Bank:ScanAlt()
    if not self:IsBankAlt() or not IsInGuild() then return end
    local banks = Banks()
    if not banks then return end
    local key = Util.PlayerFullName()
    local prev = banks[key]
    local numBags = NUM_BAG_SLOTS or 4
    local numBankBags = NUM_BANKBAGSLOTS or 6

    local bags = {}
    ScanBags(0, numBags, bags)

    local bankItems
    if bankOpen then
        bankItems = {}
        ScanBags(BANK_CONTAINER or -1, BANK_CONTAINER or -1, bankItems)
        ScanBags(numBags + 1, numBags + numBankBags, bankItems)
    elseif prev and prev.tabs and prev.tabs[2] then
        bankItems = prev.tabs[2].items -- bank not open: keep the last bank scan
    else
        bankItems = {}
    end

    Store(key, {
        source = "bankalt", scannedBy = key, money = GetMoney(),
        tabs = { { name = "Bags", items = bags }, { name = "Bank", items = bankItems } },
    })
end

local altPending = false
local function ScanAltSoon()
    if altPending or not Bank:IsBankAlt() then return end
    altPending = true
    ns:After(2, function()
        altPending = false
        Bank:ScanAlt()
    end)
end

---------------------------------------------------------------------------
-- Display helpers
---------------------------------------------------------------------------

-- Flattened, sorted item rows for one snapshot (or all, when key is nil).
function Bank:Rows(key, filter)
    local banks = Banks() or {}
    filter = filter and string.lower(filter) or ""
    local totals, where = {}, {}
    for k, snap in pairs(banks) do
        if key == nil or key == k then
            for t, tab in pairs(snap.tabs or {}) do
                for id, count in pairs(tab.items or {}) do
                    totals[id] = (totals[id] or 0) + count
                    where[id] = where[id] or {}
                    local label = (k == Bank.GUILD_KEY) and (tab.name or ("Tab " .. t))
                        or (Util.ShortName(k) .. " " .. (tab.name or ""))
                    where[id][label] = true
                end
            end
        end
    end
    local rows = {}
    for id, count in pairs(totals) do
        local name, link, quality = GetItemInfo(id)
        local display = name or ("item:" .. id)
        if filter == "" or string.find(string.lower(display), filter, 1, true) then
            local places = Util.SortedKeys(where[id])
            rows[#rows + 1] = {
                id = id, name = display, link = link, quality = quality or 1,
                count = count, where = table.concat(places, ", "), loaded = name ~= nil,
            }
        end
    end
    table.sort(rows, function(a, b) return a.name < b.name end)
    return rows
end

function Bank:ExportCSV()
    local lines = { "ItemID,Item,Count,Location" }
    for _, r in ipairs(self:Rows(nil, "")) do
        local name = string.gsub(r.name, "\"", "\"\"")
        lines[#lines + 1] = string.format("%d,\"%s\",%d,\"%s\"", r.id, name, r.count, r.where)
    end
    return table.concat(lines, "\n")
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local GUILD_BANKER = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.GuildBanker
local BANKER = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.Banker

-- Newer clients report frames opening through the interaction manager; older
-- ones use dedicated events. Listen for both; unknown events are skipped.
local function Listen(ev, fn) pcall(ns.On, ns, ev, fn) end

Listen("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(_, kind)
    if GUILD_BANKER and kind == GUILD_BANKER then OnVaultOpened() end
    if BANKER and kind == BANKER then bankOpen = true ScanAltSoon() end
end)
Listen("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
    if GUILD_BANKER and kind == GUILD_BANKER then OnVaultClosed() end
    if BANKER and kind == BANKER then Bank:ScanAlt() bankOpen = false end
end)
Listen("GUILDBANKFRAME_OPENED", function() if not vaultOpen then OnVaultOpened() end end)
Listen("GUILDBANKFRAME_CLOSED", OnVaultClosed)
Listen("GUILDBANKBAGSLOTS_CHANGED", ScanVaultSoon)
Listen("GUILDBANK_UPDATE_MONEY", ScanVaultSoon)
Listen("BANKFRAME_OPENED", function() bankOpen = true ScanAltSoon() end)
Listen("BANKFRAME_CLOSED", function() if bankOpen then Bank:ScanAlt() end bankOpen = false end)
Listen("PLAYERBANKSLOTS_CHANGED", ScanAltSoon)
Listen("BAG_UPDATE_DELAYED", ScanAltSoon)
Listen("PLAYER_MONEY", ScanAltSoon)
