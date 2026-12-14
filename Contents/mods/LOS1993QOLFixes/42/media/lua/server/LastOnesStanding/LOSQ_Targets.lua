-- Better Chores - A Last Ones Standing Submod
-- Stock targets: how many logs, planks and bottles of water the group wants to
-- keep at the base, and how many litres of non-alcoholic drinks (water in any
-- container included). The wood, planks and fetch-water chores stop once the base
-- holds that many and go back to work when the stock drops below it again.
-- The player sets them in the "Your base" right-click menu.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Orders"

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

-- How many of a kind the group has (litres for drinks): group storage, every other container in the
-- base (not private boxes or stoves), the floor inside the base and the woodpile
-- around each storage.
function T.count(key)
    local test = TESTS[key]
    if not test then return 0 end
    local now = getTimestampMs()
    local c = cache[key]
    if c and now < c.untilMs then return c.n end
    local St = LOS.Storage
    local n, seenC, seenSq = 0, {}, {}
    local floor = true
    local function square(sq)
        local k = sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()
        if seenSq[k] then return end
        seenSq[k] = true
        if floor then n = n + floorAt(sq, test) end
    end
    for _, e in ipairs(St.containers and St.containers() or {}) do
        if e.c and not seenC[e.c] then
            seenC[e.c] = true
            n = n + countIn(e.c, test, 0)
        end
        if floor and e.sq then
            local cell = getCell()
            for dx = -PILE, PILE do
                for dy = -PILE, PILE do
                    local sq = cell:getGridSquare(e.sq:getX() + dx, e.sq:getY() + dy, e.sq:getZ())
                    if sq then square(sq) end
                end
            end
        end
    end
    local b = St.base and St.base()
    if b and b.parts then
        LOS.eachSquare(b.parts, function(sq)
            square(sq)
            local objs = sq:getObjects()
            for i = 0, (objs and objs:size() or 0) - 1 do
                local o = objs:get(i)
                for ci = 0, o:getContainerCount() - 1 do
                    local ct = o:getContainerByIndex(ci)
                    if ct and not seenC[ct] then
                        seenC[ct] = true
                        local mark = St.markOf and St.markOf(o, ci)
                        local private = type(mark) == "table" and mark.private
                        local cooks = St.cooksIn and St.cooksIn(ct)
                        if not private and not cooks then n = n + countIn(ct, test, 0) end
                    end
                end
            end
            return false
        end)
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

return T
