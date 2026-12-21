-- Better Chores - A Last Ones Standing Submod
-- The submod's changes to five chores, hooked onto JGUAR's own files instead
-- of shipping edited copies of them (so the original files load unchanged):
--   Planks  - stops at the plank target; asks about a missing saw or logs
--   Clean   - asks about missing bleach or a mop
--   Salvage - asks about a missing hammer
--   (all three search every container in the base after "Use what's in the base")
--   Wood    - stops at the log target
--   Burn    - lets a burn go when the body it meant to light was moved
--   Corpses - a body that can't be dragged out anywhere is left alone a while
--   Walls, Barricade - name the job and what it needs in the materials question,
--             and search the base after "Use what's in the base"

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Planks"
require "LastOnesStanding/LOS_Clean"
require "LastOnesStanding/LOS_Salvage"
require "LastOnesStanding/LOS_Burn"
require "LastOnesStanding/LOS_Corpses"
require "LastOnesStanding/LOS_Wood"
require "LastOnesStanding/LOS_Walls"
require "LastOnesStanding/LOS_Barricade"
require "LastOnesStanding/LOSQ_MatAsk"
require "LastOnesStanding/LOSQ_MatAskBase"
require "LastOnesStanding/LOSQ_Targets"

local LOS = LastOnesStanding
local H = LOS.QChoreHooks or {}
if H.hooked then return H end
H.hooked = true
LOS.QChoreHooks = H

local M = LOS.MatAsk
local St = LOS.Storage
local IDLE_MS = 120000

-- Shared ------------------------------------------------------------------------

-- While a chore runs: which chore it is (for the materials question, see the
-- LOS.need hook in LOSQ_MatAsk) and whether its searches take in the base.
H.withBase = false
local function inChore(ctx, fn, ...)
    local prevCtx, prevBase = M.context, H.withBase
    M.context = ctx
    H.withBase = ctx.base ~= nil and M.useBase(ctx.base)
    local ok, r = pcall(fn, ...)
    M.context, H.withBase = prevCtx, prevBase
    if not ok then error(r, 0) end
    return r
end

-- The group's storage containers, plus every container in the base while a
-- chore the player told to "use what's in the base" is looking.
local plainContainers = St.containers
St.containers = function(...)
    local list = plainContainers(...)
    if not H.withBase then return list end
    local out, seen = {}, {}
    for _, e in ipairs(list) do
        seen[e.c] = true
        out[#out + 1] = e
    end
    for _, e in ipairs(M.baseContainers()) do
        if not seen[e.c] then out[#out + 1] = e end
    end
    return out
end

-- The walls look in the base's loose boxes when the group's "use the base" setting
-- is on; a chore told to "use what's in the base" turns it on for itself.
local plainUseBase = St.useBase
if plainUseBase then
    St.useBase = function(...)
        if H.withBase then return true end
        return plainUseBase(...)
    end
end

-- Wait a while, saying why once (the way each chore's own idle does).
local function wait(br, untilKey, saidKey, npc, now, line, tag, id)
    br[untilKey] = now + IDLE_MS
    if br[saidKey] ~= line then
        br[saidKey] = line
        LOS.say(npc, line)
        LOS.log("%s npc=%d waits: %s", tag, id, line)
    end
    return false
end

local function reached(key, id) return LOS.QTargets ~= nil and LOS.QTargets.reached(key, id) == true end

-- Planks ------------------------------------------------------------------------

local Pk = LOS.Planks
local PLANK_NEEDS = { "a saw", "logs" }
local NO_LOGS = "No logs left to saw."

local function sawnPlanks(npc)
    local items = npc:getInventory():getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if it:getFullType() == "Base.Plank" and it:getModData().LOS_Haul then return true end
    end
    return false
end

local plankStep = Pk.step
Pk.step = function(id, npc, br, rec, role, cur, now, ctx)
    -- the plank target: checked where a new job would be picked, before the saw and the logs
    if not cur and not br.plankBefore and not br.plankJob and now >= (br.plankIdleUntil or 0)
            and not sawnPlanks(npc) and St.target() and reached("planks", id) then
        return wait(br, "plankIdleUntil", "plankSaid", npc, now, "We've got enough planks for now.", "PLANKS", id)
    end
    -- out of logs: the original only says so and waits; ask the player instead
    -- (plankSaid is cleared first so the original says the line again, and the
    -- hook below sees that this very call found no logs)
    local idleBefore = br.plankIdleUntil
    local saidBefore = br.plankSaid
    if saidBefore == NO_LOGS then br.plankSaid = nil end
    local noLogs = false
    local say = LOS.say
    LOS.say = function(chr, line, ...)
        if chr == npc and line == NO_LOGS then
            noLogs = true
            return
        end
        return say(chr, line, ...)
    end
    local ok, r = pcall(inChore, { chore = "planks", needs = PLANK_NEEDS, base = "planks" }, plankStep,
        id, npc, br, rec, role, cur, now, ctx)
    LOS.say = say
    if not noLogs and saidBefore == NO_LOGS and br.plankSaid == nil and not br.plankJob then br.plankSaid = saidBefore end
    if not ok then error(r, 0) end
    if noLogs and br.plankSaid == NO_LOGS and br.plankIdleUntil ~= idleBefore then
        M.ask(id, npc, "log", "logs", "planks", PLANK_NEEDS)
    end
    return r
end

-- Clean -------------------------------------------------------------------------

local Cl = LOS.Clean
local cleanStep = Cl.step
local CLEAN_CTX = { chore = "clean", needs = { "bleach or cleaning liquid", "a mop, broom, sponge or cloth" }, base = "clean" }
Cl.step = function(...)
    return inChore(CLEAN_CTX, cleanStep, ...)
end

-- Salvage -----------------------------------------------------------------------

local Sv = LOS.Salvage
local salvageStep = Sv.step
local SALVAGE_CTX = { chore = "salvage", needs = { "a hammer" }, base = "salvage" }
Sv.step = function(...)
    return inChore(SALVAGE_CTX, salvageStep, ...)
end
-- how short of planks the base is: still counted from the group's storage only
local salvageNeed = Sv.need
Sv.need = function(...)
    local prev = H.withBase
    H.withBase = false
    local ok, a, b = pcall(salvageNeed, ...)
    H.withBase = prev
    if not ok then error(a, 0) end
    return a, b
end

-- Walls -------------------------------------------------------------------------

local Wl = LOS.Walls
local MAIN_WORD = { log = "logs", stick = "long sticks", plank = "planks" }
-- what one section of the wall being built takes, in words, for the question
local function wallNeeds()
    local w = Wl.get and Wl.get()
    local kind = nil
    for _, k in ipairs(Wl.KINDS or {}) do
        if w and k.key == w.kind then kind = k end
    end
    kind = kind or (Wl.KINDS and Wl.KINDS[1])
    if not kind then return nil end
    local out = { string.format("%d %s", kind.n or 1, MAIN_WORD[kind.main] or tostring(kind.main)) }
    if kind.ties and kind.ties > 0 then
        table.insert(out, kind.nails and string.format("%d nails", kind.ties)
            or string.format("%d bits of rope, twine or ripped sheets", kind.ties))
    end
    if kind.hammer then table.insert(out, "a hammer") end
    return out
end
local wallStep = Wl.step
local WALL_CTX = { chore = "walls", needs = wallNeeds, base = "walls" }
Wl.step = function(...)
    return inChore(WALL_CTX, wallStep, ...)
end

-- Barricade ---------------------------------------------------------------------

local Bc = LOS.Barricade
local boardStep = Bc.step
local BOARD_CTX = { chore = "barricade", needs = { "a hammer", "a plank", "2 nails" }, base = "barricade" }
Bc.step = function(...)
    return inChore(BOARD_CTX, boardStep, ...)
end

-- Wood --------------------------------------------------------------------------

local Wd = LOS.Wood
local WOOD_RADIUS, PILE_KEEP, MARK_LOGS = 25, 4, 2
local ENOUGH_LOGS = "We've got enough logs for now."

local function looseLog(sq, pile)
    if pile and IsoUtils.DistanceTo(sq:getX(), sq:getY(), pile:getX(), pile:getY()) <= PILE_KEEP then return false end
    local wos = sq:getWorldObjects()
    for i = 0, (wos and wos:size() or 0) - 1 do
        local it = wos:get(i):getItem()
        if it and it:getFullType() == "Base.Log" and not it:getModData().LOS_WallSite then return true end
    end
    return false
end

-- A log lying where the wood chore would pick it up (round its spot, or in a marked area)?
local function logsLying(rec, pile)
    local o = LOS.Orders.of(rec)
    local cell = getCell()
    if o and o.x then
        for dx = -WOOD_RADIUS, WOOD_RADIUS do
            for dy = -WOOD_RADIUS, WOOD_RADIUS do
                if dx * dx + dy * dy <= WOOD_RADIUS * WOOD_RADIUS then
                    local sq = cell:getGridSquare(o.x + dx, o.y + dy, o.z or 0)
                    if sq and looseLog(sq, pile) then return true end
                end
            end
        end
    end
    for _, a in ipairs(Wd.areas and Wd.areas() or {}) do
        for x = a.x1 - MARK_LOGS, a.x2 + MARK_LOGS do
            for y = a.y1 - MARK_LOGS, a.y2 + MARK_LOGS do
                local sq = cell:getGridSquare(x, y, a.z)
                if sq and looseLog(sq, pile) then return true end
            end
        end
    end
    return false
end

local function carriesLogs(npc)
    local items = npc:getInventory():getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if it:getFullType() == "Base.Log" and it:getModData().LOS_Haul then return true end
    end
    return false
end

local FELLING = { chop = true, axe = true, borrow = true }
local woodStep = Wd.step
Wd.step = function(id, npc, br, rec, role, cur, now, ctx)
    -- nothing to bring in or pick up, and the base holds the log target: no more trees
    if not cur and not br.woodJob and not br.woodUnload and now >= (br.woodIdleUntil or 0)
            and reached("logs", id) and not carriesLogs(npc) then
        local _, _, ssq = St.target()
        if ssq and not logsLying(rec, ssq) then
            return wait(br, "woodIdleUntil", "woodSaid", npc, now, ENOUGH_LOGS, "WOOD", id)
        end
    end
    local before = br.woodJob
    local r = inChore({ chore = "wood", block = function(who) return reached("logs", who) end }, woodStep,
        id, npc, br, rec, role, cur, now, ctx)
    -- it picked a tree (or an axe for one) though the base holds the target: let it go
    local job = br.woodJob
    if job and job ~= before and FELLING[job.kind] and reached("logs", id) then
        if LOS.Steps.current(br, "wood") then LOS.Steps.drop(npc, br, "the base holds the log target") end
        br.woodJob = nil
        ISTimedActionQueue.clear(npc)
        return wait(br, "woodIdleUntil", "woodSaid", npc, now, ENOUGH_LOGS, "WOOD", id)
    end
    return r
end

-- Corpses -----------------------------------------------------------------------
-- A body that can't be dragged out to any place for bodies (shut in a room, or on
-- an upper floor with no way down): the original only gives up on the spot it
-- tried and picks another, so the same survivor comes back for that body every
-- minute. After two tries every survivor leaves it alone for longer and does
-- something else (30 minutes, then 2 hours).

local Co = LOS.Corpses
local STUCK_TRIES = 2
local stuck = setmetatable({}, { __mode = "k" })   -- body -> { n = tries, untilMs = ... }

local function leaveStuck(br, now)
    br.corpseSkip = br.corpseSkip or {}
    for body, s in pairs(stuck) do
        if s.untilMs and now < s.untilMs and (br.corpseSkip[body] or 0) < s.untilMs then br.corpseSkip[body] = s.untilMs end
    end
end

local corpseStep = Co.step
Co.step = function(id, npc, br, rec, role, cur, now, ctx)
    now = now or getTimestampMs()
    leaveStuck(br, now)
    local job = br.corpse
    local r = corpseStep(id, npc, br, rec, role, cur, now, ctx)
    if job and job.over and job.overWhy == "no way there" and job.body then
        local s = stuck[job.body] or { n = 0 }
        stuck[job.body] = s
        s.n = s.n + 1
        if s.n >= STUCK_TRIES then
            local leave = (s.n >= STUCK_TRIES + 2) and 7200000 or 1800000
            s.untilMs = now + leave
            leaveStuck(br, now)
            local sq = job.body:getSquare()
            LOS.log("QOL BODY npc=%d: no way out with the body at %s after %d tries: everyone leaves it for %d minutes",
                id, sq and string.format("%d,%d,%d", sq:getX(), sq:getY(), sq:getZ()) or "?", s.n, math.floor(leave / 60000))
        end
    end
    return r
end

-- Burn --------------------------------------------------------------------------

local Bn = LOS.Burn
local function bodyThere(body)
    if body:getStaticMovingObjectIndex() < 0 then return false end
    local sq = body:getSquare()
    return sq ~= nil and sq:getDeadBodys():contains(body)
end

local burnStep = Bn.step
Bn.step = function(id, npc, br, ...)
    local job = br.burn
    if job and not job.lit and job.body and not bodyThere(job.body) then
        LOS.log("QOL BODY npc=%d: the body it meant to burn isn't there any more (moved or taken): lets the burn go", id)
        if LOS.Steps.current(br, "burn") then LOS.Steps.drop(npc, br, "the body is gone") end
        br.burn = nil
        return false
    end
    return burnStep(id, npc, br, ...)
end

return H
