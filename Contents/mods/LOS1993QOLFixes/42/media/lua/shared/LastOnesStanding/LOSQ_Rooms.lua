-- Better Chores - room identity, custom room names and room tidy priority (shared).
require "LastOnesStanding/LOS_Core"

local LOS = LastOnesStanding
local Q = {}
if LOS.QRooms then return LOS.QRooms end
LOS.QRooms = Q

Q.names = {}
Q.priority = {}
Q.version = 0

Q.LEVELS = { "low", "medium", "high", "critical" }
Q.LEVEL_RANK = { low = 1, medium = 2, high = 3, critical = 4 }
Q.LEVEL_TEXT = { low = "Low", medium = "Medium", high = "High", critical = "Critical" }

function Q.normalizeLevel(v)
    if v == true then return "medium" end
    if type(v) == "string" and Q.LEVEL_RANK[v] then return v end
    return nil
end

function Q.levelOf(key)
    if key == nil then return nil end
    return Q.normalizeLevel(Q.priority[key])
end

function Q.levelText(level)
    local label = Q.LEVEL_TEXT[level]
    if not label then return tostring(level or "") end
    return (LOS.T and LOS.T(label)) or label
end

-- A room is named by its definition rectangle and floor, so two rooms with the
-- same game name (two "bedroom" rooms, for example) stay separate.
function Q.roomKeyOfRoom(room, z)
    if not room then return nil end
    local def = room.getRoomDef and room:getRoomDef()
    if def and def.getX and def.getY then
        local ok, x, y = pcall(function() return def:getX(), def:getY() end)
        if ok and x ~= nil and y ~= nil then
            return string.format("%d,%d,%d", x, y, z or 0)
        end
    end
    local name = room.getName and room:getName()
    if name ~= nil and tostring(name) ~= "" then return "name:" .. tostring(name) end
    return nil
end

function Q.roomKeyOfSquare(sq)
    if not (sq and sq.getRoom) then return nil end
    local room = sq:getRoom()
    if not room then return nil end
    local z = (sq.getZ and sq:getZ()) or 0
    return Q.roomKeyOfRoom(room, z)
end

-- Default room name, the same way the base mod names rooms.
function Q.baseLabel(raw)
    if raw == nil then return nil end
    local low = string.lower(tostring(raw))
    if low == "" then return nil end
    local mapped = LOS.ROOM_NAMES and LOS.ROOM_NAMES[low]
    if not mapped then return nil end
    return (LOS.T and LOS.T(mapped)) or mapped
end

function Q.customName(key)
    if key == nil then return nil end
    local n = Q.names[key]
    if type(n) == "string" and n ~= "" then return n end
    return nil
end

-- Name for a plan label: custom name or a known game room name; nil for other rooms.
function Q.labelOf(key, raw)
    local n = Q.customName(key)
    if n then return n end
    return Q.baseLabel(raw)
end

-- Name for menus and status lines: never nil when raw exists.
function Q.displayName(key, raw)
    local label = Q.labelOf(key, raw)
    if label and label ~= "" then return label end
    if raw ~= nil and tostring(raw) ~= "" then return tostring(raw) end
    return nil
end

-- Copy only valid keys and levels; older saves may hold true for an "on" room.
function Q.cleanPriority(src)
    local out = {}
    for k, v in pairs(src or {}) do
        local level = Q.normalizeLevel(v)
        if type(k) == "string" and k ~= "" and level then out[k] = level end
    end
    return out
end

function Q.apply(data)
    local names = {}
    if type(data) == "table" then
        for k, v in pairs(data.names or {}) do
            if type(k) == "string" and k ~= "" and type(v) == "string" and v ~= "" then names[k] = v end
        end
        Q.priority = Q.cleanPriority(data.priority)
    else
        Q.priority = {}
    end
    Q.names = names
    Q.version = (Q.version or 0) + 1
end

return Q
