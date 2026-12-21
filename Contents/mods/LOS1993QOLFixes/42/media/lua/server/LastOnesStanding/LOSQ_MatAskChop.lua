-- Better Chores - A Last Ones Standing Submod
-- Materials question, part 3: chopping trees when logs are short. The question
-- (LOSQ_MatAsk.lua) offers it; on a yes the survivor gets a wood order at the
-- nearest tree, fells CHOP_TREES trees, brings the logs in, and goes back to
-- the job it had.

require "LastOnesStanding/LOSQ_MatAsk"
require "LastOnesStanding/LOS_Wood"

local LOS = LastOnesStanding
local M = LOS.MatAsk
local hours, faction, sayTo, IDLE_KEY = M.hours, M.faction, M.sayTo, M.IDLE_KEY

local TREE_SEARCH = 180       -- how far it looks for a tree (loaded squares only)
local CHOP_TREES = 3          -- trees to fell before going back to its job
local CHOP_MAX_HOURS = 8      -- back to its job after this long whatever happens
local CHOP_RADIUS = 25        -- the wood chore's own reach around the order's spot

-- The nearest tree to x,y on level z, looking outwards ring by ring.
-- Returns { x, y, z, dist } or nil if none in the loaded area.
function M.nearestTree(x, y, z)
    local cell = getCell()
    x, y, z = math.floor(x), math.floor(y), z or 0
    local function treeAt(tx, ty)
        local sq = cell:getGridSquare(tx, ty, z)
        return sq ~= nil and sq:getTree() ~= nil
    end
    for r = 1, TREE_SEARCH do
        local step = r > 40 and 2 or 1
        local best, bestD = nil, nil
        local function try(tx, ty)
            if treeAt(tx, ty) then
                local d = math.sqrt((tx - x) ^ 2 + (ty - y) ^ 2)
                if not bestD or d < bestD then best, bestD = { x = tx, y = ty, z = z }, d end
            end
        end
        for dx = -r, r, step do
            try(x + dx, y - r)
            try(x + dx, y + r)
        end
        for dy = -r + 1, r - 1, step do
            try(x - r, y + dy)
            try(x + r, y + dy)
        end
        if best then
            best.dist = math.floor(bestD + 0.5)
            return best
        end
    end
    return nil
end

-- Sends the survivor to chop the trees around the one it found, keeping its
-- current order to go back to afterwards.
function M.startChop(f, id, q)
    local rec, npc = LOS.Records.get(id), LOS.Bodies and LOS.Bodies.byId[id]
    if not (rec and npc and q.tree) then return false end
    local before = LOS.Orders.kept and LOS.Orders.kept(rec)
    local ok, line = LOS.Orders.give(id, "wood", nil, true, true)
    if not ok then
        sayTo(npc, line or "I can't do that right now.")
        LOS.log("MATASK npc=%d can't go chopping: %s", id, tostring(line))
        return false
    end
    rec.order.x, rec.order.y, rec.order.z = q.tree.x, q.tree.y, q.tree.z or 0
    if before then rec.order.before = before end
    f.matChop = { id = id, x = q.tree.x, y = q.tree.y, z = q.tree.z or 0, felled = 0, startH = hours(), chore = q.chore }
    LOS.log("MATASK npc=%d goes to chop trees around %d,%d (%d tiles away), then back to '%s'", id, q.tree.x, q.tree.y,
        q.tree.dist or 0, before and before.order and tostring(before.order.kind) or "chores")
    return true
end

-- Count the trees the chopper fells.
if LOS.onChopped and not M.choppedHooked then
    M.choppedHooked = true
    local original = LOS.onChopped
    LOS.onChopped = function(npc, felled, hits)
        original(npc, felled, hits)
        local f = faction()
        local c = f and f.matChop
        if felled and c and LOS.idOf(npc) == c.id then c.felled = (c.felled or 0) + 1 end
    end
end

local function logsNear(x, y, z, r)
    local cell = getCell()
    for dx = -r, r do
        for dy = -r, r do
            local sq = cell:getGridSquare(x + dx, y + dy, z)
            local wos = sq and sq:getWorldObjects()
            for i = 0, (wos and wos:size() or 0) - 1 do
                local it = wos:get(i):getItem()
                if it and it:getFullType() == "Base.Log" then return true end
            end
        end
    end
    return false
end

-- Once enough trees are down and the logs are in, back to its job.
local function checkChop()
    local f = faction()
    local c = f and f.matChop
    if not c then return end
    local rec = LOS.Records.get(c.id)
    if not (rec and rec.order and rec.order.kind == "wood") then
        f.matChop = nil   -- the player gave it another order: leave it be
        M.version = M.version + 1
        return
    end
    local npc = LOS.Bodies and LOS.Bodies.byId[c.id]
    if not npc or npc:isDead() then
        f.matChop = nil   -- the chopper is gone or dead: the log target applies again
        M.version = M.version + 1
        LOS.log("MATASK npc=%d stops chopping: %s", c.id, npc and "dead" or "not around")
        return
    end
    local late = hours() - (c.startH or 0) > CHOP_MAX_HOURS
    if not late then
        if (c.felled or 0) < CHOP_TREES then return end
        if npc:getInventory():getFirstTypeRecurse("Base.Log") then return end
        if logsNear(c.x, c.y, c.z or 0, CHOP_RADIUS) then return end
    end
    f.matChop = nil
    M.version = M.version + 1
    local back = rec.order.before and LOS.Orders.putBack(c.id, rec, rec.order.before)
    if not back then LOS.Orders.give(c.id, "chores", nil, true, true) end
    sayTo(npc, late and "That's all the wood I can manage for now." or "That should be enough wood for now.")
    LOS.log("MATASK npc=%d done chopping (%d trees%s): back to '%s'", c.id, c.felled or 0, late and ", out of time" or "",
        rec.order and tostring(rec.order.kind) or "?")
    local br = LOS.Brain and LOS.Brain.get and LOS.Brain.get(c.id)
    if br then
        br.wallIdleUntil, br.plankIdleUntil = 0, 0
        if IDLE_KEY[c.chore] then br[IDLE_KEY[c.chore]] = 0 end
    end
end
Events.EveryOneMinute.Add(function()
    local ok, err = pcall(checkChop)
    if not ok then print("[LOSQ] chop check error: " .. tostring(err)) end
end)
