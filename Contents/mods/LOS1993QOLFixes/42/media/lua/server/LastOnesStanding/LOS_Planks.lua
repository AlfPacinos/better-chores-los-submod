











require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Records"
require "LastOnesStanding/LOS_Scavenge"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Loot"
require "LastOnesStanding/LOS_WoodActions"

local LOS = LastOnesStanding
local Pk = {}
LOS.Planks = Pk

local WOODPILE = 4
local IDLE_MS = 120000

local function isSaw(it)
    return ItemTag.SAW ~= nil and it:hasTag(ItemTag.SAW) and not it:isBroken()
end
local function isLog(it) return it:getFullType() == "Base.Log" end
LOS.wantTests.saw, LOS.wantOne.saw = isSaw, true
local function isPlank(it) return it:getFullType() == "Base.Plank" end

local function find(container, pred)
    local items = container:getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if pred(it) then return it end
    end
    return nil
end




local function carried(npc, pred)
    local inv = npc:getInventory()
    local it = find(inv, pred)
    if it then return it end
    local items = inv:getItems()
    for i = 0, items:size() - 1 do
        local b = items:get(i)
        if instanceof(b, "InventoryContainer") then
            local f = find(b:getItemContainer(), pred)
            if f then return f end
        end
    end
    return nil
end
local function toMain(npc, it)
    local c = it and it.getContainer and it:getContainer()
    if c and c ~= npc:getInventory() then
        c:Remove(it)
        npc:getInventory():AddItem(it)
    end
end

local function inBoxes(sc, pred)
    local list = {}
    if not LOS.Storage.containers then return list end
    local seen = {}
    for _, e in ipairs(LOS.Storage.containers()) do
        seen[e.c] = true
        if e.c ~= sc and e.sq then
            local it = find(e.c, pred)
            if it then list[#list + 1] = { obj = e.obj, c = e.c, sq = e.sq, item = it } end
        end
    end
    -- mod change: if the player said to use what's around the base, look in every container in it
    if LOS.MatAsk and LOS.MatAsk.useBase("planks") then
        for _, e in ipairs(LOS.MatAsk.baseContainers()) do
            if not seen[e.c] and e.c ~= sc and e.sq then
                local it = find(e.c, pred)
                if it then list[#list + 1] = { obj = e.obj, c = e.c, sq = e.sq, item = it } end
            end
        end
    end
    return list
end

local function sawnPlanks(npc)
    local out = {}
    local items = npc:getInventory():getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if isPlank(it) and it:getModData().LOS_Haul then table.insert(out, it) end
    end
    return out
end



local function woodpileLog(ssq)
    local list = {}
    local cell = getCell()
    for dx = -WOODPILE, WOODPILE do
        for dy = -WOODPILE, WOODPILE do
            local sq = cell:getGridSquare(ssq:getX() + dx, ssq:getY() + dy, ssq:getZ())
            local wos = sq and sq:getWorldObjects()
            for i = 0, (wos and wos:size() or 0) - 1 do
                local wo = wos:get(i)
                local item = wo:getItem()
                if item and isLog(item) then list[#list + 1] = { wo = wo, sq = sq }; break end
            end
        end
    end
    return list
end

local function idle(id, npc, br, now, line)
    br.plankIdleUntil = now + IDLE_MS
    if line and br.plankSaid ~= line then
        br.plankSaid = line
        LOS.say(npc, line)
        LOS.log("PLANKS npc=%d waits: %s", id, line)
    end
    return false
end



local function noStand(id, npc, br, now, sq, what)
    LOS.Steps.noReach(npc, br, sq, now, "nowhere to stand at " .. what)
    LOS.log("PLANKS npc=%d waits: nowhere to stand at %s", id, what)
    return idle(id, npc, br, now, nil)
end


local function sawAction(npc)
    local recipe = getScriptManager():getCraftRecipe("Base.SawLogs") or getScriptManager():getCraftRecipe("SawLogs")
    if not recipe then return nil, "no SawLogs recipe" end
    local logic = HandcraftLogic.new(npc, nil, nil)
    local containers = ArrayList.new()
    containers:add(npc:getInventory())
    logic:setContainers(containers)
    logic:setRecipe(recipe)
    if not logic:canPerformCurrentRecipe() then return nil, "the recipe can't be done with what it carries" end

    local data = logic:getRecipeData()
    return LOS.handcraft(npc, recipe, containers, data and data:getVariableInputRatio() or 1), nil
end


local function markNewPlanks(npc, before)
    local n = 0
    local items = npc:getInventory():getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if isPlank(it) and not before[it:getID()] then
            it:getModData().LOS_Haul = true
            n = n + 1
        end
    end
    return n
end



local WHAT = { deliver = "planks to the storage", fetch = "to the storage", pickup = "to a log on the woodpile", saw = "to saw by the storage" }

local function deliverIt(run, step, npc)
    local id, br, job = run.id, run.br, run.plan


    job.items = sawnPlanks(npc)
    if #job.items == 0 then return nil, "no planks on it" end
    run.ctx.setState(br, run.role, run.now, "planks", string.format("(stacking %d planks)", #job.items))
    return LOSLoot:new(npc, job.sobj, job.sc, job.items, { store = true, overflowToFloor = true, onRefused = function(_, why)
        LOS.log("PLANKS npc=%d couldn't stack the planks (%s): rests the planks a while", id, tostring(why))
        idle(id, npc, br, getTimestampMs(), nil)
    end })
end

local function fetchIt(run, step, npc)
    local id, br, job = run.id, run.br, run.plan
    local fobj, fc = job.obj or job.sobj, job.c or job.sc
    local still = {}
    for _, it in ipairs(job.items) do if fc:contains(it) then table.insert(still, it) end end
    if #still == 0 then return nil, "what it went for is gone" end
    run.ctx.setState(br, run.role, run.now, "planks", "(taking what it needs from the storage)")





    return LOSLoot:new(npc, fobj, fc, still, { handy = true, onRefused = function(_, why)
        LOS.log("PLANKS npc=%d couldn't take what it needs from the storage (%s): rests the planks a while", id, tostring(why))
        idle(id, npc, br, getTimestampMs(), nil)
    end })
end

local function pickupIt(run, step, npc)
    local job = run.plan
    if not job.worldItem:getSquare() then return nil, "the log is gone" end
    return LOSPickUp:new(npc, job.worldItem, false)
end


local function sawIt(run, step, npc)
    local id, br, now = run.id, run.br, run.now

    toMain(npc, carried(npc, isSaw))
    toMain(npc, carried(npc, isLog))
    local action, why = sawAction(npc)
    if not action then
        LOS.log("PLANKS npc=%d can't saw: %s", id, tostring(why))


        if br.plankSawFailSaid then
            idle(id, npc, br, now, nil)
        else
            br.plankSawFailSaid = true
            idle(id, npc, br, now, "I can't saw this log with what I've got.")
        end
        return nil, "can't saw: " .. tostring(why)
    end
    br.plankSawFailSaid = nil
    local before = {}
    local items = npc:getInventory():getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if isPlank(it) then before[it:getID()] = true end
    end
    br.plankBefore = before
    run.ctx.setState(br, run.role, now, "planks", "(sawing a log)")
    return action
end

local MAKE = { deliver = deliverIt, fetch = fetchIt, pickup = pickupIt, saw = sawIt }


local function plankEnd(run, npc, how, why)
    local br = run.br
    if br.plankJob == run.plan then br.plankJob = nil end

    if how == "failed" and (run.failedWalk or run.noStand or run.failedTake) then
        if run.failedTake then LOS.log("PLANKS npc=%d couldn't lift the log (%s): rests the planks a while", run.id, tostring(run.failedTake)) end
        idle(run.id, npc, br, run.now, nil)
    end
end


local function runPlanks(id, npc, br, rec, role, now, ctx, run)
    run.id, run.br, run.role, run.now, run.ctx = id, br, role, now, ctx
    local busy = LOS.Steps.step(npc, br, role, now, ctx)
    if not busy and run.ended == "done" and not br.steps then return Pk.step(id, npc, br, rec, role, nil, now, ctx) end
    return busy
end

function Pk.step(id, npc, br, rec, role, cur, now, ctx)
    if cur and (cur.tag == "planks" or cur.Type == "ISHandcraftAction" or cur.Type == "LOSLoot" or cur.Type == "LOSPickUp") then
        return true
    end
    if cur then return false end

    if br.plankBefore then
        local n = markNewPlanks(npc, br.plankBefore)
        br.plankBefore = nil
        if n > 0 then
            rec.work = rec.work or {}
            rec.work.planks = (rec.work.planks or 0) + n
            LOS.log("PLANKS npc=%d sawed a log into %d planks (%d so far)", id, n, rec.work.planks)
        end
    end
    if now < (br.plankIdleUntil or 0) then return false end
    local sobj, sc, ssq = LOS.Storage.target()
    if not sobj then
        return idle(id, npc, br, now, LOS.Storage.get() and "The storage is too far from here."
            or "We've got no storage to work from.")
    end
    local inv = npc:getInventory()


    local run = LOS.Steps.current(br, "planks")
    if br.plankJob and (not run or run.plan ~= br.plankJob) then br.plankJob = nil end
    local job = br.plankJob
    if job then return runPlanks(id, npc, br, rec, role, now, ctx, run) end
    do

        if LOS.Steps.resting(br, ssq, now) then return idle(id, npc, br, now, nil) end
        local stand = LOS.Scavenge.standingSquare(npc, ssq)
        if not stand then return noStand(id, npc, br, now, ssq, "the storage") end
        local planks = sawnPlanks(npc)
        local saw, log = carried(npc, isSaw), carried(npc, isLog)
        if #planks > 0 then
            job = { kind = "deliver", items = planks }
        elseif LOS.QTargets and LOS.QTargets.reached("planks", id) then
            -- mod change: the base holds the plank target, so no more sawing for now
            return idle(id, npc, br, now, "We've got enough planks for now.")
        elseif not saw then
            local s = find(sc, isSaw)


            local boxes = not s and inBoxes(sc, isSaw) or {}
            local box, bstand = LOS.Steps.source(npc, br, boxes, now, "the box with a saw in it")
            if not (s or box) then
                if #boxes > 0 then
                    LOS.log("PLANKS npc=%d waits: the saw is in a box it can't get to", id)
                    return idle(id, npc, br, now, nil)
                end
                -- mod change: tell the player what the job needs and ask, instead of leaving at once
                local sent
                if LOS.MatAsk then sent = LOS.MatAsk.ask(id, npc, "saw", "a saw", "planks", { "a saw", "logs" })
                else sent = LOS.need(id, npc, "saw", "a saw") end
                if sent then return false end
                return idle(id, npc, br, now, "I need a saw to make planks.")
            end
            job = { kind = "fetch", items = { s or box.item } }
            if box then job.obj, job.c, stand = box.obj, box.c, bstand end
        elseif not log then
            local l = find(sc, isLog)
            local boxes = not l and inBoxes(sc, isLog) or {}
            local box, bstand = LOS.Steps.source(npc, br, boxes, now, "the box with logs in it")
            if l then
                job = { kind = "fetch", items = { l } }
            elseif box then
                job = { kind = "fetch", items = { box.item }, obj = box.obj, c = box.c }
                stand = bstand
            else
                local pile = woodpileLog(ssq)
                local at, lstand = LOS.Steps.source(npc, br, pile, now, "a log on the woodpile")
                if not at then
                    if #boxes > 0 or #pile > 0 then
                        LOS.log("PLANKS npc=%d waits: the logs are where it can't get to them", id)
                        return idle(id, npc, br, now, nil)
                    end
                    -- mod change: out of logs: ask (use the base, chop trees, or go look)
                    if LOS.MatAsk and LOS.MatAsk.ask(id, npc, "log", "logs", "planks", { "a saw", "logs" }) then return false end
                    return idle(id, npc, br, now, "No logs left to saw.")
                end
                job = { kind = "pickup", worldItem = at.wo }
                stand = lstand
            end
        else
            job = { kind = "saw" }
        end
        job.stand, job.sobj, job.sc = stand, sobj, sc
        br.plankJob, br.plankSaid = job, nil
    end

    run = { kind = "planks", why = job.kind, plan = job, cleanup = plankEnd,
            steps = { { move = "use", sq = job.stand, stand = job.stand, make = MAKE[job.kind], what = WHAT[job.kind] } } }
    LOS.Steps.start(npc, br, run, now)
    return runPlanks(id, npc, br, rec, role, now, ctx, run)
end

return Pk
