require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"

local LOS = LastOnesStanding
local St = LOS.Storage
if not St then return end

local Undo = {}
LOS.Undo = Undo

local MAX = 10
local stack = {}
local redoStack = {}
local inExpand = false
local currentPlayer = nil

local function faction()
    local pf = LOS.Orders and LOS.Orders.playerFaction
    if not pf then return nil end
    if currentPlayer then return pf(currentPlayer) end
    return pf()
end

function Undo.setCurrentPlayer(p) currentPlayer = p end

local function loadStacks()
    local f = faction()
    if not f then return end
    if type(f.undoStack) == "table" and #stack == 0 then
        for _, s in ipairs(f.undoStack) do
            local parts = {}
            for _, p in ipairs(s.parts or {}) do parts[#parts+1] = { x1=p.x1, y1=p.y1, x2=p.x2, y2=p.y2 } end
            stack[#stack+1] = { parts = parts, x1=s.x1, y1=s.y1, x2=s.x2, y2=s.y2 }
        end
    end
    if type(f.redoStack) == "table" and #redoStack == 0 then
        for _, s in ipairs(f.redoStack) do
            local parts = {}
            for _, p in ipairs(s.parts or {}) do parts[#parts+1] = { x1=p.x1, y1=p.y1, x2=p.x2, y2=p.y2 } end
            redoStack[#redoStack+1] = { parts = parts, x1=s.x1, y1=s.y1, x2=s.x2, y2=s.y2 }
        end
    end
end

local function saveStacks()
    local f = faction()
    if not f then return end
    local us, rs = {}, {}
    for _, s in ipairs(stack) do
        local parts = {}
        for _, p in ipairs(s.parts or {}) do parts[#parts+1] = { x1=p.x1, y1=p.y1, x2=p.x2, y2=p.y2 } end
        us[#us+1] = { parts = parts, x1=s.x1, y1=s.y1, x2=s.x2, y2=s.y2 }
    end
    for _, s in ipairs(redoStack) do
        local parts = {}
        for _, p in ipairs(s.parts or {}) do parts[#parts+1] = { x1=p.x1, y1=p.y1, x2=p.x2, y2=p.y2 } end
        rs[#rs+1] = { parts = parts, x1=s.x1, y1=s.y1, x2=s.x2, y2=s.y2 }
    end
    f.undoStack = us
    f.redoStack = rs
end

local function snapshot(b)
    if not b then return nil end
    local parts = {}
    for _, p in ipairs(b.parts or {}) do
        parts[#parts + 1] = { x1 = p.x1, y1 = p.y1, x2 = p.x2, y2 = p.y2 }
    end
    return { parts = parts, x1 = b.x1, y1 = b.y1, x2 = b.x2, y2 = b.y2 }
end

local function same(a, b)
    if a == nil or b == nil then return a == b end
    if #(a.parts or {}) ~= #(b.parts or {}) then return false end
    for i, p in ipairs(a.parts or {}) do
        local q = (b.parts or {})[i]
        if not (q and p.x1 == q.x1 and p.y1 == q.y1 and p.x2 == q.x2 and p.y2 == q.y2) then return false end
    end
    return true
end

local function restore(snap)
    local f = faction()
    if not f then return false end
    if not snap then
        f.base = nil
        return true
    end
    local parts = {}
    for _, p in ipairs(snap.parts or {}) do
        parts[#parts + 1] = { x1 = p.x1, y1 = p.y1, x2 = p.x2, y2 = p.y2 }
    end
    f.base = { parts = parts, x1 = snap.x1, y1 = snap.y1, x2 = snap.x2, y2 = snap.y2 }
    return true
end

local function push()
    loadStacks()
    local b = St.base()
    local snap = snapshot(b)
    if #stack > 0 and same(stack[#stack], snap) then return false end
    stack[#stack + 1] = snap
    while #stack > MAX do table.remove(stack, 1) end
    redoStack = {}
    saveStacks()
    return true
end

function Undo.undo(player)
    if player then currentPlayer = player end
    loadStacks()
    if #stack == 0 then currentPlayer = nil; return false end
    local current = snapshot(St.base())
    local prev = table.remove(stack)
    local ok = restore(prev)
    if not ok then
        stack[#stack + 1] = prev
        currentPlayer = nil
        return false
    end
    redoStack[#redoStack + 1] = current
    while #redoStack > MAX do table.remove(redoStack, 1) end
    saveStacks()
    currentPlayer = nil
    LOS.log("UNDO restored base")
    return true
end

function Undo.redo(player)
    if player then currentPlayer = player end
    loadStacks()
    if #redoStack == 0 then currentPlayer = nil; return false end
    local snap = table.remove(redoStack)
    local current = snapshot(St.base())
    -- push current to undo without clearing redoStack
    stack[#stack + 1] = current
    while #stack > MAX do table.remove(stack, 1) end
    local ok = restore(snap)
    if not ok then
        table.remove(stack)
        redoStack[#redoStack + 1] = snap
        currentPlayer = nil
        return false
    end
    saveStacks()
    currentPlayer = nil
    LOS.log("REDO restored base")
    return true
end

local origSetBase = St.setBase
St.setBase = function(x1, y1, x2, y2)
    push()
    return origSetBase(x1, y1, x2, y2)
end

local origAddArea = St.addArea
St.addArea = function(x1, y1, x2, y2)
    local pushed = (not inExpand) and push() or false
    local r = origAddArea(x1, y1, x2, y2)
    if r ~= true and pushed then
        if #stack > 0 then table.remove(stack) end
        saveStacks()
    end
    return r
end

local origRemoveArea = St.removeArea
St.removeArea = function(x, y)
    local pushed = push()
    local r = origRemoveArea(x, y)
    if r ~= true and pushed then
        if #stack > 0 then table.remove(stack) end
        saveStacks()
    end
    return r
end

local origClearBase = St.clearBase
St.clearBase = function()
    push()
    origClearBase()
end

function Undo.wrapExpand()
    if St._expandWrapped then return end
    if not St.expandArea then return end
    local origExpand = St.expandArea
    St.expandArea = function(x1, y1, x2, y2)
        inExpand = true
        local pushed = push()
        local ok, r = pcall(origExpand, x1, y1, x2, y2)
        inExpand = false
        if not ok then
            if pushed and #stack > 0 then table.remove(stack) end
            if pushed then saveStacks() end
            return false
        end
        if r ~= true and pushed then
            if #stack > 0 then table.remove(stack) end
            saveStacks()
        elseif pushed then
            saveStacks()
        end
        return r
    end
    St._expandWrapped = true
end
Undo.wrapExpand()

local function onClientCommand(module, command, player, args)
    if module ~= "LOSQ_Undo" then return end
    if command == "undo" then
        local r = Undo.undo(player)
        if player and player.setHaloNote then
            player:setHaloNote(r and "Undone" or "Nothing to undo", 200, 200, 180, 2.5)
        end
    elseif command == "redo" then
        local r = Undo.redo(player)
        if player and player.setHaloNote then
            player:setHaloNote(r and "Redone" or "Nothing to redo", 200, 200, 180, 2.5)
        end
    end
end
Events.OnClientCommand.Add(onClientCommand)

return Undo