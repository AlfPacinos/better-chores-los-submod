-- LOS 1993 - Better Base Chores
-- Trips for materials stay within LOS.MatAsk.SCAVENGE_RANGE tiles (100) of the
-- base. A trip is "for materials" when the question started it (or a chore sent
-- the survivor for something): its order carries the wanted thing (order.seek).
-- Scavenging the player orders directly is left as it was.
--
-- The three ways a trip picks where to go are limited here:
--   LOS.Scavenge.findNew   - a container near the survivor
--   LOS.Scavenge.elsewhere - the next building, also during the trip
--   LOS.Expedition.explore - an expedition to anywhere, when nothing is near
-- When the limit stops one, it notes how far the nearest place was; the
-- question then asks the player for permission to go that far.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Scavenge"
require "LastOnesStanding/LOS_Expedition"
require "LastOnesStanding/LOSQ_MatAsk"

local LOS = LastOnesStanding
local M = LOS.MatAsk

-- Where "the base" is: the group's storage, else the middle of the base's first part.
local function home()
    local St = LOS.Storage
    local s = St and St.get and St.get()
    if s and s.x then return s.x, s.y end
    local b = St and St.base and St.base()
    local p = b and b.parts and b.parts[1]
    if p then return (p.x1 + p.x2) / 2, (p.y1 + p.y2) / 2 end
    return nil
end

local function fromHome(x, y)
    local hx, hy = home()
    if not hx then return 0 end
    return IsoUtils.DistanceTo(hx, hy, x, y)
end

-- Is this survivor on a trip for materials, without leave to go further?
local function limited(id)
    if not (M and id) then return false end
    if M.farAllowed() then return false end
    if M.seeking == id then return true end
    local rec = LOS.Records and LOS.Records.get(id)
    return rec ~= nil and rec.order ~= nil and rec.order.seek ~= nil
end

local function noteFar(d)
    d = math.floor(d + 0.5)
    if not M.lastFar or (M.lastFar.dist or 1e9) > d then M.lastFar = { dist = d } end
end

local S = LOS.Scavenge
if S and S.findNew and not M.rangeFindNew then
    M.rangeFindNew = true
    local original = S.findNew
    S.findNew = function(npc, radius)
        local sq = original(npc, radius)
        if sq and limited(LOS.idOf(npc)) then
            local d = fromHome(sq:getX(), sq:getY())
            if d > M.SCAVENGE_RANGE then
                noteFar(d)
                return nil
            end
        end
        return sq
    end
end

-- the order fields put back when the next building is too far (nil ones too)
local KEEP_KEYS = { "x", "y", "z", "place", "walkIn", "ox", "oy" }

if S and S.elsewhere and not M.rangeElsewhere then
    M.rangeElsewhere = true
    local original = S.elsewhere
    S.elsewhere = function(npc, o)
        local id = LOS.idOf(npc)
        if not limited(id) then return original(npc, o) end
        local keep = { x = o.x, y = o.y, z = o.z, place = o.place, walkIn = o.walkIn, ox = o.ox, oy = o.oy }
        local what, info = original(npc, o)
        if what == "moved" then
            local d = fromHome(o.x, o.y)
            if d > M.SCAVENGE_RANGE then
                -- too far from the base: put the order back as it was and say it's out of reach
                for _, k in ipairs(KEEP_KEYS) do o[k] = keep[k] end
                noteFar(d)
                LOS.log("MATASK npc=%d: the next building is %.0f tiles from the base, past %d: not without leave", id, d,
                    M.SCAVENGE_RANGE)
                -- partway through a trip (not when it's being sent): ask the player now
                if M.seeking ~= id then
                    local rec = LOS.Records and LOS.Records.get(id)
                    if rec and rec.order and rec.order.seek then M.askFurther(id, rec.order.seek) end
                    M.lastFar = nil
                end
                return "far", info
            end
        elseif what == "far" and info then
            noteFar(fromHome(info.x, info.y))
        end
        return what, info
    end
end

local Ex = LOS.Expedition
if Ex and Ex.explore and not M.rangeExplore then
    M.rangeExplore = true
    local original = Ex.explore
    Ex.explore = function(id, backBy)
        if limited(id) then
            if not M.lastFar then M.lastFar = {} end
            LOS.log("MATASK npc=%d: no expedition past %d tiles of the base without leave", id, M.SCAVENGE_RANGE)
            return false
        end
        return original(id, backBy)
    end
end
