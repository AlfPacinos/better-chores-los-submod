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

local LOS = LastOnesStanding
local Q = {}
LOS.QSupplies = Q

-- 1. Count the base's food and water everywhere in it --------------------------

local St = LOS.Storage
local counting = false
if St and St.eachStore and not Q.storeHooked then
    Q.storeHooked = true
    local original = St.eachStore
    St.eachStore = function(fn)
        if not counting then return original(fn) end
        local seen = {}
        local n = original(function(c)
            seen[c] = true
            fn(c)
        end)
        local stores = n
        for _, e in ipairs(LOS.MatAsk and LOS.MatAsk.baseContainers() or {}) do
            if not seen[e.c] then
                seen[e.c] = true
                n = n + 1
                fn(e.c)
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
        counting = true
        local ok, s = pcall(original, ...)
        counting = false
        if not ok then
            print("[LOSQ] supply count error: " .. tostring(s))
            return nil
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
