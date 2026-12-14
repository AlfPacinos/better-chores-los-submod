-- Better Chores - A Last Ones Standing Submod
-- Build 42 fix for every survivor: Last Ones Standing asks the game how dark a
-- square is "as seen by player -1" when the one looking is a survivor (LOS.darkAt
-- and LOS.sightReach in LOS_Combat.lua). Build 42 only accepts players 0 to 3 and
-- throws an error every time. That error aborts the survivor's whole thinking
-- step, many times a second, day or night.
--
-- Two layers:
--  1. The game's getLightLevel reads an invalid player number as player 0.
--  2. If that can't be installed, darkAt and sightReach fall back to "not dark"
--     (no darkness penalty) instead of erroring.

require "LastOnesStanding/LOS_Combat"

local LOS = LastOnesStanding

-- 1. getLightLevel with a player number outside 0..3 -> player 0
local fixed = false
local ok, err = pcall(function()
    if not (__classmetatables and IsoGridSquare and IsoGridSquare.class) then return end
    local mt = __classmetatables[IsoGridSquare.class]
    local index = mt and mt.__index
    local original = index and index.getLightLevel
    if not original then return end
    if not index.LOSQ_lightFixed then
        index.LOSQ_lightFixed = true
        index.getLightLevel = function(self, playerIndex)
            if type(playerIndex) ~= "number" or playerIndex < 0 or playerIndex > 3 then playerIndex = 0 end
            return original(self, playerIndex)
        end
    end
    fixed = true
end)
if not ok then print("[LOSQ] light level fix (layer 1) failed: " .. tostring(err)) end

-- 2. If a light lookup still errors, no darkness instead of an error
local function guard(name, fallback)
    local original = LOS[name]
    if type(original) ~= "function" or LOS["LOSQ_guarded_" .. name] then return end
    LOS["LOSQ_guarded_" .. name] = true
    LOS[name] = function(...)
        local good, a = pcall(original, ...)
        if good and a ~= nil then return a end
        return fallback(...)
    end
end
guard("darkAt", function() return 0 end)
guard("sightReach", function(_, _, reach) return reach end)

print(string.format("[LOSQ] light level fix on (%s)", fixed and "player number fixed in the game's light lookup"
    or "fallback only: survivors' sight ignores darkness where the lookup fails"))
