-- LOS 1993 - Better Base Chores
-- Supplies seen as they are:
--  1. The group's food (and water) count takes in every container in the base,
--     pantries and fridges too, not just the group's storage. They no longer say
--     they're running out of food with full kitchen cupboards.
--  2. A survivor who needs a drink or food and finds nothing in the group's
--     storage also looks in the fridges and every other container in the base,
--     nearest first, before anything else.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Supply"
require "LastOnesStanding/LOS_Needs"
require "LastOnesStanding/LOS_Orders"
require "LastOnesStanding/LOSQ_MatAsk"
require "LastOnesStanding/LOSQ_Cans"
require "LastOnesStanding/LOSQ_Boxes"

local LOS = LastOnesStanding
if LOS.QSupplies then return LOS.QSupplies end
local Q = {}
LOS.QSupplies = Q
local C = LOS.QCans
local Bx = LOS.QBoxes

-- 1. Count the base's food and water everywhere in it --------------------------

local St = LOS.Storage
local counting = false
if St and St.eachStore and not Q.storeHooked then
    Q.storeHooked = true
    local original = St.eachStore
    St.eachStore = function(fn)
        if not counting then return original(fn) end
        local seen, boxSeen = {}, {}
        local function addBoxes(c, depth)
            if not (c and C) or boxSeen[c] then return end
            boxSeen[c] = true
            local items = c:getItems()
            for i = 0, items:size() - 1 do
                local it = items:get(i)
                local info = C.info(it)
                if info then
                    for _, o in ipairs(info.outputs) do
                        local worth, meal = C.foodWorth(o.script)
                        Q.boxFood = (Q.boxFood or 0) + worth * o.n
                        if meal then Q.boxMeals = (Q.boxMeals or 0) + o.n end
                        local drink = C.drinkWorth(o.script)
                        Q.boxWater = (Q.boxWater or 0) + drink * o.n
                    end
                end
                local bi = Bx and Bx.info(it) or nil
                if bi then
                    if bi.use == "bandage" then
                        Q.boxBandage = (Q.boxBandage or 0) + bi.n
                        Q.boxFirstAid = (Q.boxFirstAid or 0) + 1
                    elseif bi.use == "antibiotics" or bi.use == "suture" or bi.use == "medical" then
                        Q.boxMedical = (Q.boxMedical or 0) + bi.n
                        Q.boxFirstAid = (Q.boxFirstAid or 0) + 1
                    end
                end
                if depth < 2 and instanceof(it, "InventoryContainer") then
                    addBoxes(it:getItemContainer(), depth + 1)
                end
            end
        end
        local n = original(function(c)
            seen[c] = true
            fn(c)
            addBoxes(c, 0)
        end)
        local stores = n
        for _, e in ipairs(LOS.MatAsk and LOS.MatAsk.baseContainers() or {}) do
            if not seen[e.c] then
                seen[e.c] = true
                n = n + 1
                fn(e.c)
                addBoxes(e.c, 0)
            end
        end
        Q.lastCount = { stores = stores, extra = n - stores }
        return n
    end
end

local Su = LOS.Supply
if Su and Su.count and not Q.countHooked then
    Q.countHooked = true
    local original = Su.count
    Su.count = function(...)
        Q.boxFood, Q.boxMeals, Q.boxWater = 0, 0, 0
        Q.boxBandage, Q.boxMedical, Q.boxFirstAid = 0, 0, 0
        counting = true
        local ok, s = pcall(original, ...)
        counting = false
        if not ok then
            print("[LOSQ] supply count error: " .. tostring(s))
            return nil
        end
        if s then
            s.food = (s.food or 0) + (Q.boxFood or 0)
            s.meals = (s.meals or 0) + (Q.boxMeals or 0)
            s.water = (s.water or 0) + (Q.boxWater or 0)
            s.bandage = (s.bandage or 0) + (Q.boxBandage or 0)
            s.medical = math.max(0, (s.medical or 0) + (Q.boxMedical or 0) - (Q.boxFirstAid or 0))
            local bkey = string.format("%.1f|%d|%d|%d|%d", Q.boxFood or 0, Q.boxMeals or 0, Q.boxWater or 0,
                Q.boxBandage or 0, Q.boxMedical or 0)
            if bkey ~= Q.boxKey then
                Q.boxKey = bkey
                if (Q.boxFood or 0) > 0 or (Q.boxWater or 0) > 0 or (Q.boxBandage or 0) > 0 or (Q.boxMedical or 0) > 0 then
                    LOS.log("QOL SUPPLY boxes in the base count as %.1f food, %d meals, %d drinks, %d bandages, %d medical",
                        Q.boxFood or 0, Q.boxMeals or 0, Q.boxWater or 0, Q.boxBandage or 0, Q.boxMedical or 0)
                end
            end
        end
        -- QOL log: the count, when it changes
        local c = Q.lastCount
        if s and c then
            local key = string.format("%.0f|%d|%d", s.food or 0, c.stores, c.extra)
            if key ~= Q.lastCountKey then
                Q.lastCountKey = key
                LOS.log("QOL SUPPLY food counted in %d group containers + %d other containers in the base: %.1f food, %.1f days (%d people), %d water",
                    c.stores, c.extra, s.food or 0, (Su.foodDays and Su.foodDays()) or 0, (Su.people and Su.people()) or 0, s.water or 0)
            end
        end
        return s
    end
end

-- 2. Drinks and food from anywhere in the base ---------------------------------

if St and St.resupplySource and St.resupplyPicks and not Q.resupplyHooked then
    Q.resupplyHooked = true
    local original = St.resupplySource
    St.resupplySource = function(npc, needs, avoid, range)
        local o, c, sq, picks, door = original(npc, needs, avoid, range)
        if o or not (needs and (needs.water or needs.food)) or not LOS.MatAsk then return o, c, sq, picks, door end
        if not (St.inBase and St.inBase(npc:getX(), npc:getY())) then return nil end
        local nx, ny = npc:getX(), npc:getY()
        local list = {}
        for _, e in ipairs(LOS.MatAsk.baseContainers()) do
            if e.sq and not (avoid and avoid[e.c]) and not (St.cooksIn and St.cooksIn(e.c)) then
                local d = IsoUtils.DistanceTo(nx, ny, e.sq:getX() + 0.5, e.sq:getY() + 0.5)
                if not range or d <= range then list[#list + 1] = { e = e, d = d } end
            end
        end
        table.sort(list, function(a, b) return a.d < b.d end)
        for _, x in ipairs(list) do
            local p = St.resupplyPicks(npc, x.e.c, needs)
            if p and #p > 0 then
                LOS.log("QOL SUPPLY npc=%s takes %s from the %s at %d,%d (not the group's storage)", tostring(LOS.idOf(npc)),
                    needs.water and "a drink" or "food", tostring(x.e.c:getType()), x.e.sq:getX(), x.e.sq:getY())
                return x.e.obj, x.e.c, x.e.sq, p
            end
        end
        return nil
    end
end

-- (Alcohol not counting for thirst, and ammo boxes in "Low on ammo", are in the
-- original mod since its December 15 update.)

return Q
