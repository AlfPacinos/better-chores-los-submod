-- Better Chores - A Last Ones Standing Submod
-- Tools taken from the base for a chore (hammers, saws, shovels and other
-- work tools) go back to the group's storage when the chore ends.
-- Wraps LOS.Tidy.putBack (called when a companion is idle): the original still
-- handles plain orders; any tool fetched for a job is then carried back to the
-- storage place marked for tools, or the group's storage.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"
require "LastOnesStanding/LOS_Tidy"
require "LastOnesStanding/LOS_Objectives"
require "LastOnesStanding/LOS_Orders"
require "LastOnesStanding/LOS_Trade"
require "LastOnesStanding/LOS_Loadout"

local LOS = LastOnesStanding
local Q = LOS.QToolReturn or {}
if Q.hooked then return Q end
Q.hooked = true
LOS.QToolReturn = Q

local Td, St, Obj = LOS.Tidy, LOS.Storage, LOS.Objectives
if not (Td and type(Td.putBack) == "function" and Obj and type(Obj.startStore) == "function"
        and type(Obj.storeStep) == "function") then
    print("[LOSQ] tidy putBack not found; tool return skipped")
    return Q
end

local PUT_BACK_RANGE = 40
local SCAN_MS = 10000       -- look over the pack this often when idle
local RETRY_MS = 30000      -- wait this long after a failed trip

-- Work tools: not axes or other weapons.
local TOOL_TAGS = { "HAMMER", "SAW", "DIG_PLOW", "SCREWDRIVER", "CLEAN_STAINS" }
local TOOL_TYPES = {
    ["Base.Hammer"] = true, ["Base.Saw"] = true, ["Base.Shovel"] = true,
    ["Base.Screwdriver"] = true, ["Base.Wrench"] = true, ["Base.Mop"] = true, ["Base.Broom"] = true,
}

local function isTool(it)
    if not it then return false end
    if TOOL_TYPES[it:getFullType()] then return true end
    if ItemTag and type(it.hasTag) == "function" then
        for _, name in ipairs(TOOL_TAGS) do
            local tag = ItemTag[name]
            if tag and it:hasTag(tag) then return true end
        end
    end
    return false
end

local function busy(br)
    return br.cookJob or br.toolPrevWeapon or br.chore or br.storeJob or br.boardJob or br.clean
        or br.woodJob or br.plankJob or br.salvage or br.tidyJob or br.upkeep or br.fetchJob
        or br.farmJob or br.animalJob
end

-- Tools in the pack that came from the storage for a job and are not the
-- survivor's own or kept as a weapon.
local function fetchedTools(npc)
    local kept = LOS.Trade and LOS.Trade.kept and LOS.Trade.kept(npc) or {}
    local out = {}
    local function walk(container, depth)
        local items = container:getItems()
        for i = 0, items:size() - 1 do
            local it = items:get(i)
            if instanceof(it, "InventoryContainer") and depth < 2 then walk(it:getItemContainer(), depth + 1) end
            if isTool(it) and not kept[it] and not it:isWorn() then
                local md = it:getModData()
                if not md.LOS_Given and not md.LOS_Tidy and not md.LOS_StockOf and (md.LOS_Handy or md.LOS_Haul) then
                    out[#out + 1] = it
                end
            end
        end
    end
    walk(npc:getInventory(), 0)
    return out
end

local function sendToolsBack(id, npc, br, role, cur, now, ctx)
    if cur or busy(br) then return false end
    if LOS.Steps and LOS.Steps.current(br) then return false end
    if now < (br.toolReturnAt or 0) or now < (br.storeRetryAt or 0) then return false end
    br.toolReturnAt = now + SCAN_MS
    local tools = fetchedTools(npc)
    if #tools == 0 then return false end

    -- Free the hands first if a tool is still out; it stays if nothing else can
    -- be held in its place.
    local equipped = false
    for _, it in ipairs(tools) do
        if npc:isEquipped(it) then equipped = true break end
    end
    if equipped and LOS.Loadout and LOS.Loadout.rearm then LOS.Loadout.rearm(npc) end
    local take = {}
    for _, it in ipairs(tools) do
        if npc:getPrimaryHandItem() ~= it and npc:getSecondaryHandItem() ~= it then take[#take + 1] = it end
    end
    if #take == 0 then return false end

    local _, _, sq = St.haulTarget(npc)
    if not sq or IsoUtils.DistanceTo(npc:getX(), npc:getY(), sq:getX() + 0.5, sq:getY() + 0.5) > PUT_BACK_RANGE then
        return false
    end

    local had = {}
    for _, it in ipairs(take) do
        had[it] = it:getModData().LOS_Haul or false
        it:getModData().LOS_Haul = true
    end
    if not Obj.startStore(id, npc, br, role, now, ctx, "putting tools back") then
        for _, it in ipairs(take) do it:getModData().LOS_Haul = had[it] or nil end
        br.toolReturnAt = now + RETRY_MS
        return false
    end
    br.qolToolTrip = { job = br.storeJob, had = had }
    br.putBack = true
    LOS.log("QOL TOOLS npc=%d takes %d tool(s) back to the storage", id, #take)
    return Obj.storeStep(id, npc, br, role, now, ctx)
end

-- Once the tool trip is over (stored, or given up on the way), tools still in
-- the pack get their old haul flag back so they are not hauled forever.
local function endTrip(npc, br)
    local trip = br.qolToolTrip
    if not trip or (br.storeJob and br.storeJob == trip.job) then return end
    br.qolToolTrip = nil
    local inv = npc:getInventory()
    for it, was in pairs(trip.had) do
        if inv:containsRecursive(it) then it:getModData().LOS_Haul = was or nil end
    end
end

local original = Td.putBack
Td.putBack = function(id, npc, br, rec, role, cur, now, ctx)
    if br and npc then
        local ok, err = pcall(endTrip, npc, br)
        if not ok then print("[LOSQ] tool return error: " .. tostring(err)) end
    end
    if original(id, npc, br, rec, role, cur, now, ctx) then return true end
    if not br then return false end
    -- A trip started here (or left with no putBack flag): step it.
    if br.storeJob then
        if cur and (cur.Type == "LOSLoot" or cur.tag == "store") then return true end
        if cur then return false end
        return Obj.storeStep(id, npc, br, role, now, ctx)
    end
    local ok, r = pcall(sendToolsBack, id, npc, br, role, cur, now, ctx)
    if not ok then
        print("[LOSQ] tool return error: " .. tostring(r))
        return false
    end
    return r
end

print("[LOSQ] tools go back to storage after chores")
return Q
