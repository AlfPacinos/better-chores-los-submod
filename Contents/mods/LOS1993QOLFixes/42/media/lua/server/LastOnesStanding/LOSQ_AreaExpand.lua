require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_Storage"

local LOS = LastOnesStanding
local St = LOS.Storage
if not St or St.expandArea then return end

local function touches(p, x1, y1, x2, y2)
    return x2 + 1 >= p.x1 and x1 - 1 <= p.x2 and y2 + 1 >= p.y1 and y1 - 1 <= p.y2
end

local function inside(p, x1, y1, x2, y2)
    return x1 >= p.x1 and y1 >= p.y1 and x2 <= p.x2 and y2 <= p.y2
end

local function area(p)
    return (p.x2 - p.x1 + 1) * (p.y2 - p.y1 + 1)
end

-- The smallest rectangle around both parts, but only when the two parts
-- together fill it and they overlap or touch. Then the two parts are one
-- plain rectangle and can become a single part.
local function unionRect(a, b)
    local x1, y1 = math.min(a.x1, b.x1), math.min(a.y1, b.y1)
    local x2, y2 = math.max(a.x2, b.x2), math.max(a.y2, b.y2)
    local ix = math.min(a.x2, b.x2) - math.max(a.x1, b.x1) + 1
    local iy = math.min(a.y2, b.y2) - math.max(a.y1, b.y1) + 1
    local overlap = (ix > 0 and iy > 0) and (ix * iy) or 0
    local touch = a.x2 + 1 >= b.x1 and b.x2 + 1 >= a.x1 and a.y2 + 1 >= b.y1 and b.y2 + 1 >= a.y1
    local whole = (x2 - x1 + 1) * (y2 - y1 + 1)
    if touch and area(a) + area(b) - overlap == whole then
        return { x1 = x1, y1 = y1, x2 = x2, y2 = y2 }
    end
    return nil
end

local function mergeParts(b)
    local merged = false
    local again = true
    while again do
        again = false
        for i = 1, #b.parts - 1 do
            for j = i + 1, #b.parts do
                local r = unionRect(b.parts[i], b.parts[j])
                if r then
                    b.parts[i] = r
                    table.remove(b.parts, j)
                    merged = true
                    again = true
                    break
                end
            end
            if again then break end
        end
    end
    local p = b.parts[1]
    b.x1, b.y1, b.x2, b.y2 = p.x1, p.y1, p.x2, p.y2
    for i = 2, #b.parts do
        p = b.parts[i]
        b.x1, b.y1 = math.min(b.x1, p.x1), math.min(b.y1, p.y1)
        b.x2, b.y2 = math.max(b.x2, p.x2), math.max(b.y2, p.y2)
    end
    if merged then
        print(string.format("[LOSQ] expand: merged -> %d part(s), %d,%d to %d,%d", #b.parts, b.x1, b.y1, b.x2, b.y2))
    else
        print(string.format("[LOSQ] expand: no merge -> %d part(s), %d,%d to %d,%d", #b.parts, b.x1, b.y1, b.x2, b.y2))
    end
end

-- Add only the marked rectangle to the base. Existing parts stay unchanged,
-- so the result can have any shape. Parts that form one rectangle merge.
function St.expandArea(x1, y1, x2, y2)
    local b = St.base()
    if not b then print("[LOSQ] expand: no base"); return false end
    x1, x2 = math.min(x1, x2), math.max(x1, x2)
    y1, y2 = math.min(y1, y2), math.max(y1, y2)
    print(string.format("[LOSQ] expand: rect %d,%d to %d,%d; parts=%d", x1, y1, x2, y2, #b.parts))

    local hit = false
    local alreadyInside = false
    for _, p in ipairs(b.parts) do
        if inside(p, x1, y1, x2, y2) then alreadyInside = true end
        if touches(p, x1, y1, x2, y2) then hit = true end
    end
    if alreadyInside then print("[LOSQ] expand: already inside"); return false end
    if not hit then print("[LOSQ] expand: does not touch base"); return false end
    if not St.addArea(x1, y1, x2, y2) then print("[LOSQ] expand: base full"); return false end
    print(string.format("[LOSQ] expand: added; parts=%d", #(St.base() or b).parts))
    mergeParts(St.base() or b)
    return true
end

local function onClientCommand(module, command, player, args)
    if module ~= "LOSQ_AreaExpand" or command ~= "expand" then return end
    args = args or {}
    local x1, y1, x2, y2 = tonumber(args.x1), tonumber(args.y1), tonumber(args.x2), tonumber(args.y2)
    if not (x1 and y1 and x2 and y2) then return end
    x1, y1, x2, y2 = math.floor(x1), math.floor(y1), math.floor(x2), math.floor(y2)
    local w, h = math.abs(x2 - x1) + 1, math.abs(y2 - y1) + 1
    if w > St.BASE_MAX or h > St.BASE_MAX then
        if player and player.setHaloNote then player:setHaloNote("Area too large", 255, 120, 90, 2.5) end
        return
    end
    if LOS.Undo and LOS.Undo.setCurrentPlayer then LOS.Undo.setCurrentPlayer(player) end
    local ok = St.expandArea(x1, y1, x2, y2) == true
    if LOS.Undo and LOS.Undo.setCurrentPlayer then LOS.Undo.setCurrentPlayer(nil) end
    if player then
        sendServerCommand(player, "LOSQ_AreaExpand", "result", { ok = ok, w = w, h = h })
    end
end
Events.OnClientCommand.Add(onClientCommand)

if LOS.Undo and LOS.Undo.wrapExpand then LOS.Undo.wrapExpand() end
