

















































require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Scavenge"
require "LastOnesStanding/LOS_Loot"
require "LastOnesStanding/LOS_WoodActions"

local LOS = LastOnesStanding
local Td = {}
LOS.Tidy = Td

local SCAN_MS = 45000


local SLICE_MS, SLICE_GAP_MS = 4, 12
local IDLE_MS = 90000
local CLAIM_MS = 120000


local REPEAT_LEAVE_MS = 600000
local HAUL_FREE = 1.0
local TOO_HEAVY = 8
local LEAVE_HOURS = 24
local FULL_MS = 600000



local UNREACHED_MS = 120000
local HOME_TRIPS = 12
local NOT_TIDIED = { ["Base.Log"] = true, ["Base.LongStick"] = true, ["Base.Sapling"] = true }
local NEVER_EMPTIED = { stove = true, microwave = true, barbecue = true, fireplace = true, woodstove = true,
                        campfire = true, clothingdryer = true, clothingwasher = true, composter = true, bin = true,
                        toaster = true, coffeemaker = true }


local function neverEmptied(c) return NEVER_EMPTIED[c:getType()] == true or LOS.Storage.cooksIn(c) end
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
-- mod change: containers someone wants to put things in but are full; the scan
-- plans to take out what doesn't belong there (container -> until time, ms)
local wantRoom = {}

local function faction() return LOS.Orders and LOS.Orders.playerFaction() or nil end

local function keyOfSquare(sq) return sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ() end







local ON_FURNITURE = 0.05
if ISDropWorldItemAction then
    local placeComplete = ISDropWorldItemAction.complete
    function ISDropWorldItemAction:complete()
        local r = placeComplete(self)
        if self.character == getSpecificPlayer(0) and self.item and self.sq then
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
    return fullUntil[c] ~= nil and now < fullUntil[c]
end

local function usable(c, now)
    return not isFull(c, now) and not (unreachedUntil[c] and now < unreachedUntil[c])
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







local function basePlaceFor(place, kind, item, x, y, reachedOrNot)
    local St = LOS.Storage

    local now = getTimestampMs()
    local obj, c, sq, what = St.placeFor(kind or "misc", x, y, item, function(pc)
        if reachedOrNot then return isFull(pc, now) end
        return not usable(pc, now)
    end)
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
        return not isFull(c, now) and not (unreachedUntil[c] and now < unreachedUntil[c])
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


local sliceUntil = nil
local function pause()
    if sliceUntil and getTimestampMs() >= sliceUntil then coroutine.yield() end
end



local function scanBody(now, place)
    local St, cell = LOS.Storage, getCell()
    local out = {}
    local homeless = {}
    local age = getGameTime():getWorldAgeHours()
    -- mod change: only plan a move if the destination has room right now,
    -- counting what this scan already planned to put there.
    local reserved = {}
    local blocked, stuck = {}, {}   -- full containers someone needs; things that can't go where they belong
    local function hasRoom(dc, it)
        local w = it:getUnequippedWeight()
        local used = dc:getContentsWeight() + (reserved[dc] or 0)
        if used + w > dc:getCapacity() then return false end
        reserved[dc] = (reserved[dc] or 0) + w
        return true
    end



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
            if it and not wo:isExtendedPlacement() and not NOT_TIDIED[it:getFullType()] and not md.LOS_WallSite
                    and md.LOS_Placed ~= keyOfSquare(sq) and wo:getOffZ() <= ON_FURNITURE
                    and not (md.LOS_TidyLeft and age < md.LOS_TidyLeft)
                    and it:getUnequippedWeight() <= TOO_HEAVY and not packedBag(it) then
                local kind = St.typeOf(it)
                local dobj, dc, dsq = place.placeFor(place, kind, it, x, y)
                local e = { key = "floor:" .. keyOfSquare(sq) .. ":" .. i, kind = "floor", sq = sq, wo = wo,
                            items = { it } }
                if dobj and usable(dc, now) and hasRoom(dc, it) then
                    e.dest = { obj = dobj, c = dc, sq = dsq }
                    table.insert(out, e)
                elseif dobj and usable(dc, now) and kind and not place.list then
                    blocked[dc] = true
                    e.want = dc   -- its own place is full; it waits if room can be made there
                    table.insert(homeless, e)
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





        local mainC = {}
        for _, e in ipairs(St.mains()) do
            mainC[e.c] = true
            if not St.cooksIn(e.c) then table.insert(sources, { obj = e.obj, c = e.c, sq = e.sq, mark = markOf(e.obj) }) end
        end
        for _, mark in pairs(St.marks()) do
            if type(mark) == "table" and mark.x and not mark.private and mark.types and St.inBase(mark.x, mark.y) then
                local o, c, sq = St.boxOfMark(mark)
                if c and not mainC[c] and not St.cooksIn(c) then table.insert(sources, { obj = o, c = c, sq = sq, mark = mark }) end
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
    for _, src in ipairs(sources) do
        pause()
        local byDest = {}
        local items = src.c:getItems()
        local anySrc = not src.house and not src.trunk and takesAnything(src.mark)
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            local kind = St.typeOf(it)
            local right
            if src.entry then
                right = homeRight(place, kind, src.entry, it, src.entry.x, src.entry.y)
            elseif src.trunk then
                right = false
            else



                right = kind == "media" or holdsKind(src.mark, kind)



                -- mod change: perishables leave a shelf for a working fridge or freezer with
                -- room, even a shelf marked for that food (LOSQ_Cold picks the cold place)
                if right and St.perishable(kind) and not src.cold and not COLD[src.c:getType()] then
                    local _, _, _, what = St.placeFor(kind, src.sq:getX(), src.sq:getY(), it)
                    if what == "cold" then right = false end
                end
            end
            -- mod change: food in a fridge or freezer without power goes back to the shelves
            local deadCold = src.cold and not src.house and instanceof(it, "Food") and not src.c:isPowered()
            if deadCold then right = false end

            local stray = kind == nil and not src.house and not anySrc and src.mark ~= nil and not place.list
            if ((kind and not right) or stray) and not NOT_TIDIED[it:getFullType()] and not (src.cold and not deadCold and instanceof(it, "Food")) then
                local dobj, dc, dsq, marked = place.placeFor(place, kind, it, src.sq:getX(), src.sq:getY())


                local ok = marked or (not src.house and not anySrc and dobj ~= nil and takesAnything(markOf(dobj)))
                if deadCold and dobj then
                    -- anywhere that keeps food will do, but not another fridge without power
                    ok = not (COLD[dc:getType()] and not dc:isPowered())
                    if ok then LOS.log("QOL COLD the %s at %d,%d has no power: %s goes to %s", tostring(src.c:getType()), src.sq:getX(), src.sq:getY(), it:getFullType(), tostring(dc:getType())) end
                end

                if not (dobj and ok) and not src.house and not anySrc and not place.list then
                    local sp = spareFor(it, src.sq, src.c)
                    if sp then dobj, dc, dsq, ok = sp.obj, sp.c, sp.sq, true end
                end
                local wanted = dobj and ok and dc ~= src.c and usable(dc, now)
                if wanted and hasRoom(dc, it) then
                    local e = byDest[dc]
                    if not e then
                        e = { key = "cont:" .. keyOfSquare(src.sq) .. ">" .. keyOfSquare(dsq), kind = "container", sq = src.sq,
                              obj = src.obj, c = src.c, items = {}, dest = { obj = dobj, c = dc, sq = dsq },
                              trunk = src.trunk, door = src.door }
                        byDest[dc] = e
                        table.insert(out, e)
                    end
                    table.insert(e.items, it)
                else
                    -- mod change: remember things that don't belong here but couldn't
                    -- be planned (their place is full or there is none).
                    if wanted then blocked[dc] = true end
                    -- (its only place is the container it is already in: nothing to make room for)
                    if not src.trunk and dc ~= src.c then
                        local s = stuck[src.c]
                        if not s then
                            s = { src = src, items = {} }
                            stuck[src.c] = s
                        end
                        table.insert(s.items, it)
                    end
                end
            end
        end
    end

    -- mod change: make room. A container someone needs is full, partly with
    -- things that don't belong in it. Moves already planned out of it go first,
    -- and things whose own place is full go to the group's main storage.
    for c, untilMs in pairs(wantRoom) do
        if now < untilMs then blocked[c] = true else wantRoom[c] = nil end
    end
    for _, e in ipairs(out) do
        if e.kind == "container" and blocked[e.c] then e.frees = true end
    end
    if not place.list and St.target then
        local mo, mc, msq = St.target()
        if mo and mc and usable(mc, now) then
            for c, s in pairs(stuck) do
                if blocked[c] and c ~= mc then
                    local e = nil
                    for _, it in ipairs(s.items) do
                        if hasRoom(mc, it) then
                            if not e then
                                e = { key = "room:" .. keyOfSquare(s.src.sq) .. ">" .. keyOfSquare(msq), kind = "container",
                                      sq = s.src.sq, obj = s.src.obj, c = c, items = {},
                                      dest = { obj = mo, c = mc, sq = msq }, door = s.src.door, frees = true }
                                table.insert(out, e)
                            end
                            table.insert(e.items, it)
                        end
                    end
                end
            end
        end
    end

    -- mod change: containers that will have room made in them (something planned out)
    local evictFrom = {}
    for _, e in ipairs(out) do
        if e.kind == "container" and e.dest and e.dest.c ~= e.c then evictFrom[e.c] = true end
    end
    out.evictFrom = evictFrom

    -- Things on the floor with no room in their own place: if room is being made
    -- there, they wait for it; only otherwise do they go to a spare container.
    for _, e in ipairs(homeless) do
        pause()
        if not (e.want and evictFrom[e.want]) then
            local sp = spareFor(e.items[1], e.sq, nil)
            if sp then
                e.dest = { obj = sp.obj, c = sp.c, sq = sp.sq }
                table.insert(out, e)
            end
        end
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
function Td.emptyPack(id, npc, br, role, cur, now, ctx)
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








            elseif not (stays(it) or (it:hasTag(ItemTag.CAN_OPENER) and not opener) or (it:hasTag(ItemTag.SHARP_KNIFE) and not knife)) then
                local k = Td.kitKind(it, all)
                if k == nil or k == "other" then mark(it) end
            end
            if firstOpener then opener = true end
            if firstKnife then knife = true end
        end
    end
    walk(npc:getInventory(), 0)
    for _, it in ipairs(Td.pastKit(id, npc, stays)) do mark(it) end
    if n > 0 then LOS.log("TIDY npc=%d empties its pack: %d thing(s), %.1f weight, that aren't its kit go to the storage", id, n, w) end
    if LOS.Scavenge.haulWeight(npc) <= 0 then return false end
    if LOS.Objectives.startStore(id, npc, br, role, now, ctx, "emptying its pack") then
        return LOS.Objectives.storeStep(id, npc, br, role, now, ctx)
    end
    return false
end







function Td.leaveGroupThings(id, npc, br)
    local cooking = {}
    local job = br and br.cookJob
    if job and not job.own then
        local function add(list) for _, it in ipairs(list or {}) do cooking[it] = true end end
        add(job.items) add(job.cookNext) add(job.serveNext) add(job.storeNext) add(job.backLater)
        add(job.back and job.back.items) add(job.meal and job.meal.picks) add(job.craft and job.craft.items)
        for _, g in ipairs(job.gets or {}) do add(g.items) end
        if job.meal and job.meal.base then cooking[job.meal.base] = true end
    end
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




local pruneAt = 0
local function prune(now)
    if now < pruneAt then return 0 end
    pruneAt = now + SCAN_MS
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
                    -- mod change: into the backpack if it fits
                    if LOS.Scavenge and LOS.Scavenge.stow then LOS.Scavenge.stow(npc, it) end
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
    return acts
end



local function tidyEnd(run, npc, how, why)
    local job, id, br, now = run.tidy, run.id, run.br, run.now
    if br.tidyJob == job then br.tidyJob = nil end



    if how == "failed" and (run.failedTake or run.failedThere) and not run.failedWalk and job.kind ~= "put" then
        if job.task then claims[job.task] = { id = -1, untilMs = now + REPEAT_LEAVE_MS } end
        -- mod change: leave every planned move out of that same container, not just this one
        local memo = run.place and scans[run.place.key]
        if job.container and memo and memo.list then
            for _, t in ipairs(memo.list) do
                if t.kind == "container" and t.c == job.container then
                    claims[t.key] = { id = -1, untilMs = now + REPEAT_LEAVE_MS }
                end
            end
        end
        LOS.log("TIDY npc=%d couldn't %s %d thing(s) at %s (%s): that one is left for %d minutes", id,
            job.kind == "pickup" and "pick up" or "take out", #(job.picks or {}), tostring(job.task), tostring(run.failedTake or why),
            math.floor(REPEAT_LEAVE_MS / 60000))
        return
    end
    if how ~= "failed" or not (run.failedWalk or run.failedTake) then return end
    -- mod change: was claimed for this same survivor, which let it pick the same
    -- unreachable spot again at once. Now nobody tries it for a while.
    if job.task then claims[job.task] = { id = -1, untilMs = now + UNREACHED_MS } end




    if job.kind == "put" and job.container then
        unreachedUntil[job.container] = now + UNREACHED_MS
        LOS.log("TIDY npc=%d couldn't get to where things go (the %s at %d,%d): passed over for now, its things go elsewhere or wait", id,
            tostring(job.container:getType()), job.object and job.object:getX() or 0, job.object and job.object:getY() or 0)
    else
        LOS.log("TIDY npc=%d couldn't get to the mess", id)
    end
end

-- Mod change: gather from several nearby spots before going to put things away,
-- instead of one spot per trip.
local GATHER_STOPS = 4   -- spots it takes from on one trip
local GATHER_NEAR = 8    -- tiles: only spots this close are added to the trip

-- mod change: other chores (emptying a pack) ask for room to be made in a full place
function Td.askRoom(c)
    if c then wantRoom[c] = getTimestampMs() + FULL_MS end
end

local function gatherMore(id, npc, br, now, place)
    if br.tidyPutting or (br.tidyStops or 0) >= GATHER_STOPS then return false end
    local max = npc:getMaxWeight()
    local w = max - LOS.Storage.carryRoom(npc)
    local seen, scanning = lookOver(now, place)
    if scanning then return false end
    local near2 = GATHER_NEAR * GATHER_NEAR
    for _, t in ipairs(seen) do
        if claimFree(t.key, id, now)
                and IsoUtils.DistanceToSquared(npc:getX(), npc:getY(), t.sq:getX() + 0.5, t.sq:getY() + 0.5) <= near2 then
            for _, it in ipairs(t.items) do
                local iw = costOn(npc, it)
                if w + iw <= max * HAUL_FREE and fitsOn(npc, it, t.kind == "floor") then return true end
            end
        end
    end
    return false
end

function Td.step(id, npc, br, rec, role, cur, now, ctx, place)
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
            fullUntil[put] = now + FULL_MS
            LOS.log("TIDY npc=%d: the place it was putting things in is full; %d thing(s) left on it", id, left)
        end
    end

    if br.tidyTook and not run then
        unmark(br.tidyTook)
        br.tidyTook = nil
    end

    if not br.tidyJob and #carriedTidy(npc) == 0 then br.tidyDests, br.tidyStops, br.tidyPutting = {}, 0, nil end
    local here = place.owner and "the house" or "the base"
    local job = br.tidyJob
    if not job then
        if now < (br.tidyIdleUntil or 0) then return false end
        local carrying = carriedTidy(npc)

        -- mod change: the right place first. If a thing it carries has its own place
        -- full, and something that doesn't belong there is planned out of it, it goes
        -- to take that out first (even while carrying), then puts its thing in.
        local makeRoomC = nil
        if #carrying > 0 then
            local memo = scans[place.key]
            local list = memo and memo.list or {}
            for _, it in ipairs(carrying) do
                local m = br.tidyDests[it]
                local c = m and m.c
                if c and m.obj:getSquare() and not (unreachedUntil[c] and now < unreachedUntil[c])
                        and c:getContentsWeight() + it:getUnequippedWeight() > c:getCapacity() then
                    for _, t in ipairs(list) do
                        if t.kind == "container" and t.c == c and t.dest and t.dest.c ~= c and claimFree(t.key, id, now) then
                            makeRoomC = c
                            break
                        end
                    end
                    if makeRoomC then break end
                    if not wantRoom[c] then
                        wantRoom[c] = now + FULL_MS
                        forget(place.key)
                        LOS.log("TIDY npc=%d: the %s its %s goes in is full; looking for things there that don't belong",
                            id, tostring(c:getType()), it:getType())
                    end
                end
            end
            if makeRoomC then
                br.tidyPutting = nil
                LOS.log("TIDY npc=%d makes room first in the %s (takes out what doesn't belong there)", id, tostring(makeRoomC:getType()))
            end
        end

        if #carrying > 0 and not makeRoomC and not gatherMore(id, npc, br, now, place) then









            local dobj, dc, dsq = nil, nil, nil
            local dBest = nil
            local nowhere, waits = {}, 0
            local waitingRoom = false
            for _, it in ipairs(carrying) do
                local o, c, s = destOf(it)
                local waitHere = false
                if o and not usable(c, now) then
                    o = nil
                    if not place.owner then
                        o, c, s = LOS.Storage.target()
                        if o and not usable(c, now) then o = nil end
                    end
                end
                -- mod change: don't walk to a place that has no room for it now.
                -- If it just asked for room to be made there, wait for that look-over;
                -- only if nothing there can be taken out does it go somewhere else.
                if o and c:getContentsWeight() + it:getUnequippedWeight() > c:getCapacity() then
                    local asked = wantRoom[c]
                    local memo = scans[place.key]
                    local rescanned = asked and memo and memo.seen and memo.seen >= asked - FULL_MS
                    if asked and now < asked and not rescanned then
                        o, waitHere, waitingRoom = nil, true, true
                    else
                        fullUntil[c] = now + FULL_MS
                        o, c, s = destOf(it)
                        if o and (not usable(c, now) or c:getContentsWeight() + it:getUnequippedWeight() > c:getCapacity()) then o = nil end
                    end
                end
                if waitHere then
                    waits = waits + 1
                elseif o then
                    -- mod change: nearest destination first, not the first item's
                    local d = IsoUtils.DistanceToSquared(npc:getX(), npc:getY(), s:getX() + 0.5, s:getY() + 0.5)
                        + (s:getZ() ~= math.floor(npc:getZ()) and 400 or 0)
                    if not dBest or d < dBest then dobj, dc, dsq, dBest = o, c, s, d end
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
                if waitingRoom then
                    -- short wait: the look-over that plans the room is coming
                    br.tidyIdleUntil = now + 5000
                    return false
                end
                if waits > 0 then return idle(id, br, now, "where its things go was not reached; it keeps them and tries again") end
                return false
            end
            local stand = LOS.Scavenge.standingSquare(npc, dsq)
            if not stand then




                unreachedUntil[dc] = now + UNREACHED_MS
                LOS.log("TIDY npc=%d can't reach the %s at %d,%d: passed over for now, its things go elsewhere or wait", id,
                    tostring(dc:getType()), dsq:getX(), dsq:getY())
                return false
            end
            job = { kind = "put", object = dobj, container = dc, stand = stand }
            br.tidyPutting = true
        else




            local max = npc:getMaxWeight()
            local w = max - LOS.Storage.carryRoom(npc)
            local best, bestD, heavy = nil, nil, 0

            local seen, scanning = lookOver(now, place)
            if scanning and #seen == 0 then return false end
            for _, t in ipairs(seen) do
                if claimFree(t.key, id, now) then
                    local fits = false
                    for _, it in ipairs(t.items) do
                        local iw = costOn(npc, it)
                        if w + iw <= max * HAUL_FREE and fitsOn(npc, it, t.kind == "floor") then
                            fits = true
                            break
                        end
                    end
                    if fits then
                        local d = IsoUtils.DistanceToSquared(npc:getX(), npc:getY(), t.sq:getX() + 0.5, t.sq:getY() + 0.5)
                        -- mod change: making room in a full container someone needs goes first
                        if t.frees then d = d - 1000000 end
                        -- the room it needs for what it carries comes before anything else
                        if makeRoomC and t.c == makeRoomC and t.dest and t.dest.c ~= t.c then d = d - 2000000 end
                        if not bestD or d < bestD then best, bestD = t, d end
                    else
                        heavy = heavy + 1
                    end
                end
            end
            if not best then
                if heavy > 0 then
                    return idle(id, br, now, string.format("it can't carry any more (%d place(s) left with only things too heavy for what it has on it)", heavy))
                end
                return idle(id, br, now, here .. " is in order")
            end
            claims[best.key] = { id = id, untilMs = now + CLAIM_MS }

            local picks = {}



            local Sc = LOS.Scavenge
            local hurt = best.kind ~= "floor" and Sc and Sc.hurtRoom and Sc.hurtRoom(npc) or nil
            for _, it in ipairs(best.items) do
                local iw = costOn(npc, it)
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
                stand = LOS.Scavenge.standingSquare(npc, best.sq)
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
                        local iw = costOn(npc, it)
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
                -- mod change: take everything out of this same container in one go,
                -- whatever its destination, instead of one destination per trip.
                for _, t in ipairs(lookOver(now, place)) do
                    if t ~= best and t.kind == "container" and t.c == best.c and claimFree(t.key, id, now) then
                        local took = false
                        for _, it in ipairs(t.items) do
                            local iw = costOn(npc, it)
                            if w + iw <= max * HAUL_FREE and fitsOn(npc, it, false) and (hurt == nil or iw <= hurt) then
                                table.insert(picks, it)
                                br.tidyDests[it] = t.dest
                                w = w + iw
                                if hurt then hurt = hurt - iw end
                                took = true
                            end
                        end
                        if took then claims[t.key] = { id = id, untilMs = now + CLAIM_MS } end
                    end
                end
            end
            job = { kind = best.kind == "floor" and "pickup" or "take", object = best.obj, container = best.c,
                    worldItem = best.wo, worldItems = wos, picks = picks, stand = stand, task = best.key,
                    into = tostring(best.dest.c:getType()), door = best.door, trunk = best.trunk }
            if place.owner and (br.tidyStops or 0) == 0 then br.tidyTrips = (br.tidyTrips or 0) + 1 end
            br.tidyStops = (br.tidyStops or 0) + 1
            if br.tidyStops > 1 then
                LOS.log("QOL TIDY npc=%d gathers more on the same trip: stop %d, %d thing(s) here, already carrying %d",
                    id, br.tidyStops, #job.picks, #carriedTidy(npc))
            end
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

return Td
