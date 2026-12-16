-- Better Chores - confirm body drop-off spots that are unsafe for burning.
-- The original saves the spot before returning a fire-spread warning. Make that
-- clear to the player; the original burn checks still prevent unsafe fires.

require "LastOnesStanding/LOS_BaseTool"

local LOS = LastOnesStanding
local Bt = LOS and LOS.BaseTool
if not (Bt and Bt.addMenu) or Bt.LOSQ_bodySpotFeedback then return end
Bt.LOSQ_bodySpotFeedback = true

local addMenu = Bt.addMenu
function Bt.addMenu(context, player, worldObjects)
    addMenu(context, player, worldObjects)

    local C = LOS.Corpses
    if not (C and C.setSpot) or C.LOSQ_bodySpotWrapped then return end
    C.LOSQ_bodySpotWrapped = true

    local setSpot = C.setSpot
    C.setSpot = function(x, y, z)
        local fault = setSpot(x, y, z)
        if fault == "spread" then
            local p = getSpecificPlayer(0)
            if p then
                p:setHaloNote("Body destination set. They will burn bodies only where fire cannot spread.",
                    255, 210, 120, 5000)
            end
            return nil
        end
        return fault
    end
end