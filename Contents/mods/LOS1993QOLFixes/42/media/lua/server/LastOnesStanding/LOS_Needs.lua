
















require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Sleep"
require "TimedActions/ISEatFoodAction"
require "TimedActions/ISDrinkFluidAction"
require "Entity/TimedActions/ISHandcraftAction"

local LOS = LastOnesStanding
local N = {}
LOS.Needs = N

local HUNGRY = 0.25
local THIRSTY = 0.08
local AUTO_DRINK_LITRES = 2.0
local MAX_DEPTH = 3
local WHY_LOG_MS = 60000











local packRecipes = {}
local function readyToEat(script)
    return script:isItemType(ItemType.FOOD) and not script:isCantEat() and script:getHungerChange() < 0
        and not script:isDangerousUncooked()
end
local function packOpeners(it)
    local ft = it:getFullType()
    local known = packRecipes[ft]
    if known ~= nil then return known end
    local list = {}
    local script = it:getScriptItem()
    for _, r in ipairs(LOS.Ammo.recipesOpening(script)) do
        for _, x in ipairs(LOS.Ammo.recipeMakes(r, script)) do
            if readyToEat(x.item) then
                list[#list + 1] = r:getName()
                break
            end
        end
    end
    packRecipes[ft] = #list > 0 and list or false
    return packRecipes[ft]
end

local function foodProblem(it)
    if not instanceof(it, "Food") then return "not food" end
    local si = it:getScriptItem()
    if si and si:isCantEat() then return (it:getOpeningRecipe() or packOpeners(it)) and "sealed" or "can't be eaten" end
    if it:getHungChange() >= 0 then return "doesn't fill" end
    if it:isRotten() then return "rotten" end
    if it:isFrozen() then return "frozen" end
    if it:isPoison() then return "poisoned" end
    if it:isbDangerousUncooked() and not it:isCooked() then return "needs cooking" end
    local req = it:getRequireInHandOrInventory()
    if req and req:size() > 0 then return "needs a tool to open" end
    return nil
end

N.foodProblem = foodProblem






local TRIVIAL = 0.03
local LITTLE_KINDS = { Tea = true, Coffee = true, Sugar = true }
local function trivial(it)
    if -it:getHungChange() < TRIVIAL or it:isSpice() then return true end
    local ft = it.getFoodType and it:getFoodType() or nil
    return ft ~= nil and LITTLE_KINDS[ft] == true
end
N.trivial = trivial



local function rawDaysLeft(it)
    local most = it:getOffAgeMax()
    if not most or most <= 0 or most >= 1000000 then return 1000000 end
    return math.max(0, most - it:getAge())
end
N.rawDaysLeft = rawDaysLeft

-- mod change: what to eat first. Rats, mice and bugs are "vermin": the last
-- resort, not food while there's anything else. Cooked meals come first.
local VERMIN_PARTS = { "deadrat", "deadmouse", "worm", "cockroach", "maggot", "grasshopper", "cricket", "termite",
                       "caterpillar", "ratskinned", "mouseskinned" }
local function isVermin(it)
    if not (it and instanceof(it, "Food")) then return false end
    local t = string.lower(tostring(it:getType()))
    if string.sub(t, 1, 3) == "rat" or string.sub(t, 1, 5) == "mouse" or string.sub(t, 1, 4) == "mice" then return true end
    for _, p in ipairs(VERMIN_PARTS) do
        if string.find(t, p, 1, true) then return true end
    end
    return false
end
N.isVermin = isVermin

local function isCookedMeal(it)
    if not (it and instanceof(it, "Food")) or isVermin(it) then return false end
    if it:isCooked() then return true end
    return it.haveExtraItems ~= nil and it:haveExtraItems() == true
end
N.isCookedMeal = isCookedMeal

-- Order to eat in (lowest first): cooked meals, then whatever spoils soonest, vermin last.
local COOKED_FIRST, VERMIN_LAST = 100000, 10000000
local function daysLeft(it)
    local d = rawDaysLeft(it)
    if isVermin(it) then return d + VERMIN_LAST end
    if isCookedMeal(it) then return math.min(d, 1000000) - COOKED_FIRST end
    return d
end
N.daysLeft = daysLeft

-- Real food: not vermin, edible now (or a sealed can or pack), more than a pinch.
local function realFood(it)
    if not instanceof(it, "Food") or isVermin(it) then return false end
    local p = foodProblem(it)
    return (p == nil and not trivial(it)) or p == "sealed"
end
N.realFood = realFood

-- Is there real food in the base? (the group's storage and every container in it; cached a minute)
local otherAt, otherHas = 0, false
function N.otherFood()
    local now = getTimestampMs()
    if now < otherAt then return otherHas end
    otherAt, otherHas = now + 60000, false
    local St = LOS.Storage
    local lists = {}
    if St and St.containers then lists[#lists + 1] = St.containers() end
    if LOS.MatAsk and LOS.MatAsk.baseContainers then lists[#lists + 1] = LOS.MatAsk.baseContainers() end
    for _, list in ipairs(lists) do
        for _, e in ipairs(list) do
            if e.c and e.c:getFirstEvalRecurse(realFood) then
                otherHas = true
                return true
            end
        end
    end
    return false
end

-- Should vermin be left alone? Yes while there's real food on it, or in the base
-- when it's at the base (or when no one in particular is asking).
local function avoidVermin(npc, all)
    for _, e in ipairs(all or {}) do
        if realFood(e.item) then return true end
    end
    local St = LOS.Storage
    if npc and not (St and St.inBase and St.inBase(npc:getX(), npc:getY())) then return false end
    return N.otherFood()
end
N.avoidVermin = avoidVermin

local function waterProblem(it)
    local fc = it:getFluidContainer()
    if not fc then return "not a container" end
    if fc:isEmpty() then return "empty" end
    if fc:isPoisonous() then return "poisonous" end
    if fc:isTainted() then return "tainted" end
    if fc:getProperties():getThirstChange() >= 0 then return "doesn't quench" end
    return nil
end
N.waterProblem = waterProblem


local function everything(container, out, depth)
    local items = container:getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        table.insert(out, { item = it, from = container })
        if depth < MAX_DEPTH and instanceof(it, "InventoryContainer") then
            everything(it:getItemContainer(), out, depth + 1)
        end
    end
    return out
end


function N.readyFood(npc)
    for _, e in ipairs(everything(npc:getInventory(), {}, 0)) do
        if not foodProblem(e.item) and not trivial(e.item) then return true end
    end
    return false
end


local function toHand(npc, entry)
    local inv = npc:getInventory()
    if entry.from ~= inv then
        entry.from:Remove(entry.item)
        inv:AddItem(entry.item)
    end
    return entry.item
end

local lastWhy = {}
local function logWhyNot(npc, what, level, notes)
    local id = LOS.idOf(npc) or 0
    local key = id .. what
    local now = getTimestampMs()
    if lastWhy[key] and now - lastWhy[key] < WHY_LOG_MS then return end
    lastWhy[key] = now
    LOS.log("CARE npc=%s %s (%.2f) but nothing to use: %s", tostring(id), what, level,
        #notes > 0 and table.concat(notes, ", ") or (what == "hungry" and "no food on it" or "no water on it"))
end











local CAN_TRY_MS = 60000
local canTriedAt = {}
local KNIFE_RECIPE = "OpenCannedFoodWithKnifeOrSharpStoneFlake"
local CAN_RECIPES = { OpenCannedFood = true, OpenCannedFood2 = true }
local SURFACE_NEAR = 1.6
local SURFACE_REACH = 12
local SURFACE_KEEP_MS = 5000
local CAN_HUNGER = 0.2
local function carries(all, tag)
    for _, e in ipairs(all) do
        if e.item.hasTag and e.item:hasTag(tag) and not (e.item.isBroken and e.item:isBroken())
                and not (tag == ItemTag.SHARP_KNIFE and e.item.isDull and e.item:isDull()) then
            return e
        end
    end
    return nil
end








local function openKey(name, tool) return name .. "/" .. (tool and tool.item:getType() or "") end
local function refused(it, name, tool)
    local no = it:getModData().LOS_NoOpen
    return no ~= nil and no[openKey(name, tool)] == true
end
local function noOpen(it, name, tool)
    local md = it:getModData()
    md.LOS_NoOpen = md.LOS_NoOpen or {}
    md.LOS_NoOpen[openKey(name, tool)] = true
end


local function onSurface(name)
    local r = name and getScriptManager():getCraftRecipe(name)
    return r ~= nil and r:isAnySurfaceCraft() == true
end



local surfaceSeen = {}
function N.surface(npc)
    local sq = npc:getSquare()
    if not sq then return nil end
    local id = LOS.idOf(npc) or 0
    local now = getTimestampMs()
    local key = sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()
    local seen = surfaceSeen[id]
    if seen and seen.key == key and now - seen.at < SURFACE_KEEP_MS then return seen.spot or nil end
    local br = LOS.Brain and LOS.Brain.state and LOS.Brain.state[id]
    local spot = LOS.Kitchen.counter(npc, sq, SURFACE_REACH, function(s) return br ~= nil and LOS.Steps.resting(br, s, now) end)
    surfaceSeen[id] = { at = now, key = key, spot = spot or false }
    return spot
end







local function keptFor(all, recipe)
    local found, used = {}, {}
    local inputs = recipe:getInputs()
    for i = 0, inputs:size() - 1 do
        local s = inputs:get(i)
        if s:getResourceType() == ResourceType.Item and (s:isKeep() or s:isTool()) then
            local e = nil
            for _, x in ipairs(all) do
                local si = not used[x] and x.item.getScriptItem and x.item:getScriptItem()
                if si and s:containsItem(si) then
                    e = x
                    break
                end
            end
            if not e then return nil end
            used[e] = true
            found[#found + 1] = e
        end
    end
    return found
end



function N.openerFor(all, it)
    local r = it.getOpeningRecipe and it:getOpeningRecipe() or nil
    if not r then
        local packs = packOpeners(it)
        if not packs then return nil, nil, "no way to open it" end
        local sm = getScriptManager()
        local no = false
        for _, name in ipairs(packs) do
            local rec = sm:getCraftRecipe(name)
            local kept = rec and keptFor(all, rec)
            if kept and refused(it, name, kept[1]) then
                no = true
            elseif kept then
                return name, kept[1], nil, kept
            end
        end
        return nil, nil, no and "the game wouldn't let it be opened with what they carry" or "needs a tool to open it"
    end
    if CAN_RECIPES[r] then
        if r == "OpenCannedFood2" then
            if refused(it, r, nil) then return nil, nil, "the game wouldn't let it be opened" end
            return r, nil
        end
        local no = false
        local tool = carries(all, ItemTag.CAN_OPENER)
        if tool and refused(it, r, tool) then no = true elseif tool then return r, tool end
        tool = carries(all, ItemTag.SHARP_KNIFE)
        local kr = tool and getScriptManager():getCraftRecipe(KNIFE_RECIPE)
        if kr and kr:canUseItem(it:getFullType()) then
            if refused(it, KNIFE_RECIPE, tool) then no = true else return KNIFE_RECIPE, tool end
        end
        return nil, nil, no and "the game wouldn't let it be opened with what they carry" or "needs a can opener or a sharp knife"
    end
    local rec = getScriptManager():getCraftRecipe(r)
    if not (rec and rec:canUseItem(it:getFullType())) then return nil, nil, "no way to open it" end
    local tool = carries(all, ItemTag.CAN_OPENER) or carries(all, ItemTag.SHARP_KNIFE)
    if refused(it, r, tool) then return nil, nil, "the game wouldn't let it be opened with what they carry" end
    return r, tool
end




function N.isMeal(it, all, npc)
    -- mod change: vermin aren't a meal while there's real food about
    if isVermin(it) and avoidVermin(npc, all) then return false end
    local problem = foodProblem(it)
    if not problem then return not trivial(it) end
    if problem ~= "sealed" then return false end
    local name = N.openerFor(all, it)
    if not name then return false end
    if npc and onSurface(name) then return N.surface(npc) ~= nil end
    return true
end



local function canAction(npc, all, can, hunger, surface)
    local name, tool, no, kept = N.openerFor(all, can.item)
    if not name then return nil, string.format("%s %s", can.item:getType(), no) end
    local recipe = getScriptManager():getCraftRecipe(name)
    if not recipe then return nil, string.format("no recipe %s", name), true end
    toHand(npc, can)
    for _, e in ipairs(kept or { tool }) do toHand(npc, e) end
    local containers = ArrayList.new()
    containers:add(npc:getInventory())
    local logic = HandcraftLogic.new(npc, nil, nil)
    if surface then logic:setIsoObject(surface) end
    logic:setContainers(containers)
    logic:setRecipeFromContextClick(recipe, can.item)

    if (kept and not recipe:OnTestItem(can.item, npc)) or not logic:canPerformCurrentRecipe() then
        return nil, string.format("%s: the game won't let it be opened (%s%s%s)", can.item:getType(), name,
            tool and (", the " .. tool.item:getType()) or "", surface and ", at the surface" or ""), true
    end


    if kept then
        local action = ISHandcraftAction.FromLogic(logic, 0)
        action.LOS_Care = true
        return action, string.format("open %s to eat from it (%s%s%s)", can.item:getType(), name,
            tool and (", with its " .. tool.item:getType()) or "", surface and ", on a surface" or "")
    end
    local pct = math.floor(math.max(25, math.min(100, 100 * (hunger + 0.05) / CAN_HUNGER)))
    local action = ISHandcraftAction.FromLogic(logic, pct)
    action.LOS_Care = true
    return action, string.format("open %s and eat %d%% of it (%s%s%s)", can.item:getType(), pct, name,
        tool and (", with its " .. tool.item:getType()) or "", surface and ", on a surface" or "")
end



local function gameSaidNo(npc, all, can, spot, why)
    if spot then
        local id = LOS.idOf(npc) or 0
        local br = LOS.Brain and LOS.Brain.state and LOS.Brain.state[id]
        if br then LOS.Steps.noReach(npc, br, spot.sq, getTimestampMs(), why) end
        surfaceSeen[id] = nil
        return
    end
    local name, tool = N.openerFor(all, can.item)
    if name then noOpen(can.item, name, tool) end
end



local function canJob(item, spot)
    return { kind = "can", why = string.format("a table or a counter to open %s on", item:getType()), item = item,
        check = function(job, npc)
            if not npc:getInventory():containsRecursive(job.item) then return "what was to be opened is gone" end
            return nil
        end,
        steps = { { move = "use", obj = spot.obj, sq = spot.sq, what = "a table or a counter",
            make = function(job, step, npc)
                local all = everything(npc:getInventory(), {}, 0)
                local can = nil
                for _, e in ipairs(all) do
                    if e.item == job.item then can = e break end
                end
                if not can then return nil, "what was to be opened is gone" end
                local action, what, no = canAction(npc, all, can, npc:getStats():get(CharacterStat.HUNGER), step.obj)
                if not action and no then gameSaidNo(npc, all, can, { sq = step.sq }, what) end
                if action then LOS.log("CARE npc=%s %s", tostring(LOS.idOf(npc) or 0), what) end
                return action, what
            end } } }
end

local function openCan(npc, all, hunger)
    local id = LOS.idOf(npc) or 0
    local now = getTimestampMs()
    if canTriedAt[id] and now - canTriedAt[id] < CAN_TRY_MS then return nil end

    local can, bestDays, why = nil, nil, nil
    for _, e in ipairs(all) do
        if instanceof(e.item, "Food") and foodProblem(e.item) == "sealed" and not e.item:isRotten() then
            local name, _, no = N.openerFor(all, e.item)
            if name and onSurface(name) and not N.surface(npc) then
                name, no = nil, string.format("needs a table or a counter to work on, and there is none within %d tiles", SURFACE_REACH)
            end
            if name then
                local d = daysLeft(e.item)
                if not bestDays or d < bestDays then can, bestDays = e, d end
            else
                why = why or string.format("%s %s", e.item:getType(), no)
            end
        end
    end
    if not can then return nil, why end
    canTriedAt[id] = now
    local name = N.openerFor(all, can.item)
    local spot = onSurface(name) and N.surface(npc) or nil
    if spot and IsoUtils.DistanceTo(npc:getX(), npc:getY(), spot.sq:getX() + 0.5, spot.sq:getY() + 0.5) > SURFACE_NEAR then
        return canJob(can.item, spot), string.format("to a surface at %d,%d to open %s on (%s)", spot.sq:getX(), spot.sq:getY(),
            can.item:getType(), name)
    end
    local action, what, no = canAction(npc, all, can, hunger, spot and spot.obj or nil)
    if not action and no then gameSaidNo(npc, all, can, spot, what) end
    return action, what
end



function N.nextJob(npc)
    local st = npc:getStats()
    local hunger, thirst = st:get(CharacterStat.HUNGER), st:get(CharacterStat.THIRST)


    if thirst < THIRSTY and hunger <= HUNGRY then return nil end
    local all = everything(npc:getInventory(), {}, 0)

    -- mod change: with a working tap within reach, they go and drink there instead
    -- of using up a bottle they carry (LOS_Water sends them to the tap)
    local tapFirst = thirst < 0.84 and LOS.Water and LOS.Water.tapCached and LOS.Water.tapCached(npc)
    if thirst >= THIRSTY and not tapFirst then
        local notes = {}
        for _, e in ipairs(all) do
            local problem = waterProblem(e.item)
            if not problem then
                local it = toHand(npc, e)
                local amount = it:getFluidContainer():getAmount()
                local part = amount > 0 and math.min(1, thirst * AUTO_DRINK_LITRES / amount) or 1
                return ISDrinkFluidAction:new(npc, it, part),
                    string.format("drink %s (thirst %.2f, %.2f of %.2f l)", it:getType(), thirst, amount * part, amount)
            elseif problem ~= "not a container" then
                table.insert(notes, e.item:getType() .. " " .. problem)
            end
        end
        logWhyNot(npc, "thirsty", thirst, notes)
    end

    if hunger > HUNGRY then



        local best, bestDays, bestH, pinch = nil, nil, nil, nil
        local notes = {}
        -- mod change: cooked meals first, then what spoils soonest (daysLeft orders it);
        -- vermin are left alone while there's real food on it or in the base
        local noVermin = avoidVermin(npc, all)
        local skippedVermin = {}
        for _, e in ipairs(all) do
            local problem = foodProblem(e.item)
            if not problem and noVermin and isVermin(e.item) then
                problem = "vermin (there's real food)"
                skippedVermin[#skippedVermin + 1] = e.item:getType()
            end
            if not problem then
                local h = -e.item:getHungChange()
                if trivial(e.item) then
                    pinch = pinch or e
                else
                    local d = daysLeft(e.item)
                    if not best or d < bestDays - 0.5 or (math.abs(d - bestDays) <= 0.5 and h < bestH) then best, bestDays, bestH = e, d, h end
                end
            elseif problem ~= "not food" and problem ~= "sealed" then
                table.insert(notes, e.item:getType() .. " " .. problem)
            end
        end
        if not best then
            local job, what = openCan(npc, all, hunger)
            if job then return job, what end
            if what then table.insert(notes, what) end
            best = pinch
        end
        if best then
            -- QOL log: what it eats and why that one
            local b = best.item
            local why = isVermin(b) and "VERMIN (no other food)" or isCookedMeal(b) and "cooked meal first"
                or string.format("spoils in %.1f days", rawDaysLeft(b))
            LOS.log("QOL EAT npc=%s eats %s: %s%s", tostring(LOS.idOf(npc)), b:getType(), why,
                #skippedVermin > 0 and (" (left alone: " .. table.concat(skippedVermin, ", ") .. ")") or "")
            local it = toHand(npc, best)

            local part = math.min(1, (hunger + 0.05) / math.max(0.01, -it:getHungChange()))
            return ISEatFoodAction:new(npc, it, part), string.format("eat %s (hunger %.2f, %d%% of it)", it:getType(), hunger, math.floor(part * 100))
        end
        if #skippedVermin > 0 then
            N.qolVerminAt = N.qolVerminAt or {}
            local key, nowMs = tostring(LOS.idOf(npc)), getTimestampMs()
            if nowMs >= (N.qolVerminAt[key] or 0) then
                N.qolVerminAt[key] = nowMs + 60000
                LOS.log("QOL EAT npc=%s hungry, carries only vermin (%s): leaves them, there's real food in the base",
                    key, table.concat(skippedVermin, ", "))
            end
        end
        logWhyNot(npc, "hungry", hunger, notes)
    end
    return nil
end



function N.wants(npc)
    local st = npc:getStats()
    return st:get(CharacterStat.THIRST) >= THIRSTY or st:get(CharacterStat.HUNGER) > HUNGRY
end



function N.carries(npc, what)


    local j = LOSJava_carries and LOSJava_carries(npc, what) or -1
    if j >= 0 then return j == 1 end
    local all = everything(npc:getInventory(), {}, 0)
    for _, e in ipairs(all) do
        if what == "food" and N.isMeal(e.item, all, npc) then return true end
        if what == "water" and not waterProblem(e.item) then return true end
    end
    return false
end


function N.takeOne(npc, what)
    for _, e in ipairs(everything(npc:getInventory(), {}, 0)) do
        if (what == "food" and not foodProblem(e.item)) or (what == "water" and not waterProblem(e.item)) then
            return e.item, e.from
        end
    end
    return nil
end


function N.count(npc, what)
    local n = 0
    local all = everything(npc:getInventory(), {}, 0)
    for _, e in ipairs(all) do
        if what == "food" and N.isMeal(e.item, all, npc) then n = n + 1 end
        if what == "water" and not waterProblem(e.item) then n = n + 1 end
    end
    return n
end

function N.isHungry(npc) return npc:getStats():get(CharacterStat.HUNGER) > HUNGRY end
function N.isThirsty(npc) return npc:getStats():get(CharacterStat.THIRST) >= THIRSTY end

function N.isNeedAction(action)
    return action ~= nil and (action.Type == "ISEatFoodAction" or action.Type == "ISDrinkFluidAction" or action.LOS_Care == true)
end


function N.allOn(npc) return everything(npc:getInventory(), {}, 0) end

























local PER_HOUR = 3600
local clockAt = {}

local function appetite(npc, st)
    local m = 1 - st:get(CharacterStat.HUNGER)
    if npc:hasTrait(CharacterTrait.HEARTY_APPETITE) then m = m * 1.5 end
    if npc:hasTrait(CharacterTrait.LIGHT_EATER) then m = m * 0.75 end
    return m
end

local function thirstTraits(npc)
    local m = 1
    if npc:hasTrait(CharacterTrait.HIGH_THIRST) then m = m * 2 end
    if npc:hasTrait(CharacterTrait.LOW_THIRST) then m = m * 0.5 end
    return m
end

local function wellFed(npc)
    return npc:getMoodles():getMoodleLevel(MoodleType.FOOD_EATEN) > 0
end

local function awakeHours(npc, st, h, dec, G)
    st:remove(CharacterStat.STRESS, G.StressDecrease * PER_HOUR * h)
    local endurance = math.max(0.3, 1 - st:get(CharacterStat.ENDURANCE))
    local sleepTrait = 1
    if npc:hasTrait(CharacterTrait.NEEDS_LESS_SLEEP) then sleepTrait = 0.7 end
    if npc:hasTrait(CharacterTrait.NEEDS_MORE_SLEEP) then sleepTrait = 1.3 end
    local resting = (npc:isSitting() or npc:isResting()) and 1.5 or 1
    st:add(CharacterStat.FATIGUE,
        G.FatigueIncrease * PER_HOUR * h * dec * endurance * sleepTrait * npc:getFatiqueMultiplier() / resting)
    local rate
    if not npc:getVariableBoolean("LOSRun") then
        rate = wellFed(npc) and G.HungerIncreaseWhenWellFed or G.HungerIncrease * appetite(npc, st)
    elseif wellFed(npc) then
        rate = G.HungerIncreaseWhenExercise * appetite(npc, st)
    else
        rate = G.HungerIncreaseWhenExercise / 3 * appetite(npc, st)
    end
    st:add(CharacterStat.HUNGER, rate * PER_HOUR * h * dec * npc:getHungerMultiplier())
    st:add(CharacterStat.THIRST, G.ThirstIncrease * PER_HOUR * h * dec * thirstTraits(npc) * npc:getThirstMultiplier())
end

local function asleepHours(npc, st, h, dec, G)
    st:add(CharacterStat.THIRST, G.ThirstSleepingIncrease * PER_HOUR * h * dec * thirstTraits(npc))
    local rate
    if wellFed(npc) then
        rate = G.HungerIncreaseWhenWellFed * dec * G.HungerIncreaseWhileAsleep
    else
        rate = G.HungerIncreaseWhileAsleep * appetite(npc, st)
    end
    st:add(CharacterStat.HUNGER, rate * PER_HOUR * h * dec * npc:getHungerMultiplier())
end



function N.clock()
    local G = ZomboidGlobals
    local now = getGameTime():getWorldAgeHours()
    local dec = getSandboxOptions():getStatsDecreaseMultiplier()
    for id, npc in pairs(LOS.Bodies.byId) do
        local c = clockAt[id]
        if c == nil or c.body ~= npc then
            clockAt[id] = { body = npc, at = now }
        else
            local h = now - c.at
            c.at = now
            if h > 0 and not npc:isDead() then
                if LOS.Sleep.isAsleep(id) then
                    asleepHours(npc, npc:getStats(), h, dec, G)
                else
                    awakeHours(npc, npc:getStats(), h, dec, G)
                end
            end
        end
    end
    for id in pairs(clockAt) do
        if LOS.Bodies.byId[id] == nil then clockAt[id] = nil end
    end
end
