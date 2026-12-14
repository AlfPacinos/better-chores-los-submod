










require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Records"
require "LastOnesStanding/LOS_Scavenge"
require "LastOnesStanding/LOS_Loot"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Water"

local LOS = LastOnesStanding
local O = {}
LOS.Objectives = O

local SCAN_MS = 20000
local REST_MS = 120000
local NEXT_MS = 3000
local ARRIVE = 1.6

local WALK_TRIES = 2
local SPRING_RANGE = 7
local SPRING_ZOMBIE = 3
local GIVE_UP_HOURS = 6
local CALM_MS = 60000
local HIDE_MIN, HIDE_MAX = 12, 22
O.sprungGroups = O.sprungGroups or {}

function O.of(rec)
    if not rec then return nil end
    if rec.objective == nil and rec.role ~= "companion" then rec.objective = { kind = "scavenge" } end
    return rec.objective
end

function O.set(rec, objective)
    rec.objective = objective
end

local function describe(obj)
    if not obj then return "none" end
    if obj.kind == "ambush" then return obj.sprung and "ambush (sprung)" or "ambush (waiting)" end
    if obj.kind == "post" then return "holding a post" end
    if obj.kind == "raid" then return obj.assault and "attacking another group's home" or "raiding the player's base" end
    if obj.kind == "scout" then return "scouting for the player's base" end
    if obj.kind == "return" then return "heading home" end
    if obj.kind == "move" then return "moving on" end
    if obj.kind == "visit" then return "visiting the player (" .. tostring(obj.purpose) .. ")" end
    if obj.kind == "trip" then return "out to the building at " .. tostring(obj.key) .. " for its group" end
    return obj.kind
end
O.describe = describe



local function dropJob(br, why, id)
    if br.lootJob and why then
        LOS.log("LOOT npc=%d gave up on %s: %s", id, br.lootJob.key, why)
        br.lootSkip = br.lootSkip or {}
        br.lootSkip[br.lootJob.key] = true
    end
    br.lootJob = nil
end





local LOOT_QUEUES = 3
local function queueLoot(job, action)


    if job.refused == "none" or job.refused == "full" then return false end
    local own = action.onRefused
    action.onRefused = function(a, why)
        job.refused = why
        if own then own(a, why) end
    end
    job.queued = (job.queued or 0) + 1


    if job.queued > LOOT_QUEUES and not job.otherStood and not job.trunk and LOS.otherStand and job.object and job.object:getSquare() then
        local sq = LOS.otherStand(action.character, job.object:getSquare(), job.stand)
        if sq then
            job.otherStood, job.stand, job.queued = true, sq, 0
            LOS.log("LOOT npc=%s can't reach in from here; round to its other side at %d,%d", tostring(LOS.idOf(action.character)),
                sq:getX(), sq:getY())
            return true
        end
    end
    if job.queued > LOOT_QUEUES then return false end
    if job.queued >= 2 and job.stand then action.atSquare = job.stand end
    ISTimedActionQueue.add(action)
    return true
end
O.queueLoot = queueLoot



local function openLid(npc, job, tag)
    if job.trunk and job.door and job.door:getDoor() and not job.door:getDoor():isOpen() and ISOpenVehicleDoor then
        local open = ISOpenVehicleDoor:new(npc, job.object, job.door)
        open.tag = tag
        ISTimedActionQueue.add(open)
    end
end

function LOS.onLooted(npc, count)
    local br = LOS.Brain and LOS.Brain.state[LOS.idOf(npc) or -1]
    if not br then return end
    br.lootJob = nil
    br.nextLootScan = getTimestampMs() + NEXT_MS
end

function LOS.onStored(npc, count, left)
    local br = LOS.Brain and LOS.Brain.state[LOS.idOf(npc) or -1]
    if not br then return end


    local hauling = br.storeJob ~= nil
    local into = br.storeJob and br.storeJob.container
    br.storeJob = nil
    br.nextLootScan = getTimestampMs() + NEXT_MS

    if left > 0 and hauling and LOS.Storage then LOS.Storage.markFull(npc, into) end
    if LOS.Base then LOS.Base.onStored(npc, count) end
end




local HAUL_TRIP = 0.75

local function startStore(id, npc, br, role, now, ctx, why)


    local counts, only, most = {}, nil, 0
    for _, it in ipairs(LOS.Scavenge.haulItems(npc)) do
        local t = LOS.Storage.typeOf(it)
        if t then
            counts[t] = (counts[t] or 0) + 1
            if counts[t] > most then only, most = t, counts[t] end
        end
    end
    local obj, c, sq, door = nil, nil, nil, nil
    if only then obj, c, sq = LOS.Storage.targetFor(only, npc:getX(), npc:getY()) end

    if not obj then
        only = nil
        obj, c, sq, door = LOS.Storage.haulTarget(npc)
    end
    if not obj then
        if not br.storeUnloadedLogged then
            br.storeUnloadedLogged = true
            LOS.log("STORE npc=%d can't take its load: the group's storage isn't loaded (too far from the player)", id)
        end
        return false
    end


    local fits = false
    for _, it in ipairs(LOS.Scavenge.haulItems(npc)) do
        if (only == nil or LOS.Storage.typeOf(it) == only) and c:hasRoomFor(npc, it) then fits = true; break end
    end
    -- mod change: its own place is full; have the tidying make room there, so what
    -- goes to the general storage now is moved to its own place once there's room
    if not fits and only and c and LOS.Tidy and LOS.Tidy.askRoom then LOS.Tidy.askRoom(c) end


    if not fits and only then
        local kinds = {}
        for t in pairs(counts) do if t ~= only then kinds[#kinds + 1] = t end end
        table.sort(kinds, function(a, b)
            if counts[a] ~= counts[b] then return counts[a] > counts[b] end
            return tostring(a) < tostring(b)
        end)
        for _, t in ipairs(kinds) do
            local o2, c2, s2 = LOS.Storage.targetFor(t, npc:getX(), npc:getY())
            if o2 and c2 then
                for _, it in ipairs(LOS.Scavenge.haulItems(npc)) do
                    if LOS.Storage.typeOf(it) == t and c2:hasRoomFor(npc, it) then
                        obj, c, sq, only, fits = o2, c2, s2, t, true
                        break
                    end
                end
            end
            if fits then break end
        end
    end


    if not fits and only then
        local o2, c2, s2, d2 = LOS.Storage.haulTarget(npc)
        if o2 then
            for _, it in ipairs(LOS.Scavenge.haulItems(npc)) do
                if c2:hasRoomFor(npc, it) then
                    obj, c, sq, door, only, fits = o2, c2, s2, d2, nil, true
                    break
                end
            end
        end
    end
    if not fits then
        LOS.Storage.markFull(npc, only == nil and c or nil)
        return false
    end

    local trunk = instanceof(obj, "BaseVehicle")
    local stand = trunk and sq or LOS.Scavenge.standingSquare(npc, sq)
    if not stand then return false end
    br.storeJob = { object = obj, container = c, stand = stand, at = now, tries = 0, only = only, trunk = trunk, door = door }
    local d = IsoUtils.DistanceTo(npc:getX(), npc:getY(), stand:getX() + 0.5, stand:getY() + 0.5)
    LOS.log("STORE npc=%d takes %.1f weight to the group's storage %.0f tiles away (%s%s)", id,
        LOS.Scavenge.haulWeight(npc), d, why, only and (": its " .. LOS.Storage.typeLabel(only) .. " to the place marked for it") or "")
    return true
end

O.startStore = startStore




local function foughtSinceWalk(br, job)
    return br.fightAt ~= nil and job.walkAt ~= nil and br.fightAt >= job.walkAt
end




local WALK_MOST = 24
local function countWalk(br, job, here, now, npc)
    local closer = job.walkFrom ~= nil and here < job.walkFrom - 1.0
    local moved = false
    if npc then
        local x, y = npc:getX(), npc:getY()
        moved = job.walkX ~= nil and IsoUtils.DistanceTo(x, y, job.walkX, job.walkY) >= 1.0
        job.walkX, job.walkY = x, y
    end
    if foughtSinceWalk(br, job) or closer or moved then job.tries = 0 end
    job.tries = (job.tries or 0) + 1
    job.walks = (job.walks or 0) + 1
    job.walkAt, job.walkFrom = now, here
end
O.countWalk = countWalk


local function walkSpent(br, job)
    if foughtSinceWalk(br, job) then return false end
    return (job.tries or 0) >= WALK_TRIES or (job.walks or 0) >= WALK_MOST
end
O.walkSpent = walkSpent



local function sideTaken(br, job)
    local s = br.sideTaken
    if not (s and job and job.stand) then return end
    br.sideTaken = nil
    if s.fx == job.stand:getX() and s.fy == job.stand:getY() and s.fz == job.stand:getZ() then
        local sq = getCell():getGridSquare(s.x, s.y, s.z)
        if sq then job.stand = sq end
    end
end
O.sideTaken = sideTaken



local THRU_AGAIN = 2
local function failedWalk(job, f, tag)
    if not (f and f.tag == tag and f.at >= job.at) or f.at == job.thruFail then return false end
    if f.spent == false and (job.thruRetries or 0) < THRU_AGAIN then
        job.thruRetries, job.thruFail = (job.thruRetries or 0) + 1, f.at
        return false
    end
    return true
end
O.failedWalk = failedWalk


local function storeStep(id, npc, br, role, now, ctx)
    local job = br.storeJob
    sideTaken(br, job)
    local here = IsoUtils.DistanceTo(npc:getX(), npc:getY(), job.stand:getX() + 0.5, job.stand:getY() + 0.5)
    if LOS.atSquare(npc, job.stand, ARRIVE) then
        local items = LOS.Scavenge.haulItems(npc)
        if job.only then
            local kind = {}
            for _, it in ipairs(items) do
                if LOS.Storage.typeOf(it) == job.only then table.insert(kind, it) end
            end
            items = kind
        end
        if #items == 0 or not job.object:getSquare() then
            br.storeJob = nil
            return false
        end
        ctx.setState(br, role, now, "haul", string.format("(putting %d things in the group's storage)", #items))

        openLid(npc, job, "store")
        local put = LOSLoot:new(npc, job.object, job.container, items, { store = true })
        if job.trunk then put.atSquare, put.door = job.stand, job.door end
        if not queueLoot(job, put) then
            LOS.log("STORE npc=%d couldn't reach into the group's storage after %d tries; keeps its load for now", id, LOOT_QUEUES)
            br.storeJob = nil
            br.storeRetryAt = now + REST_MS
            return false
        end
        return true
    end
    local f = br.walkFail
    if failedWalk(job, f, "store") or walkSpent(br, job) then
        LOS.log("STORE npc=%d couldn't get to the group's storage; keeps its load for now", id)
        br.storeJob = nil
        br.storeRetryAt = now + REST_MS
        return false
    end
    if ctx.standUp(npc, br, "store") then return true end
    countWalk(br, job, here, now, npc)
    ctx.setState(br, role, now, "haul", string.format("(to the group's storage, %.0f tiles)", here))
    ctx.orderMove(npc, job.stand, here > 15, "store")
    return true
end
O.storeStep = storeStep



local WALK_SAID_MS = 600000
local WALK_LINES = { "I can't get over there.", "There's no way through to that.", "Can't get to it from here." }
local function walkFailed(npc, br, now)
    if now - (br.walkSaidAt or -WALK_SAID_MS) >= WALK_SAID_MS then
        br.walkSaidAt = now
        LOS.say(npc, WALK_LINES[ZombRand(#WALK_LINES) + 1])
    end
    return "failed"
end





local WALK_MEMO_FAILS = 3
local WALK_MEMO_MS = 180000
local WALK_MEMO_PRUNE_MS = 60000
local function memoKey(job, tag)
    local s = job.stand
    return tostring(tag) .. ":" .. tostring(s:getX()) .. "," .. tostring(s:getY()) .. "," .. tostring(s:getZ())
end
local function memoFailed(npc, br, now, key, what)
    br.walkMemo = br.walkMemo or {}
    local m = br.walkMemo[key]
    if not m then
        m = { fails = 0 }
        br.walkMemo[key] = m
    end
    m.fails, m.at = m.fails + 1, now
    if m.fails >= WALK_MEMO_FAILS then
        m.fails, m.untilMs = 0, now + WALK_MEMO_MS
        LOS.log("WALK npc=%s couldn't get %s (%s) %d times in a row: left alone for %d min", tostring(LOS.idOf and LOS.idOf(npc) or "?"),
            tostring(what), key, WALK_MEMO_FAILS, math.floor(WALK_MEMO_MS / 60000))
    end
end
local function memoPrune(br, now)
    if not br.walkMemo or now < (br.walkMemoPruneAt or 0) then return end
    br.walkMemoPruneAt = now + WALK_MEMO_PRUNE_MS
    for k, m in pairs(br.walkMemo) do
        if now >= (m.untilMs or 0) and now - (m.at or 0) > WALK_MEMO_MS then br.walkMemo[k] = nil end
    end
end


local function walkTo(npc, br, role, now, ctx, job, tag, what)
    sideTaken(br, job)
    local here = IsoUtils.DistanceTo(npc:getX(), npc:getY(), job.stand:getX() + 0.5, job.stand:getY() + 0.5)
    local key = memoKey(job, tag)
    memoPrune(br, now)
    if LOS.atSquare(npc, job.stand, ARRIVE) then
        if br.walkMemo then br.walkMemo[key] = nil end
        return "here"
    end
    local m = br.walkMemo and br.walkMemo[key]
    if m and now < (m.untilMs or 0) then return walkFailed(npc, br, now) end
    local f = br.walkFail
    if failedWalk(job, f, tag) or walkSpent(br, job) then
        memoFailed(npc, br, now, key, what)
        return walkFailed(npc, br, now)
    end
    if ctx.standUp(npc, br, tag) then return "busy" end
    countWalk(br, job, here, now, npc)
    ctx.setState(br, role, now, tag, string.format("(%s, %.0f tiles)", what, here))
    ctx.orderMove(npc, job.stand, here > 15, tag)
    return "busy"
end
O.walkTo = walkTo






local FETCH_MAX = 4
local FETCH_IDLE_MS = 120000

local function fetchIdle(id, npc, br, now, line)
    br.fetchIdleUntil = now + FETCH_IDLE_MS
    if line and br.fetchSaid ~= line then
        br.fetchSaid = line
        LOS.say(npc, line)
        LOS.log("FETCH npc=%d waits: %s", id, line)
    end
    return false
end



LOS.wantTests.bottle = function(it) return it:getFluidContainer() ~= nil and LOS.Water.isFillable(it) end
local function emptyBottles(c, max)
    local out, liquids = {}, 0
    local items = c:getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)


        if it:getFluidContainer() then
            liquids = liquids + 1
            if #out < max and LOS.Water.isFillable(it) then table.insert(out, it) end
        end
    end
    return out, liquids
end

function O.fetchWater(id, npc, br, rec, role, cur, now, ctx)
    if cur and (cur.tag == "fetch" or cur.tag == "store" or cur.Type == "LOSLoot" or cur.Type == "ISTakeWaterAction") then
        return true
    end
    if cur then return false end
    if br.storeJob then return storeStep(id, npc, br, role, now, ctx) end
    if now < (br.fetchIdleUntil or 0) then return false end
    local obj, c, ssq = LOS.Storage.anchor()
    if not obj then
        return fetchIdle(id, npc, br, now, LOS.Storage.get() and "The storage is too far from here." or "We've got no storage to fill.")
    end
    if not LOS.Storage.hauling() then

        if br.fetchSaid ~= "full" then
            br.fetchSaid = "full"
            LOS.log("FETCH npc=%d waits: %s", id, LOS.Storage.sayFull(npc, false))
        end
        return fetchIdle(id, npc, br, now, nil)
    end

    local job = br.fetchJob
    if not job then
        local carried, toFill, other = LOS.Scavenge.haulItems(npc), {}, 0
        for _, it in ipairs(carried) do
            if LOS.Water.isFillable(it) then table.insert(toFill, it) else other = other + 1 end
        end
        if #toFill > 0 then br.fetchCollects = nil end
        if #carried > 0 and (br.fetchFilled or #toFill == 0 or other > 0) then

            br.fetchFilled = nil
            if startStore(id, npc, br, role, now, ctx, "water fetched") then return storeStep(id, npc, br, role, now, ctx) end
            return fetchIdle(id, npc, br, now, nil)
        elseif #toFill > 0 then
            local src, sq, stand = LOS.Water.findSource(ssq:getX(), ssq:getY(), ssq:getZ(), LOS.Water.FETCH_RADIUS, npc)
            if not src then

                fetchIdle(id, npc, br, now, "There's no clean water near the storage.")
                if startStore(id, npc, br, role, now, ctx, "no water to fill them at") then return storeStep(id, npc, br, role, now, ctx) end
                return false
            end
            job = { kind = "fill", object = src, stand = stand, at = now, tries = 0 }
            LOS.log("FETCH npc=%d takes %d bottles to the water at %d,%d", id, #toFill, sq:getX(), sq:getY())
        else
            -- mod change: the base holds the drinks target (litres), so no more trips for now
            if LOS.QTargets and LOS.QTargets.reached("water", id) then
                return fetchIdle(id, npc, br, now, "We've got enough to drink stored for now.")
            end
            if not LOS.Water.findSource(ssq:getX(), ssq:getY(), ssq:getZ(), LOS.Water.FETCH_RADIUS, npc) then
                return fetchIdle(id, npc, br, now, "There's no clean water near the storage.")
            end
            local bottles, liquids = emptyBottles(c, FETCH_MAX)


            if #bottles == 0 then
                for _, e in ipairs(LOS.Storage.containers()) do
                    if e.c ~= c then
                        local b2, l2 = emptyBottles(e.c, FETCH_MAX)
                        liquids = liquids + l2
                        if #b2 > 0 then
                            bottles, obj, c, ssq = b2, e.obj, e.c, e.sq
                            break
                        end
                    end
                end
            end
            if #bottles == 0 then
                if br.fetchSaid == nil then
                    LOS.log("FETCH npc=%d: the storage holds %d things, %d of them with a liquid in, none a bottle to fill",
                        id, c:getItems():size(), liquids)
                end

                if liquids == 0 and LOS.need(id, npc, "bottle", "bottles to fill") then return false end
                return fetchIdle(id, npc, br, now, liquids > 0 and "The bottles in the storage are all full."
                    or "There are no bottles in the storage to fill.")
            end
            local stand = LOS.Scavenge.standingSquare(npc, ssq)
            if not stand then return fetchIdle(id, npc, br, now, nil) end
            job = { kind = "collect", object = obj, container = c, stand = stand, at = now, tries = 0 }
            LOS.log("FETCH npc=%d goes for empty bottles in the group's storage", id)
        end
        br.fetchJob, br.fetchSaid = job, nil
    end
    local r = walkTo(npc, br, role, now, ctx, job, "fetch", job.kind == "fill" and "to the water" or "to the storage")
    if r == "busy" then return true end
    br.fetchJob = nil
    if r == "failed" then
        LOS.log("FETCH npc=%d couldn't get %s", id, job.kind == "fill" and "to the water" or "to the storage")
        fetchIdle(id, npc, br, now, nil)

        if job.kind == "fill" and startStore(id, npc, br, role, now, ctx, "couldn't get to the water") then return storeStep(id, npc, br, role, now, ctx) end
        return false
    end
    if job.kind == "collect" then
        local empties = emptyBottles(job.container, FETCH_MAX)
        if #empties == 0 then return false end


        br.fetchCollects = (br.fetchCollects or 0) + 1
        if br.fetchCollects > LOOT_QUEUES then
            br.fetchCollects = nil
            LOS.log("FETCH npc=%d gave up taking empty bottles from the storage", id)
            return fetchIdle(id, npc, br, now, "I can't get the bottles out of the storage.")
        end
        local hauled = {}
        for i = 1, #empties do hauled[i] = true end
        ctx.setState(br, role, now, "fetch", string.format("(taking %d empty bottles)", #empties))


        ISTimedActionQueue.add(LOSLoot:new(npc, job.object, job.container, empties, { hauled = hauled,
            onRefused = function(_, why) if why == "full" or why == "none" then br.fetchCollects = LOOT_QUEUES end end }))
        return true
    end

    if not LOS.Water.isCleanSource(job.object) then return false end
    local toFill = {}
    for _, it in ipairs(LOS.Scavenge.haulItems(npc)) do
        if LOS.Water.isFillable(it) then table.insert(toFill, it) end
    end
    local n = LOS.Water.useSource(npc, job.object, false, toFill)
    br.fetchFilled = true
    ctx.setState(br, role, now, "fetch", string.format("(filling %d bottles)", n))
    return n > 0
end




local RESUPPLY_RANGE = 40
local RESUPPLY_CHECK_MS = 30000
local AVOID_MS = 600000

function O.resupply(id, npc, br, rec, role, cur, now, ctx)
    if not LOS.Storage then return false end
    if cur and (cur.tag == "resupply" or (br.resupplyJob and cur.Type == "LOSLoot")) then return true end
    local job = br.resupplyJob
    if not job then
        if now < (br.nextResupply or 0) then return false end
        br.nextResupply = now + RESUPPLY_CHECK_MS
        local needs = LOS.Storage.needs(npc)
        if not needs then return false end


        local avoid = {}
        for c, untilMs in pairs(br.resupplyAvoid or {}) do
            if untilMs > now then avoid[c] = true else br.resupplyAvoid[c] = nil end
        end
        local obj, c, sq, picks, door = LOS.Storage.resupplySource(npc, needs, avoid, RESUPPLY_RANGE)
        if not obj then return false end
        local d = IsoUtils.DistanceTo(npc:getX(), npc:getY(), sq:getX() + 0.5, sq:getY() + 0.5)
        if d > RESUPPLY_RANGE then return false end

        local trunk = instanceof(obj, "BaseVehicle")
        local stand = trunk and sq or LOS.Scavenge.standingSquare(npc, sq)
        if not stand then return false end
        local what = {}
        for k, n in pairs(needs) do table.insert(what, k .. " " .. n) end
        LOS.log("RESUPPLY npc=%d goes to the group's storage (%.0f tiles) for %s", id, d, table.concat(what, ", "))
        br.resupplyJob = { object = obj, container = c, stand = stand, at = now, tries = 0, trunk = trunk, door = door }
        job = br.resupplyJob
    end
    sideTaken(br, job)
    local here = IsoUtils.DistanceTo(npc:getX(), npc:getY(), job.stand:getX() + 0.5, job.stand:getY() + 0.5)
    if LOS.atSquare(npc, job.stand, ARRIVE) then

        local picks = LOS.Storage.resupplyPicks(npc, job.container, LOS.Storage.needs(npc) or {})
        if #picks == 0 or not job.object:getSquare() then
            br.resupplyJob = nil
            return false
        end
        ctx.setState(br, role, now, "resupply", string.format("(taking %d things from the group's storage)", #picks))

        if LOS.Bonds and role == "companion" then
            local picked, tookFood = {}, false
            for _, it in ipairs(picks) do
                picked[it:getID()] = true
                if instanceof(it, "Food") then tookFood = true end
            end
            if tookFood then
                local left = false
                local items = job.container:getItems()
                for i = 0, items:size() - 1 do
                    local it = items:get(i)
                    if instanceof(it, "Food") and not picked[it:getID()] and LOS.Needs.foodProblem(it) == nil then
                        left = true
                        break
                    end
                end
                if not left then LOS.Bonds.onTookLastFood(id, npc) end
            end
        end


        openLid(npc, job, "resupply")
        local take = LOSLoot:new(npc, job.object, job.container, picks)
        if job.trunk then take.atSquare, take.door = job.stand, job.door end
        if not queueLoot(job, take) then
            LOS.log("RESUPPLY npc=%d gave up taking from the group's storage (%s): tries another for %d min", id,
                tostring(job.refused or "out of reach"), math.floor(AVOID_MS / 60000))
            br.resupplyAvoid = br.resupplyAvoid or {}
            br.resupplyAvoid[job.container] = now + AVOID_MS
            br.resupplyJob = nil
            br.nextResupply = now + RESUPPLY_CHECK_MS
            return false
        end
        return true
    end
    local f = br.walkFail
    if failedWalk(job, f, "resupply") or walkSpent(br, job) then
        LOS.log("RESUPPLY npc=%d couldn't get to the group's storage: tries another for %d min", id, math.floor(AVOID_MS / 60000))
        br.resupplyAvoid = br.resupplyAvoid or {}
        br.resupplyAvoid[job.container] = now + AVOID_MS
        br.resupplyJob = nil
        br.nextResupply = now + RESUPPLY_CHECK_MS
        return false
    end
    if ctx.standUp(npc, br, "resupply") then return true end
    countWalk(br, job, here, now, npc)
    ctx.setState(br, role, now, "resupply", string.format("(to the group's storage, %.0f tiles)", here))
    ctx.orderMove(npc, job.stand, here > 15, "resupply")
    return true
end



local ELSEWHERE_MS = 45000
local AT_SPOT = 16
local function elsewhere(id, npc, br, now)
    local rec = LOS.Records.get(id)
    local o = rec and rec.order
    if not (o and o.kind == "scavenge" and o.x) or now < (br.elsewhereAt or 0) then return false end

    if o.house then
        LOS.say(npc, o.looted and "That's everything I could use in here." or "Nothing worth taking in here.")
        LOS.log("LOOT npc=%d has been through the house at %d,%d (%s): back to following", id, o.house.x, o.house.y, o.looted and "took things" or "nothing for it")
        rec.order = { kind = "follow" }
        rec.objective = { kind = "none" }
        return true
    end
    if IsoUtils.DistanceTo(npc:getX(), npc:getY(), o.x + 0.5, o.y + 0.5) > AT_SPOT then return false end
    br.elsewhereAt = now + ELSEWHERE_MS
    local from = string.format("%d,%d", o.x, o.y)
    local what, info = LOS.Scavenge.elsewhere(npc, o)
    local dir = "?"
    if info and LOS.Hail and LOS.Hail.direction then dir = LOS.Hail.direction(npc:getX(), npc:getY(), info.x, info.y) end
    if what == "moved" then
        br.lootSkip = {}
        br.nextLootScan = now + NEXT_MS
        o.walkInAt = now
        if not o.looted and not o.saidEmpty then
            o.saidEmpty = true
            LOS.say(npc, string.format(LOS.T("Nothing out here to search. I'll try the houses to the %s."), dir))
        elseif now >= (br.nextPlaceSay or 0) then
            br.nextPlaceSay = now + 120000
            LOS.say(npc, "Nothing more here. I'll try the next place.")
        end
        LOS.log("LOOT npc=%d nothing more for it round %s: on to the building %.0f tiles to the %s (order now at %d,%d)", id,
            from, info.dist, dir, o.x, o.y)
        return true
    elseif what == "far" then
        LOS.say(npc, string.format(LOS.T("There's nothing out here to search. The nearest houses are a long way to the %s."), dir))
        LOS.log("LOOT npc=%d nothing to search round %s, and the nearest building not searched out is %.0f tiles to the %s: out of reach",
            id, from, info.dist, dir)


        if LOS.Expedition and LOS.Expedition.explore(id, o.backBy or false) then return true end


        LOS.Orders.endRun(rec, "searched out", { said = true })
        return true
    elseif what == "none" then
        LOS.say(npc, "Everything around here's been picked over.")
        LOS.log("LOOT npc=%d nothing to search round %s and no building left that its group hasn't searched out", id, from)
        if LOS.Expedition and LOS.Expedition.explore(id, o.backBy or false) then return true end
        LOS.Orders.endRun(rec, "searched out", { said = true })
        return true
    end
    return false
end




function O.nudge(id, npc, br, now, idleMs)
    if br.lootJob or br.storeJob or br.entry then return false end
    LOS.log("IDLE npc=%d out scavenging has done nothing for %d s: looks for the next thing to search now", id, math.floor((idleMs or 0) / 1000))
    br.nextLootScan, br.elsewhereAt = now, 0
    return true
end




local function scavenge(id, npc, br, role, cur, now, ctx, haul, own)

    if br.entry and LOS.Entry then
        local busy, inside = LOS.Entry.step(id, npc, br, role, cur, now, ctx)
        if busy then return true end
        if inside then
            if br.lootJob then br.lootJob.at, br.lootJob.tries = now, 0 end
        else
            dropJob(br, "no way in", id)
            return false
        end
    end
    if cur and (cur.Type == "LOSLoot" or cur.tag == "loot" or cur.tag == "store") then return true end
    if cur then return false end

    if br.storeJob then return storeStep(id, npc, br, role, now, ctx) end


    local order = LOS.Records.get(id) and LOS.Records.get(id).order
    local mayStore = haul == true and LOS.Storage.hauling() and now >= (br.storeRetryAt or 0) and not (order and order.house)
    local haulW = LOS.Scavenge.haulWeight(npc)
    if mayStore and not br.lootJob and haulW > 0 and haulW >= LOS.Scavenge.haulLoad(npc) * HAUL_TRIP then
        if startStore(id, npc, br, role, now, ctx, "a full load") then return storeStep(id, npc, br, role, now, ctx) end
    end

    local job = br.lootJob
    if job then
        sideTaken(br, job)
        local here = IsoUtils.DistanceTo(npc:getX(), npc:getY(), job.stand:getX() + 0.5, job.stand:getY() + 0.5)
        if LOS.atSquare(npc, job.stand, ARRIVE) then
            local picks, hauled = LOS.Scavenge.pick(npc, job.container, nil, haul)

            if job.object:getSquare() then LOS.Scavenge.remember(npc, job.key, job.container, picks) end
            if #picks == 0 or not job.object:getSquare() then
                dropJob(br, "nothing left for it", id)
                return false
            end

            local jsq = job.object:getSquare()
            if role ~= "companion" and LOS.Trespass and LOS.Storage and LOS.Storage.inBase(jsq:getX(), jsq:getY())
                    and LOS.Trespass.caughtLooting(id, npc, LOS.Records.get(id), now) then
                dropJob(br, "told to leave the base", id)
                return false
            end

            if role ~= "companion" and LOS.Theft and LOS.Theft.caught(id, npc, LOS.Records.get(id), jsq:getX(), jsq:getY(), now) then
                dropJob(br, "told to get out of someone's home", id)
                return false
            end
            ctx.setState(br, role, now, "scavenge", string.format("(searching %s)", tostring(job.container:getType())))
            if not queueLoot(job, LOSLoot:new(npc, job.object, job.container, picks, { hauled = hauled })) then
                dropJob(br, job.refused == "full" and "nothing it wants fits in its arms" or job.refused == "none"
                    and "what it wanted is gone" or "couldn't reach into it", id)
                return false
            end
            return true
        end
        local f = br.walkFail
        if failedWalk(job, f, "loot") then


            if LOS.Entry then
                if LOS.Entry.begin(id, npc, br, LOS.Records.get(id), job, now) then return true end
            end
            dropJob(br, "no way there", id)
            return false
        end
        if ctx.standUp(npc, br, "loot") then return true end
        if walkSpent(br, job) then
            dropJob(br, "didn't get there", id)
            return false
        end
        countWalk(br, job, here, now, npc)
        ctx.orderMove(npc, job.stand, false, "loot")
        return true
    end


    if br.sitUntil and now < br.sitUntil then return false end


    if LOS.Brain and LOS.Brain.calm and not LOS.Brain.calm(br, now) then return false end
    if now < (br.nextLootScan or 0) then return false end
    br.nextLootScan = now + SCAN_MS
    br.lootSkip = br.lootSkip or {}
    local f = LOS.Scavenge.find(npc, br.lootSkip, haul)
    if not f then

        if mayStore and LOS.Scavenge.haulWeight(npc) > 0 and startStore(id, npc, br, role, now, ctx, "nothing left around") then
            return storeStep(id, npc, br, role, now, ctx)
        end
        br.nextLootScan = now + REST_MS

        if role == "companion" and not own then elsewhere(id, npc, br, now) end
        return false
    end
    local frec = LOS.Records.get(id)
    if frec and frec.order then frec.order.looted = true end
    br.lootJob = { key = f.key, object = f.object, container = f.container, stand = f.stand, at = now, tries = 0 }
    local forGroup = 0
    for _ in pairs(f.hauled or {}) do forGroup = forGroup + 1 end

    LOS.log("LOOT npc=%d heading for %s at %d,%d,%d (%s; stand %d,%d; %.0f tiles; %d things it wants, %d of them for the group)",
        id, tostring(f.container:getType()), f.square:getX(), f.square:getY(), f.square:getZ(),
        f.square:isOutside() and "outdoors" or "indoors", f.stand:getX(), f.stand:getY(), f.dist, #f.picks, forGroup)
    if ctx.standUp(npc, br, "loot") then return true end
    countWalk(br, br.lootJob, f.dist, now, npc)
    ctx.setState(br, role, now, "scavenge", string.format("(%s %.0f tiles away: %d things it wants)",
        tostring(f.container:getType()), f.dist, #f.picks))
    ctx.orderMove(npc, f.stand, false, "loot")
    return true
end







O.FOOD_ASK_MS = 120000
local FOOD_YES = { "I'll have a look around.", "Yeah, I could eat. Looking.", "I'll see what's here.", "On it. Something's got to be around." }
local FOOD_HAVE = { "I've got some on me.", "I'm carrying food already.", "Got my own. I'm fine." }
local FOOD_NONE = { "Nothing to eat around here.", "I looked. There's no food here.", "Picked clean. Nothing." }
function O.askFood(id)
    local npc = LOS.Bodies.byId[id]
    local br = LOS.Brain and LOS.Brain.state and LOS.Brain.state[id]
    if not (npc and br) or npc:isDead() then return false end
    if LOS.Needs.carries(npc, "food") then
        LOS.say(npc, FOOD_HAVE[ZombRand(#FOOD_HAVE) + 1])
        LOS.log("FORAGE npc=%d asked to find food: carries some already", id)
        return false
    end
    br.foodAsked, br.lootSkip, br.nextLootScan = getTimestampMs(), {}, 0
    LOS.say(npc, FOOD_YES[ZombRand(#FOOD_YES) + 1])
    LOS.log("FORAGE npc=%d asked to find food: looks round it now", id)
    return true
end

function O.foodAsked(br, now)
    return br.foodAsked ~= nil and now - br.foodAsked < O.FOOD_ASK_MS
end

function O.forage(id, npc, br, role, cur, now, ctx)
    local asked = O.foodAsked(br, now)
    if br.foodAsked and not asked then br.foodAsked = nil end
    if asked and cur and not (cur.Type == "LOSLoot" or cur.tag == "loot") then
        ISTimedActionQueue.clear(npc)
        cur = nil
    end
    local had = br.lootJob ~= nil
    local busy = scavenge(id, npc, br, role, cur, now, ctx, false, true)
    if busy and not had and br.lootJob then
        LOS.log("FORAGE npc=%d %s: searches what is round it for itself", id, asked and "asked to find food" or "hungry with nothing to eat on it")
    end
    if br.foodAsked and (LOS.Needs.carries(npc, "food") or (not busy and not cur and not br.lootJob and (br.nextLootScan or 0) - now > SCAN_MS)) then
        if not LOS.Needs.carries(npc, "food") then
            LOS.say(npc, FOOD_NONE[ZombRand(#FOOD_NONE) + 1])
            LOS.log("FORAGE npc=%d asked to find food: nothing to eat round it", id)
        end
        br.foodAsked = nil
    end
    br.foraging = busy or nil
    return busy
end





local HOME_NEAR = 6
function O.comeHome(id, npc, br, rec, role, cur, now, ctx)
    if cur and (cur.Type == "LOSLoot" or cur.tag == "store" or cur.tag == "homeward") then return true end
    if cur then return true end
    br.lootJob = nil
    if br.storeJob then return storeStep(id, npc, br, role, now, ctx) end
    local s = LOS.Storage and LOS.Storage.get()
    if s and LOS.Storage.hauling() and now >= (br.storeRetryAt or 0) and LOS.Scavenge.haulWeight(npc) > 0
            and LOS.Storage.target() and startStore(id, npc, br, role, now, ctx, "back for the night") then
        return storeStep(id, npc, br, role, now, ctx)
    end
    local hx, hy, hz
    if s then
        hx, hy, hz = s.x, s.y, s.z or 0
    else
        local player = getSpecificPlayer(0)
        if not player or player:isDead() then return "home" end
        hx, hy, hz = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    end
    local d = IsoUtils.DistanceTo(npc:getX(), npc:getY(), hx + 0.5, hy + 0.5)
    if d <= HOME_NEAR then return "home" end
    if ctx.waitAfterFail(br, "homeward", now) then return false end
    if ctx.standUp(npc, br, "homeward") then return true end


    local sq = LOS.legToward(npc, hx, hy, hz, "homeward")
    if not sq then return false end
    ctx.setState(br, role, now, "homeward", string.format("(%.0f tiles from home)", d))
    ctx.orderMove(npc, sq, false, "homeward")
    return true
end





local HOME_LEASH = 25
local POST_RANGE = 4

local WATCH_UP_SAY_MS = 1800000

local WATCH_UP_LINES = { "Heading up top. I'll keep an eye on the road.", "Taking the watch. Holler if you need me.",
    "Going up on the platform for a while.", "Got the gate. Get some rest." }


local function homeOf(rec)
    local g = LOS.Population and LOS.Population.groupOf(rec)
    return g and g.home or nil
end








local GOING, THERE = "going", "there"
local function goHome(id, npc, br, role, cur, now, ctx, home, leash, what)
    if cur then return cur.tag == what and GOING or nil end
    local d = IsoUtils.DistanceTo(npc:getX(), npc:getY(), home.x + 0.5, home.y + 0.5)
    if d <= leash then return THERE end
    if ctx.waitAfterFail(br, what, now) then return nil end
    if ctx.standUp(npc, br, what) then return GOING end
    local sq = LOS.legToward(npc, home.x, home.y, home.z or 0, what)
    if not sq then return nil end
    ctx.setState(br, role, now, what, string.format("(%.0f tiles from home)", d))
    ctx.orderMove(npc, sq, d > 15, what)
    return GOING
end







local TRIP_HOURS = 6
local TRIP_HOME_HOUR = 18
local TRIP_HURT = 0.5
local TRIP_FAILS = 3
local AT_BUILDING = 3

local function inBuilding(npc, b)
    local x, y = npc:getX(), npc:getY()
    return x >= b.x - AT_BUILDING and x <= b.x + b.w + AT_BUILDING and y >= b.y - AT_BUILDING and y <= b.y + b.h + AT_BUILDING
end

local function trip(id, npc, br, rec, role, cur, now, ctx)
    local t = rec.objective
    local function over(why, empty)
        local carried = math.max(0, #LOS.Scavenge.haulItems(npc) - (t.startItems or 0))
        if LOS.Living then LOS.Living.tripDone(rec, t, why, carried, empty) end

        if not (LOS.Cars and LOS.Cars.tripOver(rec, t)) then rec.objective = { kind = "scavenge" } end
        br.lootJob, br.tripFails = nil, nil
        return false
    end
    if cur and (cur.Type == "LOSLoot" or cur.tag == "loot" or cur.tag == "trip") then return true end
    local load = LOS.Scavenge.haulLoad(npc) * (LOS.Living and LOS.Living.HAUL_SHARE or 0.6)
    if t.arrived and LOS.Scavenge.haulWeight(npc) >= load then return over("a load to bring home") end
    if getGameTime():getWorldAgeHours() - (t.since or 0) > TRIP_HOURS then return over("out long enough") end
    if getGameTime():getHour() >= TRIP_HOME_HOUR then return over("evening") end
    if LOS.hp(npc) < TRIP_HURT then return over("hurt") end

    local quit = LOS.Mind and LOS.Mind.quitWhy(npc)
    if quit == "bitten" or quit == "out of rounds" then return over(quit) end
    if cur then return false end
    if not inBuilding(npc, t.b) then

        local f = br.walkFail
        if f and f.tag == "trip" and f.at ~= br.tripFailAt then
            br.tripFailAt = f.at
            br.tripFails = (br.tripFails or 0) + 1
            if br.tripFails >= TRIP_FAILS then return over("no way there", true) end
        end
        if ctx.waitAfterFail(br, "trip", now) then return false end
        if ctx.standUp(npc, br, "trip") then return true end
        local sq = LOS.legToward(npc, t.x, t.y, t.z or 0, "trip")
        if not sq then return over("no way there", true) end
        ctx.setState(br, role, now, "trip", string.format("(on the way to the building at %s, %.0f tiles)", tostring(t.key),
            IsoUtils.DistanceTo(npc:getX(), npc:getY(), t.x + 0.5, t.y + 0.5)))
        ctx.orderMove(npc, sq, false, "trip")
        return true
    end
    if not t.arrived then
        t.arrived = true
        t.startItems = #LOS.Scavenge.haulItems(npc)
        br.lootSkip, br.nextLootScan = {}, now
        LOS.log("LIVING npc=%d is at the building at %s; searching it for its group", id, tostring(t.key))
    end
    local haul = LOS.Living and LOS.Living.haulFor(rec) or false
    if scavenge(id, npc, br, role, cur, now, ctx, haul) then return true end

    if (br.nextLootScan or 0) - now > SCAN_MS then return over("nothing more there", true) end
    return false
end


function O.step(id, npc, br, rec, role, cur, now, ctx)
    local obj = O.of(rec)
    if not obj then return false end
    if obj.kind == "raid" and LOS.Raids then return LOS.Raids.step(id, npc, br, rec, role, cur, now, ctx) end

    if obj.kind == "scout" and LOS.BaseWord then return LOS.BaseWord.scoutStep(id, npc, br, rec, role, cur, now, ctx) end
    if obj.kind == "visit" and LOS.Visits then return LOS.Visits.step(id, npc, br, rec, role, cur, now, ctx) end
    if obj.kind == "tradepost" and LOS.Visits then return LOS.Visits.postStep(id, npc, br, rec, role, cur, now, ctx) end
    if obj.kind == "checkpoint" and LOS.World then return LOS.World.checkpointStep(id, npc, br, rec, role, cur, now, ctx) end
    if obj.kind == "trip" then return trip(id, npc, br, rec, role, cur, now, ctx) end

    if obj.kind == "along" then return LOS.Member ~= nil and LOS.Member.alongStep(id, npc, br, rec, role, cur, now, ctx) end
    if obj.kind == "car" then return LOS.Cars ~= nil and LOS.Cars.step(id, npc, br, rec, role, cur, now, ctx) end

    if (obj.kind == "city" or (obj.kind == "scavenge" and rec.city)) and LOS.City and LOS.City.alive() then
        return LOS.City.step(id, npc, br, rec, role, cur, now, ctx)
    end

    if (obj.kind == "return" or obj.kind == "move") and LOS.Raids then
        return LOS.Raids.returnStep(id, npc, br, rec, role, cur, now, ctx)
    end
    if obj.kind == "post" then

        if obj.patrol then
            local tgt = obj.leg == "a" and obj.patrol.a or obj.patrol.b
            local at = goHome(id, npc, br, role, cur, now, ctx, { x = tgt.x, y = tgt.y, z = 0 }, POST_RANGE, "patrol")
            if at == GOING then return true end
            if at == THERE then obj.leg = obj.leg == "a" and "b" or "a" end
            return false
        end



        if obj.raised and obj.x then
            local stands = LOS.World and LOS.World.postStands and LOS.World.postStands(obj.raised)

            local down = br.watchDownUntil ~= nil and now < br.watchDownUntil
            local land = stands ~= false and not down and getCell():getGridSquare(obj.x, obj.y, obj.z or 1) or nil
            if land then
                if cur then return cur.tag == "post" end
                local onIt = math.floor(npc:getZ()) == (obj.z or 1)
                    and IsoUtils.DistanceTo(npc:getX(), npc:getY(), obj.x + 0.5, obj.y + 0.5) <= 1
                if onIt then
                    if not br.postUp then
                        br.postUp = true
                        LOS.log("SETTLE npc=%d is up on the watch platform at %d,%d", id, obj.x, obj.y)
                        if now >= (br.watchUpSaidAt or 0) then
                            br.watchUpSaidAt = now + WATCH_UP_SAY_MS
                            LOS.say(npc, WATCH_UP_LINES[ZombRand(#WATCH_UP_LINES) + 1])
                        end
                    end
                    return false
                end
                br.postUp = nil
                if ctx.waitAfterFail(br, "post", now) then return false end
                if ctx.standUp(npc, br, "post") then return true end
                ctx.setState(br, role, now, "post", string.format("(up to the watch platform at %d,%d)", obj.x, obj.y))
                ctx.orderMove(npc, land, false, "post")
                return true
            end
            br.postUp = nil
            return obj.gx ~= nil and goHome(id, npc, br, role, cur, now, ctx, { x = obj.gx, y = obj.gy, z = 0 }, POST_RANGE, "post") == GOING
        end

        local home = obj.x and { x = obj.x, y = obj.y, z = obj.z or 0 } or homeOf(rec)
        local at = home ~= nil and goHome(id, npc, br, role, cur, now, ctx, home, POST_RANGE, "post") or nil
        if at == GOING then return true end

        if at == THERE and rec.sitAtPost and LOS.Seats and not npc:isSittingOnFurniture() and now >= (br.postSitAt or 0) then
            br.postSitAt = now + 60000
            if LOS.Seats.sit(id, npc, br, now, "at the post's table", true, { x = home.x, y = home.y, z = home.z or 0, reach = 4 }) then return true end
        end
        return false
    end
    if obj.kind == "scavenge" then
        if role ~= "companion" and not br.lootJob then
            local home = homeOf(rec)
            local at = THERE
            if home then at = goHome(id, npc, br, role, cur, now, ctx, home, HOME_LEASH, "home") end
            if at == GOING then return true end
            if at ~= THERE and not cur then return false end
            if LOS.Settle and LOS.Settle.step(id, npc, br, rec, role, cur, now, ctx) then return true end
        end


        local haul = role == "companion" and LOS.Storage ~= nil
        if role ~= "companion" and LOS.Living then haul = LOS.Living.haulFor(rec) or false end
        return scavenge(id, npc, br, role, cur, now, ctx, haul)
    end
    return false
end



local function groupBodies(group)
    local out = {}
    for oid, other in pairs(LOS.Bodies.byId) do
        local r = LOS.Records.get(oid)
        if r and r.objective and r.objective.kind == "ambush" and r.objective.group == group then
            table.insert(out, { id = oid, npc = other, rec = r })
        end
    end
    return out
end

local function spring(group, why, byId)
    O.sprungGroups[group] = true
    local first = true
    for _, m in ipairs(groupBodies(group)) do
        m.rec.objective.sprung = true
        m.rec.objective.sprungAt = getTimestampMs()
        m.npc:setSneaking(false)
        LOS.say(m.npc, first and "Don't move!" or "Now!")
        first = false
    end
    LOS.log("AMBUSH group %s sprung by npc=%s: %s", tostring(group), tostring(byId), why)
end




function O.ambushHold(id, npc, br, rec, role, cur, h, hd, z, zd, now, ctx)
    local obj = rec.objective
    if obj.sprung or O.sprungGroups[obj.group] then
        if not obj.sprung then
            obj.sprung, obj.sprungAt = true, now
            npc:setSneaking(false)
        end

        if h or (z and zd < 12) then
            br.ambushQuietSince = nil
        else
            br.ambushQuietSince = br.ambushQuietSince or now
            if now - br.ambushQuietSince > CALM_MS then
                O.set(rec, { kind = "scavenge" })
                LOS.log("AMBUSH npc=%d: it's over; scavenging", id)
            end
        end
        return false
    end

    if getGameTime():getWorldAgeHours() - (obj.since or 0) > GIVE_UP_HOURS then
        O.set(rec, { kind = "scavenge" })
        npc:setSneaking(false)
        LOS.log("AMBUSH npc=%d: nobody came; gave up and went scavenging", id)
        return false
    end

    local hp = LOS.hp(npc)
    if br.ambushHp and hp < br.ambushHp - 0.01 then
        spring(obj.group, string.format("hurt (%.2f -> %.2f)", br.ambushHp, hp), id)
        return false
    end
    br.ambushHp = hp
    if h and hd <= SPRING_RANGE then
        local who = (h == getSpecificPlayer(0)) and "the player" or ("npc #" .. tostring(LOS.idOf(h)))
        spring(obj.group, string.format("%s came within %.1f tiles", who, hd), id)
        return false
    end
    if z and zd <= SPRING_ZOMBIE then
        spring(obj.group, string.format("a zombie at %.1f tiles", zd), id)
        return false
    end


    ctx.setState(br, role, now, "ambush", "(lying in wait)")
    if cur and cur.tag ~= "ambush" then ISTimedActionQueue.clear(npc); cur = nil end
    if ctx.standUp(npc, br, "ambush") then return true end
    local away = IsoUtils.DistanceTo(npc:getX(), npc:getY(), obj.x + 0.5, obj.y + 0.5)
    if away > 1.5 then
        if not cur then
            local sq = getCell():getGridSquare(obj.x, obj.y, obj.z)
            if sq then ctx.orderMove(npc, sq, false, "ambush") end
        end
        return true
    end
    if not npc:isSneaking() then npc:setSneaking(true) end
    if h then
        npc:faceThisObject(h)
    elseif obj.faceX then
        npc:faceLocationF(obj.faceX, obj.faceY)
    end
    return true
end




local function hidingSquare(player)
    local cell = getCell()
    local px, py, z = player:getX(), player:getY(), math.floor(player:getZ())
    local best, bestScore = nil, -1
    for _ = 1, 300 do
        local a = ZombRandFloat(0, 6.2832)
        local r = ZombRandFloat(HIDE_MIN, HIDE_MAX)
        local sq = cell:getGridSquare(math.floor(px + math.cos(a) * r), math.floor(py + math.sin(a) * r), z)
        if sq and not sq:isCanSee(0) and LOS.walkableSquare(sq:getX(), sq:getY(), z, 1, 0) == sq then
            local score = 0
            if not sq:isCouldSee(0) then score = score + 2 end
            if sq:getRoom() then score = score + 2
            elseif sq:HasTree() or sq:hasBush() then score = score + 1 end
            if score > bestScore then best, bestScore = sq, score end
            if score >= 4 then break end
        end
    end
    return best, bestScore
end


function O.spawnAmbush(player, count)
    local spot, score = hidingSquare(player)
    if not spot then
        LOS.log("AMBUSH: no hidden square %d-%d tiles from the player", HIDE_MIN, HIDE_MAX)
        return 0
    end
    local group = nil
    local made = 0
    for i = 1, count do
        local sq = spot
        if i > 1 then sq = LOS.walkableSquare(spot:getX(), spot:getY(), spot:getZ(), 8, 1.5) or spot end
        local npc, rec = LOS.Bodies.createNew(sq, "Base.Pistol", "raider")
        if npc and rec then
            group = group or rec.id
            O.set(rec, { kind = "ambush", x = sq:getX(), y = sq:getY(), z = sq:getZ(), group = group,
                since = getGameTime():getWorldAgeHours(), faceX = player:getX(), faceY = player:getY() })
            npc:setSneaking(true)
            npc:faceLocationF(player:getX(), player:getY())
            made = made + 1
        end
    end
    local where = {}
    if not spot:isCouldSee(0) then table.insert(where, "behind cover") end
    if spot:getRoom() then table.insert(where, "indoors")
    elseif spot:HasTree() or spot:hasBush() then table.insert(where, "among trees") end
    local kind = #where > 0 and table.concat(where, ", ") or "out of view only"
    LOS.log("AMBUSH group %s: %d raiders lying in wait at %d,%d, %.0f tiles from the player (%s)", tostring(group),
        made, spot:getX(), spot:getY(), IsoUtils.DistanceTo(player:getX(), player:getY(), spot:getX(), spot:getY()), kind)
    return made
end
