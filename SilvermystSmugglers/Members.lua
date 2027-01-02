-- Silvermyst Smugglers: the bio a member writes for their own page.

local _, ns = ...
local Util = ns.Util

local Members = { MAX_BIO = 1000 }
ns.MemberInfo = Members

local function Key(name) return "m" .. Util.Hex(Util.Hash(name)) end

function Members:Bio(name)
    local rec = ns.Store:Get("bio", Key(name))
    return rec and rec.author == name and rec.text or ""
end

function Members:CanEdit(name) return ns:Active() and name == Util.Me() end
function Members:CanClear(name) return self:Bio(name) ~= "" and ns:Active() and (name == Util.Me() or ns:IsOfficer()) end

function Members:SaveBio(text)
    if not ns:Active() then return false end
    ns.Store:Put("bio", Key(Util.Me()), { author = Util.Me(), text = Util.Clean(text, self.MAX_BIO, true) })
    return true
end

function Members:ClearBio(name)
    if not self:CanClear(name) then return false end
    ns.Store:Put("bio", Key(name), { author = name, text = "" })
    return true
end
