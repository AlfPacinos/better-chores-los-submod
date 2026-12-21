-- Better Chores - use boxed supplies when they are needed.
--   * first aid: a wounded survivor opens a carried bandage box, suture needle
--     box or antibiotics box when it has none of the loose item
--   * storage pickup: a bandage box can be taken as the bandage pick
--   * cooking: the cook can open a box of jars (OpenBoxOfJars) in the kitchen
--   * walls and barricades: when short of nails, a survivor opens a carried
--     carton of nails, or opens one from base storage, takes one box of nails
--     and puts the spare boxes back in the storage
--   * value: a box of duct tape or batteries is counted as its contents in
--     the base mod's item value (trade and board pay)

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Needs"
require "LastOnesStanding/LOS_SelfCare"
require "LastOnesStanding/LOS_Kitchen"
require "LastOnesStanding/LOS_Steps"
require "LastOnesStanding/LOS_Scavenge"
require "LastOnesStanding/LOS_Walls"
require "LastOnesStanding/LOS_Barricade"
require "LastOnesStanding/LOSQ_Boxes"
require "LastOnesStanding/LOS_Value"
require "Entity/TimedActions/ISHandcraftAction"
require "TimedActions/ISInventoryTransferAction"

local LOS = LastOnesStanding
local Bx = {}
if LOS.QBoxUse then return LOS.QBoxUse end
LOS.QBoxUse = Bx

local St = LOS.Storage
local S = LOS.SelfCare
local N = LOS.Needs
local Kt = LOS.Kitchen
local Wl = LOS.Walls
local Bc = LOS.Barricade
local Va = LOS.Value
local B = LOS.QBoxes

-- Actions ----------------------------------------------------------------------

local function toHand(npc, it)
    if not it then return nil end
    local inv = npc:getInventory()
    if it:getContainer() == inv then return nil end
    local from = it:getContainer()
    if from then from:Remove(it) end
    inv:AddItem(it)
    return from
end

-- the game won't open it after all: the box goes back where it was
local function putBack(npc, it, from)
    local inv = npc:getInventory()
    if from and it:getContainer() == inv then
        inv:Remove(it)
        from:AddItem(it)
    end
end

local function unpackAction(npc, item, recipe)
    if not (item and recipe) then return nil, "nothing to open" end
    local from = toHand(npc, item)
    local containers = ArrayList.new()
    containers:add(npc:getInventory())
    local logic = HandcraftLogic.new(npc, nil, nil)
    logic:setContainers(containers)
    logic:setRecipeFromContextClick(recipe, item)
    local ok, can = pcall(function() return logic:canPerformCurrentRecipe() end)
    if not (ok and can) then
        putBack(npc, item, from)
        return nil, string.format("%s: the game won't let it be opened", tostring(item:getType()))
    end
    return ISHandcraftAction.FromLogic(logic, 0)
end

local function carriedBox(npc, use)
    local all = N.allOn and N.allOn(npc) or {}
    for _, e in ipairs(all) do
        local info = B.info(e.item)
        if info and info.use == use then return e.item, info end
    end
    return nil
end

-- First aid: open a box when the loose item is missing ------------------------

local function woundNeeds(patient, k)
    local wants = {}
    local bandage, stitch, infect = false, false, false
    local parts = patient:getBodyDamage():getBodyParts()
    for i = 0, parts:size() - 1 do
        local p = parts:get(i)
        if p:isInfectedWound() or p:getWoundInfectionLevel() > 0 then infect = true end
        if p:deepWounded() and not p:stitched() and not p:haveGlass() then stitch = true end
        local hurt = p:bleeding() or p:isCut() or p:scratched() or p:bitten() or p:deepWounded()
            or p:haveBullet() or p:haveGlass() or p:getBurnTime() > 0
            or (p:stitched() and p:getStitchTime() < 40) or p:isInfectedWound()
        if p:bandaged() then
            if p:isBandageDirty() or p:getBandageLife() <= 0 then bandage = true end
        elseif hurt then
            bandage = true
        end
    end
    if bandage and not k.bandage then wants[#wants + 1] = "bandage" end
    if stitch and not k.suture then wants[#wants + 1] = "suture" end
    if infect and not k.antibiotics then wants[#wants + 1] = "antibiotics" end
    return wants
end

local selfNextJob = S and S.nextJob
if selfNextJob and not Bx.selfHooked then
    Bx.selfHooked = true
    S.nextJob = function(npc, patient, quick)
        patient = patient or npc
        if S.playerTreating and S.playerTreating(patient) then
            return selfNextJob(npc, patient, quick)
        end
        local okNeed, need = pcall(S.needOf, patient, npc)
        if okNeed and (need or 0) > 0 and (not quick or need >= 3) then
            local k = S.kit(npc)
            for _, use in ipairs(woundNeeds(patient, k)) do
                local box, info = carriedBox(npc, use)
                if box then
                    local act, why = unpackAction(npc, box, info.recipe)
                    if act then
                        act.LOS_Care = true
                        LOS.log("QOL BOX npc=%s opens %s for %s", tostring(LOS.idOf(npc) or -1),
                            tostring(box:getType()), use)
                        return act, "opens " .. tostring(box:getType()) .. " for " .. use
                    end
                end
            end
        end
        return selfNextJob(npc, patient, quick)
    end
end

-- Storage pickup: a box of bandages can be the bandage pick ------------------

local baseNeeds = St and St.needs
if baseNeeds and not Bx.needsHooked then
    Bx.needsHooked = true
    St.needs = function(npc)
        local out = baseNeeds(npc)
        if not (out and (out.bandages or 0) > 0) then return out end
        local have = 0
        for _, e in ipairs(N.allOn(npc)) do
            local info = B.info(e.item)
            if info and info.use == "bandage" then have = have + info.n end
        end
        if have > 0 then
            out.bandages = out.bandages - have
            if out.bandages <= 0 then out.bandages = nil end
        end
        for _ in pairs(out) do return out end
        return nil
    end
end

local basePicks = St and St.resupplyPicks
if basePicks and not Bx.picksHooked then
    Bx.picksHooked = true
    St.resupplyPicks = function(npc, c, needs)
        local picks = basePicks(npc, c, needs)
        local want = needs and needs.bandages or 0
        if want <= 0 or not c then return picks end
        local have = 0
        for _, it in ipairs(picks) do
            if it.isCanBandage and it:isCanBandage() and not string.find(it:getType(), "Dirty") then
                have = have + 1
            end
        end
        local need = want
        if npc:getBodyDamage():getNumPartsBleeding() <= 0 then
            need = math.min(want, math.max(1, have))
        end
        if have >= need then return picks end
        local room = St.carryRoom(npc)
        for _, p in ipairs(picks) do room = room - p:getUnequippedWeight() end
        local inv = npc:getInventory()
        local items = c:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            local info = B.info(it)
            if info and info.use == "bandage" and it:getUnequippedWeight() <= room and inv:hasRoomFor(npc, it) then
                table.insert(picks, it)
                LOS.log("QOL BOX npc=%s takes %s from the %s as bandages", tostring(LOS.idOf(npc) or -1),
                    tostring(it:getType()), tostring(c:getType()))
                break
            end
        end
        return picks
    end
end

-- Cooking: the cook can open a box of jars ------------------------------------

if Kt and Kt.RECIPES and not Bx.jarsAdded then
    local found = false
    for _, r in ipairs(Kt.RECIPES) do if r.n == "OpenBoxOfJars" then found = true; break end end
    if not found then
        Bx.jarsAdded = true
        table.insert(Kt.RECIPES, 1, { n = "OpenBoxOfJars" })
        print("[LOSQ] cook can open a box of jars")
    end
end

-- Walls and barricades: open a carton of nails and take one box -------------

local function nailsShort(npc, need)
    local inv = npc:getInventory()
    return inv:getItemCount("Base.Nails", true) < (need or 2) and inv:getItemCount("Base.NailsBox", true) == 0
end

local function openNailsCarton(npc, br, tag)
    local box, info = carriedBox(npc, "nails")
    if not box then return false end
    local act = unpackAction(npc, box, info.recipe)
    if not act then return false end
    act.tag = tag == "WALLS" and "walls" or "board"
    if tag == "WALLS" and br then br.wallAction = act end
    ISTimedActionQueue.add(act)
    LOS.log("QOL BOX npc=%s %s opens %s (carton of nails)", tostring(LOS.idOf(npc) or -1),
        tostring(tag), tostring(box:getType()))
    return true
end

local function storageCarton(npc, br)
    local list = St.containers and St.containers() or {}
    local best, bestD = nil, nil
    for _, e in ipairs(list) do
        local sq = e.sq or (e.obj and e.obj.getSquare and e.obj:getSquare()) or nil
        if sq and e.c then
            local items = e.c:getItems()
            for i = 0, items:size() - 1 do
                local it = items:get(i)
                local info = B.info(it)
                if info and info.use == "nails" then
                    local stand = LOS.Scavenge and LOS.Scavenge.standingSquare and LOS.Scavenge.standingSquare(npc, sq) or nil
                    if stand and not (LOS.Steps.resting(br, sq, getTimestampMs())) then
                        local d = IsoUtils.DistanceToSquared(npc:getX(), npc:getY(), sq:getX() + 0.5, sq:getY() + 0.5)
                        if not bestD or d < bestD then
                            best, bestD = { item = it, info = info, obj = e.obj, c = e.c, sq = sq }, d
                        end
                    end
                end
            end
        end
    end
    return best
end

local function spareBoxes(npc)
    local list, kept = {}, false
    for _, e in ipairs(N.allOn(npc)) do
        local it = e.item
        if it:getFullType() == "Base.NailsBox" then
            if kept then list[#list + 1] = it else kept = true end
        end
    end
    return list
end

local function startCartonJob(npc, br, role, now, ctx, e, tag)
    local item = e.item
    local steps = {}
    steps[#steps + 1] = {
        move = "use", sq = e.sq, what = "opens the carton of nails",
        make = function(job, st, who)
            if not e.c:contains(item) then return nil, "the carton is gone" end
            local act, why = unpackAction(who, item, e.info.recipe)
            if act then
                LOS.log("QOL BOX npc=%s %s opens %s (carton of nails)", tostring(LOS.idOf(npc) or -1),
                    tostring(tag), tostring(item:getType()))
            end
            return act, why
        end,
    }
    steps[#steps + 1] = {
        move = "use", sq = e.sq, what = "leaves the spare boxes of nails in the storage",
        skip = function(job, st, who) return #spareBoxes(who) == 0 end,
        make = function(job, st, who)
            local acts = {}
            for _, it in ipairs(spareBoxes(who)) do
                acts[#acts + 1] = ISInventoryTransferAction:new(who, it, it:getContainer(), e.c)
            end
            if #acts == 0 then return nil, "no boxes of nails to put back" end
            LOS.log("QOL BOX npc=%s %s puts %d spare boxes of nails back in the %s",
                tostring(LOS.idOf(npc) or -1), tostring(tag), #acts, tostring(e.c:getType()))
            return acts
        end,
    }
    local job = {
        kind = "nailcarton", why = "opens a carton of nails at the storage", steps = steps,
        cleanup = function(j, who, how, why)
            if how == "failed" then br.nailCartonTryAt = getTimestampMs() + 600000 end
            LOS.log("QOL BOX npc=%s carton job %s%s", tostring(LOS.idOf(npc) or -1), tostring(how),
                why and (" (" .. tostring(why) .. ")") or "")
        end,
    }
    LOS.Steps.start(npc, br, job, now)
    return true
end

local wallStep = Wl and Wl.step
if wallStep and not Bx.wallHooked then
    Bx.wallHooked = true
    Wl.step = function(id, npc, br, rec, role, cur, now, ctx)
        local run = LOS.Steps.current(br, "nailcarton")
        if run then
            local busy = LOS.Steps.step(npc, br, role, now, ctx)
            if busy or br.steps == run then return true end
        end
        if not cur then
            local w = Wl.get and Wl.get() or nil
            if w and w.on and not w.paused and now >= (br.nailCartonTryAt or 0) and nailsShort(npc, 4) then
                if openNailsCarton(npc, br, "WALLS") then return true end
                if not br.steps and not br.wallJob and now >= (br.nailCartonScanAt or 0) then
                    local e = storageCarton(npc, br)
                    if not e then br.nailCartonScanAt = now + 60000 end
                    if e and startCartonJob(npc, br, role, now, ctx, e, "WALLS") then return true end
                end
            end
        end
        return wallStep(id, npc, br, rec, role, cur, now, ctx)
    end
end

local boardStep = Bc and Bc.step
if boardStep and not Bx.boardHooked then
    Bx.boardHooked = true
    Bc.step = function(id, npc, br, rec, role, cur, now, ctx)
        local run = LOS.Steps.current(br, "nailcarton")
        if run then
            local busy = LOS.Steps.step(npc, br, role, now, ctx)
            if busy or br.steps == run then return true end
        end
        if not cur then
            if now >= (br.nailCartonTryAt or 0) and nailsShort(npc, 2) then
                if openNailsCarton(npc, br, "BOARD") then return true end
                if not br.steps and not br.boardJob and now >= (br.nailCartonScanAt or 0) then
                    local e = storageCarton(npc, br)
                    if not e then br.nailCartonScanAt = now + 60000 end
                    if e and startCartonJob(npc, br, role, now, ctx, e, "BOARD") then return true end
                end
            end
        end
        return boardStep(id, npc, br, rec, role, cur, now, ctx)
    end
end

-- Value: count the contents of boxes of duct tape and batteries ---------------

local baseValue = Va and Va.base
if baseValue and not Bx.valueHooked then
    Bx.valueHooked = true
    Va.base = function(it)
        local v = baseValue(it)
        local info = B.info(it)
        if info and (info.use == "ducttape" or info.use == "battery") then
            return (v or 0) * info.n
        end
        return v
    end
end

print("[LOSQ] box use hooks loaded")
return Bx
