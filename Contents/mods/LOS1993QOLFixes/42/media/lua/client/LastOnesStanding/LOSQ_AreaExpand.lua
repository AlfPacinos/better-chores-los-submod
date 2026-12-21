require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_BaseTool"

local LOS = LastOnesStanding
local Bt = LOS.BaseTool
local Mk = LOSBaseMarker
if not (Bt and Mk) or Bt.LOSQ_areaExpandMenu then return true end
Bt.LOSQ_areaExpandMenu = true

-- Teach the marker about an "expand" purpose.
local origNew = Mk.new
function Mk:new(player, add, purpose)
    local o = origNew(self, player, add, purpose)
    if purpose == "expand" then
        o.expand = true
        o.add = true -- highlights the existing base areas
    end
    return o
end

local origValid = Mk.valid
function Mk:valid()
    if self.expand then
        local w, h = self:size()
        local max = (LOS.Storage and LOS.Storage.BASE_MAX) or 60
        return w >= 1 and h >= 1 and w <= max and h <= max
    end
    return origValid(self)
end

local origPrerender = Mk.prerender
function Mk:prerender()
    origPrerender(self)
    if self.expand then
        local h = 8 + getTextManager():getFontHeight(UIFont.Medium) + 4
        self:drawRect(0, 0, self.width, h, self.backgroundColor.a, 0, 0, 0)
        self:drawText("Expand an area", 10, 8, 1, 1, 1, 1, UIFont.Medium)
    end
end

-- True when the marked rectangle overlaps the base or touches it along an edge or corner.
local function touchesBase(parts, x1, y1, x2, y2)
    for _, p in ipairs(parts) do
        if x2 + 1 >= p.x1 and x1 - 1 <= p.x2 and y2 + 1 >= p.y1 and y1 - 1 <= p.y2 then return true end
    end
    return false
end

local function insideBase(parts, x1, y1, x2, y2)
    for _, p in ipairs(parts) do
        if x1 >= p.x1 and y1 >= p.y1 and x2 <= p.x2 and y2 <= p.y2 then return true end
    end
    return false
end

local origMouseUp = Mk.onMouseUpOutside
function Mk:onMouseUpOutside(x, y)
    if self.dragging and self.expand and self:valid() then
        local St = LOS.Storage
        local base = St and St.base and St.base()
        local parts = base and base.parts or {}
        local x1, x2 = math.min(self.x1, self.x2), math.max(self.x1, self.x2)
        local y1, y2 = math.min(self.y1, self.y2), math.max(self.y1, self.y2)
        local touches = touchesBase(parts, x1, y1, x2, y2)
        local inside = touches and insideBase(parts, x1, y1, x2, y2)
        local full = base and #parts >= ((St and St.BASE_AREAS) or 12)
        local added = false
        local mpPending = false
        if touches and not inside and not full then
            if St.expandArea then
                added = St.expandArea(x1, y1, x2, y2) == true
            else
                sendClientCommand(self.player, "LOSQ_AreaExpand", "expand", { x1 = x1, y1 = y1, x2 = x2, y2 = y2 })
                mpPending = true
            end
        end
        if self.player.setHaloNote and not mpPending then
            if added then
                local w, h = x2 - x1 + 1, y2 - y1 + 1
                self.player:setHaloNote(string.format("Area expanded: %d x %d", w, h), 255, 200, 90, 2.5)
            elseif inside then
                self.player:setHaloNote("That area is already in the base", 255, 200, 90, 2.5)
            elseif touches and full then
                self.player:setHaloNote("Your base can't take another area", 255, 120, 90, 2.5)
            else
                self.player:setHaloNote("Draw over a base area to expand it", 255, 120, 90, 2.5)
            end
        end
        self:finish()
        if Bt.show then Bt.show() end
        if Bt.plan then Bt.plan() end
        return
    end
    return origMouseUp(self, x, y)
end

local function baseLabel()
    return getTextOrNull("ContextMenu_LOS_Base") or LOS.T("Your base")
end

-- Run the base menu builder and catch the "Your base" submenu as it is added.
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
        print("[LOSQ] expand menu: base builder failed: " .. tostring(err))
        return nil
    end
    return sub
end

local original = Bt.addMenu
function Bt.addMenu(context, player, worldObjects)
    local ok, err = pcall(function()
        local sub = buildMenu(original, context, player, worldObjects)
        if not (context and player) then return end
        if not (LOS.Storage and LOS.Storage.base and LOS.Storage.base()) then return end
        if not sub then
            print("[LOSQ] expand menu: base submenu not found")
            return
        end
        local addLabel = getTextOrNull("ContextMenu_LOS_BaseAdd") or LOS.T("Add another area")
        local buildLabel = getTextOrNull("ContextMenu_LOS_BaseAddBuilding") or LOS.T("Add this building to your base")
        local fn = function() Bt.start(nil, "expand") end
        if sub:getOptionFromName(addLabel) then
            sub:insertOptionAfter(addLabel, "Expand an area", nil, fn)
        elseif sub:getOptionFromName(buildLabel) then
            sub:insertOptionAfter(buildLabel, "Expand an area", nil, fn)
        else
            sub:addOption("Expand an area", nil, fn)
        end
        local undoFn = function()
            local U = LOS.Undo
            if U and U.undo then
                local r = U.undo()
                if player.setHaloNote then player:setHaloNote(r and "Undone" or "Nothing to undo", 200, 200, 180, 2.5) end
            else
                sendClientCommand(player, "LOSQ_Undo", "undo", {})
            end
            if Bt.show then Bt.show() end
            if Bt.plan then Bt.plan() end
        end
        local redoFn = function()
            local U = LOS.Undo
            if U and U.redo then
                local r = U.redo()
                if player.setHaloNote then player:setHaloNote(r and "Redone" or "Nothing to redo", 200, 200, 180, 2.5) end
            else
                sendClientCommand(player, "LOSQ_Undo", "redo", {})
            end
            if Bt.show then Bt.show() end
            if Bt.plan then Bt.plan() end
        end
        sub:addOption("Undo last area change", nil, undoFn)
        sub:addOption("Redo last area change", nil, redoFn)
    end)
    if not ok then print("[LOSQ] expand menu failed: " .. tostring(err)) end
end

-- Show the result coming back from the server in multiplayer.
local function onServerCommand(module, command, args)
    if module ~= "LOSQ_AreaExpand" or command ~= "result" then return end
    args = args or {}
    local player = getSpecificPlayer and getSpecificPlayer(0)
    if not (player and player.setHaloNote) then return end
    if args.ok then
        player:setHaloNote(string.format("Area expanded: %d x %d", args.w or 0, args.h or 0), 255, 200, 90, 2.5)
    else
        player:setHaloNote("Could not expand that area", 255, 120, 90, 2.5)
    end
    if Bt.show then Bt.show() end
    if Bt.plan then Bt.plan() end
end
Events.OnServerCommand.Add(onServerCommand)

return true
