









require "TimedActions/ISBarricadeAction"
require "LastOnesStanding/LOS_Skills"
require "Entity/TimedActions/ISHandcraftAction"
require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Scavenge"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Loot"

local LOS = LastOnesStanding
local Bc = {}
LOS.Barricade = Bc






LOSBoardUp = ISBarricadeAction:derive("LOSBoardUp")

function LOSBoardUp:isValid()
    local wnd, chr = self.item, self.character
    if not instanceof(wnd, "BarricadeAble") or wnd:getObjectIndex() == -1 then return false end
    local b = wnd:getBarricadeForCharacter(chr)
    if b and not b:canAddPlank() then return false end
    if not chr:hasEquippedTag(ItemTag.HAMMER) or not chr:hasEquipped("Plank") then return false end
    return chr:getInventory():getItemCount("Base.Nails", true) >= 2
end


function LOSBoardUp:complete()
    return ISBarricadeAction.complete(self)
end

function LOSBoardUp:perform()
    local xpBefore = self.character:getXp():getXP(Perks.Woodwork)
    ISBarricadeAction.perform(self)

    if self.character:getXp():getXP(Perks.Woodwork) <= xpBefore then LOS.Skills.gain(self.character, "Woodwork", 3) end
    local b = self.item:getBarricadeForCharacter(self.character)
    local sq = self.item:getSquare()
    LOS.log("BOARD npc=%s nailed a plank on the window at %d,%d (%d now)", tostring(LOS.idOf(self.character)),
        sq and sq:getX() or 0, sq and sq:getY() or 0, b and b:getNumPlanks() or 0)
end

function LOSBoardUp:new(character, window)
    return ISBarricadeAction.new(self, character, window, false, false)
end

local TARGET_PLANKS = 2
local CARRY_PLANKS = 4
local IDLE_MS = 120000
local WINDOWS_MS = 300000

local function hasTag(it, tag)
    return tag ~= nil and it:hasTag(tag) and not it:isBroken()
end
local function isHammer(it) return hasTag(it, ItemTag.HAMMER) end
local function isPlank(it) return it:getFullType() == "Base.Plank" end
local function isNails(it) return it:getFullType() == "Base.Nails" end
Bc.isHammer = isHammer

local function find(container, pred, depth)
    local items = container:getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if pred(it) then return it end
        if (depth or 0) < 2 and instanceof(it, "InventoryContainer") then
            local inner = find(it:getItemContainer(), pred, (depth or 0) + 1)
            if inner then return inner end
        end
    end
    return nil
end

local function count(container, pred)
    local n = 0
    local items = container:getItems()
    for i = 0, items:size() - 1 do
        if pred(items:get(i)) then n = n + 1 end
    end
    return n
end


local function take(container, pred, n)
    local out = {}
    local items = container:getItems()
    for i = 0, items:size() - 1 do
        if #out >= n then break end
        local it = items:get(i)
        if pred(it) then table.insert(out, it) end
    end
    return out
end


local function isBoardable(o)
    if instanceof(o, "IsoWindow") then return true end
    if instanceof(o, "IsoWindowFrame") then return o:isBarricadeAllowed() end
    if instanceof(o, "IsoThumpable") then return o:isWindow() and o:isBarricadeAllowed() end
    return false
end

local function inBuilding(sq, building)
    local b = sq and sq:getBuilding()
    return b ~= nil and (b == building or b:getDef() == building:getDef())
end


local function insideBarricade(e)
    if e.indoor == e.window:getSquare() then return e.window:getBarricadeOnSameSquare() end
    return e.window:getBarricadeOnOppositeSquare()
end

local function needsBoards(e)
    if e.window:getObjectIndex() < 0 then return false end
    local b = insideBarricade(e)
    if not b then return true end
    return b:canAddPlank() and b:getNumPlanks() < TARGET_PLANKS
end






local function windowsOf(building)
    local out, seen = {}, {}
    local cell = getCell()
    local rooms = building:getDef():getRooms()
    local stats = { rooms = 0, squares = 0, windows = 0, outside = 0 }
    local order = {}
    for r = 0, rooms:size() - 1 do
        local room = rooms:get(r)
        local z = room:getZ()
        table.insert(order, { room = room, z = z, rank = (z == 0 and -1000 or z) * 10000 + r })
    end
    table.sort(order, function(a, c) return a.rank < c.rank end)
    for _, e in ipairs(order) do
        local room, z = e.room, e.z
        stats.rooms = stats.rooms + 1

        for x = room:getX(), room:getX2() do
            for y = room:getY(), room:getY2() do
                local sq = cell:getGridSquare(x, y, z)
                local objs = sq and sq:getObjects()
                if sq then stats.squares = stats.squares + 1 end
                for i = 0, (objs and objs:size() or 0) - 1 do
                    local o = objs:get(i)
                    if isBoardable(o) then
                        local k = x .. "," .. y .. "," .. z .. (o:getNorth() and "N" or "W")
                        if not seen[k] then
                            seen[k] = true
                            stats.windows = stats.windows + 1
                            local other = cell:getGridSquare(x - (o:getNorth() and 0 or 1), y - (o:getNorth() and 1 or 0), z)
                            local indoor = (inBuilding(sq, building) and sq) or (inBuilding(other, building) and other) or nil
                            if indoor then
                                table.insert(out, { window = o, indoor = indoor, z = z })
                            else
                                stats.outside = stats.outside + 1
                            end
                        end
                    end
                end
            end
        end
    end
    return out, stats
end


local function sooner(e, d, best, bestD)
    if not best then return true end
    local low, bestLow = e.z == 0, best.z == 0
    if low ~= bestLow then return low end
    return d < bestD
end

Bc.windowsOf, Bc.insideBarricade, Bc.isBoardable = windowsOf, insideBarricade, isBoardable


local OPEN_BOX = "OpenBox100"
local function isNailsBox(it) return it:getFullType() == "Base.NailsBox" end
local NO_REACH_MS = 300000
local AFTER_FAIL_MS = 15000
local function containerKey(c)
    local obj = c:getParent()
    local sq = obj and obj:getSquare()
    return sq and string.format("%d,%d,%d", sq:getX(), sq:getY(), sq:getZ()) or nil
end

local boardTry



local function onTakeRefused(br, id, c)
    return function(_, why)
        local k = containerKey(c)
        br.boardNoReach = br.boardNoReach or {}
        if k then br.boardNoReach[k] = getTimestampMs() + NO_REACH_MS end
        br.boardIdleUntil = getTimestampMs() + AFTER_FAIL_MS
        LOS.log("BOARD npc=%d couldn't take the boarding things (%s): that container is left for %d min", id, tostring(why),
            math.floor(NO_REACH_MS / 60000))
    end
end

local function idle(id, npc, br, now, line)
    br.boardIdleUntil = now + IDLE_MS
    if line and br.boardSaid ~= line then
        br.boardSaid = line
        LOS.say(npc, line)
        LOS.log("BOARD npc=%d waits: %s", id, line)
    end
    return false
end

local function toMainInventory(npc, it)
    local c = it:getContainer()
    if c and c ~= npc:getInventory() then
        c:Remove(it)
        npc:getInventory():AddItem(it)
    end
end




function Bc.need()
    local _, _, ssq = LOS.Storage.anchor()
    local building = ssq and ssq:getBuilding()
    if not building then return 0, 0 end
    local all, open = 0, 0
    for _, e in ipairs(windowsOf(building)) do
        all = all + 1
        if needsBoards(e) then open = open + 1 end
    end
    return all > 0 and open / all or 0, open
end



local function materialsIt(run, step, npc)
    local id, br, job = run.id, run.br, run.plan
    local still = {}
    for _, it in ipairs(job.picks) do
        if job.container:contains(it) then
            if job.home then LOS.Stock.mark(it, nil) end
            table.insert(still, it)
        end
    end
    if #still == 0 then return nil, "what it went for is gone" end
    run.ctx.setState(br, run.role, run.now, "board", string.format("(taking %d things for boarding up)", #still))



    return LOSLoot:new(npc, job.object, job.container, still, { handy = true,
        onRefused = onTakeRefused(br, id, job.container) })
end

local function windowIt(run, step, npc)
    return Bc.boardAction(run.id, npc, run.br, run.role, run.now, run.ctx, boardTry(run.id, run.br, run.plan))
end


local function boardEnd(run, npc, how, why)
    local br, id, now, job = run.br, run.id, run.now, run.plan
    if br.boardJob == job then br.boardJob = nil end
    if how ~= "failed" or not run.failedWalk then return end
    if job.kind == "board" and br.boardPick and br.boardSkip then br.boardSkip[br.boardPick] = true end
    if job.kind == "materials" then
        local k = containerKey(job.container)
        if k then
            br.boardNoReach = br.boardNoReach or {}
            br.boardNoReach[k] = now + NO_REACH_MS
        end
    end
    br.boardIdleUntil = now + AFTER_FAIL_MS
    if job.home then
        LOS.log("BOARD npc=%d couldn't get %s; %s", id, job.kind == "board" and "to the window" or "to the house's things",
            job.kind == "board" and "that window is left" or "that container is left for five minutes")
    else
        LOS.log("BOARD npc=%d couldn't get %s", id, job.kind == "board" and "to the window" or "to the storage")
    end
end

local function runBoard(id, npc, br, role, now, ctx, run)
    run.id, run.br, run.role, run.now, run.ctx = id, br, role, now, ctx
    return LOS.Steps.step(npc, br, role, now, ctx)
end

local function startBoard(id, npc, br, role, now, ctx, job)
    local what = job.kind == "board" and "to a window" or (job.home and "to the house's things" or "to the storage")
    local run = { kind = "board", why = job.home and "its group's house" or "the base", plan = job, cleanup = boardEnd,
                  steps = { { move = "use", sq = job.stand, stand = job.stand, make = job.kind == "board" and windowIt or materialsIt,
                              what = what } } }
    LOS.Steps.start(npc, br, run, now)
    return runBoard(id, npc, br, role, now, ctx, run)
end



local function boardUnderWay(id, npc, br, role, now, ctx)
    local run = LOS.Steps.current(br, "board")
    if run and run.plan ~= br.boardJob then
        LOS.Steps.finish(npc, br, run, "dropped", "the boarding job was let go")
        run = nil
    end
    if not run then
        br.boardJob = nil
        return nil
    end
    local busy = runBoard(id, npc, br, role, now, ctx, run)
    if not busy and run.ended == "done" and not br.steps then return nil end
    return busy
end

function Bc.step(id, npc, br, rec, role, cur, now, ctx)
    if cur and (cur.tag == "board" or cur.Type == "LOSBoardUp" or cur.Type == "LOSLoot" or cur.Type == "ISHandcraftAction") then return true end
    if cur then return false end

    if br.boxNailsBefore then
        local before = br.boxNailsBefore
        br.boxNailsBefore = nil
        local n = npc:getInventory():getItemCount("Base.Nails", true)
        if n > before then
            LOS.log("BOARD npc=%d opened a box of nails with the game's recipe: %d nails now", id, n)
        else
            br.boxFailed = true
            LOS.log("BOARD npc=%d opened a box of nails with the game's recipe and got none; it won't try that again", id)
        end
    end
    if now < (br.boardIdleUntil or 0) then return false end
    local sobj, sc, ssq = LOS.Storage.anchor()
    if not sobj then
        return idle(id, npc, br, now, LOS.Storage.get() and "The storage is too far from here."
            or "We've got no storage to work from.")
    end
    local building = ssq:getBuilding()
    if not building then return idle(id, npc, br, now, "The storage isn't inside a building.") end

    if not br.boardWindows or now >= (br.boardWindowsAt or 0) then
        local stats
        br.boardWindows, stats = windowsOf(building)
        br.boardWindowsAt = now + WINDOWS_MS
        br.boardSkip = {}
        LOS.log("BOARD npc=%d: %d windows in the storage's building, every floor (%d rooms, %d squares looked at, %d windows seen, %d of them not this building's)",
            id, #br.boardWindows, stats.rooms, stats.squares, stats.windows, stats.outside)
    end
    if #br.boardWindows == 0 then return idle(id, npc, br, now, "There are no windows here to board up.") end

    local busy = boardUnderWay(id, npc, br, role, now, ctx)
    if busy ~= nil then return busy end
    local job
    do

        local wnd, stand, bestD, short = nil, nil, nil, 0
        for i, e in ipairs(br.boardWindows) do
            if needsBoards(e) then
                short = short + 1
                if not br.boardSkip[i] and e.indoor:isFree(false) then
                    local d = IsoUtils.DistanceTo(npc:getX(), npc:getY(), e.indoor:getX() + 0.5, e.indoor:getY() + 0.5)
                    if sooner(e, d, wnd, bestD) then wnd, stand, bestD, br.boardPick = e, e.indoor, d, i end
                end
            end
        end
        if not wnd then
            if short > 0 then
                LOS.log("BOARD npc=%d: %d windows short of boards, none it can get to", id, short)
                return idle(id, npc, br, now, "I can't get to the windows that need boards.")
            end
            return idle(id, npc, br, now, "The windows are boarded up.")
        end

        local inv = npc:getInventory()
        local hammer = find(inv, isHammer, 0)


        local planks, nails = count(inv, isPlank), inv:getItemCount("Base.Nails", true)
        local box = hammer and planks >= 1 and nails < 2 and not br.boxFailed and find(inv, isNailsBox, 0) or nil
        local recipe = box and getScriptManager():getCraftRecipe(OPEN_BOX) or nil
        if recipe then
            if box:getContainer() ~= inv then toMainInventory(npc, box) end
            local containers = ArrayList.new()
            containers:add(inv)
            br.boxNailsBefore = nails
            ctx.setState(br, role, now, "board", "(opening a box of nails)")
            ISTimedActionQueue.add(LOS.handcraft(npc, recipe, containers))
            LOS.log("BOARD npc=%d opens a box of nails (the game's recipe %s)", id, OPEN_BOX)
            return true
        end
        if hammer and planks >= 1 and nails >= 2 then
            job = { kind = "board", window = wnd, stand = stand }
        else





            local missing = (not hammer and isHammer) or (planks < 1 and isPlank) or isNails

            br.boardNoReach = br.boardNoReach or {}
            local skip = br.boardNoReach
            local src, unreached, boxed = nil, false, false
            -- mod change: if the player said to use what's around the base, look in every container in it
            local boxes = LOS.Storage.containers()
            if LOS.MatAsk and LOS.MatAsk.useBase("barricade") then
                local all, seen = {}, {}
                for _, e in ipairs(boxes) do seen[e.c] = true; table.insert(all, e) end
                for _, e in ipairs(LOS.MatAsk.baseContainers()) do
                    if not seen[e.c] then table.insert(all, e) end
                end
                boxes = all
            end
            for pass = 1, 2 do
                local want = missing
                if pass == 2 then want = (missing == isNails and not br.boxFailed) and isNailsBox or nil end
                for _, e in ipairs(want and boxes or {}) do
                    local k = containerKey(e.c)
                    if find(e.c, want, 0) then
                        if k and skip[k] and now < skip[k] then
                            unreached = true
                        else
                            src, boxed = e, pass == 2
                            break
                        end
                    end
                end
                if src then break end
            end
            if not src and unreached then
                return idle(id, npc, br, now, "I can't get to what I need to board up the windows.")
            end
            if not src then

                local wk = (missing == isHammer and "hammer") or (missing == isPlank and "plank") or "nails"
                local wl = (wk == "hammer" and "a hammer") or (wk == "plank" and "planks") or "nails"
                -- mod change: tell the player what the job needs and ask, instead of leaving at once
                local sent
                if LOS.MatAsk then sent = LOS.MatAsk.ask(id, npc, wk, wl, "barricade", { "a hammer", "a plank", "2 nails" })
                else sent = LOS.need(id, npc, wk, wl) end
                if sent then return false end
                return idle(id, npc, br, now, (missing == isHammer and "I need a hammer to board up the windows.")
                    or (missing == isPlank and "We're out of planks.") or "We're out of nails.")
            end
            sobj, sc, ssq = src.obj, src.c, src.sq
            local picks = {}
            if not hammer then
                local h = find(sc, isHammer, 0)
                if h then table.insert(picks, h) end
            end
            if planks < 1 then
                local got = take(sc, isPlank, CARRY_PLANKS)
                for _, it in ipairs(got) do table.insert(picks, it) end
                planks = math.max(1, #got)
            end
            if boxed then
                local b = find(sc, isNailsBox, 0)
                if b then table.insert(picks, b) end
            elseif nails < 2 * planks then
                local got = take(sc, isNails, 2 * planks - nails)
                for _, it in ipairs(got) do table.insert(picks, it) end
            end
            if #picks == 0 then return idle(id, npc, br, now, nil) end
            job = { kind = "materials", object = sobj, container = sc, picks = picks,
                    stand = LOS.Scavenge.standingSquare(npc, ssq) }
            if not job.stand then return idle(id, npc, br, now, nil) end
        end
        br.boardJob, br.boardSaid = job, nil
        LOS.log("BOARD npc=%d %s", id, job.kind == "board"
            and string.format("boards up the window at %d,%d", wnd.window:getSquare():getX(), wnd.window:getSquare():getY())
            or string.format("fetches %d things from the storage", #job.picks))
    end

    return startBoard(id, npc, br, role, now, ctx, job)
end




local BOARD_TRIES = 2
local function planksOn(e)
    local b = insideBarricade(e)
    return b and b:getNumPlanks() or 0
end
boardTry = function(id, br, job)
    local i = br.boardPick
    if not (job and job.kind == "board" and i and br.boardSkip) then return job end
    local n = planksOn(job.window)
    local t = br.boardTries
    if not (t and t.i == i and t.planks == n) then t = { i = i, planks = n, n = 0 } end
    t.n = t.n + 1
    br.boardTries = t
    if t.n > BOARD_TRIES then
        br.boardSkip[i], br.boardTries = true, nil
        LOS.log("BOARD npc=%d tried %d times at the window at %d,%d with no plank more on it: that window is left", id, BOARD_TRIES,
            job.window.window:getSquare():getX(), job.window.window:getSquare():getY())
        return nil
    end
    return job
end



function Bc.boardAt(id, npc, br, role, now, ctx, job)
    local a = Bc.boardAction(id, npc, br, role, now, ctx, job)
    if not a then return false end
    ISTimedActionQueue.add(a)
    return true
end


function Bc.boardAction(id, npc, br, role, now, ctx, job)
    if not job then return nil, "that window is passed over" end
    if not needsBoards(job.window) then return nil, "the window is boarded already" end
    local inv = npc:getInventory()
    local hammer, plank = find(inv, isHammer, 0), find(inv, isPlank, 0)

    if not (hammer and plank) or inv:getItemCount("Base.Nails", true) < 2 then return nil, "short of a hammer, a plank or nails" end
    local w = npc:getPrimaryHandItem()
    if w and w ~= hammer and LOS.Wood and not LOS.Wood.isTool(w) then br.toolPrevWeapon = w end
    toMainInventory(npc, hammer)
    toMainInventory(npc, plank)

    local nails = {}
    local function collect(container, depth)
        local items = container:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if #nails < 2 and isNails(it) then table.insert(nails, it) end
            if depth < 2 and instanceof(it, "InventoryContainer") then collect(it:getItemContainer(), depth + 1) end
        end
    end
    collect(inv, 0)
    for _, n in ipairs(nails) do toMainInventory(npc, n) end
    npc:setPrimaryHandItem(hammer)
    npc:setSecondaryHandItem(plank)
    npc:resetEquippedHandsModels()
    ctx.setState(br, role, now, "board", "(boarding up a window)")
    return LOSBoardUp:new(npc, job.window.window)
end




















local function houseFind(list, pred, skip, now)
    for _, e in ipairs(list) do
        local k = skip and containerKey(e.c)
        if not (k and skip[k] and now < skip[k]) then
            local it = find(e.c, pred, 0)
            if it then return e.c, it end
        end
    end
    return nil
end

local function quiet(br, now, id, why)
    br.boardIdleUntil = now + IDLE_MS
    if br.boardSaid ~= why then
        br.boardSaid = why
        LOS.log("BOARD npc=%d (its group's house) waits: %s", id, why)
    end
    return false
end


function Bc.homeStep(id, npc, br, rec, role, cur, now, ctx, owner, key)
    if cur and (cur.tag == "board" or cur.Type == "LOSBoardUp" or cur.Type == "LOSLoot" or cur.Type == "ISHandcraftAction") then
        return true
    end
    if cur then return false end

    if br.boxNailsBefore then
        local before = br.boxNailsBefore
        br.boxNailsBefore = nil
        local n = npc:getInventory():getItemCount("Base.Nails", true)
        if n > before then
            LOS.log("BOARD npc=%d opened a box of nails with the game's recipe: %d nails now", id, n)
        else
            br.boxFailed = true
            LOS.log("BOARD npc=%d opened a box of nails with the game's recipe and got none; it won't try that again", id)
        end
    end
    if now < (br.boardIdleUntil or 0) then return false end
    local home = owner.home
    local hsq = getCell():getGridSquare(home.x, home.y, home.z or 0)
    local building = hsq and hsq:getBuilding()
    if not building then return quiet(br, now, id, "its home is not in a building") end
    if not br.boardWindows or br.boardHome ~= key or now >= (br.boardWindowsAt or 0) then
        br.boardWindows = windowsOf(building)
        br.boardHome, br.boardWindowsAt, br.boardSkip = key, now + WINDOWS_MS, {}
    end

    local busy = boardUnderWay(id, npc, br, role, now, ctx)
    if busy ~= nil then return busy end
    local job
    do
        local wnd, bestD = nil, nil
        for i, e in ipairs(br.boardWindows) do
            if needsBoards(e) and not br.boardSkip[i] and e.indoor:isFree(false) then
                local d = IsoUtils.DistanceTo(npc:getX(), npc:getY(), e.indoor:getX() + 0.5, e.indoor:getY() + 0.5)
                if sooner(e, d, wnd, bestD) then wnd, bestD, br.boardPick = e, d, i end
            end
        end
        if not wnd then return quiet(br, now, id, "its house's windows are boarded") end
        local inv = npc:getInventory()
        local hammer, planks = find(inv, isHammer, 0), count(inv, isPlank)
        local nails = inv:getItemCount("Base.Nails", true)
        if hammer and planks >= 1 and nails >= 2 then

            LOS.groupWant("hammer", nil, false, owner)
            LOS.groupWant("plank", nil, false, owner)
            LOS.groupWant("nails", nil, false, owner)
            job = { kind = "board", window = wnd, stand = wnd.indoor }
        else

            local box = nails < 2 and not br.boxFailed and find(inv, isNailsBox, 0) or nil
            local recipe = box and getScriptManager():getCraftRecipe(OPEN_BOX) or nil
            if recipe then
                if box:getContainer() ~= inv then toMainInventory(npc, box) end
                local containers = ArrayList.new()
                containers:add(inv)
                br.boxNailsBefore = nails
                ctx.setState(br, role, now, "board", "(opening a box of nails)")
                ISTimedActionQueue.add(LOS.handcraft(npc, recipe, containers))
                LOS.log("BOARD npc=%d opens a box of nails (the game's recipe %s)", id, OPEN_BOX)
                return true
            end

            local list = LOS.Stock.homeContainers(owner, key)
            if not list then return quiet(br, now, id, "its house is not all loaded") end
            br.boardNoReach = br.boardNoReach or {}
            local skip = br.boardNoReach
            local from, picks = nil, {}
            if not hammer then
                local c, h = houseFind(list, isHammer, skip, now)
                if not c then
                    LOS.groupWant("hammer", "a hammer", true, owner)
                    return quiet(br, now, id, "no hammer in its house")
                end
                LOS.groupWant("hammer", nil, false, owner)
                from, picks = c, { h }
            elseif planks < 1 then
                local c = houseFind(list, isPlank, skip, now)
                if not c then
                    LOS.groupWant("plank", "planks", true, owner)
                    return quiet(br, now, id, "no planks in its house")
                end
                LOS.groupWant("plank", nil, false, owner)
                from, picks = c, take(c, isPlank, CARRY_PLANKS)
            else
                local c = houseFind(list, isNails, skip, now)
                if c then
                    from, picks = c, take(c, isNails, 2 * planks)
                elseif not br.boxFailed then
                    local cb, b = houseFind(list, isNailsBox, skip, now)
                    if not cb then
                        LOS.groupWant("nails", "nails", true, owner)
                        return quiet(br, now, id, "no nails in its house")
                    end
                    from, picks = cb, { b }
                else
                    return quiet(br, now, id, "only boxed nails in its house, and the box would not open for it")
                end
            end
            local obj = from:getParent()
            local stand = obj and obj:getSquare() and LOS.Scavenge.standingSquare(npc, obj:getSquare())
            if not stand then return quiet(br, now, id, "it can't get to the container") end
            job = { kind = "materials", object = obj, container = from, picks = picks, stand = stand }
        end
        job.home = key
        br.boardJob, br.boardSaid = job, nil
        LOS.log("BOARD npc=%d (its group's house %s) %s", id, key, job.kind == "board"
            and string.format("boards up the window at %d,%d", wnd.window:getSquare():getX(), wnd.window:getSquare():getY())
            or string.format("fetches %d things from the house", #job.picks))
    end

    return startBoard(id, npc, br, role, now, ctx, job)
end


LOS.timedAction(LOSBoardUp, "LOSBoardUp")



function Bc.progress(br)
    local list = br.boardWindows
    if not list then return nil end
    local left = 0
    for _, e in ipairs(list) do
        if needsBoards(e) then left = left + 1 end
    end
    local said, short = br.boardSaid and tostring(br.boardSaid) or "", nil
    if string.find(said, "no hammer", 1, true) then short = "a hammer"
    elseif string.find(said, "no planks", 1, true) then short = "planks"
    elseif string.find(said, "nails", 1, true) then short = "nails" end
    return left, #list, short
end

return Bc
