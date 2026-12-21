-- Better Chores - A Last Ones Standing Submod
-- Survivors prefer melee weapons that are not tools: axes, hammers, saws and
-- other tools are only chosen when there is no other weapon to use.
-- Wraps LOS.Loadout.meleeRank (tools get rank 0, below every other weapon)
-- and LOS.Loadout.backupMelee (a first pass hides tools, then the original
-- choice runs as a fallback when nothing else is carried).

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Loadout"

local LOS = LastOnesStanding
local Q = LOS.QMeleePriority or {}
if Q.hooked then return Q end
Q.hooked = true
LOS.QMeleePriority = Q

local TOOL_TAGS = { "HAMMER", "SAW", "SCREWDRIVER", "CROWBAR", "CHOP_TREE",
    "DIG_PLOW", "SCYTHE", "HAND_SCYTHE", "REMOVE_BARRICADE", "REMOVE_GLASS",
    "CLEAN_STAINS", "SHEAR", "SIPHON_GAS", "CAN_OPENER", "START_FIRE" }

local function isTool(it)
    if not (it and ItemTag and type(it.hasTag) == "function") then return false end
    for _, name in ipairs(TOOL_TAGS) do
        local tag = ItemTag[name]
        if tag and it:hasTag(tag) then return true end
    end
    return false
end

local L = LOS.Loadout
local rankOf = L and L.meleeRank
if not (L and type(rankOf) == "function" and type(L.backupMelee) == "function") then
    print("[LOSQ] Loadout.meleeRank not found; melee priority skipped")
    return Q
end

-- While skippingTools is true, meleeRank returns 0 for a tool, so the
-- original backupMelee ranks it below every other weapon and chore item.
-- The flag is only true during that synchronous call.
local skippingTools = false
L.meleeRank = function(npc, it, cooking)
    if skippingTools and isTool(it) then return 0 end
    return rankOf(npc, it, cooking)
end

local asideOf = L.setAside
if type(asideOf) == "function" then
    L.setAside = function(npc, id)
        local it = asideOf(npc, id)
        if skippingTools and not id and isTool(it) then return nil end
        return it
    end
end

local backup = L.backupMelee
L.backupMelee = function(npc, toSwing, except)
    skippingTools = true
    local ok, best = pcall(backup, npc, toSwing, except)
    skippingTools = false
    if not ok then error(best, 0) end
    return best or backup(npc, toSwing, except)
end

print("[LOSQ] survivors prefer non-tool melee weapons")
return Q
