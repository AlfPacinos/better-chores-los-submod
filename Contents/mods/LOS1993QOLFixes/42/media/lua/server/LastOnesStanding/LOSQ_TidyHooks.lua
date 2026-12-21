-- Better Chores - A Last Ones Standing Submod
-- The submod's tidy changes, kept here as hooks and not as an edited copy of
-- LOS_Tidy.lua. The original file loads unchanged; this file only adds what the
-- tidy calls at a few small points:
--   standingSquare - side search (sides, then corners, then any free side) with a
--                    short memory and a longer leave for a side that failed
--   choose         - mixed loads: no item type per trip; room-making first; food first,
--                    then main storage, then the rest; side search; keep taking nearby
--                    mess until the load is full (heavy load)
--   takeMore       - take everything that fits out of one container in one go, whatever its destination
--   onFail         - a failed side is left for 5/10/30 minutes so the next try
--                    picks another side; an unreachable mess is left longer each time
--   rightFor/deadCold - main storage sorts into marked boxes; food in a fridge or
--                    freezer without power goes to the shelves
--   stowed         - things picked up off the floor go into the backpack

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Scavenge"
require "LastOnesStanding/LOS_Steps"
require "LastOnesStanding/LOS_Tidy"
require "LastOnesStanding/LOSQ_Cans"

local LOS = LastOnesStanding
local Q = LOS.QTidy or {}
local Cans = LOS.QCans
local function sb(name)
    return not (SandboxVars and SandboxVars.LOS1993QOLFixes and SandboxVars.LOS1993QOLFixes[name] == false)
end
Q.sb = sb
-- Set LOS.QTidy.debug = true in the Lua console for extra tidy diagnostics.
Q.debug = Q.debug or sb("EnableDebug")
if Q.hooked then return Q end
Q.hooked = true
LOS.QTidy = Q

local St = LOS.Storage
local COLD = { fridge = true, freezer = true }
local FOOD = { dryfood = true, freshfood = true, usefirst = true }

-- Returns a freshness ratio (0 = fresh, 1 = rotten) for food, or nil for
-- non-food or food without expiry data. Used for expiry-first hauling.
local function expiryOf(it)
    if not instanceof(it, "Food") then return nil end
    local age = (it.getAge and it:getAge()) or nil
    local maxAge = (it.getOffAgeMax and it:getOffAgeMax()) or nil
    if age and maxAge and maxAge > 0 then return age / maxAge end
    local fresh = (it.getDaysFresh and it:getDaysFresh()) or nil
    local rotten = (it.getDaysTotallyRotten and it:getDaysTotallyRotten()) or nil
    if fresh and rotten and rotten > 0 then
        return 1 - (fresh / rotten)
    end
    return nil
end

-- True if any item in the list is player-marked as priority.
local function hasPriority(items)
    for _, it in ipairs(items or {}) do
        if it:getModData().LOS_Priority then return true end
    end
    return false
end

-- Same numbers as the matching locals in LOS_Tidy.lua.
local CLAIM_MS = 120000
local HAUL_FREE = 1.25

local function keyOfSquare(sq) return sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ() end

-- Side search ------------------------------------------------------------------

local SIDES = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
local CORNERS = { { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }
-- Shared by every survivor: one remembered spot per target keeps them from
-- searching the same sides again and helps them use the same approach.
local standCache = {}
local STAND_MS = 5000
-- How many times each approach square has failed; grows the skip time.
-- key -> { n = count, at = ms of the last failure }; forgotten after FAIL_FORGET_MS.
local failedStandCounts = {}
local FAIL_FORGET_MS = 3600000

-- Drop remembered sides and failures that have run out, so these tables don't
-- grow for the whole session.
local lastPrune = 0
local function pruneStands(now, failedStandUntil)
    if now - lastPrune < 60000 then return end
    lastPrune = now
    for k, e in pairs(failedStandCounts) do
        if type(e) ~= "table" or now - (e.at or 0) > FAIL_FORGET_MS then failedStandCounts[k] = nil end
    end
    for k, t in pairs(failedStandUntil or {}) do
        if now >= t then failedStandUntil[k] = nil end
    end
    for id, cache in pairs(standCache) do
        local any = false
        for k, e in pairs(cache) do
            if type(e) == "table" and e.untilMs and now >= e.untilMs then cache[k] = nil else any = true end
        end
        if not any then standCache[id] = nil end
    end
end

function Q.standingSquare(npc, target, br, now, failedStandUntil)
    if not target then return nil end
    if not sb("EnableFailedSideMemory") then failedStandUntil = {} end
    failedStandUntil = failedStandUntil or {}
    local npcId = npc and npc:getID() or 0
    local cache = standCache[npcId]
    if not cache then cache = {}; standCache[npcId] = cache end
    local tkey = keyOfSquare(target)
    local hit = cache[tkey]
    if hit and now < hit.untilMs then
        local sq = hit.sq
        if sq == nil or (not (failedStandUntil[keyOfSquare(sq)] and now < failedStandUntil[keyOfSquare(sq)])
                and not (LOS.Steps and LOS.Steps.resting and LOS.Steps.resting(br, sq, now))) then
            return sq
        end
    end
    local function open(sq)
        if not sq or not sq:isFree(false) then return false end
        local key = keyOfSquare(sq)
        if failedStandUntil[key] and now < failedStandUntil[key] then return false end
        if LOS.Steps and LOS.Steps.resting and LOS.Steps.resting(br, sq, now) then return false end
        return true
    end
    local best, bestD = nil, nil
    local cell = getCell()
    -- Sides first, then corners, by distance. Strict: respect walls between squares.
    -- Lenient: any open square, for when the wall check leaves nothing.
    local function find(lenient)
        local function check(sq, corner)
            if not open(sq) then return end
            if not lenient then
                if corner and not sq:canReachTo(target) then return end
                if not corner and sq:isBlockedTo(target) then return end
            else
                -- Even the fallback must be able to reach the target.
                if not sq:canReachTo(target) then return end
            end
            local d = IsoUtils.DistanceTo(npc:getX(), npc:getY(), sq:getX() + 0.5, sq:getY() + 0.5)
            if not bestD or d < bestD then best, bestD = sq, d end
        end
        for _, s in ipairs(SIDES) do
            check(cell:getGridSquare(target:getX() + s[1], target:getY() + s[2], target:getZ()), false)
        end
        if not best then
            for _, s in ipairs(CORNERS) do
                check(cell:getGridSquare(target:getX() + s[1], target:getY() + s[2], target:getZ()), true)
            end
        end
    end
    find(false)
    if not best then find(true) end
    -- Last: the container's own tile, if the game says it is free.
    if not best and open(target) then best = target end
    cache[tkey] = { sq = best, untilMs = now + STAND_MS }
    if not best and Q.debug then LOS.log("TIDY DEBUG npc=%d no approach square for %s", npc and npc:getID() or -1, keyOfSquare(target)) end
    if best and LOS.noteStand then LOS.noteStand(best, target) end
    return best
end

-- Look-over --------------------------------------------------------------------


-- Choosing what to pick up ------------------------------------------------------

-- Mixed loads: any item that fits may ride along; one destination per trip.
-- Priority: make room in a full place asked for (0), a place another chore asked
-- room in (1), food (2), priority rooms from critical (3) to low (6), main storage (7),
-- everything else (8), nearest first.
-- Food goes to its correct place first, wherever it is and whatever kind it is.
-- Room priority applies to picking from the room and (see Td.priorityPlaceFor)
-- to delivering to it; food delivery is the only thing that overrides it.
function Q.choose(npc, id, br, seen, now, max, w, reach2, roomFor,
                 claimFree, costOn, fitsOn, wantRoom, failedStandUntil)
    failedStandUntil = failedStandUntil or {}
    local best, bestD, bestPriority, bestExpiry, heavy = nil, nil, nil, nil, 0
    for _, t in ipairs(seen) do
        -- One item that fits is enough to know this place is worth a trip; a food
        -- item that fits makes it a food trip.
        local fits, food = false, false
        for _, it in ipairs(t.items) do
            local iw = t.kind == "floor" and it:getUnequippedWeight() or costOn(npc, it)
            if w + iw <= max * HAUL_FREE and fitsOn(npc, it, t.kind == "floor") then
                fits = true
                if instanceof(it, "Food") or (Cans and Cans.info(it)) then
                    food = true
                    break
                end
            end
        end
        if not fits then
            if claimFree(t.key, id, now) then heavy = heavy + 1 end
        elseif claimFree(t.key, id, now) then
            local stand = nil
            if t.kind == "floor" then
                local key = keyOfSquare(t.sq)
                if t.sq:isFree(false) and not (failedStandUntil[key] and now < failedStandUntil[key])
                        and not (LOS.Steps and LOS.Steps.resting and LOS.Steps.resting(br, t.sq, now)) then
                    stand = t.sq
                end
            end
            if not stand then stand = Q.standingSquare(npc, t.sq, br, now, failedStandUntil) end
            if stand then
                local d = IsoUtils.DistanceToSquared(npc:getX(), npc:getY(), t.sq:getX() + 0.5, t.sq:getY() + 0.5)
                local priority = 8
                local Td = LOS.Tidy
                local roomRank = Td and Td.roomPriorityRankOfSquare(t.sq) or 0
                if roomFor and t.c == roomFor then
                    priority = 0
                    d = -1
                -- Player-marked priority items go before food.
                elseif hasPriority(t.items) or (wantRoom[t.c] and now < wantRoom[t.c] and t.dest and t.dest.c ~= t.c) then
                    priority = 1
                    d = 0
                elseif sb("EnableTidyPriority") and food then
                    priority = 2
                elseif roomRank > 0 then
                    priority = 7 - roomRank
                elseif sb("EnableTidyPriority") and t.main then
                    priority = 7
                end
                -- Track the most urgent expiry among food items in this target.
                local targetExpiry = nil
                if priority == 2 then
                    for _, it in ipairs(t.items) do
                        local e = expiryOf(it)
                        if e and (targetExpiry == nil or e > targetExpiry) then
                            targetExpiry = e
                        end
                    end
                end
                if priority > 1 and reach2 and d > reach2 then
                    if Q.debug then LOS.log("TIDY DEBUG npc=%d skips far target %s (d2=%d > reach2=%d)", npc and npc:getID() or -1, tostring(t.key), d, reach2) end
                    d = nil
                end
                if d then
                    local better = false
                    if not bestPriority or priority < bestPriority then
                        better = true
                    elseif priority == bestPriority then
                        -- Expiry-first: prefer food with soonest expiry.
                        if priority == 2 and targetExpiry and bestExpiry then
                            if targetExpiry > bestExpiry then better = true
                            elseif targetExpiry == bestExpiry and (not bestD or d < bestD) then better = true
                            end
                        elseif not bestD or d < bestD then
                            better = true
                        end
                    end
                    if better then
                        best, bestD, bestPriority, bestExpiry = t, d, priority, targetExpiry
                    end
                end
            end
        end
    end
    if Q.debug then
        if best then
            LOS.log("TIDY DEBUG choose npc=%d picked %s priority=%d d2=%s heavy=%d", npc and npc:getID() or -1,
                tostring(best.key), bestPriority or -1, tostring(bestD), heavy)
        else
            LOS.log("TIDY DEBUG choose npc=%d found no target (heavy=%d)", npc and npc:getID() or -1, heavy)
        end
    end
    return best, heavy
end

-- Take everything that fits out of this container in one go, whatever its
-- destination, instead of one destination per trip. Returns the new w, hurt.
function Q.takeMore(npc, id, br, now, place, best, picks, w, hurt, max,
                    lookOver, costOn, fitsOn, claims, claimFree)
    for _, t in ipairs(lookOver(now, place)) do
        if t ~= best and t.kind == "container" and t.c == best.c and claimFree(t.key, id, now) then
            local took = false
            for _, it in ipairs(t.items) do
                local iw = costOn(npc, it)
                if w + iw <= max * HAUL_FREE and fitsOn(npc, it, false) and (hurt == nil or iw <= hurt) then
                    table.insert(picks, it)
                    br.tidyDests[it] = t.dest
                    w = w + iw
                    if hurt then hurt = hurt - iw end
                    took = true
                end
            end
            if took then claims[t.key] = { id = id, untilMs = now + CLAIM_MS } end
        end
    end
    return w, hurt
end

-- Failure at a spot -------------------------------------------------------------

-- A side that did not work is set aside for 5 minutes, then 10, then 30 on
-- repeat failures, so the next try picks another side. A mess nobody can get
-- to is left alone for 10 minutes (longer on repeat), with everything else
-- planned out of that same piece of furniture left too.
-- How many times a tidy spot couldn't be reached. Entries are { n, h } (h = game
-- hours of the last failure); old saves stored a plain number. A count older
-- than a game day is forgotten, and a success clears it (Q.onDone).
local TRIES_FORGET_H = 24
local function hoursNow() return getGameTime():getWorldAgeHours() end
local function triesOf(unreachedTries, key)
    local e = unreachedTries[key]
    if type(e) == "number" then return e end
    if type(e) == "table" and hoursNow() - (e.h or 0) <= TRIES_FORGET_H then return e.n or 0 end
    return 0
end

function Q.onDone(job, unreachedTries)
    if job and job.task and unreachedTries then unreachedTries[job.task] = nil end
end

function Q.onFail(id, job, run, now, claims, unreachedTries, failedStandUntil, markUnreached, planned)
    claims = claims or {}
    unreachedTries = unreachedTries or {}
    failedStandUntil = failedStandUntil or {}
    pruneStands(now, failedStandUntil)
    -- A failed walk (nowhere to go from where it stands) must not let the tidier
    -- start the next trip at once: each try fails in the same second and leaves
    -- more of the base marked for 10 minutes. Wait a little, longer on repeats.
    if run.failedWalk then
        local br = run.br or (LOS.Brain and LOS.Brain.state and LOS.Brain.state[id])
        if br then
            local n = (br.tidyFailAt and now - br.tidyFailAt < 120000) and (br.tidyFails or 1) + 1 or 1
            br.tidyFails, br.tidyFailAt = n, now
            local wait = n == 1 and 15000 or (n == 2 and 30000 or 60000)
            br.tidyIdleUntil = math.max(br.tidyIdleUntil or 0, now + wait)
        end
    end
    if job.stand and sb("EnableFailedSideMemory") then
        local key = keyOfSquare(job.stand)
        local e = failedStandCounts[key]
        if type(e) ~= "table" or now - (e.at or 0) > FAIL_FORGET_MS then e = { n = 0 } end
        e.n, e.at = e.n + 1, now
        failedStandCounts[key] = e
        local skipMs = 300000
        if e.n == 2 then skipMs = 600000
        elseif e.n >= 3 then skipMs = 1800000 end
        failedStandUntil[key] = now + skipMs
        -- another side may still work: only this approach is set aside for now
        if run.failedWalk and e.n < 3 then
            LOS.log("TIDY npc=%d could not reach approach tile %s; will try another side", id, keyOfSquare(job.stand))
            return
        end
        if job.kind == "put" and job.container and e.n < 3 then
            LOS.log("TIDY npc=%d couldn't use the %s at %d,%d from that side; will try another side", id,
                tostring(job.container:getType()), job.object and job.object:getX() or 0, job.object and job.object:getY() or 0)
            return
        end
    end
    -- Where things go couldn't be reached: pass it over a while, so its things go
    -- elsewhere or wait, instead of walking to it again at once.
    if job.kind == "put" and job.container then
        if markUnreached then markUnreached(job.container) end
        if LOS.QStatus then
            LOS.QStatus.set(id, string.format("Can't reach the %s at %d,%d to put things away", tostring(job.container:getType()),
                job.object and job.object:getX() or 0, job.object and job.object:getY() or 0), 120000)
        end
        LOS.log("TIDY npc=%d couldn't get to where things go (the %s at %d,%d): passed over for now, its things go elsewhere or wait",
            id, tostring(job.container:getType()), job.object and job.object:getX() or 0, job.object and job.object:getY() or 0)
        return
    end
    local leaveMs = CLAIM_MS * 5
    if job.task then
        local n = triesOf(unreachedTries, job.task) + 1
        unreachedTries[job.task] = { n = n, h = hoursNow() }
        leaveMs = leaveMs * ((n >= 3 and 12) or (n == 2 and 3) or 1)
        claims[job.task] = { id = -1, untilMs = now + leaveMs }
    end
    -- every other move planned out of that same piece of furniture is left too
    if job.kind ~= "pickup" and job.container and planned then
        for _, t in ipairs(planned) do
            if t.kind == "container" and t.c == job.container then claims[t.key] = { id = -1, untilMs = now + leaveMs } end
        end
    end
    if LOS.QStatus then
        local where = job.container and ("the " .. tostring(job.container:getType())) or "a mess"
        LOS.QStatus.set(id, string.format("Can't get to %s to tidy it: left for %d min", where, math.floor(leaveMs / 60000)), 120000)
    end
    LOS.log("TIDY npc=%d couldn't get to the mess: it and everything else planned out of there is left for %d minutes",
        id, math.floor(leaveMs / 60000))
end

-- Scanning what goes out of the base --------------------------------------------

-- Is this item in the right place where it is?
-- A designated main storage is a sorting source: its contents go into marked
-- category containers, even if the main box also has a mark.
-- Perishables leave a shelf for a working fridge or freezer with room, even a
-- shelf marked for that food (LOSQ_Cold picks the cold place).
local function holdsKind(mark, kind)
    if not (mark and mark.types and kind) then return false end
    if mark.types[kind] then return true end
    local parent = St.PARENT[kind]
    if parent and mark.types[parent] and not St.markedFor(kind) then return true end
    return FOOD[kind] == true and (mark.types.dryfood or mark.types.freshfood or mark.types.usefirst) == true
end

function Q.rightFor(src, kind, it)
    if kind == "media" then return true end
    if src.main then return false end
    local right = holdsKind(src.mark, kind)
    if right and St.perishable(kind) and not src.cold and not COLD[src.c:getType()] then
        local _, _, _, what = St.placeFor(kind, src.sq:getX(), src.sq:getY(), it)
        if what == "cold" then right = false end
    end
    return right
end

-- Food in a fridge or freezer without power goes back to the shelves.
-- Main and marked sources carry no cold flag, so the container type counts too.
function Q.deadCold(src, it)
    return (src.cold or COLD[src.c:getType()] == true) and not src.house and instanceof(it, "Food") and not src.c:isPowered()
end

-- Anywhere that keeps food will do, but not another fridge without power.
function Q.deadColdDest(dc)
    return not (COLD[dc:getType()] and not dc:isPowered())
end

-- Picked up off the floor: into the backpack if it fits.
function Q.stowed(npc, it)
    if LOS.Scavenge and LOS.Scavenge.stow then LOS.Scavenge.stow(npc, it) end
end


print("[LOSQ] tidy hooks loaded")
return Q
