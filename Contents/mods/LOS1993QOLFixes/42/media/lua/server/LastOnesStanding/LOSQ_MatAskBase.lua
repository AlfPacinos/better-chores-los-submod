-- Better Chores - A Last Ones Standing Submod
-- Materials question, part 2: the base's own containers. "Use what's in the
-- base" makes the chores search these too (see LOSQ_MatAsk.lua).

require "LastOnesStanding/LOSQ_MatAsk"
require "LastOnesStanding/LOSQ_BaseIndex"

local LOS = LastOnesStanding
local M = LOS.MatAsk

local BASE_CACHE_MS = 5000     -- the list is cheap now; only the empty check is redone

-- Every container inside the base that isn't a private box or a stove/oven
-- and has something in it. Taken from the shared look over the base
-- (LOSQ_BaseIndex), which spreads the walk over many frames.
local baseCache, baseAt = nil, 0
function M.baseContainers()
    local now = getTimestampMs()
    if baseCache and now < baseAt then return baseCache end
    local out = {}
    local index = LOS.QBaseIndex and LOS.QBaseIndex.get()
    for _, e in ipairs(index and index.containers or {}) do
        if not e.private and not e.cooks and e.obj:getSquare() and not e.c:isEmpty() then
            out[#out + 1] = { obj = e.obj, c = e.c, sq = e.sq }
        end
    end
    baseCache, baseAt = out, now + BASE_CACHE_MS
    return out
end

-- The first item matching pred in any container around the base (see above).
-- Returns item, obj, container, square.
function M.findInBase(pred)
    for _, e in ipairs(M.baseContainers()) do
        local it = e.c:getFirstEvalRecurse(pred)
        if it then return it, e.obj, e.c, e.sq end
    end
    return nil
end
