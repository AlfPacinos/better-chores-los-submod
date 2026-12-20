-- Better Chores - A Last Ones Standing Submod
-- Keep the base settings when you die and continue as a new character:
-- marks, beds, walls, plots, pens, the base rectangle, the main storage list,
-- stock targets and the answers to the scavenging questions are preserved
-- instead of being cleared.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Orders"
require "LastOnesStanding/LOS_Storage"

local LOS = LastOnesStanding
local O = LOS.Orders
if not (O and type(O.leaveBehind) == "function") then
    print("[LOSQ] leaveBehind not found; keep-base skipped")
    return
end
if O.LOSQ_keepBase then return end
O.LOSQ_keepBase = true

local original = O.leaveBehind

local function snapshot(pf)
    if not pf then return nil end
    local storages = nil
    if type(pf.storages) == "table" then
        storages = {}
        for i, s in ipairs(pf.storages) do
            storages[i] = { x = s.x, y = s.y, z = s.z, index = s.index }
        end
    elseif pf.storage then
        storages = { { x = pf.storage.x, y = pf.storage.y, z = pf.storage.z, index = pf.storage.index } }
    end
    return {
        marks = pf.marks,
        beds = pf.beds,
        walls = pf.walls,
        plots = pf.plots,
        pens = pf.pens,
        plotsMade = pf.plotsMade,
        pensMade = pf.pensMade,
        base = pf.base,
        storages = storages,
        qolTargets = pf.qolTargets,
        reserveDays = pf.reserveDays,
        choresOn = pf.choresOn,
        matChoice = pf.matChoice,
        matFarUntil = pf.matFarUntil,
    }
end

local function restoreFlag(s)
    local sq = getCell() and getCell():getGridSquare(s.x, s.y, s.z)
    if not sq then return end
    local objs = sq:getObjects()
    for i = 0, (objs and objs:size() or 0) - 1 do
        local o = objs:get(i)
        if o and o:getContainerCount() and o:getContainerCount() > (s.index or 0) then
            o:getModData().LOS_GroupStorage = true
            break
        end
    end
end

O.leaveBehind = function(...)
    local pf = O.playerFaction and O.playerFaction() or nil
    local snap = snapshot(pf)
    local n, f = original(...)
    local pf2 = O.playerFaction and O.playerFaction() or nil
    if pf2 and snap then
        pf2.marks = snap.marks
        -- the beds are kept, but not who slept in them: those survivors left with
        -- the dead character, and their ids would keep every bed "full"
        if type(snap.beds) == "table" then
            for _, e in pairs(snap.beds) do
                if type(e) == "table" then e.ids = {} end
            end
        end
        pf2.beds = snap.beds
        pf2.walls = snap.walls
        pf2.plots = snap.plots
        pf2.pens = snap.pens
        pf2.plotsMade = snap.plotsMade
        pf2.pensMade = snap.pensMade
        pf2.base = snap.base
        pf2.qolTargets = snap.qolTargets
        pf2.reserveDays = snap.reserveDays
        pf2.choresOn = snap.choresOn
        pf2.matChoice = snap.matChoice
        pf2.matFarUntil = snap.matFarUntil
        if snap.storages then
            pf2.storages = snap.storages
            pf2.storage = nil
            for _, s in ipairs(snap.storages) do
                restoreFlag(s)
            end
        end
    end
    return n, f
end

print("[LOSQ] base settings are kept across death")
return true
