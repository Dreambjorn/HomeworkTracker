-- HomeworkTracker - UI
local addonName, addon = ...

-- Constants
local TITLE_BAR_HEIGHT = 21
local GREAT_VAULT_ICON_GAP = 4
local GREAT_VAULT_TOOLTIP_METHODS = {
    "AddRaidCompletionInfoToGameTooltip",
    "AddTopRunsToTooltip",
    "GetRaidName",
    "HandlePreviewMythicRewardTooltip",
    "HandlePreviewPvPRewardTooltip",
    "HandlePreviewRaidRewardTooltip",
    "HandlePreviewWorldRewardTooltip",
    "HasMultipleRaidInstances",
    "IsCompletedAtHeroicLevel",
    "ShowIncompleteTooltip",
    "ShowPreviewItemTooltip",
}

-- Right inset per title alignment; center and right line up with the rows below
local TITLE_RIGHT_INSET = { LEFT = -4, CENTER = -25, RIGHT = -26 }

-- Header anchor per alignment; center and right follow the visible bar, not the row
local HEADER_ANCHORS = {
    LEFT   = { "TOPLEFT", 5 },
    CENTER = { "TOP", 2 },
    RIGHT  = { "TOPRIGHT", -1 },
}

-- Manage container pool
local ROW_ELEMENT_POOLS = { "crestElements", "preyElements", "abundanceElements", "vaultElements" }
local allRows = {}
local containerPool = {}
local headerPool = {}

-- Hide GameTooltip only if this frame or a child owns it, never someone else's
local function HideTooltipFor(frame)
    ---@type Frame?
    local tempOwner = GameTooltip:GetOwner()
    while tempOwner do
        if tempOwner == frame then
            GameTooltip:Hide()
            return
        end
        if not tempOwner.GetParent then return end
        tempOwner = tempOwner:GetParent()
    end
end

-- Width at thickest outline, so icons never shift
local function StableStringWidth(fs)
    addon:SetFont(fs, nil, nil, "THICKOUTLINE")
    local widest = fs:GetStringWidth()
    addon:SetFont(fs)
    return math.max(widest, fs:GetStringWidth())
end

-- Fixed outline for icons drawn as text
local function SetGlyphFont(fs)
    addon:SetFont(fs, nil, nil, "NONE")
end

-- Hold the name off an icon group; a spacer in the text would come out too narrow
local function ReserveValueWidth(bar, width)
    bar.__reserved = width
    bar.timeText:SetText("")
    bar.nameText:SetPoint("RIGHT", bar.timeText, "LEFT", -6 - width, 0)
end

-- Anchor a row's name; both sides share one Y so they stay on the same baseline
local function PlaceName(row, x)
    local textY = (row.__hasBar and -8 or 0) + addon:GetTextOffset("textY")
    row.nameText:SetPoint(row.__hasBar and "BOTTOMLEFT" or "LEFT", row, row.__hasBar and "TOPLEFT" or "LEFT", x, textY)
    return textY
end

-- Move a region that hangs from a single anchor
local function ShiftX(region, delta)
    local point, relativeTo, relativePoint, x, y = region:GetPoint()
    region:SetPoint(point, relativeTo, relativePoint, x + delta, y)
end

-- Move an icon group; the other icons hang from its first
local function ShiftIconGroup(row, delta)
    for _, key in ipairs(ROW_ELEMENT_POOLS) do
        local lead = row[key] and row[key][1]
        if lead and lead:IsShown() then ShiftX(lead, delta) end
    end
end

-- Room for one more digit; a countdown changes width between redraws
local function CountdownSpare(row)
    return row._activityKey and math.max(10, addon:GetFontSize()) or 0
end

-- Trade sides: value or icon group on the left, its glyph outermost, name on the right
local function SwapRow(row, left, right, valueX, nameWidth, valueWidth)
    local name, value, glyph = row.nameText, row.timeText, row.glyphText
    local valueEdge = row.__width - 16
    local textY = -8 + addon:GetTextOffset("textY")
    local valueLeft = left - 16 - valueX
    -- The name hangs from the value, so it lets go first
    name:ClearAllPoints()
    if glyph and glyph:IsShown() then
        -- Currency art sits 2 px left of its own box
        valueLeft, left = valueLeft + 2, left + 2
        local _, _, _, _, glyphY = glyph:GetPoint()
        glyph:ClearAllPoints()
        glyph:SetPoint("BOTTOMLEFT", row, "TOPLEFT", left, glyphY)
        glyph:SetJustifyH("LEFT")
    end
    -- Hung by its left edge, so a countdown changing width stays put
    value:ClearAllPoints()
    value:SetPoint("BOTTOMLEFT", row, "TOPLEFT", valueLeft, textY)
    value:SetJustifyH("LEFT")
    -- One anchor and its own width: between two anchors the client kept the name on the left
    name:SetPoint("BOTTOMRIGHT", row, "TOPRIGHT", right - 16, textY)
    -- Nothing re-cuts this name when a countdown grows, so it leaves that room now
    local room = valueEdge + right - valueLeft - valueWidth - math.max(2, CountdownSpare(row))
    name:SetWidth(nameWidth > room and math.max(1, room) or 0)
    -- Zero means natural width, so a name with no room left hides instead
    name:SetShown(room > 0)
    ShiftIconGroup(row, left - addon:GetTextOffset("textRightX") - valueEdge + (row.__reserved or 0))
end

-- Hold the text offsets to the free space in each row, so name and value never meet
function addon:FitRowText(first)
    local swap = HomeworkTrackerDB.swapRowText
    local left, right = self:GetTextOffset("textLeftX"), self:GetTextOffset("textRightX")
    if not swap and left == 0 and right >= 0 then return end
    for i = first, #self.sections do
        local row = self.sections[i]
        if row.__poolType ~= "header" then
            local _, _, _, valueX = row.timeText:GetPoint()
            local nameWidth = math.ceil(row.nameText:GetUnboundedStringWidth())
            local valueWidth = row.__reserved or math.ceil(row.timeText:GetUnboundedStringWidth())
            -- 6 px gap plus 4 spare; an exact fit still truncates in game
            local free = row.__width + valueX - right - 10 - nameWidth - valueWidth - CountdownSpare(row)
            free = math.max(0, free)

            local fitLeft = math.min(left, free)
            local fitRight = math.max(right, fitLeft - free)
            local delta = fitRight - right
            if swap then
                SwapRow(row, fitLeft, fitRight, valueX - right, nameWidth, valueWidth)
            else
                if fitLeft ~= left then PlaceName(row, fitLeft) end
                if delta ~= 0 then
                    ShiftX(row.timeText, delta)
                    if row.glyphText and row.glyphText:IsShown() then ShiftX(row.glyphText, delta) end
                    ShiftIconGroup(row, delta)
                end
            end
        end
    end
end

-- Keep artwork separate so it cannot change the value's line box
function addon:PlaceRightGlyph(bar, markup, width, gap, glyphYOffset)
    if not (bar and bar.timeText) then return nil end
    local point, relativeTo, relativePoint, xOffset, yOffset = bar.timeText:GetPoint()
    if not point then return nil end

    local glyph = bar.glyphText or bar:CreateFontString(nil, "OVERLAY")
    bar.glyphText = glyph
    glyph:ClearAllPoints()
    glyph:SetPoint(point, relativeTo, relativePoint, xOffset or 0, (yOffset or 0) + (glyphYOffset or 0))
    glyph:SetJustifyH("RIGHT")
    SetGlyphFont(glyph)
    glyph:SetText(markup or "")
    glyph:Show()

    bar.timeText:ClearAllPoints()
    bar.timeText:SetPoint(point, relativeTo, relativePoint, (xOffset or 0) - (width or 14) - (gap or 3), yOffset or 0)
    return glyph
end

-- Strip everything a section may have set, so a recycled row starts clean
local function ResetRowState(container)
    if not container then return end
    container._activityKey = nil
    container.__reserved = nil
    container.__cr, container.__cg, container.__cb, container.__ca = nil, nil, nil, nil

    container:SetScript("OnEnter", nil)
    container:SetScript("OnLeave", nil)
    container:SetScript("OnMouseUp", nil)
    container:SetScript("OnMouseDown", nil)

    if container.icon then
        container.icon:SetTexture(nil)
        container.icon:Hide()
    end

    if container.iconButton then
        container.iconButton:Hide()
        container.iconButton:SetFrameLevel(container:GetFrameLevel() + 1)
        container.iconButton:SetScript("OnClick", nil)
        container.iconButton:SetScript("OnEnter", nil)
        container.iconButton:SetScript("OnLeave", nil)
        container.iconButton:SetScript("OnMouseUp", nil)
        container.iconButton:SetScript("OnMouseDown", nil)
    end

    if container.nameText then container.nameText:SetText("") end
    if container.glyphText then
        container.glyphText:SetText("")
        container.glyphText:Hide()
    end
    if container.timeText then
        container.timeText:SetText("")
        container.timeText:EnableMouse(false)
        container.timeText:SetScript("OnEnter", nil)
        container.timeText:SetScript("OnLeave", nil)
        container.timeText:SetScript("OnMouseUp", nil)
    end

    for _, key in ipairs(ROW_ELEMENT_POOLS) do
        local list = container[key]
        if list then
            for _, e in ipairs(list) do
                e:Hide()
                if e.icon then e.icon:SetTexture(nil); e.icon:Hide() end
                if e.qtyText then e.qtyText:SetText(""); e.qtyText:Hide() end
                -- Hiding the element hides its button; hiding the button is permanent
                if e.iconButton then
                    e.iconButton:SetScript("OnEnter", nil)
                    e.iconButton:SetScript("OnLeave", nil)
                    e.iconButton:SetScript("OnMouseUp", nil)
                    e.iconButton:SetScript("OnMouseDown", nil)
                end
            end
        end
    end
end

-- Recycle unused containers
local function ReleaseContainer(container)
    if not container then return end
    if container.__pooled then return end
    container.__pooled = true
    container.__live = nil
    HideTooltipFor(container)
    container:Hide()
    container:ClearAllPoints()
    container:SetParent(nil)
    container:EnableMouse(false)
    ResetRowState(container)
    if container.nameButton then
        container.nameButton:Hide()
        container.nameButton:ClearAllPoints()
    end
    if container.nameText then container.nameText:Hide() end
    if container.timeText then container.timeText:Hide() end
    if container.progress then container.progress:Hide() end

    if container.__poolType == "header" then
        table.insert(headerPool, container)
    else
        table.insert(containerPool, container)
    end
end

addon.ReleaseContainer = ReleaseContainer

-- Keep the header if the section drew anything, else recycle it
local function FinishSection(self, header, hasContent, yOffset, startY)
    if not hasContent then
        ReleaseContainer(header)
        return startY
    end
    table.insert(self.sections, header)
    header:Show()
    return yOffset - 8
end

-- Calculate frame width
function addon:GetFrameWidth()
    local width = HomeworkTrackerDB and HomeworkTrackerDB.width
    if type(width) == "number" and width > 0 and width < math.huge then return width end
    width = addon.defaults and addon.defaults.width
    if type(width) == "number" and width > 0 and width < math.huge then return width end
    return 280
end

-- Calculate frame height
function addon:GetFrameHeight()
    local height = HomeworkTrackerDB and HomeworkTrackerDB.height
    if type(height) == "number" and height > 0 and height < math.huge then return height end
    height = addon.defaults and addon.defaults.height
    if type(height) == "number" and height > 0 and height < math.huge then return height end
    return 400
end

-- Countdown text only moves while the tracker is on screen, so the ticker follows it
local function StartActivityTicker()
    if addon._activityTicker then return end
    addon._activityTicker = C_Timer.NewTicker(1, function()
        if addon.mainFrame and addon.mainFrame:IsShown() then
            addon:UpdateActivityTimers()
        end
    end)
    addon:UpdateActivityTimers()
end

-- A hidden tracker has no countdown to move, so the ticker stops with it
local function StopActivityTicker()
    if not addon._activityTicker then return end
    addon._activityTicker:Cancel()
    addon._activityTicker = nil
end

-- The countdown needs a ticker only while the tracker is up and has timers on it
local function RefreshActivityTicker()
    if addon.mainFrame and addon.mainFrame:IsShown()
        and addon.activityRows and #addon.activityRows > 0 then
        StartActivityTicker()
    else
        StopActivityTicker()
    end
end

-- Create main frame
function addon:CreateUI()
    if self.mainFrame then return end
    
    local frame = CreateFrame("Frame", "HomeworkTrackerFrame", UIParent)
    frame:SetFrameStrata("BACKGROUND")
    local fw = self:GetFrameWidth()
    local fh = self:GetFrameHeight()
    frame:SetSize(fw, fh)
    frame:SetPoint(
        HomeworkTrackerDB.position.point,
        UIParent,
        HomeworkTrackerDB.position.relativePoint,
        HomeworkTrackerDB.position.xOfs,
        HomeworkTrackerDB.position.yOfs
    )
    
    frame:SetScale(HomeworkTrackerDB.scale)
    
    -- Frame must be movable so StartMoving() works when called from the title bar
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    
    -- A ticker costs one call a second; OnUpdate cost one every frame, but only while shown
    frame:HookScript("OnShow", RefreshActivityTicker)
    frame:HookScript("OnHide", StopActivityTicker)
    RefreshActivityTicker()
    
    self.mainFrame = frame
    self.sections = {}

    if self.UpdateLayout then
        self:UpdateLayout()
    end

    frame.scrollFrame = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
    frame.scrollFrame:SetPoint("TOPLEFT", 5, -(TITLE_BAR_HEIGHT + 1))
    frame.scrollFrame:SetPoint("BOTTOMRIGHT", -25, 5)

    local scrollBar = frame.scrollFrame.ScrollBar
    if scrollBar then
        scrollBar:SetAlpha(0)
        scrollBar:EnableMouse(false)
    end

    frame.scrollChild = CreateFrame("Frame", nil, frame.scrollFrame)
    frame.scrollChild:SetSize(fw - 30, 1)
    frame.scrollFrame:SetScrollChild(frame.scrollChild)

    frame.scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local current = self:GetVerticalScroll()
        local step = 40
        if delta < 0 then
            self:SetVerticalScroll(math.min(current + step, self:GetVerticalScrollRange()))
        else
            self:SetVerticalScroll(math.max(current - step, 0))
        end
    end)

    self:CreateTitleBar()
    self:ApplyCollapseState()
    -- Initialize minimap button
    if addon.InitMinimapButton then
        addon:InitMinimapButton()
    end
end

-- Get category color
local function GetColor(key, subKey, defaultR, defaultG, defaultB)
    if HomeworkTrackerDB.colors then
        if subKey and HomeworkTrackerDB.colors[key] and HomeworkTrackerDB.colors[key][subKey] then
             return unpack(HomeworkTrackerDB.colors[key][subKey])
        elseif HomeworkTrackerDB.colors[key] and type(HomeworkTrackerDB.colors[key][1]) == "number" then
             return unpack(HomeworkTrackerDB.colors[key])
        end
    end

    if addon.defaultColors then
        if subKey and addon.defaultColors[key] and addon.defaultColors[key][subKey] then
            return unpack(addon.defaultColors[key][subKey])
        elseif not subKey and addon.defaultColors[key] then
            return unpack(addon.defaultColors[key])
        end
    end
    
    return defaultR or 1, defaultG or 1, defaultB or 1
end

-- The two text colors belong to a side, like the offsets, so they stay when rows swap
local function GetRowTextColor(isValue)
    local onRight = isValue
    if HomeworkTrackerDB.swapRowText then onRight = not isValue end
    return GetColor(onRight and "textRight" or "textLeft", nil, 1, 1, 1)
end

-- Timewalking runs a different expansion each time, so an untouched bar follows it
local function GetActivityColor(key, event, timing)
    local r, g, b = addon:GetExpansionColor(timing and timing.holidayLabel)
    if r then return r, g, b end

    local defaultR, defaultG, defaultB = 0.5, 0.5, 0.5
    if event.color then defaultR, defaultG, defaultB = unpack(event.color) end
    return GetColor("activities", key, defaultR, defaultG, defaultB)
end

-- X offset for aligned text; a long name stops at the far edge instead of leaving it
local function FitAlignedOffset(align, offsetKey, textWidth)
    local xOffset = addon:GetTextOffset(offsetKey)
    local room = math.max(0, addon:GetFrameWidth() - 36 - math.ceil(textWidth))
    if align == "CENTER" then room = math.floor(room / 2) end
    if align ~= "RIGHT" then xOffset = math.min(xOffset, room) end
    if align ~= "LEFT" then xOffset = math.max(xOffset, -room) end
    return xOffset
end

-- Place the title; the collapse mark shares its height but keeps its corner
local function PlaceTitle(frame)
    local title = frame.titleText
    local align = addon:GetTextAlign("titleTextAlign")
    -- Unbounded, because the anchors below may already be truncating it
    local x = FitAlignedOffset(align, "titleTextX", title:GetUnboundedStringWidth())
    local y = addon:GetTextOffset("titleTextY")
    local rightInset = TITLE_RIGHT_INSET[align]
    if align ~= "LEFT" then rightInset = rightInset + x end
    title:ClearAllPoints()
    title:SetPoint("LEFT", frame.titleBar, "LEFT", 10 + x, y)
    title:SetPoint("RIGHT", frame.titleBar, "RIGHT", rightInset, y)
    title:SetJustifyH(align)
    frame.collapseLabel:ClearAllPoints()
    frame.collapseLabel:SetPoint("LEFT", frame.titleBar, "LEFT", -1, y)
end

-- Build the title bar
function addon:CreateTitleBar()
    local frame = self.mainFrame
    if not frame then return end 

    if frame.titleBar then return end

    local titleBar = CreateFrame("Button", nil, frame)
    titleBar:SetHeight(TITLE_BAR_HEIGHT)
    titleBar:SetPoint("TOPLEFT",  frame, "TOPLEFT",  0, 0)
    titleBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    titleBar:EnableMouse(true)
    titleBar:RegisterForDrag("LeftButton")
    titleBar:RegisterForClicks("LeftButtonUp")

    local collapseLabel = titleBar:CreateFontString(nil, "OVERLAY")
    collapseLabel:SetJustifyH("LEFT")
    collapseLabel:SetJustifyV("MIDDLE")
    collapseLabel:SetHeight(TITLE_BAR_HEIGHT)

    local titleText = titleBar:CreateFontString(nil, "OVERLAY")
    titleText:SetJustifyV("MIDDLE")
    titleText:SetHeight(TITLE_BAR_HEIGHT)

    frame.titleBar      = titleBar
    frame.titleText     = titleText
    frame.collapseLabel = collapseLabel

    titleBar:SetScript("OnDragStart", function()
        if not HomeworkTrackerDB.locked then
            frame:StartMoving()
        end
    end)
    titleBar:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        local left = frame:GetLeft()
        local top  = frame:GetTop()
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
        HomeworkTrackerDB.position.point         = "TOPLEFT"
        HomeworkTrackerDB.position.relativePoint = "BOTTOMLEFT"
        HomeworkTrackerDB.position.xOfs          = left
        HomeworkTrackerDB.position.yOfs          = top
    end)
    titleBar:SetScript("OnClick", function()
        HomeworkTrackerDB.minimized = not (HomeworkTrackerDB.minimized or false)
        addon:ApplyCollapseState()
    end)

    self:RefreshTitleBar()
    self:ApplyCollapseState()
end

function addon:RefreshTitleBar()
    local frame = self.mainFrame
    if not (frame and frame.titleText) then return end
    local r, g, b = GetColor("headerText", nil, 0.3, 0.69, 0.93)
    local fontKey  = self:GetHeaderFontKey()
    local fontSize = self:GetHeaderFontSize() + 1
    self:SetFont(frame.titleText, fontKey, fontSize, HomeworkTrackerDB.headerFontOutline)
    frame.titleText:SetTextColor(r, g, b, 1)

    if HomeworkTrackerDB.hideTitleText then
        frame.titleText:SetText("")
    else
        frame.titleText:SetText("Homework Tracker")
    end
    if frame.collapseLabel then
        self:SetFont(frame.collapseLabel, fontKey, fontSize, HomeworkTrackerDB.headerFontOutline)
        frame.collapseLabel:SetTextColor(r, g, b, 1)
    end
    PlaceTitle(frame)
end

function addon:ApplyCollapseState()
    local frame = self.mainFrame
    if not frame then return end
    local minimized = HomeworkTrackerDB and HomeworkTrackerDB.minimized or false
    if frame.collapseLabel then
        frame.collapseLabel:SetText(minimized and "+" or "-")
    end
    -- Use saved position if available to avoid overwriting or moving unexpectedly
    local savedPos = (HomeworkTrackerDB and HomeworkTrackerDB.position) or {}
    local left = savedPos.xOfs or frame:GetLeft()
    local top  = savedPos.yOfs or frame:GetTop()
    if minimized then
        if frame.scrollFrame then frame.scrollFrame:Hide() end
        frame:SetHeight(TITLE_BAR_HEIGHT)
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
    else
        if frame.scrollFrame then frame.scrollFrame:Show() end
        frame:SetHeight(self:GetFrameHeight())
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
    end
end

-- Update layout
function addon:UpdateLayout()
    if not self.mainFrame then return end

    if self.CreateTitleBar then self:CreateTitleBar() end

    if HomeworkTrackerDB.scale then
        self.mainFrame:SetScale(HomeworkTrackerDB.scale)
    end

    self.mainFrame:SetMovable(true)
    if self.mainFrame.titleBar then
        self.mainFrame.titleBar:RegisterForDrag("LeftButton")
    end

    if HomeworkTrackerDB and HomeworkTrackerDB.position then
        local pos = HomeworkTrackerDB.position
        self.mainFrame:ClearAllPoints()
        -- Normalize legacy anchors to TOPLEFT so SetHeight always grows downward
        if pos.point == "TOPLEFT" and pos.relativePoint == "BOTTOMLEFT" then
            self.mainFrame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos.xOfs, pos.yOfs)
        else
            self.mainFrame:SetPoint(pos.point, UIParent, pos.relativePoint, pos.xOfs, pos.yOfs)
            local left = self.mainFrame:GetLeft()
            local top  = self.mainFrame:GetTop()
            self.mainFrame:ClearAllPoints()
            self.mainFrame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
            pos.point         = "TOPLEFT"
            pos.relativePoint = "BOTTOMLEFT"
            pos.xOfs          = left
            pos.yOfs          = top
        end
    end

    if HomeworkTrackerDB and HomeworkTrackerDB.width then
        local w = self:GetFrameWidth()
        self.mainFrame:SetWidth(w)
        if self.mainFrame.scrollChild then
            self.mainFrame.scrollChild:SetWidth(math.max(20, w - 30))
        end
    end

    self:RefreshTitleBar()
    self:ApplyCollapseState()
end

-- Hide or redraw for instance/raid/party/combat/delve; true when it did either
function addon:CheckVisibilityState()
    local inInstance = IsInInstance()
    local inRaid = IsInRaid()
    local inGroup = IsInGroup()
    local inParty = inGroup and not inRaid
    local inCombat = InCombatLockdown() or UnitAffectingCombat("player")
    local inDelve = self:IsInDelve()
    local redrawn = false

    if inDelve then
        self._inDelves = true
        if self.mainFrame then self.mainFrame:Hide() end
        return true
    end

    if self._inDelves then
        self._inDelves = false
        if self.mainFrame then self:UpdateLayout() end
        self:UpdateDisplay()
        redrawn = true
    end

    if inInstance then
        self._inInstance = true
        if self.mainFrame then self.mainFrame:Hide() end
        return true
    end

    if self._inInstance then
        self._inInstance = false
        if self.mainFrame then self:UpdateLayout() end
        self:UpdateDisplay()
        redrawn = true
    end

    if HomeworkTrackerDB and HomeworkTrackerDB.hideInCombat and inCombat then
        self._inCombat = true
        if self.mainFrame then self.mainFrame:Hide() end
        return true
    end

    if self._inCombat then
        self._inCombat = false
        if self.mainFrame then self:UpdateLayout() end
        self:UpdateDisplay()
        redrawn = true
    end

    if HomeworkTrackerDB and HomeworkTrackerDB.hideInRaid and inRaid then
        self._inRaid = true
        if self.mainFrame then self.mainFrame:Hide() end
        return true
    end

    if self._inRaid then
        self._inRaid = false
        if self.mainFrame then self:UpdateLayout() end
        self:UpdateDisplay()
        redrawn = true
    end

    if HomeworkTrackerDB and HomeworkTrackerDB.hideInParty and inParty then
        self._inParty = true
        if self.mainFrame then self.mainFrame:Hide() end
        return true
    end

    if self._inParty then
        self._inParty = false
        if self.mainFrame then self:UpdateLayout() end
        self:UpdateDisplay()
        redrawn = true
    end

    if HomeworkTrackerDB and HomeworkTrackerDB.hideOutsideMajorCities and not self:IsInMajorCity() then
        self._outsideMajorCity = true
        if self.mainFrame then self.mainFrame:Hide() end
        return true
    end

    if self._outsideMajorCity then
        self._outsideMajorCity = false
        if self.mainFrame then self:UpdateLayout() end
        self:UpdateDisplay()
        redrawn = true
    end
    return redrawn
end

-- Create section header string
function addon:CreateSectionHeader(parent, text, yOffset)
    local header = table.remove(headerPool)
    if header then
        header.__pooled = nil
        header:SetParent(parent)
        header:ClearAllPoints()
        header:Show()
    else
        header = parent:CreateFontString(nil, "OVERLAY")
        allRows[#allRows + 1] = header
        header:SetJustifyH("LEFT")
    end
    addon:SetFont(header, addon:GetHeaderFontKey(), addon:GetHeaderFontSize(), HomeworkTrackerDB.headerFontOutline)
    header:SetText(text)
    local align = self:GetTextAlign("headerTextAlign")
    local xOffset = FitAlignedOffset(align, "headerTextX", header:GetStringWidth())
    local anchor = HEADER_ANCHORS[align]
    header:SetPoint(anchor[1], parent, anchor[1],
        anchor[2] + xOffset, yOffset + self:GetTextOffset("headerTextY"))
    local r, g, b = GetColor("headerText", nil, 0.3, 0.69, 0.93)
    header:SetTextColor(r, g, b, 1)
    header.__isPoolable = true
    header.__poolType   = "header"
    return header
end

-- Create info container line
function addon:CreateContainer(parent, yOffset, hasBar, indent)
    indent = indent or 5
    local container = table.remove(containerPool)
    -- A row still in use would be written by two sections at once
    while container and container.__live do
        container = table.remove(containerPool)
    end
    local fw = self:GetFrameWidth()
    local rightMargin = 15
    local containerWidth = math.max(20, fw - (indent + rightMargin))
    if container then
        container:SetParent(parent)
        container:ClearAllPoints()
        container:SetPoint("TOPLEFT", parent, "TOPLEFT", indent, yOffset)
        container:SetSize(containerWidth, hasBar and 12 or 14)
        if container.nameText then addon:SetFont(container.nameText) end
        if container.timeText then addon:SetFont(container.timeText) end
    else
        container = CreateFrame("Frame", nil, parent)
        allRows[#allRows + 1] = container
        container:SetSize(containerWidth, hasBar and 12 or 14)
        container:SetPoint("TOPLEFT", parent, "TOPLEFT", indent, yOffset)
    end
    
    container.__pooled = nil
    container.__live = true
    container.__hasBar = hasBar
    container.__width = containerWidth
    container:EnableMouse(true)
    ResetRowState(container)
    
    if not container.nameText then
        container.nameText = container:CreateFontString(nil, "OVERLAY")
        addon:SetFont(container.nameText)
    end
    container.nameText:ClearAllPoints()
    local textY = PlaceName(container, self:GetTextOffset("textLeftX"))
    local lr,lg,lb = GetRowTextColor(false)
    container.nameText:SetText("")
    container.nameText:SetTextColor(lr, lg, lb, 1)
    container.nameText:SetJustifyH("LEFT")
    container.nameText:Show()
    
    if not container.timeText then
        container.timeText = container:CreateFontString(nil, "OVERLAY")
        addon:SetFont(container.timeText)
    end
    container.timeText:ClearAllPoints()
    container.timeText:SetPoint(hasBar and "BOTTOMRIGHT" or "RIGHT", container, hasBar and "TOPRIGHT" or "RIGHT",
        -16 + self:GetTextOffset("textRightX"), textY)
    local rr,rg,rb = GetRowTextColor(true)
    container.timeText:SetText("")
    container.timeText:SetTextColor(rr, rg, rb, 1)
    container.timeText:SetJustifyH("RIGHT")
    container.timeText:Show()

    -- Stop a long name from running under its own value; it truncates instead
    container.nameText:SetPoint("RIGHT", container.timeText, "LEFT", -6, 0)
    container.nameText:SetWordWrap(false)
    container.nameText:SetWidth(0)

    -- Hovering a truncated name shows it in full, read live off the frame
    if not container.nameButton then
        container.nameButton = CreateFrame("Button", nil, container)
        container.nameButton:SetScript("OnEnter", function(self)
            local row = self:GetParent()
            local label = row.nameText
            if label:IsTruncated() then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(label:GetText() or "", 1, 1, 1)
                GameTooltip:Show()
                return
            end

            local rowEnter = row:GetScript("OnEnter")
            if rowEnter then rowEnter(row) end
        end)
        container.nameButton:SetScript("OnLeave", function(self)
            local row = self:GetParent()
            if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
            local rowLeave = row:GetScript("OnLeave")
            if rowLeave then rowLeave(row) end
        end)
    end
    container.nameButton:ClearAllPoints()
    container.nameButton:SetAllPoints(container.nameText)
    -- Hover only, so the row underneath still receives the click
    if container.nameButton.SetMouseClickEnabled then
        container.nameButton:SetMouseClickEnabled(false)
    end
    container.nameButton:Show()

    if container.timeText then
        container.timeText:EnableMouse(false)
        container.timeText:SetScript("OnMouseUp", nil)
        container.timeText:SetScript("OnEnter", nil)
        container.timeText:SetScript("OnLeave", nil)
    end
    HideTooltipFor(container)
    
    if not container.icon then
        container.icon = container:CreateTexture(nil, "OVERLAY")
    end
    container.icon:ClearAllPoints()
    container.icon:SetSize(hasBar and 10 or 12, hasBar and 10 or 12)
    if hasBar then
        container.icon:SetPoint("BOTTOMRIGHT", container, "TOPRIGHT", -2, -8)
    else
        container.icon:SetPoint("RIGHT", container, "RIGHT", -2, 0)
    end
    
    if not container.iconButton then
        container.iconButton = CreateFrame("Button", nil, container)
    end
    container.iconButton:ClearAllPoints()
    container.iconButton:SetAllPoints(container.icon)
    
    container.text = container.nameText
    container.value = container.timeText
    
    if hasBar then
        if not container.bg then
            container.bg = container:CreateTexture(nil, "BACKGROUND")
        end
        container.bg:SetPoint("TOPLEFT", container, "TOPLEFT", 0, 0)
        container.bg:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -12, 0)
        container.bg:SetHeight(8)
        container.bg:SetColorTexture(0, 0, 0, 0.5)

        if not container.progress then
            container.progress = container:CreateTexture(nil, "ARTWORK")
        end
        container.progress:SetPoint("TOPLEFT", container.bg, "TOPLEFT", 1, -1)
        container.progress:SetPoint("BOTTOMLEFT", container.bg, "BOTTOMLEFT", 1, 1)
        container.progress:SetPoint("TOPRIGHT", container.bg, "TOPRIGHT", -1, -1)
        container.progress:SetPoint("BOTTOMRIGHT", container.bg, "BOTTOMRIGHT", -1, 1)
        local dR,dG,dB = unpack(addon.defaultColors.progress or {0.5,0.5,0.5})
        local texPath = addon:GetBarTexture()
        if texPath then
            container.progress:SetTexture(texPath)
            container.progress:SetVertexColor(dR, dG, dB, 0.8)
        else
            container.progress:SetTexture(nil)
            container.progress:SetVertexColor(1, 1, 1, 1)
            container.progress:SetColorTexture(dR, dG, dB, 0.8)
        end
        container.progress:Show()
    else
        if container.progress then container.progress:Hide() end
    end
    
    container.__isPoolable = true
    return container
end

-- Set progress bar colors
function addon:SetBarColor(bar, r, g, b, a)
    a = a or 0.8
    bar.__cr, bar.__cg, bar.__cb, bar.__ca = r, g, b, a
    if bar.progress then
        if bar.progress:GetTexture() then
            bar.progress:SetVertexColor(r, g, b, a)
        else
            bar.progress:SetVertexColor(1, 1, 1, 1)
            bar.progress:SetColorTexture(r, g, b, a)
        end
    end
    if bar.bg then
        local bgFactor = 0.45
        local bgAlpha = math.min(0.7, a * 0.9)
        bar.bg:SetColorTexture(r * bgFactor, g * bgFactor, b * bgFactor, bgAlpha)
    end
end

-- Debug: a row still on screen that no section claims is the double-draw bug
local function CountOrphanRows(self)
    local claimed = {}
    for _, row in ipairs(self.sections) do claimed[row] = true end
    local orphans = 0
    for _, row in ipairs(allRows) do
        if row:IsShown() and not claimed[row] then orphans = orphans + 1 end
    end
    return orphans, #allRows
end

-- Debug: what every drawn row currently says, so a rebuild can be compared against it
local function SnapshotRows(self)
    local snap = {}
    for i, row in ipairs(self.sections) do
        if row.__poolType == "header" then
            snap[i] = "H" .. (row.GetText and row:GetText() or "")
        else
            -- The ticker rewrites an activity countdown every second, so it is never stale
            local right = ""
            if not row._activityKey then
                right = row.timeText and row.timeText:GetText() or ""
            end
            local text = "R" .. (row.nameText and row.nameText:GetText() or "")
                .. "" .. right
                .. "" .. tostring(row.__cr) .. "," .. tostring(row.__cg)
                .. "," .. tostring(row.__cb) .. "," .. tostring(row.__ca)
            -- Crest, prey and abundance counts live on sub-rows, not the row's own text
            for _, key in ipairs(ROW_ELEMENT_POOLS) do
                local list = row[key]
                for j = 1, (list and #list or 0) do
                    local element = list[j]
                    if element:IsShown() then
                        text = text .. "" .. key .. j
                            .. "=" .. (element.qtyText and element.qtyText:GetText() or "")
                    end
                end
            end
            snap[i] = text
        end
    end
    return snap
end

-- Debug: rows the incremental redraw left saying the wrong thing
local function CountStaleRows(self, details)
    local before = SnapshotRows(self)
    self:UpdateDisplay()
    local after = SnapshotRows(self)
    local stale, shown = 0, 0
    for i = 1, math.max(#before, #after) do
        if before[i] ~= after[i] then
            stale = stale + 1
            if shown < 3 then
                shown = shown + 1
                details[#details + 1] = ("Row %d was %s; now %s")
                    :format(i, tostring(before[i]):gsub("", " / "), tostring(after[i]):gsub("", " / "))
            end
        end
    end
    return stale, #before, #after
end

addon._debugRows = { CountOrphanRows = CountOrphanRows, CountStaleRows = CountStaleRows }

-- Hand every drawn row back to the pool and forget where the sections ended
local function ReleaseAllSections(self)
    for _, section in ipairs(self.sections) do
        if section and section.__isPoolable then
            ReleaseContainer(section)
        elseif section and section.Hide then
            section:Hide()
        end
    end
    wipe(self.sections)
    if self.sectionEndY then wipe(self.sectionEndY) end
end

-- States that keep the tracker hidden whatever the rows say
local function WouldStayHidden(self)
    local db = HomeworkTrackerDB
    if not db then return false end
    return self._inInstance or self._inDelves
        or (self._inParty and db.hideInParty)
        or (self._inRaid and db.hideInRaid)
        or (self._inCombat and db.hideInCombat)
        or (self._outsideMajorCity and db.hideOutsideMajorCities)
end

-- Refresh display
function addon:UpdateDisplay(dirty)
    if not self.mainFrame or not self.mainFrame.scrollChild then return end
    local prof = self._profile
    if HomeworkTrackerDB and HomeworkTrackerDB.enabled == false then
        if self.mainFrame then self.mainFrame:Hide() end
        return
    end
    -- Building rows nobody can see costs the same as building rows they can
    if WouldStayHidden(self) then
        self.mainFrame:Hide()
        if prof then prof.skipped = prof.skipped + 1 end
        return
    end

    -- An empty dirty set means the watched data did not change
    if dirty and next(dirty) == nil then
        if prof then prof.empty = prof.empty + 1 end
        return
    end

    local profStart = prof and debugprofilestop() or nil
    local parent = self.mainFrame.scrollChild
    local yOffset = -5

    -- Redraw only the sections this event could have changed, when there is a build to keep
    local partial = dirty and self.sectionEndY and next(self.sectionEndY) ~= nil
    if not partial then ReleaseAllSections(self) end
    self.buildID = (self.buildID or 0) + 1

    yOffset = self:RunModules(parent, yOffset, partial and dirty or nil)
    if not yOffset then
        -- A redrawn section changed height, so the rows below it sit in the wrong place
        ReleaseAllSections(self)
        self.buildID = self.buildID + 1
        yOffset = self:RunModules(parent, -5, nil)
        if prof then prof.fallback = prof.fallback + 1 end
    elseif partial and prof then
        prof.partial = prof.partial + 1
    end
    
    parent:SetHeight(math.abs(yOffset) + 10)
    
    if #self.sections > 0 then
        self.mainFrame:Show()
        self:ApplyCollapseState()
    else
        self.mainFrame:Hide()
    end
    RefreshActivityTicker()

    if profStart then
        local elapsed = debugprofilestop() - profStart
        prof.builds = prof.builds + 1
        prof.total = prof.total + elapsed
        prof.rows = #self.sections
        if elapsed > prof.max then prof.max = elapsed end
        -- A rebuild this close behind the last one is one that batching would have swallowed
        local now = GetTime()
        if prof.last and (now - prof.last) < 0.02 then
            prof.burst = prof.burst + 1
            prof.burstTime = prof.burstTime + elapsed
        end
        prof.last = now
        -- A build whose row count did not move is one an in-place update could have handled
        if prof.lastRows == prof.rows then
            prof.sameRows = prof.sameRows + 1
            prof.sameTime = prof.sameTime + elapsed
        end
        prof.lastRows = prof.rows
        local reason = addon._updateReason or "other"
        prof.byReason[reason] = (prof.byReason[reason] or 0) + 1
    end
end

function addon:UpdateActivityTimers()
    if not self.activityRows then return end
    local prof = self._profile
    local profStart = prof and debugprofilestop() or nil
    local rr, rg, rb = GetRowTextColor(true)
    local build = self.buildID
    for _, section in ipairs(self.activityRows) do
        if self.buildID ~= build then
            if profStart then self:RecordActivityTimer(profStart) end
            return
        end
        if section._activityKey and section.timeText and section:IsShown() then
            local timing = self:GetEventTiming(section._activityKey)
            -- Reading the event can trigger a redraw, which recycles this row
            if self.buildID ~= build then
                if profStart then self:RecordActivityTimer(profStart) end
                return
            end
            -- The row must still be the activity it was built for
            local expected = timing and (timing.holidayName or self:GetEventName(section._activityKey))
            local shown = section.nameText and section.nameText:GetText()
            if timing and expected and shown and shown ~= expected then
                timing = nil
            end
            if timing then
                if timing.active then
                    section.timeText:SetText("Active - " .. self:FormatTime(timing.remaining))
                    section.timeText:SetTextColor(0.4, 1, 0.4, 1)
                else
                    section.timeText:SetText(self:FormatTime(timing.remaining))
                    section.timeText:SetTextColor(rr, rg, rb, 1)
                end
            end
        end
    end
    if profStart then self:RecordActivityTimer(profStart) end
end

-- Refresh activities
function addon:UpdateActivitiesSection(parent, yOffset, expStates)
    local cfg = HomeworkTrackerDB.activities
    self.activityRows = self.activityRows or {}
    wipe(self.activityRows)
    if not cfg.activityEnable then return yOffset end
    
    local hasContent = false
    local startY = yOffset
    
    local header = self:CreateSectionHeader(parent, "Activities", yOffset)
    yOffset = yOffset - 20
    
    local events = {}
    for key, event in pairs(addon.eventDB) do
        if not event.expansion or expStates[event.expansion] then
             if cfg[key] then
                 table.insert(events, {key = key, data = event})
             end
        end
    end

    -- Expansion timers first, then world events, each group sorted by name
    table.sort(events, function(a, b)
        local aWorld = (a.data.expansion == nil)
        local bWorld = (b.data.expansion == nil)
        if aWorld ~= bWorld then return bWorld end
        return self:GetEventName(a.key) < self:GetEventName(b.key)
    end)
    
    for _, item in ipairs(events) do
        local key = item.key
        local event = item.data
        
        local timing = self:GetEventTiming(key)
        if timing and (not cfg.hideComplete or not self:IsEventComplete(key)) then
            hasContent = true
            local bar = self:CreateContainer(parent, yOffset, true)
            bar._activityKey = key
            table.insert(self.activityRows, bar)
            -- A shared row, like the weekly bonus rotation, names whichever event is up
            bar.nameText:SetText(timing.holidayName or self:GetEventName(key))
            bar.icon:Hide()
            
            if timing.active then
                bar.timeText:SetText("Active - " .. self:FormatTime(timing.remaining))
                bar.timeText:SetTextColor(0.4, 1, 0.4, 1)
            else
                bar.timeText:SetText(self:FormatTime(timing.remaining))
                local rr,rg,rb = GetRowTextColor(true)
                bar.timeText:SetTextColor(rr, rg, rb, 1)
            end
            
            local r, g, b = GetActivityColor(key, event, timing)
            addon:SetBarColor(bar, r, g, b, 0.8)
            
            table.insert(self.sections, bar)
            bar:Show()
            yOffset = yOffset - 18
        end
    end
    
    return FinishSection(self, header, hasContent, yOffset, startY)
end

local function CanShowGreatVaultPreview(self)
    return self.unlocked
end

local function AddGreatVaultOpenInstruction(tooltip)
    tooltip:AddLine(" ")
    tooltip:AddLine("|cff00ff00Click|r to open the Great Vault", 0.7, 0.7, 0.7, true)
end

-- Show category-specific Great Vault details
function addon:ShowGreatVaultTooltip(owner, entry, index)
    if not (entry and entry.activityInfo) then return false end

    local activityType = entry.activityInfo.type
    if activityType ~= Enum.WeeklyRewardChestThresholdType.World then
        C_AddOns.LoadAddOn("Blizzard_WeeklyRewards")
        local blizzardMixin = WeeklyRewardsActivityMixin
        if not (blizzardMixin and blizzardMixin.OnEnter) then return false end

        for _, method in ipairs(GREAT_VAULT_TOOLTIP_METHODS) do
            owner[method] = blizzardMixin[method]
        end
        owner.info = entry.activityInfo
        owner.unlocked = (entry.progress or 0) >= (entry.threshold or 0)
        owner.CanShowPreviewItemTooltip = CanShowGreatVaultPreview
        blizzardMixin.OnEnter(owner)
        AddGreatVaultOpenInstruction(GameTooltip)
        GameTooltip:Show()
        return true
    end

    local progress = entry.progress or 0
    local threshold = entry.threshold or 0

    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT", -7, -11)
    if threshold <= 0 or progress < threshold then
        local description = GREAT_VAULT_REWARDS_WORLD_INCOMPLETE
        if index == 2 then
            description = GREAT_VAULT_REWARDS_WORLD_COMPLETED_FIRST
        elseif index == 3 then
            description = GREAT_VAULT_REWARDS_WORLD_COMPLETED_SECOND
        end

        GameTooltip_SetTitle(GameTooltip, WEEKLY_REWARDS_UNLOCK_REWARD)
        GameTooltip_AddNormalLine(GameTooltip, description:format(math.max(threshold - progress, 0)))
    else
        GameTooltip_SetTitle(GameTooltip, WEEKLY_REWARDS_CURRENT_REWARD)
        if entry.itemLevel and entry.level then
            GameTooltip_AddNormalLine(GameTooltip,
                string.format(WEEKLY_REWARDS_ITEM_LEVEL_WORLD, entry.itemLevel, entry.level))
            GameTooltip_AddBlankLineToTooltip(GameTooltip)

            if entry.upgradeItemLevel and entry.upgradeItemLevel > entry.itemLevel then
                GameTooltip_AddColoredLine(GameTooltip,
                    string.format(WEEKLY_REWARDS_IMPROVE_ITEM_LEVEL, entry.upgradeItemLevel), GREEN_FONT_COLOR)
                GameTooltip_AddHighlightLine(GameTooltip,
                    string.format(WEEKLY_REWARDS_COMPLETE_WORLD, entry.level + 1))
            else
                GameTooltip_AddColoredLine(GameTooltip, WEEKLY_REWARDS_MAXED_REWARD, GREEN_FONT_COLOR)
            end
        else
            GameTooltip_AddErrorLine(GameTooltip, RETRIEVING_ITEM_INFO)
        end
    end

    if threshold > 0 and C_WeeklyRewards.GetSortedProgressForActivity then
        local activityTierProgress = C_WeeklyRewards.GetSortedProgressForActivity(
            Enum.WeeklyRewardChestThresholdType.World, true) or {}
        local total = 0
        for _, tierProgress in ipairs(activityTierProgress) do
            total = total + (tierProgress.numPoints or 0)
        end

        if total > 0 then
            GameTooltip:AddLine(" ")
            if total < threshold then
                local pattern = WEEKLY_REWARDS_MYTHIC_TOP_RUNS:gsub("%%d", "%%s")
                GameTooltip:AddLine(pattern:format(total .. "/" .. threshold), 1, 1, 1)
            else
                GameTooltip:AddLine(WEEKLY_REWARDS_MYTHIC_TOP_RUNS:format(threshold), 1, 1, 1)
            end

            local desiredRuns = threshold
            local tierFormat = "|cff808080-|r |cffffffff%d|r  %s"
            for _, tierProgress in ipairs(activityTierProgress) do
                local numRuns = math.min(tierProgress.numPoints or 0, desiredRuns)
                if numRuns <= 0 then break end
                desiredRuns = desiredRuns - numRuns

                local text
                if tierProgress.difficulty > 1 then
                    text = (GREAT_VAULT_WORLD_TIER or "Tier %s"):format(tierProgress.difficulty)
                else
                    text = "Tier 1 and World Activities"
                end
                GameTooltip:AddLine(tierFormat:format(numRuns, text), 0.098, 1, 0.098)
            end
        end
    end

    AddGreatVaultOpenInstruction(GameTooltip)
    GameTooltip:Show()
    return true
end

-- Refresh vault
function addon:UpdateGreatVaultSection(parent, yOffset, _expStates)
    local cfg = HomeworkTrackerDB.greatVault
    if not cfg.enable then return yOffset end
    
    local vaultData = self:GetGreatVaultInfo()
    if not vaultData then return yOffset end
    
    local hasData = (#vaultData.raid > 0 and cfg.showRaid) or 
                    (#vaultData.mythicPlus > 0 and cfg.showMythicPlus) or 
                    (#vaultData.delves > 0 and cfg.showDelves)
    
    if not hasData then return yOffset end
    
    local header = self:CreateSectionHeader(parent, "Great Vault", yOffset)
    table.insert(self.sections, header)
    yOffset = yOffset - 20
    
    local r, g, b = GetColor("vault")
    local fontSize = addon:GetFontSize()
    local vaultIconSize = 18
    if type(fontSize) == "number" and fontSize == fontSize
        and fontSize > -math.huge and fontSize < math.huge then
        vaultIconSize = math.max(8, math.floor(fontSize) + 7)
    end
    local vaultGroupWidth = (3 * vaultIconSize) + (3 * GREAT_VAULT_ICON_GAP)

    local function mapRewardToIcon(itemLevel)
        if not itemLevel then return 1 end
        if itemLevel >= 318 then return 5 end
        if itemLevel >= 305 then return 4 end
        if itemLevel >= 292 then return 3 end
        if itemLevel >= 279 then return 2 end
        return 1
    end

    local function ToggleVaultUI()
        C_AddOns.LoadAddOn("Blizzard_WeeklyRewards")
        if WeeklyRewardsFrame:IsShown() then
            HideUIPanel(WeeklyRewardsFrame)
        else
            ShowUIPanel(WeeklyRewardsFrame)
        end
    end

    local vaultSlots = {
        { key = "raid",       label = "Raid",    show = cfg.showRaid },
        { key = "mythicPlus", label = "Mythic+", show = cfg.showMythicPlus },
        { key = "delves",     label = "Delves",  show = cfg.showDelves },
    }

    for _, slot in ipairs(vaultSlots) do
        local entries = vaultData[slot.key]
        if slot.show and #entries > 0 then
            local bar = self:CreateContainer(parent, yOffset, true)
            bar.nameText:SetText(slot.label)

            ReserveValueWidth(bar, vaultGroupWidth)

            addon:SetBarColor(bar, r, g, b, 0.8)

            bar.iconButton:Hide()
            bar.vaultElements = bar.vaultElements or {}
            for i = 1, 3 do
                local entry = entries[i]
                local slotKey = slot.key
                local slotLabel = slot.label
                local slotIndex = i
                local elem = bar.vaultElements[i]
                if not elem then
                    elem = CreateFrame("Frame", nil, bar)
                    elem.iconButton = CreateFrame("Button", nil, elem)
                    elem.icon = elem.iconButton:CreateTexture(nil, "ARTWORK")
                    elem.icon:SetAllPoints(elem.iconButton)
                    bar.vaultElements[i] = elem
                end

                elem:SetSize(vaultIconSize, vaultIconSize)
                local hasReward = entry and entry.progress >= entry.threshold
                elem.iconButton:ClearAllPoints()
                elem.iconButton:SetSize(vaultIconSize, vaultIconSize)
                elem.iconButton:SetPoint("CENTER", elem, "CENTER", hasReward and -1 or 0, 0)
                if hasReward then
                    elem.icon:SetAtlas(string.format(
                        "Professions-ChatIcon-Quality-Tier%d", mapRewardToIcon(entry.itemLevel)))
                else
                    elem.icon:SetTexture("Interface\\RaidFrame\\ReadyCheck-NotReady")
                    elem.icon:SetTexCoord(0, 1, 0, 1)
                end
                elem.icon:Show()
                elem:ClearAllPoints()
                if i == 1 then
                    local rightOffset = 16 + GREAT_VAULT_ICON_GAP
                        + (2 * (vaultIconSize + GREAT_VAULT_ICON_GAP))
                    elem:SetPoint("BOTTOMRIGHT", bar, "TOPRIGHT",
                        -rightOffset + self:GetTextOffset("textRightX"), -8 + self:GetTextOffset("textY"))
                else
                    elem:SetPoint("LEFT", bar.vaultElements[i - 1], "RIGHT", GREAT_VAULT_ICON_GAP, 0)
                end
                elem.iconButton:SetScript("OnEnter", function(self)
                    if not entry then return end
                    if addon:ShowGreatVaultTooltip(self, entry, slotIndex) then return end

                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    GameTooltip:SetText(slotLabel, 1, 1, 1)
                    local detail, unlocked = addon:GetGreatVaultSlotDetail(slotKey, entry)
                    if detail then
                        local color = unlocked and "|cff33ff33" or "|cffff9933"
                        GameTooltip:AddLine(color .. detail .. "|r", 0.7, 0.7, 0.7)
                    end
                    AddGreatVaultOpenInstruction(GameTooltip)
                    GameTooltip:Show()
                end)
                elem.iconButton:SetScript("OnLeave", function(self)
                    self.UpdateTooltip = nil
                    GameTooltip:Hide()
                end)
                elem.iconButton:SetScript("OnMouseDown", ToggleVaultUI)
                elem:Show()
            end

            bar:SetScript("OnMouseDown", ToggleVaultUI)

            table.insert(self.sections, bar)
            bar:Show()
            yOffset = yOffset - 18
        end
    end
    
    return yOffset - 8
end

-- Refresh weekly items
function addon:UpdateWeeklySection(parent, yOffset, expStates)
    local cfg = HomeworkTrackerDB.weekly
    if not cfg.enable then return yOffset end
    
    local startY = yOffset
    local hasContent = false
    
    local header = self:CreateSectionHeader(parent, "Weekly", yOffset)
    yOffset = yOffset - 20
    
    local quests = self:GetWeeklyQuestInfo()
    local hidden = cfg.hidden or {}
    
    for _, quest in ipairs(quests) do
        local isHidden = hidden[quest.name]
        
        if (not quest.expansion or expStates[quest.expansion]) and not isHidden and (not cfg.hideComplete or not quest.isComplete) then
            hasContent = true
            local bar = self:CreateContainer(parent, yOffset, true)
            bar.nameText:SetText(quest.name)
            bar.icon:Hide()

            if quest.handler == "prey" then
                local n, h, m = 0, 0, 0
                if type(quest.preyCounts) == "table" then
                    n = tonumber(quest.preyCounts.normal) or 0
                    h = tonumber(quest.preyCounts.hard) or 0
                    m = tonumber(quest.preyCounts.nightmare) or 0
                end

                local preyAtlases = { "UI-HUD-Minimap-GuildBanner-Normal-Large", "UI-HUD-Minimap-GuildBanner-Heroic-Large", "UI-HUD-Minimap-GuildBanner-Mythic-Large" }
                local preyLabels = { "Normal", "Hard", "Nightmare" }
                local preyCounts = { n, h, m }
                local preyMax = quest.max or 4
                local visiblePrey = {}
                for idx = 1, #preyCounts do
                    if not cfg.hideComplete or preyCounts[idx] < preyMax then
                        table.insert(visiblePrey, idx)
                    end
                end

                -- One pixel between icons, and one more to the value's own edge
                local preyGroupWidth = #visiblePrey
                bar.preyElements = bar.preyElements or {}
                for i = 1, #visiblePrey do
                    local idx = visiblePrey[#visiblePrey - i + 1]
                    local count = preyCounts[idx]
                    local atlas = preyAtlases[idx]
                    local label = preyLabels[idx]
                    local elem = bar.preyElements[i]

                    if not elem then
                        elem = CreateFrame("Frame", nil, bar)
                        elem.icon = elem:CreateTexture(nil, "ARTWORK")
                        elem.icon:SetSize(12, 12)
                        elem.qtyText = elem:CreateFontString(nil, "OVERLAY")
                        addon:SetFont(elem.qtyText)
                        elem.qtyText:SetJustifyH("RIGHT")
                        elem.iconButton = CreateFrame("Button", nil, elem)
                        bar.preyElements[i] = elem
                    end

                    local rr, rg, rb = GetRowTextColor(true)
                    elem.qtyText:SetTextColor(rr, rg, rb, 1)

                    elem.qtyText:SetText(tostring(count) .. "/" .. preyMax)
                    addon:SetFont(elem.qtyText)
                    elem.qtyText:Show()

                    local fontSize = addon:GetFontSize() or 12
                    local iconSize = math.max(8, math.floor(fontSize) + 2)
                    local qtyTextWidth = math.max(8, math.ceil(StableStringWidth(elem.qtyText)))
                    local preyIconWidth = iconSize
                    local qtyIconGap = 1
                    local elementHorizontalPadding = 2
                    local elementWidth = math.max(34, qtyTextWidth + preyIconWidth + qtyIconGap + elementHorizontalPadding)
                    preyGroupWidth = preyGroupWidth + elementWidth
                    elem:SetSize(elementWidth, iconSize)
                    elem.qtyText:SetWidth(qtyTextWidth)

                    if elem.icon.SetAtlas then
                        elem.icon:SetAtlas(atlas, true)
                    end
                    elem.icon:SetSize(iconSize, iconSize)

                    elem.icon:Show()
                    elem:ClearAllPoints()

                    if i == 1 then
                        elem:SetPoint("BOTTOMRIGHT", bar, "TOPRIGHT",
                            -17 + self:GetTextOffset("textRightX"), -8 + self:GetTextOffset("textY"))
                    else
                        elem:SetPoint("BOTTOMRIGHT", bar.preyElements[i-1], "BOTTOMLEFT", -1, 0)
                    end

                    elem.icon:ClearAllPoints()
                    elem.icon:SetPoint("RIGHT", elem, "RIGHT", -1, 0)
                    elem.qtyText:ClearAllPoints()
                    elem.qtyText:SetPoint("BOTTOMRIGHT", elem, "BOTTOMRIGHT", -(iconSize + 2), 0)
                    elem.icon:SetSize(iconSize, iconSize)

                    if elem.iconButton then
                        elem.iconButton:ClearAllPoints()
                        elem.iconButton:SetAllPoints(elem.icon)
                        local difficultyKeys = { "normal", "hard", "nightmare" }
                        local difficultyKey = difficultyKeys[idx]
                        local difficultyLabel = label or (difficultyKey and (difficultyKey:sub(1,1):upper() .. difficultyKey:sub(2))) or ""
                        elem.iconButton:SetScript("OnEnter", function(self)
                            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                            GameTooltip:ClearLines()
                            GameTooltip:SetText(difficultyLabel, 1, 1, 1)

                            local foundAny = false
                            local idsTable = quest.preyQuestIDs and quest.preyQuestIDs[difficultyKey]
                            if idsTable and type(idsTable) == "table" then
                                for _, qid in ipairs(idsTable) do
                                    if addon:IsQuestComplete(qid) then
                                        foundAny = true
                                        local title = (C_TaskQuest and C_TaskQuest.GetQuestInfoByQuestID and C_TaskQuest.GetQuestInfoByQuestID(qid))
                                                  or (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(qid))
                                                  or tostring(qid)
                                        local icon = "|TInterface\\RaidFrame\\ReadyCheck-Ready:12:12|t "
                                        GameTooltip:AddLine(icon .. (title or tostring(qid)), 0.8, 0.8, 0.8, true)
                                    end
                                end
                            end

                            if not foundAny then
                                GameTooltip:AddLine("None", 0.8, 0.8, 0.8, true)
                            end
                            GameTooltip:Show()
                        end)
                        elem.iconButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
                    end

                    elem:Show()
                end

                ReserveValueWidth(bar, preyGroupWidth)
                local total = #visiblePrey
                for j = total + 1, #bar.preyElements do
                    if bar.preyElements[j] then bar.preyElements[j]:Hide() end
                end
            else
                if quest.info ~= "" then
                    bar.timeText:SetText(quest.info)
                else
                    bar.timeText:SetText("")
                end
            end

            local catID = quest.category or "general"
            local catInfo = addon.categoryInfo and addon.categoryInfo[catID]
            if not catInfo and addon.categoryInfo then
                catInfo = addon.categoryInfo["general"]
            end

            if quest.handler and addon.weeklyHandlers and addon.weeklyHandlers[quest.handler] then
                addon.weeklyHandlers[quest.handler](bar, quest)
            else
                local mapID, qx, qy = addon:GetWeeklyLocation(quest)
                if mapID and not quest.isAccepted then
                    local zoneName = addon:GetMapName(mapID)
                    local glyph = addon:PlaceRightGlyph(bar, "|A:ui-questpoirecurring-questbang:14:14:0:0|a", 14, 3, -2)
                    bar.iconButton:ClearAllPoints()
                    bar.iconButton:SetPoint("RIGHT", glyph, "RIGHT", 0, 0)
                    bar.iconButton:SetSize(16, 16)
                    -- Sits above the row so the bar cannot swallow the hover
                    bar.iconButton:SetFrameLevel(bar:GetFrameLevel() + 2)
                    bar.iconButton:EnableMouse(true)
                    bar.iconButton:RegisterForClicks("AnyUp")
                    bar.iconButton:Show()

                    bar.iconButton:SetScript("OnEnter", function(self)
                        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                        GameTooltip:SetText(quest.name, 1, 1, 1)
                        if zoneName then GameTooltip:AddLine(zoneName, 1, 1, 1) end
                        GameTooltip:AddLine(" ")
                        if qx and qy then
                            GameTooltip:AddLine(string.format("Coordinates: %.1f, %.1f", qx, qy), 1, 1, 1)
                        else
                            GameTooltip:AddLine("No coordinates known", 1, 0.5, 0)
                        end
                        GameTooltip:AddLine("|cff00ff00Click|r to open map", 0.7, 0.7, 0.7, true)
                        if qx and qy then
                            GameTooltip:AddLine("|cff00ff00Ctrl + Click|r to set waypoint", 0.7, 0.7, 0.7)
                        end
                        GameTooltip:Show()
                    end)
                    bar.iconButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

                    bar.iconButton:SetScript("OnMouseUp", function(self)
                        if IsControlKeyDown() and qx and qy then
                            if TomTom then
                                local uid = TomTom:AddWaypoint(mapID, qx / 100, qy / 100, {
                                    title = quest.name,
                                    persistent = false,
                                    minimap = true,
                                    world = true
                                })
                                if TomTom.SetCrazyArrow and uid then
                                    TomTom:SetCrazyArrow(uid, 60, quest.name)
                                end
                            elseif addon.SetBlizzardWaypoint then
                                addon:SetBlizzardWaypoint(mapID, qx / 100, qy / 100)
                            end
                        else
                            addon:OpenWorldMapTo(mapID)
                        end
                    end)
                end
            end

            local defaultR, defaultG, defaultB = 0.255, 0.439, 0.929
            if catInfo and catInfo.color then
                defaultR, defaultG, defaultB = unpack(catInfo.color)
            end

            local r, g, b

            if catID == "general" then
                 r, g, b = GetColor("weekly", nil, defaultR, defaultG, defaultB)
            else
                 r, g, b = GetColor("zones", catID, defaultR, defaultG, defaultB)
            end

            addon:SetBarColor(bar, r, g, b, 0.8)
            
            table.insert(self.sections, bar)
            bar:Show()
            yOffset = yOffset - 18
        end
    end
    
    return FinishSection(self, header, hasContent, yOffset, startY)
end

-- Refresh crests
function addon:UpdateCrestsSection(parent, yOffset, expStates)
    local crestCfg = HomeworkTrackerDB.crests
    if not crestCfg.enable then return yOffset end
    
    local hasContent = false
    local startY = yOffset
    
    local header = self:CreateSectionHeader(parent, "Crests", yOffset)
    yOffset = yOffset - 20
    
    local r, g, b = GetColor("currency", nil, 0.3, 0.3, 0.3)
    local visible = {}
    for _, crest in ipairs(self.crestDB or {}) do
        if not crest.expansion or expStates[crest.expansion] then
            local showCrest = crestCfg[crest.id]
            if showCrest == nil then showCrest = true end
            if showCrest then
                local info = self:GetCurrencyInfo(crest.id)
                if info then
                    table.insert(visible, { id = crest.id, icon = info.iconFileID or crest.icon, quantity = info.quantity, maxQuantity = info.maxQuantity })
                end
            end
        end
    end

    if #visible > 0 then
        hasContent = true

        local bar = self:CreateContainer(parent, yOffset, true)
        bar.nameText:SetText("Crests")
        bar.icon:Hide()
        addon:SetBarColor(bar, r, g, b, 0.8)

        -- One pixel between icons, and one more to the value's own edge
        local crestGroupWidth = #visible
        bar.crestElements = bar.crestElements or {}
        -- Anchor right-to-left
        for i = 1, #visible do
            local data = visible[#visible - i + 1]
            local elem = bar.crestElements[i]
            if not elem then
                elem = CreateFrame("Frame", nil, bar)
                elem:SetSize(34, 12)
                elem.icon = elem:CreateTexture(nil, "ARTWORK")
                elem.icon:SetSize(12, 12)
                elem.qtyText = elem:CreateFontString(nil, "OVERLAY")
                addon:SetFont(elem.qtyText)
                elem.qtyText:SetJustifyH("RIGHT")
                local rr, rg, rb = GetRowTextColor(true)
                elem.qtyText:SetTextColor(rr, rg, rb, 1)
                elem.iconButton = CreateFrame("Button", nil, elem)
                bar.crestElements[i] = elem
            end

            local qtyStr = tostring(data.quantity)
            elem.qtyText:SetText(qtyStr)
            addon:SetFont(elem.qtyText)
            local rr, rg, rb = GetRowTextColor(true)
            elem.qtyText:SetTextColor(rr, rg, rb, 1)
            elem.qtyText:Show()

            local fontSize = addon:GetFontSize() or 12
            local iconSize = math.max(10, math.floor(fontSize) + 2)
            local qtyTextWidth = math.max(8, math.ceil(elem.qtyText:GetStringWidth()))
            local crestIconWidth = iconSize
            local qtyIconGap = 1
            local elementHorizontalPadding = 2
            local elementWidth = qtyTextWidth + crestIconWidth + qtyIconGap + elementHorizontalPadding
            crestGroupWidth = crestGroupWidth + elementWidth

            elem:SetSize(elementWidth, iconSize)
            elem.qtyText:SetWidth(qtyTextWidth)
            elem.icon:SetSize(iconSize, iconSize)

            if type(data.icon) == "number" then
                elem.icon:SetTexture(data.icon)
            else
                elem.icon:SetTexture("Interface\\Icons\\" .. tostring(data.icon))
            end

            elem.icon:Show()
            elem:ClearAllPoints()

            if i == 1 then
                elem:SetPoint("BOTTOMRIGHT", bar, "TOPRIGHT",
                    -17 + self:GetTextOffset("textRightX"), -8 + self:GetTextOffset("textY"))
            else
                elem:SetPoint("BOTTOMRIGHT", bar.crestElements[i-1], "BOTTOMLEFT", -1, 0)
            end

            elem.icon:ClearAllPoints()
            elem.icon:SetPoint("RIGHT", elem, "RIGHT", -1, 1)
            elem.qtyText:ClearAllPoints()
            elem.qtyText:SetPoint("BOTTOMRIGHT", elem, "BOTTOMRIGHT", -(iconSize + 2), 0)
            if elem.iconButton then
                elem.iconButton:ClearAllPoints()
                elem.iconButton:SetAllPoints(elem.icon)
                elem.iconButton:SetScript("OnEnter", function(self)
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    if data.id then
                        GameTooltip:SetCurrencyByID(data.id)
                    end
                    GameTooltip:Show()
                end)
                elem.iconButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
            end
            elem:Show()
        end

        ReserveValueWidth(bar, crestGroupWidth)
        for j = #visible + 1, #bar.crestElements do
            if bar.crestElements[j] then bar.crestElements[j]:Hide() end
        end

        table.insert(self.sections, bar)
        bar:Show()
        yOffset = yOffset - 18
    end
    
    return FinishSection(self, header, hasContent, yOffset, startY)
end

-- Refresh currency
function addon:UpdateCurrencySection(parent, yOffset, expStates)
    local cfg = HomeworkTrackerDB.currency or {}
    if not cfg.enable then return yOffset end
    
    local hasContent = false
    local startY = yOffset
    
    local header = self:CreateSectionHeader(parent, "Currencies & Items", yOffset)
    yOffset = yOffset - 20
    
    local r, g, b = GetColor("currency", nil, 0.3, 0.3, 0.3)
    
    local fmt = cfg.format or "both"
    for _, currency in ipairs(self.currencyDB) do
        if not currency.expansion or expStates[currency.expansion] then
            local showCurrency = cfg[currency.id]
            if showCurrency == nil then showCurrency = true end
            
            if showCurrency then
                local info = self:GetCurrencyInfo(currency.id)
                if info then
                    hasContent = true
                    local bar = self:CreateContainer(parent, yOffset, true)
                    local iconID = currency.icon or info.iconFileID

                    local displayName
                    if currency.isItem then
                        displayName = C_Item.GetItemInfo(currency.id) or currency.name
                    else
                        local cInfo = C_CurrencyInfo.GetCurrencyInfo(currency.id)
                        displayName = (cInfo and cInfo.name) or currency.name
                    end
                    bar.nameText:SetText(displayName)
                    
                    bar.icon:Hide()
                    addon:SetBarColor(bar, r, g, b, 0.8)
                    local glyph = addon:PlaceRightGlyph(bar, "|T" .. iconID .. ":14:14:-2:2|t", 14, 3, -1)
                    bar.iconButton:Show()
                    bar.iconButton:SetSize(16, 16)
                    bar.iconButton:ClearAllPoints()
                    bar.iconButton:SetPoint("RIGHT", glyph, "RIGHT", 0, 0)
                    bar.iconButton:SetScript("OnEnter", function(self)
                        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                        if not C_CurrencyInfo.GetCurrencyInfo(currency.id) then
                            GameTooltip:SetItemByID(currency.id)
                        else
                            GameTooltip:SetCurrencyByID(currency.id)
                        end
                        GameTooltip:Show()
                    end)
                    bar.iconButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
                    bar.iconButton:SetScript("OnMouseUp", function(self)
                    end)
                    local cap = info.maxQuantity or 0
                    if currency.max and currency.max > 0 then
                        cap = currency.max
                    end
                    if cap > 0 then
                        local percent = math.floor((info.quantity / cap) * 100)
                        if fmt == "percent" then
                            bar.timeText:SetText(string.format("%s (%d%%)", info.quantity, percent))
                        elseif fmt == "slash" then
                            bar.timeText:SetText(string.format("%s/%s", info.quantity, cap))
                        else
                            bar.timeText:SetText(string.format("%s/%s (%d%%)", info.quantity, cap, percent))
                        end
                    else
                        bar.timeText:SetText(tostring(info.quantity))
                    end
                    
                    table.insert(self.sections, bar)
                    bar:Show()
                    yOffset = yOffset - 18
                end
            end
        end
    end
    
    return FinishSection(self, header, hasContent, yOffset, startY)
end

-- Refresh reputations
function addon:UpdateReputationsSection(parent, yOffset, expStates) 
    local cfg = HomeworkTrackerDB.reputations
    if not cfg.enable then return yOffset end
    
    local hasContent = false
    local startY = yOffset
    
    local header = self:CreateSectionHeader(parent, "Reputations", yOffset)
    yOffset = yOffset - 20
    
    local hidden = cfg.hidden or {}
    
    local sortedReputations = {}

    for _, rep in ipairs(self.reputationDB) do
        if not rep.expansion or (expStates and expStates[rep.expansion]) then
            table.insert(sortedReputations, rep)
        end
    end
    
    table.sort(sortedReputations, function(a,b)
        local orderA = a.order or 99
        local orderB = b.order or 99
        
        if orderA ~= orderB then
            return orderA < orderB
        end
        return a.name < b.name
    end)
    
    for _, rep in ipairs(sortedReputations) do
        if not hidden[rep.id] then
            local info = self:GetReputationInfo(rep.id)
            if info then
                local isMaxed = not info.isParagon
                    and (info.isMaxed or (info.isStandard and info.reaction == 8))

                local skipDueToZeroStart = self:IsReputationUnstarted(info, isMaxed)

                if not skipDueToZeroStart and (not cfg.hideComplete or not isMaxed) then
                    hasContent = true
                    local bar = self:CreateContainer(parent, yOffset, true)
                    bar.nameText:SetText(info.name)
                    
                    local catID = rep.category or "general"
                    local catInfo = addon.categoryInfo and addon.categoryInfo[catID]
                    if not catInfo and addon.categoryInfo then
                         catInfo = addon.categoryInfo["general"]
                    end
                    local defaultR, defaultG, defaultB = 0.5, 0.5, 0.5
                    if catInfo and catInfo.color then
                        defaultR, defaultG, defaultB = unpack(catInfo.color)
                    end

                    local r, g, b
                    if catID == "delves" then
                        r, g, b = GetColor("delveCompanion", nil, defaultR, defaultG, defaultB)
                    elseif addon.defaultColors and addon.defaultColors.reputations and addon.defaultColors.reputations[rep.id] then
                        -- Reputation with its own color, set per faction ID by the DB module
                        r, g, b = GetColor("reputations", rep.id, defaultR, defaultG, defaultB)
                    else
                        r, g, b = GetColor("zones", catID, defaultR, defaultG, defaultB)
                    end

                    addon:SetBarColor(bar, r, g, b, 0.8)
                    
                    local percent = 0
                    if info.renownLevelThreshold > 0 then
                        percent = math.floor((info.renownReputationEarned / info.renownLevelThreshold) * 100)
                    end
                    
                    local levelDisp = info.label or info.renownLevel or "?"
                    
                    if isMaxed then
                        bar.timeText:SetText(string.format("%s (MAX)", levelDisp))
                    else
                        bar.timeText:SetText(string.format("%s (%d%%)", levelDisp, percent))
                    end
                    
                    table.insert(self.sections, bar)
                    bar:Show()
                    yOffset = yOffset - 18
                end
            end
        end
    end
    
    return FinishSection(self, header, hasContent, yOffset, startY)
end

-- Refresh progress
function addon:UpdateProgressSection(parent, yOffset, expStates)
    local cfg = HomeworkTrackerDB.progress
    if not cfg.enable then return yOffset end

    local hasContent = false
    local startY = yOffset

    local header = self:CreateSectionHeader(parent, "Season Progress", yOffset)
    yOffset = yOffset - 20

    local hidden = cfg.hidden or {}

    local sortedProgress = {}
    for _, prog in ipairs(self.progressDB or {}) do
        if not prog.expansion or (expStates and expStates[prog.expansion]) then
            table.insert(sortedProgress, prog)
        end
    end

    table.sort(sortedProgress, function(a,b)
        local orderA = a.order or 99
        local orderB = b.order or 99
        if orderA ~= orderB then
            return orderA < orderB
        end
        return a.name < b.name
    end)

    for _, prog in ipairs(sortedProgress) do
        if not hidden[prog.id] then
            local info = self:GetProgressInfo(prog.id)

            -- No info means the faction does not exist for this character yet
            local skipZeroStart = (info == nil)
            if info then
                if info.isMaxed then
                    skipZeroStart = true
                elseif info.renownReputationEarned == 0 then
                    if (not info.renownLevel) or info.renownLevel <= 0 then
                        skipZeroStart = true
                    end
                end
            end

            if not skipZeroStart then
                hasContent = true
                local bar = self:CreateContainer(parent, yOffset, true)
                bar.nameText:SetText(info.name)

                local defaultR, defaultG, defaultB = unpack(addon.defaultColors.progress or {0.5,0.5,0.5})
                local r,g,b = GetColor("progress", nil, defaultR, defaultG, defaultB)
                addon:SetBarColor(bar, r,g,b,0.8)

                local isMaxed = info.isMaxed or false
                local percent = 0
                if info.renownLevelThreshold > 0 then
                    percent = math.floor((info.renownReputationEarned / info.renownLevelThreshold) * 100)
                end
                local levelDisp = info.renownLevel or "?"
                if isMaxed then
                    bar.timeText:SetText(string.format("%s (MAX)", levelDisp))
                else
                    bar.timeText:SetText(string.format("%s (%d%%)", levelDisp, percent))
                end

                table.insert(self.sections, bar)
                bar:Show()
                yOffset = yOffset - 18
            end
        end
    end

    return FinishSection(self, header, hasContent, yOffset, startY)
end

-- Refresh rares
function addon:UpdateRaresSection(parent, yOffset, expStates)
    local cfg = HomeworkTrackerDB.rares
    if not cfg.enable then return yOffset end
    
    local hasContent = false
    local startY = yOffset
    
    local currentZone = cfg.currentZone and GetZoneText() or nil
    local rares = self:GetRareInfo(currentZone)
    
    if cfg.currentZone and #rares == 0 then
        return startY
    end
    
    local hasVisibleRares = false
    for _, rare in ipairs(rares) do
        if (not rare.expansion or expStates[rare.expansion])
            and (not cfg.hideComplete or not rare.isComplete)
            and (not cfg.hideRepComplete or not rare.isRepComplete) then
            hasVisibleRares = true
            break
        end
    end
    
    if not hasVisibleRares then
        return startY
    end
    
    local header = self:CreateSectionHeader(parent, "Rares", yOffset)
    yOffset = yOffset - 20
    
    local zones = {}
    for _, rare in ipairs(rares) do
        if (not rare.expansion or expStates[rare.expansion])
            and (not cfg.hideComplete or not rare.isComplete)
            and (not cfg.hideRepComplete or not rare.isRepComplete) then
            local z = rare.zone or "Unknown"
            zones[z] = zones[z] or {}
            table.insert(zones[z], rare)
            hasContent = true
        end
    end

    local DEFAULT_ZONE_PRIORITY = 99

    local zoneNames = {}
    for zn, _ in pairs(zones) do table.insert(zoneNames, zn) end
    table.sort(zoneNames, function(a, b)
        local pa = addon.zonePriority and addon.zonePriority[a] or DEFAULT_ZONE_PRIORITY
        local pb = addon.zonePriority and addon.zonePriority[b] or DEFAULT_ZONE_PRIORITY
        if pa ~= pb then return pa < pb end
        return a < b
    end)

    for _, zn in ipairs(zoneNames) do
        local list = zones[zn]
        local isHidden = cfg.hiddenZones and cfg.hiddenZones[zn]
        
        if list and #list > 0 and not isHidden then
            local zoneHeader = self:CreateContainer(parent, yOffset, true)
            addon.expandedZones = addon.expandedZones or {}
            local expanded = addon.expandedZones[zn]
            if expanded == nil then expanded = false end -- Collapsed by default
            
            local arrowExpanded = "- "
            local arrowCollapsed = "+ "
            
            zoneHeader.nameText:SetText((expanded and arrowExpanded or arrowCollapsed) .. zn)
            zoneHeader.icon:Hide()
            zoneHeader.timeText:SetText(string.format("%d", #list))
            
            local catID = addon.zoneCategoryMap and addon.zoneCategoryMap[zn]
            local catInfo = addon.categoryInfo and addon.categoryInfo[catID]
            if not catInfo and addon.categoryInfo then catInfo = addon.categoryInfo["general"] end
            
            local defR, defG, defB = 0.5, 0.5, 0.5
            if catInfo and catInfo.color then
                defR, defG, defB = unpack(catInfo.color)
            end
            
            local r, g, b = GetColor("zones", catID, defR, defG, defB)
            local zcolor = {r, g, b}
            
            addon:SetBarColor(zoneHeader, zcolor[1], zcolor[2], zcolor[3], 0.9)
            zoneHeader:EnableMouse(true)
            zoneHeader:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(zn, 1, 1, 1)
                GameTooltip:AddLine(expanded and "|cff00ff00Click|r to collapse"
                    or "|cff00ff00Click|r to expand", 0.7, 0.7, 0.7)
                GameTooltip:Show()
            end)
            zoneHeader:SetScript("OnLeave", function() GameTooltip:Hide() end)
            zoneHeader:SetScript("OnMouseUp", function()
                addon.expandedZones = addon.expandedZones or {}
                addon.expandedZones[zn] = not (addon.expandedZones[zn])
                addon:UpdateDisplay()
            end)
            table.insert(self.sections, zoneHeader)
            zoneHeader:Show()
            yOffset = yOffset - 18

            table.sort(list, function(left, right) return (left.name or "") < (right.name or "") end)

            if expanded then
                for _, entry in ipairs(list) do
                    local rare = entry
                    local bar = self:CreateContainer(parent, yOffset, true, 20)
                    bar.nameText:SetText(rare.name)
                    bar.timeText:SetText("")
                    local glyph = addon:PlaceRightGlyph(bar, "|A:DungeonSkull:14:14:1:0|a", 14, 3, -2)
                    bar.icon:Hide()

                    addon:SetBarColor(bar, zcolor[1], zcolor[2], zcolor[3], 0.8)

                    local mapID = rare.mapID or (addon.zoneIDs and addon.zoneIDs[rare.zone])

                    if mapID then
                        bar.iconButton:Show()
                        bar.iconButton:SetSize(16, 16)
                        bar.iconButton:ClearAllPoints()
                        bar.iconButton:SetPoint("RIGHT", glyph, "RIGHT", 0, 0)

                        bar.iconButton:SetScript("OnEnter", function(self)
                            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                            GameTooltip:SetText(rare.name, 1, 1, 1)
                            GameTooltip:AddLine(rare.zone, 1, 1, 1)

                            if rare.mapID then
                                local subMap = C_Map.GetMapInfo(rare.mapID)
                                if subMap and subMap.name and subMap.name ~= rare.zone then
                                    GameTooltip:AddLine(subMap.name, 0.7, 0.7, 0.7)
                                end
                            end
                            GameTooltip:AddLine(" ")
                            if rare.x and rare.y then
                                GameTooltip:AddLine(string.format("Coords: %.1f, %.1f", rare.x, rare.y), 1, 1, 1)
                            end
                            if rare.phaseDivingRequired then
                                GameTooltip:AddLine("|cffff8800Phase Diving is required|r", 1, 0.6, 0)
                            end
                            GameTooltip:AddLine("|cff00ff00Ctrl + Click|r to set waypoint", 0.7, 0.7, 0.7)
                            if TomTom and rare.x and rare.y then
                                GameTooltip:AddLine("Arrow only visible in correct zone", 1, 0.5, 0)
                            end
                            GameTooltip:Show()
                        end)
                        bar.iconButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

                        bar.iconButton:SetScript("OnMouseUp", function(self)
                            if IsControlKeyDown() then
                                if TomTom and rare.x and rare.y then
                                    local uid = TomTom:AddWaypoint(mapID, rare.x / 100, rare.y / 100, {
                                        title = rare.name,
                                        persistent = false,
                                        minimap = true,
                                        world = true
                                    })
                                    if TomTom.SetCrazyArrow and uid then
                                        TomTom:SetCrazyArrow(uid, 60, rare.name)
                                    end
                                elseif addon and addon.SetBlizzardWaypoint then
                                    addon:SetBlizzardWaypoint(mapID, rare.x / 100, rare.y / 100)
                                end
                            end
                        end)
                    else
                        bar.iconButton:SetScript("OnMouseUp", nil)
                    end
                    bar:EnableMouse(false)

                    table.insert(self.sections, bar)
                    bar:Show()
                    yOffset = yOffset - 18
                end
            end
        end
    end
    
    return FinishSection(self, header, hasContent, yOffset, startY)
end

-- Refresh delves  
function addon:UpdateDelvesSection(parent, yOffset, expStates) 
    local cfg = HomeworkTrackerDB.delves 
    if not cfg.enable then return yOffset end 
     
    local hasContent = false 
    local startY = yOffset 
     
    local delves = self:GetBountifulDelveInfo() 

    if not delves or #delves == 0 then
        return startY
    end

    local header = self:CreateSectionHeader(parent, "Bountiful Delves", yOffset) 
    yOffset = yOffset - 20 

    table.sort(delves, function(a, b)
        local za = (addon.zonePriority and addon.zonePriority[a.zone]) or 9999
        local zb = (addon.zonePriority and addon.zonePriority[b.zone]) or 9999
        if za ~= zb then return za < zb end
        if a.zone ~= b.zone then return a.zone < b.zone end
        return a.name < b.name
    end)
    
    local r, g, b = GetColor("delves", nil, 0.85, 0.65, 0.2)

    for _, d in ipairs(delves) do 
      if not d.expansion or expStates[d.expansion] then
        local delve = d 
        hasContent = true 
         
        local bar = self:CreateContainer(parent, yOffset, true) 
        bar.nameText:SetText(delve.name) 
        bar.timeText:SetText(delve.zone)
        local glyph = addon:PlaceRightGlyph(bar, "|A:delves-bountiful:14:14|a", 14, 3, -2)
        bar.icon:Hide() 
         
        addon:SetBarColor(bar, r, g, b, 0.8) 

        local mapID = addon.zoneIDs and addon.zoneIDs[delve.zone]
        if mapID then
            bar.iconButton:Show()
            bar.iconButton:SetSize(16, 16)
            bar.iconButton:ClearAllPoints()
            bar.iconButton:SetPoint("RIGHT", glyph, "RIGHT", 0, 0)

            bar.iconButton:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(delve.name, 1, 1, 1)
                GameTooltip:AddLine(delve.zone, 1, 1, 1)
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("|cff00ff00Click|r to open map", 0.7, 0.7, 0.7, true)
                GameTooltip:AddLine("|cff00ff00Ctrl + Click|r to set waypoint", 0.7, 0.7, 0.7)
                if TomTom and delve.x and delve.y then
                    GameTooltip:AddLine("Arrow only visible in correct zone", 1, 0.5, 0)
                end
                GameTooltip:Show()
            end)
            bar.iconButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

            bar.iconButton:SetScript("OnMouseUp", function(self)
                if IsControlKeyDown() then
                    if TomTom and delve.x and delve.y then
                        local uid = TomTom:AddWaypoint(mapID, delve.x / 100, delve.y / 100, {
                            title = delve.name,
                            persistent = false,
                            minimap = true,
                            world = true
                        })
                        if TomTom.SetCrazyArrow and uid then
                            TomTom:SetCrazyArrow(uid, 60, delve.name)
                        end
                    elseif addon and addon.SetBlizzardWaypoint then
                        addon:SetBlizzardWaypoint(mapID, delve.x / 100, delve.y / 100)
                    end
                else
                    addon:OpenWorldMapTo(mapID)
                end
            end)
        else
            bar.iconButton:Hide()
        end
        bar:EnableMouse(false)
        
        table.insert(self.sections, bar)
        bar:Show()
        yOffset = yOffset - 18
      end
    end
    
    return FinishSection(self, header, hasContent, yOffset, startY)
end
