-- LOS 1993 - Better Base Chores
-- Puts the answers to a survivor's materials question at the top of their talk
-- menu: use what's in the base, scavenge, or wait for materials (and chop trees,
-- when logs are short). Wraps LOS.Talk.addOptions; the original is unchanged.

require "LastOnesStanding/LOS_Talk"

local LOS = LastOnesStanding
local Talk = LOS.Talk

local function T(key, fallback)
    return getTextOrNull("ContextMenu_LOSQ_" .. key) or fallback
end

if Talk and Talk.addOptions then
    local original = Talk.addOptions
    function Talk.addOptions(m, player, e, rec)
        original(m, player, e, rec)
        local MA = LOS.MatAsk
        local q = MA and e and e.id and MA.pendingFor(e.id)
        if not q then return end
        local thing = (LOS.T and LOS.T(q.label or q.key)) or tostring(q.label or q.key)
        if m.setSection then m:setSection(nil) end
        if q.far then
            -- permission to scavenge past the range around the base
            if q.far.dist then
                m:addOption(string.format(T("MatFarYes", "Yes, go that far (%d tiles)"), q.far.dist), e.id, MA.answer, "far")
            else
                m:addOption(T("MatFarYesAny", "Yes, go further out"), e.id, MA.answer, "far")
            end
            m:addOption(T("MatWait", "Wait for materials"), e.id, MA.answer, "wait")
            return
        end
        if q.tree then
            if q.tree.dist > (MA.TREE_NEAR or 100) then
                m:addOption(string.format(T("MatChopFar", "Yes, go chop the trees %d tiles away"), q.tree.dist), e.id, MA.answer, "chop")
            else
                m:addOption(string.format(T("MatChop", "Chop the trees nearby (%d tiles)"), q.tree.dist), e.id, MA.answer, "chop")
            end
        end
        if not q.noBase then
            m:addOption(T("MatBase", "Use what's in the base"), e.id, MA.answer, "base")
        end
        if MA.SALVAGES and MA.SALVAGES[q.key] and MA.SALVAGE_FOR and MA.SALVAGE_FOR[q.chore] then
            m:addOption(T("MatScavengeSalvage", "Scavenge for") .. " " .. thing .. " " ..
                T("MatScavengeSalvage2", "(outside, or take furniture apart)"), e.id, MA.answer, "look")
        else
            m:addOption(T("MatScavenge", "Scavenge for") .. " " .. thing, e.id, MA.answer, "look")
        end
        m:addOption(T("MatWait", "Wait for materials"), e.id, MA.answer, "wait")
    end
end
