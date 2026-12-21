-- Better Chores - A Last Ones Standing Submod
-- A clean base and a powered, lit base give a small morale bonus. Applied once
-- per hour per companion.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Morale"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Clean"
require "LastOnesStanding/LOSQ_BaseIndex"

local LOS = LastOnesStanding
local M = LOS.Morale
local Mo = LOS.QMorale or {}
if Mo.hooked then return Mo end
Mo.hooked = true
LOS.QMorale = Mo

local function sb(name)
    return not (SandboxVars and SandboxVars.LOS1993QOLFixes and SandboxVars.LOS1993QOLFixes[name] == false)
end
if not sb("EnableMoraleBoosts") then
    print("[LOSQ] morale boosts disabled by sandbox option")
    return Mo
end

local St = LOS.Storage

local powerCache = { at = 0, v = false }

-- A running generator powers the squares around it, so instead of walking every
-- tile of the base, look only at the base's containers (kept by the shared
-- base index, which is built a little per frame) and ask whether they have power.
local function containerPowered(e)
    if e.sq and e.sq.haveElectricity and e.sq:haveElectricity() then return true end
    if e.c and e.c.isPowered and e.c:isPowered() then return true end
    return false
end

local function baseHasPower()
    local now = getTimestampMs()
    if now - powerCache.at < 600000 then return powerCache.v end
    local result = false
    local world = getWorld()
    if world and world.isHydroPowerOn and world:isHydroPowerOn() then result = true end
    if not result then
        local snap = LOS.QBaseIndex and LOS.QBaseIndex.get and LOS.QBaseIndex.get()
        for _, e in ipairs((snap and snap.containers) or {}) do
            if containerPowered(e) then
                result = true
                break
            end
        end
    end
    powerCache.at = now
    powerCache.v = result
    return result
end

local origUpdate = M.update
M.update = function(now)
    origUpdate(now)
    -- no base: nothing to be clean (the stain count is simply 0 then)
    if not (St and St.base and St.base()) then return end
    local clean = true
    if LOS.Clean and LOS.Clean.need then
        local ok, _, n = pcall(LOS.Clean.need, now)
        if ok then clean = (n or 0) == 0 end
    end
    local powered = baseHasPower()
    if not (clean or powered) then return end
    local f = LOS.Orders and LOS.Orders.playerFaction and LOS.Orders.playerFaction()
    local members = (f and f.members) or {}
    for _, id in ipairs(members) do
        local rec = LOS.Records and LOS.Records.get and LOS.Records.get(id)
        if rec and rec.role == "companion" and not rec.lost then
            local amt = 0
            if clean then amt = amt + 0.5 end
            if powered then amt = amt + 0.5 end
            -- once per game hour (the original's morale works in game hours, not real time)
            local h = getGameTime():getWorldAgeHours()
            if amt > 0 and (not rec.qolMoraleH or h - rec.qolMoraleH >= 1) then
                rec.qolMoraleH = h
                rec.qolMoraleAt = nil
                M.bump(rec, amt, nil, nil)
            end
        end
    end
end

return Mo