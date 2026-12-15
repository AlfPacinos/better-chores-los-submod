































require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Loot"
require "Camping/ISCampingMenu"
require "TimedActions/ISBBQAddFuel"
require "TimedActions/ISBBQLightFromLiterature"
require "TimedActions/ISBBQToggle"
require "TimedActions/ISAddItemInRecipe"
require "Fluids/ISFluidTransferAction"
require "Fluids/ISFluidContainer"
require "LastOnesStanding/LOS_Kitchen"

local LOS = LastOnesStanding
local Ck = {}
LOS.Cook = Ck

local BATCH = 4
local IDLE_MS = 120000
local COOK_MAX_MS = 600000
local XP_EACH = 3
local KITCHEN = 6
local MEAL_MIN, MEAL_MOST = 2, 4
local SOON_DAYS = 3
local FUEL_LOW, FUEL_TAKE = 60, 2
local BUSY = { LOSLoot = true, ISBBQAddFuel = true, ISBBQLightFromLiterature = true, ISBBQToggle = true,
               ISAddItemInRecipe = true, ISTakeWaterAction = true, ISHandcraftAction = true, ISFluidTransferAction = true,
               ISItemSlotAddAction = true, ISItemSlotRemoveAction = true, ISGenericCraftStart = true }


local function queue(a)
    a.losJob = "cook"
    ISTimedActionQueue.add(a)
end
local RACK_START_MS = 3000


local NO_COOKER_BASE = "We've got nothing to cook on: no stove with power, no fireplace, no barbecue in the base."
local NO_BASE = "Mark a base first: I need a kitchen to cook in."
local NOTHING = "There's nothing here that needs cooking."
local CANT_REACH = "I can't get to the stove."
local NO_PROPANE = "The barbecue's out of propane."
local NO_WOOD = "There's no wood for the fire."
local NO_LIGHT = "I've got nothing to light the fire with."
local NO_PAPER = "I need some paper to get the fire going."

local COOK_WANT = { [NO_PROPANE] = { "type:PropaneTank", "a propane tank" }, [NO_WOOD] = { "firewood", "firewood" },
                    [NO_LIGHT] = { "lighter", "a lighter or matches" }, [NO_PAPER] = { "tinder", "paper for the fire" } }
local START = "I'll get something cooking."
local MEAL = { "I'll make us something decent.", "Let's see what we've got in the fridge.", "Dinner, coming up." }
local READY = "Food's ready."


local function pick(t) return t[ZombRand(#t) + 1] end

local function idle(id, npc, br, now, line)
    br.cookIdleUntil = now + IDLE_MS
    if line and br.cookSaid ~= line then
        br.cookSaid = line
        LOS.say(npc, line)
        LOS.log("COOK npc=%d waits: %s", id, line)
    end
    return false
end







local FAILS_IN_A_ROW, GIVE_UP_MS, FAILS_FORGET_MS = 3, 600000, 3600000
local function failed(id, npc, br, now, job, why, line)
    br.cookJob = nil
    if job then job.failedWhy = why end

    local fetched = npc:getInventory():getAllEvalRecurse(function(it) return it:getModData().LOS_CookFire == true end)
    for i = 0, fetched:size() - 1 do
        local it = fetched:get(i)
        it:getModData().LOS_CookFire = nil
        it:getModData().LOS_Haul = true
    end
    LOS.log("COOK npc=%d gives up the batch: %s", id, why)
    if COOK_WANT[line] then LOS.groupWant(COOK_WANT[line][1], COOK_WANT[line][2], true) end
    idle(id, npc, br, now, line)


    if job and job.own then
        br.cookSelfAt = now + 600000
        return false
    end
    if now - (br.cookFailAt or 0) > FAILS_FORGET_MS then br.cookFails = 0 end
    br.cookFails, br.cookFailAt = (br.cookFails or 0) + 1, now
    if br.cookFails >= FAILS_IN_A_ROW then
        br.cookIdleUntil = now + GIVE_UP_MS
        LOS.log("COOK npc=%d leaves the cooking for %d minutes: %d batches in a row failed (the last: %s)", id,
            math.floor(GIVE_UP_MS / 60000), br.cookFails, why)


        br.cookFails, br.cookFailAt = nil, nil
    end
    return false
end

local function cameGood(br)
    br.cookFails, br.cookFailAt = nil, nil
end


local function boilable(it)
    if not (it.hasTag and it:hasTag(ItemTag.COOKABLE)) then return false end
    local fc = it.getFluidContainer and it:getFluidContainer() or nil
    return fc ~= nil and not fc:isEmpty() and fc:isTainted()
end

local function raw(it)
    if boilable(it) then return true end
    return instanceof(it, "Food") and it:isCookable() and not it:isCooked() and not it:isBurnt() and not it:IsRotten()
        and not it:isFrozen()
end





local FETCH_FAIL_MS = 600000
local fetchFailed = {}
local function fetchSkip(it)
    local t = it and fetchFailed[it]
    if not t then return false end
    if getTimestampMs() < t then return true end
    fetchFailed[it] = nil
    return false
end
local function fetchFail(items, why)
    local untilMs = getTimestampMs() + FETCH_FAIL_MS
    for _, it in ipairs(items or {}) do fetchFailed[it] = untilMs end
    LOS.log("COOK couldn't fetch %d thing(s) (%s): passed over for %d min", #(items or {}), tostring(why), math.floor(FETCH_FAIL_MS / 60000))
end
Ck.fetchSkip = fetchSkip

local function cookedNow(it)
    if instanceof(it, "Food") then return it:isCooked() or it:isBurnt() end
    return not boilable(it)
end






local LEFT_MOST_HOURS = 72
local LEFT_NEAR = 60
local function leftList()
    local d = LOS.Records and LOS.Records.data()
    if not d then return nil end
    d.cookLeft = d.cookLeft or {}
    return d.cookLeft
end
local function foodIn(c)
    local n = 0
    if not c then return 0 end
    local items = c:getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if instanceof(it, "Food") or boilable(it) then n = n + 1 end
    end
    return n
end

local function leftContainerAt(sq)
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        local c = o:getContainer()
        if c and (instanceof(o, "IsoStove") or (o.isFireInteractionObject and o:isFireInteractionObject()))
                and foodIn(c) > 0 then
            return o, c
        end
    end
    return nil, nil
end
function Ck.noteLeft(sq, id)
    local list = sq and leftList()
    if not list then return end
    local key = sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()
    list[key] = { at = getGameTime():getWorldAgeHours(), id = id }
end

local function stillCooking(e, key)
    local cid = type(e) == "table" and tonumber(e.id) or nil
    local br = cid and LOS.Brain and LOS.Brain.state and LOS.Brain.state[cid]
    local job = br and br.cookJob
    local sq = job and job.stage == "watch" and job.stoveSquare
    return sq ~= nil and sq ~= false and (sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()) == key
end





local function takeBackJob(npc, now, br)
    local list = leftList()
    if not list then return nil end
    local hours = getGameTime():getWorldAgeHours()
    local best, bestD, bestKey = nil, LEFT_NEAR, nil
    for key, e in pairs(list) do
        local x, y, z = string.match(key, "^(%-?%d+),(%-?%d+),(%-?%d+)$")
        local sq = x and getCell():getGridSquare(tonumber(x), tonumber(y), tonumber(z))
        local at = type(e) == "table" and tonumber(e.at) or tonumber(e)
        if not x or hours - (at or hours) > LEFT_MOST_HOURS then
            list[key] = nil
        elseif sq and not stillCooking(e, key) and not (br and LOS.Steps.resting(br, sq, now)) then
            local o, c = leftContainerAt(sq)
            if not c then
                list[key] = nil
            else
                local d = IsoUtils.DistanceTo(npc:getX(), npc:getY(), sq:getX() + 0.5, sq:getY() + 0.5)
                if d < bestD then best, bestD, bestKey = { o = o, c = c, sq = sq }, d, key end
            end
        end
    end
    if not best then return nil end
    local job = { stage = "takeback", stove = best.o, stoveContainer = best.c, stoveSquare = best.sq, kind = "cooker", gets = {}, at = now,
        tries = 0, items = {} }
    job.stand = LOS.Scavenge.standingSquare(npc, best.sq, false)
    if not job.stand then
        if br then LOS.Steps.noReach(npc, br, best.sq, now, "nowhere to stand at the cooker with food left in it") end
        return nil
    end
    return job
end
Ck.takeBackJob = takeBackJob


function Ck.best()
    local best, level = nil, -1
    for _, id in ipairs(LOS.Orders.playerFaction().members) do
        local npc = LOS.Bodies.byId[id]
        if npc and not npc:isDead() then
            local l = npc:getPerkLevel(Perks.Cooking)
            if l > level then best, level = id, l end
        end
    end
    return best, level
end


local function cookerKind(o)
    if o.isFireInteractionObject and o:isFireInteractionObject() and o:getContainer() then return "fire" end
    if instanceof(o, "IsoStove") and not o:isMicrowave() then
        local c = o:getContainer()
        if c and c:isPowered() then return "stove" end
    end
    return nil
end



local function fireRank(o)
    if o:isLit() then return 3 end
    if o:hasFuel() then return 2 end
    if o:isPropaneBBQ() then return 0 end
    return 1
end




local NEAR = 12

local function cooker(npc, skip)
    local parts, z1, z2
    if npc then
        local x, y, z = math.floor(npc:getX()), math.floor(npc:getY()), math.floor(npc:getZ())
        parts, z1, z2 = { { x1 = x - NEAR, y1 = y - NEAR, x2 = x + NEAR, y2 = y + NEAR } }, z, z
    else

        local b = LOS.Storage.base()
        if not b then return nil end


        parts = b.parts
    end
    local stove, fire = nil, nil
    LOS.eachSquare(parts, function(sq, x, y, z)
        local objs = sq:getObjects()
        if objs and skip and skip[x .. "," .. y .. "," .. z] then objs = nil end
        for i = 0, (objs and objs:size() or 0) - 1 do
            local o = objs:get(i)
            local k = cookerKind(o)
            if k == "stove" then
                stove = { o, o:getContainer(), sq }
                return true
            end
            if k == "fire" then
                local r = fireRank(o)
                if not fire or r > fire[4] then fire = { o, o:getContainer(), sq, r } end
            end
        end
        return false
    end, nil, nil, nil, z1, z2)
    if stove then return stove[1], stove[2], stove[3], "stove" end
    if fire then return fire[1], fire[2], fire[3], "fire" end
    return nil
end

local function move(item, to)
    local from = item:getContainer()
    if from then from:Remove(item) end
    to:AddItem(item)
end






local function toHand(npc, it)
    if not it then return false end
    local inv = npc:getInventory()
    if inv:contains(it) then return true end
    if inv:containsRecursive(it) and inv:hasRoomFor(npc, it) then
        move(it, inv)
        return inv:contains(it)
    end
    return false
end


local function bagsOf(npc)
    return LOS.Scavenge and LOS.Scavenge.bags and LOS.Scavenge.bags(npc) or {}
end



local function kitchen(npc, ssq, own, br, now)
    local list, seen = {}, {}


    local function add(obj, c, sq)
        if obj and c and sq and not seen[c] and not LOS.Storage.cooksIn(c) and not (br and LOS.Steps.resting(br, sq, now)) then
            seen[c] = true
            list[#list + 1] = { obj = obj, c = c, sq = sq }
        end
    end

    local function private(o, ci)
        local m = LOS.Storage.markOf and LOS.Storage.markOf(o, ci) or nil
        return m ~= nil and m.private == true
    end
    local x, y = npc:getX(), npc:getY()
    if not own then
        add(LOS.Storage.targetFor("usefirst", x, y))
        add(LOS.Storage.targetFor("freshfood", x, y))

        add(LOS.Storage.targetFor("cooking", x, y))

        for _, e in ipairs(LOS.Storage.mains(x, y)) do add(e.obj, e.c, e.sq) end
    end
    local cell = getCell()
    for kx = ssq:getX() - KITCHEN, ssq:getX() + KITCHEN do
        for ky = ssq:getY() - KITCHEN, ssq:getY() + KITCHEN do
            local sq = cell:getGridSquare(kx, ky, ssq:getZ())
            local objs = sq and sq:getObjects()
            for i = 0, (objs and objs:size() or 0) - 1 do
                local o = objs:get(i)
                if not cookerKind(o) and not instanceof(o, "IsoStove") then
                    for ci = 0, o:getContainerCount() - 1 do
                        if not private(o, ci) then add(o, o:getContainerByIndex(ci), sq) end
                    end
                end
            end
        end
    end
    return list
end

local function entryOf(list, c)
    for _, e in ipairs(list) do if e.c == c then return e end end
    return nil
end


local function addGet(gets, list, it)
    local c = it:getContainer()
    local e = c and entryOf(list, c)
    if not e then return false end
    for _, g in ipairs(gets) do
        if g.c == c then
            g.items[#g.items + 1] = it
            return true
        end
    end
    gets[#gets + 1] = { obj = e.obj, c = c, sq = e.sq, items = { it } }
    return true
end






local function forWateredBase(npc, r, base, cl)
    local out = {}
    local lvl = npc:getPerkLevel(Perks.Cooking)
    for ci = 0, cl:size() - 1 do
        local items = cl:get(ci):getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if it ~= base and r:getItemRecipe(it) ~= nil and not it:isSpice() then
                local ok = true
                if instanceof(it, "Food") then
                    ok = not it:isBurnt() and (not it:isRotten() or lvl >= 7) and not (it:isFrozen() and not r:isAllowFrozenItem())
                end
                if ok then out[#out + 1] = it end
            end
        end
    end
    return out
end





local function needsCooking(it)
    return instanceof(it, "Food") and it:isbDangerousUncooked() and not it:isCooked() and not it:isBurnt()
end


local function mealPlan(npc, list, canCook)
    local cl = ArrayList.new()
    cl:add(npc:getInventory())

    local mine = { { c = npc:getInventory() } }
    for _, bag in ipairs(bagsOf(npc)) do
        cl:add(bag)
        mine[#mine + 1] = { c = bag }
    end
    for _, e in ipairs(list) do cl:add(e.c) end
    local places = {}
    for _, e in ipairs(mine) do places[#places + 1] = e end
    for _, e in ipairs(list) do places[#places + 1] = e end
    local plain, inBucket, inPot = nil, nil, nil
    -- mod change: vermin aren't cooking material while the base has real food (LOS_Needs.verminNow)
    local noVermin = LOS.Needs and LOS.Needs.vermin and LOS.Needs.verminNow and not LOS.Needs.verminNow(npc) or false
    local function vermin(it) return noVermin and LOS.Needs.vermin(it) end
    for _, e in ipairs(places) do
        local items = e.c:getItems()
        for i = 0, items:size() - 1 do
            local base = items:get(i)
            local rs = not fetchSkip(base) and not vermin(base) and not base:isNoRecipes(npc) and RecipeManager.getEvolvedRecipe(base, npc, cl, false) or nil
            local frozen = instanceof(base, "Food") and base:isFrozen()
            for j = 0, (rs and rs:size() or 0) - 1 do
                local r = rs:get(j)
                if not r:isResultItem(base) and (canCook or not r:isCookable()) and not (frozen and not r:isAllowFrozenItem())
                    and not (needsCooking(base) and not r:isCookable()) then
                    local can = r:getItemsCanBeUse(npc, base, cl)
                    local found = {}
                    for k = 0, can:size() - 1 do found[#found + 1] = can:get(k) end
                    if #found == 0 and r:getMinimumWater() > 0 and not r:hasMinimumWater(base) and not base:haveExtraItems() then
                        found = forWateredBase(npc, r, base, cl)
                    end


                    local function left(it) return instanceof(it, "Food") and LOS.Needs.daysLeft(it) or 2000000 end
                    table.sort(found, function(a, b) return left(a) < left(b) end)


                    local picks, spice, fresh, soon = {}, false, 0, 0
                    for _, it in ipairs(found) do
                        local bad = it == base or fetchSkip(it) or vermin(it) or (instanceof(it, "Food") and (it:isRotten() or (it:isFrozen() and not r:isAllowFrozenItem())))
                            or (needsCooking(it) and not r:isCookable())
                        local isSpice = instanceof(it, "Food") and it:isSpice()
                        local keeps = not isSpice and left(it) >= 1000000
                        if not bad and not (isSpice and spice) and not (keeps and fresh >= MEAL_MIN)
                            and #picks < math.min(MEAL_MOST, r:getMaxItems()) then
                            picks[#picks + 1] = it
                            if isSpice then spice = true end
                            if not isSpice and not keeps then
                                fresh = fresh + 1
                                if left(it) <= SOON_DAYS then soon = soon + 1 end
                            end
                        end
                    end
                    local real = 0
                    for _, it in ipairs(picks) do if not (instanceof(it, "Food") and it:isSpice()) then real = real + 1 end end
                    if real >= MEAL_MIN then


                        local plan = { base = base, recipe = r, picks = picks, worth = soon * 100 + fresh }


                        local bucket = string.find(base:getType(), "Bucket", 1, true) ~= nil
                        if r:isCookable() and not bucket then
                            if not inPot or plan.worth > inPot.worth then inPot = plan end
                        elseif r:isCookable() then
                            if not inBucket or plan.worth > inBucket.worth then inBucket = plan end
                        elseif not plain or plan.worth > plain.worth then
                            plain = plan
                        end
                    end
                end
            end
        end
    end


    local hot = inPot or inBucket
    if hot and plain and plain.worth > hot.worth then return plain end
    return hot or plain
end
Ck.mealPlan = mealPlan



local function carried(npc, test, skip)
    local items = npc:getInventory():getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if test(it) and not (skip and skip[it]) then return it end
    end
    for _, bag in ipairs(bagsOf(npc)) do
        local bi = bag:getItems()
        for i = 0, bi:size() - 1 do
            local it = bi:get(i)
            if test(it) and not (skip and skip[it]) and toHand(npc, it) then return it end
        end
    end
    return nil
end
local function isStarter(it)
    return (it:hasTag(ItemTag.START_FIRE) or it:getType() == "Lighter" or it:getType() == "Matches") and it:getCurrentUses() > 0
end
local function isFuel(it) return ISCampingMenu.isValidFuel(it) and not instanceof(it, "Food") end





local function keep(it)
    if instanceof(it, "Clothing") or instanceof(it, "HandWeapon") or instanceof(it, "InventoryContainer") then return true end
    if instanceof(it, "Literature") then
        local learned = it:getLearnedRecipes()
        if it:getSkillTrained() ~= nil or (learned ~= nil and not learned:isEmpty()) then return true end
    end
    return it:hasModData() and it:getModData().LOS_Given == true
end
local FUEL_RANK = { Twigs = 1, TreeBranch2 = 1, UnusableWood = 1, Sapling = 1, Firewood = 2, Log = 2, Charcoal = 2, Plank = 3 }
local function fuelRank(it)
    if not isFuel(it) then return nil end
    local r = FUEL_RANK[it:getType()]
    if r then return r end
    if keep(it) then return nil end
    return 4
end
Ck.fuelRank = fuelRank
local function burns(it) return fuelRank(it) ~= nil end
local function isTinder(it) return ISCampingMenu.isValidTinder(it) and not instanceof(it, "Food") and not keep(it) end

local FIREWOOD = { Log = true, Firewood = true, Plank = true, UnusableWood = true, Charcoal = true, Twigs = true, TreeBranch2 = true }
LOS.wantTests.firewood = function(it) return FIREWOOD[it:getType()] == true and isFuel(it) end
LOS.wantTests.tinder, LOS.wantOne.tinder = isTinder, true
LOS.wantTests.lighter, LOS.wantOne.lighter = LOS.wantTests.lighter or isStarter, true






local function fireGets(npc, fire, list, gets)
    if fire:isPropaneBBQ() then
        if fire:isLit() or fire:hasFuel() then return nil end
        return NO_PROPANE
    end
    local want = {}
    if fire:getFuelAmount() < FUEL_LOW and not carried(npc, burns) then want[#want + 1] = { burns, FUEL_TAKE, NO_WOOD } end
    if not fire:isLit() then
        if not carried(npc, isStarter) then want[#want + 1] = { isStarter, 1, NO_LIGHT } end
        if not carried(npc, isTinder) then want[#want + 1] = { isTinder, 1, NO_PAPER } end
    end
    local why = nil
    for _, w in ipairs(want) do
        local got = 0

        local there = {}
        for _, e in ipairs(list) do
            local items = e.c:getItems()
            for i = 0, items:size() - 1 do
                local it = items:get(i)
                if w[1](it) then there[#there + 1] = { it = it, rank = w[1] == burns and fuelRank(it) or 0, n = #there } end
            end
        end
        table.sort(there, function(a, b)
            if a.rank ~= b.rank then return a.rank < b.rank end
            return a.n < b.n
        end)
        for _, t in ipairs(there) do
            local it = t.it
            if got < w[2] and addGet(gets, list, it) then
                got = got + 1
                it:getModData().LOS_CookFire = true
            end
        end

        if got == 0 and not why and (w[3] ~= NO_WOOD or not fire:hasFuel()) then why = w[3] end
    end
    return why
end



local function fireStep(npc, fire, skip)
    if fire:isPropaneBBQ() then
        if fire:isLit() then return nil end
        if not fire:hasFuel() then return nil, NO_PROPANE end
        return ISBBQToggle:new(npc, fire), "turns on the barbecue"
    end
    if fire:getFuelAmount() < FUEL_LOW then

        local f = nil
        for rank = 1, 4 do
            f = f or carried(npc, function(it) return fuelRank(it) == rank end, skip)
        end
        if f then return ISBBQAddFuel:new(npc, fire, f, ISCampingMenu.getFuelDurationForItem(f)), "puts " .. f:getType() .. " on the fire" end
        if not fire:hasFuel() then return nil, NO_WOOD end
    end
    if fire:isLit() then return nil end
    local lighter = carried(npc, isStarter, skip)
    if not lighter then return nil, NO_LIGHT end
    local tinder = carried(npc, isTinder, skip)
    if not tinder then return nil, NO_PAPER end
    return ISBBQLightFromLiterature:new(npc, tinder, lighter, fire, ISCampingMenu.getFuelDurationForItem(tinder)),
        "lights the fire with " .. tinder:getType() .. " and the " .. lighter:getType()
end







local function larder(npc, list)
    -- mod change: cook what spoils soonest first; vermin only when the base has no real food
    local N = LOS.Needs
    local noVermin = N and N.vermin and N.verminNow and not N.verminNow(npc) or false
    local function left(it) return (N and N.daysLeft and instanceof(it, "Food")) and N.daysLeft(it) or 2000000 end
    for _, e in ipairs(list) do
        local found = {}
        local items = e.c:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if raw(it) and not fetchSkip(it) and not (noVermin and N.vermin(it)) then table.insert(found, it) end
        end
        table.sort(found, function(a, b) return left(a) < left(b) end)
        local picks = {}
        for i = 1, math.min(BATCH, #found) do picks[i] = found[i] end
        if #picks > 0 then
            LOS.log("QOL COOK npc=%s takes %d raw food from the %s (soonest to spoil first%s)", tostring(LOS.idOf(npc)),
                #picks, tostring(e.c:getType()), noVermin and ", no vermin" or "")
            return { obj = e.obj, c = e.c, sq = e.sq, items = picks }
        end
    end
    return Ck.thawBatch(npc)
end





local function frozenRaw(it)
    return instanceof(it, "Food") and it:isFrozen() and it:isCookable() and not it:isCooked() and not it:isBurnt()
        and not it:IsRotten() and not fetchSkip(it)
end
function Ck.thawBatch(npc)
    if not (LOS.Storage.coldPlaces and LOS.Storage.base and LOS.Storage.base()) then return nil end
    local fridges, freezers = {}, {}
    for _, e in ipairs(LOS.Storage.coldPlaces()) do
        if e.c:isPowered() then
            if e.c:getType() == "fridge" then fridges[#fridges + 1] = e
            elseif e.c:getType() == "freezer" then freezers[#freezers + 1] = e end
        end
    end
    if #fridges == 0 or #freezers == 0 then return nil end
    for _, f in ipairs(fridges) do
        local items = f.c:getItems()
        for i = 0, items:size() - 1 do
            if frozenRaw(items:get(i)) then return nil end
        end
    end
    for _, z in ipairs(freezers) do
        local picks = {}
        local items = z.c:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if #picks < BATCH and frozenRaw(it) then picks[#picks + 1] = it end
        end
        if #picks > 0 then

            local to, bestD = nil, nil
            for _, f in ipairs(fridges) do
                local d = f.obj == z.obj and -1 or ((f.x - z.x) * (f.x - z.x) + (f.y - z.y) * (f.y - z.y))
                if not bestD or d < bestD then to, bestD = f, d end
            end
            return { obj = z.obj, c = z.c, sq = z.sq, items = picks, thawTo = { obj = to.obj, c = to.c, sq = to.sq } }
        end
    end
    return nil
end

local function toCooker(npc, job)
    job.stage = "carry"

    job.stand = LOS.Scavenge.standingSquare(npc, job.stoveSquare, job.kind == "fire")
    job.at, job.tries, job.walkAt, job.walkFrom = getTimestampMs(), 0, nil, nil
    if job.stand ~= nil then return true end
    return Ck.otherCooker(npc, job)
end




function Ck.otherCooker(npc, job)
    if job.kind ~= "stove" and job.kind ~= "fire" then return false end
    job.cookerSkip = job.cookerSkip or {}
    for _ = 1, 4 do
        local s = job.stoveSquare
        if s then job.cookerSkip[s:getX() .. "," .. s:getY() .. "," .. s:getZ()] = true end
        local o, c, sq, kind = cooker(job.own and npc or nil, job.cookerSkip)
        if not o then return false end
        job.stove, job.stoveContainer, job.stoveSquare = o, c, sq
        if kind == job.kind or kind == "stove" then
            if kind ~= job.kind then

                local fetched = npc:getInventory():getAllEvalRecurse(function(it) return it:getModData().LOS_CookFire == true end)
                for i = 0, fetched:size() - 1 do
                    fetched:get(i):getModData().LOS_CookFire = nil
                    fetched:get(i):getModData().LOS_Haul = true
                end
                job.kind = kind
            end
            job.stand = LOS.Scavenge.standingSquare(npc, sq, kind == "fire")
            job.at, job.tries, job.walkAt, job.walkFrom = getTimestampMs(), 0, nil, nil
            if job.stand then
                LOS.log("COOK npc=%d can't get to the cooker it meant to use: the %s at %d,%d,%d instead", LOS.idOf and LOS.idOf(npc) or 0,
                    kind, sq:getX(), sq:getY(), sq:getZ())
                return true
            end
        end
    end
    return false
end

local function toServe(npc, job)
    local obj, c, sq = LOS.Storage.targetFor("usefirst", npc:getX(), npc:getY())
    if not obj then obj, c, sq = LOS.Storage.target() end
    job.stand = obj and LOS.Scavenge.standingSquare(npc, sq) or nil
    if not job.stand then return false end
    job.stage, job.dest = "serve", c
    job.at, job.tries, job.walkAt, job.walkFrom = getTimestampMs(), 0, nil, nil
    return true
end

Ck.fireGets, Ck.fireStep = fireGets, fireStep



local function newJob(id, npc, br, now, own)
    local stove, sc, ssq, kind = cooker(own and npc or nil)
    if not stove then return nil, (own or LOS.Storage.base()) and NO_COOKER_BASE or NO_BASE end
    local list = kitchen(npc, ssq, own, br, now)
    local job = { stove = stove, stoveContainer = sc, stoveSquare = ssq, kind = kind, gets = {}, at = now, tries = 0, own = own }
    local plan = mealPlan(npc, list, true)

    local craft = nil
    if not own and LOS.Kitchen then
        local cs = { (npc:getInventory()) }
        for _, bag in ipairs(bagsOf(npc)) do cs[#cs + 1] = bag end
        for _, e in ipairs(list) do cs[#cs + 1] = e.c end
        craft = LOS.Kitchen.plan(npc, cs, now, ssq)
    end
    if craft and LOS.Kitchen.before(craft, plan, br.cookLast) then
        job.craft, job.origin = craft, {}
        for _, it in ipairs(craft.items) do
            local c = it:getContainer()
            local e = c and entryOf(list, c)
            if e then job.origin[#job.origin + 1] = { item = it, e = e } end
            addGet(job.gets, list, it)
        end
        br.cookLast = "craft"
    elseif plan then
        br.cookLast = "meal"
        job.meal = plan
        addGet(job.gets, list, plan.base)
        for _, it in ipairs(plan.picks) do addGet(job.gets, list, it) end
    else
        local l = nil
        if own then
            for _, e in ipairs(list) do
                local picks = {}
                local items = e.c:getItems()
                for i = 0, items:size() - 1 do
                    local it = items:get(i)
                    if #picks < 2 and instanceof(it, "Food") and raw(it) then picks[#picks + 1] = it end
                end
                if #picks > 0 then
                    l = { obj = e.obj, c = e.c, sq = e.sq, items = picks }
                    break
                end
            end
        else

            local mine, places = {}, { (npc:getInventory()) }
            for _, bag in ipairs(bagsOf(npc)) do places[#places + 1] = bag end
            for _, e in ipairs(places) do
                local items = e:getItems()
                for i = 0, items:size() - 1 do
                    local it = items:get(i)
                    if #mine < BATCH and raw(it) then mine[#mine + 1] = it end
                end
            end
            if #mine > 0 then
                job.items = mine
                l = "carried"
            else
                l = larder(npc, list)
            end
        end
        if not l then return nil, NOTHING end
        if l ~= "carried" then
            job.gets[1] = l
            job.items = l.items
            job.thaw = l.thawTo
        end
    end
    local heat = job.craft and job.craft.r.cook or (not job.craft and (not job.meal or job.meal.recipe:isCookable()))
    if kind == "fire" and heat and not job.thaw then


        local why = fireGets(npc, stove, list, job.gets)
        if why then return nil, why end
    end
    return job
end


local SELF_AGAIN_MS, SELF_HUNGER = 600000, 0.2
local function ownMeal(id, npc, br, job, now)
    br.cookJob, br.nextCare = nil, now
    br.cookSelfAt = now + SELF_AGAIN_MS
    for _, it in ipairs(job.items or {}) do it:getModData().LOS_Haul = nil end
    LOS.log("COOK npc=%d cooked for itself: %s", id, job.items and job.items[1] and job.items[1]:getType() or "?")
    return false
end

local toBench, putBack, afterCraft, craftFail



function toBench(npc, job)
    local c = job.craft
    for _, it in ipairs(c.items) do toHand(npc, it) end
    job.at, job.tries, job.walkAt, job.walkFrom = getTimestampMs(), 0, nil, nil
    if c.fill and (c.r.fill.fluid == "water" or c.r.fill.anyWater) and not job.filled then
        if not LOS.Water then return false, "no water" end
        local src, wsq, wstand = LOS.Water.findSource(npc:getX(), npc:getY(), math.floor(npc:getZ()), 40, npc, 0)
        if not src then return false, "no clean water for the " .. c.fill:getType() end
        job.stage, job.water = "water", src
        job.stand = wstand or LOS.Scavenge.standingSquare(npc, wsq)
        return job.stand ~= nil, "can't get to the water"
    end
    job.stage, job.counter, job.stand = "bench", nil, nil
    if c.bench then

        job.stand = LOS.Scavenge.standingSquare(npc, c.bench.sq)
        if not job.stand then return false, "can't get to the " .. tostring(c.r.bench or c.bench.name) end
    elseif c.recipe:isAnySurfaceCraft() then
        local spot = LOS.Kitchen.counter(npc, job.stoveSquare)
        if not spot then return false, "no counter or table near the stove" end
        job.counter = spot.obj
        job.stand = LOS.Scavenge.standingSquare(npc, spot.sq)
        if not job.stand then return false, "can't get to the counter" end
    end
    return true
end



function putBack(npc, br, now, job, back)
    if job.storeNext and #job.storeNext > 0 then
        local store = job.storeNext
        job.storeNext = nil
        local obj, c, sq = LOS.Storage.target()
        local stand = obj and LOS.Scavenge.standingSquare(npc, sq) or nil
        if stand then
            job.back, job.backLater = { c = c, items = store }, back
            job.stage, job.stand = "back", stand
            job.at, job.tries, job.walkAt, job.walkFrom = getTimestampMs(), 0, nil, nil
            return true
        end
        for _, it in ipairs(store) do back[#back + 1] = it end
    end
    if #back > 0 then
        local obj, c, sq = LOS.Storage.targetFor("cooking", npc:getX(), npc:getY())
        if not obj and job.origin and job.origin[1] then
            local e = job.origin[1].e
            obj, c, sq = e.obj, e.c, e.sq
        end
        local stand = obj and LOS.Scavenge.standingSquare(npc, sq) or nil
        if stand then
            job.back = { c = c, items = back }
            job.stage, job.stand = "back", stand
            job.at, job.tries, job.walkAt, job.walkFrom = getTimestampMs(), 0, nil, nil
            return true
        end
    end
    return afterCraft(LOS.idOf(npc) or 0, npc, br, now, job)
end


function afterCraft(id, npc, br, now, job)
    if job.cookNext and #job.cookNext > 0 then
        job.items, job.craft, job.cookNext = job.cookNext, nil, nil
        if toCooker(npc, job) then return true end
        LOS.log("COOK npc=%d can't get to the stove with what it made: it keeps it for now", id)
    end
    if job.serveNext and #job.serveNext > 0 then
        for _, it in ipairs(job.serveNext) do it:getModData().LOS_Haul = true end
        job.items, job.serveNext, job.craft = job.serveNext, nil, nil
        if toServe(npc, job) then return true end
    end
    br.cookJob = nil

    if job.failed then return failed(id, npc, br, now, job, job.failed, nil) end
    return false
end


function craftFail(id, npc, br, now, job, why)
    LOS.Kitchen.release(npc, job.craft)
    LOS.Kitchen.failed(job.craft.r.n, now)
    LOS.log("KITCHEN npc=%d can't make %s: %s", id, job.craft.r.n, tostring(why))
    job.failed = "couldn't make " .. tostring(job.craft.r.n) .. " (" .. tostring(why) .. ")"
    local back = {}
    for _, o in ipairs(job.origin or {}) do
        if npc:getInventory():containsRecursive(o.item) then
            toHand(npc, o.item)
            back[#back + 1] = o.item
        end
    end
    job.cookNext, job.serveNext, job.storeNext, job.backLater = nil, nil, nil, nil

    if #back > 0 then return putBack(npc, br, now, job, back) end
    return failed(id, npc, br, now, job, job.failed, nil)
end


local function stepJob(id, npc, br, rec, role, cur, now, ctx, own)


    if cur and LOS.Steps.foreign(npc, br, cur, "cook") then return false end
    if cur and (cur.tag == "cook" or cur.losJob == "cook" or (br.cookJob ~= nil and cur.losJob == nil and BUSY[cur.Type])) then return true end
    if cur then return false end
    if not own and now < (br.cookIdleUntil or 0) then return false end
    local job = br.cookJob

    if not job then

        if not own then
            job = takeBackJob(npc, now, br)
            if job then
                br.cookJob = job
                LOS.log("COOK npc=%d goes to take the food left in the cooker at %d,%d", id, job.stoveSquare:getX(), job.stoveSquare:getY())
            end
        end
    end
    if job and job.stage == "takeback" then
        local r = LOS.Objectives.walkTo(npc, br, role, now, ctx, job, "cook", "to the stove")
        if r == "busy" then return true end
        if r == "failed" then
            LOS.Steps.noReach(npc, br, job.stoveSquare, now, "couldn't get to the cooker with food left in it")
            br.cookJob = nil
            return false
        end
        local c = job.stoveContainer
        local took = {}
        local its = c and c:getItems()
        for i = 0, (its and its:size() or 0) - 1 do
            local it = its:get(i)
            if instanceof(it, "Food") or boilable(it) then took[#took + 1] = it end
        end
        for _, it in ipairs(took) do
            move(it, npc:getInventory())
            it:getModData().LOS_Haul = true
            job.items[#job.items + 1] = it
        end
        npc:faceThisObject(job.stove)

        local notes, nsq = leftList(), job.stoveSquare
        if notes and nsq then notes[nsq:getX() .. "," .. nsq:getY() .. "," .. nsq:getZ()] = nil end
        LOS.log("COOK npc=%d took %d things left in the cooker", id, #took)
        if #took == 0 or not toServe(npc, job) then br.cookJob = nil; return false end
        return true
    end

    if not job then
        local why
        job, why = newJob(id, npc, br, now, own)
        if not job then
            if own then
                br.cookSelfAt = now + SELF_AGAIN_MS
                return false
            end

            local cw = COOK_WANT[why]
            if cw and LOS.need(id, npc, cw[1], cw[2]) then return false end
            return idle(id, npc, br, now, why)
        end
        job.stage = "gather"
        br.cookJob, br.cookSaid = job, nil
        local m = job.meal
        local c = job.craft
        LOS.log("COOK npc=%d (Cooking %d) %s on the %s", id, npc:getPerkLevel(Perks.Cooking),
            c and string.format("makes %s (the kitchen's recipe, %d things%s)", c.r.n, #c.items, c.fill and (", the " .. c.fill:getType() .. " filled first") or "")
              or m and string.format("makes %s from %s and %d things", tostring(m.recipe:getUntranslatedName()), m.base:getType(), #m.picks)
              or string.format("goes for %d things to cook", #(job.items or {})), job.kind)
        if m or c then LOS.say(npc, pick(MEAL)) end
    end


    if job.stage == "gather" then
        local g = job.gets[1]
        if not g then
            if job.craft then
                local ok, why = toBench(npc, job)
                if not ok then return craftFail(id, npc, br, now, job, why) end
                return true
            end
            if job.meal then
                local base = job.meal.base
                local r = job.meal.recipe

                for _, it in ipairs(job.meal.picks) do toHand(npc, it) end
                if not toHand(npc, base) then
                    fetchFail({ base }, "not to hand")
                    return failed(id, npc, br, now, job, "hasn't got the " .. tostring(base:getType()) .. " to hand", nil)
                end
                if r:getMinimumWater() > 0 and not r:hasMinimumWater(base) and LOS.Water then
                    local src, wsq, wstand = LOS.Water.findSource(npc:getX(), npc:getY(), math.floor(npc:getZ()), 40, npc, 0)
                    if not src then return failed(id, npc, br, now, job, "no water near for the " .. tostring(base:getType()), nil) end
                    job.stage, job.water = "water", src
                    job.stand = wstand or LOS.Scavenge.standingSquare(npc, wsq)
                    job.at, job.tries, job.walkAt, job.walkFrom = now, 0, nil, nil
                    if not job.stand then return failed(id, npc, br, now, job, "nowhere to stand at the water", nil) end
                    return true
                end
                job.stage, job.added = "add", 0
                return true
            end
            if job.thaw then
                job.stage = "thaw"
                job.stand = LOS.Scavenge.standingSquare(npc, job.thaw.sq)
                job.at, job.tries, job.walkAt, job.walkFrom = now, 0, nil, nil
                if not job.stand then return failed(id, npc, br, now, job, "can't get to the fridge to thaw the frozen food", nil) end
                return true
            end
            if not toCooker(npc, job) then
                return failed(id, npc, br, now, job, "nowhere to stand at the " .. tostring(job.kind), CANT_REACH)
            end
            return true
        end
        if not job.stand then
            job.stand = LOS.Scavenge.standingSquare(npc, g.sq)
            job.at, job.tries, job.walkAt, job.walkFrom = now, 0, nil, nil
            if not job.stand then


                table.remove(job.gets, 1)
                LOS.Steps.noReach(npc, br, g.sq, now, "nowhere to stand at the " .. tostring(g.c:getType()))
                LOS.log("COOK npc=%d has nowhere to stand at the %s at %d,%d: goes on without %d thing(s) from it", id,
                    tostring(g.c:getType()), g.sq:getX(), g.sq:getY(), #g.items)
                fetchFail(g.items, "nowhere to stand at it")
                return true
            end
        end
        local r = LOS.Objectives.walkTo(npc, br, role, now, ctx, job, "cook", "to the kitchen")
        if r == "busy" then return true end
        table.remove(job.gets, 1)
        job.stand = nil
        if r == "failed" then

            LOS.log("COOK npc=%d couldn't get to the %s at %d,%d: goes on without %d thing(s) from it", id, tostring(g.c:getType()),
                g.sq:getX(), g.sq:getY(), #g.items)
            fetchFail(g.items, "couldn't get to it")
            LOS.Steps.noReach(npc, br, g.sq, now, "couldn't get to the " .. tostring(g.c:getType()))
            return true
        end
        local still = {}
        for _, it in ipairs(g.items) do if g.c:contains(it) then table.insert(still, it) end end
        if #still > 0 then
            ctx.setState(br, role, now, "cook", string.format("(taking %d things from the kitchen)", #still))


            queue(LOSLoot:new(npc, g.obj, g.c, still, { handy = true,
                onRefused = function(_, why) fetchFail(still, why) end }))
        end
        return true
    end


    if job.stage == "thaw" then
        local r = LOS.Objectives.walkTo(npc, br, role, now, ctx, job, "cook", "to the fridge")
        if r == "busy" then return true end
        if r == "failed" then return failed(id, npc, br, now, job, "couldn't get to the fridge to thaw the frozen food", nil) end
        local n, to = 0, job.thaw.c
        for _, it in ipairs(job.items or {}) do
            if npc:getInventory():containsRecursive(it) and to:hasRoomFor(npc, it) then
                it:getModData().LOS_Haul = nil
                move(it, to)
                n = n + 1
            end
        end
        br.cookJob = nil
        if n == 0 then return failed(id, npc, br, now, job, "the frozen food didn't go in the fridge", nil) end
        cameGood(br)
        br.cookIdleUntil = now + IDLE_MS
        LOS.log("COOK npc=%d puts %d frozen thing(s) in the fridge to thaw", id, n)
        return false
    end


    if job.stage == "water" then
        local r = LOS.Objectives.walkTo(npc, br, role, now, ctx, job, "cook", "to the water")
        if r == "busy" then return true end
        if job.craft then
            if r == "failed" then return craftFail(id, npc, br, now, job, "couldn't get to the water") end
            LOS.Water.useSource(npc, job.water, false, { job.craft.fill }, queue)
            LOS.log("KITCHEN npc=%d fills the %s for %s", id, job.craft.fill:getType(), job.craft.r.n)
            job.stage, job.water, job.filled = "filled", nil, true
            return true
        end
        if r == "failed" then return failed(id, npc, br, now, job, "couldn't get to the water", nil) end
        LOS.Water.useSource(npc, job.water, false, { job.meal.base }, queue)
        LOS.log("COOK npc=%d fills the %s for the %s", id, job.meal.base:getType(), tostring(job.meal.recipe:getUntranslatedName()))
        job.stage, job.added, job.water = "add", 0, nil
        return true
    end


    if job.stage == "filled" then
        local ok, why = toBench(npc, job)
        if not ok then return craftFail(id, npc, br, now, job, why) end
        return true
    end
    if job.stage == "bench" then
        local c = job.craft
        if job.stand then
            local r = LOS.Objectives.walkTo(npc, br, role, now, ctx, job, "cook", "to the counter")
            if r == "busy" then return true end
            if r == "failed" then return craftFail(id, npc, br, now, job, "couldn't get to the counter") end
            job.stand = nil
        end
        for _, it in ipairs(c.items) do toHand(npc, it) end

        if c.rack then
            local acts, before = LOS.Kitchen.rackWork(npc, c)
            job.before, job.kept, job.rackedAt = before, nil, nil
            job.stage = c.take and "made" or "racked"
            npc:faceThisObject(c.bench.obj)
            ctx.setState(br, role, now, "cook", c.take and "(taking things off the drying rack)" or "(putting things on the drying rack)")
            for _, a in ipairs(acts) do queue(a) end
            LOS.log("KITCHEN npc=%d %s the %s (%s, %d thing(s))", id, c.take and "takes what dried off" or "loads", c.bench.name, c.r.n,
                c.take and (#acts) or #c.items)
            return true
        end
        if c.milk and not job.poured then
            job.poured = true
            local a = LOS.Kitchen.pour(npc, c)
            if a then
                ctx.setState(br, role, now, "cook", "(pouring the milk)")
                queue(a)
                return true
            end
        end
        local act, before, why, kept = LOS.Kitchen.action(npc, c, job.counter)
        if not act then return craftFail(id, npc, br, now, job, why) end
        job.before, job.kept, job.stage = before, kept, "made"
        if job.counter then npc:faceThisObject(job.counter) end
        ctx.setState(br, role, now, "cook", "(making " .. c.r.n .. ")")
        queue(act)
        LOS.log("KITCHEN npc=%d makes %s%s", id, c.r.n, job.counter and " at a counter" or "")
        return true
    end

    if job.stage == "racked" then
        local c = job.craft
        job.rackedAt = job.rackedAt or now
        local going = LOS.Kitchen.racked(c)
        if not going and now - job.rackedAt < RACK_START_MS then return true end
        if not going then return craftFail(id, npc, br, now, job, "the drying rack didn't start") end
        cameGood(br)
        LOS.Kitchen.release(npc, c)
        local left = {}
        for _, it in ipairs(c.items) do
            if npc:getInventory():containsRecursive(it) then toHand(npc, it); left[#left + 1] = it end
        end
        LOS.log("KITCHEN npc=%d the %s is drying (%s, %d thing(s) on it)", id, c.bench.name, c.r.n, #c.items - #left)
        job.cookNext, job.serveNext = nil, nil
        return putBack(npc, br, now, job, left)
    end
    if job.stage == "made" then
        LOS.Kitchen.release(npc, job.craft)
        local cookN, serveN, back, store = LOS.Kitchen.sortOut(npc, job.before, job.kept, raw, job.craft)
        if #cookN + #serveN + #store == 0 then return craftFail(id, npc, br, now, job, "nothing came out of it") end
        cameGood(br)
        if job.craft.r.daily then LOS.Kitchen.made(job.craft.r.n) end
        LOS.log("KITCHEN npc=%d made %s: %d thing(s) to cook, %d for the meals, %d to storage, %d to put back", id, job.craft.r.n,
            #cookN, #serveN, #store, #back)
        job.cookNext, job.serveNext, job.storeNext = cookN, serveN, store
        return putBack(npc, br, now, job, back)
    end
    if job.stage == "back" then
        local r = LOS.Objectives.walkTo(npc, br, role, now, ctx, job, "cook", "to put things back")
        if r == "busy" then return true end
        local n = 0
        if r ~= "failed" then
            for _, it in ipairs(job.back.items) do
                if npc:getInventory():contains(it) and job.back.c:hasRoomFor(npc, it) then
                    move(it, job.back.c)
                    n = n + 1
                end
            end
        end
        LOS.log("KITCHEN npc=%d puts %d of %d thing(s) back", id, n, #job.back.items)
        job.back = nil
        if job.backLater then
            local later = job.backLater
            job.backLater = nil
            return putBack(npc, br, now, job, later)
        end
        return afterCraft(id, npc, br, now, job)
    end


    if job.stage == "add" then
        local m = job.meal
        local r = m.recipe
        local inv = npc:getInventory()


        local pend = job.xpPending
        job.xpPending = nil
        if pend and not inv:containsRecursive(pend) then LOS.Skills.addXp(npc, Perks.Cooking, XP_EACH, false) end
        local base = inv:getFirstTypeRecurse(r:getFullResultItem()) or m.base
        if not toHand(npc, base) then
            return failed(id, npc, br, now, job, "lost the " .. tostring(m.base:getType()), nil)
        end
        while job.added < #m.picks do
            job.added = job.added + 1
            local it = m.picks[job.added]
            if toHand(npc, it) then
                ctx.setState(br, role, now, "cook", "(making " .. tostring(r:getUntranslatedName()) .. ")")
                queue(ISAddItemInRecipe:new(npc, r, base, it))

                if not (LOSJava_xpOn and LOSJava_xpOn()) then
                    job.xpPending = it
                end
                return true
            end
        end
        local dish = inv:getFirstTypeRecurse(r:getFullResultItem())
        if not dish then
            return failed(id, npc, br, now, job, "couldn't make the " .. tostring(r:getUntranslatedName()), nil)
        end
        LOS.log("COOK npc=%d made %s", id, dish:getType())
        job.items = { dish }
        if r:isCookable() then
            if not toCooker(npc, job) then
                return failed(id, npc, br, now, job, "nowhere to stand at the " .. tostring(job.kind), CANT_REACH)
            end
            return true
        end
        cameGood(br)
        if job.own then return ownMeal(id, npc, br, job, now) end
        dish:getModData().LOS_Haul = true
        if not toServe(npc, job) then br.cookJob = nil end
        return true
    end


    if job.stage == "carry" then
        local r = LOS.Objectives.walkTo(npc, br, role, now, ctx, job, "cook", "to the stove")
        if r == "busy" then return true end
        if r == "failed" then

            if Ck.otherCooker(npc, job) then return true end
            return failed(id, npc, br, now, job, "couldn't get to the " .. tostring(job.kind), CANT_REACH)
        end
        if job.kind == "fire" then
            local skip = {}
            for _, it in ipairs(job.items) do skip[it] = true end
            local act, what = fireStep(npc, job.stove, skip)
            if act then
                npc:faceThisObject(job.stove)
                ctx.setState(br, role, now, "cook", "(seeing to the fire)")
                queue(act)
                LOS.log("COOK npc=%d %s", id, what)
                if act.Type == "ISBBQToggle" then Ck.noteLit(job.stove, id, true) end
                job.fireTries = (job.fireTries or 0) + 1
                if job.fireTries > 8 then return failed(id, npc, br, now, job, "the fire wouldn't get going", NO_LIGHT) end
                return true
            end
            if what then return failed(id, npc, br, now, job, "the fire: " .. tostring(what), what) end
        end
        local n = 0
        for _, it in ipairs(job.items) do
            if toHand(npc, it) and job.stoveContainer:hasRoomFor(npc, it) then
                move(it, job.stoveContainer)
                n = n + 1
            end
        end
        if n == 0 then
            return failed(id, npc, br, now, job, string.format("none of the %d thing(s) to hand to put on the %s", #job.items,
                tostring(job.kind)), nil)
        end
        if job.kind == "stove" and not job.stove:Activated() then job.stove:setActivated(true) end
        Ck.noteLit(job.stove, id)
        job.stage, job.since = "watch", now
        npc:faceThisObject(job.stove)
        LOS.say(npc, START)
        LOS.log("COOK npc=%d puts %d things on the %s", id, n, job.kind)
        return true
    end

    if job.stage == "watch" then
        ctx.setState(br, role, now, "cook", "(at the stove)")
        local waiting, done = 0, {}
        for _, it in ipairs(job.items) do
            if job.stoveContainer:contains(it) then
                if cookedNow(it) then table.insert(done, it) else waiting = waiting + 1 end
            end
        end
        for _, it in ipairs(done) do
            move(it, npc:getInventory())
            it:getModData().LOS_Haul = true
            if not (instanceof(it, "Food") and it:isBurnt()) then
                LOS.Skills.addXp(npc, Perks.Cooking, XP_EACH, false)
            end
        end

        if waiting > 0 and now - job.since < COOK_MAX_MS then
            if LOS.Behaviours then LOS.Behaviours.waiting(br, now, "the stove") end
            return true
        end

        Ck.doneWith(job.stove, id)
        if waiting > 0 then Ck.noteLeft(job.stoveSquare, nil) end
        local carriedN = 0
        for _, it in ipairs(job.items) do if npc:getInventory():contains(it) then carriedN = carriedN + 1 end end
        LOS.log("COOK npc=%d takes %d cooked things off the %s%s", id, carriedN, job.kind, waiting > 0 and " (gave up on the rest)" or "")

        if carriedN == 0 then return failed(id, npc, br, now, job, "nothing to take off the " .. tostring(job.kind), nil) end
        cameGood(br)
        if job.own then return ownMeal(id, npc, br, job, now) end
        if not toServe(npc, job) then br.cookJob = nil; return false end
        return true
    end


    local r = LOS.Objectives.walkTo(npc, br, role, now, ctx, job, "cook", "to the fridge")
    if r == "busy" then return true end
    br.cookJob = nil


    if r == "failed" then return failed(id, npc, br, now, job, "couldn't get to the meals container", nil) end
    local n = 0
    local all = {}
    for _, it in ipairs(job.items or {}) do all[#all + 1] = it end
    for _, it in ipairs(job.serveNext or {}) do all[#all + 1] = it end
    for _, it in ipairs(all) do
        if npc:getInventory():contains(it) and job.dest:hasRoomFor(npc, it) then
            it:getModData().LOS_Haul = nil
            move(it, job.dest)
            n = n + 1
        end
    end


    if n == 0 and #all > 0 then return failed(id, npc, br, now, job, "the meals container is full", nil) end
    if n > 0 then
        LOS.say(npc, READY)
        LOS.log("COOK npc=%d puts %d cooked things away for the group", id, n)
        if LOS.Morale then LOS.Morale.bump(rec, 1, "cooked for the group") end
    end
    return true
end








local LIT_MOST_HOURS = 6
local SOON_HOURS = 0.5
local function litList()
    local d = LOS.Records and LOS.Records.data()
    if not d then return nil end
    d.litStoves = d.litStoves or {}
    return d.litStoves
end
local function litKey(obj)
    local sq = obj:getSquare()
    return sq and (sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()) or nil
end
local function isOn(obj)
    if instanceof(obj, "IsoStove") then return obj:Activated() end
    return obj.isPropaneBBQ ~= nil and obj:isPropaneBBQ() and obj:isLit()
end

local function cooksOf(l)
    if not l.cooks then
        l.cooks = {}
        if l.id then l.cooks[tostring(l.id)] = l.at or getGameTime():getWorldAgeHours() end
        if l.soon then l.soonAt = l.at end
        l.id, l.at, l.soon = nil, nil, nil
    end
    return l.cooks
end

function Ck.noteLit(obj, id, soon)
    local list, key = litList(), litKey(obj)
    if not (list and key and (soon or isOn(obj))) then return end
    local hours = getGameTime():getWorldAgeHours()
    local l = list[key] or {}
    list[key] = l
    cooksOf(l)[tostring(id)] = hours
    l.soonAt = soon and hours or nil
end
function Ck.switchOff(obj)
    if instanceof(obj, "IsoStove") then
        if obj:Activated() then obj:setActivated(false) end
    elseif obj.isPropaneBBQ ~= nil and obj:isPropaneBBQ() and obj:isLit() then
        obj:toggle()
        obj:sendObjectChange(IsoObjectChange.STATE)
    end
    local list, key = litList(), litKey(obj)
    if list and key then list[key] = nil end
end


function Ck.doneWith(obj, id)
    local list, key = litList(), litKey(obj)
    local l = list and key and list[key]
    if l then
        local cooks = cooksOf(l)
        cooks[tostring(id)] = nil
        for _ in pairs(cooks) do return false end
    end
    Ck.switchOff(obj)
    return true
end
local function cookerAt(sq)
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        if (instanceof(o, "IsoStove") and not o:isMicrowave()) or (o.isPropaneBBQ ~= nil and o:isPropaneBBQ()) then return o end
    end
    return nil
end
function Ck.sweep()
    local list = litList()
    if not list then return end
    local hours = getGameTime():getWorldAgeHours()
    for key, l in pairs(list) do
        local x, y, z = string.match(key, "^(%-?%d+),(%-?%d+),(%-?%d+)$")
        local sq = x and getCell():getGridSquare(tonumber(x), tonumber(y), tonumber(z))
        if not x then
            list[key] = nil
        elseif sq then
            local obj = cookerAt(sq)
            local cooks = cooksOf(l)
            if not obj or not isOn(obj) then
                if not (obj and l.soonAt and hours - l.soonAt < SOON_HOURS) then list[key] = nil end
            else

                local left, lastId, lastWhy = 0, nil, nil
                for sid, at in pairs(cooks) do
                    local cid = tonumber(sid)
                    local body = cid and LOS.Bodies and LOS.Bodies.byId and LOS.Bodies.byId[cid]
                    local br = cid and LOS.Brain and LOS.Brain.state and LOS.Brain.state[cid]
                    local job = br and br.cookJob
                    local why = nil
                    if not body or body:isDead() then
                        why = "its cook is gone"
                    elseif not job or not job.stove or litKey(job.stove) ~= key then
                        why = "its cook stopped cooking there"
                    elseif hours - (at or hours) >= LIT_MOST_HOURS then
                        why = "on too long"
                    end
                    if why then
                        cooks[sid] = nil
                        lastId, lastWhy = sid, why
                    else
                        left = left + 1
                    end
                end
                if left == 0 then
                    Ck.noteLeft(sq, nil)
                    Ck.switchOff(obj)
                    LOS.log("COOK switched off the cooker at %s that npc=%s left on (%s)", key, tostring(lastId), lastWhy or "nobody cooking on it")
                end
            end
        end
    end
end
Events.EveryOneMinute.Add(Ck.sweep)




local function cookTick(run, step, npc)
    local br, job = run.br, run.plan
    if br.cookJob == job then
        local busy = stepJob(run.id, npc, br, run.rec, run.role, run.cur, run.now, run.ctx, run.own)
        if br.cookJob == job then return busy and "busy" or "yield" end
    end
    if job.failedWhy then return "failed", job.failedWhy end
    return "done"
end

local function runCook(id, npc, br, rec, role, cur, now, ctx, own)
    local job = br.cookJob
    if not job then
        local busy = stepJob(id, npc, br, rec, role, cur, now, ctx, own)
        if not br.cookJob then return busy end
        LOS.Steps.start(npc, br, { kind = "cook", why = own and "for itself" or "for the group", plan = br.cookJob,
                                   steps = { { move = "own", tick = cookTick, what = "the batch" } } }, now)
        return busy
    end
    local run = LOS.Steps.current(br, "cook")
    if not run or run.plan ~= job then
        run = LOS.Steps.start(npc, br, { kind = "cook", why = (job.own and "for itself" or "for the group") .. ", taken up again",
                                         plan = job, steps = { { move = "own", tick = cookTick, what = "the batch" } } }, now)
    end
    run.id, run.br, run.rec, run.role, run.cur, run.now, run.ctx, run.own = id, br, rec, role, cur, now, ctx, own
    return LOS.Steps.step(npc, br, role, now, ctx)
end


function Ck.step(id, npc, br, rec, role, cur, now, ctx)
    return runCook(id, npc, br, rec, role, cur, now, ctx, false)
end





function Ck.wants(c)
    local br, npc = c.br, c.npc
    if br.cookJob and br.cookJob.own then return true end
    if c.rec and c.rec.order and c.rec.order.kind == "cook" then return false end
    if npc:getVehicle() or c.now < (br.cookSelfAt or 0) then return false end
    if npc:getStats():get(CharacterStat.HUNGER) < SELF_HUNGER then return false end
    if LOS.Needs and LOS.Needs.readyFood and LOS.Needs.readyFood(npc) then return false end
    return true
end

function Ck.selfStep(c, ctx)
    return runCook(c.id, c.npc, c.br, c.rec, c.role, c.cur, c.now, ctx, true)
end

return Ck
