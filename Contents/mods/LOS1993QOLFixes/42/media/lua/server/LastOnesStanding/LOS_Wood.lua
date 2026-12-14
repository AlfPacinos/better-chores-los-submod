
















require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Records"
require "LastOnesStanding/LOS_Scavenge"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Loot"
require "LastOnesStanding/LOS_WoodActions"

local LOS = LastOnesStanding
local Wd = {}
LOS.Wood = Wd

local CHOP_RADIUS = 25
local WOODPILE_KEEP = 4
local IDLE_MS = 120000
local REST_MS = 60000
local SKIP_MS = 3000


local SKIP_TREE_MS = 60000

local function isAxe(it)
    return ItemTag.CHOP_TREE ~= nil and it:hasTag(ItemTag.CHOP_TREE) and not it:isBroken()
end

Wd.isAxe = isAxe
local function isLog(it) return it:getFullType() == "Base.Log" end


local function wallSite(it)
    if not it:getModData().LOS_WallSite then return false end
    if LOS.Walls and LOS.Walls.onSite then return LOS.Walls.onSite(it, getTimestampMs()) end
    return true
end


function Wd.isTool(it)
    if isAxe(it) then return true end
    return ItemTag.HAMMER ~= nil and it:hasTag(ItemTag.HAMMER)
end


local function find(container, pred, depth)
    local items = container:getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if pred(it) then return it end
        if (depth or 0) < 2 and instanceof(it, "InventoryContainer") then
            local inner = find(it:getItemContainer(), pred, (depth or 0) + 1)
            if inner then return inner end
        end
    end
    return nil
end



local function chopper(it)
    if not isAxe(it) then return false end
    if it.getTreeDamage and it:getTreeDamage() <= 0 then return false end
    return true
end

function Wd.axeOn(npc) return find(npc:getInventory(), chopper, 0) end





local function axeSource(npc, sobj, sc, ssq, skip)
    local list = LOS.Storage.containers and LOS.Storage.containers() or nil
    if not list or #list == 0 then list = { { obj = sobj, c = sc, sq = ssq } } end
    for _, b in ipairs(list) do
        local axe = b.c and find(b.c, function(it) return chopper(it) and not (skip and skip[it]) end, 0)
        if axe then return "box", b.obj, b.c, b.sq, axe end
    end
    local f = LOS.Orders and LOS.Orders.playerFaction and LOS.Orders.playerFaction()
    local bodies = LOS.Bodies and LOS.Bodies.byId
    for _, mid in ipairs(f and f.members or {}) do
        local body = bodies and bodies[mid]
        if body and body ~= npc and not body:isDead() and body:getVehicle() == nil and body:getZ() == npc:getZ()
            and IsoUtils.DistanceTo(body:getX(), body:getY(), npc:getX(), npc:getY()) <= CHOP_RADIUS * 2 then
            local inHand = body:getPrimaryHandItem()
            local axe = find(body:getInventory(), function(it)
                return chopper(it) and it ~= inHand and not (skip and skip[it]) end, 0)
            if axe then return "member", body, nil, nil, axe end
        end
    end
    return nil
end

local function carriedLogs(npc)
    local out = {}
    local items = npc:getInventory():getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if isLog(it) and it:getModData().LOS_Haul then table.insert(out, it) end
    end
    return out
end

local function key(sq) return sq:getX() .. "," .. sq:getY() end




local function skipped(sq, skip, now)
    if not skip then return false end
    local k = key(sq)
    if skip[k] and now >= skip[k] then skip[k] = nil end
    return skip[k] ~= nil
end



local function groundLog(x, y, z, radius, pile, skip, now)
    local cell = getCell()
    local best, bestD, bestSq = nil, nil, nil
    for dx = -radius, radius do
        for dy = -radius, radius do
            local d = dx * dx + dy * dy
            if d <= radius * radius and (not bestD or d < bestD) then
                local sq = cell:getGridSquare(x + dx, y + dy, z)
                local wos = sq and not skipped(sq, skip, now) and sq:getWorldObjects()
                local farFromPile = not pile or IsoUtils.DistanceTo(sq and sq:getX() or 0, sq and sq:getY() or 0,
                    pile:getX(), pile:getY()) > WOODPILE_KEEP
                if wos and farFromPile then
                    for i = 0, wos:size() - 1 do
                        local wo = wos:get(i)
                        local item = wo:getItem()

                        if item and isLog(item) and not wallSite(item) then
                            best, bestD, bestSq = wo, d, sq
                            break
                        end
                    end
                end
            end
        end
    end
    return best, bestSq
end




local function nearestTree(npc, x, y, z, radius, skip, now)
    local cell = getCell()
    local best, bestD, outOfReach = nil, nil, 0
    for dx = -radius, radius do
        for dy = -radius, radius do
            local d = dx * dx + dy * dy

            if d <= radius * radius and (not bestD or d < bestD) then
                local sq = cell:getGridSquare(x + dx, y + dy, z)
                local tree = sq and sq:getTree()
                if tree then
                    local k = key(sq)
                    if skip[k] and now >= skip[k] then skip[k] = nil end
                    local stand = not skip[k] and LOS.Scavenge.standingSquare(npc, sq) or nil
                    if stand then
                        best, bestD = { tree = tree, square = sq, stand = stand }, d
                    else
                        outOfReach = outOfReach + 1
                    end
                end
            end
        end
    end
    if not best then return nil, nil, nil, outOfReach end
    return best.tree, best.square, best.stand, outOfReach
end






Wd.MARK_MAX = 60
local MARK_LOGS = 2

local function group() return LOS.Orders and LOS.Orders.playerFaction() end
function Wd.areas()
    local f = group()
    return f and f.cutAreas or {}
end

function Wd.addArea(x1, y1, x2, y2, z)
    local f = group()
    if not f then return false end
    f.cutAreas = f.cutAreas or {}
    local a = { x1 = math.min(x1, x2), y1 = math.min(y1, y2), x2 = math.max(x1, x2), y2 = math.max(y1, y2), z = z or 0 }
    table.insert(f.cutAreas, a)
    local n = 0
    local cell = getCell()
    for x = a.x1, a.x2 do
        for y = a.y1, a.y2 do
            local sq = cell:getGridSquare(x, y, a.z)
            if sq and sq:getTree() then n = n + 1 end
        end
    end
    LOS.log("WOOD trees marked to cut down: %d,%d to %d,%d (%d trees)", a.x1, a.y1, a.x2, a.y2, n)
    return true, n
end

local function inArea(a, x, y) return x >= a.x1 and x <= a.x2 and y >= a.y1 and y <= a.y2 end






Wd.STORE_REACH = LOS.Settings.DESPAWN_RADIUS


local function storeFrom(s, a)
    local dx = math.max(a.x1 - s.x, 0, s.x - a.x2)
    local dy = math.max(a.y1 - s.y, 0, s.y - a.y2)
    return math.sqrt(dx * dx + dy * dy)
end




function Wd.nextStep(a)
    local s = LOS.Storage.get()
    if not s then return "Nobody can start yet: make a container your group's storage first." end
    local areas = Wd.areas()
    a = a or areas[#areas]
    if a then
        local d = storeFrom(s, a)
        local loaded = getCell():getGridSquare(s.x, s.y, s.z) ~= nil
        if d > Wd.STORE_REACH or not loaded then
            LOS.log("WOOD the group's storage at %d,%d is %.0f tiles from the marked trees%s: too far to bring the logs to", s.x, s.y, d,
                loaded and "" or " and not loaded")
            return "Your group's storage is too far from these trees: make a container near here your group's storage."
        end
        if not LOS.Storage.target() then return "Nobody can start yet: make a container your group's storage first." end
    end
    local f = group()
    for _, id in ipairs(f and f.members or {}) do
        local rec = LOS.Records.get(id)
        if rec and LOS.Orders.of(rec).kind == "wood" then return nil end
    end
    return "Now right-click someone and tell them to cut wood."
end

function Wd.areaAt(x, y)
    for i, a in ipairs(Wd.areas()) do
        if inArea(a, x, y) then return i, a end
    end
    return nil
end

function Wd.removeAreaAt(x, y)
    local i, a = Wd.areaAt(x, y)
    if not i then return false end
    table.remove(group().cutAreas, i)
    LOS.log("WOOD trees unmarked: %d,%d to %d,%d", a.x1, a.y1, a.x2, a.y2)
    return true
end



local function markedTree(npc, skip, now)
    local f, cell = group(), getCell()
    local areas = f and f.cutAreas
    if not areas or #areas == 0 then return nil, nil, nil, 0, false end
    local nx, ny = npc:getX(), npc:getY()
    local best, bestD, outOfReach, any = nil, nil, 0, false
    for i = #areas, 1, -1 do
        local a = areas[i]
        local trees, unloaded = 0, false
        for x = a.x1, a.x2 do
            for y = a.y1, a.y2 do
                local sq = cell:getGridSquare(x, y, a.z)
                if not sq then
                    unloaded = true
                else
                    local tree = sq:getTree()
                    if tree then
                        trees = trees + 1
                        local d = (x - nx) ^ 2 + (y - ny) ^ 2
                        if not bestD or d < bestD then
                            local k = key(sq)
                            if skip[k] and now >= skip[k] then skip[k] = nil end
                            local stand = not skip[k] and LOS.Scavenge.standingSquare(npc, sq) or nil
                            if stand then best, bestD = { tree = tree, square = sq, stand = stand }, d
                            else outOfReach = outOfReach + 1 end
                        end
                    end
                end
            end
        end
        if trees > 0 or unloaded then any = true end
        if trees == 0 and not unloaded then
            table.remove(areas, i)
            LOS.log("WOOD every marked tree in %d,%d to %d,%d is down: unmarked", a.x1, a.y1, a.x2, a.y2)
        end
    end
    if not best then return nil, nil, nil, outOfReach, any end
    return best.tree, best.square, best.stand, outOfReach, true
end



local function markedLog(pile, skip, now)
    local cell = getCell()
    for _, a in ipairs(Wd.areas()) do
        for x = a.x1 - MARK_LOGS, a.x2 + MARK_LOGS do
            for y = a.y1 - MARK_LOGS, a.y2 + MARK_LOGS do
                local sq = cell:getGridSquare(x, y, a.z)
                local wos = sq and (not pile or IsoUtils.DistanceTo(x, y, pile:getX(), pile:getY()) > WOODPILE_KEEP)
                    and not skipped(sq, skip, now) and sq:getWorldObjects()
                for i = 0, (wos and wos:size() or 0) - 1 do
                    local item = wos:get(i):getItem()
                    if item and isLog(item) and not wallSite(item) then return wos:get(i), sq end
                end
            end
        end
    end
    return nil
end

local function toMainInventory(npc, it)
    local c = it:getContainer()
    if c and c ~= npc:getInventory() then
        c:Remove(it)
        npc:getInventory():AddItem(it)
    end
end


local function takeAxe(npc, br, axe)
    local w = npc:getPrimaryHandItem()
    if w == axe then return end
    if w and not Wd.isTool(w) then br.toolPrevWeapon = w end
    toMainInventory(npc, axe)
    npc:setSecondaryHandItem(nil)
    LOS.Bodies.equip(npc, axe)
end



local function usableGun(npc, it)
    if not (it and instanceof(it, "HandWeapon") and it:isRanged()) then return false end
    return LOS.Ammo.status(npc, it) ~= "dry"
end


function Wd.armUp(npc, br)
    local w = npc:getPrimaryHandItem()
    if not (w and Wd.isTool(w)) then return false end
    local prev = br.toolPrevWeapon
    if not (prev and npc:getInventory():containsRecursive(prev) and usableGun(npc, prev)) then

        prev = find(npc:getInventory(), function(it) return usableGun(npc, it) end, 0)
    end
    br.toolPrevWeapon = nil
    if not prev then return false end
    toMainInventory(npc, prev)
    npc:setSecondaryHandItem(nil)
    LOS.Bodies.equip(npc, prev)
    LOS.log("WOOD npc=%s back to its %s", tostring(LOS.idOf(npc)), prev:getFullType())
    return true
end

local function work(rec)
    rec.work = rec.work or {}
    rec.work.trees = rec.work.trees or 0
    rec.work.logs = rec.work.logs or 0
    return rec.work
end


local AXE_SAY = "I need a better axe for this."




local function chopGaveUp(id, npc, hits)
    local br = LOS.Brain and LOS.Brain.state and LOS.Brain.state[id]
    local c = br and br.woodChop
    if not c then return end
    br.woodChop = nil
    if hits <= 0 or not c.tree or c.tree:getHealth() < c.hp then return end
    local now = getTimestampMs()
    local dmg = c.axe and c.axe.getTreeDamage and c.axe:getTreeDamage() or nil
    if c.axe and dmg ~= nil and dmg <= 0 then


        br.woodBadAxe = true
        LOS.log("WOOD npc=%d %d blows did nothing to the tree (axe tree damage %s): looking for a better axe", id, hits, tostring(dmg))
        return
    end
    br.woodSkip = br.woodSkip or {}
    if c.sq then br.woodSkip[key(c.sq)] = now + SKIP_TREE_MS * 5 end
    LOS.log("WOOD npc=%d %d blows did nothing to the tree (axe tree damage %s): tree passed over", id, hits, tostring(dmg))
end

function LOS.onChopped(npc, felled, hits)
    local id = LOS.idOf(npc)
    local rec = id and LOS.Records.get(id)
    if not rec then return end
    if not felled then chopGaveUp(id, npc, hits or 0) end
    if felled then
        local br = LOS.Brain and LOS.Brain.state and LOS.Brain.state[id]
        if br then br.woodChop, br.woodAxeSaid = nil, nil end
        local w = work(rec)
        w.trees = w.trees + 1
        LOS.log("WOOD npc=%d felled a tree in %d blows (%d trees so far)", id, hits, w.trees)
        LOS.say(npc, "Timber!")
    elseif hits > 0 then
        LOS.log("WOOD npc=%d stopped chopping after %d blows", id, hits)
    end
end

local NO_ROOM_SAY = "I'm carrying too much to pick up the logs."
local function idle(id, npc, br, now, line, ms)
    br.woodIdleUntil = now + (ms or IDLE_MS)
    if line and br.woodSaid ~= line then
        br.woodSaid = line
        LOS.say(npc, line)
        LOS.log("WOOD npc=%d waits: %s", id, line)
    end
    return false
end

local WHAT = { deliver = "logs to the storage", pickup = "to a log", axe = "for the axe in the storage",
               chop = "to a tree", borrow = "to borrow an axe" }




local SAME_MOST = { deliver = 4, axe = 4, chop = 15, borrow = 4 }
local function sameAgain(br, kind, sq)
    local k = kind .. ":" .. (sq and key(sq) or "")
    local s = br.woodSame
    if s and s.k == k then
        s.n = s.n + 1
    else
        s = { k = k, n = 1 }
        br.woodSame = s
    end
    return s.n > (SAME_MOST[kind] or 4)
end

local SAME_SAY = { deliver = "I can't put the logs away.", axe = "I can't get the axe out of the storage." }
local NO_WALK_SAY = { deliver = "I can't get to the storage with the logs.", axe = "I can't get to the axe in the storage." }







local function keepsFailing(run, npc, job)
    local id, br, now = run.id, run.br, run.now
    local at = job.square or job.stand
    if not sameAgain(br, job.kind, at) then return nil end
    br.woodSame = nil
    LOS.log("WOOD npc=%d: %s at %d,%d keeps failing; left alone a while", id, WHAT[job.kind], at:getX(), at:getY())
    if job.kind == "chop" then
        if job.square then br.woodSkip[key(job.square)] = now + SKIP_TREE_MS * 5 end
        idle(id, npc, br, now, nil, SKIP_MS)
        return "keeps failing there"
    end


    if job.kind == "deliver" and job.stand then
        local logs = carriedLogs(npc)
        for _, lg in ipairs(logs) do
            lg:getModData().LOS_Haul = nil
            if npc:getPrimaryHandItem() == lg then npc:setPrimaryHandItem(nil) end
            if npc:getSecondaryHandItem() == lg then npc:setSecondaryHandItem(nil) end
            npc:getInventory():Remove(lg)
            job.stand:AddWorldInventoryItem(lg, 0.5, 0.5, 0)
        end
        LOS.log("WOOD npc=%d: the storage won't take the logs; %d left on the woodpile by it", id, #logs)
        return "the storage won't take the logs"
    end
    if (job.kind == "axe" or job.kind == "borrow") and job.item then
        br.woodAxeNo = br.woodAxeNo or {}
        br.woodAxeNo[job.item] = true
        idle(id, npc, br, now, nil, SKIP_MS)
        return "that axe won't come"
    end
    idle(id, npc, br, now, SAME_SAY[job.kind])
    return "keeps failing there"
end

local function deliverIt(run, step, npc)
    local id, br, job = run.id, run.br, run.plan
    local why = keepsFailing(run, npc, job)
    if why then return nil, why end
    local logs = carriedLogs(npc)
    if #logs == 0 then return nil, "no logs on it" end
    local w = work(run.rec)
    w.logs = w.logs + #logs
    LOS.log("WOOD npc=%d brings in %d log(s) (%d so far)", id, #logs, w.logs)
    run.ctx.setState(br, run.role, run.now, "wood", string.format("(stacking %d log(s))", #logs))
    return LOSLoot:new(npc, job.object, job.container, logs, { store = true, overflowToFloor = true,
        onRefused = function(_, why2)
            idle(id, npc, br, getTimestampMs(), nil)
            LOS.log("WOOD npc=%d couldn't stack the logs (%s): rests a while", id, tostring(why2))
        end })
end

local function pickupIt(run, step, npc)
    local br, job = run.br, run.plan

    if not job.worldItem:getSquare() then return nil, "the log is gone" end
    local w = npc:getPrimaryHandItem()
    if w and not Wd.isTool(w) and not isLog(w) then br.toolPrevWeapon = w end
    run.ctx.setState(br, run.role, run.now, "wood", "(picking up a log)")
    return LOSPickUp:new(npc, job.worldItem, true)
end

local function axeIt(run, step, npc)
    local id, br, job = run.id, run.br, run.plan
    local why = keepsFailing(run, npc, job)
    if why then return nil, why end
    local axe = job.item
    if not job.container:contains(axe) then return nil, "the axe is gone from the storage" end
    if br.woodAxeNo and br.woodAxeNo[axe] then return nil, "that axe won't come" end
    run.ctx.setState(br, run.role, run.now, "wood", "(taking the axe)")





    return LOSLoot:new(npc, job.object, job.container, { axe }, { handy = true, onRefused = function(_, why2)
        br.woodAxeNo = br.woodAxeNo or {}
        br.woodAxeNo[axe] = true
        idle(id, npc, br, getTimestampMs(), nil, SKIP_MS)
        LOS.log("WOOD npc=%d couldn't take the axe (%s): passed over", id, tostring(why2))
    end })
end

local function chopIt(run, step, npc)
    local id, br, now, job = run.id, run.br, run.now, run.plan
    local why = keepsFailing(run, npc, job)
    if why then return nil, why end
    if job.tree:getObjectIndex() < 0 then return nil, "the tree is already down" end
    if not npc:isEnduranceSufficientForAction() then
        idle(id, npc, br, now, "Need a breather.", REST_MS)
        return nil, "out of breath"
    end
    local axe = Wd.axeOn(npc)
    if not axe then return nil, "no axe on it" end
    takeAxe(npc, br, axe)
    run.ctx.setState(br, run.role, now, "wood", "(chopping)")

    br.woodChop = { tree = job.tree, hp = job.tree:getHealth(), sq = job.square, axe = axe }
    br.woodAxeSaid, br.woodBadAxe = nil, nil
    return LOSChopTree:new(npc, job.tree)
end

local MAKE = { deliver = deliverIt, pickup = pickupIt, axe = axeIt, chop = chopIt }


local function borrowIt(run, step, npc)
    local id, job = run.id, run.plan
    local why = keepsFailing(run, npc, job)
    if why then return "failed", why end
    local body, axe = job.body, job.item
    local c = axe:getContainer()
    if body:isDead() or not c or axe == body:getPrimaryHandItem() or axe == body:getSecondaryHandItem()
        or IsoUtils.DistanceTo(body:getX(), body:getY(), npc:getX(), npc:getY()) > 3 then
        return "failed", "the member's axe can't be had now"
    end
    c:Remove(axe)
    npc:getInventory():AddItem(axe)
    LOS.log("WOOD npc=%d borrows an axe (%s) from npc=%s", id, axe:getFullType(), tostring(LOS.idOf(body)))
    LOS.say(npc, "I'll borrow your axe.")
    return "done"
end



local function woodEnd(run, npc, how, why)
    local br, id, now, job = run.br, run.id, run.now, run.plan
    if br.woodJob == job then br.woodJob = nil end

    if how == "failed" and run.failedTake and not run.failedWalk and job.kind == "pickup" then
        if job.square then br.woodSkip[key(job.square)] = now + SKIP_TREE_MS * 5 end
        LOS.log("WOOD npc=%d couldn't lift the log at %d,%d (%s): left alone a while", id, job.stand:getX(), job.stand:getY(), tostring(run.failedTake))
        idle(id, npc, br, now, nil, SKIP_MS)
        return
    end
    if how ~= "failed" or not run.failedWalk then return end
    if job.square then br.woodSkip[key(job.square)] = now + SKIP_TREE_MS end
    LOS.log("WOOD npc=%d couldn't get %s (%d,%d)", id, WHAT[job.kind], job.stand:getX(), job.stand:getY())
    idle(id, npc, br, now, NO_WALK_SAY[job.kind], (job.kind == "chop" or job.kind == "pickup") and SKIP_MS or nil)
end


local function runWood(id, npc, br, rec, role, now, ctx, run)
    run.id, run.br, run.rec, run.role, run.now, run.ctx = id, br, rec, role, now, ctx
    local busy = LOS.Steps.step(npc, br, role, now, ctx)
    if not busy and run.ended == "done" and not br.steps then return Wd.step(id, npc, br, rec, role, nil, now, ctx) end
    return busy
end


function Wd.step(id, npc, br, rec, role, cur, now, ctx)

    if br.woodUnload then
        if LOS.Tidy.emptyPack(id, npc, br, role, cur, now, ctx) then return true end
        br.woodUnload = nil
    end
    if cur and (cur.tag == "wood" or cur.Type == "LOSChopTree" or cur.Type == "LOSPickUp" or cur.Type == "LOSLoot") then
        return true
    end
    if cur then return false end
    if now < (br.woodIdleUntil or 0) then return false end


    local held = npc:getPrimaryHandItem()
    if not held and br.toolPrevWeapon and npc:getInventory():containsRecursive(br.toolPrevWeapon) then
        LOS.Bodies.equip(npc, br.toolPrevWeapon)
        br.toolPrevWeapon = nil
    end
    local o = LOS.Orders.of(rec)
    local sobj, sc, ssq = LOS.Storage.target()
    if not sobj then
        return idle(id, npc, br, now, LOS.Storage.get() and "The storage is too far from here."
            or "We've got no storage to bring wood to.")
    end
    br.woodSkip = br.woodSkip or {}


    local run = LOS.Steps.current(br, "wood")
    if br.woodJob and (not run or run.plan ~= br.woodJob) then br.woodJob = nil end
    local job = br.woodJob
    if job then return runWood(id, npc, br, rec, role, now, ctx, run) end
    do
        local logs = carriedLogs(npc)
        if #logs > 0 then
            job = { kind = "deliver", object = sobj, container = sc, stand = LOS.Scavenge.standingSquare(npc, ssq) }
        else


            local wo, lsq = groundLog(o.x, o.y, o.z or 0, CHOP_RADIUS, ssq, br.woodSkip, now)
            if not wo then wo, lsq = markedLog(ssq, br.woodSkip, now) end
            if wo and LOS.Take.room(npc, wo:getItem(), "floor") then
                job = { kind = "pickup", worldItem = wo, square = lsq,
                        stand = lsq:isFree(false) and lsq or LOS.Scavenge.standingSquare(npc, lsq) }
            elseif wo then



                if LOS.Tidy and LOS.Tidy.emptyPack(id, npc, br, role, cur, now, ctx) then
                    br.woodUnload = true
                    LOS.log("WOOD npc=%d: a log lies at %d,%d and there is no room on it (carrying %.1f): puts its load away first", id,
                        lsq:getX(), lsq:getY(), npc:getInventoryWeight())
                    return true
                end
                if br.woodSaid ~= NO_ROOM_SAY then
                    LOS.log("WOOD npc=%d: a log lies at %d,%d, no room on it (carrying %.1f) and nothing it can put away now", id,
                        lsq:getX(), lsq:getY(), npc:getInventoryWeight())
                end
                return idle(id, npc, br, now, NO_ROOM_SAY)
            elseif LOS.QTargets and LOS.QTargets.reached("logs", id) then
                -- mod change: the base holds the log target, so no more trees for now
                return idle(id, npc, br, now, "We've got enough logs for now.")
            elseif not Wd.axeOn(npc) then



                local kind, obj, c, bsq, axe = axeSource(npc, sobj, sc, ssq, br.woodAxeNo)
                if not kind then
                    if LOS.need(id, npc, "axe", "an axe") then return false end
                    if not br.woodAxeSaid then
                        br.woodAxeSaid = true
                        return idle(id, npc, br, now, br.woodBadAxe and AXE_SAY or "I need an axe to cut wood.")
                    end
                    return idle(id, npc, br, now, nil)
                end
                LOS.groupWant("axe", nil, false)
                if kind == "member" then
                    job = { kind = "borrow", body = obj, item = axe,
                            stand = LOS.Scavenge.standingSquare(npc, obj:getCurrentSquare()) }
                else
                    job = { kind = "axe", object = obj, container = c, item = axe,
                            stand = LOS.Scavenge.standingSquare(npc, bsq) }
                end
            else

                local tree, tsq, tstand, outOfReach, anyMarked = markedTree(npc, br.woodSkip, now)
                if not tree and anyMarked then
                    LOS.log("WOOD npc=%d: %d marked trees, none it can get to right now", id, outOfReach)
                    return idle(id, npc, br, now, "I can't get to the trees you marked right now.", SKIP_TREE_MS)
                end
                if not tree then tree, tsq, tstand, outOfReach = nearestTree(npc, o.x, o.y, o.z or 0, CHOP_RADIUS, br.woodSkip, now) end
                if not tree then
                    if outOfReach > 0 then
                        LOS.log("WOOD npc=%d: %d trees within %d tiles, none it can get to right now", id, outOfReach, CHOP_RADIUS)
                        return idle(id, npc, br, now, "I can't get to the trees around here.", SKIP_TREE_MS)
                    end
                    return idle(id, npc, br, now, "No more trees around here.")
                end
                job = { kind = "chop", tree = tree, square = tsq, stand = tstand }
            end
        end
        if not job.stand then


            if job.square then
                br.woodSkip[key(job.square)] = now + SKIP_TREE_MS
                LOS.Steps.noReach(npc, br, job.square, now, "nowhere to stand for the wood job (" .. tostring(job.kind) .. ")")
            else
                LOS.log("WOOD npc=%d: nowhere to stand for the wood job (%s)", id, tostring(job.kind))
            end
            return idle(id, npc, br, now, nil, SKIP_MS)
        end
        br.woodJob, br.woodSaid = job, nil
        LOS.log("WOOD npc=%d %s (%d,%d)", id, WHAT[job.kind], job.stand:getX(), job.stand:getY())
    end

    run = { kind = "wood", why = job.kind, plan = job, cleanup = woodEnd }
    if job.kind == "borrow" then
        run.steps = { { move = "watch", stand = job.stand, done = function() return true end, what = "to the member" },
                      { move = "own", tick = borrowIt, what = "the axe" } }
    else
        run.steps = { { move = "use", sq = job.square or job.stand, stand = job.stand, make = MAKE[job.kind], what = WHAT[job.kind] } }
    end
    LOS.Steps.start(npc, br, run, now)
    return runWood(id, npc, br, rec, role, now, ctx, run)
end

return Wd
