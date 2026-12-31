-- Silvermyst Smugglers: the RP Journal, first-person entries everyone can read.

local _, ns = ...
local Util = ns.Util

local Journal = { MAX_TITLE = 80, MAX_TEXT = 3000 }
ns.Journal = Journal

-- { key, rec }, newest first.
function Journal:List()
    local out = {}
    for key, rec in pairs(ns.Store:All("journal")) do
        if (rec.deleted or 0) == 0 then out[#out + 1] = { key = key, rec = rec } end
    end
    table.sort(out, function(a, b)
        if a.rec.time ~= b.rec.time then return a.rec.time > b.rec.time end
        return a.key < b.key
    end)
    return out
end

-- Only its writer changes an entry. An officer can take one down.
function Journal:CanEdit(rec) return ns:Active() and rec.author == Util.Me() end
function Journal:CanDelete(rec) return self:CanEdit(rec) or ns:IsOfficer() end

function Journal:Save(key, title, text)
    if not ns:Active() then return nil, "Only characters in " .. ns.GUILD .. " can write in the journal." end
    local old = key and ns.Store:Get("journal", key)
    if old and not self:CanEdit(old) then return nil, "Only " .. old.author .. " can change this entry." end
    title, text = Util.Clean(title, self.MAX_TITLE), Util.Clean(text, self.MAX_TEXT, true)
    if text == "" then return nil, "Write something first." end
    if title == "" then title = "Untitled" end
    key = key or ns.Store:NewKey()
    ns.Store:Put("journal", key, {
        author = Util.Me(), title = title, text = text, time = old and old.time or Util.Now(),
        zone = old and old.zone or Util.Clean(Util.Try(GetRealZoneText) or "", 60),
    })
    return key
end

function Journal:Delete(key)
    local rec = ns.Store:Get("journal", key)
    if not rec or not self:CanDelete(rec) then return false end
    -- (Its words go; the marker stays, so it doesn't come back.)
    ns.Store:Put("journal", key, { author = rec.author, title = "", text = "", zone = "", time = rec.time, deleted = 1 })
    return true
end

ns:Listen("journal", function(_, rec, remote, isNew)
    if remote and isNew and rec.deleted ~= 1 and ns.db.settings.sayJournal and Util.Now() - rec.ver < 60 then
        ns:Print(rec.author .. " wrote in the journal: " .. rec.title)
    end
end)
