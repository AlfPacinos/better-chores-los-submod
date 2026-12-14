-- LOS 1993 - Better Base Chores
-- Materials question: when the walls or cleaning chore runs out of materials,
-- the survivor asks the player (in the talk radial menu) whether to use what
-- is lying around the base or to go out and look, instead of leaving at once.
-- For logs it also offers to chop the nearest trees; when those are more than
-- TREE_NEAR tiles away it says so, and the answer is the permission to go.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Orders"
require "LastOnesStanding/LOS_Wood"

local LOS = LastOnesStanding
local M = {}
LOS.MatAsk = M

local ASK_HOURS = 24          -- a question left unanswered is asked again after this
local CHOICE_HOURS = 24       -- how long "base", "look" or "chop" stays the group's answer
local WAIT_HOURS = 24         -- how long "wait for materials" keeps them from asking
-- materials that taking furniture apart gives: "scavenge" for these also allows salvage
M.SALVAGES = { plank = true, nails = true }
-- chores whose "scavenge" answer about those materials allows taking furniture apart
M.SALVAGE_FOR = { walls = true, barricade = true }

-- True while the player's answer lets survivors take furniture apart for materials.
function M.salvageAllowed()
    local f = LOS.Orders and LOS.Orders.playerFaction and LOS.Orders.playerFaction() or nil
    local now = getGameTime():getWorldAgeHours()
    for chore in pairs(M.SALVAGE_FOR) do
        local c = f and f.matChoice and f.matChoice[chore]
        if c and c.how == "look" and M.SALVAGES[c.key] and now < (c.untilH or 0) then return true end
    end
    return false
end
local BASE_CACHE_MS = 20000

M.TREE_NEAR = 100             -- trees further than this need the player's permission
local TREE_SEARCH = 180       -- how far it looks for a tree (loaded squares only)
local CHOP_TREES = 3          -- trees to fell before going back to its job
local CHOP_MAX_HOURS = 8      -- back to its job after this long whatever happens
local CHOP_RADIUS = 25        -- the wood chore's own reach around the order's spot

local CHORE_NAME = { walls = "the walls", clean = "the cleaning", barricade = "boarding up the windows",
                     planks = "making planks", salvage = "taking furniture apart",
                     fuel = "keeping things fueled", burn = "burning the bodies", wood = "cutting wood",
                     farm = "the garden", animals = "the animals", water = "fetching water", cook = "the cooking",
                     tailor = "mending clothes", mechanic = "the vehicles" }
-- the brain field that makes each chore wait; cleared after an answer so it tries again
local IDLE_KEY = { walls = "wallIdleUntil", clean = "cleanIdleUntil", barricade = "boardIdleUntil",
                   planks = "plankIdleUntil", salvage = "salvageIdleUntil", fuel = "upkeepIdleUntil",
                   wood = "woodIdleUntil", farm = "farmerIdleUntil", animals = "animalIdleUntil",
                   water = "fetchIdleUntil", cook = "cookIdleUntil", tailor = "tailorIdleUntil",
                   mechanic = "mechanicIdleUntil" }
-- for the chores that still call LOS.need themselves: which chore a missing thing is for
local KEY_CHORE = { petrol = "fuel", lighter = "burn", axe = "wood", seeds = "farm", digtool = "farm",
                    feed = "animals", bottle = "water", firewood = "cook", ["type:PropaneTank"] = "cook",
                    needle = "tailor", thread = "tailor", cloth = "tailor",
                    ["type:Wrench"] = "mechanic", ["type:EngineParts"] = "mechanic" }

-- chores whose own search takes in every container of the base when told to
M.BASE_SEARCH = { walls = true, clean = true, barricade = true, planks = true, salvage = true }

M.SCAVENGE_RANGE = 100        -- trips for materials stay within this many tiles of the base
local FAR_HOURS = 24          -- how long a yes to going further lasts

local function joinList(list)
    if not list or #list == 0 then return "" end
    if #list == 1 then return list[1] end
    return table.concat(list, ", ", 1, #list - 1) .. " and " .. list[#list]
end

M.version = 0                 -- bumped on every answer, so chores look again

local function hours() return getGameTime():getWorldAgeHours() end
local function faction() return LOS.Orders and LOS.Orders.playerFaction and LOS.Orders.playerFaction() or nil end

local function choice(f, chore)
    local c = f and f.matChoice and f.matChoice[chore]
    if c and hours() >= (c.untilH or 0) then
        f.matChoice[chore] = nil
        return nil
    end
    return c
end

-- True while the player has said to use what's around the base for this chore.
function M.useBase(chore)
    local c = choice(faction(), chore)
    return c ~= nil and c.how == "base"
end

-- Every container inside the base that isn't the group's storage, a private
-- box or a stove/oven. Group storage is searched by the chores already.
local baseCache, baseAt, baseVer = nil, 0, -1
function M.baseContainers()
    local now = getTimestampMs()
    if baseCache and now < baseAt and baseVer == M.version then return baseCache end
    local St = LOS.Storage
    local b = St and St.base and St.base()
    local out, seen = {}, {}
    if b and b.parts then
        LOS.eachSquare(b.parts, function(sq)
            local objs = sq:getObjects()
            for i = 0, (objs and objs:size() or 0) - 1 do
                local o = objs:get(i)
                for ci = 0, o:getContainerCount() - 1 do
                    local c = o:getContainerByIndex(ci)
                    if c and not seen[c] then
                        seen[c] = true
                        local mark = St.markOf and St.markOf(o, ci)
                        local private = type(mark) == "table" and mark.private
                        local cooks = St.cooksIn and St.cooksIn(c)
                        if not private and not cooks and not c:isEmpty() then
                            table.insert(out, { obj = o, c = c, sq = sq })
                        end
                    end
                end
            end
            return false
        end)
    end
    baseCache, baseAt, baseVer = out, now + BASE_CACHE_MS, M.version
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

local function sayTo(npc, text)
    if not npc then return end
    if LOS.sayRaw then LOS.sayRaw(npc, text) elseif LOS.say then LOS.say(npc, text) end
end

local function nameOf(id)
    local rec = LOS.Records and LOS.Records.get(id)
    if not (rec and rec.forename) then return "Someone" end
    if rec.surname and rec.surname ~= "" then return tostring(rec.forename) .. " " .. tostring(rec.surname) end
    return tostring(rec.forename)
end

local function raise(f, id, npc, key, label, chore, noBase, needs)
    local h = hours()
    local q = f.matAsk
    if q and h < (q.at or 0) + ASK_HOURS then
        -- already asked; only update it if the base turned out to have nothing
        if q.chore == chore and noBase and not q.noBase then q.noBase = true end
        return
    end
    -- "use what's in the base" is only offered for chores that can search the whole base
    local baseOpt = M.BASE_SEARCH[chore] and not noBase
    q = { chore = chore, key = key, label = label, by = id, at = h, noBase = (not baseOpt) or nil, needs = needs }
    if key == "log" and npc then q.tree = M.nearestTree(npc:getX(), npc:getY(), 0) end
    f.matAsk = q
    local thing = LOS.T and LOS.T(label or key) or (label or key)
    local job = CHORE_NAME[chore]

    -- what the job needs, and what is short
    local line
    if needs and #needs > 0 and job then
        line = string.format("For %s I need %s, and we're out of %s.", job, joinList(needs), thing)
    elseif job then
        line = string.format("We're out of %s for %s.", thing, job)
    else
        line = string.format("We're out of %s.", thing)
    end
    if noBase then line = line .. " There's none left anywhere in the base." end

    -- and the question: use the base, scavenge, or wait (and chop trees, for logs)
    local scavenge = M.SALVAGES[key] and M.SALVAGE_FOR[chore] and "scavenge for some (outside, or by taking furniture apart)"
        or "scavenge for some"
    local options = {}
    if baseOpt then table.insert(options, "use what's in the base") end
    table.insert(options, scavenge)
    table.insert(options, "wait until we get some")
    local ask = "Should I " .. table.concat(options, ", ", 1, #options - 1) .. ", or " .. options[#options] .. "?"
    if q.tree and q.tree.dist > M.TREE_NEAR then
        line = line .. string.format(" The nearest trees are about %d tiles away. Should I go that far to chop some? Or %s",
            q.tree.dist, string.lower(string.sub(ask, 1, 1)) .. string.sub(ask, 2))
    elseif q.tree then
        line = line .. " There are trees nearby I could chop. Or " .. string.lower(string.sub(ask, 1, 1)) .. string.sub(ask, 2)
    else
        line = line .. " " .. ask
    end
    sayTo(npc, line)
    local player = getSpecificPlayer(0)
    if player and not player:isDead() and player.setHaloNote then
        player:setHaloNote(nameOf(id) .. " needs " .. thing .. (job and (" for " .. job) or "") .. " (Talk menu)", 255, 220, 120, 400)
    end
    LOS.log("MATASK npc=%d asks about %s for %s%s%s", id, tostring(key), chore, noBase and " (nothing left in the base)" or "",
        q.tree and string.format(" (nearest trees %d tiles away at %d,%d)", q.tree.dist, q.tree.x, q.tree.y) or "")
end

-- Going further than SCAVENGE_RANGE needs the player's yes, which lasts a day.
function M.farAllowed()
    local f = faction()
    return f ~= nil and f.matFarUntil ~= nil and hours() < f.matFarUntil
end

-- The permission question: nothing left to search within range.
local function raiseFar(f, id, npc, key, label, chore, far)
    local h = hours()
    local q = f.matAsk
    if q and h < (q.at or 0) + ASK_HOURS then return end
    q = { chore = chore, key = key, label = label, by = id, at = h, far = far or {} }
    f.matAsk = q
    local thing = LOS.T and LOS.T(label or key) or (label or key)
    local line
    if far and far.dist then
        line = string.format("There's nothing left to search within %d tiles of the base. The nearest place I could try is about %d tiles away. Should I go that far for %s?",
            M.SCAVENGE_RANGE, far.dist, thing)
    else
        line = string.format("There's nothing left to search within %d tiles of the base. Should I go further out for %s?",
            M.SCAVENGE_RANGE, thing)
    end
    sayTo(npc, line)
    local player = getSpecificPlayer(0)
    if player and not player:isDead() and player.setHaloNote then
        player:setHaloNote(nameOf(id) .. " asks to go further for " .. thing .. " (Talk menu)", 255, 220, 120, 400)
    end
    LOS.log("MATASK npc=%d asks to go past %d tiles for %s (%s)", id, M.SCAVENGE_RANGE, tostring(key),
        far and far.dist and string.format("nearest place %d tiles from the base", far.dist) or "distance unknown")
end

-- Sends the survivor scavenging (the original LOS.need), within range. If
-- nothing is left within range, asks the player for permission to go further.
function M.goLook(id, npc, key, label, chore)
    M.lastFar = nil
    M.seeking = id
    local ok, sent = pcall(M.origNeed, id, npc, key, label)
    M.seeking = nil
    if not ok then
        print("[LOSQ] scavenging error: " .. tostring(sent))
        return false
    end
    if not sent and M.lastFar and not M.farAllowed() then
        local f = faction()
        if f then raiseFar(f, id, npc, key, label, chore, M.lastFar) end
    end
    M.lastFar = nil
    return sent
end

-- A trip for `key` ran out of places within range partway through: ask to go further.
function M.askFurther(id, key)
    local f = faction()
    if not f or M.farAllowed() then return end
    local npc = LOS.Bodies and LOS.Bodies.byId[id]
    local chore = KEY_CHORE[key]
    for ch, c in pairs(f.matChoice or {}) do
        if c.key == key then chore = ch end
    end
    local w = LOS.groupWants()[key]
    raiseFar(f, id, npc, key, w and w.label or key, chore or ("other:" .. tostring(key)), M.lastFar)
end

-- Called by the chores in place of LOS.need (and by LOS.need itself, below).
-- needs: optional list of what the job takes, as words ("2 planks", "a hammer").
-- Returns true when the survivor has been sent out (as LOS.need does).
function M.ask(id, npc, key, label, chore, needs)
    local rec = LOS.Records and LOS.Records.get(id)
    local f = faction()
    if not (f and rec and rec.role == "companion" and npc) then return M.origNeed(id, npc, key, label) end
    f.matChoice = f.matChoice or {}
    local c = choice(f, chore)
    if c and c.how == "chop" then
        -- chopping is only an answer about logs; while it runs, the logs are coming
        if key == "log" and f.matChop then
            LOS.groupWant(key, label, true)
            return false
        end
        if key == "log" then f.matChoice[chore] = nil end
        c = nil
    end
    if c and c.how == "look" then return M.goLook(id, npc, key, label, chore) end
    LOS.groupWant(key, label, true)
    if c and c.how == "wait" then return false end
    if c and c.how == "base" then
        -- the chore already searched the whole base and still came up short
        f.matChoice[chore] = nil
        M.version = M.version + 1
        raise(f, id, npc, key, label, chore, true, needs)
        return false
    end
    raise(f, id, npc, key, label, chore, false, needs)
    return false
end

-- The question waiting for this survivor, if any (shown in its talk menu).
function M.pendingFor(id)
    local f = faction()
    local q = f and f.matAsk
    if not q then return nil end
    if hours() >= (q.at or 0) + ASK_HOURS then
        f.matAsk = nil
        return nil
    end
    if q.by == id then return q end
    -- the one who asked is gone: any companion can take the answer
    local asker = LOS.Bodies and LOS.Bodies.byId[q.by]
    local rec = LOS.Records and LOS.Records.get(id)
    if (not asker or asker:isDead()) and rec and rec.role == "companion" then return q end
    return nil
end

-- Sends the survivor to chop the trees around the one it found, keeping its
-- current order to go back to afterwards.
local function startChop(f, id, q)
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

local REPLY = {
    base = "Alright, I'll see what we've got around here.",
    look = "Okay, I'll go scavenge for some.",
    lookSalvage = "Okay, I'll scavenge for some, and take some furniture apart if I have to.",
    wait = "Alright, I'll wait until we get some.",
    chop = "Okay, I'll go chop some trees.",
    far = "Alright, I'll go further out.",
}

-- Radial menu answer: how = "base", "look", "chop", "far" or "wait".
function M.answer(id, how)
    local f = faction()
    local q = f and f.matAsk
    if not q then return end
    f.matAsk = nil
    f.matChoice = f.matChoice or {}
    local h = hours()
    if how == "far" then
        -- permission to go past the range: scavenge, now allowed further out
        f.matFarUntil = h + FAR_HOURS
        how = "look"
        local w = LOS.groupWants()[q.key]
        if w then w.seekAt = nil end
        local npc = LOS.Bodies and LOS.Bodies.byId[id]
        sayTo(npc, REPLY.far)
        LOS.log("MATASK npc=%d: the player says to go past %d tiles for %s (for a day)", id, M.SCAVENGE_RANGE, tostring(q.key))
        f.matChoice[q.chore] = { how = "look", untilH = h + CHOICE_HOURS, key = q.key }
        M.version = M.version + 1
        if npc then M.goLook(id, npc, q.key, q.label, q.chore) end
        return
    end
    f.matChoice[q.chore] = { how = how, untilH = h + (how == "wait" and WAIT_HOURS or CHOICE_HOURS), key = q.key }
    M.version = M.version + 1
    local npc = LOS.Bodies and LOS.Bodies.byId[id]
    LOS.log("MATASK npc=%d: the player says '%s' about %s for %s", id, tostring(how), tostring(q.key), tostring(q.chore))
    if how == "chop" then
        if startChop(f, id, q) then sayTo(npc, REPLY.chop) else f.matChoice[q.chore] = nil end
        return
    end
    if how == "look" and M.SALVAGES[q.key] then sayTo(npc, REPLY.lookSalvage) else sayTo(npc, REPLY[how] or REPLY.wait) end
    -- let the chores try again right away
    local idleKey = IDLE_KEY[q.chore]
    local salvageToo = how == "look" and M.SALVAGES[q.key] and M.SALVAGE_FOR[q.chore]
    for bid in pairs(LOS.Bodies and LOS.Bodies.byId or {}) do
        local br = LOS.Brain and LOS.Brain.get and LOS.Brain.get(bid)
        if br and idleKey then br[idleKey] = 0 end
        if br and salvageToo then br.salvageIdleUntil = 0 end
    end
    if how == "look" and npc then M.goLook(id, npc, q.key, q.label, q.chore) end
end

-- Every other chore that runs short calls LOS.need: send it through the question
-- too, so nobody goes scavenging without the player's say.
M.origNeed = M.origNeed or LOS.need
if not M.needHooked then
    M.needHooked = true
    LOS.need = function(id, npc, key, label)
        local chore = KEY_CHORE[key] or ("other:" .. tostring(key))
        return M.ask(id, npc, key, label, chore)
    end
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
    if not npc or npc:isDead() then return end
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
