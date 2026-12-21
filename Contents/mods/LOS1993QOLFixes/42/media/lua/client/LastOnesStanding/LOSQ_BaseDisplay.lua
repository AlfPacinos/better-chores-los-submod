require "ISUI/ISUIElement"
require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_BaseTool"
local _ok, _err = pcall(require, "LastOnesStanding/LOS_StoragePlan")
if not _ok then print("[LOSQ] base display: StoragePlan require failed: " .. tostring(_err)); return true end

local LOS = LastOnesStanding
local Bt = LOS.BaseTool
local Mk = LOSBaseMarker
local Show = LOSBaseShow
local Plan = LOSStoragePlan

if not (Bt and Mk and Show and Plan) then return true end
if Bt.LOSQ_baseDisplay then return true end
Bt.LOSQ_baseDisplay = true
print("[LOSQ] base display loaded")

local AMBER = { 0.88, 0.63, 0.19 }
local COLOR = { r = 1.0, g = 0.72, b = 0.25 }

local function inParts(parts, x, y)
    for _, p in ipairs(parts or {}) do
        if x >= p.x1 and x <= p.x2 and y >= p.y1 and y <= p.y2 then return true end
    end
    return false
end

local function highlightTiles(self, saved, z, alpha)
    self._hlFloors = self._hlFloors or {}
    local color = ColorInfo.new(COLOR.r, COLOR.g, COLOR.b, alpha)
    local seen = {}
    local n = 0
    for _, p in ipairs(saved) do
        for y = p.y1, p.y2 do
            for x = p.x1, p.x2 do
                local key = x .. "," .. y .. "," .. z
                if not seen[key] then
                    seen[key] = true
                    local sq = getCell():getGridSquare(x, y, z)
                    local fl = sq and sq:getFloor()
                    if fl then
                        pcall(fl.setHighlightColor, fl, color)
                        pcall(fl.setHighlighted, fl, true)
                        table.insert(self._hlFloors, fl)
                        n = n + 1
                    end
                end
            end
        end
    end
    return n
end

local origShowPrerender = Show.prerender
function Show:prerender()
    if self._hlFloors then
        for _, fl in ipairs(self._hlFloors) do
            if fl and fl.setHighlighted then pcall(fl.setHighlighted, fl, false) end
        end
    end
    self._hlFloors = {}
    local base = LOS.Storage and LOS.Storage.base and LOS.Storage.base()
    local saved = base and base.parts
    if base then base.parts = {} end
    local ok, err = pcall(origShowPrerender, self)
    if base then base.parts = saved end
    if not ok then print("[LOSQ] base display show failed: " .. tostring(err)); return end
    if not (base and saved) then return end
    if not (Bt.showUntil and getTimestampMs() <= Bt.showUntil) then return end
    local player = getSpecificPlayer(0)
    if not player then return end
    local z = math.floor(player:getZ())
    highlightTiles(self, saved, z, 0.35)
end

local origMkPrerender = Mk.prerender
function Mk:prerender()
    if self._hlFloors then
        for _, fl in ipairs(self._hlFloors) do
            if fl and fl.setHighlighted then pcall(fl.setHighlighted, fl, false) end
        end
    end
    self._hlFloors = {}
    local base = LOS.Storage and LOS.Storage.base and LOS.Storage.base()
    local saved = base and base.parts
    if base then base.parts = {} end
    local ok, err = pcall(origMkPrerender, self)
    if base then base.parts = saved end
    if not ok then print("[LOSQ] base display marker failed: " .. tostring(err)); return end
    if not (base and saved and self.player) then return end
    local drawParts = (self.line == true) or (self.add == true and not self.trees and not self.plot and not self.pen)
    if not drawParts then return end
    local z = math.floor(self.player:getZ())
    highlightTiles(self, saved, z, 0.25)
end

local origMkFinish = Mk.finish
function Mk:finish()
    if self._hlFloors then
        for _, fl in ipairs(self._hlFloors) do
            if fl and fl.setHighlighted then pcall(fl.setHighlighted, fl, false) end
        end
        self._hlFloors = {}
    end
    return origMkFinish(self)
end

local origDrawPlan = Plan.drawPlan
function Plan:drawPlan()
    local b = self.base
    local saved = nil
    if b then saved = b.parts; b.parts = {} end
    local ok, over, overBed = pcall(origDrawPlan, self)
    if b then b.parts = saved end
    if not ok then print("[LOSQ] base display plan failed: " .. tostring(over)); return end
    if not (b and saved and #saved > 0 and self.floor) then return over, overBed end
    local f = self.floor
    local t, ox, oy = f.tile, f.ox, f.oy
    local x0, y0 = f.x0, f.y0
    local minx, maxx, miny, maxy = saved[1].x1, saved[1].x2, saved[1].y1, saved[1].y2
    for _, p in ipairs(saved) do
        minx = math.min(minx, p.x1); maxx = math.max(maxx, p.x2)
        miny = math.min(miny, p.y1); maxy = math.max(maxy, p.y2)
    end
    for y = miny, maxy do
        local segStart = nil
        for x = minx, maxx + 1 do
            local exposed = (x <= maxx) and inParts(saved, x, y) and not inParts(saved, x, y - 1)
            if exposed then
                if not segStart then segStart = x end
            else
                if segStart then
                    local len = x - segStart
                    self:drawRect(ox + (segStart - x0) * t - 1, oy + (y - y0) * t - 1, len * t + 2, 1, 0.9, AMBER[1], AMBER[2], AMBER[3])
                    segStart = nil
                end
            end
        end
    end
    for y = miny, maxy do
        local segStart = nil
        for x = minx, maxx + 1 do
            local exposed = (x <= maxx) and inParts(saved, x, y) and not inParts(saved, x, y + 1)
            if exposed then
                if not segStart then segStart = x end
            else
                if segStart then
                    local len = x - segStart
                    self:drawRect(ox + (segStart - x0) * t - 1, oy + (y - y0) * t + t + 1, len * t + 2, 1, 0.9, AMBER[1], AMBER[2], AMBER[3])
                    segStart = nil
                end
            end
        end
    end
    for x = minx, maxx do
        local segStart = nil
        for y = miny, maxy + 1 do
            local exposed = (y <= maxy) and inParts(saved, x, y) and not inParts(saved, x - 1, y)
            if exposed then
                if not segStart then segStart = y end
            else
                if segStart then
                    local len = y - segStart
                    self:drawRect(ox + (x - x0) * t - 1, oy + (segStart - y0) * t - 1, 1, len * t + 2, 0.9, AMBER[1], AMBER[2], AMBER[3])
                    segStart = nil
                end
            end
        end
    end
    for x = minx, maxx do
        local segStart = nil
        for y = miny, maxy + 1 do
            local exposed = (y <= maxy) and inParts(saved, x, y) and not inParts(saved, x + 1, y)
            if exposed then
                if not segStart then segStart = y end
            else
                if segStart then
                    local len = y - segStart
                    self:drawRect(ox + (x - x0) * t + t + 1, oy + (segStart - y0) * t - 1, 1, len * t + 2, 0.9, AMBER[1], AMBER[2], AMBER[3])
                    segStart = nil
                end
            end
        end
    end
    return over, overBed
end

return true
