-- Better Chores - A Last Ones Standing Submod
-- One shared look over the base, spread over many frames.
-- Walking every tile of a big base, and every item in its containers, in one
-- go makes the game stutter. This walks it a few milliseconds per frame, keeps
-- the result (the base's containers, and how many of each counted kind they and
-- the floor hold), and does it again every REFRESH_MS. The containers list
-- (LOSQ_MatAsk) and the stock targets (LOSQ_Targets) read from it.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"

local LOS = LastOnesStanding
local I = {}
LOS.QBaseIndex = I

local REFRESH_MS = 30000    -- a fresh look this often
local SLICE_MS = 3          -- at most this long per frame
local DEPTH = 2             -- how deep into bags inside containers counts go

local counters, counterKeys = {}, {}
local snap = nil            -- the last finished look
local job = nil             -- the look under way: { co, startedAt, ticks }
local nextAt = 0
local sliceUntil = nil

-- Kinds to count while looking: fn(item) returns how much the item adds.
function I.addCounter(key, fn)
    if not counters[key] then counterKeys[#counterKeys + 1] = key end
    counters[key] = fn
end

local function baseKey(b)
    local t = {}
    for _, p in ipairs(b.parts) do t[#t + 1] = string.format("%d,%d,%d,%d", p.x1, p.y1, p.x2, p.y2) end
    return table.concat(t, ";")
end

local function pause()
    if sliceUntil and getTimestampMs() >= sliceUntil then coroutine.yield() end
end

local function countItem(it, counts)
    for _, k in ipairs(counterKeys) do
        local n = counters[k](it)
        if n and n ~= 0 then counts[k] = (counts[k] or 0) + n end
    end
end

local function countIn(container, counts, depth)
    local items = container:getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        countItem(it, counts)
        if depth < DEPTH and instanceof(it, "InventoryContainer") then countIn(it:getItemContainer(), counts, depth + 1) end
    end
end

local function anyCount(counts)
    for _ in pairs(counts) do return true end
    return false
end

-- The whole look. Inside a coroutine it yields when its time this frame is up.
local function build()
    local St = LOS.Storage
    local b = St and St.base and St.base()
    if not (b and b.parts) then return { containers = {}, floor = {}, key = nil } end
    local out = { containers = {}, floor = {}, key = baseKey(b) }
    local seen = {}
    LOS.eachSquare(b.parts, function(sq)
        pause()
        local wos = sq:getWorldObjects()
        if wos and wos:size() > 0 then
            local counts = {}
            for i = 0, wos:size() - 1 do
                local it = wos:get(i):getItem()
                if it then countItem(it, counts) end
            end
            if anyCount(counts) then out.floor[sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()] = counts end
        end
        local objs = sq:getObjects()
        for i = 0, (objs and objs:size() or 0) - 1 do
            local o = objs:get(i)
            for ci = 0, o:getContainerCount() - 1 do
                local c = o:getContainerByIndex(ci)
                if c and not seen[c] then
                    seen[c] = true
                    local mark = St.markOf and St.markOf(o, ci)
                    local e = { obj = o, c = c, sq = sq,
                                private = type(mark) == "table" and mark.private == true,
                                cooks = St.cooksIn and St.cooksIn(c) or false }
                    if not e.private and not e.cooks then
                        local counts = {}
                        countIn(c, counts, 0)
                        if anyCount(counts) then e.counts = counts end
                    end
                    out.containers[#out.containers + 1] = e
                end
            end
        end
        return false
    end)
    return out
end

local function finish(result, now, ms, ticks)
    local before = snap
    snap = result
    nextAt = now + REFRESH_MS
    local n = 0
    for _ in pairs(result.floor) do n = n + 1 end
    if not before or #before.containers ~= #result.containers then
        LOS.log("QOL INDEX looked over the base: %d containers, %d floor tiles with things on them (%d ms over %d frames)",
            #result.containers, n, ms, ticks)
    end
end

local function tick()
    local now = getTimestampMs()
    if not job then
        if now < nextAt then return end
        if not coroutine then
            finish(build(), now, 0, 1)
            return
        end
        job = { co = coroutine.create(build), startedAt = now, ticks = 0 }
    end
    job.ticks = job.ticks + 1
    sliceUntil = getTimestampMs() + SLICE_MS
    local ok, result = coroutine.resume(job.co)
    sliceUntil = nil
    if not ok then
        print("[LOSQ] base index error: " .. tostring(result))
        job, nextAt = nil, now + REFRESH_MS
        return
    end
    if coroutine.status(job.co) == "dead" then
        local j = job
        job = nil
        finish(result, now, now - j.startedAt, j.ticks)
    end
end

-- The last finished look. Built at once the first time (or when the base's
-- shape changes); after that it only ever returns the kept one.
function I.get()
    local St = LOS.Storage
    local b = St and St.base and St.base()
    local key = b and b.parts and baseKey(b) or nil
    if snap and snap.key ~= key then snap, job = nil, nil end
    if not snap then
        local now = getTimestampMs()
        local t0 = now
        finish(build(), now, getTimestampMs() - t0, 1)
    end
    return snap
end

-- Look again soon (something big changed).
function I.refreshSoon() nextAt = 0 end

LOS.onTick("QBaseIndex.tick", function()
    local ok, err = pcall(tick)
    if not ok then
        sliceUntil, job = nil, nil
        print("[LOSQ] base index tick error: " .. tostring(err))
    end
end)

return I
