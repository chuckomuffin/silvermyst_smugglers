-- Silvermyst Smugglers: storied items, a name and a story tied to one item.
--
-- The game's item can't be changed, so the story is a record of ours that
-- says which item it belongs to: by the id the game gives each single item,
-- on the character that carries it. That id may change when an item goes to
-- somebody else, so the giver's copy writes down who it went to and how, and
-- the taker's copy finds it by what just arrived from them. Where that leaves
-- a doubt, it asks. Two stores under one key: "item" is what its maker wrote,
-- "hold" is who carries it, so that neither overwrites the other.

local _, ns = ...
local Util = ns.Util

local Items = {}
ns.Items = Items

local BAGS, WORN = 5, 19        -- bags 0 to 5, equipment slots 1 to 19
local ATTACHMENTS, TRADE_SLOTS = 16, 6
local EARLY = 120               -- an arrival may be noted this long before the giver's record
local KEEP, MOST = 30 * 86400, 60 -- how long and how many arrivals are remembered

---------------------------------------------------------------------------
-- What we carry
---------------------------------------------------------------------------

local bags = {}                 -- [guid] = { id, bag, slot }  (slot alone: worn)
local scanned = false
local trade = { set = {} }      -- with, open, till; set: our storied items put into it
local mail = { set = {}, taken = {} }

local function Location(at)
    if at.bag then return ItemLocation:CreateFromBagAndSlot(at.bag, at.slot) end
    return ItemLocation:CreateFromEquipmentSlot(at.slot)
end

local function Scan()
    local out, count = {}, 0
    local function Add(id, at)
        local guid = id and Util.Try(C_Item.GetItemGUID, Location(at))
        if guid then
            at.id = id
            out[guid] = at
            count = count + 1
        end
    end
    for bag = 0, BAGS do
        for slot = 1, Util.Try(C_Container.GetContainerNumSlots, bag) or 0 do
            local info = Util.Try(C_Container.GetContainerItemInfo, bag, slot)
            Add(info and Util.Plain(info.itemID), { bag = bag, slot = slot })
        end
    end
    for slot = 1, WORN do Add(Util.Try(GetInventoryItemID, "player", slot), { slot = slot }) end
    return out, count
end

local function Locked(guid)
    local at = bags[guid]
    return at and at.bag and Util.Try(C_Item.IsLocked, Location(at)) or false
end

-- Kept per character: which items were here, and what came from whom.
local function Memory()
    local me = Util.Me()
    if not me then return { known = {}, arrivals = {} } end
    ns.db.carried = ns.db.carried or {}
    ns.db.carried[me] = ns.db.carried[me] or { arrivals = {} }
    return ns.db.carried[me]
end

---------------------------------------------------------------------------
-- Records
---------------------------------------------------------------------------

local function Hold(key) return ns.Store:Get("hold", key) end

local function PutHold(key, change)
    local old, rec = Hold(key) or {}, {}
    for _, f in ipairs(ns.Store.SCHEMA.hold) do rec[f[1]] = old[f[1]] end
    for k, v in pairs(change) do rec[k] = v end
    ns.Store:Put("hold", key, rec)
end

local function Names(hold)
    local names = Util.Split(hold.past or "", ",")
    if names[1] == "" then table.remove(names, 1) end
    return names
end

local function Past(hold, name)
    local names = Names(hold)
    if name ~= "" and names[#names] ~= name then names[#names + 1] = name end
    while #table.concat(names, ",") > 560 do table.remove(names, 2) end -- (the first keeper stays)
    return table.concat(names, ",")
end

local list, byGuid
local function Forget() list, byGuid = nil, nil end
ns:Listen("item", Forget)
ns:Listen("hold", Forget)

-- { key, rec, hold } of every story there is, by name.
function Items:List()
    if list then return list end
    list, byGuid = {}, {}
    for key, rec in pairs(ns.Store:All("item")) do
        local hold = Hold(key)
        if rec.deleted ~= 1 and hold then
            local item = { key = key, rec = rec, hold = hold }
            list[#list + 1] = item
            if hold.guid ~= "" then byGuid[hold.guid] = item end
        end
    end
    table.sort(list, function(a, b)
        if a.rec.name ~= b.rec.name then return a.rec.name < b.rec.name end
        return a.key < b.key
    end)
    return list
end

local function Mine()
    local out, me = {}, Util.Me()
    for _, item in ipairs(Items:List()) do
        if item.hold.owner == me then out[#out + 1] = item end
    end
    return out
end

function Items:IsMine(item) return ns:Active() and item.hold.owner == Util.Me() end
function Items:IsHere(item) return bags[item.hold.guid] ~= nil end
function Items:CanEdit(item) return ns:Active() and (item.rec.author == Util.Me() or ns:IsOfficer()) end
function Items:CanGive(item) return self:CanEdit(item) or self:IsMine(item) end

-- The item on the cursor or in a slot: guid, id, name. Nil and why, if it
-- can't carry a story.
function Items:Look(location)
    local guid = location and Util.Try(C_Item.GetItemGUID, location)
    bags = Scan()
    if not guid or not bags[guid] then return nil, "Use an item from your bags." end
    if (Util.Try(C_Item.GetItemMaxStackSize, location) or 1) > 1 then
        return nil, "Items that stack can't carry a story: the game doesn't tell one from another."
    end
    return guid, bags[guid].id, Util.Try(C_Item.GetItemName, location) or ""
end

-- key: a story to change, or nil for a new one, tied to the item guid.
function Items:Save(key, name, story, guid, id, base)
    if not ns:Active() then return nil, "Only characters in " .. ns.GUILD .. " can write item stories." end
    name = Util.Clean(name, 60)
    if name == "" then return nil, "Give the item a name." end
    local old = key and ns.Store:Get("item", key)
    if key then
        if not old or not self:CanEdit({ rec = old }) then return nil, "Only its writer or an officer can change this story." end
        id, base = old.id, old.base
    else
        if not guid then return nil, "Put an item in the slot first." end
        self:List()
        if byGuid[guid] and byGuid[guid].hold.owner == Util.Me() then return nil, "That item already carries a story." end
        key = ns.Store:NewKey()
    end
    if not old then
        PutHold(key, { owner = Util.Me(), guid = guid, open = 0, how = "", giver = "", sent = Util.Now(), past = "" })
    end
    ns.Store:Put("item", key, {
        author = old and old.author or Util.Me(), id = id, base = Util.Clean(base, 80),
        name = name, story = Util.Clean(story, 500, true), time = old and old.time or Util.Now(),
    })
    return key
end

function Items:Delete(key)
    local rec = ns.Store:Get("item", key)
    if not rec or not self:CanGive({ rec = rec, hold = Hold(key) or { owner = "" } }) then return false end
    ns.Store:Put("item", key, {
        author = rec.author, id = rec.id, base = "", name = rec.name, story = "",
        time = rec.time, deleted = 1,
    })
    return true
end

-- A name as the guild's roster writes it, however it was typed.
local function Proper(name)
    name = Util.Name(name)
    if not name then return nil end
    for member in pairs(ns:Members()) do
        if member:lower() == name:lower() then return member, true end
    end
    return Util.Clean(name, 60):gsub(",", " "), false
end

-- Somebody has it who wasn't given it through a trade or a mail we saw. They
-- then choose which of their items it is.
function Items:Give(key, to)
    local item
    for _, i in ipairs(self:List()) do if i.key == key then item = i end end
    if not item or not self:CanGive(item) then return false, "Only its writer, its keeper or an officer can do that." end
    local name, member = Proper(to)
    if not member then return false, "Nobody in the guild has that name." end
    if name == item.hold.owner then return false, name .. " has it already." end
    PutHold(key, { owner = name, guid = "", open = 1, how = "g", giver = Util.Me(), sent = Util.Now(),
        past = Past(item.hold, item.hold.owner) })
    return true
end

local function Claim(item, guid, change)
    change = change or {}
    change.guid, change.open = guid, 0
    PutHold(item.key, change)
    local arrivals = Memory().arrivals
    for i = #arrivals, 1, -1 do if arrivals[i].guid == guid then table.remove(arrivals, i) end end
end

-- By hand: this is the one.
function Items:Pick(key, location)
    local guid, id, base = self:Look(location)
    if not guid then return false, id end
    for _, item in ipairs(self:List()) do
        if item.key == key and self:IsMine(item) then
            if item.rec.id ~= id then
                return false, "That is " .. (base ~= "" and base or "another item") .. ", not " .. item.rec.base .. "."
            end
            if byGuid[guid] and byGuid[guid].key ~= key and byGuid[guid].hold.owner == Util.Me() then
                return false, "That item already carries another story."
            end
            Claim(item, guid)
            return true
        end
    end
    return false, "Only its keeper can do that."
end

---------------------------------------------------------------------------
-- Giving: a storied item of ours was in a trade or a mail, and is gone
---------------------------------------------------------------------------

local function HandOver(set, to, how)
    local name, member = Proper(to)
    if not name or not next(set) then return end
    local function Check(last)
        bags = Scan()
        for key, guid in pairs(set) do
            local item
            for _, i in ipairs(Mine()) do if i.key == key then item = i end end
            if item and item.hold.open ~= 1 and not bags[guid] then
                set[key] = nil
                PutHold(key, { owner = name, open = 1, how = how, giver = Util.Me(), sent = Util.Now(),
                    past = Past(item.hold, Util.Me()) })
                ns:Print(item.rec.name .. (how == "m" and " is on its way to " or " went to ") .. name
                    .. (member and ", and its story with it."
                    or ". " .. name .. " isn't in the guild, so its story stays in the records."))
            end
        end
        if not last and next(set) then ns:After(4, function() Check(true) end) end
    end
    ns:After(1.5, function() Check(false) end)
end

-- Notes which of our storied items are locked while a slot of the trade or
-- the mail shows an item of that kind.
local function Note(set, slots, idOf)
    if not ns:Active() then return end
    local there = {}
    for i = 1, slots do
        local id = idOf(i)
        if id then there[id] = true end
    end
    if not next(there) then return end
    bags = Scan()
    for _, item in ipairs(Mine()) do
        if item.hold.open ~= 1 and there[item.rec.id] and Locked(item.hold.guid) then set[item.key] = item.hold.guid end
    end
end

local function NoteTrade()
    Note(trade.set, TRADE_SLOTS, function(i) return (select(8, Util.Try(GetTradePlayerItemInfo, i))) end)
end

ns:On("TRADE_SHOW", function()
    local shown = TradeFrameRecipientNameText and Util.Try(TradeFrameRecipientNameText.GetText, TradeFrameRecipientNameText)
    trade = { with = Util.UnitName("NPC") or Util.Name(shown), open = true, set = {} }
    NoteTrade()
end)
ns:On("TRADE_PLAYER_ITEM_CHANGED", NoteTrade)
ns:On("TRADE_ACCEPT_UPDATE", NoteTrade)
ns:On("TRADE_CLOSED", function()
    if not trade.open then return end -- (it can come twice)
    trade.open, trade.till = false, Util.Now() + 6
    HandOver(trade.set, trade.with, "t")
    trade.set = {}
end)

local function NoteMail()
    Note(mail.set, ATTACHMENTS, function(i) return (select(2, Util.Try(GetSendMailItem, i))) end)
end
ns:On("MAIL_SEND_INFO_UPDATE", NoteMail)
ns:On("MAIL_SEND_SUCCESS", function()
    local sent = mail.sending
    mail.sending = nil
    if sent then HandOver(sent.set, sent.to, "m") end
end)
ns:On("MAIL_FAILED", function() mail.sending = nil end)
ns:On("MAIL_CLOSED", function() mail.set = {} end)

---------------------------------------------------------------------------
-- Taking: what came into the bags, and from whom
---------------------------------------------------------------------------

local function Taken(index, only)
    local _, _, sender, _, _, _, _, _, _, returned = Util.Try(GetInboxHeaderInfo, index)
    sender = Util.Name(sender)
    if not sender then return end
    -- How many of each kind of item this sender has waiting here.
    local count = {}
    for m = 1, Util.Try(GetInboxNumItems) or 0 do
        if Util.Name((select(3, Util.Try(GetInboxHeaderInfo, m)))) == sender then
            for i = 1, ATTACHMENTS do
                local id = select(2, Util.Try(GetInboxItem, m, i))
                if id then count[id] = (count[id] or 0) + 1 end
            end
        end
    end
    for i = 1, ATTACHMENTS do
        local id
        if not only or only == i then id = select(2, Util.Try(GetInboxItem, index, i)) end
        if id then
            table.insert(mail.taken, { id = id, from = sender, back = returned and true or false, at = Util.Now(),
                more = (count[id] or 0) > 1 or nil })
        end
    end
end

-- Which mail an item that just arrived came from.
local function FromMail(id)
    for i, t in ipairs(mail.taken) do
        if t.id == id and Util.Now() - t.at < 60 then return table.remove(mail.taken, i) end
    end
end

local asked = {}

-- Finds the items given to us among those that arrived.
local function Match()
    if not scanned or not ns:Active() then return end
    local arrivals, waiting = Memory().arrivals, {}
    for _, item in ipairs(Mine()) do
        if item.hold.open == 1 then waiting[#waiting + 1] = item end
    end
    for _, item in ipairs(waiting) do
        local hold = item.hold
        local fits, rivals, doubt = {}, 0, false
        for _, a in ipairs(arrivals) do
            if a.id == item.rec.id and a.from == hold.giver and a.how == hold.how and a.at >= hold.sent - EARLY and bags[a.guid] then
                fits[#fits + 1] = a.guid
                doubt = doubt or a.more
            end
        end
        for _, other in ipairs(waiting) do
            if other.rec.id == item.rec.id and other.hold.giver == hold.giver and other.hold.how == hold.how then rivals = rivals + 1 end
        end
        if hold.guid ~= "" and bags[hold.guid] then
            Claim(item, hold.guid) -- (it kept its id)
            ns:Print(item.rec.name .. " is now in your keeping. Its story shows when you point at it.")
        elseif #fits == 1 and rivals == 1 and not doubt then
            Claim(item, fits[1])
            ns:Print(item.rec.name .. " is now in your keeping. Its story shows when you point at it.")
        elseif (#fits > 0 or hold.how == "g") and asked[item.key] ~= hold.sent then
            asked[item.key] = hold.sent
            ns:Print(item.rec.name .. " is now in your keeping, but it isn't clear which of your items it is. "
                .. "Type /sms items to choose it.")
        end
    end
end

local function Look()
    if not ns:Active() or not C_Item or not C_Container then return end
    local count
    bags, count = Scan()
    if count == 0 then return end
    local memory, now = Memory(), Util.Now()
    local known, fresh = memory.known, {}
    if known then
        for guid, at in pairs(bags) do
            if not known[guid] then
                local from, how, more
                if trade.with and (trade.open or now <= (trade.till or 0)) then
                    from, how = trade.with, "t"
                else
                    local letter = FromMail(at.id)
                    if letter then from, how, more = letter.from, letter.back and "b" or "m", letter.more end
                end
                if from then
                    table.insert(memory.arrivals, { guid = guid, id = at.id, from = from, how = how, at = now, more = more })
                else
                    fresh[at.id] = fresh[at.id] or {}
                    table.insert(fresh[at.id], guid)
                end
            end
        end
        -- One of ours is gone and an unknown one of its kind is there in the
        -- same moment: the game gave it a new id.
        for _, item in ipairs(Mine()) do
            local new = fresh[item.rec.id]
            if item.hold.open ~= 1 and known[item.hold.guid] and not bags[item.hold.guid] and new and #new == 1 then
                Claim(item, new[1])
                ns.db.idsChange = true
            end
        end
    end
    memory.known = {}
    for guid in pairs(bags) do memory.known[guid] = true end
    -- Given away, and here again (a mail that came back, or it never left).
    local function Back(item, guid)
        local past = Names(item.hold)
        if past[#past] == Util.Me() then table.remove(past) end
        Claim(item, guid, { owner = Util.Me(), past = table.concat(past, ",") })
        ns:Print(item.rec.name .. " came back to you.")
    end
    for _, item in ipairs(Items:List()) do
        local h = item.hold
        if h.open == 1 and h.how ~= "g" and h.giver == Util.Me() and h.owner ~= Util.Me() and bags[h.guid] then Back(item, h.guid) end
    end
    for i = #memory.arrivals, 1, -1 do
        local a = memory.arrivals[i]
        if a.how == "b" then
            local back = {}
            for _, item in ipairs(Items:List()) do
                local h = item.hold
                if h.open == 1 and h.how == "m" and h.giver == Util.Me() and item.rec.id == a.id then back[#back + 1] = item end
            end
            if #back == 1 then Back(back[1], a.guid) end
        end
        if memory.arrivals[i] == a and now - a.at > KEEP then table.remove(memory.arrivals, i) end
    end
    while #memory.arrivals > MOST do table.remove(memory.arrivals, 1) end
    scanned = true
    Match()
end

local due, started = false, false
local function Soon()
    if due or not started then return end
    due = true
    ns:After(0.3, function() due = false Look() end)
end
ns:On("BAG_UPDATE_DELAYED", Soon)
ns:On("PLAYER_EQUIPMENT_CHANGED", Soon)
ns:Listen("item", function(_, _, remote) if remote then Soon() end end)
ns:Listen("hold", function(_, _, remote) if remote then Soon() end end)

ns:Listen("ready", function()
    ns:After(5, function() started = true Soon() end)
    if not hooksecurefunc then return end
    if SendMail then
        hooksecurefunc("SendMail", function(to)
            NoteMail()
            mail.sending, mail.set = { to = to, set = mail.set }, {}
        end)
    end
    if TakeInboxItem then hooksecurefunc("TakeInboxItem", function(index, i) Taken(index, i or 1) end) end
    if AutoLootMailItem then hooksecurefunc("AutoLootMailItem", function(index) Taken(index) end) end
end)

---------------------------------------------------------------------------
-- The tooltip
---------------------------------------------------------------------------

-- The one story of that kind that somebody carries. The game gives no id for
-- somebody else's item, so this goes by its kind, and the tooltip says so.
local function Carried(owner, id, open)
    local found
    for _, item in ipairs(Items:List()) do
        if item.rec.id == id and item.hold.owner == owner and (item.hold.open == 1) == open then
            if found then return nil end
            found = item
        end
    end
    return found
end

function Items:For(guid, id, getter, args)
    self:List()
    local item = guid and byGuid[guid]
    if item then return item, true end
    if not id or not args then return nil end
    if getter == "GetInventoryItem" then
        local who = Util.UnitName(args[1])
        return who and who ~= Util.Me() and Carried(who, id, false) or nil
    elseif getter == "GetTradeTargetItem" then
        return trade.with and Carried(trade.with, id, false)
    elseif getter == "GetInboxItem" then
        local _, _, sender = Util.Try(GetInboxHeaderInfo, args[1])
        item = Carried(Util.Me(), id, true)
        return item and item.hold.giver == Util.Name(sender) and item or nil
    end
end

function Items:Keepers(item) return Names(item.hold) end

local function Tooltip(tooltip, tip)
    if not ns:Active() or type(tip) ~= "table" or not tooltip.AddLine then return end
    local info = tooltip.GetPrimaryTooltipInfo and Util.Try(tooltip.GetPrimaryTooltipInfo, tooltip)
    -- (Only for the item the tooltip is of, not one shown inside it.)
    if info and info.tooltipData and info.tooltipData ~= tip then info = nil end
    local item, sure = Items:For(Util.Plain(tip.guid), Util.Plain(tip.id), info and info.getterName, info and info.getterArgs)
    if not item then return end
    tooltip:AddLine(" ")
    tooltip:AddLine("\"" .. item.rec.name .. "\"", 0.95, 0.80, 0.45, true)
    if item.rec.story ~= "" then tooltip:AddLine(item.rec.story, 0.90, 0.87, 0.78, true) end
    local past = Items:Keepers(item)
    if #past > 0 then tooltip:AddLine("Once carried by " .. Util.List(past), 0.65, 0.65, 0.62, true) end
    tooltip:AddLine("Story by " .. item.rec.author, 0.65, 0.65, 0.62, true)
    if not sure then tooltip:AddLine("(Matched by who has it and the kind of item.)", 0.65, 0.65, 0.62, true) end
end

ns:Listen("ready", function()
    if not (TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType) then return end
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(...) Util.Try(Tooltip, ...) end)
end)

function Items:Describe()
    local here, mine = 0, Mine()
    for _, item in ipairs(mine) do if self:IsHere(item) then here = here + 1 end end
    return #self:List() .. " stories, " .. #mine .. " with you, " .. here .. " of them in your bags or worn"
        .. (ns.db.idsChange and "; the game has changed an item's id" or "")
end
