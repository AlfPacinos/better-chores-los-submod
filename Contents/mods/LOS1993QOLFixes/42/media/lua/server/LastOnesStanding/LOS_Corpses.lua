










































require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Records"
require "TimedActions/ISGrabCorpseAction"
require "TimedActions/ISThrowCorpseOverFence"
require "TimedActions/ISThrowCorpseThroughWindow"

local LOS = LastOnesStanding
local C = {}
LOS.Corpses = C

local ROUND = 4
local DUMP_OUT = 18
local LOOK_MS = 8000
local SCAN_MS = 10000
local CLAIM_MS = 150000
local JOB_MS = 150000
local REACH = 1.7
local STOOP_MS = 2000
local AT_ONCE = 2
local OWN_NEAR, OWN_DAYS = 2.5, 60
local SAY_HOURS = 12
local AWAY_MS, AWAY_TILES = 6000, 10
local AWAY_STAY_MS, AWAY_FAIL_MS = 180000, 300000

local HOME_NEAR = 30

local claims = {}
local looked = {}



local SCAN_STEP_MS = 3
local SCAN_GAP_MS = 10
local scans = {}

local function data()
    local d = LOS.Records.data()
    d.ownDead = d.ownDead or {}
    return d
end

local function hours() return getGameTime():getWorldAgeHours() end




function C.sick(npc)
    local rate = npc:getCorpseSicknessRate()
    return type(rate) == "number" and rate > 0
end




local SLEEP_SICK_TOP = 85
local slept = nil

local function holdSickInSleep()
    local player = getSpecificPlayer(0)
    if not (player and player:isAsleep()) then
        if slept then

            local ids, n = {}, 0
            for id in pairs(slept.ids) do
                table.insert(ids, tostring(id))
                n = n + 1
            end
            LOS.log("CORPSES the player slept %.1f game hours: %d of ours sick from bodies%s; corpse sickness held down %d times", getGameTime():getWorldAgeHours() - slept.at, n,
                n > 0 and (" (npc " .. table.concat(ids, ", ") .. ")") or "", slept.count)
            slept = nil
        end
        return
    end
    slept = slept or { ids = {}, count = 0, at = getGameTime():getWorldAgeHours() }
    for id, npc in pairs(LOS.Bodies.byId) do
        if not npc:isDead() and C.sick(npc) then
            local st = npc:getStats()
            local now = st:get(CharacterStat.FOOD_SICKNESS)
            local top = math.max(0, SLEEP_SICK_TOP - st:get(CharacterStat.SICKNESS) * 100)
            local hold = math.min(slept.ids[id] or now, top)
            slept.ids[id] = hold
            if now > hold then
                st:set(CharacterStat.FOOD_SICKNESS, hold)
                slept.count = slept.count + 1
            end
        end
    end
end





local NEAR_TILES, ENOUGH = 12, 5
local AWAY_TURNS = { 0, 0.785, -0.785, 1.571, -1.571, 2.356, -2.356, 3.142 }


local function bodiesAt(x0, y0, z)
    local cell = getCell()
    local at = cell:getGridSquare(x0, y0, z)
    local place = at and at:getBuilding() or nil
    local n = 0
    for dy = -NEAR_TILES, NEAR_TILES do
        for dx = -NEAR_TILES, NEAR_TILES do
            local sq = cell:getGridSquare(x0 + dx, y0 + dy, z)
            if sq and sq:getDeadBody() and sq:getBuilding() == place then
                n = n + sq:getDeadBodys():size()
                if n >= ENOUGH then return n end
            end
        end
    end
    return n
end
local function bodiesNear(npc)
    return bodiesAt(math.floor(npc:getX()), math.floor(npc:getY()), math.floor(npc:getZ()))
end


local SICK_LINES = { "These bodies are making me sick.", "God, the smell. These have to go.", "We can't stay in with these bodies." }


local function sayIt(id, npc, br)
    local h = hours()
    if br.sickSaid and h - br.sickSaid < SAY_HOURS then return end
    br.sickSaid = h
    LOS.say(npc, SICK_LINES[ZombRand(#SICK_LINES) + 1])
    LOS.log("CORPSES npc=%d feels sick from the bodies round it at %d,%d", id, math.floor(npc:getX()), math.floor(npc:getY()))
end










local TOO_SICK, WELL_AGAIN, AWAY_FAR = 50, 20, 20
local HAULED_MS = 600000

local TOO_SICK_LINES = { "I need air. The smell's getting to me.", "I can't keep this down. Give me a while away from them.",
                         "That's it for me. I'm going to be sick if I touch another one." }

local function foodSick(npc) return npc:getStats():get(CharacterStat.FOOD_SICKNESS) end
local function fullCover(npc) return npc:getCorpseSicknessDefense() >= 100 end

function C.tooSick(id, npc, br, now)
    if br.tooSick then
        local fs = foodSick(npc)
        if fs < WELL_AGAIN or fullCover(npc) then
            br.tooSick = nil
            LOS.log("CORPSES npc=%d is over the worst of it (food sickness %.0f%s): back to the bodies", id, fs,
                fs < WELL_AGAIN and "" or ", with a mask on that keeps it all off")
            return false
        end
        return true
    end
    local fs = foodSick(npc)
    if fs < TOO_SICK or fullCover(npc) then return false end
    if not (C.sick(npc) or now - (br.corpseHauledAt or -HAULED_MS) <= HAULED_MS) then return false end
    br.tooSick = true
    LOS.say(npc, TOO_SICK_LINES[ZombRand(#TOO_SICK_LINES) + 1])
    LOS.log("CORPSES npc=%d is too sick from the bodies to go on (food sickness %.0f, health %.0f): away from them until under %d", id, fs,
        npc:getBodyDamage():getOverallBodyHealth(), WELL_AGAIN)
    return true
end




function C.noteDeath(rec, chr)
    if not chr then return end
    local own = rec == nil or rec.role == "companion" or (rec.fallen ~= nil and rec.fallen.was == "companion")
        or (rec.lost ~= nil)
    if not own then return end
    table.insert(data().ownDead, { x = chr:getX(), y = chr:getY(), z = math.floor(chr:getZ()), at = hours() })
end

local function ownPlace(x, y, z)
    local list, h = data().ownDead, hours()
    for i = #list, 1, -1 do
        local e = list[i]
        if h - e.at > OWN_DAYS * 24 then
            table.remove(list, i)
        elseif e.z == z and IsoUtils.DistanceTo(x, y, e.x, e.y) <= OWN_NEAR then
            return true
        end
    end
    return false
end



local function nearBase(b, x, y, pad)
    for _, p in ipairs(b.parts) do
        if x >= p.x1 - pad and x <= p.x2 + pad + 1 and y >= p.y1 - pad and y <= p.y2 + pad + 1 then return true end
    end
    return false
end



local function partKey(p) return string.format("%d,%d,%d,%d", p.x1, p.y1, p.x2, p.y2) end
local function baseKey(b)
    local t = {}
    for _, p in ipairs(b.parts) do t[#t + 1] = partKey(p) end
    return table.concat(t, ";")
end



local function baseArea(b)
    return { key = "base", parts = b.parts, x1 = b.x1, y1 = b.y1, x2 = b.x2, y2 = b.y2, b = b }
end

local function homeArea(owner, okey)
    local h = owner.home
    local sq = h and getCell():getGridSquare(h.x, h.y, h.z or 0)
    local building = sq and sq:getBuilding()
    local def = building and building:getDef()
    if not def then return nil end
    local x1, y1 = def:getX(), def:getY()
    local x2, y2 = x1 + def:getW() - 1, y1 + def:getH() - 1
    return { key = okey, parts = { { x1 = x1, y1 = y1, x2 = x2, y2 = y2 } }, x1 = x1, y1 = y1, x2 = x2, y2 = y2, owner = owner }
end






local BAD_SPOT_HOURS = 24
local BAD_SPOT_NEAR = 4
local SKIP_MS = 600000
local NO_WAY_REST_MS = 60000
local SAY_SPOT_MS = 600000

local function badNear(x, y)
    local d, h = data(), hours()
    local list = d.badSpots or {}
    for i = #list, 1, -1 do
        local e = list[i]
        if h > e.untilH then
            table.remove(list, i)
        elseif IsoUtils.DistanceTo(x, y, e.x, e.y) <= BAD_SPOT_NEAR then
            return true
        end
    end
    return false
end











local SPOT_RINGS = 12
local function burnable(sq)
    return not (LOS.Burn and LOS.Burn.ground(sq))
end
local function pickSpot(b, body, r)
    r = r or b
    local cell = getCell()
    local bx, by = body:getX(), body:getY()
    local best, bestD, any, anyD = nil, nil, nil, nil
    local function try(x, y)
        local sq = cell:getGridSquare(x, y, 0)
        if LOS.standable(sq) and sq:isOutside() and sq:getBuilding() == nil and not nearBase(b, x, y, DUMP_OUT - 1)
                and not (LOS.Storage and LOS.Storage.inBase(x, y)) and not badNear(x, y) then
            local dd = IsoUtils.DistanceTo(bx, by, x, y)
            if (not bestD or dd < bestD) and burnable(sq) then best, bestD = sq, dd end
            if not anyD or dd < anyD then any, anyD = sq, dd end
        end
    end
    local first = nil
    for out = DUMP_OUT, DUMP_OUT + SPOT_RINGS do
        local x1, y1, x2, y2 = math.floor(r.x1) - out, math.floor(r.y1) - out, math.floor(r.x2) + 1 + out, math.floor(r.y2) + 1 + out
        for x = x1, x2 do try(x, y1); try(x, y2) end
        for y = y1 + 1, y2 - 1 do try(x1, y); try(x2, y) end
        if best then return best, true end
        first = first or any
        any, anyD = nil, nil
    end
    return first, false
end



local function spots(b)
    local d = data()
    d.bodySpots = d.bodySpots or {}
    local s, key = d.bodySpot, baseKey(b)
    if s and not s.set then
        if #b.parts == 1 and s.base == key then d.bodySpots[partKey(b.parts[1])] = s end
        d.bodySpot = nil
    end
    for k, v in pairs(d.bodySpots) do
        if v.base ~= key then d.bodySpots[k] = nil end
    end
    return d.bodySpots, key
end






function C.spot(b, body)
    local d = data()
    if d.bodySpot and d.bodySpot.set then return d.bodySpot end
    local list, key = spots(b)
    local part = LOS.nearestPart(b.parts, body:getX(), body:getY())
    local pk = partKey(part)
    local kept = list[pk]
    if kept and kept.burn == nil then


        local sq = getCell():getGridSquare(kept.x, kept.y, 0)
        if sq then
            kept.burn = burnable(sq)
            if not kept.burn then
                local other, can = pickSpot(b, body, part)
                if other and can then
                    LOS.log("CORPSES the place for bodies from the base's part at %s moves from %d,%d, where a pile can't be burnt, to %d,%d",
                        pk, kept.x, kept.y, other:getX(), other:getY())
                    kept = { x = other:getX(), y = other:getY(), z = 0, base = key, burn = true }
                    list[pk] = kept
                end
            end
        end
    end
    if kept then return kept end
    local best, can = pickSpot(b, body, part)
    if not best then return nil end
    list[pk] = { x = best:getX(), y = best:getY(), z = 0, base = key, burn = can }
    LOS.log("CORPSES the place for bodies from the base's part at %s is picked: %d,%d (%d tiles outside the base's edge at least; %s)", pk,
        best:getX(), best:getY(), DUMP_OUT, can and "a pile can be burnt there" or "nowhere round it a pile can be burnt")
    return list[pk]
end



local function spotNear(b, x, y)
    local d = data()
    if d.bodySpot and d.bodySpot.set then return d.bodySpot end
    local list = spots(b)
    local part = LOS.nearestPart(b.parts, x, y)
    return part and list[partKey(part)] or nil
end


local function spotFor(area, body)
    if not area.owner then return C.spot(area.b, body) end
    local s = area.owner.bodySpot
    if s and s.base == baseKey(area) then return s end
    local best = pickSpot(area, body)
    if not best then return nil end
    area.owner.bodySpot = { x = best:getX(), y = best:getY(), z = 0, base = baseKey(area) }
    LOS.log("CORPSES the place for bodies from the home %s is picked: %d,%d", area.key, best:getX(), best:getY())
    return area.owner.bodySpot
end




function C.setSpot(x, y, z)
    x, y, z = math.floor(x), math.floor(y), z or 0
    data().bodySpot = { x = x, y = y, z = z, set = true }
    local sq = getCell():getGridSquare(x, y, z)
    local fault = sq and LOS.Burn and LOS.Burn.ground(sq) or nil
    LOS.log("CORPSES the player names the place for bodies: %d,%d,%d%s", x, y, z, fault and (" (a pile can't be burnt there: " .. fault .. ")") or "")
    return fault
end

function C.clearSpot()
    data().bodySpot = nil
    LOS.log("CORPSES the place for bodies is this mod's to pick again")
end


function C.bodiesOn() return not data().bodiesOff end
function C.setBodiesOn(on)
    data().bodiesOff = (not on) or nil
    LOS.log("CORPSES the player %s clearing the base's bodies", on and "turns on" or "turns off")
end

function C.spotSet()
    local s = data().bodySpot
    return s ~= nil and s.set == true
end



-- mod change: a body that was picked up and put down elsewhere is a new object;
-- the old one can keep its old square. It only counts if its square still has it.
local qolGone = setmetatable({}, { __mode = "k" })
local function stillThere(body)
    if body:getStaticMovingObjectIndex() < 0 then return false end
    local sq = body:getSquare()
    if not sq then return false end
    local list = sq:getDeadBodys()
    local there = list ~= nil and list:contains(body)
    if not there and not qolGone[body] then
        -- QOL log: once per body
        qolGone[body] = true
        LOS.log("QOL BODY the body that was at %d,%d isn't there any more (moved or taken): forgotten", sq:getX(), sq:getY())
    end
    return there
end
C.stillThere = stillThere

local function clearable(body, spot)
    if not stillThere(body) then return false end
    local sq = body:getSquare()
    if not sq then return false end
    if body:isAnimal() or body:isFakeDead() then return false end
    if not body:isZombie() and ownPlace(body:getX(), body:getY(), sq:getZ()) then return false end

    if spot and sq:getZ() == spot.z and IsoUtils.DistanceTo(body:getX(), body:getY(), spot.x + 0.5, spot.y + 0.5) <= 5 then return false end
    return true
end



local function scanSome(key, s, now)
    local t0 = getTimestampMs()
    if s.stepAt and t0 - s.stepAt < SCAN_GAP_MS then return end
    s.stepAt = t0
    local cell = getCell()
    while true do
        local p = s.parts[s.pi]
        if not p then
            looked[key] = { at = now, list = s.out }
            scans[key] = nil
            for body, cl in pairs(claims) do
                if now > cl.untilMs then claims[body] = nil end
            end
            return
        end
        local y, z = s.y, s.z
        for x = p.x1 - ROUND, p.x2 + ROUND do
            local sq = cell:getGridSquare(x, y, z)
            if sq and sq:getDeadBody() then
                local list = sq:getDeadBodys()
                for i = 0, list:size() - 1 do
                    local body = list:get(i)
                    if not s.seen[body] then
                        s.seen[body] = true
                        s.out[#s.out + 1] = body
                    end
                end
            end
        end
        if y < p.y2 + ROUND then
            s.y = y + 1
        elseif z < 2 then
            s.z, s.y = z + 1, p.y1 - ROUND
        else
            s.pi = s.pi + 1
            local np = s.parts[s.pi]
            if np then s.z, s.y = -1, np.y1 - ROUND end
        end
        if getTimestampMs() - t0 >= SCAN_STEP_MS then return end
    end
end


local function look(area, now)
    local l = looked[area.key]
    if l and now - l.at < SCAN_MS then return l.list, true end
    local s = scans[area.key]
    if not s then
        local p1 = area.parts[1]
        s = { parts = area.parts, pi = 1, z = -1, y = p1 and p1.y1 - ROUND or 0, seen = {}, out = {} }
        scans[area.key] = s
    end
    scanSome(area.key, s, now)
    l = looked[area.key]
    if l then return l.list, true end
    return {}, false
end


local function scanTick()
    local now = getTimestampMs()
    for key, s in pairs(scans) do scanSome(key, s, now) end
end
C.scanTick, C.look = scanTick, look


local function stale(key)
    local l = looked[key]
    if l then l.at = -SCAN_MS end
end


local function atIt(now, key)
    local n = 0
    for _, cl in pairs(claims) do
        if now <= cl.untilMs and cl.area == key then n = n + 1 end
    end
    return n
end

local function nextBody(id, npc, area, now, spot, br)
    local best, bestD = nil, nil
    local skip = br and br.corpseSkip or {}
    for body, untilMs in pairs(skip) do
        if now > untilMs then skip[body] = nil end
    end
    local list, ready = look(area, now)
    for _, body in ipairs(list) do
        local cl = claims[body]
        if not (cl and cl.id ~= id and now <= cl.untilMs) and not skip[body] then
            if clearable(body, spot) then
                local dd = IsoUtils.DistanceTo(npc:getX(), npc:getY(), body:getX(), body:getY())
                if not bestD or dd < bestD then best, bestD = body, dd end
            end
        end
    end
    return best, ready
end





local function move(body, sq)
    local from = body:getSquare()
    if from == sq then return true end
    if not from then return false end
    from:removeCorpse(body, false)
    body:setX(sq:getX() + 0.5)
    body:setY(sq:getY() + 0.5)
    body:setZ(sq:getZ())
    body:setSquare(sq)
    body:setCurrent(sq)
    sq:addCorpse(body, false)
    return true
end

local function tile(chr)
    return math.floor(chr:getX()), math.floor(chr:getY()), math.floor(chr:getZ())
end




local function noSpot(id, npc, br, now, key, ask)
    br.nextCorpse = math.max(br.nextCorpse or 0, now + NO_WAY_REST_MS)
    if ask and now - (br.corpseSpotSaid or -SAY_SPOT_MS) >= SAY_SPOT_MS then
        br.corpseSpotSaid = now
        LOS.say(npc, "There's nowhere clear to put the bodies. Show me where you want them.")
    end
    LOS.log("CORPSES npc=%d finds no place for bodies %d to %d tiles outside %s: the bodies wait, and it rests from them %d s", id, DUMP_OUT,
        DUMP_OUT + SPOT_RINGS, tostring(key), NO_WAY_REST_MS / 1000)
end


local function noWay(id, npc, br, job, now)
    br.corpseSkip = br.corpseSkip or {}
    if job.phase ~= "haul" then
        br.corpseSkip[job.body] = now + SKIP_MS
        return
    end
    local s = job.spot
    if s.set then
        br.corpseSkip[job.body] = now + SKIP_MS
        br.nextCorpse = now + SKIP_MS
        if now - (br.corpseSpotSaid or -SAY_SPOT_MS) >= SAY_SPOT_MS then
            br.corpseSpotSaid = now
            LOS.say(npc, "I can't get the bodies out to where you want them.")
        end
        LOS.log("CORPSES npc=%d can't get to the place the player named for bodies (%d,%d) from %d,%d: the bodies wait",
            id, s.x, s.y, math.floor(npc:getX()), math.floor(npc:getY()))
        return
    end
    local d = data()
    d.badSpots = d.badSpots or {}
    table.insert(d.badSpots, { x = s.x, y = s.y, z = s.z, untilH = hours() + BAD_SPOT_HOURS })
    if d.bodySpot == s then d.bodySpot = nil end

    for k, v in pairs(d.bodySpots or {}) do
        if v == s then d.bodySpots[k] = nil end
    end
    if job.owner and job.owner.bodySpot == s then job.owner.bodySpot = nil end


    br.nextCorpse = math.max(br.nextCorpse or 0, now + NO_WAY_REST_MS)
    LOS.log("CORPSES the place for bodies at %d,%d has no way to it from %d,%d; another is picked, and it rests from bodies %d s", s.x, s.y,
        math.floor(npc:getX()), math.floor(npc:getY()), NO_WAY_REST_MS / 1000)
end






local HAUL_COST, HAUL_COST_LEAST, HAUL_COST_MOST = 0.25, 0.1, 0.45
local REST_BELOW, REST_UNTIL, REST_REGEN, REST_LOOK_MS = 0.55, 0.85, 0.01, 5000




local BLOWN_E = 0.25
local BREATHER = { "I need a breather.", "Give me a minute.", "My back's killing me.", "Hang on, I'm beat." }
local function enduranceOf(npc) return npc:getStats():get(CharacterStat.ENDURANCE) end
local function haulCost(npc)
    local strength, fitness = npc:getPerkLevel(Perks.Strength), npc:getPerkLevel(Perks.Fitness)
    return math.max(HAUL_COST_LEAST, math.min(HAUL_COST_MOST, HAUL_COST * (1.5 - (strength + fitness) / 20)))
end

local function haulTired(npc, job)
    local st = npc:getStats()
    local e1 = st:get(CharacterStat.ENDURANCE)
    local want = haulCost(npc)
    local drained = math.max(0, (job.e0 or e1) - e1)
    if want > drained then st:set(CharacterStat.ENDURANCE, math.max(0, e1 - (want - drained))) end
    return st:get(CharacterStat.ENDURANCE)
end
local function sitDown(npc, br, now)
    if not npc:getVehicle() and npc.isSitOnGround and not npc:isSitOnGround() then
        npc:reportEvent("EventSitOnGround")
        br.sitUntil = now + 30000
    end
end





local function resting(id, npc, br, now)
    local e = enduranceOf(npc)
    if br.corpseRest then
        if e >= REST_UNTIL then
            br.corpseRest, br.restE, br.restEAt, br.restAway = nil, nil, nil, nil
            LOS.log("CORPSES npc=%d has its breath back (endurance %.2f): back to the bodies", id, e)
            return false
        end
        if now - (br.restEAt or now) >= REST_LOOK_MS then

            if e <= (br.restE or e) + 0.001 then
                npc:getStats():set(CharacterStat.ENDURANCE, math.min(1, e + REST_REGEN * (now - br.restEAt) / 1000))
            end
            br.restE, br.restEAt = enduranceOf(npc), now
        end
        if LOS.Behaviours then LOS.Behaviours.waiting(br, now, "getting their breath back") end
        return true
    end
    if e >= REST_BELOW or now - (br.corpseHauledAt or -HAULED_MS) > HAULED_MS then return false end
    br.corpseRest, br.restE, br.restEAt = true, e, now
    LOS.log("CORPSES npc=%d is worn out from hauling (endurance %.2f): rests before the next one", id, e)
    LOS.say(npc, LOS.T(BREATHER[ZombRand(#BREATHER) + 1]))
    if bodiesNear(npc) >= ENOUGH or C.sick(npc) then br.restAway = true else sitDown(npc, br, now) end
    if LOS.Behaviours then LOS.Behaviours.waiting(br, now, "getting their breath back") end
    return true
end

local function done(id, br, why)
    local job = br.corpse
    br.corpse = nil
    if job then
        job.over, job.overWhy = true, why
        claims[job.body] = nil
        if why then LOS.log("CORPSES npc=%d leaves the body: %s", id, why) end
    end
    return false
end



local function standBy(npc, bsq, notSq)
    local cell, best, bestD = getCell(), nil, nil
    for _, o in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
        local sq = cell:getGridSquare(bsq:getX() + o[1], bsq:getY() + o[2], bsq:getZ())
        if sq and sq ~= notSq and sq:isFree(false) and not bsq:isWallTo(sq) then
            local dd = IsoUtils.DistanceTo(npc:getX(), npc:getY(), sq:getX() + 0.5, sq:getY() + 0.5)
            if not bestD or dd < bestD then best, bestD = sq, dd end
        end
    end
    return best or bsq
end



local GRAB_MS = 3000
local DRAG_STALL_MS = 12000
local DRAG_REST_MS = 30000
local STOOD_STILL_MS = 2000
local letGoAt = {}
local function letGo(npc)
    if npc:isDraggingCorpse() then
        npc:setDoGrappleLetGo()
        local now = getTimestampMs()

        for k, at in pairs(letGoAt) do
            if now - at > 10000 then letGoAt[k] = nil end
        end
        letGoAt[npc] = now
    end
end



function C.killed(npc, why)
    if not npc:isDraggingCorpse() then return end
    letGo(npc)
    LOS.log("CORPSES npc=%s lets go of the body: %s", tostring(LOS.idOf(npc)), why)
end







local function dragFailed(id, br, job, now, what)
    br.nextCorpse = now + DRAG_REST_MS
    br.corpseSkip = br.corpseSkip or {}
    br.corpseSkip[job.body] = now + SKIP_MS
    LOS.log("CORPSES npc=%d: %s; it tries again in a while", id, what)
end





local THROW_LOOK = 10
local THROW_DONE_MS = 1500





local function landsWell(npc, to, upstairs, towardX, towardY)
    if not (to:isOutside() and to:getBuilding() == nil and npc:canPlaceCorpseOnSquare(to)) then return false end
    if upstairs then return true end
    local St = LOS.Storage
    if St and St.inBase and St.inBase(to:getX(), to:getY()) and not St.inBase(towardX, towardY) then return false end
    return true
end



local function edgeAt(npc, sq, dir, upstairs, towardX, towardY)
    local to = sq:getAdjacentSquare(dir)
    if not to then return nil end
    if upstairs then
        if to:TreatAsSolidFloor() then return nil end
        local below = to:getFloorSquareBelow()
        if not (below and landsWell(npc, below, true, towardX, towardY)) then return nil end
    elseif not landsWell(npc, to, false, towardX, towardY) then
        return nil
    end
    local fence = sq:getHoppableTo(to)
    if fence and npc:canThrowCorpseOver(sq, dir) then return "over the railing", fence end
    local window = sq:getWindowTo(to)
    if window and not window:isBarricaded() and window:canClimbThrough(npc) then return "out of the window", window end
    return nil
end

local function throwDirs()
    return { IsoDirections.N, IsoDirections.S, IsoDirections.E, IsoDirections.W }
end


local function nearestEdge(npc, upstairs, towardX, towardY)
    local cell = getCell()
    local x0, y0, z = math.floor(npc:getX()), math.floor(npc:getY()), math.floor(npc:getZ())
    local best, bestD = nil, nil
    local dirs = throwDirs()
    for x = x0 - THROW_LOOK, x0 + THROW_LOOK do
        for y = y0 - THROW_LOOK, y0 + THROW_LOOK do
            local sq = cell:getGridSquare(x, y, z)
            if sq and sq:isFree(false) then
                local d = IsoUtils.DistanceTo(x, y, x0, y0)
                if d <= THROW_LOOK and (not bestD or d < bestD) then
                    for _, dir in ipairs(dirs) do
                        if edgeAt(npc, sq, dir, upstairs, towardX, towardY) then
                            local to = sq:getAdjacentSquare(dir)

                            if upstairs or IsoUtils.DistanceTo(to:getX(), to:getY(), towardX, towardY) < IsoUtils.DistanceTo(x, y, towardX, towardY) then
                                best, bestD = sq, d
                                break
                            end
                        end
                    end
                end
            end
        end
    end
    return best
end


local function throwFromHere(id, npc, job, now, upstairs, towardX, towardY)
    local sq = npc:getCurrentSquare()
    if not sq then return false end
    for _, dir in ipairs(throwDirs()) do
        local how, thing = edgeAt(npc, sq, dir, upstairs, towardX, towardY)
        local to = how and sq:getAdjacentSquare(dir)
        if how and (upstairs or IsoUtils.DistanceTo(to:getX(), to:getY(), towardX, towardY) < IsoUtils.DistanceTo(sq:getX(), sq:getY(), towardX, towardY)) then
            ISTimedActionQueue.clear(npc)
            if how == "over the railing" then
                ISTimedActionQueue.add(ISThrowCorpseOverFence:new(npc, thing, dir))
            else
                ISTimedActionQueue.add(ISThrowCorpseThroughWindow:new(npc, thing))
            end
            job.phase, job.throwAt, job.throwHow = "throw", now, how
            LOS.log("CORPSES npc=%d throws the body %s at %d,%d,%d", id, how, sq:getX(), sq:getY(), sq:getZ())
            return true
        end
    end
    return false
end

function C.abandon(id, npc, br, why)
    if not npc:isDraggingCorpse() then return end
    if letGoAt[npc] and getTimestampMs() - letGoAt[npc] < 5000 then return end
    letGo(npc)
    LOS.log("CORPSES npc=%d puts the body down: %s", id, why)
    done(id, br, nil)
end



function C.cancel(id, npc, br, why)
    if not (br and br.corpse) then return end
    if npc:isDraggingCorpse() then
        C.abandon(id, npc, br, why)
    else
        done(id, br, nil)
        LOS.log("CORPSES npc=%d leaves the body it was going for: %s", id, why)
    end
end

local function work(id, npc, br, role, cur, now, ctx, job)
    local body = job.body

    if job.phase ~= "throw" and C.tooSick(id, npc, br, now) then
        letGo(npc)
        ISTimedActionQueue.clear(npc)
        return done(id, br, "too sick from the bodies to go on")
    end

    local gap = now - (job.seenAt or now)
    job.seenAt = now
    if gap > STOOD_STILL_MS or isGamePaused() then
        job.at = job.at + gap
        if job.stoopAt then job.stoopAt = job.stoopAt + gap end
        if job.grabAt then job.grabAt = job.grabAt + gap end
        if job.dragAt then job.dragAt = job.dragAt + gap end
    end


    local dragging = job.grapple and (npc:isDraggingCorpse() or now - (job.grabAt or 0) < GRAB_MS)
    if job.phase ~= "throw" and not dragging and not stillThere(body) then
        if job.grapple then dragFailed(id, br, job, now, "the game's drag stopped") end
        letGo(npc)
        return done(id, br, "it is gone (taken, or up again)")
    end
    if now - job.at > JOB_MS then letGo(npc) return done(id, br, "it took too long") end

    if job.phase == "throw" then
        if cur and (cur.Type == "ISThrowCorpseOverFence" or cur.Type == "ISThrowCorpseThroughWindow") then return true end
        if npc:isDraggingCorpse() and now - job.throwAt > GRAB_MS then
            dragFailed(id, br, job, now, "the throw didn't take")
            letGo(npc)
            return done(id, br, "the throw didn't take")
        end
        if now - job.throwAt < THROW_DONE_MS then return true end
        C.cleared = (C.cleared or 0) + 1
        stale(job.area)
        return done(id, br, nil)
    end
    local f = br.walkFail
    if f and f.tag == "corpse" and f.at >= (job.walkAt or job.at) then

        if job.phase == "haul" and npc:isDraggingCorpse() and not job.overTried then
            job.overTried = true
            local up = math.floor(npc:getZ()) > 0
            if throwFromHere(id, npc, job, now, up, job.spot.x, job.spot.y) then return true end
            local edge = nearestEdge(npc, up, job.spot.x, job.spot.y)
            if edge then
                job.toEdge, job.walkAt = edge, now
                ctx.orderMove(npc, edge, false, "corpse")
                return true
            end
        end
        letGo(npc)
        noWay(id, npc, br, job, now)
        return done(id, br, "no way there")
    end
    claims[body] = { id = id, untilMs = now + CLAIM_MS, area = job.area }
    local bsq = body:getSquare() or npc:getCurrentSquare()
    local d = IsoUtils.DistanceTo(npc:getX(), npc:getY(), body:getX(), body:getY())



    local here = npc:getCurrentSquare()
    local reachable = here ~= nil and here:canReachTo(bsq)

    if job.phase == "go" then
        if d > REACH or bsq:getZ() ~= math.floor(npc:getZ()) or not reachable then
            if cur and cur.tag == "corpse" then return true end
            if cur then return false end
            if ctx.standUp(npc, br, "corpse") then return true end
            local stand = standBy(npc, bsq)
            if stand == here then
                noWay(id, npc, br, job, now)
                return done(id, br, "it can't reach it from here")
            end
            ctx.setState(br, role, now, "corpses", string.format("(to the body at %d,%d)", bsq:getX(), bsq:getY()))
            job.walkAt = now
            ctx.orderMove(npc, stand, false, "corpse")
            return true
        end
        if cur and cur.tag == "corpse" then ISTimedActionQueue.clear(npc) end
        npc:faceThisObject(body)
        job.phase, job.stoopAt = "stoop", now
        return true
    end


    if job.phase == "goSide" then
        if cur and cur.tag == "corpse" then return true end
        if cur then return false end
        npc:faceThisObject(body)
        job.phase, job.stoopAt = "stoop", now
        return true
    end

    if job.phase == "stoop" then
        if d > REACH + 1 or not reachable then job.phase = "go" return true end
        npc:faceThisObject(body)
        if now - job.stoopAt < STOOP_MS then return true end


        if cur then return false end
        if ctx.standUp(npc, br, "corpse") then return true end
        ISTimedActionQueue.add(ISGrabCorpseAction:new(npc, body))
        job.phase, job.grabAt, job.grapple = "grab", now, true
        LOS.log("CORPSES npc=%d takes hold of the body at %d,%d,%d (%s) the game's way, to drag it to %d,%d", id,
            bsq:getX(), bsq:getY(), bsq:getZ(), body:isZombie() and "one of the dead" or "a stranger", job.spot.x, job.spot.y)
        return true
    end


    if job.phase == "grab" then
        if cur and cur.Type == "ISGrabCorpseAction" then
            job.grabAt = now
            return true
        end
        if npc:isDraggingCorpse() then
            job.phase, job.walkAt = "haul", now
            job.dragX, job.dragY, job.dragAt = npc:getX(), npc:getY(), now
            LOS.log("CORPSES npc=%d drags the body by the legs", id)
        elseif now - job.grabAt > GRAB_MS then


            if not job.sideTried then
                job.sideTried = true
                local other = standBy(npc, bsq, here)
                if other and other ~= here and other ~= bsq then
                    job.phase, job.grapple, job.walkAt = "goSide", nil, now
                    LOS.log("CORPSES npc=%d: the drag didn't take from here; it tries from another side", id)
                    ctx.orderMove(npc, other, false, "corpse")
                    return true
                end
            end
            dragFailed(id, br, job, now, "the game's drag didn't take")
            return done(id, br, "the drag didn't take")
        else
            return true
        end
    end


    if not npc:isDraggingCorpse() then


        local downAt = LOS.walkPutDown and LOS.walkPutDown[id]
        if downAt and now - downAt < 120000 then
            job.dragAt = now
            return true
        end
        dragFailed(id, br, job, now, "it lost its hold on the body")
        return done(id, br, "it lost its hold")
    end

    local eNow = enduranceOf(npc)
    if eNow <= BLOWN_E then
        if cur and cur.tag == "corpse" then ISTimedActionQueue.clear(npc) end
        letGo(npc)
        br.corpseHauledAt = now
        stale(job.area)
        done(id, br, string.format("worn out on the way (endurance %.2f): puts it down for now", eNow))
        resting(id, npc, br, now)
        return false
    end
    local s = job.spot
    local _, _, z = tile(npc)

    if z > 0 or job.toEdge then
        if throwFromHere(id, npc, job, now, z > 0, s.x, s.y) then return true end
        if z > 0 and job.edgeUp == nil then
            job.edgeUp = nearestEdge(npc, true, s.x, s.y) or false
            if job.edgeUp then
                job.toEdge, job.walkAt = job.edgeUp, now
                ctx.orderMove(npc, job.edgeUp, false, "corpse")
                return true
            end
        end
    end



    local gx, gy = s.x + 0.5, s.y + 0.5
    if job.toEdge then gx, gy = job.toEdge:getX() + 0.5, job.toEdge:getY() + 0.5 end
    local gk = string.format("%d,%d", math.floor(gx), math.floor(gy))
    local dGoal = IsoUtils.DistanceTo(npc:getX(), npc:getY(), gx, gy)
    if job.dragGoal ~= gk then
        if job.dragGoal ~= nil then job.dragAt = now end
        job.dragGoal, job.dragBest = gk, dGoal
    elseif dGoal <= job.dragBest - 1 then
        job.dragBest, job.dragAt = dGoal, now
    end
    if now - (job.dragAt or now) > DRAG_STALL_MS then



        if not job.overTried then
            job.overTried = true
            if throwFromHere(id, npc, job, now, z > 0, s.x, s.y) then return true end
            local edge = nearestEdge(npc, z > 0, s.x, s.y)
            if edge then
                job.toEdge, job.walkAt = edge, now
                job.dragX, job.dragY, job.dragAt = npc:getX(), npc:getY(), now
                LOS.log("CORPSES npc=%d held up with the body at %d,%d: to %d,%d to get it over", id, math.floor(npc:getX()),
                    math.floor(npc:getY()), edge:getX(), edge:getY())
                ctx.orderMove(npc, edge, false, "corpse")
                return true
            end
        end
        letGo(npc)
        dragFailed(id, br, job, now, "it doesn't get anywhere dragging the body")
        return done(id, br, "it got nowhere dragging it")
    end
    if z == s.z and IsoUtils.DistanceTo(npc:getX(), npc:getY(), s.x + 0.5, s.y + 0.5) <= 2.5 then
        if cur and cur.tag == "corpse" then ISTimedActionQueue.clear(npc) end
        letGo(npc)
        local sq = npc:getCurrentSquare()
        C.cleared = (C.cleared or 0) + 1
        local e = haulTired(npc, job)
        br.corpseHauledAt = now
        LOS.log("CORPSES npc=%d leaves the body at %d,%d (%d cleared this session; endurance now %.2f)", id, sq:getX(), sq:getY(), C.cleared, e)
        stale(job.area)
        return done(id, br, nil)
    end
    if cur and cur.tag == "corpse" then return true end
    if cur then return false end
    if ctx.waitAfterFail(br, "corpse", now) then return true end

    job.toEdge = nil
    local goal = getCell():getGridSquare(s.x, s.y, s.z)

    if not goal then
        letGo(npc)
        return done(id, br, "the place for them isn't loaded")
    end
    ctx.setState(br, role, now, "corpses", string.format("(with a body, to %d,%d)", s.x, s.y))
    job.hauling = true
    job.walkAt = now
    ctx.orderMove(npc, goal, false, "corpse")
    return true
end





local function haul(run, step, npc)
    local br, job = run.br, run.plan
    if br.corpse ~= job then
        if job.over then
            if job.overWhy then return "failed", job.overWhy end
            return "done"
        end
        return "failed", "the body was let go"
    end
    local busy = work(run.id, npc, br, run.role, run.cur, run.now, run.ctx, job)
    if br.corpse == job then return busy and "busy" or "yield" end
    if job.overWhy then return "failed", job.overWhy end
    return "done"
end


local function haulBack(run, step, npc)
    local job = run.plan
    if (job.phase == "grab" or job.phase == "haul") and not npc:isDraggingCorpse() then
        job.phase, job.grapple, job.toEdge, job.dragGoal = "go", nil, nil, nil
        job.at, job.seenAt = run.now or getTimestampMs(), nil
    end
end

local function haulEnd(run, npc, how, why)
    if how == "dropped" and run.br.corpse == run.plan then C.cancel(run.id, npc, run.br, why or "another job") end
end

local function startHaul(id, npc, br, now, job)
    local run = { kind = "bodies", why = job.owner and "round its group's home" or "the base", plan = job, cleanup = haulEnd,
                  steps = { { move = "own", tick = haul, resume = haulBack, what = "the body" } } }
    LOS.Steps.start(npc, br, run, now)
    return run
end







local IDLE = { follow = true, wait = true, guard = true, bodies = true }
C.IDLE = IDLE
local PINNED = { wait = true, guard = true }



local function away(id, npc, br, role, cur, now, ctx, far)
    if cur and cur.tag == "awayBodies" then return true end




    if now < (br.awayStay or 0) and not (far and C.sick(npc)) then
        ctx.setState(br, role, now, "corpses", "(keeping away from the bodies)")
        return true
    end
    local f = br.walkFail
    if f and f.tag == "awayBodies" and now - f.at < AWAY_FAIL_MS then
        if not br.awayStuckSaid or now - br.awayStuckSaid > AWAY_FAIL_MS then
            br.awayStuckSaid = now
            LOS.log("CORPSES npc=%d can't get away from the bodies round it (no way out from %d,%d); it stops trying for %d s", id,
                math.floor(npc:getX()), math.floor(npc:getY()), AWAY_FAIL_MS / 1000)
        end
        return false
    end
    if br.awayGoal then

        local g = br.awayGoal
        br.awayGoal = nil
        if IsoUtils.DistanceTo(npc:getX(), npc:getY(), g.x + 0.5, g.y + 0.5) <= 3 then
            br.awayStay = now + AWAY_STAY_MS
            return true
        end
    end
    if cur then return false end
    if now < (br.nextAway or 0) then
        if far then ctx.setState(br, role, now, "corpses", "(too sick to go on, away from the bodies)") end
        return far == true
    end
    br.nextAway = now + AWAY_MS
    local cell, x0, y0, z = getCell(), math.floor(npc:getX()), math.floor(npc:getY()), math.floor(npc:getZ())
    local sx, sy, n = 0, 0, 0
    local r = far and AWAY_FAR or NEAR_TILES
    local at = cell:getGridSquare(x0, y0, z)
    local place = at and at:getBuilding() or nil
    for dy = -r, r do
        for dx = -r, r do
            local sq = cell:getGridSquare(x0 + dx, y0 + dy, z)
            if sq and sq:getDeadBody() and sq:getBuilding() == place then sx, sy, n = sx + x0 + dx, sy + y0 + dy, n + 1 end
        end
    end
    if n == 0 then return false end
    local vx, vy = npc:getX() - sx / n, npc:getY() - sy / n
    local len = math.sqrt(vx * vx + vy * vy)
    if len < 0.5 then vx, vy, len = 1, 0, 1 end
    local tiles = far and AWAY_FAR or AWAY_TILES




    local ux, uy = vx / len, vy / len
    local goal, first, least, leastN = nil, nil, nil, bodiesAt(x0, y0, z)
    for _, far2 in ipairs({ tiles, tiles + NEAR_TILES }) do
        for _, turn in ipairs(AWAY_TURNS) do
            local ca, sa = math.cos(turn), math.sin(turn)
            local g = LOS.walkableSquare(npc:getX() + (ux * ca - uy * sa) * far2, npc:getY() + (ux * sa + uy * ca) * far2, z, 10, 3)
            if g then
                first = first or g
                local there = bodiesAt(g:getX(), g:getY(), z)
                if there < ENOUGH then goal = g break end
                if there < leastN then least, leastN = g, there end
            end
        end
        if goal then break end
    end
    if not goal then goal = far and first or least end
    if not goal then
        br.nextAway = now + AWAY_FAIL_MS
        if first then
            LOS.log("CORPSES npc=%d finds no place with fewer bodies within %d tiles of %d,%d; it stops looking for %d s", id,
                tiles + NEAR_TILES, x0, y0, AWAY_FAIL_MS / 1000)
        end
        return false
    end
    if ctx.standUp(npc, br, "bodies") then return true end
    ctx.setState(br, role, now, "corpses", string.format("(away from %d bodies, to %d,%d)", n, goal:getX(), goal:getY()))
    LOS.log("CORPSES npc=%d walks away from %d bodies round it, to %d,%d", id, n, goal:getX(), goal:getY())
    br.awayGoal = { x = goal:getX(), y = goal:getY() }
    ctx.orderMove(npc, goal, false, "awayBodies")
    return true
end






local function offThePile(id, npc, br, role, cur, now, ctx)
    if cur and cur.tag == "awayBodies" then return true end
    if br.restAway ~= "going" then
        br.awayGoal, br.nextAway, br.awayStay = nil, nil, nil
        if away(id, npc, br, role, cur, now, ctx) then
            if br.awayGoal then br.restAway = "going" end
            return true
        end
    end
    br.restAway, br.awayGoal = nil, nil
    return false
end
C.offThePile = offThePile
function C.onPile(npc) return bodiesNear(npc) >= ENOUGH end

function C.pileAt(x, y, z) return bodiesAt(x, y, z) >= ENOUGH end

local function restAway(id, npc, br, role, cur, now, ctx)
    if offThePile(id, npc, br, role, cur, now, ctx) then return true end
    sitDown(npc, br, now)
    return false
end




local function sickAway(id, npc, br, rec, role, cur, now, ctx)
    local kind = LOS.Orders and rec and LOS.Orders.of(rec).kind or nil
    if role == "companion" then
        if kind == "follow" then return false end
    else
        local ok = rec and rec.objective and rec.objective.kind or "none"
        if ok ~= "none" and ok ~= "scavenge" then return false end
    end
    if C.sick(npc) then return away(id, npc, br, role, cur, now, ctx, true) end
    if cur and cur.tag == "awayBodies" then return true end
    if cur then return false end
    if (LOS.Needs and LOS.Needs.wants(npc)) or (LOS.Sleep and LOS.Sleep.wants(npc, rec, role)) then return false end
    ctx.setState(br, role, now, "corpses", "(getting over the sickness, away from the bodies)")
    if LOS.Behaviours then LOS.Behaviours.waiting(br, now, "getting over the sickness") end
    return true
end


local function runHaul(id, npc, br, role, cur, now, ctx, run)
    run.id, run.br, run.role, run.cur, run.now, run.ctx = id, br, role, cur, now, ctx
    return LOS.Steps.step(npc, br, role, now, ctx)
end

function C.step(id, npc, br, rec, role, cur, now, ctx)
    local job = br.corpse
    if job then
        local run = LOS.Steps.current(br, "bodies")
        if not run or run.plan ~= job then run = startHaul(id, npc, br, now, job) end
        return runHaul(id, npc, br, role, cur, now, ctx, run)
    end
    local old = LOS.Steps.current(br, "bodies")
    if old then
        local p = old.plan
        LOS.Steps.finish(npc, br, old, p.over and (p.overWhy and "failed" or "done") or "dropped", p.overWhy or "the body was let go")
    end

    if br.burn and LOS.Burn then return LOS.Burn.step(id, npc, br, rec, role, cur, now, ctx) end

    if C.tooSick(id, npc, br, now) then return sickAway(id, npc, br, rec, role, cur, now, ctx) end

    if resting(id, npc, br, now) then
        if br.restAway then return restAway(id, npc, br, role, cur, now, ctx) end
        return false
    end
    if now < (br.nextCorpse or 0) then
        return cur ~= nil and cur.tag == "awayBodies"
    end
    local sick = C.sick(npc) and bodiesNear(npc) >= ENOUGH
    br.nextCorpse = now + (sick and 2500 or LOOK_MS) + (id % 5) * 300
    if sick then sayIt(id, npc, br) end

    local kind = LOS.Orders and rec and LOS.Orders.of(rec).kind or nil
    local b = LOS.Storage and LOS.Storage.base and LOS.Storage.base() or nil
    local atBase = b ~= nil and nearBase(b, npc:getX(), npc:getY(), ROUND + 8)


    local needsFirst = not sick and ((LOS.Needs and LOS.Needs.wants(npc)) or (LOS.Sleep and LOS.Sleep.wants(npc, rec, role)))

    local ordered = kind == "bodies"
    local toldOff = rec ~= nil and rec.noBodies == true
    if role == "companion" and atBase and (IDLE[kind] or sick) and not cur and not needsFirst and (ordered or not data().bodiesOff) and not toldOff then
        local player = getSpecificPlayer(0)
        local led = kind ~= "follow" or sick or (player ~= nil and nearBase(b, player:getX(), player:getY(), ROUND + 12))
        local area = baseArea(b)
        if led and (sick or ordered or atIt(now, area.key) < AT_ONCE) then

            local near = spotNear(b, npc:getX(), npc:getY())
            local body, ready = nextBody(id, npc, area, now, near, br)
            local spot = body and C.spot(b, body) or nil
            if body and spot then
                claims[body] = { id = id, untilMs = now + CLAIM_MS, area = area.key }
                br.corpse = { body = body, phase = "go", at = now, spot = spot, area = area.key, e0 = enduranceOf(npc) }
                if LOS.Guard and LOS.Guard.coverUp then LOS.Guard.coverUp(id, npc, br, now) end
                local sq = body:getSquare()
                LOS.log("CORPSES npc=%d goes to clear a body at %d,%d,%d%s; %d bodies in and round the base", id, sq:getX(), sq:getY(),
                    sq:getZ(), sick and " (it feels sick from them)" or "", #look(area, now))
                return runHaul(id, npc, br, role, cur, now, ctx, startHaul(id, npc, br, now, br.corpse))
            elseif body and not spot then
                noSpot(id, npc, br, now, "the base's part " .. partKey(LOS.nearestPart(b.parts, body:getX(), body:getY())), true)
            elseif not body and ready and LOS.Burn and LOS.Burn.start(id, npc, br, near, now) then

                return LOS.Burn.step(id, npc, br, rec, role, cur, now, ctx)
            end
        end
    end


    if role ~= "companion" and not cur and rec and rec.objective and rec.objective.kind == "scavenge" and LOS.Stock then
        local owner, okey = LOS.Stock.ownerOf(rec)
        local home = owner and owner.home
        if home and IsoUtils.DistanceTo(npc:getX(), npc:getY(), home.x + 0.5, home.y + 0.5) <= HOME_NEAR then
            local area = homeArea(owner, okey)
            if area and (sick or atIt(now, area.key) < AT_ONCE) then
                local body = nextBody(id, npc, area, now, owner.bodySpot, br)
                local spot = body and spotFor(area, body) or nil
                if body and spot then
                    claims[body] = { id = id, untilMs = now + CLAIM_MS, area = area.key }
                    br.corpse = { body = body, phase = "go", at = now, spot = spot, area = area.key, owner = owner, e0 = enduranceOf(npc) }
                    if LOS.Guard and LOS.Guard.coverUp then LOS.Guard.coverUp(id, npc, br, now) end
                    local sq = body:getSquare()
                    LOS.log("CORPSES npc=%d goes to clear a body at %d,%d,%d from round its group's home %s%s; %d bodies there",
                        id, sq:getX(), sq:getY(), sq:getZ(), okey, sick and " (it feels sick from them)" or "", #look(area, now))
                    return runHaul(id, npc, br, role, cur, now, ctx, startHaul(id, npc, br, now, br.corpse))
                elseif body then
                    noSpot(id, npc, br, now, "the home " .. tostring(area.key), false)
                end
            end
        end
    end



    if sick then
        local free
        if role == "companion" then
            free = not PINNED[kind] and kind ~= "follow"
        else
            local ok = rec and rec.objective and rec.objective.kind or "none"
            free = ok == "none" or ok == "scavenge"
        end
        if free then return away(id, npc, br, role, cur, now, ctx) end
    end
    return false
end





local LEAVE_LINES = { "Fine, I'll leave them be.", "Alright. No more bodies for me.", "Suits me. My back thanks you." }
local CLEAR_LINES = { "I'll get the bodies cleared.", "Alright. I'll drag them out." }

function C.tell(id, npc, on)
    local rec = LOS.Records.get(id)
    if not (rec and npc) then return end
    rec.noBodies = (not on) or nil
    local br = LOS.Brain and LOS.Brain.get(id)
    if not on and br and br.corpse then
        if npc:isDraggingCorpse() then letGo(npc) end
        done(id, br, "told to leave the bodies")
        ISTimedActionQueue.clear(npc)
    end
    local lines = on and CLEAR_LINES or LEAVE_LINES
    LOS.say(npc, lines[ZombRand(#lines) + 1])
    LOS.log("CORPSES npc=%d is told to %s", id, on and "clear the bodies again" or "leave the bodies")
end



local function onPlayerDeath(player)
    if player and LOS.idOf(player) == nil then C.noteDeath(nil, player) end
end
Events.OnPlayerDeath.Add(LOS.handler("Corpses.onPlayerDeath", onPlayerDeath))
LOS.onTick("Corpses.holdSickInSleep", holdSickInSleep)
LOS.onTick("Corpses.scan", scanTick)

return C
