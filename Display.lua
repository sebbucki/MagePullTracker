-- Mage Pull Tracker: the on-screen counter. One movable frame; the look
-- comes from a style (ns.styles), and every style draws the same scan data.

local _, ns = ...

local COLORS = {
    ["in"] = { 0.25, 0.85, 0.30 },
    mid    = { 1.00, 0.60, 0.12 },
    out    = { 0.92, 0.22, 0.18 },
    unknown = { 0.55, 0.55, 0.55 },   -- the range checks couldn't place it
}
ns.BAND_COLORS = COLORS
-- "|cffRRGGBB" codes for colored text, e.g. the big-pull breakdown.
local HEX = {}
for band, c in pairs(COLORS) do
    HEX[band] = ("|cff%02x%02x%02x"):format(math.floor(c[1] * 255 + 0.5),
        math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end
ns.BAND_HEX = HEX
local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local FADE_TIME = 0.4
local SAMPLE = { ["in"] = 6, mid = 3, out = 2, unknown = 1, total = 12 }   -- shown while unlocked

ns.styles = {}

---------------------------------------------------------------------------
-- Container
---------------------------------------------------------------------------

local box = CreateFrame("Frame", "MagePullTrackerDisplay", UIParent)
box:SetSize(120, 30)
box:SetClampedToScreen(true)
box:SetMovable(true)
box:RegisterForDrag("LeftButton")
box:Hide()
ns.box = box

box:SetScript("OnDragStart", function(self)
    if not ns.db.locked then self:StartMoving() end
end)
box:SetScript("OnDragStop", function(self)
    ns.SavePoint(self, ns.db.display.point)
end)

-- Faint backdrop while unlocked, so there's something to grab.
local grab = box:CreateTexture(nil, "BACKGROUND")
grab:SetAllPoints()
grab:SetColorTexture(1, 1, 1, 0.08)
grab:Hide()

local current          -- the active style's widgets
local currentName

local function ActiveStyle()
    local name = ns.db.display.style
    if not ns.styles[name] then name = "pips" end
    return name, ns.styles[name]
end

local function Draw(data)
    local name, style = ActiveStyle()
    if name ~= currentName then
        if current and current.Hide then current:Hide() end
        currentName = name
        style.widgets = style.widgets or style.Build(box)
        current = style.widgets
    end
    if current.Show then current:Show() end
    local w, h = style.Draw(current, data, ns.db.display)
    box:SetSize(math.max(w, 20), math.max(h, 12))
end

---------------------------------------------------------------------------
-- Show / fade
---------------------------------------------------------------------------

-- Dimmed while channeling Blizzard: the counter shows Arcane Explosion
-- range, which doesn't matter while you're casting from 30 yards.
local DIM = 0.3
local dimmed = false

local function TargetAlpha()
    local a = ns.db.display.alpha
    if dimmed and ns.db.display.dimChannel then a = a * DIM end
    return a
end

function ns.SetDimmed(on)
    dimmed = on and true or false
    if not box.fadeStart then box:SetAlpha(TargetAlpha()) end
end

local function StopFade()
    box.fadeStart = nil
    box:SetAlpha(TargetAlpha())
end

box:SetScript("OnUpdate", function(self)
    if not self.fadeStart then return end
    local t = (GetTime() - self.fadeStart) / FADE_TIME
    if t >= 1 then
        self.fadeStart = nil
        self:Hide()
        self:SetAlpha(TargetAlpha())
    else
        self:SetAlpha(TargetAlpha() * (1 - t))
    end
end)

local function OnScan(s)
    if not ns.db.locked then return end   -- the sample stays up while unlocked
    if s.total == 0 then
        if box:IsShown() and not box.fadeStart then box.fadeStart = GetTime() end
        return
    end
    if box.fadeStart then StopFade() end
    Draw(s)
    box:Show()
end

function ns.RefreshDisplay()
    local d = ns.db.display
    box:SetScale(d.scale)
    box:ClearAllPoints()
    box:SetPoint(d.point[1], UIParent, d.point[2], d.point[3], d.point[4])
    if current and current.Hide then current:Hide() end
    currentName, current = nil, nil
    StopFade()
    if not ns.db.locked then
        Draw(SAMPLE)
        box:Show()
    elseif ns.scan.total > 0 then
        Draw(ns.scan)
        box:Show()
    else
        box:Hide()
    end
end

-- Other movable frames (hit popup, summary) register here: they follow the
-- same lock, and onLock(locked) lets them show or hide their sample.
local movables = {}

-- Ends a drag and writes where the frame landed into the saved table
-- { point, relPoint, x, y } (filled in place, so references stay valid).
function ns.SavePoint(frame, into)
    frame:StopMovingOrSizing()
    local anchor, _, relAnchor, dx, dy = frame:GetPoint(1)
    if not anchor then return end
    into[1], into[2] = anchor, relAnchor or anchor
    into[3], into[4] = math.floor((dx or 0) + 0.5), math.floor((dy or 0) + 0.5)
end

-- getPoint() returns the saved { point, relPoint, x, y } table to update.
function ns.MakeMovable(frame, getPoint, onLock)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self)
        if not ns.db.locked then self:StartMoving() end
    end)
    frame:SetScript("OnDragStop", function(self) ns.SavePoint(self, getPoint()) end)
    local bg = frame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(1, 1, 1, 0.08)
    bg:Hide()
    table.insert(movables, { frame = frame, bg = bg, getPoint = getPoint, onLock = onLock })
    -- Place it right away: a frame with no position isn't drawn at all, and
    -- frames registered after the login RefreshLock would stay unplaced.
    ns.PlaceMovable(frame, getPoint())
    frame:EnableMouse(not ns.db.locked)
    if not ns.db.locked then bg:Show() end
end

-- frame.mptPreview: the frame is borrowed by the settings preview (the
-- leveling panel, 1.1) and stays centered there until it's given back.
function ns.PlaceMovable(frame, p)
    frame:ClearAllPoints()
    if frame.mptPreview then
        frame:SetPoint("CENTER", frame.mptPreview, "CENTER", 0, 0)
        return
    end
    frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
end

function ns.RefreshLock()
    local locked = ns.db.locked
    box:EnableMouse(not locked)
    if locked then grab:Hide() else grab:Show() end
    ns.RefreshDisplay()
    for _, m in ipairs(movables) do
        m.frame:EnableMouse(not locked and not m.frame.mptPreview)
        if locked then m.bg:Hide() else m.bg:Show() end
        ns.PlaceMovable(m.frame, m.getPoint())
        if m.onLock then m.onLock(locked) end
    end
end

ns.OnReady(function()
    ns.OnScan(OnScan)
    ns.RefreshLock()
end)

---------------------------------------------------------------------------
-- Style: pips (default). One dot per enemy, green, orange, then red.
---------------------------------------------------------------------------

local PULSE_TIME, PULSE_GROW = 0.25, 0.45

-- "12" with a colored "6  3  3" under it. Used by the total style and by
-- the pips when a pull is too big for dots. Sizes follow the size setting.
local function MakeTotal(parent)
    local t = {}
    t.total = parent:CreateFontString(nil, "OVERLAY")
    t.split = parent:CreateFontString(nil, "OVERLAY")
    function t:Hide() self.total:Hide(); self.split:Hide() end
    return t
end

local function DrawTotal(t, s, opt)
    local big = math.floor(opt.pipSize * 1.9 + 0.5)
    local small = math.max(10, math.floor(opt.pipSize * 0.95 + 0.5))
    t.total:SetFont(STANDARD_TEXT_FONT, big, "OUTLINE")
    t.split:SetFont(STANDARD_TEXT_FONT, small, "OUTLINE")
    local parent = t.total:GetParent()
    local unknown = s.unknown or 0
    t.total:SetText(s["in"] + s.mid + s.out + unknown)
    t.total:SetTextColor(1, 1, 1)
    local split = ("%s%d|r  %s%d|r  %s%d|r"):format(HEX["in"], s["in"], HEX.mid, s.mid, HEX.out, s.out)
    if unknown > 0 then split = split .. ("  %s?%d|r"):format(HEX.unknown, unknown) end
    t.split:SetText(split)
    local h = big + small + 6
    t.total:ClearAllPoints()
    t.total:SetPoint("TOP", parent, "CENTER", 0, h / 2)
    t.split:ClearAllPoints()
    t.split:SetPoint("TOP", t.total, "BOTTOM", 0, -2)
    t.total:Show(); t.split:Show()
    return math.max(t.total:GetStringWidth(), t.split:GetStringWidth()) + 8, h + 6
end

local function NewPip(parent)
    local pip = CreateFrame("Frame", nil, parent)
    local outer = pip:CreateMaskTexture()
    outer:SetTexture(CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    outer:SetAllPoints()
    local inner = pip:CreateMaskTexture()
    inner:SetTexture(CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    pip.inner = inner
    pip.SetRing = function(self, width)   -- border thickness
        if self.ring == width then return end
        self.ring = width
        inner:ClearAllPoints()
        inner:SetPoint("TOPLEFT", width, -width)
        inner:SetPoint("BOTTOMRIGHT", -width, width)
    end
    pip:SetRing(1.5)
    local border = pip:CreateTexture(nil, "BACKGROUND")
    border:SetAllPoints()
    border:SetColorTexture(0, 0, 0, 1)
    border:AddMaskTexture(outer)
    pip.border = border
    pip.fill = pip:CreateTexture(nil, "ARTWORK")
    pip.fill:SetAllPoints()
    pip.fill:AddMaskTexture(inner)
    -- Pulse: grow and settle back, around the pip's own center.
    pip:SetScript("OnUpdate", function(self)
        if not self.pulseStart then return end
        local t = (GetTime() - self.pulseStart) / PULSE_TIME
        local grow = t >= 1 and 0 or PULSE_GROW * math.sin(t * math.pi)
        if t >= 1 then self.pulseStart = nil end
        local s = self.baseSize * (1 + grow)
        self:SetSize(s, s)
    end)
    return pip
end

ns.styles.pips = {
    label = "Pips",
    Build = function(parent)
        local w = { pips = {}, lastIn = 0, parent = parent }
        w.big = MakeTotal(parent)   -- big-pull fallback
        function w:Hide()
            for _, p in ipairs(self.pips) do p:Hide() end
            self.big:Hide()
        end
        function w:Show() end
        return w
    end,
    Draw = function(w, s, opt)
        local total = s["in"] + s.mid + s.out + (s.unknown or 0)
        if total > opt.pipMax then
            for _, p in ipairs(w.pips) do p:Hide() end
            w.lastIn = s["in"]
            return DrawTotal(w.big, s, opt)
        end
        w.big:Hide()

        local size = opt.pipSize
        local gap = math.max(2, math.floor(size * 0.3 + 0.5))
        local perRow = math.max(1, opt.pipsPerRow)
        local rows = math.max(1, math.ceil(total / perRow))
        local cols = math.min(total, perRow)
        local width = cols * size + (cols - 1) * gap
        local height = rows * size + (rows - 1) * gap
        local parent = w.parent

        -- Right after a cast with misses: the last pips of each band that
        -- had a miss go hollow with a red ring (ns.missMarks, from Hits.lua).
        local marks = ns.missMarks
        if marks and GetTime() >= marks.untilT then
            ns.missMarks, marks = nil, nil
        end

        local n = 0
        local function Place(band, count)
            local missFrom = count - (marks and math.min(marks[band] or 0, count) or 0)
            for k = 1, count do
                n = n + 1
                local pip = w.pips[n]
                if not pip then
                    pip = NewPip(parent)
                    w.pips[n] = pip
                end
                local row = math.floor((n - 1) / perRow)
                local col = (n - 1) % perRow
                local inRow = math.min(perRow, total - row * perRow)
                local rowWidth = inRow * size + (inRow - 1) * gap
                local x = -rowWidth / 2 + size / 2 + col * (size + gap)
                local y = height / 2 - size / 2 - row * (size + gap)
                pip.baseSize = size
                if not pip.pulseStart then pip:SetSize(size, size) end
                pip:ClearAllPoints()
                pip:SetPoint("CENTER", parent, "CENTER", x, y)
                local c = COLORS[band]
                if k > missFrom then
                    -- Missed: thick ring blinking red / white like the
                    -- nameplate, dark center.
                    local r = (math.floor(GetTime() * 5) % 2 == 0) and COLORS.out or { 1, 1, 1 }
                    pip:SetRing(math.max(2.5, size * 0.22))
                    pip.border:SetColorTexture(r[1], r[2], r[3], 1)
                    pip.fill:SetColorTexture(0, 0, 0, 0.6)
                else
                    pip:SetRing(1.5)
                    pip.border:SetColorTexture(0, 0, 0, 1)
                    pip.fill:SetColorTexture(c[1], c[2], c[3], 1)
                end
                pip:Show()
            end
        end
        Place("in", s["in"])
        Place("mid", s.mid)
        Place("out", s.out)
        Place("unknown", s.unknown or 0)
        for i = n + 1, #w.pips do w.pips[i]:Hide() end

        -- A mob just came into range: pulse the newest green pip.
        if s["in"] > w.lastIn and s["in"] > 0 and w.pips[s["in"]] then
            w.pips[s["in"]].pulseStart = GetTime()
        end
        w.lastIn = s["in"]
        return width + 8, height + 8
    end,
}

---------------------------------------------------------------------------
-- Style: numbers (the classic look). Red, orange, green side by side.
---------------------------------------------------------------------------

ns.styles.numbers = {
    label = "Numbers",
    Build = function(parent)
        local w = { texts = {} }
        for _, band in ipairs({ "out", "mid", "in", "unknown" }) do
            local fs = parent:CreateFontString(nil, "OVERLAY")
            local c = COLORS[band]
            fs:SetTextColor(c[1], c[2], c[3])
            w.texts[band] = fs
        end
        function w:Hide() for _, fs in pairs(self.texts) do fs:Hide() end end
        function w:Show() for _, fs in pairs(self.texts) do fs:Show() end end
        return w
    end,
    Draw = function(w, s, opt)
        local size = math.floor(opt.pipSize * 2.6 + 0.5)   -- follows the size setting
        local slot = size * 1.25
        local parent = w.texts["in"]:GetParent()
        for i, band in ipairs({ "out", "mid", "in" }) do
            local fs = w.texts[band]
            fs:SetFont(STANDARD_TEXT_FONT, size, "OUTLINE")
            fs:SetText(s[band])
            fs:ClearAllPoints()
            fs:SetPoint("CENTER", parent, "CENTER", (i - 2) * slot, 0)
            -- Zero counts fade out but keep their slot, so nothing jumps around.
            fs:SetAlpha(s[band] > 0 and 1 or 0)
        end
        -- Enemies the range checks couldn't place: a gray "?N" to the
        -- right, only while there are any (the other three don't move).
        local unknown = s.unknown or 0
        local fs = w.texts.unknown
        fs:SetFont(STANDARD_TEXT_FONT, size, "OUTLINE")
        fs:SetText("?" .. unknown)
        fs:ClearAllPoints()
        fs:SetPoint("CENTER", parent, "CENTER", 2 * slot, 0)
        fs:SetAlpha(unknown > 0 and 1 or 0)
        return slot * (unknown > 0 and 5 or 3), size + 8
    end,
}

---------------------------------------------------------------------------
-- Style: total. "12" with a colored breakdown under it.
---------------------------------------------------------------------------

ns.styles.total = {
    label = "Total",
    Build = function(parent)
        local w = MakeTotal(parent)
        function w:Show() end
        return w
    end,
    Draw = function(w, s, opt) return DrawTotal(w, s, opt) end,
}

---------------------------------------------------------------------------
-- Style: bar. One bar split by band, counts written inside.
---------------------------------------------------------------------------

ns.styles.bar = {
    label = "Bar",
    Build = function(parent)
        local w = { parent = parent, seg = {}, txt = {} }
        w.border = parent:CreateTexture(nil, "BACKGROUND")
        w.border:SetColorTexture(0, 0, 0, 1)
        for _, band in ipairs({ "in", "mid", "out", "unknown" }) do
            local t = parent:CreateTexture(nil, "ARTWORK")
            local c = COLORS[band]
            t:SetColorTexture(c[1], c[2], c[3], 1)
            w.seg[band] = t
            local fs = parent:CreateFontString(nil, "OVERLAY")
            fs:SetTextColor(0, 0, 0)
            w.txt[band] = fs
        end
        function w:Hide()
            self.border:Hide()
            for _, t in pairs(self.seg) do t:Hide() end
            for _, t in pairs(self.txt) do t:Hide() end
        end
        function w:Show() self.border:Show() end
        return w
    end,
    Draw = function(w, s, opt)
        local total = s["in"] + s.mid + s.out + (s.unknown or 0)
        local height = math.max(10, math.floor(opt.pipSize * 1.3 + 0.5))
        local width = math.max(80, opt.pipSize * 11)
        local fontSize = math.max(9, math.floor(height * 0.75 + 0.5))
        w.border:ClearAllPoints()
        w.border:SetSize(width + 2, height + 2)
        w.border:SetPoint("CENTER", w.parent, "CENTER", 0, 0)
        w.border:Show()
        local x = -width / 2
        for _, band in ipairs({ "in", "mid", "out", "unknown" }) do
            local n = s[band] or 0
            local seg, fs = w.seg[band], w.txt[band]
            if n > 0 and total > 0 then
                local sw = width * n / total
                seg:ClearAllPoints()
                seg:SetSize(sw, height)
                seg:SetPoint("LEFT", w.parent, "CENTER", x, 0)
                seg:Show()
                fs:SetFont(STANDARD_TEXT_FONT, fontSize, "")
                fs:SetText(n)
                fs:ClearAllPoints()
                fs:SetPoint("CENTER", seg, "CENTER", 0, 0)
                -- Only label segments wide enough to hold the number.
                if sw >= fontSize * 0.9 then fs:Show() else fs:Hide() end
                x = x + sw
            else
                seg:Hide()
                fs:Hide()
            end
        end
        return width + 10, height + 10
    end,
}

ns.STYLE_ORDER = { "pips", "bar", "total", "numbers" }
