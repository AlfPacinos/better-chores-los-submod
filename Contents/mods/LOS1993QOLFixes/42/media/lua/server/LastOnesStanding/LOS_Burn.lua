

















require "LastOnesStanding/LOS_Core"
require "TimedActions/ISBurnCorpseAction"

local LOS = LastOnesStanding
local Bn = {}
LOS.Burn = Bn

local BURN_AT = 4
local PILE_R = 3
local CLEAR_BUILT, CLEAR_CAR, CLEAR_PEOPLE = 8, 4, 4
local BACK_OFF = 7
local LOOK_MS = 60000
local NOTHING_MS = 600000
local JOB_MS = 900000
local PETROL_NEED = 0.5

local function isPetrol(it)
    local fc = it:getFluidContainer()
    return fc ~= nil and fc:contains(Fluid.Petrol) and fc:getAmount() > PETROL_NEED
end

local isLight
LOS.wantTests.lighter, LOS.wantOne.lighter = function(it) return isLight(it) end, true
isLight = function(it)
    local t = it:getType()
    if not ((ItemTag.START_FIRE and it:hasTag(ItemTag.START_FIRE)) or t == "Lighter" or t == "Matches") then return false end
    if instanceof(it, "DrainableComboItem") then return it:getCurrentUsesFloat() > 0 end
    return true
end


function Bn.pile(spot)
    local cell = getCell()
    local out, n = {}, 0
    for dy = -PILE_R, PILE_R do
        for dx = -PILE_R, PILE_R do
            local sq = cell:getGridSquare(spot.x + dx, spot.y + dy, spot.z or 0)
            if sq and sq:getDeadBody() then
                local c = sq:getDeadBodys():size()
                n = n + c
                table.insert(out, { sq = sq, count = c })
            end
        end
    end
    table.sort(out, function(a, b) return a.count > b.count end)
    return out, n
end

local function built(sq)
    if sq:getBuilding() ~= nil then return true end
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        if instanceof(o, "IsoThumpable") or instanceof(o, "IsoGenerator") then return true end
    end
    return false
end





local SPREAD_TO = { { 0, -1, 0 }, { 1, -1, 0 }, { 1, 0, 0 }, { 1, 1, 0 }, { 0, 1, 0 }, { -1, 1, 0 }, { -1, 0, 0 }, { -1, -1, 0 },
                    { -1, -1, -1 }, { -1, 0, -1 }, { 0, -1, -1 }, { 0, 0, -1 }, { 0, 0, 1 } }
function Bn.canSpread(sq)
    local cell = getCell()
    for _, o in ipairs(SPREAD_TO) do
        local s = cell:getGridSquare(sq:getX() + o[1], sq:getY() + o[2], sq:getZ() + o[3])
        if s and IsoFire.CanAddFire(s, false) then return true end
    end
    return false
end





local GROUND_WHY = { spread = "the fire could spread from there (grass or wood round it)", built = "something built or a building too close",
                     car = "a car too close" }
function Bn.ground(sq)
    local cell, x0, y0, z = getCell(), sq:getX(), sq:getY(), sq:getZ()
    local spread = not (SandboxVars and SandboxVars.FireSpread == false)
    if spread and Bn.canSpread(sq) then return "spread", GROUND_WHY.spread end
    local far = math.max(spread and CLEAR_BUILT or 0, CLEAR_CAR)
    for dy = -far, far do
        for dx = -far, far do
            local s = cell:getGridSquare(x0 + dx, y0 + dy, z)
            if s then
                local d = math.max(math.abs(dx), math.abs(dy))
                if spread and d <= CLEAR_BUILT and built(s) then return "built", GROUND_WHY.built end
                if d <= CLEAR_CAR and s:getVehicleContainer() ~= nil then return "car", GROUND_WHY.car end
            end
        end
    end
    return nil
end



function Bn.safe(sq, npc)
    local x0, y0 = sq:getX(), sq:getY()
    local kind, words = Bn.ground(sq)
    if kind then return false, words, kind end
    local player = getSpecificPlayer(0)
    if player and player ~= npc and IsoUtils.DistanceTo(player:getX(), player:getY(), x0 + 0.5, y0 + 0.5) <= CLEAR_PEOPLE then
        return false, "the player too close"
    end
    for _, other in pairs(LOS.Bodies and LOS.Bodies.byId or {}) do
        if other ~= npc and not other:isDead()
                and IsoUtils.DistanceTo(other:getX(), other:getY(), x0 + 0.5, y0 + 0.5) <= CLEAR_PEOPLE then
            return false, "someone too close"
        end
    end
    return true
end


local LIGHT_LINES = { "Stand back. I'm burning them.", "Better they burn than rot by the door.", "Somebody say a word for them." }

local NOT_HERE = {
    spread = "I can't burn the bodies here, the fire would spread. Show me a place on pavement.",
    built = "I can't burn the bodies this close to a building. Show me a place farther out.",
    car = "I can't burn the bodies this close to a car.",
}



local function awayFrom(npc, sq)
    local dx, dy = npc:getX() - (sq:getX() + 0.5), npc:getY() - (sq:getY() + 0.5)
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.1 then dx, dy, len = 1, 0, 1 end
    local x, y = sq:getX() + dx / len * BACK_OFF, sq:getY() + dy / len * BACK_OFF
    return LOS.walkableSquare(math.floor(x), math.floor(y), sq:getZ(), 3, 2)
end


function Bn.start(id, npc, br, spot, now)
    if not spot then return false end

    local at = spot.x .. "," .. spot.y
    if br.burnAt ~= at then br.burnAt, br.nextBurn, br.burnSaid = at, 0, nil end
    if now < (br.nextBurn or 0) then return false end
    br.nextBurn = now + LOOK_MS
    local squares, n = Bn.pile(spot)
    if n < BURN_AT then return false end




    local pick, passing, lasting, lastWhy = nil, nil, nil, nil
    for _, s in ipairs(squares) do
        local ok, w, kind = Bn.safe(s.sq, npc)
        if ok then pick = s break end
        if kind then lasting, lastWhy = lasting or kind, lastWhy or w else passing = passing or w end
    end
    if not pick then
        if passing then
            LOS.log("BURN npc=%d: %d bodies at the place for them, not lit yet: %s", id, n, passing)
            return false
        end
        br.nextBurn = now + NOTHING_MS
        br.burnSaid = now
        LOS.log("BURN npc=%d: %d bodies at the place for them (%s), and they can't be lit there: %s; said, not looked at again for %d s",
            id, n, at, tostring(lastWhy), NOTHING_MS / 1000)
        LOS.say(npc, NOT_HERE[lasting])
        return false
    end
    local inv = npc:getInventory()
    local petrol, light = inv:getFirstEvalRecurse(isPetrol), inv:getFirstEvalRecurse(isLight)
    local fetch = nil
    if not (petrol and light) then


        br.burnNoReach = br.burnNoReach or {}
        local places = {}
        if LOS.Storage and LOS.Storage.target then
            local o0, c0 = LOS.Storage.target()
            if c0 then table.insert(places, { obj = o0, c = c0 }) end
        end
        if LOS.Storage and LOS.Storage.containers then
            for _, e in ipairs(LOS.Storage.containers()) do table.insert(places, { obj = e.obj, c = e.c }) end
        end
        local trips, p2, l2 = {}, petrol, light
        for _, e in ipairs(places) do
            if p2 and l2 then break end
            local reachable = e.obj and not (br.burnNoReach[e.c] and now < br.burnNoReach[e.c])
            local items = {}
            if reachable and not p2 then p2 = e.c:getFirstEvalRecurse(isPetrol) if p2 then table.insert(items, p2) end end
            if reachable and not l2 then l2 = e.c:getFirstEvalRecurse(isLight) if l2 then table.insert(items, l2) end end
            if #items > 0 then
                local st = LOS.Scavenge.standingSquare(npc, e.obj:getSquare())
                if st then
                    table.insert(trips, { object = e.obj, container = e.c, items = items, stand = st })
                else
                    for _, it in ipairs(items) do
                        if it == p2 then p2 = nil end
                        if it == l2 then l2 = nil end
                    end
                end
            end
        end
        if not (p2 and l2) then

            if not l2 then LOS.groupWant("lighter", "a lighter or matches", true) end
            if not p2 and LOS.need(id, npc, "petrol", "gas") then return false end
            if not l2 and LOS.need(id, npc, "lighter", "a lighter or matches") then return false end
            br.nextBurn = now + NOTHING_MS
            LOS.log("BURN npc=%d: %d bodies to burn and %s", id, n, not p2 and "no petrol on it or in the storage" or "nothing to light them with")
            return false
        end
        fetch = trips[1]
        fetch.next = trips[2]
        petrol, light = p2, l2
    end
    local body = pick.sq:getDeadBodys():get(0)

    local stand = LOS.Scavenge.standingSquare(npc, pick.sq, true)
    if not (body and stand) then return false end
    br.burn = { phase = fetch and "fetch" or "go", fetch = fetch, sq = pick.sq, body = body, petrol = petrol, light = light,
                stand = fetch and fetch.stand or stand, fireStand = stand, at = now, started = now, tries = 0, n = n,
                pile = squares, tried = { [pick.sq] = true } }
    LOS.log("BURN npc=%d goes to burn the bodies at %d,%d (%d in the pile)%s", id, pick.sq:getX(), pick.sq:getY(), n,
        fetch and ", fetching petrol or a light from the storage first" or "")
    return true
end



local function toFetch(run, step, npc)
    local take = {}
    for _, it in ipairs(step.want) do
        if step.c:contains(it) then table.insert(take, it) end
    end

    if #take < #step.want then return {}, "what it went for is gone from the storage" end
    for _, it in ipairs(take) do it:getModData().LOS_Haul = true end
    return take
end

local function lightIt(run, step, npc)
    local job = run.plan
    local inv = npc:getInventory()
    if not (inv:containsRecursive(job.petrol) and inv:containsRecursive(job.light)) then
        job.noGear = true
        return nil, "hasn't got the petrol and the light"
    end
    -- mod change: also gone if it was picked up and put down elsewhere (its old square no longer has it)
    local bsq = job.body:getSquare()
    if job.body:getStaticMovingObjectIndex() < 0 or not bsq or not bsq:getDeadBodys():contains(job.body) then
        return nil, "the body is gone"
    end
    local ok, why = Bn.safe(job.sq, npc)
    if not ok then return nil, "doesn't light them after all: " .. tostring(why) end
    for _, it in ipairs({ job.petrol, job.light }) do
        local c = it:getContainer()
        if c and c ~= inv then
            c:Remove(it)
            inv:AddItem(it)
        end
    end
    npc:setPrimaryHandItem(job.light)
    npc:setSecondaryHandItem(job.petrol)
    npc:faceThisObject(job.body)
    run.ctx.setState(run.br, run.role, run.now, "burn", "(burning the bodies)")
    LOS.say(npc, LIGHT_LINES[ZombRand(#LIGHT_LINES) + 1])
    LOS.log("BURN npc=%d lights the bodies at %d,%d with its %s and %s", run.id, job.sq:getX(), job.sq:getY(),
        job.light:getType(), job.petrol:getType())
    local act = ISBurnCorpseAction:new(npc, job.body, job.light, job.petrol)
    act.tag = "burn"
    job.lit = true
    return act
end


local function otherSide(run, step, npc)
    local job = run.plan
    for _, s in ipairs(job.pile or {}) do
        if not job.tried[s.sq] then
            job.tried[s.sq] = true
            local ok = Bn.safe(s.sq, npc)
            local b2 = ok and s.sq:getDeadBodys():get(0)
            local st = b2 and LOS.Scavenge.standingSquare(npc, s.sq, true)
            if st then
                job.sq, job.body, job.fireStand = s.sq, b2, st
                step.sq, step.stand = s.sq, st
                LOS.log("BURN npc=%d can't get to that side of the pile: lights it at %d,%d instead", run.id, s.sq:getX(), s.sq:getY())
                return true
            end
        end
    end
    return false
end


local function standBack(run, step, npc)
    if step.stand then return false end
    npc:setSecondaryHandItem(nil)
    local to = awayFrom(npc, run.plan.sq)
    if not to then
        LOS.log("BURN npc=%d lit them; nowhere clear to step back to", run.id)
        return true
    end
    step.stand = to
    return false
end

local function burnEnd(run, npc, how, why)
    local br, id, now, job = run.br, run.id, run.now, run.plan
    if br.burn == job then br.burn = nil end
    if job.lit then npc:setSecondaryHandItem(nil) end
    if how == "done" then
        LOS.log("BURN npc=%d stands back from the fire (%d bodies were in the pile)", id, job.n)
        return
    end
    for i, st in ipairs(run.steps) do
        if st.move == "fetch" and (how ~= "failed" or i >= run.i) then
            for _, it in ipairs(st.want) do
                if st.c:contains(it) then it:getModData().LOS_Haul = nil end
            end
        end
    end
    if how ~= "failed" then return end
    local st = run.steps[run.i]
    if st and st.move == "fetch" then


        br.burnNoReach = br.burnNoReach or {}
        br.burnNoReach[st.c] = now + NOTHING_MS
        br.nextBurn = run.failedWalk and 0 or now + NOTHING_MS
    elseif job.noGear then
        br.nextBurn = now + NOTHING_MS
    end
end


function Bn.step(id, npc, br, rec, role, cur, now, ctx)
    local job = br.burn
    if not job then return false end
    local run = LOS.Steps.current(br, "burn")
    if cur and (cur.tag == "burn" or cur.Type == "ISBurnCorpseAction" or (run and cur.Type == "LOSLoot")) then return true end
    if cur then return false end
    if not run or run.plan ~= job then
        local steps = {}
        local f = job.fetch
        while f do

            steps[#steps + 1] = { move = "fetch", obj = f.object, c = f.container, want = f.items, items = toFetch, handy = true,
                                  stand = f.stand, what = "petrol and a light" }
            f = f.next
        end
        steps[#steps + 1] = { move = "use", sq = job.sq, stand = job.fireStand, make = lightIt, rewalk = otherSide, what = "the bodies" }
        steps[#steps + 1] = { move = "watch", skip = standBack, done = function() return true end, what = "back from the fire" }
        run = { kind = "burn", why = string.format("%d in the pile", job.n), plan = job, steps = steps, cleanup = burnEnd,
                check = function(r) if r.now - job.started > JOB_MS then return "it took too long" end end }
        LOS.Steps.start(npc, br, run, now)
    end
    run.id, run.br, run.role, run.now, run.ctx = id, br, role, now, ctx
    return LOS.Steps.step(npc, br, role, now, ctx)
end

return Bn
