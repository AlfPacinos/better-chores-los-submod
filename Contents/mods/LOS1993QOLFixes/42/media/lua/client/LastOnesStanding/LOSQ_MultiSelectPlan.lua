-- Better Chores - A Last Ones Standing Submod
-- Multi-select and search in the "Base setup" plan window (storage and beds).

require "ISUI/ISTextEntryBox"
require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_StoragePlan"
require "LastOnesStanding/LOS_UI"
require "LastOnesStanding/LOSQ_Rooms"

local LOS = LastOnesStanding
local W = LOSStoragePlan
local QRooms = LOS.QRooms
if not W or not LOSKitButton or W.qolMultiSelectHooked then return end
W.qolMultiSelectHooked = true

local T = LOS.T or function(s) return s end
local FONT = UIFont.Small
local FH = getTextManager():getFontHeight(FONT)
local PAD = 12
local PLAN_HEADER_H = FH * 2 + 16
local MAX_UNDO = 10
local SELECT_COLOR = { 0.2, 0.9, 0.3 }
local FOUND_COLOR = { 0.95, 0.70, 0.20 }
local STATUS_COLOR = { 0.88, 0.63, 0.19 }
local PRIORITY_COLOR = { 0.98, 0.78, 0.25 }
local ROOM_COLOR = { 0.35, 0.75, 1.0 }
local LEVEL_COLOR = {
    low = { 0.55, 0.75, 0.95 },
    medium = { 0.98, 0.78, 0.25 },
    high = { 1.0, 0.55, 0.15 },
    critical = { 1.0, 0.25, 0.2 },
}
local LEVEL_FILL = { low = 0.06, medium = 0.08, high = 0.11, critical = 0.15 }

local copiedMark = nil
local markUndo, markRedo = {}, {}

local function textW(s) return getTextManager():MeasureStringX(FONT, tostring(s or "")) end

-- Project Zomboid's Lua has no global next() function
local function hasAny(t)
    if type(t) ~= "table" then return false end
    for _ in pairs(t) do return true end
    return false
end

local function fitText(text, maxW)
    text = tostring(text or "")
    if maxW <= 0 then return "" end
    if textW(text) <= maxW then return text end
    local n = #text
    while n > 1 and textW(string.sub(text, 1, n) .. "...") > maxW do n = n - 1 end
    return string.sub(text, 1, n) .. "..."
end

local function roomText(raw)
    local name = LOS.ROOM_NAMES and LOS.ROOM_NAMES[string.lower(tostring(raw or ""))]
    return name and T(name) or tostring(raw or "")
end

local function roomDisplay(win, key)
    local r = win.qolRoomByKey and win.qolRoomByKey[key]
    return QRooms.displayName(key, r and r.raw) or T("Room")
end

local function shrink(width, excess, minWidth)
    local cut = math.min(excess, math.max(0, width - minWidth))
    return width - cut, excess - cut
end

-- search and filter

local function splitTerms(query)
    local terms = {}
    for word in string.gmatch(string.lower(query or ""), "%S+") do
        table.insert(terms, word)
    end
    return terms
end

local function containerHaystack(e)
    local parts = { tostring(e.room or ""), roomText(e.room), tostring(e.key or "") }
    local custom = e.roomKey and QRooms.customName(e.roomKey)
    if custom then parts[#parts + 1] = custom end
    local c = e.obj and e.obj:getContainerByIndex(e.index or 0)
    if c then
        local ctype = c:getType()
        if ctype then
            parts[#parts + 1] = tostring(ctype)
            local title = getTextOrNull("IGUI_ContainerTitle_" .. tostring(ctype))
            if title then parts[#parts + 1] = tostring(title) end
        end
        if c.getCustomName then
            local custom = c:getCustomName()
            if custom then parts[#parts + 1] = tostring(custom) end
        end
        local items = c:getItems()
        if items then
            for i = 0, items:size() - 1 do
                local item = items:get(i)
                if item then
                    if item.getDisplayName then parts[#parts + 1] = tostring(item:getDisplayName()) end
                    if item.getFullType then parts[#parts + 1] = tostring(item:getFullType()) end
                end
            end
        end
    end
    return string.lower(table.concat(parts, " "))
end

local function haystackOf(win, e)
    local cache = win.qolSearchCache
    if not cache then
        cache = {}
        win.qolSearchCache = cache
    end
    local ck = tostring(e.key) .. ":" .. tostring(e.index or 0) .. ":" .. tostring(e.pos or 0)
    local hay = cache[ck]
    if not hay then
        hay = containerHaystack(e)
        cache[ck] = hay
    end
    return hay
end

local function matchesQuery(win, e, terms)
    if #terms == 0 then return true end
    local hay = haystackOf(win, e)
    for _, term in ipairs(terms) do
        if not string.find(hay, term, 1, true) then return false end
    end
    return true
end

local function applyFilters(win)
    local f, all = win.floor, win.qolAllConts
    if not (f and all) then return end
    local terms = splitTerms(win.qolQuery)
    win.qolSearchActive = #terms > 0
    local filtering = win.mode == "storage" and (win.qolFilter ~= nil or win.qolSearchActive)
    if not filtering then
        f.conts, f.at = all, win.qolAllAt
        return
    end
    local conts, at = {}, {}
    local bw = f.bw
    for _, e in ipairs(all) do
        if (not win.qolFilter or e.roomKey == win.qolFilter) and matchesQuery(win, e, terms) then
            table.insert(conts, e)
            at[(e.y - f.y0) * bw + (e.x - f.x0)] = e
        end
    end
    f.conts, f.at = conts, at
end

-- marks are copied and compared so undo only records real changes

local function deepCopy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do out[k] = deepCopy(v) end
    return out
end

local function sameMarks(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do
        if not sameMarks(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

local function snapshotMarks()
    return deepCopy(LOS.Storage.marks() or {})
end

-- Undo/redo keep only what one change touched: { [key] = { b = before, a = after } }.
-- Undoing puts back just those marks, so marks made since (here or through the
-- right-click menu) are left alone.
local function deltaOf(before, after)
    local d, any = {}, false
    for k, v in pairs(before) do
        if not sameMarks(v, after[k]) then d[k] = { b = deepCopy(v), a = deepCopy(after[k]) }; any = true end
    end
    for k, v in pairs(after) do
        if before[k] == nil then d[k] = { b = nil, a = deepCopy(v) }; any = true end
    end
    return any and d or nil
end

-- Keep the container's own name in step with its mark, as the original's
-- rename() does: only a name the mark itself set is changed or cleared.
local function syncName(was, now)
    local at = now or was
    if type(at) ~= "table" or not (at.x and LOS.Storage.boxOfMark) then return end
    local ok, obj, c = pcall(LOS.Storage.boxOfMark, at)
    if not (ok and obj and c) then return end
    local current = c:getCustomName()
    local oldName = type(was) == "table" and was.named or nil
    local newName = type(now) == "table" and now.named or nil
    if current ~= nil and current ~= oldName then return end
    if newName then
        c:setCustomName(newName)
    elseif oldName then
        obj:getModData()[c:getType() .. "_customContainerName"] = nil
    end
end

local function applyDelta(delta, side)
    local marks = LOS.Storage.marks()
    if not (marks and delta) then return end
    for k, e in pairs(delta) do
        local was = marks[k]
        marks[k] = deepCopy(e[side])
        syncName(was, marks[k])
    end
end

local function pushStack(stack, entry)
    table.insert(stack, 1, entry)
    while #stack > MAX_UNDO do table.remove(stack) end
end

local function recordUndo(before)
    local d = deltaOf(before, snapshotMarks())
    if not d then return end
    pushStack(markUndo, d)
    markRedo = {}
end

local function markChange(fn)
    local before = snapshotMarks()
    fn()
    if sameMarks(before, snapshotMarks()) then return false end
    recordUndo(before)
    return true
end

local function doMarkUndo()
    if #markUndo == 0 then return false end
    local d = table.remove(markUndo, 1)
    applyDelta(d, "b")
    pushStack(markRedo, d)
    return true
end

local function doMarkRedo()
    if #markRedo == 0 then return false end
    local d = table.remove(markRedo, 1)
    applyDelta(d, "a")
    pushStack(markUndo, d)
    return true
end

local function refresh(win)
    win.nextScan = 0
    win:relayout()
end

-- selection helpers

local function selectedEntries(win)
    local out = {}
    local f = win.floor
    if not (f and f.conts and win.qolSelected) then return out end
    for _, e in ipairs(f.conts) do
        if win.qolSelected[e.key] then table.insert(out, e) end
    end
    return out
end

local function selectedBeds(win)
    local out = {}
    if not (win.qolSelectedBeds and win.floor and win.floor.beds) then return out end
    for _, b in ipairs(win.floor.beds) do
        if win.qolSelectedBeds[b.key] then table.insert(out, b) end
    end
    return out
end

local function selectionCount(win)
    if win.mode == "beds" then return #selectedBeds(win) end
    return #selectedEntries(win)
end

local function multiTitle(win)
    local label = win.mode == "beds" and T("Select several beds") or T("Select several")
    return (win.qolMultiOn and "[x] " or "[  ] ") .. label
end

local function allSelected(sel, pred)
    if #sel == 0 then return false end
    for _, e in ipairs(sel) do
        local m = LOS.Storage.markOf(e.obj, e.index or 0)
        if not (m and pred(m)) then return false end
    end
    return true
end

local function onMulti(win)
    win.qolMultiOn = not win.qolMultiOn
    if not win.qolMultiOn then
        win.qolSelected = {}
        win.qolSelectedBeds = {}
    end
    win:relayout()
end

-- storage actions

local function selectAll(win)
    win.qolSelected = {}
    local f = win.floor
    if f and f.conts then
        for _, e in ipairs(f.conts) do win.qolSelected[e.key] = true end
    end
    win:relayout()
end

local function selectUnmarked(win)
    local f = win.floor
    if not (f and f.conts) then return end
    for _, e in ipairs(f.conts) do
        local m = LOS.Storage.markOf(e.obj, e.index or 0)
        local marked = m and (m.private or (m.types and hasAny(m.types)))
        if not marked then win.qolSelected[e.key] = true end
    end
    win:relayout()
end

local function selectRoom(win, roomKey)
    local f = win.floor
    if not (roomKey and f and f.conts) then return end
    for _, e in ipairs(f.conts) do
        if e.roomKey == roomKey then win.qolSelected[e.key] = true end
    end
    win:relayout()
end

local function selectByRoom(win)
    local p = win:picked()
    if p and p.roomKey then selectRoom(win, p.roomKey) end
end

local function copyMark(win)
    local p = win:picked()
    if not p then return end
    local m = LOS.Storage.markOf(p.obj, p.index or 0)
    copiedMark = { private = m and m.private or nil, types = {} }
    if m and m.types then
        for k, v in pairs(m.types) do copiedMark.types[k] = v end
    end
end

local function pasteMark(win)
    local sel = selectedEntries(win)
    if not copiedMark or #sel == 0 then return end
    local changed = markChange(function()
        for _, en in ipairs(sel) do
            local index = en.index or 0
            if copiedMark.private then
                LOS.Storage.setPrivate(en.obj, index, true)
            else
                LOS.Storage.clearMark(en.obj, index)
                for k, v in pairs(copiedMark.types) do
                    if v then LOS.Storage.mark(en.obj, index, k, true) end
                end
            end
        end
    end)
    if changed then refresh(win) end
end

local function cleanStale(win)
    local changed = markChange(function()
        local marks = LOS.Storage.marks()
        if not (marks and LOS.Storage.boxOfMark) then return end
        local cell = getCell()
        for k, m in pairs(marks) do
            -- only where the ground is loaded: an unloaded square isn't a missing box
            local loaded = type(m) == "table" and m.x and cell:getGridSquare(m.x, m.y, m.z or 0) ~= nil
            if loaded and not LOS.Storage.boxOfMark(m) then
                local was = m
                marks[k] = nil
                -- the box is gone, but clear a name the mark set on anything left there
                syncName(was, nil)
            end
        end
    end)
    if changed then refresh(win) end
end

local function autoMarkSelected(win)
    local sel = selectedEntries(win)
    if #sel == 0 then return end
    local changed = markChange(function()
        for _, en in ipairs(sel) do
            local index = en.index or 0
            local m = LOS.Storage.markOf(en.obj, index)
            if not (m and m.private) then
                local c = en.obj:getContainerByIndex(index)
                local kinds = {}
                if c and LOS.Storage.typeOf then
                    local items = c:getItems()
                    for i = 0, items:size() - 1 do
                        local k = LOS.Storage.typeOf(items:get(i))
                        if k then kinds[k] = true end
                    end
                end
                if hasAny(kinds) then
                    LOS.Storage.clearMark(en.obj, index)
                    for k in pairs(kinds) do LOS.Storage.mark(en.obj, index, k, true) end
                end
            end
        end
    end)
    if changed then refresh(win) end
end

local function markSelectedRow(win, key)
    local sel = selectedEntries(win)
    local changed = markChange(function()
        local on
        if key == "private" then
            on = not allSelected(sel, function(m) return m.private end)
            for _, en in ipairs(sel) do LOS.Storage.setPrivate(en.obj, en.index or 0, on) end
        else
            on = not allSelected(sel, function(m) return m.types and m.types[key] end)
            for _, en in ipairs(sel) do LOS.Storage.mark(en.obj, en.index or 0, key, on) end
        end
    end)
    if changed then refresh(win) end
end

local function setFilter(win, room)
    win.qolFilter = room
    refresh(win)
end

local function clearFilter(win)
    win.qolFilter = nil
    refresh(win)
end

local function onMarkUndo(win)
    if doMarkUndo() then refresh(win) end
end

local function onMarkRedo(win)
    if doMarkRedo() then refresh(win) end
end

-- room actions

local function setRoomPriority(win, key, level)
    sendClientCommand("LOSQ_Tidy", "SetRoomPriority", { key = key, level = level or "", label = roomDisplay(win, key) })
end

local function priorityTitle(key)
    local level = QRooms.levelOf(key)
    if level then return string.format(T("Tidy priority: %s"), QRooms.levelText(level)) end
    return T("Tidy priority: None")
end

local function addPriorityChoices(menu, win, key)
    local cur = QRooms.levelOf(key)
    local function add(level, text)
        local mark = (cur == level) and "[x] " or "[  ] "
        menu:addOption(mark .. text, win, function(w) setRoomPriority(w, key, level) end)
    end
    for i = #QRooms.LEVELS, 1, -1 do
        local level = QRooms.LEVELS[i]
        add(level, QRooms.levelText(level))
    end
    add(nil, T("None"))
end

-- all containers in a room, even when a filter hides some of them
local function roomEntries(win, key)
    local out = {}
    for _, e in ipairs(win.qolAllConts or {}) do
        if e.roomKey == key then out[#out + 1] = e end
    end
    return out
end

local function roomAllHold(entries, typeKey)
    return allSelected(entries, function(m) return m and m.types and m.types[typeKey] end)
end

local function setRoomType(win, key, typeKey)
    local entries = roomEntries(win, key)
    if #entries == 0 then return end
    local on = not roomAllHold(entries, typeKey)
    local changed = markChange(function()
        for _, en in ipairs(entries) do
            LOS.Storage.mark(en.obj, en.index or 0, typeKey, on)
        end
    end)
    if changed then refresh(win) end
end

local function clearRoomMarks(win, key)
    local entries = roomEntries(win, key)
    if #entries == 0 then return end
    local changed = markChange(function()
        for _, en in ipairs(entries) do
            LOS.Storage.clearMark(en.obj, en.index or 0)
        end
    end)
    if changed then refresh(win) end
end

local function addRoomHolds(menu, win, key)
    local entries = roomEntries(win, key)
    if #entries == 0 then return end
    local root = menu:addOption(T("All storage in this room holds..."), nil, nil)
    local hm = ISContextMenu:getNew(menu)
    menu:addSubMenu(root, hm)
    for _, t in ipairs(LOS.Storage.typesByName()) do
        local typeKey = t[1]
        local mark = roomAllHold(entries, typeKey) and "[x] " or "[  ] "
        hm:addOption(mark .. LOS.Storage.typeLabel(typeKey), win, function(w) setRoomType(w, key, typeKey) end)
    end
    hm:addOption(T("Clear marks for this room"), win, function(w) clearRoomMarks(w, key) end)
end

local function startRename(win, key)
    local box = win.qolRename
    if not (key and box) then return end
    win.qolRoomSel = key
    win.qolRenaming = key
    win.qolRenameMode = win.mode
    box:setText(QRooms.names[key] or "")
    box:setVisible(true)
    box:focus()
    win:relayout()
end

local function cancelRename(win)
    local box = win.qolRename
    win.qolRenaming = nil
    if box then
        if box:isFocused() then box:unfocus() end
        box:setVisible(false)
    end
end

local function commitRename(win)
    local key = win.qolRenaming
    local box = win.qolRename
    if not (key and box) then return end
    local name = box:getText() or ""
    name = string.match(name, "^%s*(.-)%s*$") or ""
    if #name > 32 then name = string.sub(name, 1, 32) end
    win.qolRenaming = nil
    if box:isFocused() then box:unfocus() end
    box:setVisible(false)
    sendClientCommand("LOSQ_Tidy", "RenameRoom", { key = key, name = name })
end

local function clearRoomSel(win)
    win.qolRoomSel = nil
    win:relayout()
end

local function onMore(win)
    if win.mode ~= "storage" then return end
    local menu = ISContextMenu.get(0, getMouseX(), getMouseY())
    local sel = selectedEntries(win)
    local p = win:picked()
    menu:addOption(win.qolFilter and T("Select all shown") or T("Select all on this floor"), win, selectAll)
    menu:addOption(T("Select all unmarked"), win, selectUnmarked)
    if p then
        menu:addOption(T("Select same room as picked"), win, selectByRoom)
        menu:addOption(T("Copy mark from picked"), win, copyMark)
    end
    if #sel > 0 then
        if copiedMark then menu:addOption(T("Paste mark to selected"), win, pasteMark) end
        menu:addOption(T("Auto-mark selected by contents"), win, autoMarkSelected)
        menu:addOption(T("Clear selection"), win, function(w) w.qolSelected = {}; w:relayout() end)
    end
    menu:addOption(T("Clean stale marks"), win, cleanStale)
    if #markUndo > 0 then menu:addOption(T("Undo last mark change"), win, onMarkUndo) end
    if #markRedo > 0 then menu:addOption(T("Redo last mark change"), win, onMarkRedo) end
    if win.mode == "storage" then
        local selKey = win.qolRoomSel
        if selKey and win.qolRoomByKey and win.qolRoomByKey[selKey] then
            local pr = menu:addOption(priorityTitle(selKey), nil, nil)
            local prm = ISContextMenu:getNew(menu)
            menu:addSubMenu(pr, prm)
            addPriorityChoices(prm, win, selKey)
            menu:addOption(T("Rename this room..."), win, function(w) startRename(w, selKey) end)
            addRoomHolds(menu, win, selKey)
            menu:addOption(T("Select containers in this room"), win, function(w) selectRoom(w, selKey) end)
            menu:addOption(T("Clear room selection"), win, clearRoomSel)
        end
        local rooms = win.qolRoomList or {}
        if #rooms > 0 then
            local root = menu:addOption(T("Rooms..."), nil, nil)
            local sm = ISContextMenu:getNew(menu)
            menu:addSubMenu(root, sm)
            for _, r in ipairs(rooms) do
                local key = r.key
                local label = roomDisplay(win, key)
                local lv = QRooms.levelOf(key)
                if lv then label = "[" .. QRooms.levelText(lv) .. "] " .. label end
                local rm = sm:addOption(label, nil, nil)
                local sub = ISContextMenu:getNew(sm)
                sm:addSubMenu(rm, sub)
                addPriorityChoices(sub, win, key)
                addRoomHolds(sub, win, key)
                sub:addOption(T("Rename..."), win, function(w) startRename(w, key) end)
                sub:addOption(T("Select containers in this room"), win, function(w) selectRoom(w, key) end)
                sub:addOption(T("Show only this room"), win, function(w) setFilter(w, key) end)
            end
            if win.qolFilter then sm:addOption(T("Clear filter"), win, clearFilter) end
        end
    end
end

-- beds actions

local function bedToggleSick(win)
    local sel = selectedBeds(win)
    if #sel == 0 then return end
    local allSick = true
    for _, b in ipairs(sel) do
        if not LOS.Beds.isSickBed(b.key) then allSick = false break end
    end
    for _, b in ipairs(sel) do LOS.Beds.setSickBed(b.key, not allSick) end
    refresh(win)
end

-- window hooks

local function layoutSearch(win)
    local s, L = win.qolSearch, win.L
    if not (s and L) then return end
    local visible = win.mode == "storage"
    s:setVisible(visible)
    if not visible then
        if s:isFocused() then s:unfocus() end
        return
    end
    local right = L.panelX + L.panelW - PAD - 4
    local w = math.max(96, math.min(140, math.floor(L.panelW * 0.34)))
    local h = FH + 6
    s:setWidth(w)
    s:setHeight(h)
    s:setX(right - w)
    s:setY(L.panelY + PAD + (FH + 10 - h) / 2)
end

local function renameHint(win)
    return (win.zoom or 1) > 1.001 and string.format(T("x%.1f  wheel: zoom, right-drag: move"), win.zoom) or T("wheel: zoom")
end

local function renameLimits(win)
    local L = win.L
    local zoomLeft = L.planX + L.planW - 8
    if win.zoomButtons then
        local zb = win:zoomButtons()
        if zb and #zb > 0 then
            for _, z in ipairs(zb) do
                if z.x < zoomLeft then zoomLeft = z.x end
            end
        end
    end
    return zoomLeft, textW(renameHint(win)) + 10
end

local function layoutRename(win)
    local box, L = win.qolRename, win.L
    if not (box and L) then return end
    local label = T("Room name:")
    local lx = L.planX + 8 + textW(label) + 6
    local zoomLeft, hintW = renameLimits(win)
    local maxRight = zoomLeft - hintW - 8
    if maxRight - lx < 100 then maxRight = zoomLeft - 10 end
    local w = math.min(220, maxRight - lx)
    if w >= 60 then
        box:setWidth(w)
        box:setHeight(FH + 8)
        box:setX(lx)
        box:setY(L.planY + 4)
        win.qolRenameBar = { x = L.planX + 2, y = L.planY + 2, w = math.max(1, maxRight - (L.planX + 2)), h = FH + 12 }
        return
    end
    -- Not enough room in the header row: place the prompt just below it so the header controls stay clear.
    local maxW = L.planX + L.planW - 8 - lx
    box:setWidth(math.max(40, math.min(260, maxW)))
    box:setHeight(FH + 8)
    box:setX(lx)
    box:setY(L.planY + PLAN_HEADER_H + 4)
    win.qolRenameBar = { x = L.planX + 2, y = L.planY + PLAN_HEADER_H + 2,
        w = math.min(L.planW - 4, box:getX() + box:getWidth() + 8 - (L.planX + 2)), h = FH + 12 }
end

local function rebuildRoomLabels(win)
    local f = win.floor
    if not (f and win.qolRoomList) then return end
    local labels = {}
    for _, r in ipairs(win.qolRoomList) do
        local text = QRooms.labelOf(r.key, r.raw)
        if text and text ~= "" then
            if QRooms.levelOf(r.key) then text = "* " .. text end
            table.insert(labels, { text = text, x = r.sx / r.n + 0.5, y = r.sy / r.n + 0.5, w = r.x2 - r.x1 + 1 })
        end
    end
    f.labels = labels
end

local function scanRooms(win)
    local f, b = win.floor, win.base
    local list, byKey, tiles, tkey = {}, {}, {}, {}
    if f and b and QRooms then
        local cell = getCell()
        local z = f.z
        local bw, x0, y0 = f.bw, f.x0, f.y0
        LOS.eachTile(b.parts, function(x, y)
            local sq = cell:getGridSquare(x, y, z)
            local room = sq and sq.getRoom and sq:getRoom()
            if room then
                local key = QRooms.roomKeyOfRoom(room, z)
                if key then
                    local raw = room.getName and room:getName() or nil
                    local r = byKey[key]
                    if not r then
                        r = { key = key, raw = tostring(raw or ""), sx = 0, sy = 0, n = 0, x1 = x, x2 = x, y1 = y, y2 = y }
                        byKey[key] = r
                        list[#list + 1] = r
                    end
                    r.sx, r.sy, r.n = r.sx + x, r.sy + y, r.n + 1
                    r.x1, r.x2 = math.min(r.x1, x), math.max(r.x2, x)
                    r.y1, r.y2 = math.min(r.y1, y), math.max(r.y2, y)
                    local tx, ty = x - x0, y - y0
                    if tx >= 0 and ty >= 0 and tx < bw then
                        local idx = ty * bw + tx
                        local tl = tiles[key]
                        if not tl then tl = {}; tiles[key] = tl end
                        tl[idx] = true
                        tkey[idx] = key
                    end
                end
            end
            return false
        end)
    end
    table.sort(list, function(a, b2)
        local la = roomDisplay(win, a.key)
        local lb = roomDisplay(win, b2.key)
        if la == lb then return tostring(a.key) < tostring(b2.key) end
        return la < lb
    end)
    win.qolRoomList, win.qolRoomByKey, win.qolRoomTiles, win.qolRoomAtTile = list, byKey, tiles, tkey
    win.qolRoomShapes = {}
    win.qolMainAt = nil
    if win.qolRoomSel and not byKey[win.qolRoomSel] then win.qolRoomSel = nil end
    if f and f.conts then
        local bw2, x0b, y0b = f.bw, f.x0, f.y0
        for _, e in ipairs(f.conts) do
            local idx = (e.y - y0b) * bw2 + (e.x - x0b)
            e.roomKey = tkey[idx]
        end
    end
    rebuildRoomLabels(win)
end

local originalCreate = W.createChildren
function W:createChildren()
    originalCreate(self)
    self.qolMultiOn = false
    self.qolSelected = {}
    self.qolSelectedBeds = {}
    self.qolFilter = nil
    self.qolQuery = ""
    self.qolSearchActive = false
    self.qolRoomSel = nil
    self.qolRenaming = nil
    self.qolRoomList = {}
    self.qolRoomByKey = {}
    self.qolRoomTiles = {}
    self.qolRoomShapes = {}
    self.qolRoomAtTile = {}
    self.qolRoomVersion = nil
    local player = getSpecificPlayer(0)
    local keys = player and player:getModData().LOS_PlanSel
    if type(keys) == "table" then
        for _, k in ipairs(keys) do self.qolSelected[k] = true end
        -- a selection brought back from last time comes with multi-select on, so it
        -- can be seen, counted and changed (not just highlighted)
        if #keys > 0 then self.qolMultiOn = true end
    end
    local h = self.bClear:getHeight()
    self.bMulti = LOSKitButton:new(0, 0, 100, h, multiTitle(self), self, onMulti)
    self.bMore = LOSKitButton:new(0, 0, 100, h, T("More..."), self, onMore)
    for _, b in ipairs({ self.bMulti, self.bMore }) do
        b:initialise()
        b:instantiate()
        self:addChild(b)
    end
    local search = ISTextEntryBox:new("", 0, 0, 100, FH + 6)
    search.font = FONT
    search:initialise()
    search:instantiate()
    search.backgroundColor = { r = 0.08, g = 0.09, b = 0.10, a = 0.95 }
    search.borderColor = { r = 0.45, g = 0.45, b = 0.45, a = 0.8 }
    search:setClearButton(true)
    search:setPlaceholderText(T("Search..."))
    search:setPlaceholderTextRGBA(0.55, 0.55, 0.55, 1)
    search:setTextRGBA(0.95, 0.95, 0.95, 1)
    search:setMaxTextLength(60)
    search:setTooltip(T("Search a container, room, or item name"))
    search:setVisible(false)
    self:addChild(search)
    self.qolSearch = search
    local ren = ISTextEntryBox:new("", 0, 0, 160, FH + 8)
    ren.font = FONT
    ren:initialise()
    ren:instantiate()
    ren.backgroundColor = { r = 0.08, g = 0.09, b = 0.10, a = 0.95 }
    ren.borderColor = { r = 0.75, g = 0.6, b = 0.25, a = 0.9 }
    ren:setClearButton(true)
    ren:setPlaceholderText(T("Room name, Enter to save"))
    ren:setPlaceholderTextRGBA(0.55, 0.55, 0.55, 1)
    ren:setTextRGBA(0.95, 0.95, 0.95, 1)
    ren:setMaxTextLength(32)
    ren:setVisible(false)
    ren.onCommandEntered = function(box) commitRename(self) end
    self:addChild(ren)
    self.qolRename = ren
    sendClientCommand("LOSQ_Tidy", "RequestRooms", {})
    self:relayout()
end

local originalRelayout = W.relayout
function W:relayout()
    originalRelayout(self)
    layoutSearch(self)
    layoutRename(self)
    if not (self.bMulti and self.bMore) then return end
    if self.mode ~= "storage" and self.mode ~= "beds" then
        self.bMulti:setVisible(false)
        self.bMore:setVisible(false)
        return
    end
    self.bMulti:setVisible(true)
    self.bMulti:setTitle(multiTitle(self))
    local L = self.L
    local gap = 6
    local left = self.bClear:getX()
    local right = L.panelX + L.panelW - PAD
    local y = self.bClear:getY()
    local showMore = self.mode == "storage"
    local clearW = math.max(48, textW(self:clearTitle()) + 16)
    local multiW = math.max(48, textW(multiTitle(self)) + 16)
    local moreW = showMore and math.max(36, textW(T("More...")) + 16) or 0
    local closeW = 44
    local gaps = (showMore and 3 or 2) * gap
    local excess = clearW + multiW + moreW + closeW + gaps - (right - left)
    if excess > 0 then
        clearW, excess = shrink(clearW, excess, 40)
        multiW, excess = shrink(multiW, excess, 40)
        if showMore then moreW, excess = shrink(moreW, excess, 28) end
        closeW, excess = shrink(closeW, excess, 28)
    end
    local x = left
    self.bClear:setWidth(clearW)
    self.bClear:setX(x)
    self.bClear:setY(y)
    x = x + clearW + gap
    self.bMulti:setWidth(multiW)
    self.bMulti:setX(x)
    self.bMulti:setY(y)
    x = x + multiW + gap
    self.bMore:setVisible(showMore)
    if showMore then
        self.bMore:setWidth(moreW)
        self.bMore:setX(x)
        self.bMore:setY(y)
        x = x + moreW + gap
    end
    self.bClose:setX(x)
    self.bClose:setY(y)
    self.bClose:setWidth(closeW)
end

local function roomAtClick(win, x, y)
    local f, L = win.floor, win.L
    if not (f and L and f.tile and f.bw and win.qolRoomAtTile) then return nil end
    if x < L.planX or y < L.planY or x >= L.planX + L.planW or y >= L.planY + L.planH then return nil end
    local tx = math.floor((x - f.ox) / f.tile)
    local ty = math.floor((y - f.oy) / f.tile)
    if tx < 0 or ty < 0 or tx >= f.bw or ty >= f.bh then return nil end
    return win.qolRoomAtTile[ty * f.bw + tx]
end

local originalMouseDown = W.onMouseDown
function W:onMouseDown(x, y)
    if y < self:titleBarHeight() then return originalMouseDown(self, x, y) end
    self:bringToTop()
    if self.qolRename and self.qolRename:isVisible() then
        local bx, by = self.qolRename:getX(), self.qolRename:getY()
        local bw, bh = self.qolRename:getWidth(), self.qolRename:getHeight()
        if not (x >= bx and x < bx + bw and y >= by and y < by + bh) then
            cancelRename(self)
        end
    end
    if self.L and self.floor and self:zoomClick(x, y) then return true end
    if self.mode == "beds" and self.qolMultiOn then
        local bed = self:bedAt(x, y)
        if bed then
            self.qolSelectedBeds[bed.key] = not self.qolSelectedBeds[bed.key] or nil
            -- the panel shows pickedBed: keep it on a bed that is still selected,
            -- so a row clicked in the panel acts on the bed it shows
            if self.qolSelectedBeds[bed.key] then
                self.pickedBed = bed.key
            else
                local sel = selectedBeds(self)
                self.pickedBed = sel[1] and sel[1].key or bed.key
            end
            self.nextScan = 0
            return true
        end
        local key = self:rowAt(x, y)
        if key then
            local sel = selectedBeds(self)
            if #sel > 1 then
                local kind = string.match(key, "^(%a+):")
                if kind == "sick" then
                    bedToggleSick(self)
                    return true
                end
                -- any other row (a person, "keep this one for me"...) acts on the bed
                -- the panel is showing, as with one bed selected
                return originalMouseDown(self, x, y)
            elseif #sel == 1 then
                self.pickedBed = sel[1].key
                local result = originalMouseDown(self, x, y)
                self.nextScan = 0
                return result
            end
        end
    elseif self.mode == "storage" and self.qolMultiOn then
        local e = self:tileAt(x, y)
        if e then
            self.pickedKey = e.key
            self.qolSelected[e.key] = not self.qolSelected[e.key] or nil
            return true
        end
        local key = self:rowAt(x, y)
        if key and #selectedEntries(self) > 0 then
            markSelectedRow(self, key)
            return true
        end
        local rk = roomAtClick(self, x, y)
        if rk then
            self.qolRoomSel = (self.qolRoomSel ~= rk) and rk or nil
            self.pickedKey = nil
            return true
        end
    end
    if self.mode == "storage" then
        if not self:tileAt(x, y) and not self:rowAt(x, y) then
            local rk = roomAtClick(self, x, y)
            if rk then
                if self.qolRoomSel ~= rk then
                    self.qolRoomSel = rk
                    self.pickedKey = nil
                end
            elseif self.qolRoomSel then
                self.qolRoomSel = nil
            end
        end
        local before = snapshotMarks()
        local result = originalMouseDown(self, x, y)
        self.qolMainAt = nil
        if not sameMarks(before, snapshotMarks()) then recordUndo(before) end
        return result
    end
    return originalMouseDown(self, x, y)
end

-- A room's outline and fill as runs of tiles, worked out once per room (the
-- cache is dropped by scanRooms) and kept in tile units, so zoom and pan only
-- change where they are drawn: one rect per run instead of up to five per tile.
local function roomShape(win, f, key)
    local tiles = win.qolRoomTiles and win.qolRoomTiles[key]
    if not tiles then return nil end
    win.qolRoomShapes = win.qolRoomShapes or {}
    local shape = win.qolRoomShapes[key]
    if shape then return shape end
    local bw = f.bw
    local idxs = {}
    for idx in pairs(tiles) do idxs[#idxs + 1] = idx end
    table.sort(idxs)
    shape = { fill = {}, top = {}, bottom = {}, left = {}, right = {} }
    -- horizontal runs: the fill, and the top and bottom edges
    local function addRow(list, test)
        local run = nil
        for _, idx in ipairs(idxs) do
            local tx, ty = idx % bw, math.floor(idx / bw)
            if test(idx, tx) then
                if run and run.ty == ty and run.tx + run.n == tx then
                    run.n = run.n + 1
                else
                    run = { tx = tx, ty = ty, n = 1 }
                    list[#list + 1] = run
                end
            else
                run = nil
            end
        end
    end
    addRow(shape.fill, function() return true end)
    addRow(shape.top, function(idx) return not tiles[idx - bw] end)
    addRow(shape.bottom, function(idx) return not tiles[idx + bw] end)
    -- vertical runs: the left and right edges
    local cols = {}
    for i, idx in ipairs(idxs) do cols[i] = idx end
    table.sort(cols, function(a, b2)
        local ca, cb = a % bw, b2 % bw
        if ca ~= cb then return ca < cb end
        return a < b2
    end)
    local function addCol(list, test)
        local run = nil
        for _, idx in ipairs(cols) do
            local tx, ty = idx % bw, math.floor(idx / bw)
            if test(idx, tx) then
                if run and run.tx == tx and run.ty + run.n == ty then
                    run.n = run.n + 1
                else
                    run = { tx = tx, ty = ty, n = 1 }
                    list[#list + 1] = run
                end
            else
                run = nil
            end
        end
    end
    addCol(shape.left, function(idx, tx) return tx == 0 or not tiles[idx - 1] end)
    addCol(shape.right, function(idx, tx) return tx == bw - 1 or not tiles[idx + 1] end)
    win.qolRoomShapes[key] = shape
    return shape
end

local function drawRoomShape(win, f, key, fillColor, fillA, borderColor)
    local shape = roomShape(win, f, key)
    if not shape then return end
    local t, ox, oy = f.tile, f.ox, f.oy
    local bt = math.max(1, math.min(2, math.floor(t / 4)))
    local r, g, b = borderColor[1], borderColor[2], borderColor[3]
    if fillA and fillA > 0 then
        for _, run in ipairs(shape.fill) do
            win:drawRect(ox + run.tx * t + 1, oy + run.ty * t + 1, math.max(1, run.n * t - 2), math.max(1, t - 2),
                fillA, fillColor[1], fillColor[2], fillColor[3])
        end
    end
    for _, run in ipairs(shape.top) do
        win:drawRect(ox + run.tx * t, oy + run.ty * t, run.n * t, bt, 1, r, g, b)
    end
    for _, run in ipairs(shape.bottom) do
        win:drawRect(ox + run.tx * t, oy + run.ty * t + t - bt, run.n * t, bt, 1, r, g, b)
    end
    for _, run in ipairs(shape.left) do
        win:drawRect(ox + run.tx * t, oy + run.ty * t, bt, run.n * t, 1, r, g, b)
    end
    for _, run in ipairs(shape.right) do
        win:drawRect(ox + run.tx * t + t - bt, oy + run.ty * t, bt, run.n * t, 1, r, g, b)
    end
end

local function drawRoomLabels(win, f)
    if not (f and f.labels) then return end
    local t, ox, oy = f.tile, f.ox, f.oy
    if not (t and ox and oy) then return end
    for _, l in ipairs(f.labels) do
        local w = textW(l.text)
        if w + 6 <= l.w * t and t >= 8 then
            win:drawText(l.text, ox + (l.x - f.x0) * t - w / 2, oy + (l.y - f.y0) * t - FH / 2, 0.44, 0.46, 0.49, 1, FONT)
        end
    end
end

local function drawHighlights(win)
    local L, f = win.L, win.floor
    if not (L and f and f.tile) then return end
    local sel = win.mode == "beds" and win.qolSelectedBeds or win.qolSelected
    local hasSel = hasAny(sel)
    local found = win.mode == "storage" and win.qolSearchActive
    local showRooms = win.mode == "storage" and win.qolRoomList and #win.qolRoomList > 0
    local roomSel = win.mode == "storage" and win.qolRoomSel or nil
    local anyRoomPri = false
    if showRooms then
        for _, r in ipairs(win.qolRoomList) do
            if QRooms.levelOf(r.key) then anyRoomPri = true break end
        end
    end
    if not hasSel and not found and not roomSel and not anyRoomPri then return end
    win:setStencilRect(L.planX + 1, L.planY + PLAN_HEADER_H, L.planW - 2, L.planH - PLAN_HEADER_H - 1)
    local t, ox, oy = f.tile, f.ox, f.oy
    if showRooms then
        local selLevel = roomSel and QRooms.levelOf(roomSel) or nil
        for _, r in ipairs(win.qolRoomList) do
            local lv = QRooms.levelOf(r.key)
            if lv and r.key ~= roomSel then
                local col = LEVEL_COLOR[lv]
                drawRoomShape(win, f, r.key, col, LEVEL_FILL[lv], col)
            end
        end
        if roomSel then
            local edge = selLevel and LEVEL_COLOR[selLevel] or ROOM_COLOR
            drawRoomShape(win, f, roomSel, ROOM_COLOR, 0.20, edge)
        end
    end
    if not hasSel and not found then
        drawRoomLabels(win, f)
        win:clearStencilRect()
        return
    end
    if win.mode == "storage" then
        for _, e in ipairs(f.conts or {}) do
            local x, y = ox + (e.x - f.x0) * t, oy + (e.y - f.y0) * t
            if found then
                win:drawRectBorder(x - 1, y - 1, t + 2, t + 2, 1, FOUND_COLOR[1], FOUND_COLOR[2], FOUND_COLOR[3])
            end
            if hasSel and sel[e.key] then
                win:drawRect(x + 1, y + 1, math.max(1, t - 2), math.max(1, t - 2), 0.25, SELECT_COLOR[1], SELECT_COLOR[2], SELECT_COLOR[3])
                win:drawRectBorder(x - 2, y - 2, t + 4, t + 4, 1, SELECT_COLOR[1], SELECT_COLOR[2], SELECT_COLOR[3])
            end
        end
    elseif hasSel then
        for _, bed in ipairs(f.beds or {}) do
            if sel[bed.key] then
                local x, y = ox + (bed.x1 - f.x0) * t, oy + (bed.y1 - f.y0) * t
                local w, h = (bed.x2 - bed.x1 + 1) * t, (bed.y2 - bed.y1 + 1) * t
                win:drawRectBorder(x - 2, y - 2, w + 4, h + 4, 1, SELECT_COLOR[1], SELECT_COLOR[2], SELECT_COLOR[3])
            end
        end
    end
    drawRoomLabels(win, f)
    win:clearStencilRect()
end

local function drawStatus(win)
    local L = win.L
    if not L then return end
    local parts = {}
    if win.mode == "storage" and win.qolFilter then
        parts[#parts + 1] = T("Room: ") .. roomDisplay(win, win.qolFilter)
    end
    if win.mode == "storage" and win.qolSearchActive then
        local n = win.floor and win.floor.conts and #win.floor.conts or 0
        parts[#parts + 1] = n == 0 and T("No matches") or string.format(T("%d found"), n)
    end
    if win.qolMultiOn then
        local n = selectionCount(win)
        if n > 0 then parts[#parts + 1] = string.format(T("%d selected"), n) end
    end
    if win.mode == "storage" and win.qolRoomSel then
        local name = roomDisplay(win, win.qolRoomSel)
        local lv = QRooms.levelOf(win.qolRoomSel)
        if lv then
            parts[#parts + 1] = string.format(T("Selected room: %s (%s)"), name, QRooms.levelText(lv))
        else
            parts[#parts + 1] = string.format(T("Selected room: %s"), name)
        end
    end
    if #parts == 0 then return end
    local right = L.panelX + L.panelW - PAD - 12
    if win.qolSearch and win.qolSearch:isVisible() then right = win.qolSearch:getX() - 8 end
    local left = L.panelX + PAD + 12 + 72
    local text = fitText(table.concat(parts, ", "), right - left)
    win:drawText(text, right - textW(text), L.panelY + PAD + 5,
        STATUS_COLOR[1], STATUS_COLOR[2], STATUS_COLOR[3], 1, FONT)
end

local originalDraw = W.draw
function W:draw()
    originalDraw(self)
    if self.mode ~= "storage" and self.mode ~= "beds" then return end
    local L, f = self.L, self.floor
    if not (L and f) then return end
    drawHighlights(self)
    -- keep the main-storage star visible above room-priority fills
    if self.mode == "storage" and f.conts and f.tile then
        local St = LOS.Storage
        local t, ox, oy = f.tile, f.ox, f.oy
        local inset = math.max(1, math.floor(t * 0.15))
        local s = math.max(3, t - inset * 2)
        -- which containers are main storage: worked out again only when the list
        -- changes, after a click, or every half second, not for each frame
        local now = getTimestampMs()
        if self.qolMainFor ~= f.conts or not self.qolMainAt or now - self.qolMainAt > 500 then
            local mains = {}
            for _, e in ipairs(f.conts) do
                local isMain = St.mainOf(e.obj, e.index or 0)
                if not isMain and e.obj and e.obj.getModData then
                    local md = e.obj:getModData()
                    if md and md.LOS_GroupStorage then isMain = true end
                end
                if isMain then mains[#mains + 1] = e end
            end
            self.qolMains, self.qolMainFor, self.qolMainAt = mains, f.conts, now
        end
        -- inside the plan area only, so a main storage scrolled out of view does
        -- not draw over the header, the zoom buttons or the panel
        self:setStencilRect(L.planX + 1, L.planY + PLAN_HEADER_H, L.planW - 2, L.planH - PLAN_HEADER_H - 1)
        for _, e in ipairs(self.qolMains) do
            local x = ox + (e.x - f.x0) * t + inset
            local y = oy + (e.y - f.y0) * t + inset
            self:mainBox(x, y, s)
        end
        self:clearStencilRect()
    end
    drawStatus(self)
    if self.mode == "storage" and f.conts and #f.conts == 0 and (self.qolFilter or self.qolSearchActive) then
        local text = T("No containers match.")
        self:drawRect(L.planX + 2, L.planY + L.planH - FH - 16, L.planW - 4, FH + 12, 1, 0.07, 0.078, 0.09)
        self:drawText(text, L.planX + (L.planW - textW(text)) / 2, L.planY + L.planH - FH - 10,
            STATUS_COLOR[1], STATUS_COLOR[2], STATUS_COLOR[3], 1, FONT)
    end
    local bar = self.qolRenameBar
    if self.qolRename and self.qolRename:isVisible() and bar then
        self:drawRect(bar.x, bar.y, bar.w, bar.h, 0.96, 0.07, 0.078, 0.09)
        self:drawRectBorder(bar.x, bar.y, bar.w, bar.h, 1, PRIORITY_COLOR[1], PRIORITY_COLOR[2], PRIORITY_COLOR[3])
        self:drawText(T("Room name:"), bar.x + 6, bar.y + 5, PRIORITY_COLOR[1], PRIORITY_COLOR[2], PRIORITY_COLOR[3], 1, FONT)
    end
end

local originalPrerender = W.prerender
function W:prerender()
    -- the mode tabs are buttons, so the window's own click handler never sees a
    -- tab change: drop a half-done room rename when the tab is switched
    if self.qolRenaming and self.mode ~= self.qolRenameMode then cancelRename(self) end
    if self.mode == "storage" and QRooms.version ~= self.qolRoomVersion then
        self.qolRoomVersion = QRooms.version
        self.qolSearchCache = nil
        rebuildRoomLabels(self)
        applyFilters(self)
    end
    if self.qolSearch then
        local q = self.qolSearch:getText() or ""
        if q ~= self.qolQuery then
            self.qolQuery = q
            applyFilters(self)
        end
    end
    originalPrerender(self)
end

local originalScan = W.scan
function W:scan()
    originalScan(self)
    local f = self.floor
    if not (f and f.conts) then return end
    self.qolAllConts, self.qolAllAt = f.conts, f.at
    self.qolSearchCache = nil
    self.qolRoomVersion = QRooms.version
    scanRooms(self)
    if self.qolFilter and not (self.qolRoomByKey and self.qolRoomByKey[self.qolFilter]) then
        self.qolFilter = nil
        self:relayout()
    end
    applyFilters(self)
end

local originalClose = W.close
function W:close()
    if self.qolSearch and self.qolSearch:isFocused() then self.qolSearch:unfocus() end
    if self.qolRename then
        if self.qolRename:isFocused() then self.qolRename:unfocus() end
        self.qolRename:setVisible(false)
    end
    local player = getSpecificPlayer(0)
    if player and self.qolSelected then
        local keys = {}
        for k in pairs(self.qolSelected) do table.insert(keys, k) end
        player:getModData().LOS_PlanSel = keys
    end
    originalClose(self)
end

print("[LOSQ] plan multi-select and search loaded.")
