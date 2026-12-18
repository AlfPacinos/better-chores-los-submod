-- Better Chores - A Last Ones Standing Submod
-- Low-stock warnings for food and water at the base. Checked when the supply
-- count is refreshed; the note is shown when the player is in or near the base.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Supply"
require "LastOnesStanding/LOSQ_Targets"

local LOS = LastOnesStanding
local Su, St = LOS.Supply, LOS.Storage
if not (Su and type(Su.update) == "function" and St) then
    print("[LOSQ] Supply.update not found; low-stock warnings skipped")
    return
end
if Su.LOSQ_stockWarn then return end
Su.LOSQ_stockWarn = true

local NEAR = 80               -- tiles from the main storage
local WARN_MS = 600000        -- repeat a warning at most this often
local FOOD_COL = { 255, 150, 80 }
local WATER_COL = { 120, 180, 255 }

local lastAt = {}

local function nearBase(p)
    local s = St.get and St.get()
    if not (s and s.x and s.y) then return false end
    return IsoUtils.DistanceTo(p:getX(), p:getY(), s.x, s.y) <= NEAR
end

local function warn(p, kind, text, col)
    local now = getTimestampMs()
    if now < (lastAt[kind] or 0) then return end
    lastAt[kind] = now + WARN_MS
    LOS.log("QOL STOCK %s", text)
    if p and not p:isDead() and p.setHaloNote then p:setHaloNote(text, col[1], col[2], col[3], 4000) end
end

local function check(s)
    local p = getSpecificPlayer(0)
    if not (p and not p:isDead() and nearBase(p)) then return end

    local days = Su.foodDays and Su.foodDays() or nil
    local aim = Su.reserveDays and Su.reserveDays() or 14
    if days and days < aim then
        local text
        if days < 1 then
            text = "Food low: less than a day left"
        else
            text = string.format("Food low: %.1f days left (aim %d days)", days, aim)
        end
        warn(p, "food", text, FOOD_COL)
    end

    local Tg = LOS.QTargets
    local want = Tg and Tg.get("water") or 0
    if want > 0 then
        local have = Tg.count("water")
        if have < want then
            warn(p, "water", string.format("Drinks low: %.1f of %d litres", have, want), WATER_COL)
        end
    else
        local have = s.water or 0
        local need = 2 * (Su.people and Su.people() or 1)
        if have < need then
            warn(p, "water", string.format("Water low: %d containers left", have), WATER_COL)
        end
    end
end

local original = Su.update
Su.update = function(now)
    local before = Su.stock and Su.stock()
    local beforeAt = before and before.at
    original(now)
    local s = Su.stock and Su.stock()
    if s and s.at ~= beforeAt then
        local ok, err = pcall(check, s)
        if not ok then print("[LOSQ] stock warning error: " .. tostring(err)) end
    end
end

print("[LOSQ] low-stock warnings for food and water")
return true
