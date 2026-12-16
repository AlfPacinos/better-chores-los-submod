-- Better Chores - prepare a chores worker from the base before it starts.
-- Reuses the core resupply and gear routines; it does not create equipment.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Gear"
require "LastOnesStanding/LOS_Objectives"
require "LastOnesStanding/LOSQ_MatAskBase"
require "LastOnesStanding/LOS_Brain"

local LOS = LastOnesStanding
local St, Gear, Obj = LOS.Storage, LOS.Gear, LOS.Objectives
local M = LOS.MatAsk
local preparing = false
local baseMarks = setmetatable({}, { __mode = "k" })

-- Gear/resupply normally use only marked group stores. For this preflight,
-- include every accessible non-private base container as a fallback.
local markedNearest = St.markedNearest
St.markedNearest = function(x, y)
    local out = markedNearest(x, y)
    if not preparing or not M or not M.baseContainers then return out end
    local seen = {}
    for _, e in ipairs(out) do seen[e.c] = true end
    for _, e in ipairs(M.baseContainers()) do
        if not seen[e.c] then
            seen[e.c] = true
            local mark = baseMarks[e.c]
            if not mark then mark = {}; baseMarks[e.c] = mark end
            out[#out + 1] = { obj = e.obj, c = e.c, sq = e.sq, mark = mark,
                d = (e.sq:getX() - x) ^ 2 + (e.sq:getY() - y) ^ 2 }
        end
    end
    table.sort(out, function(a, b) return a.d < b.d end)
    return out
end

local RESERVED = { LOS_Haul = true, LOS_StockOf = true, LOS_Tidy = true, LOS_CookFire = true,
                   LOS_WallCarry = true, LOS_WallSite = true }
local function unreserved(items)
    local out = {}
    for _, it in ipairs(items or {}) do
        local md = it:getModData()
        local keep = false
        for key in pairs(RESERVED) do
            if md[key] then keep = true break end
        end
        if not keep then out[#out + 1] = it end
    end
    return out
end
local resupplySource = St.resupplySource
St.resupplySource = function(npc, needs, avoid, range)
    local obj, c, sq, picks, door = resupplySource(npc, needs, avoid, range)
    if obj or not preparing or not M or not M.baseContainers then return obj, c, sq, picks, door end
    local nx, ny = npc:getX(), npc:getY()
    local best, bestDistance
    for _, e in ipairs(M.baseContainers()) do
        local d = IsoUtils.DistanceTo(nx, ny, e.sq:getX() + 0.5, e.sq:getY() + 0.5)
        if (not range or d <= range) and not (avoid and avoid[e.c]) then
            local found = unreserved(St.resupplyPicks(npc, e.c, needs))
            if #found > 0 and (not bestDistance or d < bestDistance) then
                best, bestDistance = { e.obj, e.c, e.sq, found }, d
            end
        end
    end
    if best then return best[1], best[2], best[3], best[4] end
    return nil
end

local function choreOrder(c)
    local o = c.rec and LOS.Orders and LOS.Orders.of(c.rec)
    if o ~= c.br.choreKitOrder then
        c.br.choreKitOrder = o
        c.br.choreKitReady = nil
        c.br.choreKitRearmed = nil
        if o and o.kind == "chores" then c.br.nextResupply = 0 end
    end
    -- During work hours: no order, chores or tidy (inside the base, not exhausted).
    local workday = LOS.QWorkday and LOS.QWorkday.steers and LOS.QWorkday.steers(c.id, c.npc, c.rec, c.role)
    if workday then
        local day = math.floor(getGameTime():getWorldAgeHours() / 24)
        if c.br.choreKitWorkdayDay ~= day then
            c.br.choreKitWorkdayDay = day
            c.br.choreKitReady = nil
            c.br.choreKitRearmed = nil
            c.br.nextResupply = 0
        end
    end
    return (o and o.kind == "chores") or (workday and (o == nil or o.kind == "tidy"))
end

local function canPrepare(c)
    if not choreOrder(c) or c.br.choreKitReady then return false end
    if not St.inBase(c.npc:getX(), c.npc:getY()) then return false end
    if c.cur and c.cur.tag ~= "gear" and c.cur.tag ~= "resupply"
            and not (c.br.resupplyJob and c.cur.Type == "LOSLoot") then return false end
    return true
end

LOS.Behaviours.add({ name = "choreKit", layer = "life",
    wants = function(c) return canPrepare(c) and 0.95 or nil end,
    run = function(c)
        if not canPrepare(c) then return false end
        local oldPreparing = preparing
        preparing = true
        local ok, busy = pcall(function()
            if Obj.resupply(c.id, c.npc, c.br, c.rec, c.role, c.cur, c.now, LOS.Brain.ctx) then return true end
            if not c.br.choreKitRearmed then
                if LOS.Loadout and LOS.Loadout.rearm then LOS.Loadout.rearm(c.npc) end
                c.br.choreKitRearmed = true
            end
            if Gear.baseStep(c.id, c.npc, c.br, c.role, c.cur, c.now, LOS.Brain.ctx) then return true end
            if c.br.gearJob or c.br.gearLook or c.br.steps then return true end
            c.br.choreKitReady = true
            LOS.log("CHORE KIT npc=%d finished checking available base supplies and equipment", c.id)
            return false
        end)
        preparing = oldPreparing
        if not ok then
            LOS.log("CHORE KIT npc=%d check failed: %s", c.id, tostring(busy))
            return false
        end
        return busy == true
    end })