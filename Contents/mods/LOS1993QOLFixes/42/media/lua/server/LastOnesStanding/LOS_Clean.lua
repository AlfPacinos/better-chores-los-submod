













require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Scavenge"
require "LastOnesStanding/LOS_Loot"
require "TimedActions/ISCleanBlood"

local LOS = LastOnesStanding
local Cl = {}
LOS.Clean = Cl

local SCAN_MS = 20000
local IDLE_MS = 120000
local CLAIM_MS = 90000

local scan, scanAt = nil, 0
local claims = {}



local UNREACHED_MS = CLAIM_MS * 5
local unreached = {}

local function keyOf(sq) return sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ() end


local function isLiquid(it)
    local fc = it and it:getFluidContainer()
    return fc ~= nil and (fc:contains(Fluid.Bleach) or fc:contains(Fluid.CleaningLiquid))
        and fc:getAmount() >= ZomboidGlobals.CleanBloodBleachAmount
end
local function isScrubber(it)
    return it ~= nil and it:hasTag(ItemTag.CLEAN_STAINS) and not it:isBroken()
end

LOS.wantTests.bleach, LOS.wantOne.bleach = isLiquid, true
LOS.wantTests.scrubber, LOS.wantOne.scrubber = isScrubber, true


local function stains(now)
    if scan and now < scanAt then return scan end
    local out = {}
    local b = LOS.Storage.base()

    LOS.eachSquare(b and b.parts or {}, function(sq)
        if sq:haveStains() then table.insert(out, sq) end
        return false
    end)
    scan, scanAt = out, now + SCAN_MS
    return out
end


local function sources()

    local out = {}
    for _, e in ipairs(LOS.Storage.containers()) do table.insert(out, { obj = e.obj, c = e.c, sq = e.sq }) end
    -- mod change: the player said to use what's around the base: every container in it
    if LOS.MatAsk and LOS.MatAsk.useBase("clean") then
        local seen = {}
        for _, e in ipairs(out) do seen[e.c] = true end
        for _, e in ipairs(LOS.MatAsk.baseContainers()) do
            if not seen[e.c] then table.insert(out, { obj = e.obj, c = e.c, sq = e.sq }) end
        end
    end
    return out
end


local function findMissing(needLiquid, needScrub)
    local best = nil
    for _, src in ipairs(sources()) do
        local liquid = needLiquid and src.c:getFirstEvalRecurse(isLiquid) or nil
        local scrub = needScrub and src.c:getFirstEvalRecurse(isScrubber) or nil
        local got = (liquid and 1 or 0) + (scrub and 1 or 0)
        if got > 0 and (not best or got > best.got) then
            best = { obj = src.obj, c = src.c, sq = src.sq, items = {}, got = got }
            if liquid then table.insert(best.items, liquid) end
            if scrub then table.insert(best.items, scrub) end
            if got == (needLiquid and 1 or 0) + (needScrub and 1 or 0) then break end
        end
    end
    return best
end


local function loose(npc, it)
    local inv = npc:getInventory()
    local c = it:getContainer()
    if c and c ~= inv then
        c:Remove(it)
        inv:AddItem(it)
    end
end

local function idle(id, br, now, why)
    br.cleanIdleUntil = now + IDLE_MS
    if br.cleanWhy ~= why then
        br.cleanWhy = why
        LOS.log("CLEAN npc=%d: %s", id, why)
    end
    return false
end



local CLEAN_FULL = 8

local function open(now)
    local out = {}
    for _, sq in ipairs(stains(now)) do
        local k = keyOf(sq)
        local till = unreached[k]
        if till and now >= till then unreached[k] = nil; till = nil end
        if not till then out[#out + 1] = sq end
    end
    return out
end

function Cl.need(now)
    local n = #open(now)
    return math.min(1, n / CLEAN_FULL), n
end



local function toFetch(run, step, npc)
    local still = {}
    for _, it in ipairs(step.want) do
        if step.c:contains(it) then
            it:getModData().LOS_Haul = true
            table.insert(still, it)
        end
    end
    if #still > 0 then run.ctx.setState(run.br, run.role, run.now, "clean", "(taking the cleaning things)") end
    return still
end

local function atStains(run, step, npc)
    local inv = npc:getInventory()
    local liquid, scrub = inv:getFirstEvalRecurse(isLiquid), inv:getFirstEvalRecurse(isScrubber)
    if not (liquid and scrub) then return nil, "nothing to clean with on it" end
    if not step.sq:haveStains() then return nil, "the stains are gone" end
    loose(npc, scrub)
    LOS.Bodies.equip(npc, scrub)
    if not scrub:isTwoHandWeapon() then npc:setSecondaryHandItem(liquid) end
    npc:faceLocation(step.sq:getX(), step.sq:getY())
    run.ctx.setState(run.br, run.role, run.now, "clean", "(cleaning up blood)")
    local a = ISCleanBlood:new(npc, step.sq, liquid)
    a.tag = "clean"
    scanAt = 0
    if not run.br.cleanSaid or run.now - run.br.cleanSaid > 600000 then
        run.br.cleanSaid = run.now
        LOS.say(npc, "Cleaning this mess up.")
    end
    return a
end



local function cleanEnd(run, npc, how, why)
    local br, id, now = run.br, run.id, run.now
    if br.clean == run.plan then br.clean = nil end
    local key = keyOf(run.plan.sq)
    if claims[key] and claims[key].id == id then claims[key] = nil end
    local f = run.fetch
    if f and how ~= "done" then
        for _, it in ipairs(f.want) do
            if f.c:contains(it) then it:getModData().LOS_Haul = nil end
        end
    end
    if how ~= "failed" then return end
    if f and run.i == 1 then
        idle(id, br, now, run.failedWalk and "it can't get to where the cleaning things are"
            or ("it couldn't take the cleaning things (" .. tostring(why) .. ")"))
    else
        unreached[key] = now + UNREACHED_MS
        LOS.log("CLEAN npc=%d couldn't %s the stains at %s: passed over by everyone for %d min", id, run.failedWalk and "get to" or "clean",
            key, UNREACHED_MS / 60000)
    end
end

function Cl.step(id, npc, br, rec, role, cur, now, ctx)
    if cur and (cur.tag == "clean" or cur.Type == "ISCleanBlood" or (br.clean and cur.Type == "LOSLoot")) then return true end
    if cur then return false end
    local inv = npc:getInventory()
    local run = LOS.Steps.current(br, "clean")
    if br.clean and (not run or run.plan ~= br.clean) then br.clean = nil end
    local job = br.clean
    if not job then
        if now < (br.cleanIdleUntil or 0) then return false end
        local best, bestD = nil, nil
        for _, sq in ipairs(open(now)) do
            local c = claims[keyOf(sq)]
            if not (c and c.id ~= id and now < c.untilMs) then
                local d = IsoUtils.DistanceToSquared(npc:getX(), npc:getY(), sq:getX() + 0.5, sq:getY() + 0.5)
                if not bestD or d < bestD then best, bestD = sq, d end
            end
        end
        if not best then return idle(id, br, now, "the base is clean") end
        local liquid, scrub = inv:getFirstEvalRecurse(isLiquid), inv:getFirstEvalRecurse(isScrubber)
        local fetch
        if not (liquid and scrub) then
            local found = findMissing(liquid == nil, scrub == nil)
            if not found or #found.items < (liquid and 0 or 1) + (scrub and 0 or 1) then

                local hasL, hasS = liquid ~= nil, scrub ~= nil
                for _, it in ipairs(found and found.items or {}) do
                    if isLiquid(it) then hasL = true end
                    if isScrubber(it) then hasS = true end
                end
                if not hasS then LOS.groupWant("scrubber", "a mop or a sponge", true) end
                -- mod change: ask the player (use what's in the base, or go look) instead of leaving at once
                local need = LOS.MatAsk and function(i, n, k, l)
                    return LOS.MatAsk.ask(i, n, k, l, "clean", { "bleach or cleaning liquid", "a mop, broom, sponge or cloth" })
                end or LOS.need
                if not hasL and need(id, npc, "bleach", "bleach") then return false end
                if not hasS and need(id, npc, "scrubber", "a mop or a sponge") then return false end
                return idle(id, br, now, string.format("there's blood to clean but nothing to clean it with in the base (%s)",
                    (not liquid and not scrub) and "no bleach or cleaning liquid, no mop or cloth"
                    or (not liquid and "no bleach or cleaning liquid" or "no mop, broom, sponge or cloth")))
            end
            local stand = LOS.Scavenge.standingSquare(npc, found.sq)
            if not stand then return idle(id, br, now, "it can't get to where the cleaning things are") end


            fetch = { move = "fetch", obj = found.obj, c = found.c, want = found.items, items = toFetch, handy = true, optional = true, stand = stand,
                      what = "the cleaning things" }
        end
        job = { kind = fetch and "fetch" or "clean", sq = best }
        claims[keyOf(best)] = { id = id, untilMs = now + CLAIM_MS }
        br.clean, br.cleanWhy = job, nil
        LOS.log("CLEAN npc=%d goes to clean the stains at %d,%d,%d%s", id, best:getX(), best:getY(), best:getZ(),
            fetch and string.format(" (fetching %d thing(s) to clean with first)", #fetch.want) or "")
        local steps = {}
        if fetch then steps[1] = fetch end
        steps[#steps + 1] = { move = "use", sq = best, make = atStains, what = "the stains" }
        run = { kind = "clean", why = "stains", plan = job, fetch = fetch, steps = steps, cleanup = cleanEnd }
        LOS.Steps.start(npc, br, run, now)
    end
    run.id, run.br, run.role, run.now, run.ctx = id, br, role, now, ctx
    return LOS.Steps.step(npc, br, role, now, ctx)
end

return Cl
