-- Better Chores - A Last Ones Standing Submod
-- When beds are handed out, an injured or sick survivor gets a bed before a
-- healthy one, moving a healthy survivor out if every bed is taken.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Beds"

local LOS = LastOnesStanding
local B = LOS.QBeds or {}
if B.hooked then return B end
B.hooked = true
LOS.QBeds = B

local function sb(name)
    return not (SandboxVars and SandboxVars.LOS1993QOLFixes and SandboxVars.LOS1993QOLFixes[name] == false)
end
if not sb("EnableBetterBeds") then
    print("[LOSQ] better beds disabled by sandbox option")
    return B
end

local Bd = LOS.Beds

local function isNeedy(id)
    local npc = LOS.Bodies and LOS.Bodies.byId and LOS.Bodies.byId[id]
    if not npc or npc:isDead() then return false end
    local hp = (LOS.hp and LOS.hp(npc)) or 1
    local sick = false
    local bd = npc.getBodyDamage and npc:getBodyDamage()
    if bd and bd.isInfected and bd:isInfected() then sick = true end
    return sick or hp < 0.6
end

-- a patient lying in (or on the way to) a sick bay bed has no entry in the
-- ordinary beds, so it must not take a healthy survivor's bed
local function inSickBay(id)
    local br = LOS.Brain and LOS.Brain.get and LOS.Brain.get(id)
    if not br then return false end
    if br.toBed and br.toBed.sick then return true end
    if br.asleep and br.asleep.bed and Bd.isSickBed and Bd.isSickBed(br.asleep.bed) then return true end
    return false
end

local origFill = Bd.fill
Bd.fill = function(beds)
    local origPeople = Bd.people
    local people = origPeople()
    Bd.people = function()
        local list = {}
        for i, v in ipairs(people) do list[i] = v end
        table.sort(list, function(a, b)
            local sa = isNeedy(a) and 0 or 1
            local sbv = isNeedy(b) and 0 or 1
            if sa ~= sbv then return sa < sbv end
            return a < b
        end)
        return list
    end
    -- put Bd.people back even if the original errors, or it stays swapped for good
    local ok, n = pcall(origFill, beds)
    Bd.people = origPeople
    if not ok then error(n, 0) end
    -- Move a healthy survivor out of a bed for each needy one still without a bed.
    -- Unassign the healthy one first, then give the bed to the needy one with a
    -- large sleeps value so assign() does not evict anyone else.
    for _, id in ipairs(people) do
        if isNeedy(id) and not Bd.bedOf(id) and not inSickBay(id) then
            local victim, key = nil, nil
            for _, other in ipairs(people) do
                if other ~= id and not isNeedy(other) and Bd.bedOf(other) then
                    victim = other
                    key = Bd.bedOf(other)
                    break
                end
            end
            if victim and key then
                Bd.unassign(victim)
                Bd.assign(id, key, 99)
            end
        end
    end
    return n
end

return B