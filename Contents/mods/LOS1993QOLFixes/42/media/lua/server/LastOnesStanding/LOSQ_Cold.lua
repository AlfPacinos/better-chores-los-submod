-- Better Chores - A Last Ones Standing Submod
-- Fridges and freezers for perishables. When survivors put food away:
--   * raw meat and fish (anything raw that is dangerous uncooked and can be
--     frozen) go to a working freezer first, then a working fridge;
--   * other perishable food (fresh food, cooked meals, food to use first) goes
--     to a working fridge first, then a working freezer;
--   * this comes before a shelf marked for that food: the shelf only gets it
--     when no working fridge or freezer in the base has room;
--   * canned and dry food are left to the shelves, as before.
-- The cook already thaws frozen food in a fridge before cooking with it.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"

local LOS = LastOnesStanding
local St = LOS.Storage
if not St or St.LOSQ_cold then return end
local function sb(name)
    return not (SandboxVars and SandboxVars.LOS1993QOLFixes and SandboxVars.LOS1993QOLFixes[name] == false)
end
if not sb("EnableColdStorage") then
    print("[LOSQ] cold storage disabled by sandbox option")
    return
end
St.LOSQ_cold = true

local Q = {}
LOS.QCold = Q

-- "freezer" for raw meat and fish, "fridge" for everything else perishable
function Q.first(item)
    if item and instanceof(item, "Food") and not item:isCooked() and item:canBeFrozen() and item:isbDangerousUncooked() then
        return "freezer"
    end
    return "fridge"
end

local function room(c, item)
    if not item then return true end
    local ok, fits = pcall(function()
        local free = c:getCapacityWeight() - c:getContentsWeight()
        return free >= item:getUnequippedWeight()
    end)
    return not ok or fits
end

-- The nearest working fridge or freezer in the base with room for the item,
-- preferring the kind Q.first picks. Returns obj, container, square or nil.
function Q.coldFor(item, x, y, skip)
    local first = Q.first(item)
    local best, bestRank, bestD = nil, nil, nil
    for _, e in ipairs(St.coldPlaces and St.coldPlaces() or {}) do
        local c = e.c
        if c:isPowered() and not (skip and skip(c)) and room(c, item) then
            local rank = c:getType() == first and 1 or 2
            local d = (e.x - x) * (e.x - x) + (e.y - y) * (e.y - y)
            if not bestRank or rank < bestRank or (rank == bestRank and d < bestD) then
                best, bestRank, bestD = e, rank, d
            end
        end
    end
    if best then return best.obj, best.c, best.sq end
    return nil
end

local original = St.placeFor
function St.placeFor(typeKey, x, y, item, skip)
    if typeKey and St.perishable(typeKey) and x and y then
        local o, c, sq = Q.coldFor(item, x, y, skip)
        if o then
            Q.note(item, c)
            return o, c, sq, "cold"
        end
    end
    return original(typeKey, x, y, item, skip)
end

-- Ready-to-eat meals that keep (non-perishable) go to the cans/dry food
-- storage instead of taking the perishable "use first and meals" space.
if type(St.typeOf) == "function" then
    local originalTypeOf = St.typeOf
    St.typeOf = function(item)
        local t = originalTypeOf(item)
        if t == "usefirst" and item and instanceof(item, "Food") then
            local off = (type(item.getOffAgeMax) == "function") and item:getOffAgeMax() or 0
            if off >= 1000000 then return "dryfood" end
        end
        return t
    end
end

-- QOL log: say once per item type where perishables are sent
local said = {}
function Q.note(item, c)
    if not (item and c) then return end
    local t = item:getFullType() .. ">" .. tostring(c:getType())
    if said[t] then return end
    said[t] = true
    LOS.log("QOL COLD %s goes in the %s (%s first)", item:getFullType(), tostring(c:getType()), Q.first(item))
end

return Q
