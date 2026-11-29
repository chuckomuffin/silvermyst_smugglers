-- Silvermyst Ledger: shared helpers and API compatibility shims.
-- Written against the modern Classic client API (WoW Forever 1.60.x, Interface 16001)
-- with fallbacks so it also loads on Classic Era (1.15.x).

local ADDON, ns = ...
ns.ADDON = ADDON

local Util = {}
ns.Util = Util

-- Field separators for addon messages. These characters never appear in
-- character names, item IDs or numbers, and are safe in addon chat.
Util.FIELD = "^"
Util.LIST = ","
Util.PAIR = ":"

function Util.Print(...)
    local msg = strjoin and strjoin(" ", tostringall(...)) or table.concat({ ... }, " ")
    DEFAULT_CHAT_FRAME:AddMessage("|cff8fd0ffSilvermyst Ledger:|r " .. msg)
end

-- Split a string on a single literal separator character. Keeps empty fields.
function Util.Split(str, sep)
    local out = {}
    if str == nil then return out end
    local start = 1
    while true do
        local i = string.find(str, sep, start, true)
        if not i then
            out[#out + 1] = string.sub(str, start)
            break
        end
        out[#out + 1] = string.sub(str, start, i - 1)
        start = i + 1
    end
    return out
end

-- Strip anything that would break our message format out of free text.
function Util.Clean(str)
    if str == nil then return "" end
    str = tostring(str)
    return (string.gsub(str, "[%^,:|\n\r]", ""))
end

function Util.RealmName()
    if GetNormalizedRealmName then
        local r = GetNormalizedRealmName()
        if r and r ~= "" then return Util.CanonRealm(r) end
    end
    local r = GetRealmName and GetRealmName() or ""
    return Util.CanonRealm(r)
end

-- Realm names can arrive written differently ("Silver Hand", "SilverHand",
-- "Silver-Hand"), so strip everything but letters and digits.
function Util.CanonRealm(realm)
    return (string.gsub(realm or "", "[%s%-'%.]", ""))
end

-- Store characters under one canonical spelling so roster names and addon
-- message senders line up: "Name-Realm", or just "Name" when the game reports
-- no realm at all (WoW Forever's mega-realms do this). Names may contain spaces.
function Util.FullName(name)
    if not name then return nil end
    local short, realm = string.match(name, "^([^%-]+)%-?(.*)$")
    if not short then return nil end
    short = string.gsub(short, "^%s+", "")
    short = string.gsub(short, "%s+$", "")
    if short == "" then return nil end
    realm = Util.CanonRealm(realm)
    if realm == "" then realm = Util.CanonRealm(Util.RealmName()) end
    if realm == "" then return short end
    return short .. "-" .. realm
end

function Util.ShortName(full)
    if not full then return "?" end
    return (string.match(full, "^([^%-]+)")) or full
end

function Util.PlayerFullName()
    local name, realm = UnitFullName and UnitFullName("player")
    if not name then name = UnitName("player") end
    return Util.FullName(name .. "-" .. (realm or ""))
end

function Util.GuildKey()
    local guildName = GetGuildInfo("player")
    if not guildName then return nil end
    local realm = Util.RealmName()
    if realm == "" then return guildName end
    return guildName .. "-" .. realm
end

function Util.Now()
    return (GetServerTime and GetServerTime()) or time()
end

function Util.Ago(ts)
    if not ts or ts == 0 then return "never" end
    local d = Util.Now() - ts
    if d < 0 then d = 0 end
    if d < 90 then return "just now" end
    if d < 3600 then return math.floor(d / 60) .. "m ago" end
    if d < 86400 * 2 then return math.floor(d / 3600) .. "h ago" end
    return math.floor(d / 86400) .. "d ago"
end

function Util.ItemIDFromLink(link)
    if not link then return nil end
    local id = string.match(link, "item:(%d+)")
    return id and tonumber(id) or nil
end

function Util.FormatMoney(copper)
    copper = tonumber(copper) or 0
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    return string.format("%dg %ds %dc", g, s, c)
end

-- Shorter money text for chat and labels: "12g 5s", "40s", "0g".
function Util.FormatGold(copper)
    copper = math.floor(tonumber(copper) or 0)
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. "g" end
    if s > 0 then parts[#parts + 1] = s .. "s" end
    if c > 0 then parts[#parts + 1] = c .. "c" end
    if #parts == 0 then return "0g" end
    return table.concat(parts, " ")
end

-- Container API: C_Container on modern clients, globals on older ones.
function Util.ContainerNumSlots(bag)
    if C_Container and C_Container.GetContainerNumSlots then
        return C_Container.GetContainerNumSlots(bag) or 0
    end
    return GetContainerNumSlots and GetContainerNumSlots(bag) or 0
end

-- Returns itemLink, stackCount for a bag slot (or nil).
function Util.ContainerItem(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info then return info.hyperlink, info.stackCount or 1 end
        return nil
    end
    if GetContainerItemInfo then
        local _, count, _, _, _, _, link = GetContainerItemInfo(bag, slot)
        if link then return link, count or 1 end
    end
    return nil
end

function Util.RequestGuildRoster()
    if C_GuildInfo and C_GuildInfo.GuildRoster then
        C_GuildInfo.GuildRoster()
    elseif GuildRoster then
        GuildRoster()
    end
end

function Util.RegisterPrefix(prefix)
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
        return C_ChatInfo.RegisterAddonMessagePrefix(prefix)
    elseif RegisterAddonMessagePrefix then
        return RegisterAddonMessagePrefix(prefix)
    end
end

function Util.SendAddon(prefix, msg, channel, target)
    if C_ChatInfo and C_ChatInfo.SendAddonMessage then
        return C_ChatInfo.SendAddonMessage(prefix, msg, channel, target)
    elseif SendAddonMessage then
        return SendAddonMessage(prefix, msg, channel, target)
    end
end

function Util.SortedKeys(t, cmp)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, cmp)
    return keys
end
