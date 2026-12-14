
















require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Work"
require "LastOnesStanding/LOS_Scavenge"
require "Moveables/ISMoveableSpriteProps"

local LOS = LastOnesStanding
local Sv = {}
LOS.Salvage = Sv

local RANGE = 40
local LOOK_MS = 300000
local NEED_MS = 30000
local PLANKS_PER_WINDOW, PLANKS_PER_EDGE, MOST_PLANKS = 2, 3, 20
local CARRY_BACK = 8
local MATERIALS = { Wood = true }



local cache = { at = 0, v = 0, short = 0 }
local function kindOf(key)
    for _, k in ipairs(LOS.Walls and LOS.Walls.KINDS or {}) do
        if k.key == key then return k end
    end
    return nil
end

function Sv.need(now)
    now = now or getTimestampMs()
    if now < cache.at then return cache.v, cache.short end
    local want = 0
    if LOS.Barricade and LOS.Barricade.need then
        local _, open = LOS.Barricade.need()
        want = want + (open or 0) * PLANKS_PER_WINDOW
    end
    if LOS.Walls and LOS.Walls.get and LOS.Walls.need then
        local w = LOS.Walls.get()
        local kind = w and kindOf(w.kind)
        if kind and kind.nails then
            local _, todo = LOS.Walls.need(now)
            want = want + (todo or 0) * PLANKS_PER_EDGE
        end
    end
    want = math.min(want, MOST_PLANKS)


    local have = 0
    if LOS.Storage and LOS.Storage.containers then
        for _, e in ipairs(LOS.Storage.containers()) do have = have + e.c:getCountTypeRecurse("Base.Plank") end
    end
    local short = math.max(0, want - have)
    cache = { at = now + NEED_MS, v = want > 0 and short / want or 0, short = short }
    return cache.v, cache.short
end



local function propsOf(o)
    if not (ISMoveableSpriteProps and ISMoveableSpriteProps.fromObject) then return nil end
    local spr = o:getSprite()
    if not (spr and spr:getName()) then return nil end

    local sp = spr:getProperties()
    if not (sp and sp:has("CanScrap") and sp:has("Material") and MATERIALS[sp:get("Material")]) then return nil end
    local p = ISMoveableSpriteProps.fromObject(o)
    if not (p and p.isMoveable and p.canScrap and MATERIALS[p.material or ""]) then return nil end
    return p
end
Sv.propsOf = propsOf








local FLOOR_COST = LOS.FLOOR_FAR
function Sv.find(npc, b, br, now)
    local list = getCell():getBuildingList()
    local nx, ny, nz = npc:getX(), npc:getY(), math.floor(npc:getZ())
    local theirs = LOS.Theft and LOS.Theft.ownerAt
    local best, bestD, why = nil, nil, "no wooden furniture in reach"
    for i = 0, (list and list:size() or 0) - 1 do
        local def = list:get(i):getDef()
        local _, d = LOS.nearestPart({ (LOS.partOf(def)) }, nx, ny)
        if d <= RANGE and (not bestD or d < bestD) then
            LOS.eachSquareOf(def, function(sq, x, y, z)
                local objs = sq:getObjects()
                for k = 0, (objs and objs:size() or 0) - 1 do
                    local o = objs:get(k)
                    local p = propsOf(o)
                    if p and (LOS.Storage.inBase(x, y) or (theirs and theirs(x, y))) then
                        p = nil
                    end
                    if p and br and LOS.Steps.resting(br, sq, now) then
                        if not best then why = "what there is can't be got to right now" end
                    elseif p then
                        local ok = p:canScrapObject(npc)
                        if ok and ok.canScrap then
                            local od = IsoUtils.DistanceTo(nx, ny, x, y) + math.abs(z - nz) * FLOOR_COST
                            if not bestD or od < bestD then best, bestD = { obj = o, sq = sq, props = p }, od end
                        else
                            why = "no tool for it"
                        end
                    end
                end
                return false
            end)
        end
    end
    return best, why
end



local function isHammer(it) return ItemTag.HAMMER ~= nil and it:hasTag(ItemTag.HAMMER) end
local function isGot(it)
    local md = it:hasModData() and it:getModData() or nil
    return md ~= nil and md.LOS_Salvaged == true
end


local function carried(npc)
    local out = {}
    local function walk(container, depth)
        local items = container:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if isGot(it) then table.insert(out, it) end
            if depth < 2 and instanceof(it, "InventoryContainer") then walk(it:getItemContainer(), depth + 1) end
        end
    end
    walk(npc:getInventory(), 0)
    return out
end





function Sv.drop(npc, br)
    local got = carried(npc)
    for _, it in ipairs(got) do
        local md = it:getModData()
        md.LOS_Salvaged = nil
        md.LOS_Haul = true
    end
    if br then
        br.salvage = nil
        if npc and LOS.Steps and LOS.Steps.current(br, "salvage") then LOS.Steps.drop(npc, br, "let go of salvaging") end
    end
    return #got
end




local function rest(br, now) br.salvageIdleUntil = now + LOOK_MS end


local NO_HAMMER_REACH = "I can't get at the hammer in the storage."




local SKIP_MS = 600000
local function hammerBox(br, now)
    local boxes = LOS.Storage.containers()
    -- mod change: if the player said to use what's around the base, look in every container in it
    if LOS.MatAsk and LOS.MatAsk.useBase("salvage") then
        local all, seen = {}, {}
        for _, e in ipairs(boxes) do seen[e.c] = true; table.insert(all, e) end
        for _, e in ipairs(LOS.MatAsk.baseContainers()) do
            if not seen[e.c] then table.insert(all, e) end
        end
        boxes = all
    end
    for _, e in ipairs(boxes) do
        local u = br.salvageSkip and br.salvageSkip[e.c]
        if not (u and now < u) and not (e.sq and LOS.Steps.resting(br, e.sq, now)) then
            local hammer = e.c:getFirstEvalRecurse(isHammer)
            if hammer then return e.obj, e.c, e.sq, hammer end
        end
    end
    return nil
end



local function storeIt(run, step, npc)
    local id, br, job = run.id, run.br, run.plan
    local got = carried(npc)
    if #got == 0 then return nil, "nothing to put away" end


    run.ctx.setState(br, run.role, run.now, "salvage", string.format("(putting %d things in the storage)", #got))
    LOS.log("SALVAGE npc=%d puts %d things it took apart in the storage", id, #got)
    return LOSLoot:new(npc, job.object, job.container, got, { store = true, overflowToFloor = true, loadMark = "LOS_Salvaged", onRefused = function(_, why)
        rest(br, getTimestampMs())
        LOS.log("SALVAGE npc=%d couldn't put what it took apart in the storage (%s): rests a while", id, tostring(why))
    end })
end

local function hammerIt(run, step, npc)
    local job = run.plan
    if not job.container:contains(job.item) then
        run.gone = true
        return nil, "the hammer is gone from there"
    end






    return LOSLoot:new(npc, job.object, job.container, { job.item }, { handy = true })
end

local function takeIt(run, step, npc)
    local id, br, t = run.id, run.br, run.plan.target
    if not (t.obj:getSquare() and t.props:canScrapObject(npc).canScrap) then return nil, "it can't be taken apart now" end
    local hammer = npc:getInventory():getFirstEvalRecurse(isHammer)
    if hammer then LOS.Bodies.equip(npc, hammer) end
    npc:faceThisObject(t.obj)
    local ms = math.max(1500, (t.props:getScrapActionTime(npc) or 100) * 1000 / 48)
    run.ctx.setState(br, run.role, run.now, "salvage", "(taking furniture apart)")
    return LOSWork:new(npc, ms, "Build", function(chr)
        if not t.obj:getSquare() then return end
        local before = {}
        local items = chr:getInventory():getItems()
        for i = 0, items:size() - 1 do before[items:get(i)] = true end
        t.props:scrapObject(chr)


        local own = br.chore == "salvage"
        local n = 0
        local new = {}
        items = chr:getInventory():getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if not before[it] then
                if own then it:getModData().LOS_Salvaged = true else it:getModData().LOS_Haul = true end
                n = n + 1
                new[#new + 1] = it
            end
        end

        if LOS.Scavenge and LOS.Scavenge.stow then for _, it in ipairs(new) do LOS.Scavenge.stow(chr, it) end end
        LOS.log("SALVAGE npc=%d took apart the furniture at %d,%d,%d: %d things%s", id, t.sq:getX(), t.sq:getY(), t.sq:getZ(), n,
            own and "" or " (no longer salvaging: they go to the storage with the next load)")
    end, { tag = "salvage" })
end

local MAKE = { store = storeIt, hammer = hammerIt, take = takeIt }
local WHAT = { store = "to the storage with what it took apart", hammer = "to the storage for a hammer", take = "to the furniture" }



local function salvageEnd(run, npc, how, why)
    local br, id, now, job = run.br, run.id, run.now, run.plan
    if br.salvage == job then br.salvage = nil end
    if how ~= "failed" then return end
    if job.kind == "hammer" then
        if run.gone then return end
        br.salvageSkip = br.salvageSkip or {}
        br.salvageSkip[job.container] = now + SKIP_MS
        if hammerBox(br, now) then
            LOS.log("SALVAGE npc=%d couldn't get the hammer from that box (%s); tries another", id, tostring(why))
            return
        end
        if not run.failedWalk then
            LOS.log("SALVAGE npc=%d couldn't get the hammer from the storage (%s); rests a while", id, tostring(why))
            LOS.say(npc, NO_HAMMER_REACH)
        end
        rest(br, now)
    elseif run.failedWalk then
        rest(br, now)
    end
end

local function runSalvage(id, npc, br, role, now, ctx, run)
    run.id, run.br, run.role, run.now, run.ctx = id, br, role, now, ctx
    return LOS.Steps.step(npc, br, role, now, ctx)
end

local function startSalvage(id, npc, br, role, now, ctx, job)
    br.salvage = job
    local run = { kind = "salvage", why = job.kind, plan = job, cleanup = salvageEnd,
                  steps = { { move = "use", sq = job.stand, stand = job.stand, make = MAKE[job.kind], what = WHAT[job.kind] } } }
    LOS.Steps.start(npc, br, run, now)
    return runSalvage(id, npc, br, role, now, ctx, run)
end


local function toStorage(id, npc, br, role, now, ctx, got, job)
    local obj, c, ssq = LOS.Storage.target()
    if not obj then
        if job then LOS.Steps.drop(npc, br, "no storage") end
        br.salvage = nil
        return false
    end
    if job and job.kind == "store" then return runSalvage(id, npc, br, role, now, ctx, LOS.Steps.current(br, "salvage")) end

    if LOS.Steps.resting(br, ssq, now) then br.salvage = nil return false end
    local stand = LOS.Scavenge.standingSquare(npc, ssq)
    if not stand then
        LOS.Steps.noReach(npc, br, ssq, now, "nowhere to stand at the storage")
        br.salvage = nil
        return false
    end
    return startSalvage(id, npc, br, role, now, ctx, { kind = "store", stand = stand, object = obj, container = c })
end



local function nothingToDo(id, npc, br, role, now, ctx, got)
    rest(br, now)
    if #got > 0 then return toStorage(id, npc, br, role, now, ctx, got, nil) end
    return false
end


function Sv.step(id, npc, br, rec, role, cur, now, ctx)
    if cur and (cur.tag == "salvage" or (br.salvage and cur.Type == "LOSLoot")) then return true end
    if cur then return false end
    local inv = npc:getInventory()
    local got = carried(npc)

    local run = LOS.Steps.current(br, "salvage")
    if br.salvage and (not run or run.plan ~= br.salvage) then br.salvage = nil end
    local job = br.salvage


    local heavy = #got > 0 and LOS.Scavenge ~= nil and LOS.Scavenge.weightRoom ~= nil and LOS.Scavenge.weightRoom(npc) <= 0
    if #got >= CARRY_BACK or heavy or (#got > 0 and Sv.need(now) <= 0) or (job and job.kind == "store") then
        return toStorage(id, npc, br, role, now, ctx, got, job)
    end
    if Sv.need(now) <= 0 then return false end
    if not job then
        if not inv:getFirstEvalRecurse(isHammer) then


            local obj, c, ssq, hammer, hstand
            for _ = 1, 8 do
                obj, c, ssq, hammer = hammerBox(br, now)
                hstand = hammer and LOS.Scavenge.standingSquare(npc, ssq) or nil
                if not hammer or hstand then break end
                LOS.Steps.noReach(npc, br, ssq, now, "nowhere to stand at the box with a hammer in it")
                hammer = nil
            end
            if not hammer then
                LOS.log("SALVAGE npc=%d: the base is short of planks, and there's no hammer to take furniture apart with", id)
                -- mod change: tell the player what the job needs and ask, instead of leaving at once
                local sent
                if LOS.MatAsk then sent = LOS.MatAsk.ask(id, npc, "hammer", "a hammer", "salvage", { "a hammer" })
                else sent = LOS.need(id, npc, "hammer", "a hammer") end
                if sent then return false end
                return nothingToDo(id, npc, br, role, now, ctx, got)
            end
            job = { kind = "hammer", item = hammer, object = obj, container = c, stand = hstand }
        else

            local found, why, fstand
            for _ = 1, 8 do
                found, why = Sv.find(npc, LOS.Storage.base and LOS.Storage.base(), br, now)
                fstand = found and LOS.Scavenge.standingSquare(npc, found.sq) or nil
                if not found or fstand then break end
                LOS.Steps.noReach(npc, br, found.sq, now, "nowhere to stand at the furniture to take apart")
                found, why = nil, "what there is can't be got to right now"
            end
            if not found then
                LOS.log("SALVAGE npc=%d: the base is short of planks, but %s", id, why)
                return nothingToDo(id, npc, br, role, now, ctx, got)
            end
            job = { kind = "take", target = found, stand = fstand }
            LOS.log("SALVAGE npc=%d goes to take apart a %s at %d,%d,%d", id, tostring(found.props.name or found.props.spriteName),
                found.sq:getX(), found.sq:getY(), found.sq:getZ())
        end
        if not job.stand then return nothingToDo(id, npc, br, role, now, ctx, got) end
        return startSalvage(id, npc, br, role, now, ctx, job)
    end
    return runSalvage(id, npc, br, role, now, ctx, run)
end

return Sv
