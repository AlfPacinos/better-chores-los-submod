


































require "BuildingObjects/ISBuildIsoEntity"
require "BuildingObjects/TimedActions/ISBuildAction"
require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Records"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Scavenge"
require "TimedActions/ISBaseTimedAction"
require "TimedActions/ISTransferAction"

local LOS = LastOnesStanding
local Wl = {}
LOS.Walls = Wl

local Z = 0
local WORK_FROM, WORK_UNTIL = 7, 20
local NEAR_LINE = 10
local CLAIM_MS = 300000
local IDLE_MS = 60000
local SKIP_MS = 90000
local BLOCK_HOURS = 24
local SOURCES_MS = 15000
local REPORT_MS = 2000
local WOODPILE = 4
local CARRY_REACH = 2.0
local NUDGES = 2
local MAX_FAILS = 3
local FAILED_REST_MS = 600000
local WAITING_MS = 180000
local CAR_BLOCK_HOURS = 1

local WANT_LABEL = { log = "logs", stick = "long sticks", ties = "rope, twine or ripped sheets", plank = "planks", nails = "nails",
                     hammer = "a hammer" }










local FRAMES = { woodenwallframe = true, metalwallframe = true }
local STAGES_1 = FRAMES
local STAGES_2 = { woodenwallframe = true, metalwallframe = true, woodenwalllvl1 = true }
local STAGES_3 = { woodenwallframe = true, metalwallframe = true, woodenwalllvl1 = true, woodenwalllvl2 = true }
Wl.KINDS = {
    { key = "LogWall", label = "Log wall", main = "log", n = 4, ties = 4, closes = true, xp = 10 },
    { key = "WoodenWallLvl1", label = "Wood wall (Carp. 2)", main = "plank", n = 2, ties = 4, nails = true, hammer = true, skill = 2, xp = 20, stages = STAGES_1, closes = true },
    { key = "WoodenWallLvl2", label = "Wood wall (Carp. 4)", main = "plank", n = 2, ties = 4, nails = true, hammer = true, skill = 4, xp = 40, stages = STAGES_2, closes = true },
    { key = "WoodenWallLvl3", label = "Wood wall (Carp. 6)", main = "plank", n = 2, ties = 4, nails = true, hammer = true, skill = 6, xp = 60, stages = STAGES_3, closes = true },
    { key = "LogFence", label = "Log fence (low)", main = "log", n = 2, ties = 2, xp = 5 },
    { key = "StickFence", label = "Stick fence (low)", main = "stick", n = 6, ties = 2, xp = 1 },
    { key = "WoodFenceLvl1", label = "Wood fence (Carp. 3)", main = "plank", n = 2, ties = 2, nails = true, hammer = true, skill = 3, xp = 30 },
    { key = "WoodFenceLvl2", label = "Wood fence (Carp. 5)", main = "plank", n = 2, ties = 2, nails = true, hammer = true, skill = 5, xp = 50 },
    { key = "WoodFenceLvl3", label = "Wood fence (Carp. 7)", main = "plank", n = 2, ties = 2, nails = true, hammer = true, skill = 7, xp = 70 },
}
Wl.GATE = { key = "LogGate", label = "Wide log gate", main = "log", n = 5, ties = 5, xp = 10 }
Wl.FRAME = { key = "WoodenWallFrame", label = "Wood wall frame", main = "plank", n = 2, ties = 2, nails = true, hammer = true, skill = 2, xp = 20 }

local KIND = {}
for _, k in ipairs(Wl.KINDS) do KIND[k.key] = k end
KIND[Wl.GATE.key] = Wl.GATE
KIND[Wl.FRAME.key] = Wl.FRAME
Wl.KIND = KIND


local TIES = { "Base.RippedSheets", "Base.RippedSheetsDirty", "Base.Twine", "Base.SheetRope", "Base.Rope" }
local TIE_RANK = {}
for i, t in ipairs(TIES) do TIE_RANK[t] = i end
local STICKS = { ["Base.LongStick"] = true, ["Base.Sapling"] = true }

local function isLog(it) return it:getFullType() == "Base.Log" end
local function isStick(it) return STICKS[it:getFullType()] == true end
local function isTie(it) return TIE_RANK[it:getFullType()] ~= nil end
local function isPlank(it) return it:getFullType() == "Base.Plank" end
local function isNail(it) return it:getFullType() == "Base.Nails" end
local function isNailsBox(it) return it:getFullType() == "Base.NailsBox" end
local function isHammer(it) return it:hasTag(ItemTag.HAMMER) and not it:isBroken() end
local function tieOf(kind) return kind.nails and isNail or isTie end

Wl.ITEM_TESTS = { log = isLog, stick = isStick, ties = isTie, plank = isPlank, hammer = isHammer,
                  nails = function(it) return isNail(it) or isNailsBox(it) end }
local MATCH = { log = isLog, stick = isStick, ties = isTie, plank = isPlank }
local OPEN_BOX = "OpenBox100"
local NAILS_IN_BOX = 100
local BOX_TRIES = 2

local claims = {}
local status = {}
local srcCache, srcAt = nil, 0
local report, reportAt = nil, 0
local cache = {}

local function faction()
    return LOS.Orders and LOS.Orders.playerFaction() or nil
end

function Wl.get()
    local f = faction()
    return f and f.walls or nil
end


local function plan()
    local f = faction()
    if not f then return nil end
    if not f.walls then
        f.walls = { kind = "LogWall", gates = {}, anyone = true, workers = {}, blocked = {}, on = false, paused = false }
    end
    return f.walls
end
Wl.plan = plan

local function fresh()
    report, srcAt = nil, 0
end




local function partsOf(w)
    if w and w.own and #w.own > 0 then return w.own, true end
    local b = LOS.Storage.base()
    return b and b.parts or nil, false
end

function Wl.ownLine()
    local w = Wl.get()
    return w ~= nil and w.own ~= nil and #w.own > 0
end

local function inParts(parts, x, y)
    for _, p in ipairs(parts) do
        if x >= p.x1 and x <= p.x2 and y >= p.y1 and y <= p.y2 then return true end
    end
    return false
end

local function keyOf(x, y, north) return string.format("%d,%d,%s", x, y, north and "N" or "W") end
Wl.keyOf = keyOf


function Wl.box()
    local parts = partsOf(Wl.get())
    if not parts or #parts == 0 then return nil end
    local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge
    for _, p in ipairs(parts) do
        x1, y1 = math.min(x1, p.x1), math.min(y1, p.y1)
        x2, y2 = math.max(x2, p.x2), math.max(y2, p.y2)
    end
    return x1, y1, x2, y2
end



function Wl.segments()
    local parts = partsOf(Wl.get())
    if not parts or #parts == 0 then return {}, {} end

    local sig = #parts
    for _, p in ipairs(parts) do sig = (sig * 31 + p.x1 * 7 + p.y1 * 13 + p.x2 * 17 + p.y2 * 19) % 2147483647 end
    if cache.parts == parts and cache.sig == sig then return cache.segs, cache.byKey end
    local segs, byKey = {}, {}
    local function add(x, y, north, ix, iy, ox, oy, side)
        local k = keyOf(x, y, north)
        if byKey[k] then return end
        local s = { key = k, x = x, y = y, north = north, ix = ix, iy = iy, ox = ox, oy = oy, side = side }
        table.insert(segs, s)
        byKey[k] = s
    end


    LOS.eachTile(parts, function(x, y)
        if not inParts(parts, x, y - 1) then add(x, y, true, x, y, x, y - 1, "north") end
        if not inParts(parts, x, y + 1) then add(x, y + 1, true, x, y, x, y + 1, "south") end
        if not inParts(parts, x - 1, y) then add(x, y, false, x, y, x - 1, y, "west") end
        if not inParts(parts, x + 1, y) then add(x + 1, y, false, x, y, x + 1, y, "east") end
        return false
    end)
    cache.parts, cache.sig, cache.segs, cache.byKey = parts, sig, segs, byKey
    return segs, byKey
end

local function nextKey(s) return s.north and keyOf(s.x + 1, s.y, true) or keyOf(s.x, s.y + 1, false) end
local function prevKey(s) return s.north and keyOf(s.x - 1, s.y, true) or keyOf(s.x, s.y - 1, false) end



function Wl.gateOf(key)
    local w = Wl.get()
    if not (w and w.gates) then return nil end
    local _, byKey = Wl.segments()
    local s = byKey[key]
    if not s then return nil end
    if w.gates[key] then
        local n = byKey[nextKey(s)]
        return (n and n.side == s.side) and key or nil
    end
    local p = byKey[prevKey(s)]
    if p and p.side == s.side and w.gates[p.key] then return p.key end
    return nil
end



local function hasRoom(sq) return sq ~= nil and sq:getRoom() ~= nil end



local function stageOn(sq, north, stages)
    local list = sq:getSpecialObjects()
    for i = 0, list:size() - 1 do
        local o = list:get(i)
        if instanceof(o, "IsoThumpable") and o:getNorth() == north then
            local name = o:getName()
            if name and stages[string.lower(name)] then return o end
        end
    end
    return nil
end



local function standing(sq, north)
    local dw = sq:getDoorOrWindow(north)
    if dw then
        local door = instanceof(dw, "IsoDoor") or (instanceof(dw, "IsoThumpable") and dw:isDoor())
        return instanceof(dw, "IsoThumpable") and "built" or "wall", door
    end
    if sq:getGarageDoor(north) then return "wall", true end
    local o = sq:getWall(north) or sq:getHoppable(north)
    if not o then
        if stageOn(sq, north, FRAMES) then return "built", false end
        return nil, false
    end
    local sprite = o:getSprite()
    local props = sprite and sprite:getProperties()
    local doorway = props ~= nil and props:has(north and IsoFlagType.DoorWallN or IsoFlagType.DoorWallW)
    return instanceof(o, "IsoThumpable") and "built" or "wall", doorway
end

local function blockedNow(w, key)
    local untilH = w and w.blocked and w.blocked[key]
    return untilH ~= nil and getGameTime():getWorldAgeHours() < untilH
end




function Wl.stateOf(s, w, now)
    local cell = getCell()
    local sq = cell:getGridSquare(s.x, s.y, Z)
    if not sq then return "unknown", false end
    local st, way = standing(sq, s.north)
    if st then
        local planned = w and KIND[w.kind]
        if st == "built" and planned and planned.stages and stageOn(sq, s.north, planned.stages) and not Wl.gateOf(s.key) then
            local c = claims[s.key]
            if c and now < c.untilMs and LOS.Bodies.byId[c.id] then return "going", false, true end
            if blockedNow(w, s.key) then return "blocked", false, true end
            return "todo", false, true
        end
        return st, way
    end

    if hasRoom(cell:getGridSquare(s.ix, s.iy, Z)) or hasRoom(cell:getGridSquare(s.ox, s.oy, Z)) then return "house", false end
    local c = claims[Wl.gateOf(s.key) or s.key]
    if c and now < c.untilMs and LOS.Bodies.byId[c.id] then return "going", false end
    if blockedNow(w, s.key) then return "blocked", false end
    return "todo", false
end



local function markedContainer(mark)
    return LOS.Storage.boxOfMark(mark)
end


local function onSite(it, now)
    local site = it:getModData().LOS_WallSite
    local c = site and claims[site]
    return c ~= nil and now < c.untilMs and LOS.Bodies.byId[c.id] ~= nil
end
Wl.onSite = onSite


local function sources(now)
    -- mod change: look again when the player answers a materials question
    local matVer = LOS.MatAsk and LOS.MatAsk.version or 0
    if srcCache and now < srcAt and srcCache.matVer == matVer then return srcCache end
    local St, cell = LOS.Storage, getCell()
    local conts, ground, seen, looked = {}, {}, {}, {}
    local function addContainer(obj, c, sq)
        if obj and c and not seen[c] then
            seen[c] = true
            table.insert(conts, { obj = obj, c = c, sq = sq })
        end
    end
    local function groundAt(x, y, z)
        local k = x .. "," .. y .. "," .. z
        if looked[k] then return end
        looked[k] = true
        local sq = cell:getGridSquare(x, y, z)
        local wos = sq and sq:getWorldObjects()
        for i = 0, (wos and wos:size() or 0) - 1 do
            local wo = wos:get(i)
            local it = wo:getItem()
            if it and (isLog(it) or isStick(it) or isTie(it) or isPlank(it) or isNail(it) or isNailsBox(it)) and not onSite(it, now) then
                table.insert(ground, { wo = wo, sq = sq, item = it })
            end
        end
    end

    for _, e in ipairs(St.mains()) do
        addContainer(e.obj, e.c, e.sq)
        for dx = -WOODPILE, WOODPILE do
            for dy = -WOODPILE, WOODPILE do groundAt(e.sq:getX() + dx, e.sq:getY() + dy, e.sq:getZ()) end
        end
    end
    for _, mark in pairs(St.marks()) do
        if type(mark) == "table" and mark.x and not mark.private and St.inBase(mark.x, mark.y) then
            addContainer(markedContainer(mark))
        end
    end
    -- mod change: the player said to use what's around the base: every container in it
    if LOS.MatAsk and LOS.MatAsk.useBase("walls") then
        for _, e in ipairs(LOS.MatAsk.baseContainers()) do addContainer(e.obj, e.c, e.sq) end
    end
    local b = St.base()
    for _, p in ipairs(b and b.parts or {}) do
        for y = p.y1, p.y2 do
            for x = p.x1, p.x2 do groundAt(x, y, Z) end
        end
    end
    srcCache, srcAt = { conts = conts, ground = ground, matVer = matVer }, now + SOURCES_MS
    return srcCache
end


local function inStock(now)
    local src = sources(now)
    local n = { log = 0, stick = 0, ties = 0, plank = 0, nails = 0 }
    local function count(it)
        if isLog(it) then n.log = n.log + 1
        elseif isStick(it) then n.stick = n.stick + 1
        elseif isTie(it) then n.ties = n.ties + 1
        elseif isPlank(it) then n.plank = n.plank + 1
        elseif isNail(it) then n.nails = n.nails + 1
        elseif isNailsBox(it) then n.nails = n.nails + NAILS_IN_BOX end
    end
    for _, e in ipairs(src.conts) do
        local items = e.c:getItems()
        for i = 0, items:size() - 1 do count(items:get(i)) end
    end
    for _, g in ipairs(src.ground) do
        if g.wo:getSquare() then count(g.item) end
    end
    return n
end


local function carried(npc, pred)
    local out = {}
    local function walk(c, depth)
        local items = c:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if pred(it) then table.insert(out, it) end
            if depth < 2 and instanceof(it, "InventoryContainer") then walk(it:getItemContainer(), depth + 1) end
        end
    end
    walk(npc:getInventory(), 0)
    return out
end

local function byTieRank(a, b) return TIE_RANK[a:getFullType()] < TIE_RANK[b:getFullType()] end

local function toMainInventory(npc, it)
    local c = it:getContainer()
    if c and c ~= npc:getInventory() then
        c:Remove(it)
        npc:getInventory():AddItem(it)
    end
end



local function lyingRound(sq, pred)
    local out = {}
    if not sq then return out end
    local cell = getCell()
    for dx = -1, 1 do
        for dy = -1, 1 do
            local s = cell:getGridSquare(sq:getX() + dx, sq:getY() + dy, sq:getZ())
            local wos = s and s:getWorldObjects()
            for i = 0, (wos and wos:size() or 0) - 1 do
                local it = wos:get(i):getItem()
                if it and pred(it) then table.insert(out, it) end
            end
        end
    end
    return out
end



local function wanting(npc, kind, stand)
    local pile = #lyingRound(stand, MATCH[kind.main])
    local tie = tieOf(kind)
    local ties = #carried(npc, tie) + #lyingRound(stand, tie)
    return math.max(0, kind.n - pile), math.max(0, kind.ties - ties)
end





local function sqKey(sq) return sq and (sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()) or nil end
local function skipped(skip, sq, now)
    local k = skip and sqKey(sq)
    return k ~= nil and skip[k] ~= nil and now < skip[k]
end
local NO_REACH_MS = 300000



local function hammerMate(npc, id, br, now)
    local mw = LOS.Base and LOS.Base.mateWith
    if not mw then return nil end
    local body, mid, it = mw(npc, id, function(x) return isHammer(x) and not x:isEquipped() end, br.wallBorrowNo, now)
    if not body then return nil end
    local stand = LOS.Scavenge.standingSquare(npc, body:getCurrentSquare())
    if not stand then return nil end
    return { kind = "borrow", body = body, mateId = mid, item = it, stand = stand }
end
local function fetchJob(npc, now, kind, wantMain, wantTies, skip)
    local src = sources(now)
    local best, bestD = nil, nil
    local function consider(job, sq)
        if skipped(skip, sq, now) then return end
        local d = IsoUtils.DistanceToSquared(npc:getX(), npc:getY(), sq:getX() + 0.5, sq:getY() + 0.5)
        if not bestD or d < bestD then best, bestD = job, d end
    end
    local main = MATCH[kind.main]
    local tie = tieOf(kind)
    for _, e in ipairs(src.conts) do
        local picks, ties, box = {}, {}, nil
        local items = e.c:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if #picks < wantMain and main(it) then
                table.insert(picks, it)
            elseif wantTies > 0 and tie(it) then
                table.insert(ties, it)
            elseif kind.nails and wantTies > 0 and not box and isNailsBox(it) then
                box = it
            end
        end

        if #ties == 0 and box then table.insert(ties, box) end
        if #picks > 0 or (wantMain == 0 and #ties > 0) then
            if not kind.nails then table.sort(ties, byTieRank) end
            for i = 1, math.min(wantTies, #ties) do table.insert(picks, ties[i]) end
            consider({ kind = "carry", object = e.obj, container = e.c, picks = picks, sq = e.sq }, e.sq)
        end
    end
    for _, g in ipairs(src.ground) do
        local it = g.item
        if g.wo:getSquare() and ((wantMain > 0 and main(it))
            or (wantMain == 0 and wantTies > 0 and (tie(it) or (kind.nails and isNailsBox(it))))) then
            consider({ kind = "carry", worldItem = g.wo, picks = { it }, sq = g.sq }, g.sq)
        end
    end
    if not best then return nil end
    if best.worldItem and best.sq:isFree(false) then
        best.stand = best.sq
    else
        best.stand = LOS.Scavenge.standingSquare(npc, best.sq)
    end
    return best.stand and best or nil
end




local function isCarry(it) return it ~= nil and it:getModData().LOS_WallCarry == true end


local function rearm(npc, br)
    local prev = br and br.toolPrevWeapon
    if br then br.toolPrevWeapon = nil end
    if not (prev and npc:getInventory():containsRecursive(prev)) then return end
    if npc:getPrimaryHandItem() == prev then return end
    toMainInventory(npc, prev)
    npc:setSecondaryHandItem(nil)
    LOS.Bodies.equip(npc, prev)
end





LOSCarry = ISBaseTimedAction:derive("LOSCarry")

local function sourceSquare(a)
    if a.worldItem then return a.worldItem:getSquare() end
    return a.object and a.object:getSquare() or nil
end



local function carryHow(a, it)
    if not a.main(it) then return "light" end
    return isCarry(a.character:getPrimaryHandItem()) and "haul" or "held"
end


function LOSCarry:isValid()
    local npc, T = self.character, LOS.Take
    if npc:isDead() then return false end
    local sq = sourceSquare(self)
    if not sq then return T.refuse(self, "none") end
    if IsoUtils.DistanceTo(npc:getX(), npc:getY(), sq:getX() + 0.5, sq:getY() + 0.5) > CARRY_REACH then return T.refuse(self, "reach") end
    if not self.fitChecked then
        self.fitChecked = true
        local there, fits = 0, false
        for _, it in ipairs(self.picks) do
            if self.worldItem or self.container:contains(it) then
                there = there + 1
                if T.room(npc, it, carryHow(self, it)) then fits = true; break end
            end
        end
        if not fits then return T.refuse(self, there == 0 and "none" or "full") end
    end
    return true
end

function LOSCarry:waitToStart()
    local sq = sourceSquare(self)
    if sq then self.character:faceLocation(sq:getX(), sq:getY()) end
    return self.character:shouldBeTurning()
end

function LOSCarry:start()
    self:setActionAnim("Loot")
    self.character:clearVariable("LootPosition")
    local pos = self.container and self.container:getContainerPosition() or "Low"
    if pos then self:setAnimVariable("LootPosition", pos) end
    self.character:reportEvent("EventLootItem")
end

function LOSCarry:perform()
    local npc, br, T = self.character, self.br, LOS.Take
    local inv = npc:getInventory()
    local max = npc:getMaxWeight()
    local took, there = {}, 0
    for _, it in ipairs(self.picks) do
        local isMain = self.main(it)
        local how = carryHow(self, it)
        local here = (self.worldItem and self.worldItem:getSquare() ~= nil) or (self.container ~= nil and self.container:contains(it))
        if here then there = there + 1 end
        if here and T.room(npc, it, how) then
            local ok = false
            if self.worldItem then
                ok = T.fromFloor(npc, self.worldItem)
            else
                ISTransferAction:transferItem(npc, it, self.container, inv, nil)
                ok = true
            end
            if ok then
                it:getModData().LOS_WallSite = nil
                if isMain then it:getModData().LOS_WallCarry = true end
                if how == "held" then
                    local w = npc:getPrimaryHandItem()
                    if w and not isCarry(w) and not (LOS.Wood and LOS.Wood.isTool(w)) then br.toolPrevWeapon = w end
                    T.hold(npc, it)
                end
                table.insert(took, it:getType())
            end
        end
    end

    if #took == 0 then T.refuse(self, there == 0 and "none" or "full") end
    if self.container then self.container:setDrawDirty(true) end
    LOS.log("WALLS npc=%s took %d for the wall [%s]; carries %.1f of %d", tostring(LOS.idOf(npc)), #took,
        table.concat(took, ", "), npc:getInventoryWeight(), max)
    ISBaseTimedAction.perform(self)
end


function LOSCarry:new(character, br, job, main)
    local o = ISBaseTimedAction.new(self, character)
    o.br, o.main = br, main
    o.isTake = true
    o.object, o.container, o.worldItem, o.picks = job.object, job.container, job.worldItem, job.picks
    o.maxTime = 60 + 15 * math.min(#job.picks, 8)
    o.stopOnWalk, o.stopOnRun, o.stopOnAim = false, true, false
    o.useProgressBar = false
    return o
end



LOSPutDown = ISBaseTimedAction:derive("LOSPutDown")

function LOSPutDown:isValid()
    if self.character:isDead() then return false end
    local sq = self.square
    return IsoUtils.DistanceTo(self.character:getX(), self.character:getY(), sq:getX() + 0.5, sq:getY() + 0.5) <= CARRY_REACH
end

function LOSPutDown:waitToStart()
    self.character:faceLocation(self.square:getX(), self.square:getY())
    return self.character:shouldBeTurning()
end

function LOSPutDown:start()
    self:setActionAnim("Loot")
    self:setAnimVariable("LootPosition", "Low")
    self.character:reportEvent("EventLootItem")
end

function LOSPutDown:perform()
    local npc = self.character
    local n = 0
    for _, it in ipairs(carried(npc, self.main)) do
        local from = it:getContainer()
        if from then
            from:DoRemoveItem(it)
            ISTransferAction:removeItemOnCharacter(npc, it)
            it:getModData().LOS_WallCarry = nil
            it:getModData().LOS_WallSite = self.key
            self.square:AddWorldInventoryItem(it, ZombRandFloat(0.2, 0.8), ZombRandFloat(0.2, 0.8), 0.0)
            n = n + 1
        end
    end
    rearm(npc, self.br)
    LOS.log("WALLS npc=%s laid %d down at %d,%d for %s", tostring(LOS.idOf(npc)), n, self.square:getX(),
        self.square:getY(), tostring(self.key))
    ISBaseTimedAction.perform(self)
end

function LOSPutDown:new(character, br, square, key, main)
    local o = ISBaseTimedAction.new(self, character)
    o.br, o.square, o.key, o.main = br, square, key, main
    o.maxTime = 50
    o.stopOnWalk, o.stopOnRun, o.stopOnAim = false, true, false
    o.useProgressBar = false
    return o
end



function Wl.dropHeld(npc, br)

    local function heldLoad(it)
        return isCarry(it) or (it ~= nil and isLog(it) and it:getModData().LOS_Haul == true and npc:isEquipped(it))
    end
    if not heldLoad(npc:getPrimaryHandItem()) then return false end
    local sq = npc:getCurrentSquare()
    if not sq then return false end
    local n = 0
    for _, it in ipairs(carried(npc, heldLoad)) do
        local from = it:getContainer()
        if from then
            from:DoRemoveItem(it)
            ISTransferAction:removeItemOnCharacter(npc, it)
            it:getModData().LOS_WallCarry = nil
            sq:AddWorldInventoryItem(it, ZombRandFloat(0.2, 0.8), ZombRandFloat(0.2, 0.8), 0.0)
            n = n + 1
        end
    end
    rearm(npc, br)
    LOS.log("WALLS npc=%s puts down the %d it carried for the wall at %d,%d", tostring(LOS.idOf(npc)), n, sq:getX(), sq:getY())
    return true
end



local infos = {}
local function infoOf(name)
    if infos[name] ~= nil then return infos[name] or nil end
    local info = SpriteConfigManager.GetObjectInfo(name)
    if not info then
        local list = SpriteConfigManager.GetObjectInfoList()
        for i = 0, list:size() - 1 do
            local o = list:get(i)
            if tostring(o:getName()) == name then
                info = o
                break
            end
        end
    end
    infos[name] = info or false
    if not info then LOS.log("WALLS the game has nothing to build named %s", name) end
    return info
end




if ISBuildAction then
    LOSBuildWall = ISBuildAction:derive("LOSBuildWall")

    function LOSBuildWall:perform()
        self.performed = true
        ISBuildAction.perform(self)
    end

    function LOSBuildWall:new(character, item, x, y, z, north, time)
        return ISBuildAction.new(self, character, item, x, y, z, north, nil, time)
    end
end

local function sideName(s) return s.north and "north edge" or "west edge" end






local function startBuild(id, npc, br, role, now, ctx, s, kind, gateKey, stand)
    local info = infoOf(kind.key)
    if not info then return false, "kind" end
    local pile = lyingRound(stand, MATCH[kind.main])
    local tie = tieOf(kind)
    local ties = carried(npc, tie)
    if #pile < kind.n or #ties + #lyingRound(stand, tie) < kind.ties then
        LOS.log("WALLS npc=%d: at the %s of %d,%d with %d of %d %s round it and %d ties on it; not building", id,
            sideName(s), s.x, s.y, #pile, kind.n, kind.main, #ties)
        return false, "short"
    end
    if not kind.nails then table.sort(ties, byTieRank) end

    for i = 1, math.min(kind.ties, #ties) do toMainInventory(npc, ties[i]) end
    if kind.hammer then
        local hammers = carried(npc, isHammer)
        if hammers[1] then toMainInventory(npc, hammers[1]) end
    end
    local containers = ArrayList.new()
    containers:add(npc:getInventory())
    local b = ISBuildIsoEntity:new(npc, info, s.north and 2 or 1, containers, nil)
    LOS.quietBuild(b, npc)
    b.player = 0
    b.isWallLike = true
    b.buildPanelLogic:setManualSelectInputs(false)
    b:getSprite()
    local sq = getCell():getGridSquare(s.x, s.y, Z)
    if not (sq and b:isValid(sq)) then
        local w = Wl.get()


        if sq and sq.isVehicleIntersecting and sq:isVehicleIntersecting() then
            if w then w.blocked[gateKey or s.key] = getGameTime():getWorldAgeHours() + CAR_BLOCK_HOURS end
            LOS.log("WALLS npc=%d: a car is in the way of the %s on the %s of %d,%d; looked at again in an hour", id, kind.key, sideName(s), s.x, s.y)
            if br.wallSaid ~= "car" then
                br.wallSaid = "car"
                LOS.say(npc, "There's a car in the way of the wall. Can someone move it?")
            end
            return false, "blocked"
        end
        if w then w.blocked[gateKey or s.key] = getGameTime():getWorldAgeHours() + BLOCK_HOURS end
        LOS.log("WALLS npc=%d: the game won't build a %s on the %s of %d,%d (something in the way); left for a day",
            id, kind.key, sideName(s), s.x, s.y)
        return false, "blocked"
    end

    b.buildPanelLogic:updateFloorContainer()
    if not b.buildPanelLogic:canPerformCurrentRecipe() then


        local w = Wl.get()
        if w then w.blocked[gateKey or s.key] = getGameTime():getWorldAgeHours() + BLOCK_HOURS end
        LOS.log("WALLS npc=%d: the game's recipe for a %s says the materials round it won't do; that edge is left for a day", id, kind.key)
        if br.wallSaid ~= "recipe" then
            br.wallSaid = "recipe"
            LOS.say(npc, "What I've got here won't make that part of the wall. I'll leave it for now.")
        end
        br.wallIdleUntil = now + IDLE_MS
        return false, "recipe"
    end
    local time = b.maxTime or 200
    if npc:isTimedActionInstant() then time = 1 end
    local action = LOSBuildWall:new(npc, b, s.x, s.y, Z, b.north == true, time)
    action:setOnComplete(b.onActionComplete, b)
    action:setOnCancel(b.onActionComplete, b)
    b.buildPanelLogic:startCraftAction(action)
    ctx.setState(br, role, now, "walls", string.format("(building a %s on the %s of %d,%d)", kind.key, sideName(s), s.x, s.y))
    ISTimedActionQueue.add(action)
    br.wallAction = action
    br.wallBuilding = { key = gateKey or s.key, x = s.x, y = s.y, north = s.north, kind = kind.key, action = action,
                        dev = br.wallDev ~= nil, xpBefore = npc:getXp():getXP(Perks.Woodwork) }
    LOS.log("WALLS npc=%d builds a %s on the %s of %d,%d (the game's own building, %d ticks)", id, kind.key,
        sideName(s), s.x, s.y, time)
    return true
end


local function afterBuild(id, br, w)
    local bw = br.wallBuilding
    br.wallBuilding = nil
    if bw.dev then br.wallDev = nil end
    claims[bw.key] = nil
    fresh()
    local sq = getCell():getGridSquare(bw.x, bw.y, Z)
    local st = sq and standing(sq, bw.north)
    local built = KIND[bw.kind]

    if st and built and built.stages and stageOn(sq, bw.north, built.stages) then st = nil end
    if st then
        br.wallFails = 0
        if w then w.built = (w.built or 0) + 1 end

        local builder = LOS.Bodies and LOS.Bodies.byId[id]
        if builder and built and built.xp and builder:getXp():getXP(Perks.Woodwork) <= (bw.xpBefore or 0) then
            LOS.Skills.gain(builder, "Woodwork", built.xp)
        end
        LOS.log("WALLS npc=%d put up the %s at %d,%d %s (%d put up so far)", id, bw.kind, bw.x, bw.y, bw.north and "N" or "W",
            w and w.built or 0)
        return
    end
    if not bw.action.performed then
        LOS.log("WALLS npc=%d stopped building at %d,%d before it was done", id, bw.x, bw.y)
        return
    end
    br.wallFails = (br.wallFails or 0) + 1
    if w then w.blocked[bw.key] = getGameTime():getWorldAgeHours() + BLOCK_HOURS end
    LOS.log("WALLS npc=%d: the game's building ran to the end and put nothing up at %d,%d %s; that edge is left for a day",
        id, bw.x, bw.y, bw.north and "N" or "W")
end





function Wl.need(now)
    local w = Wl.get()
    if not w then return 0, 0 end
    local all, todo = 0, 0
    for _, s in ipairs(Wl.segments()) do
        local st = Wl.stateOf(s, w, now)
        if st ~= "house" and st ~= "unknown" then
            all = all + 1
            if st == "todo" then todo = todo + 1 end
        end
    end
    return all > 0 and todo / all or 0, todo
end


function Wl.mayWork(id)
    local w = Wl.get()
    if not w then return false end
    if w.anyone ~= false then return true end
    return w.workers ~= nil and w.workers[tostring(id)] == true
end

local function claimFree(key, id, now)
    local c = claims[key]
    return not c or c.id == id or now >= c.untilMs or not LOS.Bodies.byId[c.id]
end

local function release(id, br)
    if br.wallClaim and claims[br.wallClaim] and claims[br.wallClaim].id == id then claims[br.wallClaim] = nil end
    br.wallClaim = nil
end



local function skipEdge(id, br, key, now)
    if not key then return end
    br.wallSkip = br.wallSkip or {}
    br.wallSkip[key] = now + SKIP_MS
    br.wallSkips = br.wallSkips or {}
    local n = (br.wallSkips[key] or 0) + 1
    br.wallSkips[key] = n
    if n >= MAX_FAILS then
        br.wallSkips[key] = nil
        local w = Wl.get()
        if w and w.blocked then
            w.blocked[key] = getGameTime():getWorldAgeHours() + BLOCK_HOURS
            LOS.log("WALLS npc=%d: the edge %s failed %d times; left for a day", id, tostring(key), n)
        end
    end
end





local function pickEdge(id, npc, br, w, now)
    local segs = Wl.segments()
    local best, bestD, open, ways, gates = nil, nil, 0, 0, 0
    local begun, begunD, bare = nil, nil, 0
    br.wallSkip = br.wallSkip or {}
    for _, s in ipairs(segs) do
        local gk = Wl.gateOf(s.key)
        local st, way, staged = Wl.stateOf(s, w, now)
        if way then ways = ways + 1 end
        if gk == s.key then gates = gates + 1 end
        if not gk or gk == s.key then
            if st == "todo" or st == "going" or st == "blocked" or st == "unknown" then
                open = open + 1
                if not staged then bare = bare + 1 end
            end
            local skip = br.wallSkip[s.key]
            if (st == "todo" or st == "going") and claimFree(gk or s.key, id, now) and not (skip and now < skip) then
                local d = IsoUtils.DistanceToSquared(npc:getX(), npc:getY(), s.ix + 0.5, s.iy + 0.5)
                if staged then
                    if not begunD or d < begunD then begun, begunD = s, d end
                elseif not bestD or d < bestD then
                    best, bestD = s, d
                end
            end
        end
    end
    return begun or best, open, ways, gates, bare
end


local function stageFor(s, gk, w)
    if gk then return Wl.GATE end
    local kind = KIND[w.kind] or KIND.LogWall
    if kind.stages and not stageOn(getCell():getGridSquare(s.x, s.y, Z), s.north, kind.stages) then return Wl.FRAME end
    return kind
end


local function lastGap(kind, stage, gk, gates, ways, bare)
    if kind.stages and stage == kind then return false end
    return kind.closes and not gk and gates == 0 and ways == 0 and bare <= 1
end


local function standFor(s)
    local cell = getCell()
    local inside = cell:getGridSquare(s.ix, s.iy, Z)
    if inside and inside:isFree(false) then return inside end
    local outside = cell:getGridSquare(s.ox, s.oy, Z)
    if outside and outside:isFree(false) then return outside end
    return nil
end


local LINES = {
    log = "We're out of logs for the wall.",
    stick = "We're out of long sticks for the fence.",
    ties = "We need rope, twine or ripped sheets for the wall.",
    plank = "We're out of planks.",
    nails = "We're out of nails.",
    hammer = "I need a hammer for this.",
    skill = "I don't know enough carpentry for that. I'll have to read up on it.",
    full = "I can't carry any more.",
}


-- mod change: what one section of this kind of wall takes, in words, for the question
local MAIN_WORD = { log = "logs", stick = "long sticks", plank = "planks" }
local function needsOf(kind)
    if not kind then return nil end
    local out = { string.format("%d %s", kind.n or 1, MAIN_WORD[kind.main] or tostring(kind.main)) }
    if kind.ties and kind.ties > 0 then
        table.insert(out, kind.nails and string.format("%d nails", kind.ties)
            or string.format("%d bits of rope, twine or ripped sheets", kind.ties))
    end
    if kind.hammer then table.insert(out, "a hammer") end
    return out
end

local function idle(id, npc, br, now, why, what, needs)
    br.wallIdleUntil = now + IDLE_MS



    -- mod change: ask the player (use what's in the base, or go look) instead of leaving at once
    if what and WANT_LABEL[what] then
        local sent
        if LOS.MatAsk then sent = LOS.MatAsk.ask(id, npc, what, WANT_LABEL[what], "walls", needs)
        else sent = LOS.need(id, npc, what, WANT_LABEL[what]) end
        if sent then return false end
    end
    if what then
        status.what, status.at = what, now
        if br.wallSaid ~= what then
            br.wallSaid = what
            LOS.say(npc, LINES[what])
        end
    end
    if why and br.wallWhy ~= why then
        br.wallWhy = why
        LOS.log("WALLS npc=%d waits: %s", id, why)
    end
    return false
end

local WHAT = { carry = "to the materials", drop = "to the line with them", build = "to the line",
               borrow = "to borrow a hammer" }




local function refresh(br, now)
    if br.wallClaim and claims[br.wallClaim] then claims[br.wallClaim].untilMs = now + CLAIM_MS end
end

local function carryIt(run, step, npc)
    local br, job = run.br, run.plan
    local kind = KIND[job.what] or KIND.LogWall
    srcAt = 0
    local still = {}
    for _, it in ipairs(job.picks) do
        if (job.container and job.container:contains(it)) or (job.worldItem and job.worldItem:getSquare()) then
            table.insert(still, it)
        end
    end
    if #still == 0 then return nil, "what it went for is gone" end
    job.picks = still
    status.what = nil
    run.ctx.setState(br, run.role, run.now, "walls", string.format("(taking %d things for the wall)", #still))
    br.wallAction = LOSCarry:new(npc, br, job, MATCH[kind.main])
    return br.wallAction
end

local function dropIt(run, step, npc)
    local br, job = run.br, run.plan
    local kind = KIND[job.what] or KIND.LogWall
    srcAt = 0
    run.ctx.setState(br, run.role, run.now, "walls", "(laying materials down at the wall)")
    br.wallAction = LOSPutDown:new(npc, br, job.stand, job.key, MATCH[kind.main])
    return br.wallAction
end


local function borrowIt(run, step, npc)
    local id, br, job = run.id, run.br, run.plan
    local body, it = job.body, job.item
    local c = it:getContainer()
    if body:isDead() or not c or it == body:getPrimaryHandItem() or it == body:getSecondaryHandItem()
        or IsoUtils.DistanceTo(body:getX(), body:getY(), npc:getX(), npc:getY()) > 3 then
        br.wallBorrowNo = br.wallBorrowNo or {}
        br.wallBorrowNo[job.mateId] = run.now + NO_REACH_MS
        return "failed", "the member's hammer can't be had now"
    end
    c:Remove(it)
    npc:getInventory():AddItem(it)
    LOS.groupWant("hammer", nil, false)
    LOS.log("WALLS npc=%d borrows a hammer (%s) from npc=%s", id, it:getFullType(), tostring(job.mateId))
    LOS.say(npc, "I'll borrow your hammer.")
    return "done"
end






local function buildIt(run, step, npc)
    local id, br, now, job = run.id, run.br, run.now, run.plan
    if job.built then return "done" end
    local kind = KIND[job.what] or KIND.LogWall
    if npc:getCurrentSquare() ~= job.stand then
        if (job.nudged or 0) < NUDGES then
            job.nudged = (job.nudged or 0) + 1
            run.ctx.orderMove(npc, job.stand, false, "walls")
            return "busy"
        end

        skipEdge(id, br, job.seg and job.seg.key, now)
        br.wallDev = nil
        release(id, br)
        LOS.log("WALLS npc=%d couldn't get onto the tile it builds the %s of %d,%d from", id, sideName(job.seg), job.seg.x, job.seg.y)
        return "failed", "couldn't get onto the tile it builds from: that edge passed over"
    end
    local ok, why = startBuild(id, npc, br, run.role, now, run.ctx, job.seg, kind, job.gate, job.stand)
    if ok then
        job.built = true
        return "busy"
    end
    if why == "short" and not br.wallDev then


        LOS.log("WALLS npc=%d: what lay at the %s of %d,%d was taken from since; goes for more", id, sideName(job.seg), job.seg.x, job.seg.y)
        return "failed", "what lay at the line was taken from: goes for more"
    end

    if why == "kind" or why == "short" then skipEdge(id, br, job.seg and job.seg.key, now) end
    br.wallDev = nil
    release(id, br)
    return "failed", "the build wouldn't start: that edge passed over"
end


local function wallsEnd(run, npc, how, why)
    local br, id, now, job = run.br, run.id, run.now, run.plan
    if br.wallJob == job then br.wallJob = nil end
    if how == "dropped" then
        release(id, br)
        return
    end



    if how == "failed" and run.failedTake and not run.failedWalk and job.kind == "carry" then
        srcAt = 0
        release(id, br)
        if run.failedTake == "full" then
            idle(id, npc, br, now, "it took nothing for the wall: it can't carry any more", "full")
        else
            local k = sqKey(job.sq)
            if k then
                br.wallNoReach = br.wallNoReach or {}
                br.wallNoReach[k] = now + NO_REACH_MS
            end
            LOS.log("WALLS npc=%d: the taking for the wall didn't happen (%s): that pile is passed over a while", id, tostring(run.failedTake))
        end
        return
    end
    if how ~= "failed" or not run.failedWalk then return end
    if job.kind == "borrow" then

        br.wallBorrowNo = br.wallBorrowNo or {}
        br.wallBorrowNo[job.mateId] = now + NO_REACH_MS
    elseif job.kind == "carry" then
        srcAt = 0

        local k = sqKey(job.sq)
        if k then
            br.wallNoReach = br.wallNoReach or {}
            br.wallNoReach[k] = now + NO_REACH_MS
        end
    else
        skipEdge(id, br, job.seg and job.seg.key, now)
    end
    if job.kind == "drop" then Wl.dropHeld(npc, br) end
    br.wallDev = nil
    release(id, br)
    LOS.log("WALLS npc=%d couldn't get %s", id, WHAT[job.kind])
end


local function wallsCheck(run, npc)
    if run.br.wallDev then return nil end
    local w = Wl.get()
    if not (w and w.on and not w.paused and Wl.mayWork(run.id)) then return "the work on the walls was stopped" end
    return nil
end

local function runWalls(id, npc, br, role, now, ctx, run)
    run.id, run.br, run.role, run.now, run.ctx = id, br, role, now, ctx
    local busy = LOS.Steps.step(npc, br, role, now, ctx)
    if busy then refresh(br, now) end
    return busy
end

local function startWalls(id, npc, br, rec, role, now, ctx, job)
    local run = { kind = "walls", why = job.what, plan = job, cleanup = wallsEnd, check = wallsCheck }
    if job.kind == "borrow" then
        run.steps = { { move = "watch", stand = job.stand, done = function() return true end, what = WHAT.borrow },
                      { move = "own", tick = borrowIt, what = "the hammer" } }
    elseif job.kind == "build" then
        run.steps = { { move = "watch", stand = job.stand, done = function() return true end, what = WHAT.build },
                      { move = "own", tick = buildIt, what = "the build" } }
    elseif job.kind == "drop" then
        run.steps = { { move = "use", sq = job.stand, stand = job.stand, make = dropIt, what = WHAT.drop } }
    else
        run.steps = { { move = "use", sq = job.sq, stand = job.stand, make = carryIt, what = WHAT.carry } }
    end
    LOS.Steps.start(npc, br, run, now)
    return runWalls(id, npc, br, role, now, ctx, run)
end



local function wallsUnderWay(id, npc, br, role, now, ctx)
    local run = LOS.Steps.current(br, "walls")
    if run and run.plan ~= br.wallJob then
        LOS.Steps.finish(npc, br, run, "dropped", "the wall job was let go")
        run = nil
    end
    if not run then
        br.wallJob = nil
        return nil
    end
    local busy = runWalls(id, npc, br, role, now, ctx, run)
    if busy then return true end
    if run.ended == "done" and not br.steps then return nil end
    return false
end


function Wl.step(id, npc, br, rec, role, cur, now, ctx)

    if cur and (cur.tag == "walls" or cur == br.wallAction) then
        if br.wallClaim and claims[br.wallClaim] then claims[br.wallClaim].untilMs = now + CLAIM_MS end
        return true
    end
    if cur then return false end
    br.wallAction = nil

    local busy = wallsUnderWay(id, npc, br, role, now, ctx)
    if busy ~= nil then return busy end
    local w = Wl.get()
    if br.wallBuilding then
        afterBuild(id, br, w)
        if (br.wallFails or 0) >= MAX_FAILS then
            br.wallFails = 0
            br.wallIdleUntil = now + FAILED_REST_MS
            LOS.log("WALLS npc=%d: %d builds in a row put nothing up; it stops for ten minutes", id, MAX_FAILS)
            return false
        end
    end
    local dev = br.wallDev
    if not dev then
        if not (w and w.on and not w.paused and Wl.mayWork(id)) then
            br.wallJob = nil
            release(id, br)
            Wl.dropHeld(npc, br)
            return false
        end
        if now < (br.wallIdleUntil or 0) then return false end
    end

    local job
    do
        local s, gk, kind, stand, key
        if dev then
            s, kind, stand, key = dev.seg, KIND.LogWall, dev.stand, "dev"
        else
            local h = getGameTime():getHour()


            if h < WORK_FROM or h >= WORK_UNTIL or (LOS.Sleep and LOS.Sleep.wants(npc, rec, role)) then
                Wl.dropHeld(npc, br)
                return false
            end
            if LOS.Brain and not LOS.Brain.calm(br, now) then return false end
            local best, open, ways, gates, bare = pickEdge(id, npc, br, w, now)

            local _, byKey = Wl.segments()
            local kept = br.wallClaim and byKey[br.wallClaim]
            if kept and claimFree(br.wallClaim, id, now) then
                local st = Wl.stateOf(kept, w, now)
                if st == "todo" or st == "going" then best = kept end
            end
            s = best
            if not s then
                release(id, br)
                if open > 0 then return idle(id, npc, br, now, "none of the edges left to do can be reached") end
                return idle(id, npc, br, now, "everything on the line is up")
            end
            gk = Wl.gateOf(s.key)
            kind = gk and Wl.GATE or (KIND[w.kind] or KIND.LogWall)

            if kind.skill and not LOS.Skills.has(npc, "Woodwork", kind.skill) then
                LOS.Skills.wantToLearn(rec, "Woodwork", kind.skill)
                status.skill, status.skillAt = kind.skill, now
                release(id, br)
                return idle(id, npc, br, now, string.format("%s wants Carpentry %d", kind.key, kind.skill), "skill")
            end
            local stage = stageFor(s, gk, w)
            if lastGap(kind, stage, gk, gates, ways, bare) then
                status.gap = true
                release(id, br)
                return idle(id, npc, br, now, "the last gap is left open: there is no gate or door on the line")
            end
            status.gap = nil
            kind = stage
            stand = standFor(s)
            if not stand then
                w.blocked[gk or s.key] = getGameTime():getWorldAgeHours() + BLOCK_HOURS
                LOS.log("WALLS npc=%d: nowhere to stand either side of %d,%d %s; left for a day", id, s.x, s.y, s.north and "N" or "W")
                return false
            end
            key = gk or s.key
            if br.wallClaim ~= key then release(id, br) end
            br.wallClaim = key
            claims[key] = { id = id, untilMs = now + CLAIM_MS }
        end
        local wantMain, wantTies = wanting(npc, kind, stand)

        if wantTies == 0 then br.wallBoxTries = nil end
        local box = kind.nails and wantTies > 0 and (br.wallBoxTries or 0) < BOX_TRIES and carried(npc, isNailsBox)[1] or nil
        local boxRecipe = box and getScriptManager():getCraftRecipe(OPEN_BOX) or nil
        if boxRecipe then
            br.wallBoxTries = (br.wallBoxTries or 0) + 1
            toMainInventory(npc, box)
            local containers = ArrayList.new()
            containers:add(npc:getInventory())
            ctx.setState(br, role, now, "walls", "(opening a box of nails)")
            br.wallAction = LOS.handcraft(npc, boxRecipe, containers)
            ISTimedActionQueue.add(br.wallAction)
            LOS.log("WALLS npc=%d opens a box of nails (the game's recipe %s)", id, OPEN_BOX)
            return true
        end
        if kind.hammer and #carried(npc, isHammer) == 0 then

            local best, bestD = nil, nil
            for _, e in ipairs(sources(now).conts) do
                local items = e.c:getItems()
                for i = 0, items:size() - 1 do
                    local it = items:get(i)
                    if e.sq and isHammer(it) and not skipped(br.wallNoReach, e.sq, now) then
                        local d = IsoUtils.DistanceToSquared(npc:getX(), npc:getY(), e.sq:getX() + 0.5, e.sq:getY() + 0.5)
                        if not bestD or d < bestD then
                            best, bestD = { kind = "carry", object = e.obj, container = e.c, picks = { it }, sq = e.sq }, d
                        end
                        break
                    end
                end
            end
            if best then best.stand = LOS.Scavenge.standingSquare(npc, best.sq) end

            if not (best and best.stand) then
                local lend = hammerMate(npc, id, br, now)
                if lend then best = lend end
            end
            if not best then
                release(id, br)
                return idle(id, npc, br, now, "no hammer in the group's containers", "hammer", needsOf(kind))
            end
            if not best.stand then
                release(id, br)
                return idle(id, npc, br, now, "can't get to the hammer")
            end
            job = best
        elseif #carried(npc, MATCH[kind.main]) > 0 then
            job = { kind = "drop", stand = stand }
        elseif wantMain == 0 and wantTies == 0 then
            job = { kind = "build", stand = stand }
        else
            job = fetchJob(npc, now, kind, wantMain, wantTies, br.wallNoReach)
            if not job then
                local what = wantMain > 0 and kind.main or (kind.nails and "nails" or "ties")
                if dev then
                    br.wallDev = nil
                    LOS.log("WALLS dev build test: npc=%d has no %s to build with", id, what)
                    return false
                end
                release(id, br)
                return idle(id, npc, br, now, string.format("no %s in the storage or on the ground in the base", what), what,
                    needsOf(kind))
            end
        end
        job.seg, job.gate, job.what, job.key = s, gk, kind.key, key

        if job.kind == "carry" and job.picks then
            if kind.hammer and #carried(npc, isHammer) == 0 then LOS.groupWant("hammer", nil, false)
            else
                LOS.groupWant(kind.main, nil, false)
                LOS.groupWant(kind.nails and "nails" or "ties", nil, false)
            end
        end
        br.wallJob, br.wallWhy = job, nil
        local what = (job.kind == "build") and "goes to build"
            or ((job.kind == "drop") and "carries what it has to the tile it builds from for"
            or (job.kind == "borrow") and string.format("goes to borrow npc=%s's hammer for", tostring(job.mateId))
            or string.format("goes for %d things (%s) for", #job.picks, job.container and "a container" or "off the ground"))
        LOS.log("WALLS npc=%d %s the %s on the %s of %d,%d", id, what, kind.key, sideName(s), s.x, s.y)
    end

    return startWalls(id, npc, br, rec, role, now, ctx, job)
end



function Wl.brainStep(id, npc, br, rec, role, cur, now, ctx)
    if br.wallDev then return Wl.step(id, npc, br, rec, role, cur, now, ctx) end
    if cur and cur == br.wallAction then return true end
    local o = LOS.Orders.of(rec)
    if o.kind == "chores" or br.pitching then return false end
    if o.kind ~= "wait" or not Wl.nearLine(o.x or 0, o.y or 0) then
        if br.wallJob or br.wallBuilding then
            if br.wallBuilding then afterBuild(id, br, Wl.get()) end
            br.wallJob = nil
            release(id, br)
        end
        Wl.dropHeld(npc, br)
        return false
    end
    return Wl.step(id, npc, br, rec, role, cur, now, ctx)
end

function Wl.nearLine(x, y)
    local x1, y1, x2, y2 = Wl.box()
    if not x1 then return false end
    return x >= x1 - NEAR_LINE and x <= x2 + NEAR_LINE + 1 and y >= y1 - NEAR_LINE and y <= y2 + NEAR_LINE + 1
end




function Wl.devBuild(npc, sq)
    local id = LOS.idOf(npc)
    local br = id and LOS.Brain.get(id)
    if not br then return false end
    local s = { key = keyOf(sq:getX(), sq:getY(), false), x = sq:getX(), y = sq:getY(), north = false,
                ix = sq:getX(), iy = sq:getY(), ox = sq:getX() - 1, oy = sq:getY(), side = "west" }
    local stand = standFor(s)
    if not stand then
        LOS.log("WALLS dev build test: nowhere to stand either side of the west edge of %d,%d", s.x, s.y)
        return false
    end
    for _ = 1, 4 do stand:AddWorldInventoryItem("Base.Log", ZombRandFloat(0.2, 0.8), ZombRandFloat(0.2, 0.8), 0.0) end
    ISTimedActionQueue.clear(npc)
    br.wallJob = nil
    br.wallDev = { seg = s, stand = stand }
    LOS.log("WALLS dev build test: npc=%d goes to build a log wall on the west edge of %d,%d (4 logs laid at %d,%d)", id,
        s.x, s.y, stand:getX(), stand:getY())
    return true
end










local AWAY_CHECK_MS = 5000
local AWAY_HOURS = 1
local EDGE_HOURS = 1.5
local AWAY_MOST_HOURS = 24 * 30
local CATCH_MOST = 60
local awayCheckAt = 0

local function fromBase(x, y)
    local x1, y1, x2, y2 = Wl.box()
    if not x1 then return nil end
    local dx = math.max(x1 - x, 0, x - x2 - 1)
    local dy = math.max(y1 - y, 0, y - y2 - 1)
    return math.sqrt(dx * dx + dy * dy)
end

local function workingHours(fromH, toH)
    local gt = getGameTime()
    local nowH, tod = gt:getWorldAgeHours(), gt:getTimeOfDay()
    local n, t = 0, math.max(fromH, toH - AWAY_MOST_HOURS)
    while t < toH do
        local step = math.min(0.25, toH - t)
        local h = tod + (t - nowH)
        h = h - math.floor(h / 24) * 24
        if h >= WORK_FROM and h < WORK_UNTIL then n = n + step end
        t = t + step
    end
    return n
end



local function stayedBuilders(skill)
    local f = faction()
    local n, body = 0, nil
    for _, id in ipairs(f and f.members or {}) do
        local rec = LOS.Records.get(id)
        if rec and Wl.mayWork(id) then
            local o = LOS.Orders.of(rec)
            local share = 0
            if o.kind == "wait" and Wl.nearLine(o.x or 0, o.y or 0) then
                share = 1
            elseif o.kind == "chores" then
                share = 0.5
            end
            local npc = LOS.Bodies.byId[id]
            if share > 0 and skill then
                local level = npc and LOS.Skills.level(npc, "Woodwork") or (rec.skills and rec.skills.Woodwork) or 0
                if level < skill then
                    share = 0
                    LOS.Skills.wantToLearn(rec, "Woodwork", skill)
                end
            end
            if share > 0 then
                n = n + share
                if npc and not npc:isDead() and not body then body = { id = id, npc = npc } end
            end
        end
    end
    return n, body
end



local function gather(npc, kind, now)
    local src = sources(now)
    local mains, ties = {}, {}
    local isMain, isTieKind = MATCH[kind.main], tieOf(kind)
    local box, hammer = nil, nil
    local function consider(it, from)
        if isMain(it) then
            if #mains < kind.n then table.insert(mains, { it = it, from = from }) end
        elseif isTieKind(it) then
            table.insert(ties, { it = it, from = from })
        elseif kind.nails and not box and isNailsBox(it) then
            box = { it = it, from = from }
        elseif kind.hammer and not hammer and isHammer(it) then
            hammer = { it = it, from = from }
        end
    end
    for _, e in ipairs(src.conts) do
        local items = e.c:getItems()
        for i = 0, items:size() - 1 do consider(items:get(i), e) end
    end
    for _, g in ipairs(src.ground) do
        if g.wo:getSquare() then consider(g.item, g) end
    end

    local needTies = kind.ties
    if kind.nails then
        local mine = carried(npc, isNail)
        for i = 1, math.min(#mine, kind.ties) do toMainInventory(npc, mine[i]) end
        needTies = math.max(0, kind.ties - #mine)
    end
    local hammers = kind.hammer and carried(npc, isHammer) or {}
    if hammers[1] then toMainInventory(npc, hammers[1]) end
    local needHammer = kind.hammer and not hammers[1]
    if #mains < kind.n then return nil, kind.main end
    if needHammer and not hammer then return nil, "hammer" end
    if #ties < needTies and not box then return nil, kind.nails and "nails" or "ties" end
    if not kind.nails then table.sort(ties, function(a, b) return byTieRank(a.it, b.it) end) end
    local inv, moved = npc:getInventory(), {}
    local function take(e)
        local it = e.it
        if e.from.wo then
            local sq = e.from.wo:getSquare()
            if not sq then return end
            sq:transmitRemoveItemFromSquare(e.from.wo)
            sq:removeWorldObject(e.from.wo)
            it:setWorldItem(nil)
        else
            e.from.c:Remove(it)
            e.from.c:setDrawDirty(true)
        end
        inv:AddItem(it)
        table.insert(moved, it)
    end
    for i = 1, kind.n do take(mains[i]) end
    if needHammer then take(hammer) end
    if #ties < needTies then

        take(box)
        inv:Remove(box.it)
        for _ = 1, NAILS_IN_BOX do inv:AddItem("Base.Nails") end
        needTies = 0
        LOS.log("WALLS while the player was away: a box of nails is opened")
    end
    for i = 1, needTies do take(ties[i]) end
    return moved
end


local function putBack(npc, items)
    local _, c, sq = LOS.Storage.target()
    local inv = npc:getInventory()
    for _, it in ipairs(items) do
        if inv:contains(it) then
            if c and c:hasRoomFor(npc, it) then
                inv:Remove(it)
                c:AddItem(it)
            elseif sq then
                inv:Remove(it)
                sq:AddWorldInventoryItem(it, ZombRandFloat(0.2, 0.8), ZombRandFloat(0.2, 0.8), 0.0)
            end
        end
    end
end


local function buildNow(npc, s, kind, gk, w)
    local info = infoOf(kind.key)
    if not info then return false, "nothing to build" end
    local containers = ArrayList.new()
    containers:add(npc:getInventory())
    local b = ISBuildIsoEntity:new(npc, info, s.north and 2 or 1, containers, nil)
    LOS.quietBuild(b, npc)
    b.player = 0
    b.isWallLike = true
    b.buildPanelLogic:setManualSelectInputs(false)
    b:getSprite()
    local sq = getCell():getGridSquare(s.x, s.y, Z)
    if not (sq and b:isValid(sq)) then
        w.blocked[gk or s.key] = getGameTime():getWorldAgeHours() + BLOCK_HOURS
        return false, "something in the way"
    end
    b.buildPanelLogic:updateFloorContainer()
    if not b.buildPanelLogic:canPerformCurrentRecipe() then return false, "the recipe said no" end
    b.buildPanelLogic:startCraftAction(nil)
    b:create(s.x, s.y, Z, b.north == true, nil)
    b:onActionComplete()
    if standing(sq, s.north) and not (kind.stages and stageOn(sq, s.north, kind.stages)) then return true end
    w.blocked[gk or s.key] = getGameTime():getWorldAgeHours() + BLOCK_HOURS
    return false, "the game put nothing up"
end

local function catchUp(w, now)
    local hoursNow = getGameTime():getWorldAgeHours()
    local away = hoursNow - w.awayFrom
    local planned = KIND[w.kind] or KIND.LogWall
    local builders, body = stayedBuilders(planned.skill)
    if builders > 0 and not body then return end
    w.awayFrom = nil
    if away < AWAY_HOURS then return end
    if builders <= 0 then
        LOS.log("WALLS the player was away %.1f hours; nobody who can build it stayed at the base", away)
        return
    end
    local hours = workingHours(hoursNow - away, hoursNow)
    local due = math.min(CATCH_MOST, math.floor(hours * builders / EDGE_HOURS))
    local npc, put, fails, why, skip = body.npc, 0, 0, nil, { wallSkip = {} }
    for _ = 1, due do
        fresh()
        local s, open, ways, gates, bare = pickEdge(body.id, npc, skip, w, now)
        if not s then
            why = open > 0 and "the edges left can't be got to" or "everything on the line is up"
            break
        end
        local gk = Wl.gateOf(s.key)
        local kind = stageFor(s, gk, w)
        if lastGap(planned, kind, gk, gates, ways, bare) then
            why = "the last gap is left open: there is no gate or door on the line"
            status.gap = true
            break
        end
        local items, lack = gather(npc, kind, now)
        if not items then
            why = "out of " .. lack
            status.what, status.at = lack, now
            break
        end
        local xpWas = npc:getXp():getXP(Perks.Woodwork)
        local ok, no = buildNow(npc, s, kind, gk, w)
        if ok then
            put = put + 1
            w.built = (w.built or 0) + 1

            if kind.xp and npc:getXp():getXP(Perks.Woodwork) <= xpWas then
                LOS.Skills.gain(npc, "Woodwork", kind.xp / math.max(1, builders))
            end
        else
            putBack(npc, items)
            skip.wallSkip[s.key] = now + AWAY_MOST_HOURS * 3600000
            fails = fails + 1
            LOS.log("WALLS while the player was away: no %s at %d,%d %s (%s)", kind.key, s.x, s.y, s.north and "N" or "W", no)
            if fails >= MAX_FAILS then
                why = "the game's building kept saying no"
                break
            end
        end
    end
    fresh()
    LOS.log("WALLS the player was away %.1f hours (%.1f of them working hours, %.1f builders): %d put up of %d due%s",
        away, hours, builders, put, due, why and ("; stopped: " .. why) or "")
end


function Wl.update(now)
    if now < awayCheckAt then return end
    awayCheckAt = now + AWAY_CHECK_MS
    local w = Wl.get()

    if w and w.blocked then
        local h = getGameTime():getWorldAgeHours()
        local gone = {}
        for k, untilH in pairs(w.blocked) do
            if type(untilH) ~= "number" or untilH <= h then gone[#gone + 1] = k end
        end
        for _, k in ipairs(gone) do w.blocked[k] = nil end
    end
    if not (w and w.on and not w.paused) then
        if w then w.awayFrom = nil end
        return
    end
    local player = getSpecificPlayer(0)
    local d = player and fromBase(player:getX(), player:getY())
    if not d then return end
    if d > LOS.Settings.DESPAWN_RADIUS then
        if not w.awayFrom then
            w.awayFrom = getGameTime():getWorldAgeHours()
            LOS.log("WALLS the player has left the base: the work goes on while they're away")
        end
    elseif w.awayFrom and d <= LOS.Settings.SPAWN_RADIUS then
        catchUp(w, now)
    end
end




local SIDE_WORDS = { north = "north", south = "south", west = "west", east = "east" }
local DIRECTIONS = { n = "north", s = "south", w = "west", e = "east", nw = "north-west", ne = "north-east",
                     sw = "south-west", se = "south-east" }



local function direction(x, y)
    local x1, y1, x2, y2 = Wl.box()
    if not x1 then return "" end
    local ns = (y < y1) and "n" or ((y > y2) and "s" or "")
    local ew = (x < x1) and "w" or ((x > x2) and "e" or "")
    return DIRECTIONS[ns .. ew] or ""
end



function Wl.report(now)
    now = now or getTimestampMs()
    if report and now < reportAt then return report end
    local w = Wl.get()
    local segs, byKey = Wl.segments()
    local kind = KIND[w and w.kind or "LogWall"] or KIND.LogWall
    local r = { on = w ~= nil and w.on == true, paused = w ~= nil and w.paused == true, kind = kind.key,
                own = Wl.ownLine(), edges = #segs, total = 0, done = 0, left = 0, blocked = 0, unknown = 0,
                gates = 0, gatesBuilt = 0, states = {}, people = {} }
    local staged = 0
    for _, s in ipairs(segs) do
        local st, _, onStage = Wl.stateOf(s, w, now)
        r.states[s.key] = st
        if onStage then staged = staged + 1 end
        local gk = Wl.gateOf(s.key)
        if gk then
            if gk == s.key then
                r.gates = r.gates + 1
                if st == "built" then r.gatesBuilt = r.gatesBuilt + 1 end
            end
        elseif st ~= "house" then
            r.total = r.total + 1
            if st == "built" or st == "wall" then
                r.done = r.done + 1
            elseif st == "unknown" then
                r.unknown = r.unknown + 1
            else
                r.left = r.left + 1
                if st == "blocked" then r.blocked = r.blocked + 1 end
            end
        end
    end
    local gatesLeft = r.gates - r.gatesBuilt
    r.need = { main = kind.main, n = r.left * kind.n, ties = r.left * kind.ties, gateLogs = gatesLeft * Wl.GATE.n,
               gateTies = gatesLeft * Wl.GATE.ties }
    if kind.stages then

        local bare = math.max(0, r.left - staged)
        r.need.n = r.need.n + bare * Wl.FRAME.n
        r.need.ties = r.need.ties + bare * Wl.FRAME.ties
    end
    r.have = inStock(now)
    r.skill = status.skill and status.skillAt and now - status.skillAt < WAITING_MS and status.skill or nil
    local next = nil
    for id, npc in pairs(LOS.Bodies.byId) do
        local rec = LOS.Records.get(id)
        if rec and rec.role == "companion" and not npc:isDead() then
            local br = LOS.Brain.get(id)
            local doing = nil
            if br.wallBuilding then
                doing = "building"
            elseif br.wallJob then
                local k = br.wallJob.kind
                doing = (k == "build") and "building" or ((k == "drop") and "carrying" or "fetching")
                next = next or br.wallJob.seg
            elseif LOS.Orders.of(rec).kind == "wood" or br.chore == "wood" then
                doing = "cutting"
            end
            if doing then
                table.insert(r.people, { id = id, name = rec.forename or tostring(id), x = npc:getX(), y = npc:getY(),
                                         z = math.floor(npc:getZ()), doing = doing,
                                         where = doing == "cutting" and direction(npc:getX(), npc:getY()) or nil })
            end
        end
    end

    if not next then
        local _, _, ssq = LOS.Storage.anchor()
        local ox, oy = ssq and ssq:getX() or 0, ssq and ssq:getY() or 0
        local bestD = nil
        for _, s in ipairs(segs) do
            if r.states[s.key] == "todo" and not Wl.gateOf(s.key) then
                local d = IsoUtils.DistanceToSquared(ox, oy, s.ix, s.iy)
                if not bestD or d < bestD then next, bestD = s, d end
            end
        end
    end
    r.nextSide = next and SIDE_WORDS[next.side] or nil
    r.waiting = (status.what and now - (status.at or 0) < WAITING_MS) and status.what or nil
    r.gap = status.gap == true and r.gates == 0
    r.byKey = byKey
    report, reportAt = r, now + REPORT_MS
    return r
end



function Wl.setOn(on)
    local w = plan()
    if not w then return end
    w.on, w.paused = on == true, false
    fresh()
    LOS.log("WALLS the work is %s (%s, %s)", w.on and "started" or "stopped", w.kind, Wl.ownLine() and "the player's own line" or "the base's edge")
end

function Wl.setPaused(paused)
    local w = plan()
    if not w then return end
    w.paused = paused == true
    fresh()
    LOS.log("WALLS the work is %s", w.paused and "paused" or "going on again")
end

function Wl.setKind(key)
    local w = plan()
    if not (w and KIND[key] and key ~= Wl.GATE.key and key ~= Wl.FRAME.key) then return end
    w.kind = key
    fresh()
    LOS.log("WALLS the line is to be a %s", key)
end


function Wl.useEdge()
    local w = plan()
    if not w then return end
    w.own, w.gates = nil, {}
    fresh()
    LOS.log("WALLS the line follows the base's edge again")
end


function Wl.setLine(x1, y1, x2, y2, add)
    local w = plan()
    if not w then return false end
    local p = { x1 = math.min(x1, x2), y1 = math.min(y1, y2), x2 = math.max(x1, x2), y2 = math.max(y1, y2) }
    if add and w.own and #w.own > 0 then
        if #w.own >= LOS.Storage.BASE_AREAS then return false end
        table.insert(w.own, p)
    else
        w.own, w.gates = { p }, {}
    end
    fresh()
    LOS.log("WALLS the player's own line: %d rectangle(s), the last %d,%d to %d,%d", #w.own, p.x1, p.y1, p.x2, p.y2)
    return true
end



function Wl.toggleGate(key)
    local w = plan()
    if not w then return false end
    local g = Wl.gateOf(key)
    if g then
        w.gates[g] = nil
        fresh()
        LOS.log("WALLS the gate at %s is taken off the plan", g)
        return true
    end
    local _, byKey = Wl.segments()
    local s = byKey[key]
    if not s then return false, "That isn't on the line." end
    local now = getTimestampMs()
    local function free(e)
        if not e or e.side ~= s.side or Wl.gateOf(e.key) then return false end
        local st, _, onStage = Wl.stateOf(e, w, now)
        return not onStage and (st == "todo" or st == "blocked" or st == "unknown")
    end
    local first = nil
    if free(s) and free(byKey[nextKey(s)]) then
        first = s
    elseif free(byKey[prevKey(s)]) and free(s) then
        first = byKey[prevKey(s)]
    end
    if not first then return false, "A gate needs two tiles of the line with nothing built on them yet." end
    w.gates[first.key] = true
    fresh()
    LOS.log("WALLS a gate is planned at %s", first.key)
    return true
end

function Wl.setAnyone(on)
    local w = plan()
    if not w then return end
    w.anyone = on == true
    fresh()
end

function Wl.toggleWorker(id)
    local w = plan()
    if not w then return end
    w.workers = w.workers or {}
    local k = tostring(id)
    w.workers[k] = (not w.workers[k]) or nil
    fresh()
end



function Wl.buildAt(npc, x, y, north, kindKey)
    local kind = KIND[kindKey or "LogWall"] or KIND.LogWall
    local s = { x = x, y = y, north = north, key = keyOf(x, y, north) }
    return buildNow(npc, s, kind, nil, { blocked = {} }) == true
end






Wl.STAIRS = { key = "Log_Stairs", label = "Log stairs", main = "log", n = 12, ties = 12, hammer = true, skill = 3, xp = 30 }
function Wl.landingOf(x, y, along)
    if along == "x" then return x - 1, y, Z + 1 end
    return x, y - 1, Z + 1
end
function Wl.stairsStand(x, y, along)
    local top = getCell():getGridSquare(x, y, Z)
    local lx, ly, lz = Wl.landingOf(x, y, along)
    local land = getCell():getGridSquare(lx, ly, lz)
    return top ~= nil and top:HasStairs() and land ~= nil and land:getFloor() ~= nil
end
function Wl.buildStairsAt(npc, x, y, along)
    local kind = Wl.STAIRS
    if not LOS.Skills.has(npc, "Woodwork", kind.skill) then return false, "skill" end
    local info = infoOf(kind.key)
    if not info then return false, "nothing to build" end
    local containers = ArrayList.new()
    containers:add(npc:getInventory())
    local b = ISBuildIsoEntity:new(npc, info, along == "x" and 4 or 1, containers, nil)
    LOS.quietBuild(b, npc)
    b.player = 0
    b.buildPanelLogic:setManualSelectInputs(false)
    b:getSprite()
    local sq = getCell():getGridSquare(x, y, Z)
    if not (sq and b:isValid(sq)) then return false, "something in the way" end
    b.buildPanelLogic:updateFloorContainer()
    if not b.buildPanelLogic:canPerformCurrentRecipe() then return false, "the recipe said no" end
    local xpWas = npc:getXp():getXP(Perks.Woodwork)
    b.buildPanelLogic:startCraftAction(nil)
    b:create(x, y, Z, b.north == true, nil)
    b:onActionComplete()
    if not Wl.stairsStand(x, y, along) then return false, "the game put nothing up" end
    if npc:getXp():getXP(Perks.Woodwork) <= xpWas then LOS.Skills.gain(npc, "Woodwork", kind.xp) end
    return true
end


function Wl.edgeTaken(x, y, north)
    local sq = getCell():getGridSquare(x, y, Z)
    if not sq then return true end
    return standing(sq, north) ~= nil
end

LOS.timedAction(LOSBuildWall, "LOSBuildWall")
LOS.timedAction(LOSCarry, "LOSCarry")
LOS.timedAction(LOSPutDown, "LOSPutDown")

return Wl
