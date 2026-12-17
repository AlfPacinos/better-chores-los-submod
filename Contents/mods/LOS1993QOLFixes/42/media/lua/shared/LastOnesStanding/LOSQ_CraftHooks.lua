-- Better Chores - mark items that are in use by a crafting action so the tidy
-- scan leaves them alone. Sets LOS_Crafting on the items for the duration of
-- the action and clears it when the action stops or finishes.
require "TimedActions/ISCraftAction"
require "Entity/TimedActions/ISHandcraftAction"
require "TimedActions/ISAddItemInRecipe"

if _G.LOSQ_CraftHooksHooked then return end
_G.LOSQ_CraftHooksHooked = true

local function markItem(it)
    if not it then return end
    pcall(function()
        local md = it:getModData()
        md.LOS_InUse = true
        md.LOS_Crafting = true
        if it.transmitModData then pcall(it.transmitModData, it) end
    end)
end

local function unmarkItem(it)
    if not it then return end
    pcall(function()
        local md = it:getModData()
        md.LOS_InUse = nil
        md.LOS_Crafting = nil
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

-- ISCraftAction: the base item plus the items the recipe will consume.
if ISCraftAction then
    local origStart = ISCraftAction.start
    ISCraftAction.start = function(self)
        if origStart then origStart(self) end
        local marked = {}
        if self.item then table.insert(marked, self.item) end
        if self.containers and self.recipe and RecipeManager and RecipeManager.getAvailableItemsNeeded then
            local ok, items = pcall(RecipeManager.getAvailableItemsNeeded, self.recipe, self.character, self.containers, self.item, nil)
            if ok and items then
                for i = 0, items:size() - 1 do table.insert(marked, items:get(i)) end
            end
        end
        self.LOS_CraftMarked = marked
        markList(marked)
    end
    local origStop = ISCraftAction.stop
    ISCraftAction.stop = function(self)
        unmarkAction(self)
        if origStop then origStop(self) end
    end
    local origPerform = ISCraftAction.perform
    ISCraftAction.perform = function(self)
        unmarkAction(self)
        if origPerform then origPerform(self) end
    end
end

-- ISHandcraftAction: the input items plus the recipe-at-hand item.
if ISHandcraftAction then
    local origStart = ISHandcraftAction.start
    ISHandcraftAction.start = function(self)
        if origStart then origStart(self) end
        local marked = {}
        if self.items then
            for i = 0, self.items:size() - 1 do table.insert(marked, self.items:get(i)) end
        end
        if self.recipeItem then table.insert(marked, self.recipeItem) end
        self.LOS_CraftMarked = marked
        markList(marked)
    end
    local origStop = ISHandcraftAction.stop
    ISHandcraftAction.stop = function(self)
        unmarkAction(self)
        if origStop then origStop(self) end
    end
    local origPerform = ISHandcraftAction.perform
    ISHandcraftAction.perform = function(self)
        unmarkAction(self)
        if origPerform then origPerform(self) end
    end
end

-- ISAddItemInRecipe: the base item and the ingredient being added.
if ISAddItemInRecipe then
    local origStart = ISAddItemInRecipe.start
    ISAddItemInRecipe.start = function(self)
        if origStart then origStart(self) end
        local marked = {}
        if self.baseItem then table.insert(marked, self.baseItem) end
        if self.usedItem then table.insert(marked, self.usedItem) end
        self.LOS_CraftMarked = marked
        markList(marked)
    end
    local origStop = ISAddItemInRecipe.stop
    ISAddItemInRecipe.stop = function(self)
        unmarkAction(self)
        if origStop then origStop(self) end
    end
    local origPerform = ISAddItemInRecipe.perform
    ISAddItemInRecipe.perform = function(self)
        unmarkAction(self)
        if origPerform then origPerform(self) end
    end
end

print("[LOSQ] craft hooks loaded")
return true