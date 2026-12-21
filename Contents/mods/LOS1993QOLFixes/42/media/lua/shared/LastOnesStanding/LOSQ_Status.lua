-- Better Chores - A Last Ones Standing Submod
-- Why a survivor is not getting on with a chore, in a few words, for the
-- "Who's doing what" window. The chore hooks set it; it fades on its own.
-- (Single player: the window reads it straight from here.)
require "LastOnesStanding/LOS_Core"

local LOS = LastOnesStanding
if LOS.QStatus then return LOS.QStatus end

local S = { byId = {} }
LOS.QStatus = S

local DEFAULT_MS = 90000

-- id: survivor id; text: plain sentence; ms: how long it stays (default 90 s)
function S.set(id, text, ms)
    if not id or not text then return end
    S.byId[id] = { text = text, untilMs = getTimestampMs() + (ms or DEFAULT_MS) }
end

function S.clear(id, text)
    local e = S.byId[id]
    if e and (text == nil or e.text == text) then S.byId[id] = nil end
end

function S.get(id)
    local e = S.byId[id]
    if not e then return nil end
    if getTimestampMs() >= e.untilMs then
        S.byId[id] = nil
        return nil
    end
    return e.text
end

return S
