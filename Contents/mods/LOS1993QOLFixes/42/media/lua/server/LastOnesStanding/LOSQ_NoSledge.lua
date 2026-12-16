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

-- 1. Weapon choice: when the best pick is a sledgehammer, ask again with it
-- left out, until nothing but sledgehammers are left.
local L = LOS.Loadout
if L and L.backupMelee and not L.LOSQ_noSledge then
    L.LOSQ_noSledge = true
    local backupMelee = L.backupMelee
    L.backupMelee = function(npc, toSwing, except, ...)
        local skip = except
        for _ = 1, 20 do
            local it = backupMelee(npc, toSwing, skip, ...)
            if not isSledge(it) then return it end
            skip = it
        end
        return nil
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
