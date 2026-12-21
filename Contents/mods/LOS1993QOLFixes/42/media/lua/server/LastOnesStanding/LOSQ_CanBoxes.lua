-- Better Chores - boxes of cans count as food.
-- Survivors open a box into cans when the box is needed:
--   * eating: a hungry survivor with a box opens it, then opens and eats a can
--   * storage pickup: a box can be taken as the food pick
--   * cooking: the cook opens a box and one can when the kitchen has no other plan
-- Food stock counting is in LOSQ_Supplies.lua; tidy food priority is in LOSQ_TidyHooks.lua.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Needs"
require "LastOnesStanding/LOS_Steps"
require "LastOnesStanding/LOS_Objectives"
require "LastOnesStanding/LOS_Cook"
require "LastOnesStanding/LOSQ_Cans"
require "Entity/TimedActions/ISHandcraftAction"
require "TimedActions/ISEatFoodAction"

local LOS = LastOnesStanding
local B = {}
if LOS.QCanBoxes then return LOS.QCanBoxes end
LOS.QCanBoxes = B
local C = LOS.QCans
local N = LOS.Needs
local St = LOS.Storage
local Ck = LOS.Cook
local NOTHING = "There's nothing here that needs cooking."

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

-- the game won't do it after all: what was taken goes back where it was
local function putBack(npc, moved)
    local inv = npc:getInventory()
    for _, m in ipairs(moved) do
        if m.from and m.it:getContainer() == inv then
            inv:Remove(m.it)
            m.from:AddItem(m.it)
        end
    end
end

local function craftAction(npc, item, recipe, tools, surface, care)
    if not (item and recipe) then return nil, "nothing to use" end
    local moved = { { it = item, from = toHand(npc, item) } }
    for _, t in ipairs(tools or {}) do moved[#moved + 1] = { it = t, from = toHand(npc, t) } end
    local containers = ArrayList.new()
    containers:add(npc:getInventory())
    local logic = HandcraftLogic.new(npc, nil, nil)
    if surface then logic:setIsoObject(surface) end
    logic:setContainers(containers)
    logic:setRecipeFromContextClick(recipe, item)
    local ok, can = pcall(function() return logic:canPerformCurrentRecipe() end)
    if not (ok and can) then
        putBack(npc, moved)
        return nil, string.format("%s: the game won't let it be opened", tostring(item:getType()))
    end
    local action = ISHandcraftAction.FromLogic(logic, 0)
    if care then action.LOS_Care = true end
    return action
end

local function openCanAction(npc, can, surface, care)
    local all = N.allOn(npc)
    local script = can:getScriptItem()
    local r, tools = C.opener(script, all)
    if not r then return nil, "needs a can opener or a sharp knife" end
    if r:isAnySurfaceCraft() then
        if not surface then
            local spot = N.surface and N.surface(npc) or nil
            surface = spot and spot.obj or nil
        end
        if not surface then return nil, "needs a table or a counter" end
    end
    return craftAction(npc, can, r, tools, surface, care)
end
B.openCanAction = openCanAction

-- Eating and drinking ---------------------------------------------------------

local function readyDrink(it)
    if not instanceof(it, "Food") then return false end
    local si = it.getScriptItem and it:getScriptItem() or nil
    if not C.drinkReady(si) then return false end
    if N.foodProblem and N.foodProblem(it) ~= nil then return false end
    return true
end

local function drinkItemAction(npc, it, thirst)
    local si = it:getScriptItem()
    local t = math.max(0.01, C.thirst(si))
    local part = math.min(1, (thirst + 0.05) / t)
    toHand(npc, it)
    return ISEatFoodAction:new(npc, it, part)
end

local function drinkFromCarried(npc, all, thirst)
    local id = LOS.idOf(npc) or -1
    for _, e in ipairs(all) do
        if readyDrink(e.item) then
            return drinkItemAction(npc, e.item, thirst),
                string.format("drinks %s (thirst %.2f)", tostring(e.item:getType()), thirst)
        end
    end
    local box, info = C.boxIn(npc, all, "drink")
    if box then
        local act, why = craftAction(npc, box.item, info.recipe, {}, nil, true)
        if act then
            LOS.log("QOL CANS npc=%s opens %s for a drink", tostring(id), tostring(box.item:getType()))
            return act, string.format("opens %s for a drink", tostring(box.item:getType()))
        end
        return nil, why
    end
    for _, e in ipairs(all) do
        local it = e.item
        if instanceof(it, "Food") then
            local si = it.getScriptItem and it:getScriptItem() or nil
            if C.isDrink(si) and not C.drinkReady(si) and not readyDrink(it) then
                local act, why = openCanAction(npc, it, nil, true)
                if act then
                    LOS.log("QOL CANS npc=%s opens %s for a drink", tostring(id), tostring(it:getType()))
                    return act, string.format("opens %s for a drink", tostring(it:getType()))
                end
            end
        end
    end
    return nil
end

local baseNextJob = N.nextJob
if baseNextJob and not B.nextJobHooked then
    B.nextJobHooked = true
    N.nextJob = function(npc)
        local action, what = baseNextJob(npc)
        if action then return action, what end
        local st = npc:getStats()
        local hunger, thirst = st:get(CharacterStat.HUNGER), st:get(CharacterStat.THIRST)
        local all = N.allOn(npc)
        if thirst >= 0.08 then
            local act, why = drinkFromCarried(npc, all, thirst)
            if act then return act, why end
        end
        if hunger <= 0.25 then return nil end
        local e, info = C.boxIn(npc, all, "food")
        if not e then return nil end
        local act, why = craftAction(npc, e.item, info.recipe, {}, nil, true)
        if act then
            LOS.log("QOL CANS npc=%s opens %s for a can", tostring(LOS.idOf(npc) or -1), tostring(e.item:getType()))
            return act, string.format("opens %s for a can", tostring(e.item:getType()))
        end
        return nil, why
    end
end

-- Carrying and counting a box of drinks as water ----------------------------

local baseCarries = N.carries
if baseCarries and not B.carriesHooked then
    B.carriesHooked = true
    N.carries = function(npc, what)
        if baseCarries(npc, what) then return true end
        if what ~= "water" then return false end
        local all = N.allOn(npc)
        if C.boxIn(npc, all, "drink") then return true end
        for _, e in ipairs(all) do
            if readyDrink(e.item) then return true end
        end
        return false
    end
end

local baseCount = N.count
if baseCount and not B.countHooked then
    B.countHooked = true
    N.count = function(npc, what)
        local n = baseCount(npc, what)
        if what ~= "water" then return n end
        local all = N.allOn(npc)
        for _, e in ipairs(all) do
            local info = C.info(e.item)
            if (info and C.drink(e.item, all, npc)) or readyDrink(e.item) then n = n + 1 end
        end
        return n
    end
end

local baseIsMeal = N.isMeal
if baseIsMeal and not B.isMealHooked then
    B.isMealHooked = true
    N.isMeal = function(it, all, npc)
        if baseIsMeal(it, all, npc) then return true end
        if C.info(it) then return C.meal(it, all, npc) end
        return false
    end
end

-- Storage pickup: a box of cans can be the food pick ---------------------------
-- (the picks list can hold the opener picked in the same trip)

local basePicks = St.resupplyPicks
if basePicks and not B.picksHooked then
    B.picksHooked = true
    St.resupplyPicks = function(npc, c, needs)
        local picks = basePicks(npc, c, needs)
        local want = needs and needs.food or 0
        if want <= 0 and (not needs or (needs.water or 0) <= 0) then return picks end
        local all = N.allOn(npc)
        for _, it in ipairs(picks) do all[#all + 1] = { item = it } end
        local have = 0
        for _, it in ipairs(picks) do
            if instanceof(it, "Food") and N.isMeal(it, all, npc) then have = have + 1 end
        end
        local wantW = needs.water or 0
        local haveW = 0
        if wantW > 0 then
            for _, it in ipairs(picks) do
                if N.waterProblem(it) == nil or readyDrink(it) then haveW = haveW + 1 end
            end
        end
        if have >= want and haveW >= wantW then return picks end
        if c:getItems():size() == 0 then return picks end
        local room = St.carryRoom(npc)
        local pickedW = 0
        for _, p in ipairs(picks) do pickedW = pickedW + p:getUnequippedWeight() end
        room = room - pickedW
        local inv = npc:getInventory()
        for i = 0, c:getItems():size() - 1 do
            local it = c:getItems():get(i)
            local info = C.info(it)
            if info then
                local wantFood = have < want and C.meal(it, all, npc)
                local wantDrink = haveW < wantW and C.drink(it, all, npc)
                if (wantFood or wantDrink) and it:getUnequippedWeight() <= room and inv:hasRoomFor(npc, it) then
                    table.insert(picks, it)
                    if wantFood then have = have + 1 end
                    if wantDrink then haveW = haveW + 1 end
                    LOS.log("QOL CANS npc=%s takes %s from the %s as %s", tostring(LOS.idOf(npc) or -1),
                        tostring(it:getType()), tostring(c:getType()), wantFood and "food" or "drink")
                    if have >= want and haveW >= wantW then break end
                end
            end
        end
        return picks
    end
end

-- Cooking ----------------------------------------------------------------------

-- Whether a can (or what it opens into) is something the cook cooks with: the
-- cook's own raw() test in LOS_Cook, on an item of that type. Cached per type.
local cookCache = {}
local function cookable(script)
    if not (script and script.getFullName) then return false end
    local ft = script:getFullName()
    if cookCache[ft] ~= nil then return cookCache[ft] end
    local good = false
    pcall(function()
        local list = { script }
        local A = LOS.Ammo
        if A and A.recipesOpening and A.recipeMakes then
            for _, r in ipairs(A.recipesOpening(script)) do
                for _, o in ipairs(A.recipeMakes(r, script) or {}) do list[#list + 1] = o.item end
            end
        end
        for _, s in ipairs(list) do
            local it = s and s.getFullName and instanceItem(s:getFullName()) or nil
            if it and instanceof(it, "Food") and it:isCookable() and not it:isCooked() and not it:isBurnt() then
                good = true
                break
            end
        end
    end)
    cookCache[ft] = good
    return good
end

-- A box of cans the cook opens: one of its cans is cooking material.
local function forCook(it, all, npc)
    local info = C.info(it)
    if not (info and C.meal(it, all, npc)) then return nil end
    for _, o in ipairs(info.outputs) do
        if o.food and cookable(o.script) then return info end
    end
    return nil
end

local function boxesHere(npc, br, now)
    local all = N.allOn(npc)
    for _, e in ipairs(all) do
        local info = forCook(e.item, all, npc)
        if info then return { carried = true, item = e.item, info = info, sq = npc:getSquare() } end
    end
    local seen, list = {}, {}
    local function add(obj, c, sq)
        if obj and c and sq and not seen[c] and not St.cooksIn(c) and not (br and LOS.Steps.resting(br, sq, now)) then
            seen[c] = true
            list[#list + 1] = { obj = obj, c = c, sq = sq }
        end
    end
    local x, y = npc:getX(), npc:getY()
    for _, k in ipairs({ "dryfood", "freshfood", "usefirst", "cooking" }) do
        local o, c, sq = St.targetFor(k, x, y)
        add(o, c, sq)
    end
    if St.mains then
        for _, e2 in ipairs(St.mains(x, y)) do add(e2.obj, e2.c, e2.sq) end
    end
    if St.containers then
        for _, e2 in ipairs(St.containers()) do add(e2.obj, e2.c, e2.sq) end
    end
    if LOS.MatAsk and LOS.MatAsk.baseContainers then
        for _, e2 in ipairs(LOS.MatAsk.baseContainers()) do add(e2.obj, e2.c, e2.sq) end
    end
    for _, e2 in ipairs(list) do
        local items = e2.c:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            local info = forCook(it, all, npc)
            if info then
                return { item = it, info = info, obj = e2.obj, c = e2.c, sq = e2.sq }
            end
        end
    end
    return nil
end

local function openPlan(info, all, npc)
    for _, o in ipairs(info.outputs) do
        local r, tools = nil, nil
        if cookable(o.script) then r, tools = C.opener(o.script, all) end
        if r then
            local surface = nil
            if r:isAnySurfaceCraft() then
                local spot = N.surface and N.surface(npc) or nil
                surface = spot and spot.obj or nil
                if not surface then r = nil end
            end
            if r then
                return { script = o.script, recipe = r, tools = tools, surface = surface }
            end
        end
    end
    return nil
end

local function startBoxJob(c)
    local id, npc, br, rec, role, now, ctx = c.id, c.npc, c.br, c.rec, c.role, c.now, c.ctx
    if id == nil then return false end
    if br.cookJob or br.steps then return false end
    if br.cookSaid ~= NOTHING then return false end
    if now < (br.cookCansTryAt or 0) then return false end
    local box = boxesHere(npc, br, now)
    if not box then
        -- a full base scan: not again every tick
        br.cookCansTryAt = now + 60000
        return false
    end
    local all = N.allOn(npc)
    local plan = openPlan(box.info, all, npc)
    if not plan then
        br.cookCansTryAt = now + 60000
        return false
    end
    local steps = {}
    if not box.carried then
        steps[#steps + 1] = {
            move = "fetch", obj = box.obj, c = box.c, sq = box.sq, what = "the box of cans",
            items = function(job, st, who)
                if box.c:contains(box.item) then return { box.item } end
                return {}
            end,
        }
    end
    local placeSq = box.carried and npc:getSquare() or box.sq
    local placeObj = box.carried and nil or box.obj
    steps[#steps + 1] = {
        move = "use", obj = placeObj, sq = placeSq, what = "the box of cans",
        make = function(job, st, who)
            if not who:getInventory():containsRecursive(box.item) then return nil, "the box is gone" end
            local act, why = craftAction(who, box.item, box.info.recipe, {})
            if act then LOS.log("QOL CANS npc=%d opens %s in the kitchen", id, tostring(box.item:getType())) end
            return act, why
        end,
    }
    local canSq, canObj = placeSq, placeObj
    if plan.surface then canObj = plan.surface; canSq = plan.surface:getSquare() end
    steps[#steps + 1] = {
        move = "use", obj = canObj, sq = canSq, what = "a can",
        make = function(job, st, who)
            local can = nil
            local items = who:getInventory():getItems()
            for i = 0, items:size() - 1 do
                local it = items:get(i)
                if it:getFullType() == plan.script:getFullName() then can = it; break end
            end
            if not can then return nil, "no can came out of the box" end
            local act, why = openCanAction(who, can, plan.surface, false)
            if act then LOS.log("QOL CANS npc=%d opens %s in the kitchen", id, tostring(can:getType())) end
            return act, why
        end,
    }
    local job = {
        kind = "cookbox", why = "opens a box of cans for the kitchen", steps = steps,
        cleanup = function(j, who, how, why)
            br.cookCans = nil
            br.cookCansTryAt = getTimestampMs() + 600000
            if how == "done" then br.cookIdleUntil = 0; br.cookSaid = nil end
            LOS.log("QOL CANS npc=%s box job %s%s", tostring(id), tostring(how), why and (" (" .. tostring(why) .. ")") or "")
        end,
    }
    br.cookCans = job
    LOS.Steps.start(npc, br, job, now)
    return true
end

local function boxStep(c)
    local id, npc, br, rec, role, cur, now, ctx = c.id, c.npc, c.br, c.rec, c.role, c.cur, c.now, c.ctx
    if not br.cookCans then return nil end
    local run = LOS.Steps.current(br, "cookbox")
    if not run then
        br.cookCans = nil
        return nil
    end
    local ok, err = pcall(LOS.Steps.step, npc, br, role, now, ctx)
    if not ok then
        LOS.log("QOL CANS npc=%s box job error: %s", tostring(id), tostring(err))
        LOS.Steps.drop(npc, br, "error")
        br.cookCans = nil
        return false
    end
    return true
end

local cookStep = Ck.step
if cookStep and not B.cookHooked then
    B.cookHooked = true
    Ck.step = function(id, npc, br, rec, role, cur, now, ctx)
        local c = { id = id, npc = npc, br = br, rec = rec, role = role, cur = cur, now = now, ctx = ctx }
        local busy = boxStep(c)
        if busy ~= nil then return busy end
        local r = cookStep(id, npc, br, rec, role, cur, now, ctx)
        if r then return r end
        if startBoxJob(c) then
            local b = boxStep(c)
            return b ~= nil and b or true
        end
        return r
    end
end

local selfStep = Ck.selfStep
if selfStep and not B.selfHooked then
    B.selfHooked = true
    Ck.selfStep = function(c, ctx)
        if ctx then c.ctx = ctx end
        local busy = boxStep(c)
        if busy ~= nil then return busy end
        local r = selfStep(c, ctx)
        if r then return r end
        if startBoxJob(c) then
            local b = boxStep(c)
            return b ~= nil and b or true
        end
        return r
    end
end

print("[LOSQ] can box hooks loaded")
return B
