-- Better Chores - A Last Ones Standing Submod
-- Stock targets: how many logs, planks and bottles of water the group wants to
-- keep at the base, how many litres of non-alcoholic drinks (water in any
-- container included), bandages, disinfectant and litres of fuel. The wood,
-- planks and fetch-water chores stop once the base holds that many and go back
-- to work when the stock drops below it again. Bandages and disinfectant are
-- looked for while below their target. While fuel stock is at or below its
-- target, the upkeep chore does not take fuel from base storage. The player
-- sets them in the "Your base" right-click menu.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Orders"
require "LastOnesStanding/LOSQ_BaseIndex"

local LOS = LastOnesStanding
local T = {}
LOS.QTargets = T

local COUNT_MS = 20000      -- a count is reused for this long
local PILE = 4              -- things on the floor this close to a storage count too

-- default: the target a new game starts with; 0 means no limit
T.KINDS = {
    { key = "logs",   label = "Logs",   options = { 10, 20, 40, 80 },  default = 20 },
    { key = "planks", label = "Planks", options = { 20, 40, 80, 160 }, default = 40 },
    { key = "water",  label = "Drinks", unit = "litres", options = { 10, 25, 50, 100 }, default = 0 },
    { key = "bandages", label = "Bandages", options = { 5, 10, 20, 40 }, default = 0 },
    { key = "disinfectant", label = "Disinfectant", options = { 2, 5, 10, 20 }, default = 0 },
    { key = "fuel", label = "Fuel", unit = "litres", options = { 10, 20, 40, 80 }, default = 0 },
}
local byKey = {}
for _, k in ipairs(T.KINDS) do byKey[k.key] = k end

local function faction() return LOS.Orders and LOS.Orders.playerFaction() or nil end

-- Litres of something to drink for thirst in this item: water in any container,
-- juice, soda, milk... Nothing empty, poisonous, tainted or alcoholic.
local function alcoholic(fc)
    local ok, a = pcall(function()
        local p = fc:getProperties()
        return p and p.getAlcohol and p:getAlcohol() or 0
    end)
    return ok and (a or 0) > 0
end

local function drinkLitres(it)
    local fc = it:getFluidContainer()
    if not fc or fc:isEmpty() then return 0 end
    if fc:isPoisonous() or fc:isTainted() then return 0 end
    if alcoholic(fc) then return 0 end
    local p = fc:getProperties()
    if not p or p:getThirstChange() >= 0 then return 0 end
    return fc:getAmount() or 0
end

-- Each test returns how much an item adds to the count (0 for nothing).
local TESTS = {
    logs   = function(it) return (it:getFullType() == "Base.Log" and not it:getModData().LOS_WallSite) and 1 or 0 end,
    planks = function(it) return (it:getFullType() == "Base.Plank" and not it:getModData().LOS_WallSite) and 1 or 0 end,
    water  = drinkLitres,
    bandages = function(it)
        return (it:isCanBandage() and not string.find(it:getType(), "Dirty", 1, true)) and 1 or 0
    end,
    disinfectant = function(it)
        return (instanceof(it, "DrainableComboItem") and it:getAlcoholPower() > 0) and 1 or 0
    end,
    fuel = function(it)
        local fc = it:getFluidContainer()
        if not fc or fc:isEmpty() or not (Fluid and Fluid.Petrol) or not fc:isPureFluid(Fluid.Petrol) then return 0 end
        return fc:getAmount() or 0
    end,
}

-- The target for a kind: a number, 0 for no limit.
function T.get(key)
    local k = byKey[key]
    if not k then return 0 end
    local f = faction()
    local v = f and f.qolTargets and f.qolTargets[key]
    if v == nil then v = k.default end
    return v or 0
end

local cache = {}

function T.set(key, n)
    local f = faction()
    if not (f and byKey[key]) then return end
    f.qolTargets = f.qolTargets or {}
    f.qolTargets[key] = n or 0
    cache = {}
    LOS.log("QOL TARGET %s: keep %s at the base", key, (n and n > 0) and tostring(n) or "no limit")
end

local function countIn(container, test, depth)
    local n = 0
    local items = container:getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        n = n + test(it)
        if depth < 2 and instanceof(it, "InventoryContainer") then n = n + countIn(it:getItemContainer(), test, depth + 1) end
    end
    return n
end

local function floorAt(sq, test)
    local n = 0
    local wos = sq:getWorldObjects()
    for i = 0, (wos and wos:size() or 0) - 1 do
        local item = wos:get(i):getItem()
        if item then n = n + test(item) end
    end
    return n
end

-- The rest of the base is counted by the shared look over it (LOSQ_BaseIndex),
-- spread over many frames.
local Index = LOS.QBaseIndex
if Index then
    for key, test in pairs(TESTS) do Index.addCounter("target:" .. key, test) end
end

-- How many of a kind the group has (litres for drinks and fuel). The group's
-- storage and the woodpile around it are counted now, since chores fill them;
-- every other container in the base (not private boxes or stoves) and the floor
-- inside the base come from the shared look, at most REFRESH_MS old.
function T.count(key)
    local test = TESTS[key]
    if not test then return 0 end
    local now = getTimestampMs()
    local c = cache[key]
    if c and now < c.untilMs then return c.n end
    local St = LOS.Storage
    local n, seenC, seenSq = 0, {}, {}
    local cell = getCell()
    for _, e in ipairs(St.containers and St.containers() or {}) do
        if e.c and not seenC[e.c] then
            seenC[e.c] = true
            n = n + countIn(e.c, test, 0)
        end
        if e.sq then
            for dx = -PILE, PILE do
                for dy = -PILE, PILE do
                    local sq = cell:getGridSquare(e.sq:getX() + dx, e.sq:getY() + dy, e.sq:getZ())
                    local k = sq and (sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ())
                    if sq and not seenSq[k] then
                        seenSq[k] = true
                        n = n + floorAt(sq, test)
                    end
                end
            end
        end
    end
    local index = Index and Index.get()
    local ck = "target:" .. key
    for _, e in ipairs(index and index.containers or {}) do
        if not seenC[e.c] and e.counts and e.counts[ck] then n = n + e.counts[ck] end
    end
    for k, counts in pairs(index and index.floor or {}) do
        if not seenSq[k] and counts[ck] then n = n + counts[ck] end
    end
    cache[key] = { n = n, untilMs = now + COUNT_MS }
    return n
end

-- True when the base already holds the target for this kind. A survivor sent to
-- chop trees by the materials question (LOS.MatAsk) ignores the log target.
function T.reached(key, id)
    local want = T.get(key)
    if want <= 0 then return false end
    if key == "logs" and id then
        local f = faction()
        if f and f.matChop and f.matChop.id == id then return false end
    end
    local have = T.count(key)
    if have >= want then
        LOS.log("QOL TARGET %s reached: %.1f at the base, target %d", key, have, want)
        return true, have, want
    end
    return false, have, want
end

-- Text for the menu: "Logs: 12 of 20", "Drinks: 12.5 of 25 litres" or "Logs: 12 (no limit)".
local function amount(k, n)
    if k.unit then return string.format("%.1f", n) end
    return string.format("%d", math.floor(n + 0.5))
end

function T.line(key)
    local k = byKey[key]
    local want, have = T.get(key), T.count(key)
    local unit = k.unit and (" " .. k.unit) or ""
    if want > 0 then return string.format("%s: %s of %d%s", k.label, amount(k, have), want, unit) end
    return string.format("%s: %s%s (no limit)", k.label, amount(k, have), unit)
end

-- Bandages and disinfectant: while below the set target, survivors still value
-- them when they find them; at or above it they are not a priority.
require "LastOnesStanding/LOS_Supply"
local Su = LOS.Supply
if Su and type(Su.want) == "function" and not T.wantHooked then
    T.wantHooked = true
    local originalWant = Su.want
    Su.want = function(item, kind)
        if kind == "medical" and item then
            if TESTS.bandages(item) > 0 then
                local want = T.get("bandages")
                if want > 0 then return T.count("bandages") < want and 2 or nil end
            elseif TESTS.disinfectant(item) > 0 then
                local want = T.get("disinfectant")
                if want > 0 then return T.count("disinfectant") < want and 2 or nil end
            end
        end
        return originalWant(item, kind)
    end
end

-- Fuel: while the stock is at or below the set target, the upkeep chore does
-- not take fuel from the base's storage. Fuel already carried, borrowed from
-- someone, siphoned or pumped is still used. A job already under way finishes.
require "LastOnesStanding/LOS_Base"
local Ba = LOS.Base
if Ba and type(Ba.upkeepStep) == "function" and not T.upkeepHooked then
    T.upkeepHooked = true

    local function isPetrol(it)
        local fc = it and it:getFluidContainer()
        return fc ~= nil and not fc:isEmpty() and Fluid and Fluid.Petrol and fc:isPureFluid(Fluid.Petrol)
    end

    -- True when the original upkeep would pick a can of petrol out of the base.
    local function takesStoredFuel(npc, br, now)
        if npc:getInventory():getFirstEvalRecurse(isPetrol) then return false end
        local list, seen = {}, {}
        local function add(obj, c, sq)
            if not (obj and c) or seen[c] then return end
            seen[c] = true
            local it = c:getFirstEvalRecurse(isPetrol)
            if it then list[#list + 1] = { obj = obj, c = c, sq = sq, item = it } end
        end
        local o, c, sq = LOS.Storage.target()
        add(o, c, sq)
        for _, e in ipairs(LOS.Storage.containers()) do add(e.obj, e.c, e.sq) end
        if #list == 0 then return false end
        return (LOS.Steps and LOS.Steps.source and LOS.Steps.source(npc, br, list, now, "the gas")) ~= nil
    end

    local originalUpkeep = Ba.upkeepStep
    Ba.upkeepStep = function(id, npc, br, rec, role, cur, now, ctx)
        local want = T.get("fuel")
        if want > 0 and not (br and br.upkeep) and not cur and T.count("fuel") <= want
                and takesStoredFuel(npc, br, now) then
            if br then br.upkeepIdleUntil = now + 120000 end
            return false
        end
        return originalUpkeep(id, npc, br, rec, role, cur, now, ctx)
    end
end

return T
