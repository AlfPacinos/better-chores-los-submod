-- Better Chores - A Last Ones Standing Submod
-- Quiet chores: chopping, sawing, building walls, boarding windows and taking
-- furniture apart are loud, and noise draws the dead.
--   * At night (default 21:00 to 6:00) survivors don't start this work on their
--     own, between jobs or pitching in. A direct order (chop wood, saw planks)
--     still goes ahead at night: you asked for it.
--   * With zombies close by (default 20 tiles), nobody starts loud work at all,
--     orders included, until they are gone.
-- A blow already under way is finished; the next one waits. Other chores
-- (tidying, cleaning, cooking) carry on as usual.
require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Wood"
require "LastOnesStanding/LOS_Planks"
require "LastOnesStanding/LOS_Walls"
require "LastOnesStanding/LOS_Barricade"
require "LastOnesStanding/LOS_Salvage"
require "LastOnesStanding/LOS_Jobs"
require "LastOnesStanding/LOSQ_Status"

local LOS = LastOnesStanding
local Q = {}
LOS.QQuiet = Q

local function sbv(name, default)
    local t = SandboxVars and SandboxVars.LOS1993QOLFixes
    local v = t and t[name]
    if v == nil then return default end
    return v
end

if sbv("EnableQuietChores", true) == false then
    print("[LOSQ] quiet chores disabled by sandbox option")
    return Q
end

local LOUD = {
    wood = { mod = LOS.Wood, what = "chop wood" },
    planks = { mod = LOS.Planks, what = "saw planks" },
    walls = { mod = LOS.Walls, what = "build walls" },
    barricade = { mod = LOS.Barricade, what = "board up windows" },
    salvage = { mod = LOS.Salvage, what = "take furniture apart" },
}
Q.LOUD = LOUD

-- Night ------------------------------------------------------------------------

function Q.isNight()
    local from = tonumber(sbv("QuietNightStart", 21)) or 21
    local to = tonumber(sbv("QuietNightEnd", 6)) or 6
    if from == to then return false end
    local h = getGameTime():getTimeOfDay()
    if from < to then return h >= from and h < to end
    return h >= from or h < to
end

-- Zombies close by -------------------------------------------------------------

local CHECK_MS = 3000
local near = setmetatable({}, { __mode = "k" })

function Q.zombiesNear(npc)
    local r = tonumber(sbv("QuietZombieRadius", 20)) or 20
    if r <= 0 or not npc then return 0 end
    local now = getTimestampMs()
    local c = near[npc]
    if c and now < c.untilMs then return c.n end
    local n = 0
    local cell = getCell()
    local list = cell and cell:getZombieList()
    if list then
        local x, y, z = npc:getX(), npc:getY(), math.floor(npc:getZ())
        local r2 = r * r
        for i = 0, list:size() - 1 do
            local zed = list:get(i)
            if zed and not zed:isDead() and math.floor(zed:getZ()) == z then
                local dx, dy = zed:getX() - x, zed:getY() - y
                if dx * dx + dy * dy <= r2 then n = n + 1 end
            end
        end
    end
    near[npc] = { n = n, untilMs = now + CHECK_MS }
    return n
end

-- Why this survivor shouldn't start loud work now, or nil.
local function ordered(br, rec, kind)
    return rec and rec.order and rec.order.kind == kind and br.chore ~= kind
end

function Q.reason(kind, npc, br, rec)
    if not LOUD[kind] then return nil end
    local n = Q.zombiesNear(npc)
    if n > 0 then return string.format("Keeping quiet: %d zombie%s close by", n, n == 1 and "" or "s"), "zombies" end
    if Q.isNight() and not ordered(br, rec, kind) then return "Waiting for daylight to " .. LOUD[kind].what, "night" end
    return nil
end

-- Hooks ------------------------------------------------------------------------

local said = {}
local SAY_MS = 60000

local function wrap(kind, entry)
    local mod = entry.mod
    if not (mod and mod.step) then return end
    local orig = mod.step
    mod.step = function(id, npc, br, rec, role, cur, now, ctx)
        if not cur and npc and br then
            local why, what = Q.reason(kind, npc, br, rec)
            if why then
                LOS.QStatus.set(id, why, 30000)
                local key = id .. ":" .. kind .. ":" .. what
                if not said[key] or now - said[key] > SAY_MS then
                    said[key] = now
                    LOS.log("[LOSQ] QUIET npc=%d won't %s now: %s", id, entry.what, why)
                end
                return false
            end
        end
        return orig(id, npc, br, rec, role, cur, now, ctx)
    end
end

for kind, entry in pairs(LOUD) do wrap(kind, entry) end

-- Keep loud chores out of the "between jobs" pick while it is quiet time, so
-- survivors go straight to something they can do (tidying, cleaning...).
local Jb = LOS.Jobs
if Jb and Jb.rank and not Jb.LOSQ_quiet then
    Jb.LOSQ_quiet = true
    local rank = Jb.rank
    Jb.rank = function(kinds, npc, rec, now)
        local out, rows = rank(kinds, npc, rec, now)
        if out and npc then
            local id = LOS.idOf and LOS.idOf(npc)
            local br = id and LOS.Brain and LOS.Brain.state and LOS.Brain.state[id] or {}
            local kept = {}
            for _, k in ipairs(out) do
                if not Q.reason(k, npc, br, rec) then kept[#kept + 1] = k end
            end
            out = kept
        end
        return out, rows
    end
end

print("[LOSQ] quiet chores: loud work waits for daylight and for zombies to leave")
return Q
