require "LastOnesStanding/LOS_Brain"
require "LastOnesStanding/LOS_Objectives"
require "LastOnesStanding/LOS_WalkTo"

local LOS = LastOnesStanding
local O = LOS.Objectives
local WAIT_MS, MAX_WAITS, CORRIDOR = 3000, 3, 0.7

local function isPerson(obj, npc)
    if not obj or obj == npc then return false end
    if instanceof(obj, "IsoPlayer") then return true end
    local id = LOS.idOf and LOS.idOf(obj)
    return id ~= nil and LOS.Records and LOS.Records.get(id) ~= nil
end

local function personAt(x, y, z, npc)
    local sq = getCell():getGridSquare(math.floor(x), math.floor(y), math.floor(z or 0))
    if not sq then return nil end
    local moving = sq:getMovingObjects()
    for i = 0, moving:size() - 1 do
        local obj = moving:get(i)
        if isPerson(obj, npc) then return obj, sq end
    end
    return nil
end

local function checkSegment(a, b, npc)
    if not (a and b) or a.z ~= b.z then return nil end
    local dx, dy = b.x - a.x, b.y - a.y
    local steps = math.min(128, math.max(1, math.ceil(math.sqrt(dx * dx + dy * dy) * 2)))
    for i = 0, steps do
        local p = i / steps
        local x, y = a.x + dx * p, a.y + dy * p
        for ox = -1, 1 do
            for oy = -1, 1 do
                if math.abs(ox) + math.abs(oy) <= 1 then
                    local obj, sq = personAt(x + ox * CORRIDOR, y + oy * CORRIDOR, a.z, npc)
                    if obj then return obj, sq end
                end
            end
        end
    end
    return nil
end

local function addWaypoint(points, p)
    if not p then return end
    local x, y, z
    if type(p) == "table" then
        x, y, z = p.x, p.y, p.z
    elseif p.getX then
        x, y, z = p:getX(), p:getY(), p:getZ()
    end
    if x and y and z then points[#points + 1] = { x = x + 0.5, y = y + 0.5, z = z } end
end

local function routeBlocker(walk)
    local npc = walk.character
    local points = { { x = npc:getX(), y = npc:getY(), z = math.floor(npc:getZ()) } }
    local plan = walk.plan and walk.plan.stops
    if plan then
        for _, stop in ipairs(plan) do
            if stop.cross then
                addWaypoint(points, stop.cross.from)
                addWaypoint(points, stop.cross.to)
            else
                addWaypoint(points, stop)
            end
        end
    end
    if walk.step then addWaypoint(points, walk.step) end
    -- goal() already gives the middle of the tile (or the exact spot of a person),
    -- so it goes in as it is, not through addWaypoint's half-tile
    local gx, gy, gz = walk:goal()
    if gx and gy and gz then points[#points + 1] = { x = gx, y = gy, z = gz } end
    for i = 1, #points - 1 do
        local obj, sq = checkSegment(points[i], points[i + 1], npc)
        if obj then return obj, sq end
    end
    return nil
end
local oldFailed = LOSWalkTo.failed
LOSWalkTo.failed = function(walk, ...)
    local obj, sq
    if walk.tag == "tidy" then obj, sq = routeBlocker(walk) end
    local result = oldFailed(walk, ...)
    if obj and sq then
        local id = LOS.idOf and LOS.idOf(obj)
        local kind = id and "survivor" or "player"
        local npcId = LOS.idOf and LOS.idOf(walk.character)
        local br = LOS.Brain and LOS.Brain.state and LOS.Brain.state[npcId]
        if br and br.walkFail then
            br.tidyPersonBlock = { at = br.walkFail.at, x = sq:getX(), y = sq:getY(), z = sq:getZ(), kind = kind }
            LOS.log("QOL TIDY BLOCK npc=%s route blocked by %s id=%s at=%d,%d,%d; will wait before retry",
                tostring(npcId), kind, tostring(id or "player"), sq:getX(), sq:getY(), sq:getZ())
        end
    end
    return result
end

local oldWalkTo = O.walkTo
O.walkTo = function(npc, br, role, now, ctx, job, tag, what)
    if not (tag == "tidy" and job and job.kind == "tidy" and br and br.walkFail and br.walkFail.tag == "tidy") then
        return oldWalkTo(npc, br, role, now, ctx, job, tag, what)
    end
    local block = br.tidyPersonBlock
    if not block or block.at < br.walkFail.at then
        return oldWalkTo(npc, br, role, now, ctx, job, tag, what)
    end
    job.tidyPersonWaits = job.tidyPersonWaits or 0
    if job.tidyPersonWaits >= MAX_WAITS then
        LOS.log("QOL TIDY BLOCK npc=%s route retry limit reached after %d waits; deferring trip", tostring(LOS.idOf(npc)), job.tidyPersonWaits)
        br.tidyPersonBlock = nil
        return oldWalkTo(npc, br, role, now, ctx, job, tag, what)
    end
    if not job.tidyPersonWaitUntil then
        job.tidyPersonWaits = job.tidyPersonWaits + 1
        job.tidyPersonWaitUntil = now + WAIT_MS
        job.thruFail = br.walkFail.at
        LOS.log("QOL TIDY BLOCK npc=%s waiting %d/%d for %d ms at route tile %d,%d,%d",
            tostring(LOS.idOf(npc)), job.tidyPersonWaits, MAX_WAITS, WAIT_MS, block.x, block.y, block.z)
        return "busy"
    end
    if now < job.tidyPersonWaitUntil then return "busy" end
    job.tidyPersonWaitUntil = nil
    br.tidyPersonBlock = nil
    LOS.log("QOL TIDY BLOCK npc=%s retrying path after wait %d/%d", tostring(LOS.idOf(npc)), job.tidyPersonWaits, MAX_WAITS)
    return oldWalkTo(npc, br, role, now, ctx, job, tag, what)
end

print("[LOSQ] tidy route waits for person blockers")



