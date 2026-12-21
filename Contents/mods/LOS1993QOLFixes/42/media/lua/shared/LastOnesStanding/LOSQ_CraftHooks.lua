-- Better Chores - mark items that are in use by a crafting action so the tidy
-- scan leaves them alone. Sets LOS_InUse and LOS_Crafting on the items for the
-- duration of the action and clears both when the action stops or finishes.
require "TimedActions/ISCraftAction"
require "Entity/TimedActions/ISHandcraftAction"
require "TimedActions/ISAddItemInRecipe"

if _G.LOSQ_CraftHooksHooked then return end
_G.LOSQ_CraftHooksHooked = true

-- The flags are saved with the item. If the game is saved or quit mid-craft they
-- would stay forever, so each is stamped with this play session; a flag from an
-- earlier session is stale and cleared when it is next looked at.
local SESSION = tostring(getTimestampMs()) .. ":" .. tostring(ZombRand(1000000))
function LOSQ_ClearStaleCraft(md)
    if md and (md.LOS_InUse or md.LOS_Crafting) and md.LOS_CraftSession ~= SESSION then
        md.LOS_InUse, md.LOS_Crafting, md.LOS_CraftSession = nil, nil, nil
    end
    return md
end

local function markItem(it)
    if not it then return end
    pcall(function()
        local md = it:getModData()
        md.LOS_InUse = true
        md.LOS_Crafting = true
        md.LOS_CraftSession = SESSION
        if it.transmitModData then pcall(it.transmitModData, it) end
    end)
end

local function unmarkItem(it)
    if not it then return end
    pcall(function()
        local md = it:getModData()
        md.LOS_InUse = nil
        md.LOS_Crafting = nil
        md.LOS_CraftSession = nil
        if it.transmitModData then pcall(it.transmitModData, it) end
    end)
end

local function markList(list)
    for _, it in ipairs(list or {}) do markItem(it) end
end

local function unmarkAction(self)
    if self.LOS_CraftMarked then
        for _, it in ipairs(self.LOS_CraftMarked) do unmarkItem(it) end
        self.LOS_CraftMarked = nil
    end
end

local function hookAction(action, collect)
    if not action then return end
    local origStart = action.start
    -- Marked before the original start, so a start that stops the action at once
    -- (stop/perform run inside it) clears the flags instead of leaving them set.
    action.start = function(self)
        self.LOS_CraftEnded = nil
        local marked = collect(self) or {}
        self.LOS_CraftMarked = marked
        markList(marked)
        local r
        if origStart then r = origStart(self) end
        if not self.LOS_CraftEnded and self.LOS_CraftMarked then
            -- items the original start set up
            local had = {}
            for _, it in ipairs(self.LOS_CraftMarked) do had[it] = true end
            for _, it in ipairs(collect(self) or {}) do
                if not had[it] then
                    markItem(it)
                    table.insert(self.LOS_CraftMarked, it)
                end
            end
        end
        return r
    end
    local origStop = action.stop
    action.stop = function(self)
        self.LOS_CraftEnded = true
        unmarkAction(self)
        if origStop then return origStop(self) end
    end
    local origPerform = action.perform
    action.perform = function(self)
        self.LOS_CraftEnded = true
        unmarkAction(self)
        if origPerform then return origPerform(self) end
    end
end

-- ISCraftAction: the base item plus the items the recipe will consume.
hookAction(ISCraftAction, function(self)
    local marked = {}
    if self.item then table.insert(marked, self.item) end
    if self.containers and self.recipe and RecipeManager and RecipeManager.getAvailableItemsNeeded then
        local ok, items = pcall(RecipeManager.getAvailableItemsNeeded, self.recipe, self.character, self.containers, self.item, nil)
        if ok and items then
            for i = 0, items:size() - 1 do table.insert(marked, items:get(i)) end
        end
    end
    return marked
end)

-- ISHandcraftAction: the input items plus the recipe-at-hand item.
hookAction(ISHandcraftAction, function(self)
    local marked = {}
    if self.items then
        for i = 0, self.items:size() - 1 do table.insert(marked, self.items:get(i)) end
    end
    if self.recipeItem then table.insert(marked, self.recipeItem) end
    return marked
end)

-- ISAddItemInRecipe: the base item and the ingredient being added.
hookAction(ISAddItemInRecipe, function(self)
    local marked = {}
    if self.baseItem then table.insert(marked, self.baseItem) end
    if self.usedItem then table.insert(marked, self.usedItem) end
    return marked
end)

print("[LOSQ] craft hooks loaded")
return true