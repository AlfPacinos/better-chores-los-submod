-- Better Chores - A Last Ones Standing Submod
-- The workday: from 08:00 to 19:00 a companion inside the base with no order,
-- with "Look after the place" (chores) or with "Put things away" (tidy) keeps
-- working and does not rest, read or wander. An exhausted survivor still sleeps.
-- Eating, drinking, combat and self-care actions are kept.

require "LastOnesStanding/LOS_Brain"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Sleep"
require "LastOnesStanding/LOS_Beds"
require "LastOnesStanding/LOS_Orders"
require "LastOnesStanding/LOS_Behaviours"

local LOS = LastOnesStanding
local W = { }
LOS.QWorkday = W
local function sb(name) return not (SandboxVars and SandboxVars.LOS1993QOLFixes and SandboxVars.LOS1993QOLFixes[name] == false) end
if not sb("EnableWorkday") then
    function W.steers() return false end
    print("[LOSQ] workday disabled by sandbox option")
    return W
end

local START_HOUR, END_HOUR = 8, 19
local WORK_ORDER = { kind = "chores" }
local BASE_ORDERS = { chores = true, tidy = true }
local CHORE_ACTION_TAGS = {
    tidy = true, clean = true, cook = true, water = true, wood = true, planks = true,
    walls = true, barricade = true, salvage = true, burn = true, corpses = true,
    farm = true, animals = true, mechanic = true, tailor = true, trapper = true,
    grass = true, upkeep = true, gear = true, resupply = true, fetch = true, store = true,
}
local COMBAT_ACTION_TYPES = { LOSEngage = true, LOSReload = true, LOSShove = true, LOSStomp = true }
local NEED_ACTION_TYPES = { ISEatFoodAction = true, ISDrinkFluidAction = true, ISTakeWaterAction = true }
-- Self-care (bandaging, stitching and the like) is not stopped either.
local CARE_ACTION_TYPES = { ISApplyBandage = true, ISDisinfect = true, ISStitch = true, ISSplint = true,
    ISRemoveBullet = true, ISRemoveGlass = true, ISCleanBurn = true, ISTakePillAction = true, ISDryMyself = true }

local function workHours()
    local hour = getGameTime():getHour()
    return hour >= START_HOUR and hour < END_HOUR
end
W.workHours = workHours

local function inBase(npc)
    local St = LOS.Storage
    return St ~= nil and St.inBase ~= nil and npc ~= nil and St.inBase(npc:getX(), npc:getY())
end

local function orderAllows(rec)
    local o = rec and rec.order
    return o == nil or BASE_ORDERS[o.kind] == true
end

local function tooTired(id)
    local S = LOS.Sleep
    return S ~= nil and S.tooTired ~= nil and id ~= nil and S.tooTired(id)
end

-- Companion, in the group, in work hours, inside the base, and on an order the
-- workday covers (or no order).
local function inWorkday(npc, rec, role)
    return role == "companion" and workHours() and orderAllows(rec) and inBase(npc)
end

-- May the workday steer this survivor right now? Not when they need sleep.
function W.steers(id, npc, rec, role)
    return inWorkday(npc, rec, role) and not tooTired(id)
end

local function needsFoodOrWater(npc)
    local N = LOS.Needs
    return N ~= nil and ((N.isHungry and N.isHungry(npc)) or (N.isThirsty and N.isThirsty(npc))) or false
end

-- Sleep -------------------------------------------------------------------------

local S = LOS.Sleep
if S and S.wants then
    local sleepWants = S.wants
    S.wants = function(npc, rec, role)
        if inWorkday(npc, rec, role) then
            local id = LOS.idOf(npc)
            local br = LOS.Brain and LOS.Brain.get(id)
            if not tooTired(id) then
                if br then br.qWorkdaySleep = nil end
                return false
            end
            -- Exhausted: let the original decide, and do not wake them for chores.
            local wants = sleepWants(npc, rec, role)
            if wants and br then br.qWorkdaySleep = true end
            return wants
        end
        return sleepWants(npc, rec, role)
    end
end

local Beds = LOS.Beds
if Beds and Beds.step then
    local bedStep = Beds.step
    Beds.step = function(id, npc, br, now, cur)
        local rec = LOS.Records and LOS.Records.get(id)
        if br and br.toBed and rec and W.steers(id, npc, rec, rec.role) then
            if Beds.clear then Beds.clear(br, npc, "workday chores") end
            br.sitUntil = 0
            LOS.log("QOL WORKDAY npc=%d cancels daytime trip to bed", id)
            return "called off"
        end
        return bedStep(id, npc, br, now, cur)
    end
end

if S and S.watch then
    local sleepWatch = S.watch
    S.watch = function(id, npc, br, z, zd, h, hd)
        if br then
            if not br.asleep then
                br.qWorkdaySleep = nil
            elseif not br.qWorkdaySleep then
                local rec = LOS.Records and LOS.Records.get(id)
                if rec and W.steers(id, npc, rec, rec.role) then
                    LOS.Sleep.wake(id, npc, br, "workday starts", false, true)
                    br.sitUntil = 0
                    return false
                end
            end
        end
        return sleepWatch(id, npc, br, z, zd, h, hd)
    end
end

-- Orders ------------------------------------------------------------------------

local O = LOS.Orders
if O and O.step then
    local orderStep = O.step
    O.step = function(id, npc, br, rec, role, cur, now, ctx, player)
        if not (rec and br and W.steers(id, npc, rec, role)) then
            return orderStep(id, npc, br, rec, role, cur, now, ctx, player)
        end
        if not br.asleep then br.qWorkdaySleep = nil end

        if needsFoodOrWater(npc) then
            return orderStep(id, npc, br, rec, role, cur, now, ctx, player)
        end

        if LOS.Sleep and LOS.Sleep.endRest and br.restTold then
            LOS.Sleep.endRest(id, br, "workday chores")
        end
        br.breather = nil
        br.restAway = nil

        -- Preserve active chore, combat, eating/drinking and self-care actions.
        if cur then
            local keep = NEED_ACTION_TYPES[cur.Type] == true or COMBAT_ACTION_TYPES[cur.Type] == true
                or CARE_ACTION_TYPES[cur.Type] == true
                or cur.tag == "chase" or cur.tag == "flee" or CHORE_ACTION_TAGS[cur.tag] == true
            if not keep then
                if ISTimedActionQueue and ISTimedActionQueue.clear then ISTimedActionQueue.clear(npc) end
                cur = nil
            end
        end

        -- No order: steer toward base chores. Chores or tidy: keep the order they have.
        local savedOrder = rec.order
        if savedOrder == nil then rec.order = WORK_ORDER end
        local ok, result = pcall(orderStep, id, npc, br, rec, role, cur, now, ctx, player)
        rec.order = savedOrder
        if not ok then error(result) end

        -- Keep the order behavior selected even when no chore can start this tick;
        -- otherwise the AI falls through to reading, resting, or wandering.
        return true
    end
end

-- Behaviours --------------------------------------------------------------------

if LOS.Behaviours and LOS.Behaviours.of then
    for _, behavior in ipairs(LOS.Behaviours.of("life")) do
        if behavior.name == "order" and behavior.wants then
            local originalWants = behavior.wants
            behavior.wants = function(c)
                local rec = c.rec or (LOS.Records and LOS.Records.get(c.id))
                if W.steers(c.id, c.npc, rec, c.role) then
                    if needsFoodOrWater(c.npc) then return 0 end
                    return 2
                end
                return originalWants(c)
            end
        elseif behavior.name == "choreKit" and behavior.wants then
            local originalWants = behavior.wants
            behavior.wants = function(c)
                local rec = c.rec or (LOS.Records and LOS.Records.get(c.id))
                if W.steers(c.id, c.npc, rec, c.role) then
                    if needsFoodOrWater(c.npc) then return nil end
                    local score = originalWants(c)
                    if type(score) == "number" and score > 0 then return 3 end
                    return nil
                end
                return originalWants(c)
            end
        end
    end
end

print("[LOSQ] daytime chores enabled from 08:00 to 19:00")
return W
