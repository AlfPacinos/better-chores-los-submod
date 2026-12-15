-- Better Chores - A Last Ones Standing Submod
-- A working tap within reach comes first: a thirsty survivor drinks there before
-- using up a bottle they carry or a drink stored in the base. (The original
-- already prefers a tap indoors over a well or water outside.) Taps lose their
-- water when the water is cut off, so the stored drinks are kept for then.
-- Applies to every survivor. Hooks LOS.Water.step and LOS.Needs.nextJob.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Needs"
require "LastOnesStanding/LOS_Water"
require "LastOnesStanding/LOS_Storage"

local LOS = LastOnesStanding
local T = LOS.QTapFirst or {}
if T.hooked then return T end
T.hooked = true
LOS.QTapFirst = T

local W, N, St = LOS.Water, LOS.Needs, LOS.Storage
local TAP_REACH = 25     -- tiles
local TAP_MS = 30000     -- how long "is there a tap near" is remembered
local DYING = 0.84       -- this thirsty, they drink whatever is closest (as the original)

-- The nearest working tap (clean water indoors, like a sink) within radius tiles, or nil.
function T.nearTap(npc, radius, skip)
    local nowMs = getTimestampMs()
    local best, bestD = nil, nil
    LOS.eachNear(math.floor(npc:getX()), math.floor(npc:getY()), math.floor(npc:getZ()), radius, function(sq, d)
        if bestD and d >= bestD then return false end
        if sq:getRoom() == nil then return false end
        if skip then
            local u = skip[sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()]
            if u and nowMs < u then return false end
        end
        local objs = sq:getObjects()
        for i = 0, (objs and objs:size() or 0) - 1 do
            local o = objs:get(i)
            if W.isCleanSource(o) then
                if LOS.Scavenge.standingSquare(npc, sq) then best, bestD = sq, d end
                break
            end
        end
        return false
    end, function(flat) return flat <= radius * radius and (not bestD or flat < bestD) end)
    return best
end

-- Whether a working tap is within reach of this survivor, remembered for a while.
local cache = setmetatable({}, { __mode = "k" })
function T.tapNear(npc, skip)
    local c = cache[npc]
    local now = getTimestampMs()
    if c and now < c.untilMs then return c.sq ~= nil end
    local sq = T.nearTap(npc, TAP_REACH, skip)
    cache[npc] = { sq = sq, untilMs = now + TAP_MS }
    return sq ~= nil
end

local function tapFirst(npc, skip)
    if not N.isThirsty(npc) then return false end
    if npc:getStats():get(CharacterStat.THIRST) >= DYING then return false end
    return T.tapNear(npc, skip)
end

-- While the water chore decides: a survivor near a working tap doesn't count the
-- bottle they carry, and doesn't take a drink from the base, so it goes to the tap.
local inStep = nil
local carries = N.carries
N.carries = function(npc, what, ...)
    if what == "water" and inStep == npc and tapFirst(npc, nil) then return false end
    return carries(npc, what, ...)
end
local resupply = St.resupplySource
St.resupplySource = function(npc, needs, ...)
    if inStep == npc and needs and needs.water and tapFirst(npc, nil) then return nil end
    return resupply(npc, needs, ...)
end

local said = {}
local waterStep = W.step
W.step = function(id, npc, br, ...)
    local prev = inStep
    inStep = npc
    local ok, r = pcall(waterStep, id, npc, br, ...)
    inStep = prev
    if not ok then error(r, 0) end
    return r
end

-- Drinking a carried bottle on the spot: not while a working tap is within reach.
local nextJob = N.nextJob
N.nextJob = function(npc, ...)
    local a, why = nextJob(npc, ...)
    if a and a.Type == "ISDrinkFluidAction" and tapFirst(npc, nil) then
        local now = getTimestampMs()
        if now >= (said[npc] or 0) then
            said[npc] = now + 60000
            LOS.log("QOL WATER npc=%s thirsty: keeps its bottle, drinks from the tap within reach first", tostring(LOS.idOf(npc)))
        end
        return nil
    end
    return a, why
end

return T
