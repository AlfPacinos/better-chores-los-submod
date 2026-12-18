-- Better Chores - A Last Ones Standing Submod
-- Survivors prefer melee weapons that are neither tools nor items used for
-- chores. Tools and chore items are only equipped when nothing else is left.
-- Wraps LOS.Loadout.backupMelee: a first pass skips tool/chore items, then
-- falls back to the original function.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Loadout"
require "LastOnesStanding/LOS_Wood"

local LOS = LastOnesStanding
local Q = LOS.QMeleePriority or {}
if Q.hooked then return Q end
Q.hooked = true
LOS.QMeleePriority = Q

local TOOL_TAGS = { "HAMMER", "SAW", "SCREWDRIVER", "CROWBAR", "CHOP_TREE",
    "DIG_PLOW", "SCYTHE", "HAND_SCYTHE", "REMOVE_BARRICADE", "REMOVE_GLASS",
    "CLEAN_STAINS", "SHEAR", "SIPHON_GAS", "CAN_OPENER", "START_FIRE" }

local function hasToolTag(it)
    if not (it and type(it.hasTag) == "function") then return false end
    for _, name in ipairs(TOOL_TAGS) do
        local tag = ItemTag and ItemTag[name]
        if tag and it:hasTag(tag) then return true end
    end
    return false
end

local function isTool(it)
    if not it then return false end
    if LOS.Wood and type(LOS.Wood.isTool) == "function" and LOS.Wood.isTool(it) then
        return true
    end
    return hasToolTag(it)
end

local function usedForChore(it)
    if not (it and type(it.hasModData) == "function" and it:hasModData()) then
        return false
    end
    local md = it:getModData()
    if md.LOS_Haul == true or md.LOS_StockOf ~= nil or md.LOS_Tidy == true
            or md.LOS_CookFire == true or md.LOS_WallCarry == true then
        return true
    end
    if md.LOS_Handy and type(getGameTime) == "function" then
        local age = getGameTime():getWorldAgeHours() - md.LOS_Handy
        if age < 3 then return true end
    end
    return false
end

function Q.isToolOrChore(it)
    return isTool(it) or usedForChore(it)
end

local L = LOS.Loadout
local original = L and L.backupMelee
if not (L and type(original) == "function") then
    print("[LOSQ] backupMelee not found; melee priority skipped")
    return Q
end

local HOLD_GAIN = 1.2
local WORTH_SWINGING = L.WORTH_SWINGING or 0.5

local function brainOf(npc)
    local id = LOS.idOf(npc)
    return id and LOS.Brain and LOS.Brain.state and LOS.Brain.state[id] or nil
end
local function cookingOf(npc)
    local br = brainOf(npc)
    if not (br and br.cookJob and LOS.Tidy) then return nil end
    return LOS.Tidy.cookThings(br.cookJob)
end

-- One carried-weapon scan, honouring an allow() filter. Returns best item or nil.
local function scan(npc, toSwing, except, cooking, held, allow)
    local best, bestRank, bestWorth = nil, 0, 0
    if not L.carried then return nil end
    L.carried(npc, function(it)
        if it ~= except and not it:isRanged() and it:getCondition() > 0
                and it:getMaxDamage() >= WORTH_SWINGING
                and not (toSwing and LOS.Stamina and LOS.Stamina.tooSpent(npc, it))
                and allow(it) then
            local rank = L.meleeRank and L.meleeRank(npc, it, cooking) or 3
            if rank > 1 or toSwing then
                local worth = L.meleeWorth and L.meleeWorth(npc, it) or 1
                if it == held then worth = worth * HOLD_GAIN end
                if rank > bestRank or (rank == bestRank and worth > bestWorth) then
                    best, bestRank, bestWorth = it, rank, worth
                end
            end
        end
        return false
    end)
    return best
end

L.LOSQ_meleePriority = true
L.backupMelee = function(npc, toSwing, except)
    -- Prefer non-tool, non-chore melee weapons.
    if not toSwing then
        local aside = L.setAside and L.setAside(npc) or nil
        if aside and aside ~= except and not aside:isRanged() and aside:getCondition() > 0
                and not Q.isToolOrChore(aside) then
            return aside
        end
    end
    local cooking = cookingOf(npc)
    local held = npc:getPrimaryHandItem()
    local best = scan(npc, toSwing, except, cooking, held, function(it)
        return not Q.isToolOrChore(it)
    end)
    if best then return best end
    -- Fallback: allow tools and chore items (original behaviour).
    return original(npc, toSwing, except)
end

print("[LOSQ] survivors prefer non-tool, non-chore melee weapons")
return Q