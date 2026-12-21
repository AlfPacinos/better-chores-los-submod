-- Better Chores - A Last Ones Standing Submod
-- Saving food before it spoils. When raw food in the base is close to going off
-- (a day or less by default, as when a fridge loses power) and nobody has been
-- told to cook, an idle survivor takes up cooking between jobs.
-- The original's cook does the rest: it takes what spoils soonest first, and
-- its kitchen dries herbs and grain on drying racks and puts vegetables in jars.
-- One cook at a time (the original's chore claim); a survivor ordered to cook
-- makes this unnecessary, so it stays out of the way then.
require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Jobs"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Cook"
require "LastOnesStanding/LOSQ_Status"

local LOS = LastOnesStanding
local F = {}
LOS.QSaveFood = F

local function sbv(name, default)
    local t = SandboxVars and SandboxVars.LOS1993QOLFixes
    local v = t and t[name]
    if v == nil then return default end
    return v
end

if sbv("EnableSaveFood", true) == false then
    print("[LOSQ] saving food disabled by sandbox option")
    return F
end

local SCAN_MS = 60000

local function daysLeft(it)
    local off = it:getOffAgeMax()
    if not off or off <= 0 or off >= 1e8 then return nil end
    return off - it:getAge()
end

-- Food the cook can still use: raw, not rotten, not frozen, not vermin.
local function savable(it)
    if not instanceof(it, "Food") then return false end
    if not (it:isCookable() and not it:isCooked() and not it:isBurnt() and not it:isRotten() and not it:isFrozen()) then
        return false
    end
    local N = LOS.Needs
    if N and N.vermin and N.vermin(it) then return false end
    return true
end

local cache = { untilMs = 0, n = 0, first = nil }

-- How many raw foods in the base go off within the limit, and the first one's name.
function F.spoiling(now)
    if now < cache.untilMs then return cache.n, cache.first end
    local limit = tonumber(sbv("SaveFoodDays", 1)) or 1
    local n, first = 0, nil
    local St = LOS.Storage
    if St and St.base and St.base() and St.containers then
        for _, e in ipairs(St.containers() or {}) do
            local items = e.c and e.c:getItems()
            for i = 0, (items and items:size() or 0) - 1 do
                local it = items:get(i)
                if savable(it) then
                    local d = daysLeft(it)
                    if d and d <= limit then
                        n = n + 1
                        first = first or it:getDisplayName()
                    end
                end
            end
        end
    end
    cache = { untilMs = now + SCAN_MS, n = n, first = first }
    return n, first
end

-- Somebody already has the cook order: they look after it.
local function hasCook()
    local O = LOS.Orders
    local f = O and O.playerFaction and O.playerFaction()
    for _, id in ipairs(f and f.members or {}) do
        local rec = LOS.Records and LOS.Records.get(id)
        local npc = LOS.Bodies and LOS.Bodies.byId[id]
        if rec and npc and not npc:isDead() and rec.order and rec.order.kind == "cook" then return true end
    end
    return false
end

local function has(t, k)
    for _, v in ipairs(t or {}) do if v == k then return true end end
    return false
end

local said = {}

local Jb = LOS.Jobs
if Jb and Jb.rank and not Jb.LOSQ_saveFood then
    Jb.LOSQ_saveFood = true
    local rank = Jb.rank
    Jb.rank = function(kinds, npc, rec, now)
        local out, rows = rank(kinds, npc, rec, now)
        -- only for survivors on chores: a lead hand pitching in (own order) stops
        -- pitching once a batch is on the go and would strand it with the food
        local onChores = rec and rec.order and rec.order.kind == "chores"
        if out and npc and onChores and rec.role == "companion" and not has(out, "cook") then
            local t = now or getTimestampMs()
            local n, first = F.spoiling(t)
            if n > 0 and not hasCook() then
                -- before the other chores: food that spoils is lost for good
                table.insert(out, 1, "cook")
                local id = LOS.idOf and LOS.idOf(npc)
                if id and (not said[id] or t - said[id] > 300000) then
                    said[id] = t
                    LOS.log("[LOSQ] SAVEFOOD npc=%d: %d raw food(s) about to spoil (%s): cooks between jobs", id, n, tostring(first))
                end
            end
        end
        return out, rows
    end
end

-- Cooking taken up as a chore stops once nothing is about to spoil: no new
-- batch starts then (a batch on the go is finished). A survivor ordered to cook
-- is not affected.
local Ck = LOS.Cook
if Ck and Ck.step and not Ck.LOSQ_saveFood then
    Ck.LOSQ_saveFood = true
    local step = Ck.step
    Ck.step = function(id, npc, br, rec, role, cur, now, ctx)
        local chore = br and br.chore == "cook" and not (rec and rec.order and rec.order.kind == "cook")
        if chore and not br.cookJob and not cur then
            if F.spoiling(now or getTimestampMs()) == 0 then
                LOS.QStatus.clear(id)
                return false
            end
            LOS.QStatus.set(id, "Cooking food before it spoils", 120000)
        end
        local ok = step(id, npc, br, rec, role, cur, now, ctx)
        -- a batch just finished: count again before deciding on the next one
        if chore and not br.cookJob then cache.untilMs = 0 end
        return ok
    end
end

print("[LOSQ] saving food: an idle survivor cooks what is about to spoil")
return F
