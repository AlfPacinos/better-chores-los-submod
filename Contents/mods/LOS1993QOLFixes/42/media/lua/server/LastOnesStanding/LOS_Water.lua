











require "TimedActions/ISTakeWaterAction"
require "TimedActions/ISCleanBandage"
require "TimedActions/ISWashYourself"
require "TimedActions/ISWashClothing"
require "TimedActions/ISDumpWaterAction"
require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Needs"
require "LastOnesStanding/LOS_Scavenge"

local LOS = LastOnesStanding
local W = {}
LOS.Water = W

local FILL_RADIUS = 8
W.FETCH_RADIUS = 30
local CHECK_MS = 30000
local NOTHING_MS = 90000
local WATER_NO_REACH_MS = 600000


local VISITS_MOST = 8
local VISIT_GAP_MS = 120000
local TASK_MOST = 2


local function passOver(br, sq, now)
    br.waterNoReach = br.waterNoReach or {}
    local gone = {}
    for k, u in pairs(br.waterNoReach) do
        if type(u) ~= "number" or u <= now then gone[#gone + 1] = k end
    end
    for _, k in ipairs(gone) do br.waterNoReach[k] = nil end
    br.waterNoReach[sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()] = now + WATER_NO_REACH_MS
end




local VERY_THIRSTY, PARCHED, DYING = 0.25, 0.7, 0.84
local BANDS = { 15, 25, 33, 40 }
local SOON_MS = 30000
local TOO_FAR = 60
local DIRTY_TRIES = 40

local DIRTY_SAY = { "It's filthy. I don't care.", "I have to drink something.", "That water's bad, but I need it." }

local ARRIVE = 1.6
local MAX_FILL = 4
local MAX_BOTTLE_L = 2.5
local MIN_BOTTLE_L = 0.25
local MIN_CUP_L = 0.1

local function tooSmall(it, cap)
    if cap >= MIN_BOTTLE_L then return false end
    return cap < MIN_CUP_L or not it:getFillFromTapSound()
end


function W.isCleanSource(o)
    if instanceof(o, "IsoWorldInventoryObject") or instanceof(o, "IsoMovingObject") then return false end
    local props = o:getProperties()
    if props and props:has(IsoFlagType.solidfloor) then return false end
    return o:hasWater() and not o:isTaintedWater() and o:getFluidAmount() > 0.2
end


function W.isDirtySource(o)
    if instanceof(o, "IsoWorldInventoryObject") or instanceof(o, "IsoMovingObject") then return false end
    return o:hasWater() and o:isTaintedWater() and o:getFluidAmount() > 0.2
end


local function reach(thirst)
    if thirst >= PARCHED then return BANDS[4] end
    if thirst >= VERY_THIRSTY then return BANDS[2] end
    return BANDS[1]
end


local function nextBand(from, far)
    for _, r in ipairs(BANDS) do
        if r > from then return math.min(r, far) end
    end
    return far
end






local function whyNot(it)
    local fc = it:getFluidContainer()
    if not fc then return "holds no fluid" end
    local cap = fc:getCapacity()
    if cap > MAX_BOTTLE_L then return string.format("too big (%.1f l)", cap) end
    if tooSmall(it, cap) then return string.format("too small (%.2f l)", cap) end
    if fc:getFreeCapacity() < 0.05 then return "full" end


    if it:getModData().LOS_NoFill then return "stayed empty when filled" end
    if fc:isEmpty() or fc:isPureFluid(Fluid.Water) then return nil end

    local fluid = fc:getPrimaryFluid()
    return string.format("holds something other than water (%s)", fluid and tostring(fluid:getFluidTypeString()) or "a mix")
end
W.whyNotFillable = whyNot




local function spoiled(it)
    local fc = it:getFluidContainer()
    if not fc or fc:isEmpty() then return false end
    local cap = fc:getCapacity()
    if cap > MAX_BOTTLE_L or tooSmall(it, cap) then return false end
    if fc:isPureFluid(Fluid.TaintedWater) then return true end
    local p = fc:getPrimaryFluid()
    return fc:isTainted() and (p == Fluid.Water or p == Fluid.TaintedWater)
end
W.spoiled = spoiled
function W.spoiledBottles(npc)
    local out = {}
    local function walk(container, depth)
        local items = container:getItems()
        for i = 0, items:size() - 1 do
            if #out >= MAX_FILL then return end
            local it = items:get(i)
            if spoiled(it) then table.insert(out, { item = it, from = container }) end
            if depth < 3 and instanceof(it, "InventoryContainer") then walk(it:getItemContainer(), depth + 1) end
        end
    end
    walk(npc:getInventory(), 0)
    return out
end

function W.isFillable(it) return whyNot(it) == nil end


function W.fillable(npc)
    local out = {}
    local function walk(container, depth)
        local items = container:getItems()
        for i = 0, items:size() - 1 do
            if #out >= MAX_FILL then return end
            local it = items:get(i)
            if W.isFillable(it) then table.insert(out, it) end
            if depth < 3 and instanceof(it, "InventoryContainer") then walk(it:getItemContainer(), depth + 1) end
        end
    end
    walk(npc:getInventory(), 0)
    return out
end


local told = {}
local function sayWhyNot(id, npc)
    local function walk(container, depth)
        local items = container:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if it:getFluidContainer() then
                local why = whyNot(it)
                local k = tostring(id) .. "/" .. it:getFullType()
                if why and why ~= "full" and not told[k] then
                    told[k] = true
                    LOS.log("WATER npc=%d won't fill its %s: %s", id, it:getFullType(), why)
                end
            end
            if depth < 3 and instanceof(it, "InventoryContainer") then walk(it:getItemContainer(), depth + 1) end
        end
    end
    walk(npc:getInventory(), 0)
end






function W.findSource(x, y, z, radius, npc, from, dirty, skip)
    local nowMs = skip and getTimestampMs() or 0
    local x0, y0 = math.floor(x), math.floor(y)
    local best, bestD = nil, nil
    -- mod change: a tap indoors comes before a well, a barrel or water outside
    local outside, outsideD = nil, nil
    local foul, foulD, tries = nil, nil, 0
    local inner = (from or 0) * (from or 0)
    LOS.eachNear(x0, y0, z, radius, function(sq, d)
        if bestD and d >= bestD then return false end
        if skip then
            local u = skip[sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()]
            if u and nowMs < u then return false end
        end
        local objs = sq:getObjects()
        for i = 0, (objs and objs:size() or 0) - 1 do
            local o = objs:get(i)
            if W.isCleanSource(o) then
                local stand = LOS.Scavenge.standingSquare(npc, sq)
                if stand then
                    if sq:getRoom() ~= nil then
                        best, bestD = { object = o, square = sq, stand = stand }, d
                    elseif not outsideD or d < outsideD then
                        outside, outsideD = { object = o, square = sq, stand = stand }, d
                    end
                end
                break
            end
            if dirty and tries < DIRTY_TRIES and (not foulD or d < foulD) and W.isDirtySource(o) then
                tries = tries + 1
                local stand = LOS.Scavenge.standingSquare(npc, sq)
                if stand and not stand:has(IsoFlagType.water) and not stand:has(IsoFlagType.taintedWater) then
                    foul, foulD = { object = o, square = sq, stand = stand }, d
                end
                break
            end
        end
        return false
    end, function(flat) return flat <= radius * radius and flat >= inner and (not bestD or flat < bestD) end)
    if best then return best.object, best.square, best.stand, false end
    if outside then return outside.object, outside.square, outside.stand, false end
    if foul then return foul.object, foul.square, foul.stand, true end
    return nil
end




-- mod change: the nearest working tap (clean water indoors, like a sink) within
-- radius tiles, or nil. Taps lose their water when the water is cut off, so
-- this only finds one while it still runs.
function W.nearTap(npc, radius, skip)
    local nowMs = getTimestampMs()
    local best, bestD = nil, nil
    LOS.eachNear(math.floor(npc:getX()), math.floor(npc:getY()), math.floor(npc:getZ()), radius, function(sq, d)
        if bestD and d >= bestD then return false end
        if sq:getRoom() == nil then return false end
        if skip then
            local u = skip[sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()]
            if u and nowMs < u then return false end
        end
        local objs = sq:getObjects()
        for i = 0, (objs and objs:size() or 0) - 1 do
            local o = objs:get(i)
            if W.isCleanSource(o) then
                local stand = LOS.Scavenge.standingSquare(npc, sq)
                if stand then best, bestD = { object = o, square = sq, stand = stand }, d end
                break
            end
        end
        return false
    end, function(flat) return flat <= radius * radius and (not bestD or flat < bestD) end)
    return best
end

-- mod change: whether a working tap is within reach of this survivor, remembered
-- for a while. LOS_Needs asks this before it lets them drink a bottle they carry;
-- W.step updates it (taking taps they couldn't get to into account).
local TAP_MS, TAP_REACH = 30000, 25
local tapCache = setmetatable({}, { __mode = "k" })
local function rememberTap(npc, found)
    tapCache[npc] = { found = found and true or false, untilMs = getTimestampMs() + TAP_MS }
end
function W.tapCached(npc)
    local c = tapCache[npc]
    if c and getTimestampMs() < c.untilMs then return c.found end
    local found = W.nearTap(npc, TAP_REACH, nil) ~= nil
    rememberTap(npc, found)
    return found
end


local function afterDone(a, fn)
    local perform = a.perform
    a.perform = function(self)
        perform(self)
        fn(self)
    end
end


function W.useSource(npc, object, drink, bottles, add)
    add = add or ISTimedActionQueue.add
    local n = 0
    if drink then
        local a = ISTakeWaterAction:new(npc, nil, object, object:isTaintedWater())




        if npc:hasFullInventory() then
            LOS.log("WATER npc=%s drinks with its main inventory full (%.1f carried)", tostring(LOS.idOf(npc)), npc:getInventoryWeight())
            a.isValid = function(self) return self.waterObject:hasFluid() end
        end
        afterDone(a, function(self)
            LOS.log("WATER npc=%s drank at the water: thirst now %.2f", tostring(LOS.idOf(self.character)),
                self.character:getStats():get(CharacterStat.THIRST))
        end)
        add(a)
        n = n + 1
    end
    for _, it in ipairs(bottles or {}) do
        if it:getContainer() then
            local a = ISTakeWaterAction:new(npc, it, object, false)
            afterDone(a, function(self)
                local fc = self.item:getFluidContainer()
                local got = fc and fc:getAmount() or 0
                LOS.log("WATER npc=%s filled its %s: %.2f of %.2f l%s", tostring(LOS.idOf(self.character)), self.item:getFullType(),
                    got, fc and fc:getCapacity() or 0, got < 0.01 and "; it takes no water: not tried again" or "")
                if got < 0.01 then self.item:getModData().LOS_NoFill = true end
            end)
            add(a)
            n = n + 1
        end
    end
    return n
end




local CLEAN_RECIPE = { BandageDirty = "Base.Clean Bandage", DenimStripsDirty = "Base.Clean Denim Strips",
                       LeatherStripsDirty = "Base.Clean Leather Strips", RippedSheetsDirty = "Base.Clean Rag" }
local MAX_WASH = 6




local CLEAN_INTO = { BandageDirty = "Base.Bandage", DenimStripsDirty = "Base.DenimStrips",
                     LeatherStripsDirty = "Base.LeatherStrips", RippedSheetsDirty = "Base.RippedSheets" }
local WASH_TIME = 40
local standIn = {}
local function washRecipe(t)
    local r = getScriptManager():getRecipe(CLEAN_RECIPE[t])
    if r then return r end
    local into = CLEAN_INTO[t]
    if not into then return nil end
    if not standIn[t] then
        local result = { getType = function() return into end }
        local name = getTextOrNull("ContextMenu_CleanBandageEtc") or "Clean Bandages"
        standIn[t] = { getResult = function() return result end, getName = function() return name end,
                       getTimeToMake = function() return WASH_TIME end }
    end
    return standIn[t]
end
function W.dirtyBandages(npc)
    local out = {}
    if not ISCleanBandage and not ISWashClothing then return out end -- fix B42
    local function walk(container, depth)
        local items = container:getItems()
        for i = 0, items:size() - 1 do
            if #out >= MAX_WASH then return end
            local it = items:get(i)
            if CLEAN_RECIPE[it:getType()] then table.insert(out, { item = it, from = container }) end
            if depth < 3 and instanceof(it, "InventoryContainer") then walk(it:getItemContainer(), depth + 1) end
        end
    end
    walk(npc:getInventory(), 0)
    return out
end

local function washBandages(npc, object, list, add)
    add = add or ISTimedActionQueue.add
    local water = math.floor(object:getFluidAmount())
    local inv = npc:getInventory()
    local n = 0
    if not ISCleanBandage then
        -- B42 fix: ISCleanBandage no longer exists. The game's ISWashClothing washes
        -- dirty bandages and rags: it swaps them for the clean ones (ItemAfterCleaning)
        -- and uses the water source's water.
        if not (ISWashClothing and ISWashClothing.GetRequiredWater) then return 0 end
        local used = 0
        for _, e in ipairs(list) do
            local it = e.item
            if it:getContainer() and it:getItemAfterCleaning() then
                local need = ISWashClothing.GetRequiredWater(it)
                if used + need > water then break end
                if e.from ~= inv then
                    e.from:Remove(it)
                    inv:AddItem(it)
                end
                add(ISWashClothing:new(npc, object, it, it:getBloodLevel(), 0, true))
                used = used + need
                n = n + 1
            end
        end
        return n
    end
    for _, e in ipairs(list) do
        if n >= water then break end
        local recipe = washRecipe(e.item:getType())
        if recipe and e.item:getContainer() then
            if e.from ~= inv then
                e.from:Remove(e.item)
                inv:AddItem(e.item)
            end
            add(ISCleanBandage:new(npc, e.item, object, recipe))
            n = n + 1
        end
    end
    return n
end
W.washBandages = washBandages









local WASH_SELF_AT, CLOTHES_AT, WARM_C, WASH_KEEP, MAX_CLOTHES = 3, 6, 20, 10, 4
local KEEP_SHARE = 0.15
local function spareForWashing(object)
    local cap = object:getFluidCapacity()
    local keep = (cap and cap > 0) and cap * KEEP_SHARE or WASH_KEEP
    return object:getFluidAmount() - keep
end
W.spareForWashing = spareForWashing
local function selfNeed(npc)
    return ISWashYourself and ISWashYourself.GetRequiredWater and ISWashYourself.GetRequiredWater(npc) or 0
end
local function warm()
    local cm = getClimateManager and getClimateManager()
    return cm ~= nil and cm:getTemperature() >= WARM_C
end
function W.clothesToWash(npc)
    local out = {}
    if not (ISWashClothing and ISWashClothing.GetRequiredWater) then return out end
    local worn, hot = npc:getWornItems(), warm()
    local items = npc:getInventory():getItems()
    for i = 0, items:size() - 1 do
        if #out >= MAX_CLOTHES then break end
        local it = items:get(i)
        if instanceof(it, "Clothing") and ISWashClothing.GetRequiredWater(it) >= CLOTHES_AT and (hot or not worn:contains(it)) then
            table.insert(out, it)
        end
    end
    return out
end
function W.wantsWash(npc)
    return selfNeed(npc) >= WASH_SELF_AT or #W.clothesToWash(npc) > 0
end

local function washUp(npc, object, add)
    add = add or ISTimedActionQueue.add
    local left = spareForWashing(object)
    local n = 0
    local need = selfNeed(npc)
    if need >= WASH_SELF_AT and left >= need then
        add(ISWashYourself:new(npc, object))
        left = left - need
        n = n + 1
    end
    local clothes = W.clothesToWash(npc)
    if #clothes == 0 then return n end
    local soaps = npc:getInventory():getSoapList(nil, false)
    local noSoap = soaps == nil or soaps:isEmpty()
    for _, it in ipairs(clothes) do
        local water = ISWashClothing.GetRequiredWater(it)
        if left < water then break end
        local blood, dirt = 0, 0
        local parts = BloodClothingType.getCoveredParts(it:getBloodClothingType())
        for j = 0, (parts and parts:size() or 0) - 1 do
            blood = blood + it:getBlood(parts:get(j))
        end
        if it:getDirtiness() > 0 then dirt = it:getDirtiness() end
        add(ISWashClothing:new(npc, object, it, blood, dirt, noSoap))
        left = left - water
        n = n + 1
    end
    return n
end
W.washUp = washUp


local AT_WATER = { ISTakeWaterAction = true, ISCleanBandage = true, ISWashYourself = true, ISWashClothing = true, ISDumpWaterAction = true }
W.VERY_THIRSTY = VERY_THIRSTY
function W.busy(cur)
    return cur ~= nil and (cur.tag == "water" or (cur.Type ~= nil and AT_WATER[cur.Type] == true))
end


function W.leave(id, npc, br, cur, zd)
    local busy = W.busy(cur)
    local run = LOS.Steps.current(br, "water")
    if not (busy or br.waterJob or run) then return false end
    if busy then ISTimedActionQueue.clear(npc) end
    br.waterJob = nil
    if run then LOS.Steps.drop(npc, br, "the dead about") end
    LOS.log("WATER npc=%d leaves the water: the dead about (nearest %.1f tiles)", id, zd or -1)
    return busy
end



local function atWater(job, step, npc)
    local id, br, now, ctx, role, drinkOnly = job.id, job.br, job.now, job.ctx, job.role, job.drinkOnly
    br.waterNoReachSaid = nil
    if not job.object:getSquare() then return nil, "the water is gone" end
    if not (W.isCleanSource(job.object) or (job.dirty and W.isDirtySource(job.object))) then return nil, "no water there now" end
    local acts = {}
    local function add(a) acts[#acts + 1] = a end



    local wsq0 = job.square or job.object:getSquare()
    local vkey = wsq0 and (wsq0:getX() .. "," .. wsq0:getY() .. "," .. wsq0:getZ()) or nil
    local v0 = br.waterVisit
    local stuck = (v0 and vkey and v0.key == vkey and now - v0.at <= VISIT_GAP_MS and v0.task) or {}
    local function can(t) return (stuck[t] or 0) < TASK_MOST end
    local wanted = false

    local drink = not job.dirty and LOS.Needs.isThirsty(npc) or (job.dirty and job.drink)
    if drink then wanted = true end
    drink = drink and can("drink")
    local bottles = (job.dirty or drinkOnly) and {} or W.fillable(npc)
    if #bottles > 0 then wanted = true end
    if not can("fill") then bottles = {} end


    local poured = 0
    if not job.dirty and not drinkOnly and ISDumpWaterAction and #W.spoiledBottles(npc) > 0 then wanted = true end
    if not job.dirty and not drinkOnly and ISDumpWaterAction and can("pour") then
        local inv = npc:getInventory()
        for _, e in ipairs(W.spoiledBottles(npc)) do
            if e.from ~= inv then
                e.from:Remove(e.item)
                inv:AddItem(e.item)
            end
            add(ISDumpWaterAction:new(npc, e.item))
            poured = poured + 1
            LOS.log("WATER npc=%d pours out the spoiled water in its %s to fill it", id, e.item:getFullType())
        end
    end
    local thirstWas = npc:getStats():get(CharacterStat.THIRST)
    local n = W.useSource(npc, job.object, drink, bottles, add)
    local rags = (job.dirty or drinkOnly) and {} or W.dirtyBandages(npc)
    if #rags > 0 then wanted = true end
    local washed = (#rags == 0 or not can("wash")) and 0 or washBandages(npc, job.object, rags, add)


    if not job.dirty and not drinkOnly and W.wantsWash(npc) then wanted = true end
    local up = (job.dirty or drinkOnly or not can("up")) and 0 or washUp(npc, job.object, add)
    n = n + washed + up + poured
    if poured > 0 then br.nextWaterCheck = now end
    LOS.log("WATER npc=%d at the water: %s, %d bottle(s) to fill, %d bandage(s) to wash, %d wash(es) of itself and its clothes (thirst %.2f)", id,
        drink and "drinks" or "not thirsty now", #bottles, washed, up, thirstWas)

    if n == 0 then



        if wanted and wsq0 then
            br.waterVisit = nil
            passOver(br, wsq0, now)
            br.nextWaterCheck = now
            LOS.log("WATER npc=%d: nothing it wants works at the water at %s; another source", id, tostring(vkey))
            if br.waterWrongSaid ~= vkey then
                br.waterWrongSaid = vkey
                LOS.say(npc, "Something's wrong with this water. I'll find another.")
            end
            return acts, "nothing it wants works there"
        end
        br.nextWaterCheck = now + NOTHING_MS
        return acts, "nothing it can do there"
    end



    local wsq = wsq0
    local key = vkey
    local v = br.waterVisit
    if v and key and v.key == key and now - v.at <= VISIT_GAP_MS then
        v.n, v.at = v.n + 1, now
    else
        v = { key = key, n = 1, at = now, task = {} }
        br.waterVisit = v
    end
    local prev = v.task or {}
    v.task = {
        drink = drink and (prev.drink or 0) + 1 or nil, fill = #bottles > 0 and (prev.fill or 0) + 1 or nil,
        wash = washed > 0 and (prev.wash or 0) + 1 or nil, up = up > 0 and (prev.up or 0) + 1 or nil,
        pour = poured > 0 and (prev.pour or 0) + 1 or nil,
    }

    for _, t in ipairs({ "drink", "fill", "wash", "up", "pour" }) do
        if not can(t) and not v.task[t] then v.task[t] = prev[t] end
    end
    if wsq and v.n > VISITS_MOST then
        br.waterVisit = nil
        passOver(br, wsq, now)
        br.nextWaterCheck = now + NOTHING_MS
        LOS.log("WATER npc=%d back at the water at %s %d times running: what it does there keeps failing, passed over", id, key, VISITS_MOST + 1)
        if br.waterWrongSaid ~= key then
            br.waterWrongSaid = key
            LOS.say(npc, "Something's wrong with this water. I'll find another.")
        end
    end
    ctx.setState(br, role, now, "water", string.format("(%s%d to fill)", drink and "drinking; " or "",
        drink and n - 1 or n))
    return acts
end


local function waterCheck(job, npc)
    local here = IsoUtils.DistanceTo(npc:getX(), npc:getY(), job.stand:getX() + 0.5, job.stand:getY() + 0.5)
    if here > TOO_FAR then
        LOS.log("WATER npc=%d is too far from the water now: %.0f tiles", job.id, here)
        return string.format("too far from the water now (%.0f tiles)", here)
    end
    return nil
end


local function waterEnd(job, npc, how)
    local br, now = job.br, job.now
    if br.waterJob == job then br.waterJob = nil end
    if how == "failed" and job.failedWalk then
        local wsq = job.square or job.object:getSquare()
        if wsq then passOver(br, wsq, now) end
        if br.waterNoReachSaid ~= true then
            br.waterNoReachSaid = true
            LOS.say(npc, "I can't get to the water there.")
        end
        br.nextWaterCheck = now + NOTHING_MS
        LOS.log("WATER npc=%d couldn't get to the water", job.id)
    end
end




W.ASK_MS = 120000
local ASK_YES = { "Filling up.", "Yeah, I'll top them up.", "On it. Won't be long.", "Good call. Back in a minute." }
local ASK_FULL = { "They're full already.", "I'm topped up.", "Nothing to fill. I'm good." }
local ASK_NONE = { "I've got nothing to fill.", "No bottle on me.", "I don't have anything to put it in." }
local ASK_DRY = { "There's no clean water around here.", "Fill it where? Nothing here.", "No tap, no well. Nothing close." }
function W.ask(id)
    local npc = LOS.Bodies.byId[id]
    local br = LOS.Brain and LOS.Brain.state and LOS.Brain.state[id]
    if not (npc and br) or npc:isDead() then return false end
    local function answer(lines, why)
        LOS.say(npc, lines[ZombRand(#lines) + 1])
        LOS.log("WATER npc=%d asked to fill its bottles: %s", id, why)
    end
    local bottles, foul = W.fillable(npc), W.spoiledBottles(npc)
    if #bottles == 0 and #foul == 0 then
        local holds = false
        local all = LOS.Needs.allOn(npc)
        for _, e in ipairs(all) do
            local why = e.item:getFluidContainer() and whyNot(e.item)
            if why == "full" then holds = true end
        end
        sayWhyNot(id, npc)
        answer(holds and ASK_FULL or ASK_NONE, holds and "all full" or "nothing it can fill")
        return false
    end
    local o = W.findSource(npc:getX(), npc:getY(), math.floor(npc:getZ()), BANDS[#BANDS], npc, 0, false, br.waterNoReach)
    if not o then
        answer(ASK_DRY, string.format("no clean water within %d tiles", BANDS[#BANDS]))
        return false
    end
    br.waterAsked, br.nextWaterCheck, br.waterFrom, br.waterDirty = getTimestampMs(), 0, nil, nil
    answer(ASK_YES, string.format("goes now (%d to fill, %d to pour out first)", #bottles, #foul))
    return true
end

function W.asked(br, now)
    if br.waterJob and br.waterJob.asked then return true end
    return br.waterAsked ~= nil and now - br.waterAsked < W.ASK_MS
end



function W.step(id, npc, br, rec, role, cur, now, ctx, drinkOnly)
    local run = LOS.Steps.current(br, "water")
    if W.busy(cur) then
        if drinkOnly and cur.tag ~= "water" and not (cur.Type == "ISTakeWaterAction" and cur.item == nil) then
            W.leave(id, npc, br, cur, nil)
            return false
        end
        if not run then return true end
    end
    local job = br.waterJob
    if job and drinkOnly and not job.drink then
        W.leave(id, npc, br, cur, nil)
        return false
    end
    if job and not drinkOnly and run ~= job then
        br.waterJob, job = nil, nil
    end




    if run and run == job and LOS.Steps.holds(npc, br, cur) then return true end
    if br.waterAsked and now - br.waterAsked >= W.ASK_MS then br.waterAsked = nil end
    if not job then
        local thirst = npc:getStats():get(CharacterStat.THIRST)
        local asked = br.waterAsked ~= nil and not drinkOnly

        if asked and cur then
            ISTimedActionQueue.clear(npc)
            cur = nil
        end
        if asked then br.waterAsked = nil end
        local leaves = thirst >= VERY_THIRSTY and cur and cur.tag == "chase"
        if (cur and not leaves) or (now < (br.nextWaterCheck or 0) and not br.waterFrom) then return false end
        if not br.waterFrom then br.nextWaterCheck = now + CHECK_MS end
        local thirsty = LOS.Needs.isThirsty(npc) and not LOS.Needs.carries(npc, "water")
        -- mod change: a working tap within reach comes first, before bottles they
        -- carry, drinks stored in the base or any other water
        local tap
        if LOS.Needs.isThirsty(npc) and thirst < DYING then
            tap = W.nearTap(npc, math.max(reach(thirst), TAP_REACH), br.waterNoReach)
            rememberTap(npc, tap)
            if tap then thirsty = true end
        end
        if drinkOnly and not thirsty then return false end



        -- mod change: bottled water and other drinks in the base first, however thirsty
        -- (only when there's no working tap within reach)
        if thirsty and not tap and thirst < DYING and role == "companion" and LOS.Storage and LOS.Storage.inBase and LOS.Storage.inBase(npc:getX(), npc:getY())
                and LOS.Storage.resupplySource and LOS.Storage.resupplySource(npc, { water = 1 }) then
            -- QOL log (once a minute): a drink from the base, not the water source
            if now >= (br.qolDrinkSaid or 0) then
                br.qolDrinkSaid = now + 60000
                LOS.log("QOL WATER npc=%d thirsty (%.2f): takes a drink from the base instead of going to water", id, thirst)
            end
            return false
        end
        local bottles = W.fillable(npc)
        if #bottles == 0 then sayWhyNot(id, npc) end
        local rags = W.dirtyBandages(npc)
        local foul = W.spoiledBottles(npc)
        local wash = W.wantsWash(npc)
        if not thirsty and #bottles == 0 and #rags == 0 and #foul == 0 and not wash then
            br.waterFrom, br.waterDirty = nil, nil
            return false
        end
        local far = thirsty and reach(thirst) or FILL_RADIUS
        local from = br.waterFrom or 0
        local to = thirsty and nextBand(from, far) or FILL_RADIUS
        if asked and not thirsty then far, to = BANDS[#BANDS], BANDS[#BANDS] end
        local o, sq, stand, foul
        if tap then
            o, sq, stand, foul = tap.object, tap.square, tap.stand, false
            LOS.log("QOL WATER npc=%d thirsty (%.2f): drinks from the tap at %d,%d first", id, thirst, sq:getX(), sq:getY())
        else
            o, sq, stand, foul = W.findSource(npc:getX(), npc:getY(), math.floor(npc:getZ()), to, npc, from,
                thirsty and thirst >= DYING, br.waterNoReach)
        end


        if o and foul then
            br.waterDirty = br.waterDirty or { object = o, square = sq, stand = stand }
            o = nil
        end
        if not o then
            if to < far then
                br.waterFrom = to
                return false
            end
            local kept = br.waterDirty
            if not kept then
                br.waterFrom = nil
                br.nextWaterCheck = now + (thirst >= VERY_THIRSTY and SOON_MS or NOTHING_MS)
                return false
            end
            o, sq, stand, foul = kept.object, kept.square, kept.stand, true
        end
        br.waterFrom, br.waterDirty = nil, nil
        job = { kind = "water", asked = asked or nil, why = thirsty and "thirsty" or asked and "asked to fill up" or "bottles and washing", object = o, square = sq, stand = stand,
                drink = thirsty, dirty = foul, check = waterCheck, cleanup = waterEnd,
                steps = { { move = "use", obj = o, sq = sq, stand = stand, anyEnd = true, make = atWater,
                            what = foul and "dirty water" or "clean water" } } }
        br.waterJob = job
        job.id, job.br, job.now, job.ctx, job.role, job.drinkOnly = id, br, now, ctx, role, drinkOnly
        LOS.Steps.start(npc, br, job, now)
        if foul then
            LOS.log("WATER npc=%d dying of thirst (%.2f): heads for dirty water at %d,%d", id, thirst, sq:getX(), sq:getY())
            LOS.say(npc, DIRTY_SAY[ZombRand(#DIRTY_SAY) + 1])
        else
            LOS.log("WATER npc=%d heads for clean water at %d,%d (%s%d bottles to fill, %d dirty bandage(s) to wash%s)", id,
                sq:getX(), sq:getY(), thirsty and "thirsty; " or "", #bottles, #rags, wash and "; to wash up" or "")
            LOS.log("QOL WATER npc=%d picks %s at %d,%d (%s)", id, tostring(o.getObjectName and o:getObjectName() or "a water source"),
                sq:getX(), sq:getY(), sq:getRoom() ~= nil and "a tap indoors" or "outside: no tap indoors in reach")
        end
    end

    job.id, job.br, job.now, job.ctx, job.role, job.drinkOnly = id, br, now, ctx, role, drinkOnly
    return LOS.Steps.step(npc, br, role, now, ctx)
end

return W
