-- Better Chores - boxes of cans and drinks count as supplies.
-- A box (for example Base.TinnedBeans_Box, Base.CannedMilk_Box,
-- Base.WaterRationCan_Box) is a normal item, not Food. The game opens it with a
-- recipe into 6 cans. This helper finds such boxes, checks whether a survivor
-- can open one of the contents with what it carries, and gives the food and
-- drink worth of the contents.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Ammo"

local LOS = LastOnesStanding
local C = {}
if LOS.QCans then return LOS.QCans end
LOS.QCans = C

local infos = {}
local canRecipes = {}
local resultCache = {}

local function baseFood(script)
    return script and script.isItemType ~= nil and script:isItemType(ItemType.FOOD)
end

-- Script food values are in percent (for example -24). The game item methods
-- use the same scale as the hunger and thirst stats (for example 0.24).
local function scriptHunger(script)
    local h = script and script.getHungerChange and script:getHungerChange() or 0
    return h and -h / 100 or 0
end

local function scriptThirst(script)
    local t = script and script.getThirstChange and script:getThirstChange() or 0
    return t and -t / 100 or 0
end

function C.thirst(script)
    return scriptThirst(script)
end

local function cantEat(script)
    return script and script.isCantEat ~= nil and script:isCantEat()
end

local function dangerous(script)
    return script and script.isDangerousUncooked ~= nil and script:isDangerousUncooked()
end

local function readyOutput(script)
    return baseFood(script) and not cantEat(script) and not dangerous(script)
        and (scriptHunger(script) > 0 or scriptThirst(script) > 0)
end

-- Water ration cans have an opening recipe with no item output: the game adds
-- the water on create. Treat such cans as drinks.
local function waterOnly(script)
    if not (script and script.getType) then return false end
    if string.find(tostring(script:getType()), "Water", 1, true) then return true end
    local A = LOS.Ammo
    if A and A.recipesOpening then
        local ok, list = pcall(A.recipesOpening, script)
        if ok and list then
            for _, r in ipairs(list) do
                local n = r.getName and r:getName() or ""
                if string.find(tostring(n), "Water", 1, true) then return true end
            end
        end
    end
    return false
end

-- The food/drink item scripts a recipe makes from this can.
local function canResults(script)
    if not (script and script.getFullName) then return {} end
    local ft = script:getFullName()
    local known = resultCache[ft]
    if known ~= nil then return known end
    local out = {}
    local A = LOS.Ammo
    if A and A.recipesOpening and A.recipeMakes then
        pcall(function()
            for _, r in ipairs(A.recipesOpening(script)) do
                for _, o in ipairs(A.recipeMakes(r, script) or {}) do
                    if baseFood(o.item) then out[#out + 1] = o.item end
                end
            end
        end)
    end
    resultCache[ft] = out
    return out
end

local function givesFood(script)
    if not baseFood(script) then return false end
    if scriptHunger(script) > 0 and not cantEat(script) then return true end
    for _, s in ipairs(canResults(script)) do
        if scriptHunger(s) > 0 and not cantEat(s) then return true end
    end
    return false
end

local function givesDrink(script)
    if not baseFood(script) then return false end
    if scriptThirst(script) > 0 and not cantEat(script) then return true end
    if waterOnly(script) then return true end
    for _, s in ipairs(canResults(script)) do
        if scriptThirst(s) > 0 and not cantEat(s) then return true end
    end
    return false
end

local function isFoodScript(script)
    return baseFood(script) and (cantEat(script) or givesFood(script))
end

-- Recipes that open a sealed can into food or drink, cached per can type.
-- The packaging recipe (can -> box) is left out because its output is not food.
local function recipesForCan(script)
    if not (script and script.getFullName) then return {} end
    local ft = script:getFullName()
    local known = canRecipes[ft]
    if known ~= nil then return known end
    local out = {}
    local A = LOS.Ammo
    if A and A.recipesOpening and A.recipeMakes then
        pcall(function()
            for _, r in ipairs(A.recipesOpening(script)) do
                local outs = A.recipeMakes(r, script) or {}
                local good = false
                if #outs == 0 then
                    good = waterOnly(script)
                else
                    for _, o in ipairs(outs) do
                        if readyOutput(o.item) then
                            good = true
                            break
                        end
                    end
                end
                if good then out[#out + 1] = r end
            end
        end)
    end
    canRecipes[ft] = out
    return out
end

function C.openable(script)
    return #recipesForCan(script) > 0
end

function C.isDrink(script)
    return givesDrink(script)
end

function C.drinkReady(script)
    return baseFood(script) and not cantEat(script) and scriptThirst(script) > 0 and not dangerous(script)
end

local function trivialScript(script, cant)
    local ft = script.getFoodType and script:getFoodType() or nil
    if ft == "Tea" or ft == "Coffee" or ft == "Sugar" then return true end
    local h = scriptHunger(script)
    if cant then return h > 0 and h < 0.03 end
    return h < 0.03
end

-- Boxes whose opening recipe makes a food or drink item. Cached per item type.
function C.info(item)
    if not (item and item.getFullType and item.getScriptItem) then return nil end
    local ft = item:getFullType()
    local known = infos[ft]
    if known ~= nil then
        if known == false then return nil end
        return known
    end
    infos[ft] = false
    if instanceof(item, "Food") or instanceof(item, "InventoryContainer") then return nil end
    local script = item:getScriptItem()
    if not script then return nil end
    local A = LOS.Ammo
    if not (A and A.recipesOpening and A.recipeMakes) then return nil end
    local ok, info = pcall(function()
        for _, r in ipairs(A.recipesOpening(script)) do
            local outs = A.recipeMakes(r, script)
            local good, total = {}, 0
            for _, o in ipairs(outs or {}) do
                local s = o.item
                local food, drink = givesFood(s), givesDrink(s)
                if isFoodScript(s) or drink then
                    good[#good + 1] = { script = s, n = o.n or 1, food = food, drink = drink }
                    total = total + (o.n or 1)
                end
            end
            if #good > 0 then
                return { recipe = r, outputs = good, n = total }
            end
        end
        return nil
    end)
    if ok and info then
        infos[ft] = info
        return info
    end
    return nil
end

local function toolIn(all, input)
    for _, e in ipairs(all or {}) do
        local it = e.item or e
        if it and it.getScriptItem and not (it.isBroken and it:isBroken()) then
            local si = it:getScriptItem()
            local dull = it.hasTag and it:hasTag(ItemTag.SHARP_KNIFE) and it.isDull and it:isDull()
            if si and not dull and input:containsItem(si) then return it end
        end
    end
    return nil
end

-- The recipe a survivor can use now to open this can, and the kept tools it
-- needs. Returns nil when it carries no tool the recipe asks for.
function C.opener(script, all)
    for _, r in ipairs(recipesForCan(script)) do
        local inputs = r:getInputs()
        local tools, ok = {}, true
        for i = 0, inputs:size() - 1 do
            local s = inputs:get(i)
            if s:getResourceType() == ResourceType.Item and (s:isKeep() or s:isTool()) then
                local it = toolIn(all, s)
                if not it then
                    ok = false
                    break
                end
                tools[#tools + 1] = it
            end
        end
        if ok then return r, tools end
    end
    return nil
end

local function canUse(o, all, npc, flag)
    if not o[flag] then return false end
    if flag == "drink" and C.drinkReady(o.script) then return true end
    if flag == "food" and readyOutput(o.script) and scriptHunger(o.script) > 0 then return true end
    local r = C.opener(o.script, all)
    if r then
        if not r:isAnySurfaceCraft() then return true end
        if not npc or (LOS.Needs and LOS.Needs.surface and LOS.Needs.surface(npc)) then return true end
    end
    return false
end

-- True when the box can be opened into a can the survivor can eat now.
function C.meal(item, all, npc)
    local info = C.info(item)
    if not info then return false end
    all = all or {}
    for _, o in ipairs(info.outputs) do
        if canUse(o, all, npc, "food") then return true end
    end
    return false
end

-- True when the box can be opened into a drink the survivor can take now.
function C.drink(item, all, npc)
    local info = C.info(item)
    if not info then return false end
    all = all or {}
    for _, o in ipairs(info.outputs) do
        if canUse(o, all, npc, "drink") then return true end
    end
    return false
end

-- First box in the carried items that can be opened for food, drink or either.
function C.boxIn(npc, all, want)
    for _, e in ipairs(all or {}) do
        local info = C.info(e.item)
        if info then
            local ok
            if want == "drink" then ok = C.drink(e.item, all, npc)
            elseif want == "food" then ok = C.meal(e.item, all, npc)
            else ok = C.meal(e.item, all, npc) or C.drink(e.item, all, npc) end
            if ok then return e, info end
        end
    end
    return nil
end

-- Food worth and meal flag of one can, matching the base mod's foodWorth:
-- sealed cans count 0.2 food and one meal; unopenable cans count worth but no meal.
function C.foodWorth(script)
    if not givesFood(script) then return 0, false end
    local sealed = cantEat(script) or (#recipesForCan(script) > 0 and scriptHunger(script) <= 0)
    if sealed then
        if C.openable(script) then return 0.2, not trivialScript(script, true) end
        return scriptHunger(script), false
    end
    local h = scriptHunger(script)
    if h <= 0 then return 0, false end
    return h, not trivialScript(script, false)
end

-- One drink per container, the same way the base mod counts water items.
function C.drinkWorth(script)
    if givesDrink(script) then return 1, true end
    return 0, false
end

return C
