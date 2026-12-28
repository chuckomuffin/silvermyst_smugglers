-- Silvermyst Smugglers: the Locales tab, and the form to mark or change one.

local _, ns = ...
local W, Util, Locales = ns.Widgets, ns.Util, ns.Locales
local COLORS, UI = W.COLORS, ns.UI

local list, form, detail, picked, editing

---------------------------------------------------------------------------
-- The form
---------------------------------------------------------------------------

local function Label(parent, text, x, y)
    local l = W.Text(parent, 11, "soft")
    l:SetPoint("TOPLEFT", x, y)
    l:SetText(text)
end

local function PickIcon(name)
    form.icon = name
    for _, b in ipairs(form.icons) do b.ring:SetShown(b.name == name) end
end

local function SetRadius(value)
    form.radius = math.max(Locales.MIN_RADIUS, math.min(Locales.MAX_RADIUS, value))
    form.radiusText:SetText(form.radius .. " yards")
end

local function BuildForm(page)
    form = W.Panel(page, "panel")
    form:SetPoint("TOPLEFT", 350, 0)
    form:SetPoint("BOTTOMRIGHT")
    form.title = W.Title(form, 18)
    form.title:SetPoint("TOPLEFT", 16, -14)
    form.place = W.Text(form, 11, "soft")
    form.place:SetPoint("TOPLEFT", 16, -38)
    Label(form, "Name", 16, -62)
    form.name = W.Input(form, 458, 60)
    form.name:SetPoint("TOPLEFT", 16, -77)
    Label(form, "Description, shown on the card", 16, -112)
    form.desc = W.TextArea(form, 13, 300)
    form.desc:SetPoint("TOPLEFT", 16, -127)
    form.desc:SetSize(458, 70)
    Label(form, "Icon", 16, -206)
    form.icons = {}
    for i, name in ipairs(Locales.ICONS) do
        local b = CreateFrame("Button", nil, form)
        b:SetSize(32, 32)
        b:SetPoint("TOPLEFT", 16 + ((i - 1) % 12) * 38, -222 - math.floor((i - 1) / 12) * 38)
        b.name = name
        b.ring = b:CreateTexture(nil, "BACKGROUND")
        b.ring:SetColorTexture(unpack(COLORS.gold))
        b.ring:SetPoint("TOPLEFT", -2, 2)
        b.ring:SetPoint("BOTTOMRIGHT", 2, -2)
        local t = b:CreateTexture(nil, "ARTWORK")
        t:SetAllPoints()
        t:SetTexture(Util.Icon(name))
        t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        b:SetScript("OnClick", function() PickIcon(name) end)
        form.icons[i] = b
    end
    Label(form, "Size: the card shows this close to the spot", 16, -380)
    local less = W.Button(form, "-", 28, function() SetRadius(form.radius - 10) end)
    less:SetPoint("TOPLEFT", 16, -396)
    form.radiusText = W.Text(form, 13, "text", "CENTER")
    form.radiusText:SetPoint("LEFT", less, "RIGHT", 4, 0)
    form.radiusText:SetWidth(80)
    local more = W.Button(form, "+", 28, function() SetRadius(form.radius + 10) end)
    more:SetPoint("LEFT", form.radiusText, "RIGHT", 4, 0)
    form.error = W.Text(form, 12, "bad")
    form.error:SetPoint("BOTTOMLEFT", 16, 48)
    local save = W.Button(form, "Save Locale", 110, function()
        local key, why = Locales:Save(editing.key, {
            map = editing.map, x = editing.x, y = editing.y, icon = form.icon, radius = form.radius,
            name = form.name:GetText(), desc = form.desc.box:GetText(),
        })
        if not key then form.error:SetText(why) return end
        editing, picked = nil, key
        UI:Open(2)
    end)
    save:SetPoint("BOTTOMLEFT", 16, 14)
    local cancel = W.Button(form, "Cancel", 80, function() editing = nil UI:Open(2) end)
    cancel:SetPoint("LEFT", save, "RIGHT", 8, 0)
end

-- key: one to change; or place { map, x, y }: a new one there.
function UI:EditLocale(key, place)
    local rec = key and ns.Store:Get("locale", key)
    editing = rec and { key = key, map = rec.map } or place
    if not editing then return end
    self:Open(2)
    if not form then return end
    form.title:SetText(rec and "Change Locale" or "New Guild Locale")
    form.place:SetText(Locales:MapName(editing.map))
    form.name:SetText(rec and rec.name or "")
    form.desc:SetText(rec and rec.desc or "")
    form.error:SetText("")
    PickIcon(rec and rec.icon or Locales.ICONS[1])
    SetRadius(rec and rec.radius or Locales.DEFAULT_RADIUS)
    if not rec then form.name:SetFocus() end
end

function UI:ShowLocale(key)
    editing, picked = nil, key
    self:Open(2)
end

---------------------------------------------------------------------------
-- The one picked
---------------------------------------------------------------------------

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
    detail.place = W.Text(detail, 12, "soft")
    detail.place:SetPoint("TOPLEFT", 82, -50)
    detail.desc = W.Text(detail, 14, "text")
    detail.desc:SetPoint("TOPLEFT", 20, -92)
    detail.desc:SetWidth(450)
    detail.desc:SetWordWrap(true)
    detail.desc:SetSpacing(4)
    detail.by = W.Text(detail, 11, "soft")
    detail.by:SetPoint("BOTTOMLEFT", 20, 50)
    detail.map = W.Button(detail, "Show on map", 110, function()
        if InCombatLockdown() then ns:Print("The map can't be opened from here in combat.") return end
        local rec = ns.Store:Get("locale", picked)
        if OpenWorldMap then OpenWorldMap(rec.map) end
    end)
    detail.map:SetPoint("BOTTOMLEFT", 20, 16)
    detail.edit = W.Button(detail, "Change", 80, function() UI:EditLocale(picked) end)
    detail.edit:SetPoint("LEFT", detail.map, "RIGHT", 8, 0)
    detail.remove = W.SureButton(detail, "Remove", 80, function() Locales:Delete(picked) end)
    detail.remove:SetPoint("LEFT", detail.edit, "RIGHT", 8, 0)
end

local function Refresh()
    local items = Locales:List()
    list:SetItems(items)
    form:SetShown(editing ~= nil)
    local item
    for _, i in ipairs(items) do if i.key == picked then item = i end end
    detail:SetShown(editing == nil and item ~= nil)
    if not detail:IsShown() then return end
    local rec = item.rec
    detail.icon:SetTexture(Util.Icon(rec.icon))
    detail.name:SetText(rec.name)
    detail.place:SetText(Locales:MapName(rec.map) .. string.format("  %.1f, %.1f", rec.x / 100, rec.y / 100))
    detail.desc:SetText(rec.desc ~= "" and rec.desc or "No description.")
    detail.by:SetText("Marked by " .. rec.author .. (rec.editor ~= "" and rec.editor ~= rec.author
        and (", last changed by " .. rec.editor) or ""))
    detail.edit:SetShown(Locales:CanEdit(rec))
    detail.remove:SetShown(Locales:CanEdit(rec))
end

local function Build(page)
    local here = W.Button(page, "Mark where I stand", 150, function() UI:MarkHere() end)
    here:SetPoint("TOPLEFT")
    local onMap = W.Button(page, "Mark on the map", 130, function()
        if InCombatLockdown() then ns:Print("The map can't be opened from here in combat.") return end
        if OpenWorldMap then OpenWorldMap() end
        ns:Print("Press Mark Locale at the map's bottom left, then click the spot.")
    end)
    onMap:SetPoint("LEFT", here, "RIGHT", 8, 0)
    list = W.List(page, 46, function(row)
        W.Fill(row, "panel", "edge")
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(30, 30)
        row.icon:SetPoint("LEFT", 8, 0)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.name = W.Text(row, 13, "text")
        row.name:SetPoint("TOPLEFT", 48, -8)
        row.name:SetPoint("RIGHT", -8, 0)
        row.place = W.Text(row, 11, "soft")
        row.place:SetPoint("BOTTOMLEFT", 48, 7)
        row:SetScript("OnClick", function(self) UI:ShowLocale(self.item.key) end)
    end, function(row, item)
        row.icon:SetTexture(Util.Icon(item.rec.icon))
        row.name:SetText(item.rec.name)
        row.place:SetText(Locales:MapName(item.rec.map))
        row:SetBackdropBorderColor(unpack(COLORS[item.key == picked and "gold" or "edge"]))
    end)
    list:SetPoint("TOPLEFT", 0, -34)
    list:SetPoint("BOTTOM")
    list:SetWidth(336)
    list.empty:SetText("No Locales yet. Stand somewhere worth remembering and mark it.")
    BuildForm(page)
    BuildDetail(page)
end

UI:AddTab(2, Build, Refresh, { "locale" })
