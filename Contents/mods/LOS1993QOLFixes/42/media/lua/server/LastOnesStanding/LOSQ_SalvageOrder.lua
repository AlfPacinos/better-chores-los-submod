-- LOS 1993 - Better Base Chores
-- Taking furniture apart is scavenging, so it only happens when the player says so.
-- "Look after the place" used to take furniture apart for planks on its own
-- whenever the base was short of them. Now the shortage reads as zero for
-- salvage unless the player answered "Scavenge" to a survivor's question about
-- planks or nails for the walls or barricades (see LOSQ_MatAsk.lua). That
-- answer lasts a day; "Wait for materials" or "Use what's in the base" don't
-- allow it.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Salvage"
require "LastOnesStanding/LOSQ_MatAsk"

local LOS = LastOnesStanding
local S = {}
LOS.SalvageOrder = S

function S.allowed()
    return LOS.MatAsk ~= nil and LOS.MatAsk.salvageAllowed() == true
end

local originalNeed = LOS.Salvage and LOS.Salvage.need
if originalNeed and not S.hooked then
    S.hooked = true
    local said = nil
    LOS.Salvage.need = function(now)
        local v, short = originalNeed(now)
        local ok = S.allowed()
        if said ~= ok then
            said = ok
            LOS.log("SALVAGE taking furniture apart is %s", ok and "allowed (the player said to scavenge)" or "off (not ordered)")
        end
        if not ok then return 0, 0 end
        return v, short
    end
end
