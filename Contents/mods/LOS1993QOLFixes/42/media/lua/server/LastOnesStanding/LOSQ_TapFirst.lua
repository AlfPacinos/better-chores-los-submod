-- Better Chores - A Last Ones Standing Submod
-- A working tap within reach comes first: a thirsty survivor drinks there before
-- using up a bottle they carry or a drink stored in the base. (The original
-- already prefers a tap indoors over a well or water outside.) Taps lose their
-- water when the water is cut off, so the stored drinks are kept for then.
-- Applies to every survivor. Hooks the water chore, drinking, and water requests.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Needs"
require "LastOnesStanding/LOS_Water"
require "LastOnesStanding/LOS_Storage"

local LOS = LastOnesStanding
local T = LOS.QTapFirst or {}
if T.hooked then return T end
T.hooked = true
LOS.QTapFirst = T
local function sb(name)
    return not (SandboxVars and SandboxVars.LOS1993QOLFixes and SandboxVars.LOS1993QOLFixes[name] == false)
end
if not sb("EnableTapFirst") then
    print("[LOSQ] tap-first disabled by sandbox option")
    return T
end

local W, N, St = LOS.Water, LOS.Needs, LOS.Storage
local TAP_REACH = 25     -- tiles
local TAP_MS = 30000     -- how long "is there a tap near" is remembered

-- The nearest working tap (clean water indoors, like a sink) within radius tiles, or nil.
-- Only on the survivor's floor, and not a tap the water chore found it can't reach
-- (br.waterNoReach, "x,y,z" -> until ms, as LOS_Water keeps it).
function T.nearTap(npc, radius)
    local best, bestD = nil, nil
    local z = math.floor(npc:getZ())
    local id = LOS.idOf(npc)
    local br = id and LOS.Brain and LOS.Brain.state and LOS.Brain.state[id]
    local skip = br and br.waterNoReach
    local nowMs = getTimestampMs()
    LOS.eachNear(math.floor(npc:getX()), math.floor(npc:getY()), z, radius, function(sq, d)
        if bestD and d >= bestD then return false end
        if sq:getZ() ~= z or sq:getRoom() == nil then return false end
        if skip then
            local u = skip[sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()]
            if type(u) == "number" and nowMs < u then return false end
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
function T.tapNear(npc)
    local c = cache[npc]
    local now = getTimestampMs()
    if c and now < c.untilMs then return c.sq ~= nil end
    local sq = T.nearTap(npc, TAP_REACH)
    cache[npc] = { sq = sq, untilMs = now + TAP_MS }
    return sq ~= nil
end

local function tapFirst(npc)
    if not N.isThirsty(npc) then return false end
    return T.tapNear(npc)
end

-- While the water chore decides: a survivor near a working tap doesn't count the
-- bottle they carry, and doesn't take a drink from the base, so it goes to the tap.
local inStep = nil
local carries = N.carries
N.carries = function(npc, what, ...)
    if what == "water" and inStep == npc and tapFirst(npc) then return false end
    return carries(npc, what, ...)
end
local resupply = St.resupplySource
St.resupplySource = function(npc, needs, ...)
    if inStep == npc and needs and needs.water and tapFirst(npc) then return nil end
    return resupply(npc, needs, ...)
end

local said = {}
-- After a failed or empty water check the original waits before it tries again
-- (br.nextWaterCheck). Tap first must not clear that wait, or a survivor that
-- cannot reach the water starts every source over and over in a few seconds.
local waterStep = W.step
W.step = function(id, npc, br, ...)
    local prev = inStep
    inStep = npc
    local prevWait = br and br.nextWaterCheck or nil
    local ok, r = pcall(waterStep, id, npc, br, ...)
    inStep = prev
    if not ok then error(r, 0) end
    if br and not br.waterJob then
        local wait = br.nextWaterCheck or 0
        if wait > getTimestampMs() and wait > (prevWait or 0) + 1000 then br.waterWaitUntil = wait end
    end
    return r
end

-- Whether the water step will take this survivor to the tap now: not very
-- thirsty (then the bottle is drunk), calm (the original's water behaviour only
-- runs calm), and not waiting after a failed water check.
local function tapWait(npc)
    if npc:getStats():get(CharacterStat.THIRST) >= (W.VERY_THIRSTY or 0.25) then return false end
    if not tapFirst(npc) then return false end
    local Br = LOS.Brain
    local id = LOS.idOf(npc)
    local br = id and Br and Br.state and Br.state[id]
    if br then
        local now = getTimestampMs()
        if Br.calm and not Br.calm(br, now) then return false end
        if now < (br.waterWaitUntil or 0) then return false end
    end
    return true
end

-- Drinking a carried bottle on the spot: not while a working tap is within reach.
-- Only the drink is held back: a hungry survivor still gets its meal.
local nextJob = N.nextJob
N.nextJob = function(npc, ...)
    local a, why = nextJob(npc, ...)
    if a and a.Type == "ISDrinkFluidAction" and tapWait(npc) then
        local now = getTimestampMs()
        if now >= (said[npc] or 0) then
            said[npc] = now + 60000
            LOS.log("QOL WATER npc=%s thirsty: keeps its bottle, drinks from the tap within reach first", tostring(LOS.idOf(npc)))
        end
        local st = npc:getStats()
        if st:get(CharacterStat.HUNGER) <= 0.25 then return nil end
        -- ask again with the thirst left out, so the meal comes through
        local thirst = st:get(CharacterStat.THIRST)
        st:set(CharacterStat.THIRST, 0)
        local ok, b, bwhy = pcall(nextJob, npc, ...)
        st:set(CharacterStat.THIRST, thirst)
        if not ok then error(b, 0) end
        return b, bwhy
    end
    return a, why
end

-- Suppress the original water request when the companion can already get a
-- clean, non-alcoholic drink: a working tap, a drink in their inventory, or
-- drinks stored in the base (water, soda, juice, cartons, and similar items).
require "LastOnesStanding/LOS_Mind"
require "LastOnesStanding/LOSQ_Targets"
local Mi = LOS.Mind
if Mi and Mi.step and not T.mindDrinkHooked then
    T.mindDrinkHooked = true
    local mindStep = Mi.step

    local inventoryDrink = setmetatable({}, { __mode = "k" })
    local function carriesDrink(npc)
        local now = getTimestampMs()
        local cached = inventoryDrink[npc]
        if cached and now < cached.untilMs then return cached.value end
        local item = N.takeOne(npc, "water")
        local found = item ~= nil
        inventoryDrink[npc] = { value = found, untilMs = now + 10000 }
        return found
    end

    local function hasDrinkAvailable(npc)
        if T.tapNear(npc) then return true, true end
        if carriesDrink(npc) then return true, false end
        local targets = LOS.QTargets
        if targets and targets.count and targets.count("water") > 0.05 then return true, false end
        return false, false
    end

    Mi.step = function(id, npc, br, rec, role, cur, now, ...)
        if role ~= "companion" or cur then
            return mindStep(id, npc, br, rec, role, cur, now, ...)
        end
        local available, tapAvailable = hasDrinkAvailable(npc)
        if not available then return mindStep(id, npc, br, rec, role, cur, now, ...) end
        -- only make the next water check come now; br.waterAsked would make it a
        -- player's request, ranked above treating wounds or talking with the player
        if tapAvailable and N.isThirsty(npc) and now >= (br.waterWaitUntil or 0) then
            br.nextWaterCheck = 0
        end
        local trade = LOS.Trade
        if not trade or not trade.shortOf then return mindStep(id, npc, br, rec, role, cur, now, ...) end

        local shortOf = trade.shortOf
        trade.shortOf = function(target, ...)
            local short = shortOf(target, ...)
            if target == npc and type(short) == "table" then short.water = nil end
            return short
        end
        local ok, a, b = pcall(mindStep, id, npc, br, rec, role, cur, now, ...)
        trade.shortOf = shortOf
        if not ok then error(a, 0) end
        return a, b
    end
end

return T




