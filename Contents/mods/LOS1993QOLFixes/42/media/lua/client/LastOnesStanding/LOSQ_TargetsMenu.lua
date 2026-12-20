-- Better Chores - A Last Ones Standing Submod
-- Adds "Materials to keep on hand" to the "Your base" right-click menu, next
-- to the original "Food to keep on hand", to set the stock targets of
-- LOSQ_Targets (logs, planks, bottles of water).

require "LastOnesStanding/LOS_BaseTool"

local LOS = LastOnesStanding
local Bt = LOS.BaseTool
if not Bt or Bt.LOSQ_targetsMenu then return end
Bt.LOSQ_targetsMenu = true

local function baseLabel()
    return getTextOrNull("ContextMenu_LOS_Base") or LOS.T("Your base")
end

-- Run the base menu builder and catch the "Your base" submenu as it is added.
-- Only the one context menu is wrapped, so other add-ons keep working.
local function buildMenu(original, context, player, worldObjects)
    local label = baseLabel()
    local sub = nil
    if not (context and context.addSubMenu) then return nil end
    local origAddSubMenu = context.addSubMenu
    context.addSubMenu = function(self, option, menu)
        if option and option.name == label then sub = menu end
        return origAddSubMenu(self, option, menu)
    end
    local ok, err = pcall(original, context, player, worldObjects)
    context.addSubMenu = origAddSubMenu
    if not ok then
        print("[LOSQ] targets menu: base builder failed: " .. tostring(err))
        return nil
    end
    return sub
end

local function setTarget(key, n) LOS.QTargets.set(key, n) end

local original = Bt.addMenu
function Bt.addMenu(context, player, worldObjects)
    local ok, err = pcall(function()
        local sub = buildMenu(original, context, player, worldObjects)
        if not (context and player) then return end
        local Tg = LOS.QTargets
        if not (Tg and LOS.Storage and LOS.Storage.base and LOS.Storage.base()) then return end
        if not sub then
            print("[LOSQ] materials menu: base submenu not found")
            return
        end
        local mopt = sub:addOption(LOS.T("Materials to keep on hand"), nil, nil)
        local mm = ISContextMenu:getNew(sub)
        sub:addSubMenu(mopt, mm)
        for _, k in ipairs(Tg.KINDS) do
            local kopt = mm:addOption(Tg.line(k.key), nil, nil)
            local km = ISContextMenu:getNew(mm)
            mm:addSubMenu(kopt, km)
            local current = Tg.get(k.key)
            for _, n in ipairs(k.options) do
                km:addOption((n == current and "[x] " or "[  ] ") .. tostring(n), k.key, setTarget, n)
            end
            km:addOption((current <= 0 and "[x] " or "[  ] ") .. LOS.T("No limit"), k.key, setTarget, 0)
        end
    end)
    if not ok then print("[LOSQ] materials menu failed: " .. tostring(err)) end
end
