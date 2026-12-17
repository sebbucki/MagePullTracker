-- Mage Pull Tracker: minimap button and data broker feed (rewritten for 1.0.1).
--
-- Written from the requirements in HANDOFF.md ("Minimap button
-- requirements", M1-M8), not from any other addon's minimap code.
--  M1 sits on the minimap's edge at the saved angle (degrees, 0 = east,
--     counterclockwise), default 205
--  M2 round minimap: on the circle; any other shape: on the square's edge
--  M3 left-drag moves it around the edge, the angle is saved on release,
--     and that release isn't taken as a click
--  M4 left click: settings window on/off; right click: lock/unlock frames
--  M5 tooltip: name, leveling numbers when known, the two click actions
--  M6 hidden when the Extras setting is off
--  M7 mage icon in the usual round minimap button frame
--  M8 if another addon loaded LibDataBroker-1.1: an XP/h feed with the
--     same clicks and tooltip

local _, ns = ...

local SIZE = 32
local OUTSIDE = 10        -- how far the button's center sits past the edge
local BORDER = "Interface\\Minimap\\MiniMap-TrackingBorder"
local BACKGROUND = "Interface\\Minimap\\UI-Minimap-Background"
local HIGHLIGHT = "Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight"

local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end

---------------------------------------------------------------------------
-- Shared actions (button and broker)
---------------------------------------------------------------------------

local function Clicked(button)
    if button == "RightButton" then
        ns.db.locked = not ns.db.locked
        if ns.ApplyAll then ns.ApplyAll() end
        ns.Print(ns.db.locked and "locked." or "unlocked: drag the frames, right-click the minimap button to lock.")
    elseif ns.ToggleSettings then
        ns.ToggleSettings()
    end
end

local function FillTooltip(tip)
    tip:AddLine("Mage Pull Tracker")
    for _, line in ipairs(ns.LevelingSummary and ns.LevelingSummary() or {}) do
        tip:AddLine(line, 1, 1, 1)
    end
    tip:AddLine("Left click: settings", 0.7, 0.7, 0.7)
    tip:AddLine("Right click: " .. (ns.db.locked and "unlock" or "lock") .. " frames", 0.7, 0.7, 0.7)
end

---------------------------------------------------------------------------
-- Placement (M1, M2)
---------------------------------------------------------------------------

-- x, y offset from the minimap's center for an angle in degrees.
local function EdgeOffset(angle)
    local rad = math.rad(angle)
    local dx, dy = math.cos(rad), math.sin(rad)
    local w = Minimap:GetWidth()
    if type(w) ~= "number" or w <= 0 then w = 140 end
    local r = w / 2 + OUTSIDE
    local shape = GetMinimapShape and ns.Ask(GetMinimapShape)
    if shape and shape ~= "ROUND" then
        -- Square: stretch the direction until it touches the square's edge.
        local m = math.max(math.abs(dx), math.abs(dy))
        if m > 0 then dx, dy = dx / m, dy / m end
    end
    return dx * r, dy * r
end

local button

local function Place()
    local x, y = EdgeOffset(ns.db.minimap.angle or ns.defaults.minimap.angle)
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

-- Angle from the minimap's center to the mouse, or nil if the game can't
-- say (heavily changed minimaps): then the button just stays put.
local function CursorAngle()
    local cx, cy = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    local mx, my = Minimap:GetCenter()
    if not (cx and cy and mx and my) or type(scale) ~= "number" or scale <= 0 then return nil end
    return math.deg(atan2(cy / scale - my, cx / scale - mx)) % 360
end

---------------------------------------------------------------------------
-- The button (M3-M7)
---------------------------------------------------------------------------

local function Build()
    button = CreateFrame("Button", "MagePullTrackerMinimapButton", Minimap)
    button:SetSize(SIZE, SIZE)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel((Minimap:GetFrameLevel() or 1) + 5)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:RegisterForDrag("LeftButton")

    local bg = button:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(BACKGROUND)
    bg:SetSize(20, 20)
    bg:SetPoint("CENTER", 0, 1)
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetSize(19, 19)
    icon:SetPoint("CENTER", 0, 1)
    ns.SetMageIcon(icon)
    local ring = button:CreateTexture(nil, "OVERLAY")
    ring:SetTexture(BORDER)
    ring:SetSize(54, 54)
    ring:SetPoint("TOPLEFT")
    button:SetHighlightTexture(HIGHLIGHT)

    -- The mouse release that ends a drag can also count as a click in the
    -- same frame (same GetTime): that one is ignored.
    local dropAt
    button:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local angle = CursorAngle()
            if angle then
                ns.db.minimap.angle = angle
                Place()
            end
        end)
    end)
    button:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        dropAt = GetTime()
        local angle = ns.db.minimap.angle or ns.defaults.minimap.angle
        ns.db.minimap.angle = math.floor(angle * 10 + 0.5) / 10
        Place()
    end)
    button:SetScript("OnClick", function(_, which)
        if dropAt and GetTime() == dropAt then return end
        Clicked(which)
    end)
    button:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        FillTooltip(GameTooltip)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
end

function ns.RefreshMinimap()
    if not button then return end
    if ns.db.minimap.show then
        Place()
        button:Show()
    else
        button:Hide()
    end
end

---------------------------------------------------------------------------
-- Data broker feed (M8)
---------------------------------------------------------------------------

local function StartBroker()
    local ldb = LibStub and LibStub("LibDataBroker-1.1", true)
    if not ldb or not ldb.NewDataObject then return end
    -- The id stays "MagePullTracker" (what 1.0.0 used): broker displays
    -- remember their settings per id. The label is what people read.
    local file, c = ns.MageIcon()
    local obj = ldb:NewDataObject("MagePullTracker", {
        type = "data source",
        label = "Mage Pull Tracker",
        text = "XP/h: -",
        icon = file,
        iconCoords = c and { c[1], c[2], c[3], c[4] } or nil,   -- the class sheet needs its crop
        OnClick = function(_, which) Clicked(which) end,
        OnTooltipShow = function(tip) FillTooltip(tip) end,
    })
    if not obj then return end
    ns.broker = obj
    local function Update()
        local lines = ns.LevelingSummary and ns.LevelingSummary() or {}
        obj.text = lines[1] or "XP/h: -"
        C_Timer.After(5, Update)
    end
    Update()
end

ns.OnReady(function()
    Build()
    ns.RefreshMinimap()
    pcall(StartBroker)
end)
