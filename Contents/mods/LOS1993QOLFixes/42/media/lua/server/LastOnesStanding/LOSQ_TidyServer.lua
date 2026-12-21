-- Better Chores - server-side handler for tidy zones, room names, room tidy priority,
-- tidy priority items and batch tidy.
require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Tidy"
require "LastOnesStanding/LOS_Orders"

local LOS = LastOnesStanding
local QRooms = LOS.QRooms
local Td = LOS.Tidy
local O = LOS.Orders
local MODULE = "LOSQ_Tidy"
local function sb(name)
    return not (SandboxVars and SandboxVars.LOS1993QOLFixes and SandboxVars.LOS1993QOLFixes[name] == false)
end
local function dbg()
    return (LOS.QTidy and LOS.QTidy.debug) or sb("EnableDebug")
end

-- Recursive search through a container and any nested containers (bags).
local function searchContainer(c, itemID, seen)
    if not c or not c.getItemById then return nil end
    seen = seen or {}
    if seen[c] then return nil end
    seen[c] = true
    local found = c:getItemById(itemID)
    if found then return found end
    local items = c.getItems and c:getItems()
    if items then
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if it and instanceof and instanceof(it, "InventoryContainer") then
                local inner = it.getItemContainer and it:getItemContainer()
                if inner then
                    found = searchContainer(inner, itemID, seen)
                    if found then return found end
                end
            end
        end
    end
    return nil
end

-- Search an IsoGridSquare's objects, containers and world items.
local function searchSquare(sq, itemID, seen)
    if not sq then return nil end
    seen = seen or {}
    for i = 0, sq:getObjects():size() - 1 do
        local o = sq:getObjects():get(i)
        if o then
            if o.getContainerCount then
                for ci = 0, o:getContainerCount() - 1 do
                    local found = searchContainer(o:getContainerByIndex(ci), itemID, seen)
                    if found then return found end
                end
            end
            if o.getContainer then
                local found = searchContainer(o:getContainer(), itemID, seen)
                if found then return found end
            end
        end
    end
    for i = 0, sq:getWorldObjects():size() - 1 do
        local wo = sq:getWorldObjects():get(i)
        local it = wo and wo.getItem and wo:getItem()
        if it and it:getID() == itemID then return it end
        if it and instanceof and instanceof(it, "InventoryContainer") then
            local inner = it.getItemContainer and it:getItemContainer()
            if inner then
                local found = searchContainer(inner, itemID, seen)
                if found then return found end
            end
        end
    end
    return nil
end

-- Search the containers of every vehicle on or near a square (trunks, seats,
-- glove boxes): a vehicle's parts are not objects on the square.
local function searchVehiclesNear(x, y, z, itemID, seen)
    local cell = getCell()
    if not (cell and x and y) then return nil end
    local done = {}
    for dx = -3, 3 do
        for dy = -3, 3 do
            local sq = cell:getGridSquare(x + dx, y + dy, z or 0)
            local v = sq and sq.getVehicleContainer and sq:getVehicleContainer()
            if v and not done[v] and v.getPartCount then
                done[v] = true
                for pi = 0, v:getPartCount() - 1 do
                    local part = v:getPartByIndex(pi)
                    local c = part and part:getItemContainer()
                    if c then
                        local found = searchContainer(c, itemID, seen)
                        if found then return found end
                    end
                end
            end
        end
    end
    return nil
end

local function findItem(player, args, itemID)
    local item = nil

    -- 1. Sending player's inventory (recursive).
    if player and player.getInventory then
        pcall(function() item = player:getInventory():getItemWithID(itemID) end)
    end

    -- 2. Provided square (and a small radius around it for timing).
    if not item and args.x ~= nil then
        local sq = getCell():getGridSquare(args.x, args.y, args.z)
        if sq then item = searchSquare(sq, itemID, {}) end
        -- Adjacent squares as a fallback for late sync / movement.
        if not item and sq then
            for dx = -1, 1 do
                for dy = -1, 1 do
                    if not (dx == 0 and dy == 0) then
                        local nsq = getCell():getGridSquare(args.x + dx, args.y + dy, args.z)
                        if nsq then
                            item = searchSquare(nsq, itemID, {})
                            if item then break end
                        end
                    end
                end
                if item then break end
            end
        end
    end

    -- 3. Player's current square.
    if not item and player and player.getCurrentSquare then
        local sq = player:getCurrentSquare()
        if sq then item = searchSquare(sq, itemID, {}) end
    end

    -- 3b. Vehicles at the sent square, then near the player.
    if not item and args.x ~= nil then
        item = searchVehiclesNear(args.x, args.y, args.z, itemID, {})
    end
    if not item and player and player.getX then
        item = searchVehiclesNear(math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ()), itemID, {})
    end

    -- 4. Last resort: scan all online players' inventories (MP timing).
    if not item then
        local players = getOnlinePlayers and getOnlinePlayers()
        if players then
            for i = 0, players:size() - 1 do
                local pl = players:get(i)
                if pl and pl.getInventory then
                    local found = nil
                    pcall(function() found = pl:getInventory():getItemWithID(itemID) end)
                    if found then item = found; break end
                end
            end
        end
    end

    return item
end

local function sendRoomsData(player)
    local data = Td.roomData()
    sendServerCommand(MODULE, "RoomsData", data)
    if player then sendServerCommand(player, MODULE, "RoomsData", data) end
end

local function onClientCommand(module, command, player, args)
    if module ~= MODULE then return end
    args = args or {}
    if command == "RequestRooms" then
        if player then sendServerCommand(player, MODULE, "RoomsData", Td.roomData()) end
    elseif command == "RenameRoom" then
        local key = args.key
        if type(key) ~= "string" or key == "" then return end
        local name = tostring(args.name or "")
        name = string.match(name, "^%s*(.-)%s*$") or ""
        if #name > 32 then name = string.sub(name, 1, 32) end
        Td.setRoomName(key, name)
        print("[LOSQ] room renamed: " .. key .. " -> '" .. name .. "'")
        sendRoomsData(player)
    elseif command == "SetRoomPriority" then
        local key = args.key
        if type(key) ~= "string" or key == "" then return end
        local raw = args.level
        local level = QRooms.normalizeLevel(raw)
        if raw ~= nil and raw ~= false and raw ~= "" and not level then return end
        Td.setRoomPriority(key, level)
        local label = args.label and tostring(args.label) or tostring(key)
        local text = level and QRooms.levelText(level) or "None"
        print("[LOSQ] room tidy priority: " .. label .. " (" .. key .. ") -> " .. tostring(level or "none"))
        sendRoomsData(player)
        if player then sendServerCommand(player, MODULE, "RoomPrioritySet", { name = label, text = text }) end
    elseif command == "ToggleZone" then
        local room = args.room
        if not room then return end
        local on = not (Td.zones and Td.zones[room])
        Td.toggleZone(room, on)
        local nz = 0
        for _ in pairs(Td.zones or {}) do nz = nz + 1 end
        local label = Td.roomName(room, args.name) or tostring(room)
        print("[LOSQ] tidy zone toggled: " .. label .. " (" .. tostring(room) .. ") -> " .. tostring(on) .. " (total zones: " .. nz .. ")")
        if player then sendServerCommand(player, MODULE, "ZoneToggled", { room = room, label = label, on = on }) end
    elseif command == "TogglePriority" or command == "ToggleProtect" then
        local protect = command == "ToggleProtect"
        local flag = protect and "LOS_Protect" or "LOS_Priority"
        local label = protect and "tidy protection" or "tidy priority"
        local itemID = args.itemID
        if not itemID then
            print("[LOSQ] " .. label .. ": missing itemID")
            return
        end
        local wantOn = args.on == true
        local item = findItem(player, args, itemID)
        if not item then
            print("[LOSQ] " .. label .. ": item " .. tostring(itemID) .. " not found (square=" .. tostring(args.x) .. "," .. tostring(args.y) .. "," .. tostring(args.z) .. ")")
            return
        end
        local m = item:getModData()
        if wantOn then m[flag] = true else m[flag] = nil end
        if item.transmitModData then pcall(item.transmitModData, item) end
        sendServerCommand(player, MODULE, protect and "ProtectToggled" or "PriorityToggled", { itemID = itemID, on = wantOn, fullType = item:getFullType() })
        print("[LOSQ] " .. label .. " " .. (wantOn and "set" or "removed") .. " on " .. tostring(item:getFullType()))
    elseif command == "BatchTidy" then
        -- Tell all companions to put things away, respecting workday rules.
        local pf = O.playerFaction()
        local members = pf and pf.members or {}
        local n = 0
        local skippedDead = 0
        local skippedNoRec = 0
        local skippedNoNpc = 0
        local tooTiredCount = 0
        local refusedCount = 0
        if dbg() then LOS.log("TIDY DEBUG batch tidy: %d member(s) in faction", #members) end
        for _, id in ipairs(members) do
            local rec = LOS.Records and LOS.Records.get(id)
            local npc = LOS.Bodies and LOS.Bodies.byId[id]
            if not rec then
                skippedNoRec = skippedNoRec + 1
                if dbg() then LOS.log("TIDY DEBUG batch tidy npc=%d: no record", id) end
            elseif not npc then
                skippedNoNpc = skippedNoNpc + 1
                if dbg() then LOS.log("TIDY DEBUG batch tidy npc=%d: no body", id) end
            elseif npc:isDead() then
                skippedDead = skippedDead + 1
                if dbg() then LOS.log("TIDY DEBUG batch tidy npc=%d: dead", id) end
            else
                -- Respect workday: skip exhausted survivors.
                local br = LOS.Brain and LOS.Brain.get(id)
                local tooTired = LOS.Sleep and LOS.Sleep.tooTired and LOS.Sleep.tooTired(id)
                if tooTired then
                    tooTiredCount = tooTiredCount + 1
                    print("[LOSQ] batch tidy: npc=" .. tostring(id) .. " skipped (too tired)")
                    if dbg() then LOS.log("TIDY DEBUG batch tidy npc=%d: too tired (brain=%s)", id, tostring(br ~= nil)) end
                else
                    local ok, refused = O.give(id, "tidy")
                    if ok then
                        n = n + 1
                        print("[LOSQ] batch tidy: npc=" .. tostring(id) .. " set to tidy")
                        if dbg() then LOS.log("TIDY DEBUG batch tidy npc=%d: set to tidy", id) end
                    else
                        refusedCount = refusedCount + 1
                        print("[LOSQ] batch tidy: npc=" .. tostring(id) .. " not taken (" .. tostring(refused) .. ")")
                        if dbg() then LOS.log("TIDY DEBUG batch tidy npc=%d: refused (%s)", id, tostring(refused)) end
                    end
                end
            end
        end
        print("[LOSQ] batch tidy: " .. n .. " of " .. #members .. " companions set to tidy")
        if dbg() then
            LOS.log("TIDY DEBUG batch tidy outcome: set=%d refused=%d tooTired=%d dead=%d noRec=%d noBody=%d total=%d",
                n, refusedCount, tooTiredCount, skippedDead, skippedNoRec, skippedNoNpc, #members)
        end
        sendServerCommand(player, MODULE, "BatchTidyDone", { count = n, total = #members })
    end
end

Events.OnClientCommand.Add(onClientCommand)

print("[LOSQ] tidy server loaded")
return Td
