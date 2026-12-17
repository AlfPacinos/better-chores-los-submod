-- Better Chores - boxed supplies other than cans.
-- A sealed box is a normal item. The game opens it with a recipe into loose
-- items. This helper lists the useful boxes the submod knows, with the recipe
-- and the items inside (full type and count).

require "LastOnesStanding/LOS_Core"

local LOS = LastOnesStanding
local B = {}
if LOS.QBoxes then return LOS.QBoxes end
LOS.QBoxes = B

-- use: what the contents are for
-- recipe: the game recipe that opens the box
-- outputs: full type and count of the contents
B.BOXES = {
    ["Base.DuctTapeBox"] = { use = "ducttape", recipe = "UnpackBox12",
        outputs = { { type = "Base.DuctTape", n = 12 } } },
    ["Base.BandageBox"] = { use = "bandage", recipe = "UnpackBox12",
        outputs = { { type = "Base.Bandage", n = 12 } } },
    ["Base.AdhesiveBandageBox"] = { use = "bandage", recipe = "UnpackBoxOfAdhesiveBandages",
        outputs = { { type = "Base.Bandaid", n = 24 } } },
    ["Base.AntibioticsBox"] = { use = "antibiotics", recipe = "UnpackBox12",
        outputs = { { type = "Base.Antibiotics", n = 12 } } },
    ["Base.SutureNeedleBox"] = { use = "suture", recipe = "UnpackBox12",
        outputs = { { type = "Base.SutureNeedle", n = 12 } } },
    ["Base.CottonBallsBox"] = { use = "medical", recipe = "UnpackBox12",
        outputs = { { type = "Base.CottonBalls", n = 12 } } },
    ["Base.ColdpackBox"] = { use = "medical", recipe = "UnpackBox6",
        outputs = { { type = "Base.Coldpack", n = 6 } } },
    ["Base.BoxOfJars"] = { use = "jars", recipe = "OpenBoxOfJars",
        outputs = { { type = "Base.EmptyJar", n = 6 }, { type = "Base.JarLid", n = 6 } } },
    ["Base.BatteryBox"] = { use = "battery", recipe = "UnpackBox12",
        outputs = { { type = "Base.Battery", n = 12 } } },
    ["Base.NailsCarton"] = { use = "nails", recipe = "OpenCarton12",
        outputs = { { type = "Base.NailsBox", n = 12 } } },
}

local infos = {}

function B.info(item)
    if not (item and item.getFullType) then return nil end
    local ft = item:getFullType()
    local known = infos[ft]
    if known ~= nil then
        if known == false then return nil end
        return known
    end
    infos[ft] = false
    local spec = B.BOXES[ft]
    if not spec then return nil end
    local sm = getScriptManager and getScriptManager() or nil
    local recipe = sm and sm.getCraftRecipe and sm:getCraftRecipe(spec.recipe) or nil
    if not recipe then return nil end
    local total = 0
    for _, o in ipairs(spec.outputs) do total = total + (o.n or 1) end
    local info = { recipe = recipe, recipeName = spec.recipe, use = spec.use, outputs = spec.outputs, n = total }
    infos[ft] = info
    return info
end

return B
