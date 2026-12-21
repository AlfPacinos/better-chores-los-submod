-- Better Chores - context menus for tidy priority items and tidy zones.
require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Talk"
require "LastOnesStanding/LOSQ_Rooms"

local LOS = LastOnesStanding
local QRooms = LOS.QRooms

local function itemArgs(item, wantOn)
    local c = item:getContainer()
    local parent = c and c.getParent and c:getParent()
    local sq = nil
    -- In a bag: climb to the container that holds the bag (a box, a vehicle
    -- part or the floor), so the server looks in the right place.
    local depth = 0
    while c and not parent and depth < 4 do
        local bag = c.getContainingItem and c:getContainingItem()
        if not bag then break end
        local wi = bag.getWorldItem and bag:getWorldItem()
        if wi and wi.getSquare then sq = wi:getSquare(); break end
        c = bag:getContainer()
        parent = c and c.getParent and c:getParent()
        depth = depth + 1
    end
    if parent then
        if parent.getSquare then sq = parent:getSquare() end
        if not sq and parent.getCurrentSquare then sq = parent:getCurrentSquare() end
        if not sq and parent.getX and parent.getY and parent.getZ then
            sq = getCell():getGridSquare(parent:getX(), parent:getY(), parent:getZ())
        end
    end
    local args = { itemID = item:getID(), on = wantOn }
    if sq then args.x = sq:getX(); args.y = sq:getY(); args.z = sq:getZ() end
    return args
end

-- Player-marked items: priority items are hauled before food, protected items are never moved.
local function onInventoryMenu(playerNum, context, items)
    local player = getSpecificPlayer(playerNum)
    if not player or player:isDead() then return end
    local actual = ISInventoryPane.getActualItems(items)
    for _, it in ipairs(actual) do
        local md = it:getModData()
        local on = md.LOS_Priority == true
        local label = on and "Unmark as tidy priority" or "Mark as tidy priority"
        context:addOption(label, it, function(item)
            local wantOn = not (item:getModData().LOS_Priority == true)
            print("[LOSQ] requesting tidy priority " .. (wantOn and "set" or "removed") .. " on " .. tostring(item:getFullType()))
            sendClientCommand("LOSQ_Tidy", "TogglePriority", itemArgs(item, wantOn))
        end)
        local protected = md.LOS_Protect == true
        context:addOption(protected and "Remove tidy protection" or "Protect from tidy", it, function(item)
            local wantOn = not (item:getModData().LOS_Protect == true)
            print("[LOSQ] requesting tidy protection " .. (wantOn and "set" or "removed") .. " on " .. tostring(item:getFullType()))
            sendClientCommand("LOSQ_Tidy", "ToggleProtect", itemArgs(item, wantOn))
        end)
    end
end
Events.OnFillInventoryObjectContextMenu.Add(LOS.handler("TidyMenu.onInventoryMenu", onInventoryMenu))

-- Tidy zones: right-click any world object to toggle its room as a tidy zone.
local function roomOf(worldObjects)
    local sq = nil
    for _, o in ipairs(worldObjects or {}) do
        if o and o.getSquare then sq = o:getSquare(); if sq then break end end
    end
    if not sq then
        local p = getSpecificPlayer(0)
        sq = p and p:getCurrentSquare()
    end
    if not sq then return nil end
    local room = sq.getRoom and sq:getRoom()
    if not room then return nil end
    local raw = room.getName and room:getName() or nil
    local key = QRooms.roomKeyOfSquare(sq)
    return raw, key
end

local function onWorldMenu(playerNum, context, worldObjects, test)
    if test then return end
    local player = getSpecificPlayer(playerNum)
    if not player or player:isDead() then return end
    if (QRooms.version or 0) == 0 then
        sendClientCommand("LOSQ_Tidy", "RequestRooms", {})
    end
    local raw, key = roomOf(worldObjects)
    if raw or key then
        local label = QRooms.displayName(key, raw) or tostring(raw or key)
        context:addOption("Toggle tidy zone for this room (" .. tostring(label) .. ")", nil, function()
            print("[LOSQ] requesting tidy zone toggle for room " .. tostring(label))
            sendClientCommand("LOSQ_Tidy", "ToggleZone", { room = key or raw, name = raw })
        end)
    end
    -- Batch tidy: tell all companions to put things away at once.
    local pf = LOS.Orders and LOS.Orders.playerFaction and LOS.Orders.playerFaction()
    local members = (pf and pf.members) or {}
    if #members > 0 then
        context:addOption("Tell everyone to put things away", nil, function()
            print("[LOSQ] requesting batch tidy for " .. #members .. " companions")
            sendClientCommand("LOSQ_Tidy", "BatchTidy", {})
        end)
    end
end
Events.OnFillWorldObjectContextMenu.Add(LOS.handler("TidyMenu.onWorldMenu", onWorldMenu))

local function onServerCommand(module, command, args)
    if module ~= "LOSQ_Tidy" then return end
    args = args or {}
    if command == "RoomsData" then
        QRooms.apply(args)
    elseif command == "RoomPrioritySet" then
        local p = getSpecificPlayer(0)
        if p and p.setHaloNote then
            p:setHaloNote("Room priority " .. tostring(args.text or "None") .. " for " .. tostring(args.name or ""), 255, 210, 120, 2)
        end
    elseif command == "ZoneToggled" then
        local p = getSpecificPlayer(0)
        if p and p.setHaloNote then
            p:setHaloNote("Tidy zone " .. (args.on and "enabled" or "disabled") .. " for " .. tostring(args.label or args.room), 200, 220, 180, 2.5)
        end
    elseif command == "PriorityToggled" then
        local p = getSpecificPlayer(0)
        if p and p.setHaloNote then
            if args.on then
                p:setHaloNote("Marked as tidy priority.", 255, 210, 120, 2)
            else
                p:setHaloNote("Tidy priority removed.", 200, 200, 200, 2)
            end
        end
        print("[LOSQ] tidy priority " .. (args.on and "set" or "removed") .. " on " .. tostring(args.fullType))
    elseif command == "ProtectToggled" then
        local p = getSpecificPlayer(0)
        if p and p.setHaloNote then
            if args.on then
                p:setHaloNote("Protected from tidy.", 200, 220, 255, 2)
            else
                p:setHaloNote("Tidy protection removed.", 200, 200, 200, 2)
            end
        end
        print("[LOSQ] tidy protection " .. (args.on and "set" or "removed") .. " on " .. tostring(args.fullType))
    elseif command == "BatchTidyDone" then
        local p = getSpecificPlayer(0)
        if p and p.setHaloNote then
            p:setHaloNote(string.format("Tidy: %d of %d companions set to put things away", args.count or 0, args.total or 0), 200, 220, 180, 2.5)
        end
    end
end
Events.OnServerCommand.Add(LOS.handler("TidyMenu.onServerCommand", onServerCommand))

-- Batch tidy entry in the talk radial menu.
if LOS.Talk and LOS.Talk.addOptions then
    local origAddOptions = LOS.Talk.addOptions
    LOS.Talk.addOptions = function(m, player, e, rec)
        origAddOptions(m, player, e, rec)
        if rec and rec.role == "companion" then
            local pf = LOS.Orders and LOS.Orders.playerFaction and LOS.Orders.playerFaction()
    local members = (pf and pf.members) or {}
            if #members > 1 then
                m:addOption("Tell everyone to put things away", nil, function()
                    print("[LOSQ] radial batch tidy requested")
                    sendClientCommand("LOSQ_Tidy", "BatchTidy", {})
                end)
            end
        end
    end
end

print("[LOSQ] tidy menu loaded")
return true
