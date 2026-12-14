-- LOS 1993 - Better Base Chores
-- Building only when the player says so.
--  Walls: built only while the work is started (and not paused) in the base
--   blueprint (Walls tab). That was already so for the building itself; now the
--   need for walls also reads as none while it's off, so "Look after the place"
--   doesn't rank them and salvage doesn't count planks for them.
--  Barricades: boarded up only when the player switches it on in the blueprint
--   (Walls tab, "Board up the windows") or gives a survivor the order "Board up
--   the windows". "Look after the place" no longer boards up on its own.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Orders"
require "LastOnesStanding/LOS_Walls"
require "LastOnesStanding/LOS_Barricade"

local LOS = LastOnesStanding
local G = {}
LOS.BuildGate = G

local function faction() return LOS.Orders and LOS.Orders.playerFaction and LOS.Orders.playerFaction() or nil end

-- Barricades switched on in the blueprint?
function G.boardOn()
    local f = faction()
    return f ~= nil and f.boardOn == true
end

function G.setBoardOn(on)
    local f = faction()
    if not f then return end
    f.boardOn = on == true
    LOS.log("BOARD boarding up the windows is %s (blueprint)", f.boardOn and "on" or "off")
    for id in pairs(LOS.Bodies and LOS.Bodies.byId or {}) do
        local br = LOS.Brain and LOS.Brain.get and LOS.Brain.get(id)
        if br then br.boardIdleUntil = 0 end
    end
end

-- Has someone been told to board up?
local function ordered(id)
    local rec = id and LOS.Records and LOS.Records.get(id)
    return rec ~= nil and rec.order ~= nil and rec.order.kind == "barricade"
end

local function anyOrdered()
    local f = faction()
    for _, id in ipairs(f and f.members or {}) do
        if ordered(id) then return true end
    end
    return false
end

local Bc = LOS.Barricade
if Bc and not G.boardHooked then
    G.boardHooked = true
    local originalNeed, originalStep = Bc.need, Bc.step
    if originalNeed then
        Bc.need = function(...)
            if not (G.boardOn() or anyOrdered()) then return 0, 0 end
            return originalNeed(...)
        end
    end
    if originalStep then
        local said = nil
        Bc.step = function(id, npc, br, ...)
            if not (G.boardOn() or ordered(id)) then
                if br and br.boardJob then br.boardJob = nil end
                if said ~= id then
                    said = id
                    LOS.log("BOARD npc=%d: boarding up isn't switched on in the blueprint, nor ordered: leaves it", id)
                end
                return false
            end
            return originalStep(id, npc, br, ...)
        end
    end
end

local Wl = LOS.Walls
if Wl and Wl.need and not G.wallsHooked then
    G.wallsHooked = true
    local originalNeed = Wl.need
    Wl.need = function(...)
        local w = Wl.get and Wl.get()
        if not (w and w.on and not w.paused) then return 0, 0 end
        return originalNeed(...)
    end
end
