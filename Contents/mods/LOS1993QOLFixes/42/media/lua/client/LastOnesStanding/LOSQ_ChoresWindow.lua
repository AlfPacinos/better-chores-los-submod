-- Better Chores - A Last Ones Standing Submod
-- "Who's doing what": one list of your group, each survivor's job or chore right
-- now, and why they are stuck when they are (waiting on your answer about
-- materials, keeping quiet at night or with zombies near, a spot they can't
-- reach...). Right-click > Your base > Who's doing what. Single player: it reads
-- the survivors' state directly, as the original's group window does.
require "ISUI/ISCollapsableWindow"
require "ISUI/ISScrollingListBox"
require "LastOnesStanding/LOS_Core"
require "LastOnesStanding/LOS_BaseTool"
require "LastOnesStanding/LOSQ_Status"

local LOS = LastOnesStanding
local Bt = LOS.BaseTool

LOSQChoresWindow = ISCollapsableWindow:derive("LOSQChoresWindow")
local W = LOSQChoresWindow
local QC = LOS.QChores or {}
LOS.QChores = QC

local FONT = UIFont.Small
local FH = getTextManager():getFontHeight(FONT)
local PAD = 8
local ROW_H = FH * 3 + PAD * 2
local REFRESH_MS = 1000

local CHORE_LABEL = {
    tidy = "Putting things away",
    clean = "Cleaning the base",
    walls = "Building walls",
    barricade = "Boarding up windows",
    salvage = "Taking furniture apart",
    cook = "Cooking food before it spoils",
    water = "Filling spare water bottles",
    wood = "Chopping wood",
    planks = "Sawing planks",
}

local function T(s) return LOS.T and LOS.T(s) or s end

local function faction()
    local O = LOS.Orders
    return O and O.playerFaction and O.playerFaction() or nil
end

-- What the survivor is doing, in a few words.
local function doingOf(id, rec, npc, br)
    if rec.travelling then return T("Coming back to you") end
    local order = LOS.Orders and LOS.Orders.of and LOS.Orders.of(rec).kind or nil
    local text = order and LOS.OrderKinds and LOS.OrderKinds.doing and T(LOS.OrderKinds.doing(order)) or "?"
    if br then
        if br.chore and CHORE_LABEL[br.chore] then
            local chore = T(CHORE_LABEL[br.chore])
            if br.chore ~= order then text = br.pitching and (text .. ", " .. T("pitching in") .. ": " .. chore) or (T("Between jobs") .. ": " .. chore) end
        elseif br.state and br.state ~= order and br.state ~= "idle" and LOS.StateNames and LOS.StateNames.of then
            local named = LOS.StateNames.of(br.state)
            if named then text = (T(named):gsub("^%l", string.upper)) end
        end
    end
    if not npc then text = text .. " (" .. T("away") .. ")" end
    return text
end

-- Why they are stuck, or nil.
local function stuckOf(id, f)
    local q = f and f.matAsk
    if q and q.by == id then
        return string.format(T("Waiting for your answer: out of %s (Talk menu)"), T(q.label or q.key or "materials"))
    end
    return LOS.QStatus and LOS.QStatus.get(id) or nil
end

local function gather()
    local f = faction()
    local rows = {}
    for _, id in ipairs(f and f.members or {}) do
        local rec = LOS.Records and LOS.Records.get(id)
        if rec and rec.role == "companion" and not rec.lost then
            local npc = LOS.Bodies and LOS.Bodies.byId[id]
            if npc and npc:isDead() then npc = nil end
            local br = npc and LOS.Brain and LOS.Brain.state and LOS.Brain.state[id] or nil
            rows[#rows + 1] = {
                id = id,
                name = string.format("%s %s", tostring(rec.forename or "?"), tostring(rec.surname or "")),
                doing = doingOf(id, rec, npc, br),
                stuck = stuckOf(id, f),
            }
        end
    end
    table.sort(rows, function(a, b)
        if (a.stuck ~= nil) ~= (b.stuck ~= nil) then return a.stuck ~= nil end
        return a.name < b.name
    end)
    return rows
end

local function headline()
    local Q = LOS.QQuiet
    if Q and Q.isNight and Q.isNight() then return T("Night: loud work (chopping, sawing, building) waits for daylight") end
    return nil
end

-- Window ------------------------------------------------------------------------

function W:new(x, y, w, h)
    local o = ISCollapsableWindow.new(self, x, y, w, h)
    o.title = T("Who's doing what")
    o.resizable = true
    o.minimumWidth, o.minimumHeight = 320, 160
    o.nextRefresh = 0
    return o
end

function W:createChildren()
    ISCollapsableWindow.createChildren(self)
    local top = self:titleBarHeight() + FH + PAD
    self.list = ISScrollingListBox:new(0, top, self.width, self.height - top - 8)
    self.list:initialise()
    self.list:instantiate()
    self.list.itemheight = ROW_H
    self.list.font = FONT
    self.list.drawBorder = true
    self.list.doDrawItem = W.drawRow
    self:addChild(self.list)
end

function W:refresh()
    local keep = self.list.selected
    self.list:clear()
    for _, t in ipairs(gather()) do self.list:addItem(t.name, t) end
    if #self.list.items == 0 then self.list:addItem("", { empty = true }) end
    self.list.selected = math.min(keep or 1, #self.list.items)
    self.head = headline()
end

function W:prerender()
    ISCollapsableWindow.prerender(self)
    local top = self:titleBarHeight() + FH + PAD
    self.list:setX(0)
    self.list:setY(top)
    self.list:setWidth(self.width)
    self.list:setHeight(math.max(ROW_H, self.height - top - 8))
    local now = getTimestampMs()
    if now >= self.nextRefresh then
        self.nextRefresh = now + REFRESH_MS
        self:refresh()
    end
end

function W:render()
    ISCollapsableWindow.render(self)
    local y = self:titleBarHeight() + 4
    if self.head then
        self:drawText(self.head, PAD, y, 1, 0.8, 0.45, 1, FONT)
    else
        self:drawText(T("Stuck survivors are listed first."), PAD, y, 0.7, 0.7, 0.7, 1, FONT)
    end
end

function W.drawRow(list, y, item, alt)
    local t = item.item
    local w = list:getWidth()
    if alt then list:drawRect(0, y, w, ROW_H, 0.15, 0.3, 0.3, 0.3) end
    list:drawRectBorder(0, y, w, ROW_H, 0.4, 0.4, 0.4, 0.4)
    if t.empty then
        list:drawText(T("Nobody in your group yet."), PAD, y + PAD, 0.8, 0.8, 0.8, 1, FONT)
        return y + ROW_H
    end
    list:drawText(t.name, PAD, y + PAD - 2, 1, 1, 1, 1, FONT)
    list:drawText(t.doing, PAD, y + PAD - 2 + FH, 0.75, 0.75, 0.75, 1, FONT)
    if t.stuck then
        list:drawText(t.stuck, PAD, y + PAD - 2 + FH * 2, 1, 0.6, 0.3, 1, FONT)
    else
        list:drawText(T("Getting on with it"), PAD, y + PAD - 2 + FH * 2, 0.5, 0.8, 0.5, 1, FONT)
    end
    return y + ROW_H
end

function W:close()
    ISCollapsableWindow.close(self)
    self:removeFromUIManager()
    if QC.window == self then QC.window = nil end
end

function QC.toggle()
    if QC.window then
        QC.window:close()
        return
    end
    local w, h = math.floor(FH * 30), math.floor(ROW_H * 5 + FH * 3)
    local x = math.floor((getCore():getScreenWidth() - w) / 2)
    local y = math.floor((getCore():getScreenHeight() - h) / 3)
    local win = W:new(x, y, w, h)
    win:initialise()
    win:addToUIManager()
    win:setVisible(true)
    QC.window = win
end

-- Menu entry: right-click > Your base > Who's doing what ------------------------

if Bt and Bt.addMenu and not Bt.LOSQ_choresWindow then
    Bt.LOSQ_choresWindow = true
    local function baseLabel() return getTextOrNull("ContextMenu_LOS_Base") or T("Your base") end
    local original = Bt.addMenu
    function Bt.addMenu(context, player, worldObjects)
        local sub = nil
        local label = baseLabel()
        local origAddSubMenu = context and context.addSubMenu
        if origAddSubMenu then
            context.addSubMenu = function(self, option, menu)
                if option and option.name == label then sub = menu end
                return origAddSubMenu(self, option, menu)
            end
        end
        local ok, err = pcall(original, context, player, worldObjects)
        if origAddSubMenu then context.addSubMenu = origAddSubMenu end
        if not ok then error(err, 0) end
        if sub and faction() then sub:addOption(T("Who's doing what"), nil, QC.toggle) end
    end
end

return QC
