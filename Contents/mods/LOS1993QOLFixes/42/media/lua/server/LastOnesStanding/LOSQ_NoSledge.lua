-- Better Chores - A Last Ones Standing Submod
-- Survivors never swing a sledgehammer as a weapon.
-- Two hooks on the original's own files, no edited copies:
--   LOS.Loadout.backupMelee - the weapon choice skips the sledgehammer
--   LOS.Bodies.equip        - the one place a weapon goes into a survivor's hands refuses it

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Bodies"
require "LastOnesStanding/LOS_Loadout"

local LOS = LastOnesStanding
local Q = LOS.QNoSledge or {}
if Q.hooked then return Q end
Q.hooked = true
LOS.QNoSledge = Q

-- Base.Sledgehammer in Build 42; the plain name is kept for other item sets.
local SLEDGE_TYPES = { Sledgehammer = true, SledgeHammer = true }

local function isSledge(it)
    return it ~= nil and SLEDGE_TYPES[tostring(it:getType())] == true
end
Q.isSledge = isSledge

-- 1. Weapon choice: while the original picks, a sledgehammer ranks below
-- everything (-1 never beats its starting rank of 0), so it is never chosen and
-- the item the caller left out ("except") stays left out.
local L = LOS.Loadout
if L and L.backupMelee and not L.LOSQ_noSledge then
    L.LOSQ_noSledge = true
    local backupMelee = L.backupMelee
    L.backupMelee = function(npc, toSwing, except, ...)
        local meleeRank = L.meleeRank
        L.meleeRank = function(n, it, ...)
            if isSledge(it) then return -1 end
            return meleeRank(n, it, ...)
        end
        -- the set-aside weapon is returned before ranking: a set-aside
        -- sledgehammer counts as none, so the ranking picks another weapon
        local setAside = L.setAside
        if setAside then
            L.setAside = function(n, ...)
                local aside = setAside(n, ...)
                if isSledge(aside) then return nil end
                return aside
            end
        end
        local ok, it = pcall(backupMelee, npc, toSwing, except, ...)
        L.meleeRank = meleeRank
        L.setAside = setAside
        if not ok then error(it, 0) end
        if isSledge(it) then return nil end
        return it
    end
end

-- 2. Putting a weapon in a survivor's hands: a sledgehammer is never put there.
local B = LOS.Bodies
if B and B.equip and not B.LOSQ_noSledge then
    B.LOSQ_noSledge = true
    local equip = B.equip
    B.equip = function(npc, item, ...)
        if npc and npc:isNpc() and isSledge(item) then
            LOS.log("QOL SLEDGE npc=%s keeps the sledgehammer out of its hands", tostring(LOS.idOf(npc)))
            return
        end
        return equip(npc, item, ...)
    end
end

print("[LOSQ] survivors do not equip sledgehammers as weapons")
return Q
