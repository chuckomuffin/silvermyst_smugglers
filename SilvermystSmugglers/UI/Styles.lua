-- Silvermyst Smugglers: the looks to choose from.
--
-- A style is a set of colors, and whether the window is built from the game's
-- own frame art. The default, WoW Forever, uses the client's own templates
-- (window, buttons, inset), so it matches the game's windows whatever they
-- look like. Changing style repaints what is on screen: each widget hands
-- W.Skin a function that paints it, run at once and again on every change.

local _, ns = ...

local W = { COLORS = {}, STYLES = {} }
ns.Widgets = W

local function Style(s) table.insert(W.STYLES, s) W.STYLES[s.id] = s end

-- colors: { r, g, b, a }. bg: the window; panel: boxes and rows on it;
-- field: where you type; menu: drop-down lists; raised: buttons; edge: borders; gold: titles and what's picked; soft:
-- lesser text; into/out: money in and out; band: the Locale card.
Style({
    id = "forever", name = "WoW Forever", note = "The game's own windows and buttons", native = true, shadow = 1,
    tabsTop = -34, pageTop = -78,
    money = { "ffd100", "c7c7cf", "eda55f" },
    colors = {
        bg = { 0.06, 0.05, 0.04 }, field = { 0.0, 0.0, 0.0, 0.45 }, menu = { 0.08, 0.07, 0.06 },
        panel = { 0.0, 0.0, 0.0, 0.32 }, raised = { 0.16, 0.12, 0.09 }, edge = { 0.50, 0.45, 0.37 },
        gold = { 1.0, 0.82, 0.0 }, text = { 1.0, 1.0, 1.0 }, soft = { 0.75, 0.71, 0.63 },
        into = { 0.30, 0.85, 0.40 }, out = { 1.0, 0.45, 0.38 }, bad = { 1.0, 0.45, 0.38 }, band = { 0.05, 0.04, 0.03 },
    },
})
Style({
    id = "moonlit", name = "Moonlit Harbor", note = "Dark blue with brass", shadow = 0,
    money = { "ffd100", "c7c7cf", "eda55f" },
    colors = {
        bg = { 0.055, 0.082, 0.106 }, field = { 0.055, 0.082, 0.106 }, menu = { 0.086, 0.122, 0.153 },
        panel = { 0.086, 0.122, 0.153 }, raised = { 0.125, 0.169, 0.208 }, edge = { 0.20, 0.26, 0.31 },
        gold = { 0.86, 0.72, 0.42 }, text = { 0.90, 0.92, 0.91 }, soft = { 0.60, 0.67, 0.71 },
        into = { 0.36, 0.72, 0.60 }, out = { 0.88, 0.48, 0.40 }, bad = { 0.95, 0.45, 0.40 }, band = { 0.03, 0.07, 0.10 },
    },
})
Style({
    id = "parchment", name = "Captain's Chart", note = "Ink on old paper", shadow = 0,
    money = { "7a5200", "55555f", "8a4418" },
    colors = {
        bg = { 0.84, 0.76, 0.61 }, field = { 0.95, 0.91, 0.81 }, menu = { 0.91, 0.85, 0.72 },
        panel = { 0.91, 0.85, 0.72 }, raised = { 0.86, 0.78, 0.63 }, edge = { 0.55, 0.43, 0.28 },
        gold = { 0.46, 0.13, 0.07 }, text = { 0.16, 0.10, 0.05 }, soft = { 0.36, 0.27, 0.17 },
        into = { 0.09, 0.35, 0.16 }, out = { 0.60, 0.11, 0.08 }, bad = { 0.60, 0.11, 0.08 }, band = { 0.88, 0.81, 0.67 },
    },
})
Style({
    id = "class", name = "Class Colors", note = "Charcoal, marked in your class's color", shadow = 0, plain = true, class = true,
    money = { "ffd100", "c7c7cf", "eda55f" },
    colors = {
        bg = { 0.07, 0.07, 0.075 }, field = { 0.07, 0.07, 0.075 }, menu = { 0.115, 0.115, 0.125 },
        panel = { 0.115, 0.115, 0.125 }, raised = { 0.17, 0.17, 0.185 }, edge = { 0.27, 0.27, 0.29 },
        gold = { 0.80, 0.80, 0.82 }, text = { 0.93, 0.93, 0.94 }, soft = { 0.64, 0.64, 0.67 },
        into = { 0.38, 0.75, 0.50 }, out = { 0.92, 0.47, 0.42 }, bad = { 0.95, 0.47, 0.42 }, band = { 0.04, 0.04, 0.045 },
    },
})

-- A class color, lightened until it can be read on charcoal (a shaman's blue).
local function ClassColor()
    local _, class = ns.Util.Try(UnitClass, "player")
    local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if not c then return nil end
    local r, g, b = c.r, c.g, c.b
    while 0.2126 * r + 0.7152 * g + 0.0722 * b < 0.5 do
        r, g, b = r + (1 - r) * 0.1, g + (1 - g) * 0.1, b + (1 - b) * 0.1
    end
    return { r, g, b }
end

local painters = {}
function W.Skin(paint)
    painters[#painters + 1] = paint
    paint(W.style)
end

function W.SetStyle(id)
    local style = W.STYLES[id] or W.STYLES[1]
    W.style = style
    -- (The table stays the same one: everything that draws reads from it.)
    for name, color in pairs(style.colors) do W.COLORS[name] = color end
    if style.class then W.COLORS.gold = ClassColor() or style.colors.gold end
    for i, coin in ipairs({ "g", "s", "c" }) do ns.Util.COINS[coin] = style.money[i] end
    for _, paint in ipairs(painters) do paint(style) end
end
W.SetStyle("forever")
