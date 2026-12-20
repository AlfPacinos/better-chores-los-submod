require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_BaseTool"

local LOS = LastOnesStanding
local Bt = LOS.BaseTool
if not Bt or Bt.LOSQ_multiMarkMenu then return true end
Bt.LOSQ_multiMarkMenu = true

local multiOn = false
local selected = {}
local selectedKeys = {}

local function keyOf(obj)
    local sq = obj and obj.getSquare and obj:getSquare()
    if not sq then return nil end
    local objs = sq:getObjects()
    for i = 0, (objs and objs:size() or 0) - 1 do
        if objs:get(i) == obj then
            return string.format("%d,%d,%d,%d", sq:getX(), sq:getY(), sq:getZ(), i)
        end
    end
    return nil
end

local function alive(obj)
    return obj and obj.getSquare and obj:getSquare() ~= nil
end

local function prune()
    for i = #selected, 1, -1 do
        if not alive(selected[i].obj) then
            selectedKeys[selected[i].key] = nil
            table.remove(selected, i)
        end
    end
end

local function clearSelected()
    selected = {}
    selectedKeys = {}
end

local function isSelectable(obj)
    if not alive(obj) then return false end
    if instanceof(obj, "IsoDeadBody") or instanceof(obj, "IsoGameCharacter") then return false end
    if not obj.getContainerCount or obj:getContainerCount() <= 0 then return false end
    local St = LOS.Storage
    if not St then return false end
    local sq = obj:getSquare()
    local base = St.base and St.base()
    local inBase = base and St.inBase and St.inBase(sq:getX(), sq:getY())
    local marked = St.markOf and St.markOf(obj, 0) ~= nil
    return inBase or marked
end

local function note(player, text)
    if player and player.setHaloNote then
        player:setHaloNote(text, 220, 220, 180, 2.5)
    end
end

local function selectUnder(player, worldObjects)
    if not multiOn then return end
    local added = false
    for _, obj in ipairs(worldObjects or {}) do
        if isSelectable(obj) then
            local k = keyOf(obj)
            if k and not selectedKeys[k] then
                selectedKeys[k] = true
                selected[#selected + 1] = { obj = obj, key = k }
                added = true
            end
        end
    end
    if added then note(player, "Storages selected: " .. tostring(#selected)) end
end

local function eachSelected(fn)
    prune()
    for _, e in ipairs(selected) do fn(e.obj) end
    return #selected
end

local function allSelected(test)
    prune()
    if #selected == 0 then return false end
    for _, e in ipairs(selected) do
        if not test(e.obj) then return false end
    end
    return true
end

local function toggleType(key)
    local St = LOS.Storage
    if not St then return end
    local on = not allSelected(function(obj)
        local m = St.markOf(obj, 0)
        return m and m.types and m.types[key]
    end)
    local n = eachSelected(function(obj) St.mark(obj, 0, key, on) end)
    note(getSpecificPlayer(0), string.format("%s %d storage(s)", on and "Marked" or "Unmarked", n))
end

local function togglePrivate()
    local St = LOS.Storage
    if not St then return end
    local on = not allSelected(function(obj)
        local m = St.markOf(obj, 0)
        return m and m.private
    end)
    local n = eachSelected(function(obj) St.setPrivate(obj, 0, on) end)
    note(getSpecificPlayer(0), string.format("%s %d storage(s)", on and "Made private:" or "Made group:", n))
end

local function baseLabel()
    return getTextOrNull("ContextMenu_LOS_Base") or LOS.T("Your base")
end

-- Run the base menu builder and catch the "Your base" submenu as it is added.
-- Only the one context menu is wrapped, so other add-ons keep working.
local function buildMenu(original, context, player, worldObjects)
    local label = baseLabel()
    local sub = nil
    if not (context and context.addSubMenu) then return nil end
    local origAddSubMenu = context.addSubMenu
    context.addSubMenu = function(self, option, menu)
        if option and option.name == label then sub = menu end
        return origAddSubMenu(self, option, menu)
    end
    local ok, err = pcall(original, context, player, worldObjects)
    context.addSubMenu = origAddSubMenu
    if not ok then
        print("[LOSQ] multi-mark menu: base builder failed: " .. tostring(err))
        return nil
    end
    return sub
end

local original = Bt.addMenu
function Bt.addMenu(context, player, worldObjects)
    local ok, err = pcall(function()
        local sub = buildMenu(original, context, player, worldObjects)
        if not (context and player) then return end
        selectUnder(player, worldObjects)
        if not sub then
            print("[LOSQ] multi-mark menu: base submenu not found")
            return
        end

        sub:addOption((multiOn and "[x] " or "[  ] ") .. "Select several storages", nil, function()
            multiOn = not multiOn
            if not multiOn then clearSelected() end
            note(player, multiOn and "Multi-select storages ON. Right-click storages to select them." or "Multi-select storages OFF.")
        end)

        prune()
        local n = #selected
        if n > 0 then
            local root = sub:addOption(string.format("Mark %d selected storage(s) as...", n), nil, nil)
            local sm = ISContextMenu:getNew(sub)
            sub:addSubMenu(root, sm)
            for _, t in ipairs(LOS.Storage.typesByName()) do
                sm:addOption(LOS.Storage.typeLabel(t[1]), nil, function() toggleType(t[1]) end)
            end
            sm:addOption("Private", nil, togglePrivate)
            sub:addOption("Clear selected storages", nil, function()
                clearSelected()
                note(player, "Selection cleared.")
            end)
        end
    end)
    if not ok then print("[LOSQ] multi-mark menu failed: " .. tostring(err)) end
end

print("[LOSQ] multi-mark menu loaded.")
return true
