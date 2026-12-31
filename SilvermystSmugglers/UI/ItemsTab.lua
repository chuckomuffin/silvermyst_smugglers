-- Silvermyst Smugglers: the Items tab, for items that carry a story.

local _, ns = ...
local W, Util, Items = ns.Widgets, ns.Util, ns.Items
local COLORS, UI = W.COLORS, ns.UI

local TAB = 5
local list, form, detail, picked, editing
local HOW = { t = "given in a trade", m = "sent by mail", g = "handed over" }

local function IconOf(id)
    local _, _, _, _, icon = Util.Try(C_Item and C_Item.GetItemInfoInstant, id)
    return icon or Util.Icon("INV_Misc_QuestionMark")
end

local function Label(parent, text, x, y)
    local l = W.Text(parent, 11, "soft")
    l:SetPoint("TOPLEFT", x, y)
    l:SetText(text)
    return l
end

-- A slot to drop an item from the bags on. took(location) gets it.
local function Slot(parent, took)
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(44, 44)
    W.Fill(b, "field", "edge")
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 3, -3)
    b.icon:SetPoint("BOTTOMRIGHT", -3, 3)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    local function Drop()
        local location = Util.Try(C_Cursor and C_Cursor.GetCursorItem)
        if not location then return end
        took(location)
        ClearCursor()
    end
    b:SetScript("OnReceiveDrag", Drop)
    b:SetScript("OnClick", Drop)
    return b
end

local function BuildForm(page)
    form = W.Panel(page, "panel")
    form:SetPoint("TOPLEFT", 350, 0)
    form:SetPoint("BOTTOMRIGHT")
    form.title = W.Title(form, 18)
    form.title:SetPoint("TOPLEFT", 16, -14)
    form.slot = Slot(form, function(location)
        if editing.key then return end
        local guid, id, base = Items:Look(location)
        if not guid then form.error:SetText(id) return end
        editing.guid, editing.id, editing.base = guid, id, base
        form.slot.icon:SetTexture(IconOf(id))
        form.base:SetText(base)
        form.error:SetText("")
    end)
    form.slot:SetPoint("TOPLEFT", 16, -46)
    form.base = W.Text(form, 13, "text")
    form.base:SetPoint("LEFT", form.slot, "RIGHT", 12, 0)
    form.base:SetWidth(390)
    Label(form, "Its name", 16, -104)
    form.name = W.Input(form, 458, 60)
    form.name:SetPoint("TOPLEFT", 16, -119)
    Label(form, "Its story", 16, -156)
    form.story = W.TextArea(form, 13, 500)
    form.story:SetPoint("TOPLEFT", 16, -171)
    form.story:SetSize(458, 190)
    form.error = W.Text(form, 12, "bad")
    form.error:SetPoint("BOTTOMLEFT", 16, 48)
    form.error:SetWidth(458)
    local save = W.Button(form, "Save story", 110, function()
        local key, why = Items:Save(editing.key, form.name:GetText(), form.story.box:GetText(), editing.guid, editing.id, editing.base)
        if not key then form.error:SetText(why) return end
        editing, picked = nil, key
        UI:Open(TAB)
    end)
    save:SetPoint("BOTTOMLEFT", 16, 14)
    local cancel = W.Button(form, "Cancel", 80, function() editing = nil UI:Open(TAB) end)
    cancel:SetPoint("LEFT", save, "RIGHT", 8, 0)
end

function UI:EditItem(key)
    local rec = key and ns.Store:Get("item", key)
    editing = { key = rec and key }
    self:Open(TAB)
    if not form then return end
    form.title:SetText(rec and "Change this story" or "Give an item a story")
    form.slot.icon:SetTexture(rec and IconOf(rec.id) or nil)
    form.base:SetText(rec and rec.base or "Drag an item here from your bags.")
    form.name:SetText(rec and rec.name or "")
    form.story:SetText(rec and rec.story or "")
    form.error:SetText("")
end

function UI:ShowItem(key)
    editing, picked = nil, key
    self:Open(TAB)
end

local function BuildDetail(page)
    detail = W.Panel(page, "panel")
    detail:SetPoint("TOPLEFT", 350, 0)
    detail:SetPoint("BOTTOMRIGHT")
    detail.icon = detail:CreateTexture(nil, "ARTWORK")
    detail.icon:SetSize(48, 48)
    detail.icon:SetPoint("TOPLEFT", 20, -20)
    detail.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    detail.name = W.Title(detail, 24)
    detail.name:SetPoint("TOPLEFT", 82, -20)
    detail.name:SetWidth(390)
    detail.base = W.Text(detail, 12, "soft")
    detail.base:SetPoint("TOPLEFT", 82, -50)
    local function Words(size, color, y)
        local t = W.Text(detail, size, color)
        t:SetPoint("TOPLEFT", 20, y)
        t:SetWidth(450)
        t:SetWordWrap(true)
        t:SetSpacing(4)
        return t
    end
    detail.story = Words(13, "text", -88)
    detail.story:SetMaxLines(10) -- (the tooltip has all of it)
    detail.keeper = Words(12, "text", -262)
    detail.past = Words(11, "soft", -282)
    detail.slot = Slot(detail, function(location)
        local ok, why = Items:Pick(picked, location)
        detail.note:SetText(ok and "" or why)
    end)
    detail.slot:SetPoint("TOPLEFT", 20, -328)
    detail.ask = W.Text(detail, 12, "gold")
    detail.ask:SetPoint("LEFT", detail.slot, "RIGHT", 12, 0)
    detail.ask:SetWidth(390)
    detail.ask:SetWordWrap(true)
    detail.give = Label(detail, "Somebody else has it?", 20, -388)
    detail.to = W.Input(detail, 200, 60)
    detail.to:SetPoint("LEFT", detail.give, "RIGHT", 8, 0)
    detail.hand = W.Button(detail, "They have it", 100, function()
        local ok, why = Items:Give(picked, detail.to:GetText())
        detail.note:SetText(ok and "" or why)
        if ok then detail.to:SetText("") end
    end)
    detail.hand:SetPoint("LEFT", detail.to, "RIGHT", 8, 0)
    detail.note = W.Text(detail, 12, "bad")
    detail.note:SetPoint("BOTTOMLEFT", 200, 20)
    detail.note:SetWidth(280)
    detail.edit = W.Button(detail, "Change", 80, function() UI:EditItem(picked) end)
    detail.edit:SetPoint("BOTTOMLEFT", 20, 14)
    detail.remove = W.SureButton(detail, "Remove", 80, function() Items:Delete(picked) end)
    detail.remove:SetPoint("BOTTOMLEFT", 108, 14)
end

local function Refresh()
    local items = Items:List()
    list:SetItems(items)
    form:SetShown(editing ~= nil)
    local item
    for _, i in ipairs(items) do if i.key == picked then item = i end end
    detail:SetShown(editing == nil and item ~= nil)
    if not detail:IsShown() then return end
    local rec, hold = item.rec, item.hold
    local open, mine = hold.open == 1, Items:IsMine(item)
    if detail.key ~= item.key then
        detail.key = item.key
        detail.note:SetText("")
        detail.to:SetText("")
    end
    detail.icon:SetTexture(IconOf(rec.id))
    detail.name:SetText(rec.name)
    detail.base:SetText(rec.base .. "  ·  story by " .. rec.author)
    detail.story:SetText(rec.story ~= "" and rec.story or "No story yet.")
    detail.keeper:SetText((open and "On its way to " or "Carried by ") .. hold.owner .. " since " .. date("%b %d, %Y", hold.sent)
        .. (HOW[hold.how] and ", " .. HOW[hold.how] .. " by " .. hold.giver or ""))
    local past = Items:Keepers(item)
    detail.past:SetText(#past > 0 and "Once carried by " .. Util.List(past) or "")
    local lost = mine and not Items:IsHere(item)
    detail.slot:SetShown(mine)
    detail.ask:SetShown(mine)
    detail.ask:Color(lost and "gold" or "soft")
    detail.ask:SetText(open and "If you have it, drag it here from your bags to show which one it is."
        or lost and "It isn't in your bags. If you have it and its tooltip lost the story, drag it here."
        or "If the story is on the wrong item, drag the right one here from your bags.")
    for _, f in ipairs({ detail.give, detail.to, detail.hand }) do f:SetShown(Items:CanGive(item)) end
    detail.edit:SetShown(Items:CanEdit(item))
    detail.remove:SetShown(Items:CanGive(item))
end

local function Build(page)
    local new = W.Button(page, "Give an item a story", 160, function() UI:EditItem(nil) end)
    new:SetPoint("TOPLEFT")
    list = W.List(page, 46, function(row)
        W.Fill(row, "panel", "edge")
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(30, 30)
        row.icon:SetPoint("LEFT", 8, 0)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.name = W.Text(row, 13, "text")
        row.name:SetPoint("TOPLEFT", 48, -8)
        row.name:SetPoint("RIGHT", -8, 0)
        row.keeper = W.Text(row, 11, "soft")
        row.keeper:SetPoint("BOTTOMLEFT", 48, 7)
        row.keeper:SetPoint("RIGHT", -8, 0)
        row:SetScript("OnClick", function(self) UI:ShowItem(self.item.key) end)
    end, function(row, item)
        local open = item.hold.open == 1
        row.icon:SetTexture(IconOf(item.rec.id))
        row.name:SetText(item.rec.name)
        row.keeper:SetText((open and "On its way to " or "Carried by ") .. item.hold.owner)
        row.keeper:Color(open and Items:IsMine(item) and "gold" or "soft")
        row:SetBackdropBorderColor(unpack(COLORS[item.key == picked and "gold" or "edge"]))
    end)
    list:SetPoint("TOPLEFT", 0, -34)
    list:SetPoint("BOTTOM")
    list:SetWidth(336)
    list.empty:SetText("No storied items yet. Give a sword a name, or a letter a past, and guildmates with the addon will see it "
        .. "in the item's tooltip, whoever carries it.")
    BuildForm(page)
    BuildDetail(page)
end

UI:AddTab(TAB, Build, Refresh, { "item", "hold" })
