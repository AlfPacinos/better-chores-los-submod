-- LOS 1993 - Better Base Chores
-- A "Board up the windows" switch in the base blueprint's Walls tab, next to
-- "Start the work". Survivors only board up windows while it's on (or when given
-- the "Board up the windows" order). See LOSQ_BuildGate.lua.

require "LastOnesStanding/LOS_UI"
require "LastOnesStanding/LOS_StoragePlan"

local LOS = LastOnesStanding
local W = LOSStoragePlan

local function T(s) return (LOS.T and LOS.T(s)) or s end

local function boardTitle()
    local G = LOS.BuildGate
    if G and G.boardOn() then return T("Stop boarding up") end
    return T("Board up the windows")
end

local function textW(s)
    return getTextManager():MeasureStringX(UIFont.Small, s)
end

local function onBoard(win)
    local G = LOS.BuildGate
    if G then G.setBoardOn(not G.boardOn()) end
    if win.bBoard then win.bBoard:setTitle(boardTitle()) end
    win:relayout()
end

if W and LOSKitButton and not W.losqBoard then
    W.losqBoard = true
    local originalCreate, originalRelayout, originalPrerender = W.createChildren, W.relayout, W.prerender

    function W:createChildren()
        originalCreate(self)
        self.bBoard = LOSKitButton:new(0, 0, 100, self.bClear:getHeight(), boardTitle(), self, onBoard)
        self.bBoard:initialise()
        self.bBoard:instantiate()
        self:addChild(self.bBoard)
        self:relayout()
    end

    function W:relayout()
        originalRelayout(self)
        if not self.bBoard then return end
        local walls = self.mode == "walls"
        self.bBoard:setVisible(walls)
        if not walls then return end
        -- [Start the work] [Board up the windows] [Close], as the farm tab lays out three
        local L = self.L
        local left = self.bClear:getX()
        local right = L.panelX + L.panelW - (left - L.panelX)
        local bw1 = textW(self:clearTitle()) + 20
        local bw2 = textW(boardTitle()) + 20
        self.bClear:setWidth(bw1)
        self.bBoard:setTitle(boardTitle())
        self.bBoard:setX(left + bw1 + 8)
        self.bBoard:setY(self.bClear:getY())
        self.bBoard:setWidth(bw2)
        self.bClose:setX(left + bw1 + bw2 + 16)
        self.bClose:setWidth(math.max(40, right - (left + bw1 + bw2 + 16)))
        self.losqTitles = self:clearTitle() .. "|" .. boardTitle()
    end

    function W:prerender()
        -- the titles change with the work's state: lay the buttons out again when they do
        if self.bBoard and self.mode == "walls" and self.losqTitles ~= (self:clearTitle() .. "|" .. boardTitle()) then
            self:relayout()
        end
        return originalPrerender(self)
    end
end
