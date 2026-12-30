-- Silvermyst Smugglers: Guild Locales, places members mark on the map.

local _, ns = ...
local Util = ns.Util

local Locales = {}
ns.Locales = Locales

Locales.DEFAULT_RADIUS, Locales.MIN_RADIUS, Locales.MAX_RADIUS = 40, 10, 300
local AGAIN = 600     -- seconds before the same Locale's card can show again
local SCALE = 10000   -- map positions are kept as whole numbers, 0 to 10000

-- The icons to pick from, all from the original game.
Locales.ICONS = {
    "INV_Misc_Map_01", "INV_Misc_Coin_02", "INV_Misc_Coin_01", "INV_Misc_Bag_10",
    "INV_Box_02", "INV_Crate_03", "INV_Drink_04", "INV_Drink_05",
    "INV_Misc_Food_15", "INV_Misc_Book_09", "INV_Letter_15", "INV_Scroll_03",
    "INV_Misc_Key_03", "INV_Misc_Spyglass_03", "INV_Misc_Lantern_01", "INV_Torch_Lit",
    "INV_Misc_Gem_Pearl_05", "INV_Misc_Gem_Sapphire_02", "INV_Misc_Herb_07", "INV_Misc_Flower_02",
    "INV_Misc_Fish_02", "INV_Fishingpole_02", "INV_Hammer_20", "INV_Pick_02",
    "INV_Sword_04", "INV_Weapon_ShortBlade_05", "INV_Shield_04", "INV_Banner_02",
    "INV_Helmet_66", "INV_Misc_Bone_HumanSkull_01", "INV_Misc_Head_Dragon_01", "INV_Misc_Rune_01",
    "INV_Misc_Bell_01", "INV_Misc_Drum_01", "INV_Musket_03", "INV_Misc_Bomb_05",
    "Ability_Stealth", "Ability_Rogue_Disguise", "Ability_Mount_RidingHorse", "Ability_Mount_Gryphon_01",
    "Ability_Hunter_BeastCall", "Spell_Nature_Sleep", "Spell_Holy_HolyBolt", "Spell_Fire_Fire",
    "Spell_Frost_FrostBolt02", "Spell_Shadow_Twilight", "Spell_Nature_StarFall", "Spell_Arcane_PortalDarnassus",
}

---------------------------------------------------------------------------
-- Where things are
---------------------------------------------------------------------------

local function Vector(x, y)
    if CreateVector2D then return CreateVector2D(x, y) end
    return { x = x, y = y, GetXY = function() return x, y end }
end

-- A map position in the world's own yards: continent, x, y. Nil if the map
-- has none (the cosmos, some instances).
local function World(map, x, y)
    local continent, pos = Util.Try(C_Map.GetWorldPosFromMapPos, map, Vector(x, y))
    if not continent or not pos then return nil end
    local wx, wy = Util.Try(pos.GetXY, pos)
    if not wx or not wy then return nil end
    return continent, wx, wy
end

-- Your map and position on it (0 to 1). Nil inside most instances: the game
-- gives addons no position there.
function Locales:Here()
    local map = Util.Try(C_Map.GetBestMapForUnit, "player")
    local pos = map and Util.Try(C_Map.GetPlayerMapPosition, map, "player")
    if not pos then return nil end
    local x, y = Util.Try(pos.GetXY, pos)
    if not x or not y or (x == 0 and y == 0) then return nil end
    return map, x, y
end

function Locales:MapName(map)
    local info = map and Util.Try(C_Map.GetMapInfo, map)
    return info and info.name or "Unknown place"
end

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------

local list -- { key, rec, continent, wx, wy }, by name

function Locales:List()
    if list then return list end
    list = {}
    for key, rec in pairs(ns.Store:All("locale")) do
        if (rec.deleted or 0) == 0 then
            local item = { key = key, rec = rec }
            item.continent, item.wx, item.wy = World(rec.map, rec.x / SCALE, rec.y / SCALE)
            list[#list + 1] = item
        end
    end
    table.sort(list, function(a, b)
        local x, y = a.rec.name:lower(), b.rec.name:lower()
        if x ~= y then return x < y end
        return a.key < b.key
    end)
    return list
end

-- Where a Locale falls on a map (0 to 1), or nil if it isn't on it.
function Locales:OnMap(item, map)
    if item.rec.map == map then return item.rec.x / SCALE, item.rec.y / SCALE end
    if not item.continent then return nil end
    local continent = World(map, 0.5, 0.5)
    if continent ~= item.continent then return nil end
    local on, pos = Util.Try(C_Map.GetMapPosFromWorldPos, item.continent, Vector(item.wx, item.wy), map)
    if on ~= map or not pos then return nil end
    local x, y = Util.Try(pos.GetXY, pos)
    if not x or not y or x <= 0 or x >= 1 or y <= 0 or y >= 1 then return nil end
    return x, y
end

function Locales:CanEdit(rec)
    return ns:Active() and (rec.author == Util.Me() or ns:IsOfficer())
end

-- key nil: a new one. fields: map, x, y (0 to 1), name, desc, icon, radius.
-- Returns the key, or nil and why not.
function Locales:Save(key, fields)
    if not ns:Active() then return nil, "Only characters in " .. ns.GUILD .. " can mark Locales." end
    local old = key and ns.Store:Get("locale", key)
    if old and not self:CanEdit(old) then return nil, "Only " .. old.author .. " or an officer can change this Locale." end
    local name = Util.Clean(fields.name, 60)
    if name == "" then return nil, "Give the Locale a name." end
    local map, x, y = fields.map or old and old.map, fields.x, fields.y
    if not x and old then x, y = old.x / SCALE, old.y / SCALE end
    if not map or not x or not y then return nil, "The Locale has no place on the map." end
    local radius = math.floor(tonumber(fields.radius) or self.DEFAULT_RADIUS)
    key = key or ns.Store:NewKey()
    ns.Store:Put("locale", key, {
        author = old and old.author or Util.Me(), editor = Util.Me(), map = map,
        x = math.floor(x * SCALE + 0.5), y = math.floor(y * SCALE + 0.5),
        radius = math.max(self.MIN_RADIUS, math.min(self.MAX_RADIUS, radius)),
        icon = fields.icon or self.ICONS[1], name = name, desc = Util.Clean(fields.desc, 300),
    })
    return key
end

function Locales:Delete(key)
    local rec = ns.Store:Get("locale", key)
    if not rec or not self:CanEdit(rec) then return false end
    local gone = {}
    for k, v in pairs(rec) do gone[k] = v end
    gone.deleted, gone.editor = 1, Util.Me()
    ns.Store:Put("locale", key, gone)
    return true
end

---------------------------------------------------------------------------
-- Walking in
---------------------------------------------------------------------------

local inside, shown = {}, {}

function Locales:IsInside(key) return inside[key] == true end

local function Distance(item, continent, wx, wy)
    if not continent or continent ~= item.continent then return nil end
    return math.sqrt((wx - item.wx) ^ 2 + (wy - item.wy) ^ 2)
end

function Locales:Check()
    if not ns:Active() or #self:List() == 0 then return end
    local map, x, y = self:Here()
    if not map then inside = {} return end
    local continent, wx, wy = World(map, x, y)
    local entered, best
    local now = Util.Now()
    for _, item in ipairs(self:List()) do
        local key, radius = item.key, item.rec.radius
        local d = Distance(item, continent, wx, wy)
        if d and d <= radius then
            if not inside[key] then
                inside[key] = true
                -- (Two at once: the smaller one is the more particular place.)
                if now - (shown[key] or 0) >= AGAIN and (not best or radius < best) then
                    entered, best = item, radius
                end
            end
        elseif inside[key] and (not d or d > radius * 1.2 + 5) then
            inside[key] = nil -- (a little further out than in, so its edge doesn't flicker)
        end
    end
    if entered and not Util.Try(UnitOnTaxi, "player") then
        shown[entered.key] = now
        ns.Card:Enter(entered.key)
    end
end

ns:Listen("locale", function(key, rec, remote, isNew)
    list = nil
    if key and remote and isNew and rec.deleted ~= 1 and ns.db.settings.sayLocale and Util.Now() - rec.ver < 60 then
        ns:Print(rec.author .. " marked a new Locale: " .. rec.name .. " (" .. Locales:MapName(rec.map) .. ")")
    end
end)

ns:Listen("ready", function()
    local function Tick()
        Locales:Check()
        ns:After(1, Tick)
    end
    ns:After(5, Tick)
end)
