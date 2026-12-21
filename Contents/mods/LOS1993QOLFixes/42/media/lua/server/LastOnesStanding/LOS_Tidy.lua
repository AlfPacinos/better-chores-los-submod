

















































require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Scavenge"
require "LastOnesStanding/LOS_Loot"
require "LastOnesStanding/LOS_WoodActions"
require "LastOnesStanding/LOSQ_Rooms"

local LOS = LastOnesStanding
local QRooms = LOS.QRooms
local function localPlayer()
    if not (getSpecificPlayer and pcall) then return nil end
    local ok, p = pcall(getSpecificPlayer, 0)
    if ok then return p end
    return nil
end

local Td = {}
LOS.Tidy = Td
Td.zones = Td.zones or {}
Td.roomNames = Td.roomNames or {}
Td.priorityRooms = Td.priorityRooms or {}

local SCAN_MS = 45000


local SLICE_MS, SLICE_GAP_MS = 4, 12
local IDLE_MS = 90000
local CLAIM_MS = 120000


local REPEAT_LEAVE_MS = 600000
local HAUL_FREE = 1.25
local TOO_HEAVY = 8
local LEAVE_HOURS = 24


local GATHER_REACH = 25
local FULL_MS = 600000



local UNREACHED_MS = 120000
local HOME_TRIPS = 12
local NOT_TIDIED = { ["Base.Log"] = true, ["Base.LongStick"] = true, ["Base.Sapling"] = true }
local NEVER_EMPTIED = { stove = true, microwave = true, barbecue = true, fireplace = true, woodstove = true,
                        campfire = true, clothingdryer = true, clothingwasher = true, composter = true, bin = true, dumpster = true,
                        toaster = true, coffeemaker = true }


local function neverEmptied(c) return NEVER_EMPTIED[c:getType()] == true or LOS.Storage.cooksIn(c) end
local function hasZones()
    if not Td.zones then return false end
    for _ in pairs(Td.zones) do return true end
    return false
end
local function inZone(sq)
    if not hasZones() then return true end
    local room = sq and (sq.getRoom and sq:getRoom()) or nil
    local name = room and (room.getName and room:getName()) or nil
    if name ~= nil and Td.zones[name] == true then return true end
    local key = QRooms.roomKeyOfSquare(sq)
    return key ~= nil and Td.zones[key] == true
end
local COLD = { fridge = true, freezer = true }
local FOOD = { dryfood = true, freshfood = true, usefirst = true }

local KITCHEN = { "kitchen", "pantry", "dining" }
local ROOMS = {
    dryfood = KITCHEN, freshfood = KITCHEN, usefirst = KITCHEN, water = KITCHEN, cooking = KITCHEN,
    medical = { "bathroom", "medical" },
    guns = { "bedroom", "closet", "office" }, ammo = { "bedroom", "closet", "office" }, melee = { "bedroom", "closet", "hall" },
    clothing = { "bedroom", "closet" }, personal = { "bedroom" }, books = { "bedroom", "living", "office", "library" },
    radios = { "living", "office", "garage" },
    tools = { "garage", "shed", "storage", "closet" }, materials = { "garage", "shed", "storage" },
    carparts = { "garage", "shed" }, farming = { "garage", "shed", "storage" }, outdoors = { "garage", "shed", "storage", "closet" },
    explosives = { "garage", "shed", "storage" }, household = { "kitchen", "living", "storage", "hall" },
}

local FLOOR_ONLY = { household = true }

local PREFER = { clothing = { wardrobe = true, dresser = true }, medical = { medicine = true },
                 tools = { toolcabinet = true, metal_shelves = true, garage_storage = true } }

local scans = {}
local claims = {}
local fullUntil = {}
local unreachedUntil = {}
local fullWarnUntil = {}
local modData

-- Room names and room tidy priority ------------------------------------------

function Td.roomName(key, raw)
    local custom = key and Td.roomNames[key]
    if type(custom) == "string" and custom ~= "" then return custom end
    return QRooms.baseLabel(raw) or (raw and tostring(raw) ~= "" and tostring(raw) or nil)
end

function Td.roomPriorityRank(key)
    if key == nil then return 0 end
    local level = QRooms.normalizeLevel(Td.priorityRooms[key])
    return level and QRooms.LEVEL_RANK[level] or 0
end

function Td.roomPriorityRankOfSquare(sq)
    return Td.roomPriorityRank(QRooms.roomKeyOfSquare(sq))
end

function Td.roomData()
    local names = {}
    for k, v in pairs(Td.roomNames or {}) do
        if type(v) == "string" and v ~= "" then names[k] = v end
    end
    return { names = names, priority = QRooms.cleanPriority(Td.priorityRooms) }
end

function Td.setRoomName(key, name)
    if not key then return end
    name = name and tostring(name) or ""
    if name == "" then Td.roomNames[key] = nil else Td.roomNames[key] = name end
    if modData then modData.roomNames = Td.roomNames end
    LOS.log("TIDY room name %s -> '%s'", tostring(key), name)
end

function Td.setRoomPriority(key, level)
    if not key then return end
    level = QRooms.normalizeLevel(level)
    if level then Td.priorityRooms[key] = level else Td.priorityRooms[key] = nil end
    if modData then modData.priorityRooms = Td.priorityRooms end
    Td._priorityBoxes = nil
    LOS.log("TIDY room priority %s for room %s", tostring(level or "none"), tostring(key))
end

-- Better Chores hook state (LOSQ_TidyHooks.lua)
local wantRoom = {}
local unreachedTries = {}
local failedStandUntil = {}

local function faction() return LOS.Orders and LOS.Orders.playerFaction() or nil end

local function keyOfSquare(sq) return sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ() end

local function containerKey(c)
    if not c then return nil end
    local obj = (c.getParent and c:getParent()) or nil
    local sq = (obj and obj.getSquare and obj:getSquare()) or nil
    if sq then
        -- object index on the square and container index in the object: two boxes
        -- of one type on one tile get their own keys
        local oi = (obj.getObjectIndex and obj:getObjectIndex()) or -1
        local ci = 0
        local n = (obj.getContainerCount and obj:getContainerCount()) or 0
        for i = 0, n - 1 do
            if obj:getContainerByIndex(i) == c then ci = i break end
        end
        return tostring(c:getType()) .. "@" .. sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ() .. "#" .. oi .. "." .. ci
    end
    return tostring(c)
end







local ON_FURNITURE = 0.05
if ISDropWorldItemAction then
    local placeComplete = ISDropWorldItemAction.complete
    function ISDropWorldItemAction:complete()
        local r = placeComplete(self)
        if self.character == localPlayer() and self.item and self.sq then
            self.item:getModData().LOS_Placed = keyOfSquare(self.sq)
        end
        return r
    end
end


local function markOf(obj)
    return LOS.Storage.markOf(obj, 0)
end

local function holdsKind(mark, kind)
    if not (mark and mark.types and kind) then return false end
    if mark.types[kind] then return true end

    local parent = LOS.Storage.PARENT[kind]
    if parent and mark.types[parent] and not LOS.Storage.markedFor(kind) then return true end
    return FOOD[kind] == true and (mark.types.dryfood or mark.types.freshfood or mark.types.usefirst) == true
end

local function isFull(c, now)
    local k = containerKey(c)
    return fullUntil[k] ~= nil and now < fullUntil[k]
end

local function usable(c, now)
    local k = containerKey(c)
    return not isFull(c, now) and not (unreachedUntil[k] and now < unreachedUntil[k])
end


local function takesAnything(mark)
    if not mark then return true end
    if not mark.types then return true end
    if mark.types.anything then return true end
    for _ in pairs(mark.types) do return false end
    return true
end

local function roomIs(room, parts)
    for _, part in ipairs(parts) do
        if string.find(room, part, 1, true) then return true end
    end
    return false
end







local function isFoodForRoom(kind, item)
    if kind and FOOD[kind] then return true end
    if item and instanceof and instanceof(item, "Food") then return true end
    if item and LOS.QCans and LOS.QCans.info then
        local ok, info = pcall(LOS.QCans.info, item)
        if ok and info then return true end
    end
    return false
end

local function anyKeys(t)
    if type(t) ~= "table" then return false end
    for _ in pairs(t) do return true end
    return false
end

-- The scan runs a few milliseconds at a time (as in the original), so a big
-- base does not stall the game while it is looked over. sliceUntil is set only
-- while the scan coroutine runs, so pause() never yields outside it.
local sliceUntil = nil
local function pause()
    if sliceUntil and getTimestampMs() >= sliceUntil then coroutine.yield() end
end

-- Containers in rooms marked with tidy priority. Cached for a few seconds.
local function priorityBoxes(now)
    if Td._priorityBoxes and now < (Td._priorityBoxesAt or 0) then return Td._priorityBoxes end
    local list = {}
    local St = LOS.Storage
    local b = St.base()
    if b and anyKeys(Td.priorityRooms) then
        local row = nil
        LOS.eachSquare(b.parts, function(sq, sx, sy)
            if sy ~= row then
                if row then pause() end
                row = sy
            end
            local key = QRooms.roomKeyOfSquare(sq)
            if key and Td.priorityRooms[key] then
                local objs = sq:getObjects()
                for i = 0, (objs and objs:size() or 0) - 1 do
                    local o = objs:get(i)
                    local n = (o.getContainerCount and o:getContainerCount()) or 0
                    for ci = 0, n - 1 do
                        local c = o:getContainerByIndex(ci)
                        if c and not St.cooksIn(c) and not COLD[c:getType()] then
                            local mark = St.markOf(o, ci)
                            if not (mark and mark.private) then
                                list[#list + 1] = { obj = o, c = c, sq = sq, index = ci, x = sx, y = sy,
                                                     level = Td.roomPriorityRank(key) }
                            end
                        end
                    end
                end
            end
            return false
        end)
    end
    Td._priorityBoxes, Td._priorityBoxesAt = list, now + 5000
    return list
end

-- How well a priority-room box takes this kind: 1 marked for it, 2 for its
-- parent kind, 3 marked "anything"; nil if it doesn't take it.
local function priorityRank(St, e, kind)
    local mark = St.markOf(e.obj, e.index)
    if not (mark and mark.types) then return nil end
    if mark.types[kind] then return 1 end
    if St.PARENT[kind] and mark.types[St.PARENT[kind]] then return 2 end
    if mark.types.anything then return 3 end
    return nil
end

-- A non-food item already in a priority-room box that takes it, with no
-- usable box that takes it in a higher priority room, is in the right place:
-- the scan leaves it there instead of moving it on to its usual box.
function Td.priorityKeeps(kind, item, c)
    if not (kind and c) or isFoodForRoom(kind, item) or not anyKeys(Td.priorityRooms) then return false end
    local St = LOS.Storage
    local now = getTimestampMs()
    local own, top = nil, nil
    for _, e in ipairs(priorityBoxes(now)) do
        if e.c == c then
            if priorityRank(St, e, kind) then own = e.level end
        elseif (not top or e.level > top) and usable(e.c, now) and priorityRank(St, e, kind) then
            top = e.level
        end
    end
    return own ~= nil and (top == nil or own >= top)
end

-- A place in a priority room for a non-food item. Food never uses this: it
-- always goes to its proper container.
function Td.priorityPlaceFor(kind, item, x, y, skip, notC)
    if not kind or isFoodForRoom(kind, item) or not anyKeys(Td.priorityRooms) then return nil end
    local St = LOS.Storage
    local list = priorityBoxes(getTimestampMs())
    local best, bestLevel, bestRank, bestD = nil, nil, nil, nil
    for _, e in ipairs(list) do
        if e.c ~= notC and not (skip and skip(e.c)) then
            local rank = priorityRank(St, e, kind)
            if rank then
                local dx, dy = e.x - (x or 0), e.y - (y or 0)
                local d = dx * dx + dy * dy
                if not best or e.level > bestLevel
                        or (e.level == bestLevel and (rank < bestRank or (rank == bestRank and d < bestD))) then
                    best, bestLevel, bestRank, bestD = e, e.level, rank, d
                end
            end
        end
    end
    if not best then return nil end
    -- already in a priority-room box at least as high: it stays (no back and forth)
    if notC then
        for _, e in ipairs(list) do
            if e.c == notC and e.level >= bestLevel then return nil end
        end
    end
    return best.obj, best.c, best.sq
end

local function basePlaceFor(place, kind, item, x, y, reachedOrNot, notC)
    local St = LOS.Storage

    local now = getTimestampMs()
    local function skipC(pc)
        if reachedOrNot then return isFull(pc, now) end
        return not usable(pc, now)
    end
    -- compost: what belongs on a heap goes there first (original 1.5)
    local heap = item and LOS.Compost and LOS.Compost.placeFor(item, x, y, now, skipC)
    if heap then return heap.obj, heap.c, heap.sq, true end
    -- Priority rooms get non-food items first; food goes to its proper container.
    local pobj, pc, psq = Td.priorityPlaceFor(kind, item, x, y, skipC, notC)
    if pobj then return pobj, pc, psq, true end
    local obj, c, sq, what = St.placeFor(kind or "misc", x, y, item, skipC)
    if obj then return obj, c, sq, holdsKind(markOf(obj), kind) or what == "cold" end
    if kind then
        obj, c, sq = St.target()
        if obj then return obj, c, sq, false end
    end
    return nil
end

local function basePlace()
    local b = LOS.Storage.base()
    if not b then return nil end
    return { key = "base", parts = b.parts, placeFor = basePlaceFor }
end





local function roomFor(c, item)
    return item == nil or c:getContentsWeight() + item:getUnequippedWeight() <= c:getCapacity()
end
local function homePlaceFor(place, kind, item, x, y, reachedOrNot)
    if not kind then return nil end
    local now = getTimestampMs()
    local function usable(c)
        if reachedOrNot then return not isFull(c, now) end
        local k = containerKey(c)
        return not isFull(c, now) and not (unreachedUntil[k] and now < unreachedUntil[k])
    end
    if LOS.Storage.perishable(kind) then
        local e = LOS.Storage.nearestCold(place.cold, x, y, LOS.Storage.coldFirst(item))
        if e and usable(e.c) and roomFor(e.c, item) then return e.obj, e.c, e.sq, true end
    end
    local rooms = ROOMS[kind]
    if not rooms then return nil end
    local prefer = PREFER[kind]
    local best, bestRank, bestD = nil, nil, nil
    for _, e in ipairs(place.list) do
        if not e.cold and roomIs(e.room, rooms) and usable(e.c) and roomFor(e.c, item) then
            local rank = (prefer and prefer[e.c:getType()]) and 1 or 2
            local d = (e.x - x) * (e.x - x) + (e.y - y) * (e.y - y)
            if not bestRank or rank < bestRank or (rank == bestRank and d < bestD) then best, bestRank, bestD = e, rank, d end
        end
    end
    if not best then return nil end
    return best.obj, best.c, best.sq, true
end





local function homeRight(place, kind, e, item, x, y)
    if not kind or FLOOR_ONLY[kind] then return true end
    if item and not homePlaceFor(place, kind, item, x or e.x, y or e.y) then return true end
    if LOS.Storage.perishable(kind) and place.anyCold then return e.cold end
    local rooms = ROOMS[kind]
    if not rooms or not place.hasRoom[kind] then return true end
    return roomIs(e.room, rooms) and not e.cold
end


local homes = {}
local function homePlace(owner, key)
    local now = getTimestampMs()
    local memo = homes[key]
    if memo and now < memo.at and memo.place.owner == owner then return memo.place end
    local list0 = LOS.Stock.homeContainers(owner, key)
    if not list0 then return nil end
    local sq0 = getCell():getGridSquare(owner.home.x, owner.home.y, owner.home.z or 0)
    local b = sq0 and sq0:getBuilding()
    local def = b and b:getDef()
    if not def then return nil end
    local list, cold, hasRoom, anyCold = {}, {}, {}, false
    for _, e in ipairs(list0) do
        local obj = e.c:getParent()
        local sq = obj and obj:getSquare()
        if sq and not neverEmptied(e.c) then
            local ent = { c = e.c, room = e.room, obj = obj, sq = sq, x = sq:getX(), y = sq:getY(), cold = COLD[e.c:getType()] == true }
            list[#list + 1] = ent
            if ent.cold then
                cold[#cold + 1] = ent
                if ent.c:isPowered() then anyCold = true end
            else
                for kind, rooms in pairs(ROOMS) do
                    if roomIs(ent.room, rooms) then hasRoom[kind] = true end
                end
            end
        end
    end
    local place = { key = key, owner = owner, building = b,
             parts = { (LOS.partOf(def)) }, lo = def:getMinLevel(), hi = def:getMaxLevel(), placeFor = homePlaceFor, list = list, cold = cold, anyCold = anyCold, hasRoom = hasRoom }
    homes[key] = { place = place, at = now + SCAN_MS }
    return place
end






local function packedBag(it)
    local inside = instanceof(it, "InventoryContainer") and it:getItemContainer()
    return inside ~= nil and inside ~= false and not inside:isEmpty()
end






local function scanBody(now, place)
    local St, cell = LOS.Storage, getCell()
    local out = {}
    local homeless = {}
    local age = getGameTime():getWorldAgeHours()
    local inUseSkipped = { floorTotal = 0, floorEquipped = 0, floorInUse = 0, floorCrafting = 0,
                          containerTotal = 0, containerEquipped = 0, containerInUse = 0, containerCrafting = 0,
                          types = {} }



    local row = nil
    LOS.eachSquare(place.parts, function(sq, x, y)
        if y ~= row then
            if row then pause() end
            row = y
        end
        local wos = (not place.building or sq:getBuilding() == place.building) and sq:getWorldObjects()
        for i = 0, (wos and wos:size() or 0) - 1 do
            local wo = wos:get(i)
            local it = wo:getItem()
            local md = it and it:getModData()
            if md and LOSQ_ClearStaleCraft then LOSQ_ClearStaleCraft(md) end
            if it and inZone(sq) and not wo:isExtendedPlacement() and not NOT_TIDIED[it:getFullType()] then
                if it:isEquipped() or (md and (md.LOS_InUse or md.LOS_Crafting)) then
                    inUseSkipped.floorTotal = inUseSkipped.floorTotal + 1
                    if it:isEquipped() then inUseSkipped.floorEquipped = inUseSkipped.floorEquipped + 1
                    elseif md and md.LOS_InUse then inUseSkipped.floorInUse = inUseSkipped.floorInUse + 1
                    elseif md and md.LOS_Crafting then inUseSkipped.floorCrafting = inUseSkipped.floorCrafting + 1
                    end
                    local ft = it:getFullType()
                    inUseSkipped.types[ft] = (inUseSkipped.types[ft] or 0) + 1
                end
            end
            if it and inZone(sq) and not wo:isExtendedPlacement() and not NOT_TIDIED[it:getFullType()] and not md.LOS_WallSite
                    and not (LOS.Movers and LOS.Movers.claimed(it))
                    and md.LOS_Placed ~= keyOfSquare(sq) and wo:getOffZ() <= ON_FURNITURE
                    and not (md.LOS_TidyLeft and age < md.LOS_TidyLeft)
                    and it:getUnequippedWeight() <= TOO_HEAVY and not packedBag(it)
                    and not it:isEquipped() and not md.LOS_InUse and not md.LOS_Crafting and not md.LOS_Protect then
                local kind = St.typeOf(it)
                local dobj, dc, dsq = place.placeFor(place, kind, it, x, y)
                local e = { key = "floor:" .. keyOfSquare(sq) .. ":" .. i, kind = "floor", sq = sq, wo = wo,
                            items = { it } }
                if dobj and usable(dc, now) then
                    e.dest = { obj = dobj, c = dc, sq = dsq }
                    table.insert(out, e)
                elseif kind and not place.list then
                    table.insert(homeless, e)
                end
            end
        end
        return false
    end, nil, nil, nil, place.lo, place.hi)

    local sources = {}
    if place.list then

        for _, e in ipairs(place.list) do
            table.insert(sources, { obj = e.obj, c = e.c, sq = e.sq, entry = e, house = true, cold = e.cold })
        end
    else







        local function leftAlone(c) return St.cooksIn(c) or St.GARBAGE[c:getType()] == true or c:getType() == "composter" end
        local mainC = {}
        for _, e in ipairs(St.mains()) do
            mainC[e.c] = true
            if not leftAlone(e.c) then table.insert(sources, { obj = e.obj, c = e.c, sq = e.sq, mark = markOf(e.obj), main = true }) end
        end
        for _, mark in pairs(St.marks()) do
            if type(mark) == "table" and mark.x and not mark.private and mark.types and St.inBase(mark.x, mark.y) then
                local o, c, sq = St.boxOfMark(mark)
                if c and not mainC[c] and not leftAlone(c) then table.insert(sources, { obj = o, c = c, sq = sq, mark = mark }) end
            end
        end

        local seenC = {}
        for _, src in ipairs(sources) do seenC[src.c] = true end
        row = nil
        LOS.eachSquare(place.parts, function(sq, x, y)
            if y ~= row then
                if row then pause() end
                row = y
            end
            local objs = sq:getObjects()
            for i = 0, (objs and objs:size() or 0) - 1 do
                local o = objs:get(i)
                for ci = 0, o:getContainerCount() - 1 do
                    local c = o:getContainerByIndex(ci)
                    if c and not seenC[c] and not neverEmptied(c) and St.markOf(o, ci) == nil then
                        seenC[c] = true
                        table.insert(sources, { obj = o, c = c, sq = sq, mark = nil, house = true,
                                                cold = COLD[c:getType()] == true })
                    end
                end
            end
            return false
        end)
    end






    local spares = {}
    if not place.list then
        for _, src in ipairs(sources) do
            if src.house and not src.cold then table.insert(spares, src) end
        end






        local kept = {}
        for _, e in ipairs(St.places()) do
            if e.trunk then kept[e.c] = true end
        end
        local cars = LOS.vehicles and LOS.vehicles()
        for vi = 0, (cars and cars:size() or 0) - 1 do
            local v = cars:get(vi)
            pause()
            if v and not v:getDriver() and math.abs(v:getCurrentSpeedKmHour()) < 1 and St.inBase(v:getX(), v:getY()) then
                for pi = 0, v:getPartCount() - 1 do
                    local part = v:getPartByIndex(pi)
                    local c = part and part:getItemContainer()
                    local pid = part and tostring(part:getId()) or ""
                    if c and not kept[c] and not c:isEmpty() and (string.find(pid, "TruckBed", 1, true) or string.find(pid, "TrailerTrunk", 1, true)) then
                        local at = part:getArea() and v:getAreaCenter(part:getArea())
                        local asq = at and cell:getGridSquare(math.floor(at:getX()), math.floor(at:getY()), math.floor(v:getZ()))
                        local door = v:getPartById("TrunkDoor") or v:getPartById("DoorRear") or v:getPartById("TrunkDoorOpened")
                        if door and not (door:getInventoryItem() and door:getDoor()) then door = nil end
                        if asq and asq:isFree(false) and not (door and door:getDoor():isLocked()) then
                            table.insert(sources, { obj = v, c = c, sq = asq, trunk = true, door = door })
                        end
                    end
                end
            end
        end
    end
    local function spareFor(it, fromSq, notC)
        local best, bestD = nil, nil
        local w = it:getUnequippedWeight()
        for _, sp in ipairs(spares) do
            if sp.c ~= notC and usable(sp.c, now) and sp.c:getContentsWeight() + w <= sp.c:getCapacity() then
                local d = IsoUtils.DistanceToSquared(fromSq:getX(), fromSq:getY(), sp.sq:getX(), sp.sq:getY())
                    + (sp.sq:getZ() ~= fromSq:getZ() and 400 or 0)
                if not bestD or d < bestD then best, bestD = sp, d end
            end
        end
        return best
    end
    for _, e in ipairs(homeless) do
        pause()
        local sp = spareFor(e.items[1], e.sq, nil)
        if sp then
            e.dest = { obj = sp.obj, c = sp.c, sq = sp.sq }
            table.insert(out, e)
        end
    end
    for _, src in ipairs(sources) do
        pause()
        local byDest = {}
        local items = src.c:getItems()
        local anySrc = not src.house and not src.trunk and takesAnything(src.mark)
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            local itmd = it and it:getModData()
            if itmd and LOSQ_ClearStaleCraft then LOSQ_ClearStaleCraft(itmd) end
            -- Skip items the player is using right now.
            if it and (it:isEquipped() or (itmd and (itmd.LOS_InUse or itmd.LOS_Crafting))) then
                inUseSkipped.containerTotal = inUseSkipped.containerTotal + 1
                if it:isEquipped() then inUseSkipped.containerEquipped = inUseSkipped.containerEquipped + 1
                elseif itmd and itmd.LOS_InUse then inUseSkipped.containerInUse = inUseSkipped.containerInUse + 1
                elseif itmd and itmd.LOS_Crafting then inUseSkipped.containerCrafting = inUseSkipped.containerCrafting + 1
                end
                local ft = it:getFullType()
                inUseSkipped.types[ft] = (inUseSkipped.types[ft] or 0) + 1
                -- skip this item
            elseif itmd and itmd.LOS_Protect then
                -- Better Chores: player-protected item, leave it where it is
            else
            local kind = St.typeOf(it)
            local right
            if src.entry then
                right = homeRight(place, kind, src.entry, it, src.entry.x, src.entry.y)
            elseif src.trunk then
                right = false
            else



                -- Better Chores hook (LOSQ_TidyHooks.lua): main storage sorts into marked boxes;
                -- perishables go to a working fridge or freezer first
                right = LOS.QTidy.rightFor(src, kind, it)
                -- already in a priority-room box that takes it: it stays (no second trip)
                if not right and not src.main and Td.priorityKeeps(kind, it, src.c) then right = true end
            end
            -- Better Chores hook: food in a fridge or freezer without power goes to the shelves
            local deadCold = LOS.QTidy.deadCold(src, it)
            if deadCold then right = false end

            local forHeap = not place.list and LOS.Compost ~= nil and LOS.Compost.placeFor(it, src.sq:getX(), src.sq:getY(), now,
                function(pc) return not usable(pc, now) end) ~= nil
            local stray = kind == nil and not src.house and not anySrc and src.mark ~= nil and not place.list
            if ((kind and not right) or stray or forHeap) and not NOT_TIDIED[it:getFullType()]
                    and (forHeap or not (src.cold and not deadCold and instanceof(it, "Food"))) then
                local dobj, dc, dsq, marked = place.placeFor(place, kind, it, src.sq:getX(), src.sq:getY(), nil, src.c)
                local ok = marked or (not src.house and not anySrc and dobj ~= nil and takesAnything(markOf(dobj)))
                if deadCold and dobj then ok = LOS.QTidy.deadColdDest(dc) end

                if not (dobj and ok) and not src.house and not anySrc and not place.list then
                    local sp = spareFor(it, src.sq, src.c)
                    if sp then dobj, dc, dsq, ok = sp.obj, sp.c, sp.sq, true end
                end
                if dobj and ok and dc ~= src.c and usable(dc, now) then
                    local e = byDest[dc]
                    if not e then
                        e = { key = "cont:" .. keyOfSquare(src.sq) .. ">" .. keyOfSquare(dsq), kind = "container", sq = src.sq,
                              obj = src.obj, c = src.c, items = {}, dest = { obj = dobj, c = dc, sq = dsq },
                              trunk = src.trunk, door = src.door, main = src.main }
                        byDest[dc] = e
                        table.insert(out, e)
                    end
                    table.insert(e.items, it)
                end
            end
    end
        end
    end
    -- Tidy zones: when any zone is marked, only messes in marked rooms are tidied,
    -- floor and container messes alike (after the container loop, so Td.need sees
    -- the same list). Filter the messes, not the storage destinations: items still
    -- need somewhere to go.
    if hasZones() then
        local before = #out
        local filtered = {}
        for _, e in ipairs(out) do
            if inZone(e.sq) then table.insert(filtered, e) end
        end
        if LOS.QTidy.debug then LOS.log("TIDY zones active (%d): messes %d -> %d", (function() local n=0 for _ in pairs(Td.zones) do n=n+1 end return n end)(), before, #filtered) end
        out = filtered
    end
    -- Container fullness warnings (metric): notify when a storage type is nearly full.
    -- Only the player's own base storage (main or marked boxes), never a group's
    -- house, unmarked furniture or a truck bed.
    if not place.owner and not place.list then
        local now = getTimestampMs()
        local warned = 0
        for _, src in ipairs(sources) do
            local c = src.c
            if c and c.getCapacity and c.getContentsWeight and not src.house and not src.trunk and (src.main or src.mark) then
                local cap = c:getCapacity() or 0
                local w = c:getContentsWeight() or 0
                if cap > 0 then
                    local ratio = w / cap
                    local k = containerKey(c)
                    if ratio >= 0.9 and (not fullWarnUntil[k] or now >= fullWarnUntil[k]) then
                        fullWarnUntil[k] = now + 600000
                        warned = warned + 1
                        LOS.log("TIDY FULLNESS warn: %s at %s is %.0f%% full (%.1f/%.1f) - build more storage", tostring(c:getType()), k, ratio * 100, w, cap)
                    end
                end
            end
        end
        if warned > 0 then
            local p = localPlayer()
            if p and p.setHaloNote then p:setHaloNote(string.format("%d storage container(s) nearly full", warned), 255, 180, 80, 3) end
        end
    end
    if LOS.QTidy.debug then
        local fparts = {}
        local seenC = {}
        for _, src in ipairs(sources) do
            local c = src.c
            if c and c.getCapacity and c.getContentsWeight and not seenC[c] then
                seenC[c] = true
                local cap = c:getCapacity() or 0
                local w = c:getContentsWeight() or 0
                if cap > 0 then
                    fparts[#fparts + 1] = string.format("%s %.0f%%", tostring(c:getType()), w / cap * 100)
                end
            end
        end
        if #fparts > 0 then
            LOS.log("TIDY DEBUG fullness containers: %s", table.concat(fparts, ", "))
        end
    end
    if LOS.QTidy.debug then
        local fc, cc, ic = 0, 0, 0
        for _, e in ipairs(out) do
            if e.kind == "floor" then fc = fc + 1 else cc = cc + 1 end
            ic = ic + #(e.items or {})
        end
        local nz = 0
        for _ in pairs(Td.zones or {}) do nz = nz + 1 end
        local iuTotal = inUseSkipped.floorTotal + inUseSkipped.containerTotal
        if iuTotal > 0 then
            local tparts = {}
            for ft, n in pairs(inUseSkipped.types) do tparts[#tparts + 1] = ft .. " x" .. n end
            LOS.log("TIDY DEBUG in-use skipped: floor=%d (equipped=%d inuse=%d crafting=%d) container=%d (equipped=%d inuse=%d crafting=%d) types=%s",
                inUseSkipped.floorTotal, inUseSkipped.floorEquipped, inUseSkipped.floorInUse, inUseSkipped.floorCrafting,
                inUseSkipped.containerTotal, inUseSkipped.containerEquipped, inUseSkipped.containerInUse, inUseSkipped.containerCrafting,
                table.concat(tparts, ", "))
        end
        LOS.log("TIDY scan place=%s: %d floor mess(es), %d container mess(es), %d item(s) total, zones=%d, inuse-skipped=%d", tostring(place.key), fc, cc, ic, nz, iuTotal)
    end
    return out
end





local looking, lastSlice = {}, 0
local EMPTY = {}
local function lookOver(now, place)
    local key = place.key
    local memo = scans[key]
    if memo and now < memo.at then return memo.list end
    local stale = memo == nil or memo.at == 0
    if not coroutine then
        local out = scanBody(now, place)
        scans[key] = { list = out, at = now + SCAN_MS, seen = now }
        return out
    end
    local job = looking[key]
    if not job then
        job = { co = coroutine.create(scanBody) }
        looking[key] = job
    end
    local t = getTimestampMs()
    if t - lastSlice >= SLICE_GAP_MS then
        lastSlice = t
        sliceUntil = t + SLICE_MS
        local ok, out = coroutine.resume(job.co, now, place)
        sliceUntil = nil
        if not ok then
            looking[key] = nil
            scans[key] = { list = EMPTY, at = now + SCAN_MS, seen = now }
            error(out)
        end
        if coroutine.status(job.co) == "dead" then
            looking[key] = nil
            if job.redo then if stale then return EMPTY, true end return memo.list end
            scans[key] = { list = out, at = now + SCAN_MS, seen = now }
            return out
        end
    end
    if stale then return EMPTY, true end
    return memo.list
end


local function forget(key)
    if scans[key] then scans[key].at = 0 end
    if looking[key] then looking[key].redo = true end
end

function Td.left(key)
    local memo = scans[key]
    if not memo or getTimestampMs() - memo.seen > 120000 then return nil end
    return #memo.list
end

function Td.toggleZone(room, on)
    if not room then return end
    if on then Td.zones[room] = true else Td.zones[room] = nil end
    if modData then modData.zones = Td.zones end
    LOS.log("TIDY zone %s for room %s", on and "on" or "off", tostring(room))
end





local function carriedTidy(npc)
    local out = {}
    local function walk(container, depth)
        local items = container:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if it:getModData().LOS_Tidy then table.insert(out, it) end
            if depth < 2 and instanceof(it, "InventoryContainer") then walk(it:getItemContainer(), depth + 1) end
        end
    end
    walk(npc:getInventory(), 0)
    return out
end

local function idle(id, br, now, why)
    br.tidyIdleUntil = now + IDLE_MS
    if why and br.tidyWhy ~= why then
        br.tidyWhy = why
        LOS.log("TIDY npc=%d waits: %s", id, why)
    end
    return false
end






local function fitsOn(npc, it, floor)
    if floor then return LOS.Take.room(npc, it, "floor") end
    local Sc = LOS.Scavenge
    if not (Sc and Sc.roomIn) then return true end
    local dest = Sc.roomIn(npc, it, Sc.packed == nil or Sc.packed(it))
    if not dest then return false end
    if Sc.hurtRoom and Sc.costIn and Sc.costIn(dest, it) > Sc.hurtRoom(npc) then return false end
    return true
end
Td._fitsOn = fitsOn




local function costOn(npc, it)
    local Sc = LOS.Scavenge
    if not (Sc and Sc.roomIn and Sc.costIn) then return it:getUnequippedWeight() end
    local dest = Sc.roomIn(npc, it, Sc.packed == nil or Sc.packed(it)) or npc:getInventory()
    return Sc.costIn(dest, it)
end
Td._costOn = costOn

local function claimFree(key, id, now)
    local c = claims[key]
    if c and c.id == -1 then return now >= c.untilMs end
    return not c or c.id == id or now >= c.untilMs or not LOS.Bodies.byId[c.id]
end



function Td.putDown(npc, items)
    local sq = npc:getCurrentSquare()
    if not sq then return nil end
    local down = {}
    for _, it in ipairs(items) do
        local from = it:getContainer()
        if from then
            from:DoRemoveItem(it)
            ISTransferAction:removeItemOnCharacter(npc, it)
            it:getModData().LOS_Tidy = nil
            sq:AddWorldInventoryItem(it, ZombRandFloat(0.2, 0.8), ZombRandFloat(0.2, 0.8), 0.0)
            down[#down + 1] = it
        end
    end
    return down, sq
end


local function leaveHere(id, npc, items)
    local down, sq = Td.putDown(npc, items)
    if not down then return end
    local age = getGameTime():getWorldAgeHours()
    for _, it in ipairs(down) do it:getModData().LOS_TidyLeft = age + LEAVE_HOURS end
    LOS.log("TIDY npc=%d: no room anywhere for %d thing(s); left on the floor at %d,%d for a day", id, #items, sq:getX(), sq:getY())
end







function Td.letGo(npc, br)
    local load = npc and carriedTidy(npc) or {}
    for _, it in ipairs(load) do
        local md = it:getModData()
        md.LOS_Tidy = nil
        md.LOS_Haul = true
    end
    if br then

        for _, c in ipairs({ br.tidyPut or false, br.tidyTook or false }) do
            local items = c and c:getItems()
            for i = 0, (items and items:size() or 0) - 1 do items:get(i):getModData().LOS_Tidy = nil end
        end
        -- extra containers taken from on a hauling route
        for _, ex in ipairs(br.tidyTookExtras or {}) do
            local items = ex.c and ex.c:getItems()
            for i = 0, (items and items:size() or 0) - 1 do items:get(i):getModData().LOS_Tidy = nil end
        end
        br.tidyTookExtras = nil

        for _, it in ipairs(br.tidyJob and br.tidyJob.picks or {}) do it:getModData().LOS_Tidy = nil end
        if LOS.Steps and LOS.Steps.current(br, "tidy") then LOS.Steps.drop(npc, br, "let go") end
        br.tidyJob, br.tidyPut, br.tidyTook, br.tidyStockKey, br.tidyPutItems = nil, nil, nil, nil, nil
        br.tidyDests = {}
    end
    return #load
end



local TIDY_FULL = 12
function Td.need(now)
    local place = basePlace()
    if not place then return 0, 0 end
    local n = #lookOver(now, place)
    return math.min(1, n / TIDY_FULL), n
end






function Td.kitKind(it, all)
    local fc = it:getFluidContainer()
    if fc and not fc:isEmpty() then return LOS.Needs.waterProblem(it) == nil and "water" or "other" end
    if instanceof(it, "Food") then return LOS.Needs.isMeal(it, all) and "food" or "other" end
    if LOS.QCans and LOS.QCans.info(it) then
        if LOS.Needs.isMeal(it, all) then return "food" end
        if LOS.QCans.drink(it, all) then return "water" end
        return "other"
    end
    if it:isCanBandage() then return not string.find(it:getType(), "Dirty", 1, true) and "bandages" or "other" end
    return nil
end



function Td.pastKit(id, npc, stays)
    local carry = LOS.Base and LOS.Base.carryOf(LOS.Records.get(id)) or { food = 2, water = 1, bandages = 2 }
    local all = LOS.Needs.allOn(npc)
    local have, spare = { food = 0, water = 0, bandages = 0 }, { food = {}, water = {}, bandages = {} }
    for _, e in ipairs(all) do
        local it = e.item
        local k = Td.kitKind(it, all)
        if have[k] and not it:getModData().LOS_Haul then
            if stays(it) then have[k] = have[k] + 1 else table.insert(spare[k], it) end
        end
    end
    local out = {}
    for k, list in pairs(spare) do
        for i = math.max(0, (carry[k] or 0) - have[k]) + 1, #list do out[#out + 1] = list[i] end
    end
    return out
end



function Td.forgetGiven(id, npc)
    local n = 0
    local function walk(container, depth)
        local items = container:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if it:hasModData() and it:getModData().LOS_Given and not npc:isEquipped(it) and not it:isWorn() then
                it:getModData().LOS_Given = nil
                n = n + 1
            end
            if depth < 2 and instanceof(it, "InventoryContainer") then walk(it:getItemContainer(), depth + 1) end
        end
    end
    walk(npc:getInventory(), 0)
    if n > 0 then LOS.log("TIDY npc=%d told to put things away: %d thing(s) the player handed it, not held or worn, may go to the storage", id, n) end
    return n
end






local PACK_MS = 60000
local HANDY_H = 3



function Td.cookThings(job)
    local set = {}
    local function add(list) for _, it in ipairs(list or {}) do set[it] = true end end
    add(job.items) add(job.cookNext) add(job.serveNext) add(job.storeNext) add(job.backLater)
    add(job.back and job.back.items) add(job.meal and job.meal.picks) add(job.craft and job.craft.items)
    for _, g in ipairs(job.gets or {}) do add(g.items) end
    for _, o in ipairs(job.origin or {}) do set[o.item] = true end
    if job.meal and job.meal.base then set[job.meal.base] = true end
    return set
end






function Td.emptyPack(id, npc, br, role, cur, now, ctx, fetchedOnly)
    if cur and (cur.Type == "LOSLoot" or cur.tag == "store") then return true end
    if cur then return false end
    if br.storeJob then return LOS.Objectives.storeStep(id, npc, br, role, now, ctx) end
    if now < (br.packAt or 0) then return false end
    if not (LOS.Trade and LOS.Trade.kept and LOS.Storage and LOS.Storage.get() and LOS.Objectives.startStore) then return false end

    if LOS.Scavenge.haulWeight(npc) > 0 and now >= (br.storeRetryAt or 0) then
        if LOS.Objectives.startStore(id, npc, br, role, now, ctx, "emptying its pack") then
            return LOS.Objectives.storeStep(id, npc, br, role, now, ctx)
        end
        br.packAt = now + PACK_MS
        return false
    end
    br.packAt = now + PACK_MS
    local kept = LOS.Trade.kept(npc)
    local age = getGameTime():getWorldAgeHours()
    local n, w = 0, 0
    local opener, knife = false, false


    local all = LOS.Needs.allOn(npc)
    local function stays(it)
        local md = it:getModData()
        return kept[it] or instanceof(it, "Radio") or instanceof(it, "Key") or md.LOS_Tidy or npc:isEquipped(it)
            or md.LOS_Salvaged or (md.LOS_Handy and age - md.LOS_Handy < HANDY_H)
            or md.LOS_Given or md.LOS_WarmOff or md.LOS_Warm
    end
    local function mark(it)
        local md = it:getModData()
        if not md.LOS_Haul then
            md.LOS_Haul = true
            n = n + 1
            w = w + it:getUnequippedWeight()
        end
    end
    local function walk(container, depth)
        local items = container:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)

            local firstOpener = it:hasTag(ItemTag.CAN_OPENER) and not opener
            local firstKnife = it:hasTag(ItemTag.SHARP_KNIFE) and not knife
            if instanceof(it, "InventoryContainer") then
                if depth < 2 then walk(it:getItemContainer(), depth + 1) end








            elseif not (stays(it) or (it:hasTag(ItemTag.CAN_OPENER) and not opener) or (it:hasTag(ItemTag.SHARP_KNIFE) and not knife)
                    or (fetchedOnly and it:getModData().LOS_Handy == nil)) then
                local k = Td.kitKind(it, all)
                if k == nil or k == "other" then mark(it) end
            end
            if firstOpener then opener = true end
            if firstKnife then knife = true end
        end
    end
    walk(npc:getInventory(), 0)
    if not fetchedOnly then
        for _, it in ipairs(Td.pastKit(id, npc, stays)) do mark(it) end
    end
    if n > 0 then
        LOS.log("TIDY npc=%d %s: %d thing(s), %.1f weight, go to the storage", id,
            fetchedOnly and "puts back what it fetched for a job" or "empties its pack of what isn't its kit", n, w)
    end
    if LOS.Scavenge.haulWeight(npc) <= 0 then return false end
    if LOS.Objectives.startStore(id, npc, br, role, now, ctx, "emptying its pack") then
        return LOS.Objectives.storeStep(id, npc, br, role, now, ctx)
    end
    return false
end







local PUT_BACK_RANGE = 40
local PLAIN = { follow = true, wait = true, guard = true, keep = true, patrol = true }
function Td.putBack(id, npc, br, rec, role, cur, now, ctx)
    if br.storeJob or (cur and (cur.Type == "LOSLoot" or cur.tag == "store")) then
        if not br.putBack then return false end
        local on = Td.emptyPack(id, npc, br, role, cur, now, ctx, true)
        if not on then br.putBack = nil end
        return on
    end
    br.putBack = nil
    if not PLAIN[LOS.Orders.of(rec).kind] then return false end
    if cur or br.cookJob or br.toolPrevWeapon or (LOS.Steps and LOS.Steps.current(br)) then return false end
    if now < (br.packAt or 0) then return false end
    if not (LOS.Storage and LOS.Storage.haulTarget) then return false end
    local obj, _, sq = LOS.Storage.haulTarget(npc)
    if not (obj and sq) or IsoUtils.DistanceTo(npc:getX(), npc:getY(), sq:getX() + 0.5, sq:getY() + 0.5) > PUT_BACK_RANGE then
        br.packAt = now + PACK_MS
        return false
    end
    local over = npc:getInventoryWeight() > npc:getMaxWeight()
    if Td.emptyPack(id, npc, br, role, cur, now, ctx, not over) then
        br.putBack = true
        return true
    end
    return false
end







function Td.leaveGroupThings(id, npc, br)
    local job = br and br.cookJob
    local cooking = job and not job.own and Td.cookThings(job) or {}
    local age = getGameTime():getWorldAgeHours()
    local worn = npc:getWornItems()
    local group = {}







    local theirs = {}
    local walk
    local function contents(container, depth)
        local items = container:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if not it:getModData().LOS_Given then
                if depth < 3 and instanceof(it, "InventoryContainer") then contents(it:getItemContainer(), depth + 1) end
                group[#group + 1] = it
            else
                theirs[#theirs + 1] = it
                if depth < 3 and instanceof(it, "InventoryContainer") then walk(it:getItemContainer(), depth + 1) end
            end
        end
    end
    function walk(container, depth)
        local items = container:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            local md = it:getModData()
            if not worn:contains(it) and not md.LOS_Given and (md.LOS_Haul or md.LOS_Tidy or cooking[it]
                    or (md.LOS_Handy and age - md.LOS_Handy < HANDY_H)) then
                if depth < 3 and instanceof(it, "InventoryContainer") then contents(it:getItemContainer(), depth + 1) end
                group[#group + 1] = it
            elseif depth < 3 and instanceof(it, "InventoryContainer") then
                walk(it:getItemContainer(), depth + 1)
            end
        end
    end
    walk(npc:getInventory(), 0)
    local inv = npc:getInventory()
    for _, it in ipairs(theirs) do
        local from = it:getContainer()
        if from and from ~= inv then
            from:Remove(it)
            inv:AddItem(it)
        end
    end
    for _, it in ipairs(group) do it:getModData().LOS_Haul = nil end
    local down, sq = Td.putDown(npc, group)
    if not down then return 0 end
    local kept = LOS.Trade and LOS.Trade.kept and LOS.Trade.kept(npc) or {}
    local past = Td.putDown(npc, Td.pastKit(id, npc, function(it) return kept[it] or it:getModData().LOS_Given end)) or {}
    local n = #down + #past
    if n > 0 then
        LOS.log("TALK npc=%d leaves the group's things at its feet at %d,%d: %d thing(s), %d of them food, drink or bandages past its kit",
            id, sq:getX(), sq:getY(), n, #past)
    end
    return n
end




-- Unreachable-spot counts are saved with the world: drop those older than a game
-- day (they no longer count, see LOSQ_TidyHooks triesOf) and old plain-number ones.
local TRIES_FORGET_H = 24
local function pruneTries()
    if type(unreachedTries) ~= "table" then return end
    local h = getGameTime():getWorldAgeHours()
    local old = {}
    for k, e in pairs(unreachedTries) do
        if type(e) ~= "table" or h - (e.h or 0) > TRIES_FORGET_H then old[#old + 1] = k end
    end
    for _, k in ipairs(old) do unreachedTries[k] = nil end
end

local pruneAt = 0
local function prune(now)
    if now < pruneAt then return 0 end
    pruneAt = now + SCAN_MS
    pruneTries()
    local old, n = {}, 0
    for k, c in pairs(claims) do if now >= c.untilMs then old[#old + 1] = k end end
    for _, k in ipairs(old) do claims[k] = nil end
    n = n + #old
    old = {}
    for c, untilMs in pairs(fullUntil) do if now >= untilMs then old[#old + 1] = c end end
    for _, c in ipairs(old) do fullUntil[c] = nil end
    n = n + #old
    old = {}
    for c, untilMs in pairs(unreachedUntil) do if now >= untilMs then old[#old + 1] = c end end
    for _, c in ipairs(old) do unreachedUntil[c] = nil end
    n = n + #old
    old = {}
    for k, memo in pairs(homes) do if now >= memo.at then old[#old + 1] = k end end
    for _, k in ipairs(old) do homes[k] = nil end
    return n + #old
end
Td._prune = prune
Td._tables = function() return claims, fullUntil, homes, unreachedUntil end



local function atMess(run, step, npc)
    local job, id, br, role, now, ctx, place = run.tidy, run.id, run.br, run.role, run.now, run.ctx, run.place
    forget(place.key)
    local acts = {}
    if job.kind == "put" then

        local items = {}
        for _, it in ipairs(carriedTidy(npc)) do
            local _, dc = run.destOf(it)
            if dc == job.container then table.insert(items, it) end
        end
        if #items == 0 then items = carriedTidy(npc) end
        if #items == 0 then return nil, "nothing left to put away" end

        br.tidyPut, br.tidyPutItems = job.container, items
        br.tidyStockKey = place.owner and place.key or nil
        ctx.setState(br, role, now, "tidy", string.format("(putting %d thing(s) away)", #items))
        br.tidyAction = LOSLoot:new(npc, job.object, job.container, items, { store = true })
        br.tidyAction.tag = "tidy"
        acts[1] = br.tidyAction
        return acts
    elseif job.kind == "pickup" then
        for i, wo in ipairs(job.worldItems or { job.worldItem }) do
            if wo:getSquare() then

                local a = LOSPickUp:new(npc, wo, false, { onTaken = function(_, it)
                    it:getModData().LOS_Tidy = true
                    LOS.QTidy.stowed(npc, it)   -- Better Chores hook: into the backpack if it fits
                end })
                a.tag = "tidy"
                acts[#acts + 1] = a
                br.tidyAction = a
            end
        end
        if #acts == 0 then return nil, "nothing left on the floor there" end
        ctx.setState(br, role, now, "tidy", string.format("(picking %d thing(s) up off the floor)", #acts))
        return acts
    end
    local still = {}
    for _, it in ipairs(job.picks) do
        if job.container:contains(it) then
            it:getModData().LOS_Tidy = true
            table.insert(still, it)
        end
    end
    if #still == 0 then return nil, "nothing left in there to take" end
    ctx.setState(br, role, now, "tidy", string.format("(taking %d thing(s) out to put them where they go)", #still))
    br.tidyTook = job.container
    br.tidyTookExtras = job.extra

    if job.trunk and job.door and job.door:getDoor() and not job.door:getDoor():isOpen() and ISOpenVehicleDoor then
        local open = ISOpenVehicleDoor:new(npc, job.object, job.door)
        open.tag = "tidy"
        acts[#acts + 1] = open
    end
    br.tidyAction = LOSLoot:new(npc, job.object, job.container, still)
    br.tidyAction.keepTidy = true
    br.tidyAction.tag = "tidy"

    if job.trunk then br.tidyAction.atSquare, br.tidyAction.door = job.stand, job.door end
    acts[#acts + 1] = br.tidyAction
    -- Hauling route: take from nearby containers that share this approach tile.
    if LOS.QTidy.debug and job.extra and #job.extra > 0 then LOS.log("TIDY npc=%d hauling route: taking from %d extra container(s)", id, #job.extra) end
    for _, ex in ipairs(job.extra or {}) do
        if LOS.QTidy.debug then LOS.log("TIDY npc=%d route pickup from container %s: %d item(s)", id, tostring(ex.c:getType()), #ex.items) end
        for _, it in ipairs(ex.items) do
            if ex.c:contains(it) then it:getModData().LOS_Tidy = true end
        end
        local a = LOSLoot:new(npc, ex.obj, ex.c, ex.items)
        a.keepTidy = true
        a.tag = "tidy"
        acts[#acts + 1] = a
    end
    return acts
end



local function tidyEnd(run, npc, how, why)
    local job, id, br, now = run.tidy, run.id, run.br, run.now
    if br.tidyJob == job then br.tidyJob = nil end



    if how == "failed" and (run.failedTake or run.failedThere) and not run.failedWalk and job.kind ~= "put" then
        if job.task then claims[job.task] = { id = -1, untilMs = now + REPEAT_LEAVE_MS } end
        LOS.log("TIDY npc=%d couldn't %s %d thing(s) at %s (%s): that one is left for %d minutes", id,
            job.kind == "pickup" and "pick up" or "take out", #(job.picks or {}), tostring(job.task), tostring(run.failedTake or why),
            math.floor(REPEAT_LEAVE_MS / 60000))
        return
    end
    if how ~= "failed" then
        if how == "done" then LOS.QTidy.onDone(job, unreachedTries) end
        return
    end
    if not (run.failedWalk or run.failedTake) then return end
    -- Better Chores hook (LOSQ_TidyHooks.lua): failed sides, longer retries, leave a stuck spot alone
    local memo = run.place and scans[run.place.key]
    LOS.QTidy.onFail(id, job, run, now, claims, unreachedTries, failedStandUntil,
        function(c) unreachedUntil[containerKey(c)] = now + UNREACHED_MS end, memo and memo.list or nil)
end

-- Better Chores hook: another chore (emptying a pack into its own place) found that place
-- full; the tidying takes out what doesn't belong there first.
function Td.askRoom(c)
    if c then wantRoom[c] = getTimestampMs() + FULL_MS end
end

function Td.step(id, npc, br, rec, role, cur, now, ctx, place)
    if LOS.QTidy.debug then LOS.log("TIDY step npc=%d cur=%s job=%s carrying=%d", id, tostring(cur and cur.tag or cur), tostring(br.tidyJob ~= nil), #carriedTidy(npc)) end
    if cur and (cur.tag == "tidy" or cur == br.tidyAction) then return true end
    if cur then return false end
    prune(now)
    br.tidyAction = nil
    place = place or basePlace()
    if not place then return idle(id, br, now, "there is no base") end


    local function unmark(c, stockKey)
        local items = c:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            local md = it:getModData()
            if stockKey and md.LOS_Tidy then
                local kind = LOS.Stock.kindOf(it)
                if kind then LOS.Stock.mark(it, kind, stockKey) end
            end
            md.LOS_Tidy = nil
        end
    end
    br.tidyDests = br.tidyDests or {}


    local function destOf(it)
        local m = br.tidyDests[it]
        if m and m.obj:getSquare() and usable(m.c, now) then return m.obj, m.c, m.sq end
        return place.placeFor(place, LOS.Storage.typeOf(it), it, npc:getX(), npc:getY())
    end
    local run = LOS.Steps.current(br, "tidy")
    if br.tidyJob and (not run or run.tidy ~= br.tidyJob) then br.tidyJob = nil end
    if br.tidyPut and not run then
        local put = br.tidyPut
        br.tidyPut = nil
        unmark(put, br.tidyStockKey)
        br.tidyStockKey = nil



        local handed = {}
        for _, it in ipairs(br.tidyPutItems or {}) do handed[it] = true end
        br.tidyPutItems = nil
        local left = 0
        for _, it in ipairs(carriedTidy(npc)) do
            if handed[it] then
                left = left + 1
            else
                local _, dc = destOf(it)
                if dc == put then left = left + 1 end
            end
        end
        if left > 0 then
            fullUntil[containerKey(put)] = now + FULL_MS
            br.tidyMakeRoom = put
            LOS.log("TIDY npc=%d: the place it was putting things in is full; %d thing(s) left on it", id, left)
        end
    end

    if br.tidyTook and not run then
        if LOS.QTidy.debug then LOS.log("TIDY npc=%d: took from %d container(s) total (main + %d extra), unmarking claims", id, 1 + #(br.tidyTookExtras or {}), #(br.tidyTookExtras or {})) end
        unmark(br.tidyTook)
        for _, ex in ipairs(br.tidyTookExtras or {}) do unmark(ex.c) end
        br.tidyTook = nil
        br.tidyTookExtras = nil
    end

    if not br.tidyJob and #carriedTidy(npc) == 0 then br.tidyDests = {} end
    local here = place.owner and "the house" or "the base"
    local job = br.tidyJob
    if not job then
        if now < (br.tidyIdleUntil or 0) then return false end
        local carrying = carriedTidy(npc)


        for _, it in ipairs(carrying) do
            local o, c = destOf(it)
                            if o and usable(c, now) and not c:hasRoomFor(npc, it) then
                    fullUntil[containerKey(c)] = now + FULL_MS
                br.tidyMakeRoom = br.tidyMakeRoom or c
                LOS.log("TIDY npc=%d: no room in the %s for what it carries: passed over", id, tostring(c:getType()))
            end
        end






        local max = npc:getMaxWeight()
        local w = max - LOS.Storage.carryRoom(npc)
        local best, heavy = nil, 0
        local roomFor = br.tidyMakeRoom
        br.tidyMakeRoom = nil
        local seen, scanning = lookOver(now, place)
        if #carrying == 0 and scanning and #seen == 0 then return false end
        local reach2 = #carrying > 0 and GATHER_REACH * GATHER_REACH or nil
        -- Better Chores hook (LOSQ_TidyHooks.lua): mixed loads, room-making priority, side search;
        -- keep taking nearby mess, any container or floor, until the load is full
        best, heavy = LOS.QTidy.choose(npc, id, br, seen, now, max, w, reach2, roomFor,
            claimFree, costOn, fitsOn, wantRoom, failedStandUntil)
        if best and roomFor and best.c == roomFor then
            fullUntil[containerKey(roomFor)] = nil
            LOS.log("TIDY npc=%d makes room in the %s: what doesn't belong in it comes out first", id, tostring(roomFor:getType()))
        end
        if #carrying > 0 and not best then











            local dobj, dc, dsq, dD = nil, nil, nil, nil
            local nowhere, waits = {}, 0
            for _, it in ipairs(carrying) do
                local o, c, s = destOf(it)
                if o and not usable(c, now) then
                    o = nil
                    if not place.owner then
                        o, c, s = LOS.Storage.target()
                        if o and not usable(c, now) then o = nil end
                    end
                end
                if o then
                    local d = IsoUtils.DistanceToSquared(npc:getX(), npc:getY(), s:getX() + 0.5, s:getY() + 0.5)
                    if not dD or d < dD then dobj, dc, dsq, dD = o, c, s, d end
                else
                    local ro, rc = place.placeFor(place, LOS.Storage.typeOf(it), it, npc:getX(), npc:getY(), true)
                    local room = ro ~= nil and not isFull(rc, now)
                    if not room and not place.owner then
                        local to, tc = LOS.Storage.target()
                        room = to ~= nil and not isFull(tc, now)
                    end
                    if room then waits = waits + 1 else nowhere[#nowhere + 1] = it end
                end
            end
            if #nowhere > 0 then leaveHere(id, npc, nowhere) end
            if not dobj then
                if waits > 0 then return idle(id, br, now, "where its things go was not reached; it keeps them and tries again") end
                return false
            end
            local stand = LOS.QTidy.standingSquare(npc, dsq, br, now, failedStandUntil)
            if not stand then




                unreachedUntil[containerKey(dc)] = now + UNREACHED_MS
                LOS.log("TIDY npc=%d can't reach the %s at %d,%d: passed over for now, its things go elsewhere or wait", id,
                    tostring(dc:getType()), dsq:getX(), dsq:getY())
                return false
            end
            job = { kind = "put", object = dobj, container = dc, stand = stand }
        else
            if not best then
                if heavy > 0 then
                    return idle(id, br, now, string.format("it can't carry any more (%d place(s) left with only things too heavy for what it has on it)", heavy))
                end
                return idle(id, br, now, here .. " is in order")
            end
            claims[best.key] = { id = id, untilMs = now + CLAIM_MS }
            br.tidyStops = (br.tidyStops or 0) + 1

            local picks = {}



            local Sc = LOS.Scavenge
            local hurt = best.kind ~= "floor" and Sc and Sc.hurtRoom and Sc.hurtRoom(npc) or nil
            for _, it in ipairs(best.items) do
                local iw = best.kind == "floor" and it:getUnequippedWeight() or costOn(npc, it)
                if w + iw <= max * HAUL_FREE and fitsOn(npc, it, best.kind == "floor") and (hurt == nil or iw <= hurt) then
                    table.insert(picks, it)
                    w = w + iw
                    if hurt then hurt = hurt - iw end
                end
            end
            if #picks == 0 then return idle(id, br, now, "it can't carry any more") end
            local stand
            if best.kind == "floor" and best.sq:isFree(false) then
                stand = best.sq
            else
                stand = LOS.QTidy.standingSquare(npc, best.sq, br, now, failedStandUntil)
            end
            if not stand then
                claims[best.key] = { id = id, untilMs = now + CLAIM_MS * 5 }
                return false
            end
            for _, it in ipairs(picks) do br.tidyDests[it] = best.dest end




            local wos = {}
            if best.kind == "floor" then
                wos[1] = best.wo
                for _, t in ipairs(lookOver(now, place)) do
                    if t ~= best and t.kind == "floor" and t.sq:getZ() == stand:getZ() and claimFree(t.key, id, now)
                            and IsoUtils.DistanceTo(t.sq:getX() + 0.5, t.sq:getY() + 0.5, stand:getX() + 0.5, stand:getY() + 0.5) <= 1.4 then
                        local it = t.items[1]
                        local iw = it:getUnequippedWeight()
                        if w + iw <= max * HAUL_FREE and fitsOn(npc, it, true) then
                            table.insert(picks, it)
                            table.insert(wos, t.wo)
                            br.tidyDests[it] = t.dest
                            claims[t.key] = { id = id, untilMs = now + CLAIM_MS }
                            w = w + iw
                        end
                    end
                end
            else
                -- Better Chores hook (LOSQ_TidyHooks.lua): take everything that fits out of this
                -- container in one go, whatever its destination
                w, hurt = LOS.QTidy.takeMore(npc, id, br, now, place, best, picks, w, hurt, max,
                    lookOver, costOn, fitsOn, claims, claimFree)
                -- Hauling route: also grab nearby container messes that share this approach tile.
                local extras = {}
                for _, t in ipairs(lookOver(now, place)) do
                    -- not truck beds: their door handling is only done for the main target
                    if t ~= best and t.kind == "container" and t.c ~= best.c and not t.trunk and claimFree(t.key, id, now) then
                        local dd = IsoUtils.DistanceTo(best.sq:getX() + 0.5, best.sq:getY() + 0.5,
                            t.sq:getX() + 0.5, t.sq:getY() + 0.5)
                        if dd <= 5 then
                            local tstand = LOS.QTidy.standingSquare(npc, t.sq, br, now, failedStandUntil)
                            if tstand and stand and keyOfSquare(tstand) == keyOfSquare(stand) then
                                local extraPicks = {}
                                local eh = hurt
                                for _, it in ipairs(t.items) do
                                    local iw = costOn(npc, it)
                                    if w + iw <= max * HAUL_FREE and fitsOn(npc, it, false) and (eh == nil or iw <= eh) then
                                        table.insert(extraPicks, it)
                                        br.tidyDests[it] = t.dest
                                        w = w + iw
                                        if eh then eh = eh - iw end
                                    end
                                end
                                if #extraPicks > 0 then
                                    claims[t.key] = { id = id, untilMs = now + CLAIM_MS }
                                    table.insert(extras, { obj = t.obj, c = t.c, items = extraPicks })
                                    hurt = eh
                                end
                            end
                        end
                    end
                end
                if LOS.QTidy.debug and #extras > 0 then LOS.log("TIDY npc=%d hauling route: %d extra container(s) along this approach", id, #extras) end
                br.tidyRouteExtras = extras
            end
            job = { kind = best.kind == "floor" and "pickup" or "take", object = best.obj, container = best.c,
                    worldItem = best.wo, worldItems = wos, picks = picks, stand = stand, task = best.key,
                    into = tostring(best.dest.c:getType()), door = best.door, trunk = best.trunk,
                    extra = br.tidyRouteExtras }
            br.tidyRouteExtras = nil
            if place.owner then br.tidyTrips = (br.tidyTrips or 0) + 1 end
        end
        job.at, job.tries = now, 0
        br.tidyJob, br.tidyWhy = job, nil
        LOS.log("TIDY npc=%d%s %s", id, place.owner and (" (its group's house " .. tostring(place.key) .. ")") or "",
            job.kind == "put" and string.format("puts away what it carries (into the %s)", tostring(job.container:getType()))
            or string.format("goes to %s %d thing(s), for the %s%s", job.kind == "pickup" and "pick up" or "take out", #job.picks,
                job.into, job.trunk and " (out of a car's trunk)" or ""))
        run = { kind = "tidy", why = job.kind, tidy = job, cleanup = tidyEnd,
                steps = { { move = "use", obj = job.object, sq = job.stand, stand = job.stand, anyEnd = true, make = atMess,
                            what = job.kind == "put" and "to put things away" or "to the mess" } } }
        LOS.Steps.start(npc, br, run, now)
    end
    run.id, run.br, run.role, run.now, run.ctx, run.place, run.destOf = id, br, role, now, ctx, place, destOf
    return LOS.Steps.step(npc, br, role, now, ctx)
end



function Td.homeStep(id, npc, br, rec, role, cur, now, ctx, owner, key)
    if cur and (cur.tag == "tidy" or cur == br.tidyAction) then return true end
    local day = math.floor(getGameTime():getWorldAgeHours() / 24)
    if br.tidyDay ~= day then br.tidyDay, br.tidyTrips = day, 0 end
    local busy = br.tidyJob or br.tidyPut or br.tidyTook or #carriedTidy(npc) > 0
    if not busy and ((br.tidyTrips or 0) >= HOME_TRIPS or now < (br.tidyIdleUntil or 0)) then return false end
    local place = homePlace(owner, key)
    if not place then return false end
    return Td.step(id, npc, br, rec, role, cur, now, ctx, place)
end



if ISOpenVehicleDoor and ISOpenVehicleDoor.selectContainerInLootWindow then
    local select = ISOpenVehicleDoor.selectContainerInLootWindow
    function ISOpenVehicleDoor:selectContainerInLootWindow()
        if self.character and self.character:isNpc() then return end
        return select(self)
    end
end

local function initTidyModData()
    -- Only the unreachable-spot counts are safe to persist; the time-based
    -- tables stay in memory so a save/load cannot leave stale skips behind.
    unreachedTries = unreachedTries or {}
    if not (ModData and ModData.getOrCreate) then return end
    local ok, md = pcall(ModData.getOrCreate, "LOS1993QOLFixes_Tidy")
    if not ok or type(md) ~= "table" then return end
    modData = md
    if type(md.unreachedTries) == "table" then
        unreachedTries = md.unreachedTries
    else
        md.unreachedTries = unreachedTries
    end
    pcall(pruneTries)
    if type(md.zones) == "table" then
        Td.zones = md.zones
        local nz = 0
        for _ in pairs(Td.zones) do nz = nz + 1 end
        LOS.log("TIDY loaded %d persisted tidy zone(s)", nz)
    else
        md.zones = Td.zones
    end
    if type(md.roomNames) == "table" then Td.roomNames = md.roomNames end
    md.roomNames = Td.roomNames
    -- Older saves stored only "on" (true); cleanPriority keeps it as medium priority.
    if type(md.priorityRooms) == "table" then Td.priorityRooms = QRooms.cleanPriority(md.priorityRooms) end
    md.priorityRooms = Td.priorityRooms
end
if Events and Events.OnInitGlobalModData then
    Events.OnInitGlobalModData.Add(function() pcall(initTidyModData) end)
end
pcall(initTidyModData)
claims = claims or {}
fullUntil = fullUntil or {}
unreachedUntil = unreachedUntil or {}
unreachedTries = unreachedTries or {}
failedStandUntil = failedStandUntil or {}

return Td
