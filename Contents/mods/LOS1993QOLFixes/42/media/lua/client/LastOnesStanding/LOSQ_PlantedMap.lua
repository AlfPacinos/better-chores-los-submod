-- Better Chores - A Last Ones Standing Submod
-- The base map's Farm tab only draws crops inside the farm plots you marked.
-- Crops already growing elsewhere (planted by you before marking a plot, or
-- outside any plot) are now drawn too, in the same colours. Furrows dug outside
-- a plot are drawn as dug earth. Hooks LOSStoragePlan:scanFarm and :drawPlots.

require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_StoragePlan"

local LOS = LastOnesStanding
local W = LOSStoragePlan
if not W or W.qolPlantedHooked then return end
W.qolPlantedHooked = true

-- the original's crop colours (LOS_StoragePlan.lua), so the same crop looks the same

local CROP_COLORS = {
    Barley = { 0.78, 0.66, 0.31 }, Basil = { 0.31, 0.62, 0.32 }, BellPepper = { 0.81, 0.31, 0.25 }, BlackSage = { 0.42, 0.45, 0.55 },
    BroadleafPlantain = { 0.42, 0.58, 0.30 }, Broccoli = { 0.24, 0.55, 0.35 }, Cabbages = { 0.55, 0.75, 0.42 }, Carrots = { 0.91, 0.54, 0.20 },
    Cauliflower = { 0.85, 0.83, 0.75 }, Chamomile = { 0.93, 0.90, 0.55 }, Chives = { 0.55, 0.45, 0.70 }, Cilantro = { 0.45, 0.70, 0.40 },
    Comfrey = { 0.50, 0.40, 0.65 }, CommonMallow = { 0.80, 0.55, 0.75 }, Corn = { 0.90, 0.80, 0.29 }, Cucumber = { 0.35, 0.66, 0.31 },
    Flax = { 0.45, 0.60, 0.85 }, Garlic = { 0.84, 0.82, 0.86 }, Greenpeas = { 0.47, 0.74, 0.33 }, Habanero = { 0.95, 0.45, 0.15 },
    Hemp = { 0.35, 0.55, 0.28 }, Hops = { 0.60, 0.75, 0.35 }, Jalapeno = { 0.30, 0.60, 0.25 }, Kale = { 0.25, 0.49, 0.29 },
    Lavender = { 0.62, 0.50, 0.85 }, Leek = { 0.65, 0.80, 0.55 }, LemonGrass = { 0.75, 0.85, 0.40 }, Lettuce = { 0.64, 0.84, 0.37 },
    Marigold = { 0.95, 0.65, 0.15 }, Mint = { 0.40, 0.80, 0.60 }, Onion = { 0.79, 0.60, 0.36 }, Oregano = { 0.40, 0.55, 0.35 },
    Parsley = { 0.30, 0.70, 0.35 }, Poppies = { 0.85, 0.25, 0.25 }, Potatoes = { 0.66, 0.54, 0.37 }, Pumpkin = { 0.87, 0.50, 0.16 },
    Radishes = { 0.85, 0.28, 0.44 }, Rosemary = { 0.35, 0.50, 0.45 }, Roses = { 0.85, 0.30, 0.45 }, Rye = { 0.70, 0.60, 0.35 },
    Sage = { 0.55, 0.62, 0.50 }, Soybeans = { 0.72, 0.72, 0.40 }, Spinach = { 0.18, 0.56, 0.36 }, Strawberryplant = { 0.90, 0.25, 0.30 },
    SugarBeets = { 0.61, 0.25, 0.44 }, Sunflower = { 0.95, 0.80, 0.20 }, SweetPotato = { 0.78, 0.41, 0.23 }, Thyme = { 0.50, 0.60, 0.40 },
    Tobacco = { 0.55, 0.45, 0.25 }, Tomato = { 0.84, 0.25, 0.20 }, Turnip = { 0.73, 0.54, 0.79 }, Watermelon = { 0.30, 0.70, 0.45 },
    Wheat = { 0.85, 0.75, 0.42 }, WildGarlic = { 0.75, 0.80, 0.70 }, Zucchini = { 0.41, 0.66, 0.27 },
}
local CROP_SPARE = { { 0.55, 0.70, 0.45 }, { 0.70, 0.55, 0.35 }, { 0.60, 0.50, 0.75 }, { 0.75, 0.70, 0.40 }, { 0.45, 0.65, 0.70 } }
local DUG = { 0.36, 0.27, 0.19 }
local function cropColor(key)
    local c = CROP_COLORS[key]
    if c then return c end
    local n = 0
    for i = 1, #key do n = n + string.byte(key, i) end
    return CROP_SPARE[n % #CROP_SPARE + 1]
end

-- Every crop on the map's floor that isn't inside a marked plot.
local function loosePlants()
    local out = {}
    local sys = SFarmingSystem and SFarmingSystem.instance
    if not (sys and LOS.Farm) then return out end
    for i = 1, sys:getLuaObjectCount() do
        local p = sys:getLuaObjectByIndex(i)
        if p and not LOS.Farm.plotAt(p.x, p.y, p.z) then
            local state = nil
            if p.state == "plow" then state = "dug"
            elseif p:isAlive() then state = (p.nbOfGrow or 0) >= 3 and "growing" or "sown" end
            if state then out[#out + 1] = { x = p.x, y = p.y, z = p.z or 0, state = state, kind = p.typeOfSeed } end
        end
    end
    return out
end

local scanFarm = W.scanFarm
function W:scanFarm(now)
    scanFarm(self, now)
    self.qolPlants = nil
    if self.mode == "farm" then
        local ok, list = pcall(loosePlants)
        if ok then self.qolPlants = list end
    end
end

local drawPlots = W.drawPlots
function W:drawPlots(ox, oy, t)
    local f, L = self.floor, self.L
    if f and L and self.qolPlants then
        local inset = t >= 6 and 1 or 0
        local s = t - inset * 2
        for _, e in ipairs(self.qolPlants) do
            local tx, ty = ox + (e.x - f.x0) * t + inset, oy + (e.y - f.y0) * t + inset
            if e.z == f.z and tx >= L.planX and ty >= L.planY and tx + s <= L.planX + L.planW and ty + s <= L.planY + L.planH then
                if e.state == "dug" then
                    self:drawRect(tx, ty, s, s, 1, DUG[1], DUG[2], DUG[3])
                else
                    local c = cropColor(tostring(e.kind))
                    self:drawRect(tx, ty, s, s, e.state == "growing" and 1 or 0.5, c[1], c[2], c[3])
                end
            end
        end
    end
    return drawPlots(self, ox, oy, t)
end
