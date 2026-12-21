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

local function spriteOf(o)
    local sp = o and o.getSprite and o:getSprite()
    return sp and sp.getName and sp:getName() or nil
end

-- Which object on the tile holds the storage: its place in the tile's object
-- list, its sprite and the container type, so the flag goes back on the same one.
local function identify(s)
    local sq = getCell() and getCell():getGridSquare(s.x, s.y, s.z)
    local objs = sq and sq:getObjects()
    for i = 0, (objs and objs:size() or 0) - 1 do
        local o = objs:get(i)
        if o and o:getModData().LOS_GroupStorage then
            local c = o:getContainerByIndex(s.index or 0)
            return { objIndex = i, sprite = spriteOf(o), ctype = c and c:getType() or nil }
        end
    end
    return nil
end

local function snapshot(pf)
    if not pf then return nil end
    local storages, ids = nil, {}
    if type(pf.storages) == "table" then
        storages = {}
        for i, s in ipairs(pf.storages) do
            storages[i] = { x = s.x, y = s.y, z = s.z, index = s.index }
            ids[i] = identify(storages[i])
        end
    elseif pf.storage then
        storages = { { x = pf.storage.x, y = pf.storage.y, z = pf.storage.z, index = pf.storage.index } }
        ids[1] = identify(storages[1])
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
        storageIds = ids,
        qolTargets = pf.qolTargets,
        reserveDays = pf.reserveDays,
        choresOn = pf.choresOn,
        matChoice = pf.matChoice,
        matFarUntil = pf.matFarUntil,
    }
end

local function restoreFlag(s, id)
    local sq = getCell() and getCell():getGridSquare(s.x, s.y, s.z)
    if not sq then return end
    local objs = sq:getObjects()
    local n = objs and objs:size() or 0
    local index = s.index or 0
    local function fits(o)
        if not (o and o:getContainerCount() and o:getContainerCount() > index) then return false end
        if id and id.ctype then
            local c = o:getContainerByIndex(index)
            if not (c and c:getType() == id.ctype) then return false end
        end
        return true
    end
    local pick = nil
    if id then
        -- the same object: same place in the list and same sprite
        if id.objIndex and id.objIndex < n then
            local o = objs:get(id.objIndex)
            if fits(o) and spriteOf(o) == id.sprite then pick = o end
        end
        -- it moved in the list: same sprite and container type
        if not pick then
            for i = 0, n - 1 do
                local o = objs:get(i)
                if fits(o) and spriteOf(o) == id.sprite then
                    pick = o
                    break
                end
            end
        end
    end
    -- nothing matched: the first object with enough containers, as before
    if not pick then
        for i = 0, n - 1 do
            local o = objs:get(i)
            if o and o:getContainerCount() and o:getContainerCount() > index then
                pick = o
                break
            end
        end
    end
    if pick then pick:getModData().LOS_GroupStorage = true end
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
            for i, s in ipairs(snap.storages) do
                restoreFlag(s, snap.storageIds and snap.storageIds[i])
            end
        end
    end
    return n, f
end

print("[LOSQ] base settings are kept across death")
return true
