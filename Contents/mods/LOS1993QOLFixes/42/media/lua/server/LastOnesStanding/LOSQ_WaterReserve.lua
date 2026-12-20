-- Better Chores - A Last Ones Standing Submod
-- When the base is short of its water target and a working tap or well is in
-- reach, add "water" to the chore list so spare bottles get filled while the
-- water is still clean. Filled water is stored in the base for later.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Jobs"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Water"
require "LastOnesStanding/LOSQ_Targets"

local LOS = LastOnesStanding
local R = LOS.QWaterReserve or {}
if R.hooked then return R end
R.hooked = true
LOS.QWaterReserve = R

local function sb(name)
    return not (SandboxVars and SandboxVars.LOS1993QOLFixes and SandboxVars.LOS1993QOLFixes[name] == false)
end
if not sb("EnableWaterReserve") then
    print("[LOSQ] water reserve disabled by sandbox option")
    return R
end

local Jb = LOS.Jobs
local St = LOS.Storage
local W = LOS.Water
local QT = LOS.QTargets

local function reserveNeeded(npc)
    local obj, c, ssq = St.anchor()
    if not (obj and c and ssq) then return false end
    if not (St.hauling and St.hauling()) then return false end
    local have = (QT and QT.count and QT.count("water")) or 0
    local want = (QT and QT.get and QT.get("water")) or 0
    local cap = want > 0 and want or 12
    if have >= cap then return false end
    -- need at least one empty bottle in storage
    local function hasEmpty(cont)
        if not cont then return false end
        local items = cont:getItems()
        for i = 0, items:size() - 1 do
            if W.isFillable and W.isFillable(items:get(i)) then return true end
        end
        return false
    end
    local empty = hasEmpty(c)
    if not empty then
        for _, e in ipairs(St.containers() or {}) do
            if e and e.c and hasEmpty(e.c) then empty = true; break end
        end
    end
    if not empty then return false end
    local src = W.findSource(ssq:getX(), ssq:getY(), ssq:getZ(), W.FETCH_RADIUS or 60, npc)
    return src ~= nil
end

local function hasWater(t)
    for _, k in ipairs(t or {}) do if k == "water" then return true end end
    return false
end

-- rank runs on every chore decision of every idle survivor: the answer (which
-- scans storage and looks for water nearby) is kept for 30 seconds per survivor
local RESERVE_MS = 30000
local reserveCache = setmetatable({}, { __mode = "k" })
local function reserveNeededCached(npc)
    local t = getTimestampMs()
    local c = reserveCache[npc]
    if c and t < c.untilMs then return c.v end
    local ok, v = pcall(reserveNeeded, npc)
    v = ok and v or false
    if v and not (c and c.v) then LOS.log("[LOSQ] water reserve: filling spare bottles (stock below target)") end
    reserveCache[npc] = { v = v, untilMs = t + RESERVE_MS }
    return v
end

local origRank = Jb.rank
Jb.rank = function(kinds, npc, rec, now)
    local out, rows = origRank(kinds, npc, rec, now)
    if out and npc and not hasWater(out) then
        if reserveNeededCached(npc) then
            table.insert(out, "water")
        end
    end
    return out, rows
end

return R