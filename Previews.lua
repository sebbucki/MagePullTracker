-- Mage Pull Tracker: settings previews (1.1). Drawn by the addon with the
-- real drawing code and sample data, no pictures: the range counter in
-- your style next to three mock nameplates carrying your marker, a sample
-- hit popup, the sample pull summary and sample buttons with casts left.
-- The leveling preview borrows the real panel (ns.PreviewLeveling in
-- Leveling.lua). Each preview has :Draw(), called whenever a setting
-- changes while its page is open.

local _, ns = ...
local P = {}
ns.Preview = P

local ICON_FALLBACK = "Interface\\Icons\\INV_Misc_QuestionMark"
local AE = 8439
local DIM_CHANNEL = 0.3   -- Display.lua dims the counter this much while channeling

local function Caption(parent, template)
    local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
    fs:SetJustifyH("CENTER")
    ns.W.Color(fs, ns.W.COLORS.muted)
    return fs
end

local function Icon() return ns.SpellIcon(AE) or ICON_FALLBACK end

---------------------------------------------------------------------------
-- Range: counter + three mock nameplates + the breakdown
---------------------------------------------------------------------------

P.SCENES = { "typical", "large", "channel", "empty", "unknown" }
P.SCENE_NAMES = { typical = "Typical pack", large = "Large pull", channel = "Channeling Blizzard",
                  empty = "No enemies", unknown = "Range unknown" }

-- Counts and the bands of the three mock plates for a scene. Without
-- leeway the edge band doesn't exist (those enemies count as out).
function P.SceneData(scene)
    local d = ns.db.display
    local s, plates
    if scene == "large" then
        local n = math.max((d.pipMax or 20) + 6, 24)
        s, plates = { ["in"] = n - 4, mid = 2, out = 1, unknown = 1 }, { "in", "in", "in" }
    elseif scene == "empty" then
        s, plates = { ["in"] = 0, mid = 0, out = 0, unknown = 0 }, {}
    elseif scene == "unknown" then
        s, plates = { ["in"] = 0, mid = 0, out = 0, unknown = 6 }, { "unknown", "unknown", "unknown" }
    else   -- typical, channel
        s, plates = { ["in"] = 12, mid = 3, out = 2, unknown = 2 }, { "in", "in", "mid" }
    end
    if not ns.db.leeway then
        s.out, s.mid = s.out + s.mid, 0
        for i, b in ipairs(plates) do if b == "mid" then plates[i] = "out" end end
    end
    s.total = s["in"] + s.mid + s.out + s.unknown
    return s, plates
end

local PLATE_NAMES = { "Bear", "Boar", "Wolf" }
local BLINK_EVERY, BLINK_TIME = 4, 1.5   -- the middle plate blinks like a missed cast

local function MockPlate(parent, name, health)
    local p = CreateFrame("Frame", nil, parent)
    p:SetSize(76, 8)
    local edge = p:CreateTexture(nil, "BACKGROUND")
    edge:SetAllPoints()
    edge:SetColorTexture(0, 0, 0, 1)
    local bar = CreateFrame("StatusBar", nil, p)
    bar:SetPoint("TOPLEFT", 1, -1)
    bar:SetPoint("BOTTOMRIGHT", -1, 1)
    bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    bar:SetStatusBarColor(0.80, 0.12, 0.10)
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(health)
    local back = bar:CreateTexture(nil, "BACKGROUND")
    back:SetAllPoints()
    back:SetColorTexture(0.16, 0.03, 0.03, 0.9)
    local label = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("BOTTOM", p, "TOP", 0, 2)
    label:SetTextColor(1, 0.3, 0.25)
    label:SetText(name)
    p.bar, p.label = bar, label
    return p
end

-- The Target tab reuses the live formatter with fixed inputs. This is
-- independent of the player's current target, even with no plates up.
local function TargetSample(well)
    local R = ns.TargetRange
    local pane = CreateFrame("Frame", nil, well)
    pane:SetAllPoints(well)
    pane:Hide()
    local plate = MockPlate(pane, "Gordok Ogre", 0.86)
    local number = pane:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    local spot = CreateFrame("Frame", nil, pane)
    spot:SetPoint("CENTER", pane, "TOP", 0, -90)
    spot:SetSize(1, 1)
    -- a stand-in hit popup for "Above the hit popup"
    local popup = CreateFrame("Frame", nil, pane)
    popup:SetPoint("CENTER", pane, "TOP", 0, -112)
    popup:SetSize(80, 32)
    local hit = popup:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    hit:SetPoint("CENTER")
    hit:SetText("12 hit")
    hit:SetTextColor(1, 0.82, 0)
    local heading = pane:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    heading:SetPoint("TOPLEFT", 14, -168)
    heading:SetText("Example with a 30 yd spell")
    local samples = {
        { "Up close", 0, 5, true },
        { "In spell range", 25, 30, true },
        { "Past spell range", 30, 35, false },
        { "Far away", 40, math.huge, false },
    }
    for i, row in ipairs(samples) do
        local name = Caption(pane, "GameFontHighlight")
        name:SetPoint("TOPLEFT", 14, -166 - 27 * i)
        name:SetText(row[1])
        row.value = pane:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.value:SetPoint("RIGHT", name, "LEFT", 260, 0)
        row.value:SetFont(STANDARD_TEXT_FONT, 14, "")
    end
    pane.number, pane.popup = number, popup
    function pane:Draw()
        local opt = ns.db.targetRange
        local side = opt.anchor
        local dx = side == "LEFT" and 62 or (side == "RIGHT" and -62 or 0)
        plate:ClearAllPoints()
        plate:SetPoint("CENTER", pane, "TOP", dx, -90)
        local onPlate = side ~= "FREE" and side ~= "POPUP"
        if onPlate then plate:Show() else plate:Hide() end
        if side == "TOP" then plate.label:Hide() else plate.label:Show() end
        if side == "POPUP" then popup:Show() else popup:Hide() end
        R.Style(number)
        R.Pin(number, onPlate and plate or nil, spot, opt.gap, popup)
        R.Paint(number, 20, 25, true)
        for _, row in ipairs(samples) do
            R.Paint(row.value, row[2], row[3], row[4])
        end
    end
    return pane
end

function P.Range(well, width, height)
    local o = { scene = "typical", widgets = {} }
    o.target = TargetSample(well)
    local pack = CreateFrame("Frame", nil, well)
    pack:SetAllPoints(well)
    local areaW, areaH = width - 16, 92

    local area = CreateFrame("Frame", nil, pack)
    area:SetPoint("TOP", pack, "TOP", 0, -8)
    area:SetSize(areaW, areaH)
    local host = CreateFrame("Frame", nil, area)
    host:SetPoint("CENTER", area, "CENTER", 0, 0)
    host:SetSize(areaW, areaH)
    o.counter = host
    local empty = Caption(area)
    empty:SetPoint("CENTER")
    empty:SetWidth(areaW - 10)
    empty:SetText("No enemies fighting you: the counter fades out.")

    local row = CreateFrame("Frame", nil, pack)
    row:SetPoint("TOP", area, "BOTTOM", 0, -6)
    row:SetSize(areaW, 96)
    o.plates = {}
    for i = 1, 3 do
        local p = MockPlate(row, PLATE_NAMES[i], ({ 0.95, 0.7, 0.85 })[i])
        p:SetPoint("CENTER", row, "CENTER", (i - 2) * 92, -4)
        o.plates[i] = p
    end

    local head = pack:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    head:SetPoint("TOPLEFT", row, "BOTTOMLEFT", 2, -6)
    head:SetText("Visible enemies")
    local total = pack:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    total:SetPoint("TOPRIGHT", row, "BOTTOMRIGHT", -2, -6)
    local lines = pack:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lines:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -5)
    lines:SetWidth(areaW - 4)
    lines:SetJustifyH("LEFT")
    lines:SetSpacing(3)
    local info = Caption(pack)
    info:SetPoint("TOPLEFT", lines, "BOTTOMLEFT", 0, -6)
    info:SetWidth(areaW - 4)
    info:SetJustifyH("LEFT")
    o.total, o.lines, o.info = total, lines, info

    local bands   -- the plates' bands in the current scene
    local function Markers()
        local flash = ns.db.nameplate.flash and bands and bands[2]
            and (GetTime() % BLINK_EVERY) < BLINK_TIME
        for i, p in ipairs(o.plates) do
            local band = bands and bands[i]
            if band then
                p:Show()
                ns.PreviewMarker(p, ns.BAND_COLORS[band], i == 2 and flash or false)
            else
                p:Hide()
            end
        end
    end
    o.Markers = Markers

    function o:Draw()
        local page = ns.settingsPages.range
        local target = page.tab == 3
        if self.showingTarget ~= target then
            self.showingTarget = target
            well:ClearAllPoints()
            well:SetPoint("TOPLEFT", page.previewCol, "TOPLEFT", 0, target and -24 or -58)
            if target then
                page.scene:Hide()
                pack:Hide()
                self.target:Show()
            else
                self.target:Hide()
                pack:Show()
                page.scene:Show()
            end
        end
        if target then self.target:Draw() return end
        local d = ns.db.display
        local s, plateBands = P.SceneData(self.scene)
        bands = plateBands
        local name = ns.styles[d.style] and d.style or "pips"
        for key, w in pairs(self.widgets) do
            if key ~= name and w.Hide then w:Hide() end
        end
        if s.total == 0 then
            if self.widgets[name] and self.widgets[name].Hide then self.widgets[name]:Hide() end
            empty:Show()
        else
            empty:Hide()
            local style = ns.styles[name]
            local w = self.widgets[name]
            if not w then
                w = style.Build(host)
                self.widgets[name] = w
            end
            if w.Show then w:Show() end
            local cw, ch = style.Draw(w, s, d)
            local scale = math.min(1, areaW / math.max(cw or 1, 1), areaH / math.max(ch or 1, 1))
            host:SetScale(scale)
            host:SetSize(areaW / scale, areaH / scale)
        end
        local dim = (self.scene == "channel" and d.dimChannel) and DIM_CHANNEL or 1
        host:SetAlpha((d.alpha or 1) * dim)
        Markers()

        local H = ns.BAND_HEX
        total:SetText(s.total)
        local parts = {
            ("%s%d|r in AE range"):format(H["in"], s["in"]),
            ("%s%d|r near the edge"):format(H.mid, s.mid),
            ("%s%d|r out of range"):format(H.out, s.out),
            ("%s%d|r can't check"):format(H.unknown, s.unknown),
        }
        lines:SetText(parts[1] .. "     " .. parts[2] .. "\n" .. parts[3] .. "     " .. parts[4])
        local note
        if self.scene == "large" and name == "pips" then
            note = ("Above %d enemies the pips switch to a total."):format(d.pipMax)
        elseif self.scene == "channel" then
            note = d.dimChannel and "Dimmed while you channel Blizzard." or "Dimming while channeling is off."
        elseif self.scene == "unknown" then
            note = "Gray: the game's range checks can't tell."
        elseif not ns.db.leeway then
            note = "Leeway is off, so enemies near the edge count as out."
        else
            note = ""
        end
        info:SetText(note)
    end

    -- the middle plate blinks; markers are repainted a few times a second
    local wait = 0
    pack:SetScript("OnUpdate", function(_, elapsed)
        wait = wait - (elapsed or 0)
        if wait > 0 then return end
        wait = 0.05
        Markers()
    end)
    return o
end

---------------------------------------------------------------------------
-- Hit popup: a cast that missed one, and a clean sweep
---------------------------------------------------------------------------

-- A popup line in a holder: the holder sits at the spot, the line scales
-- inside it around its own middle (a scaled frame's offsets scale too).
local function PopupLine(parent)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetSize(1, 1)
    local f = CreateFrame("Frame", nil, holder)
    f:SetPoint("CENTER", holder, "CENTER", 0, 0)
    f.text = f:CreateFontString(nil, "OVERLAY")
    f.icon = f:CreateTexture(nil, "OVERLAY")
    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    f.holder = holder
    return f
end

-- Same layout as the real popup: the icon left of the text, both sized
-- from the popup size.
local function DrawPopupLine(f, hits, total, maxW)
    local h = ns.db.hits
    local size = h.size
    ns.ApplyPopupFont(f.text, size)
    local text, color = ns.FormatHits(hits, total, false)
    f.text:SetText(text)
    f.text:SetTextColor(color[1], color[2], color[3])
    local iconW = 0
    f.text:ClearAllPoints()
    if h.icon then
        local s = math.floor(size * 0.95 + 0.5)
        local gap = math.max(3, math.floor(size * 0.2 + 0.5))
        f.icon:SetTexture(Icon())
        f.icon:SetSize(s, s)
        f.icon:Show()
        iconW = s + gap
        f.text:SetPoint("CENTER", f, "CENTER", iconW / 2, 0)
        f.icon:ClearAllPoints()
        f.icon:SetPoint("RIGHT", f.text, "LEFT", -gap, 0)
    else
        f.icon:Hide()
        f.text:SetPoint("CENTER", f, "CENTER", 0, 0)
    end
    local w = (f.text:GetStringWidth() or 0) + iconW + 8
    local scale = math.min(1, maxW / math.max(w, 1))
    f:SetScale(scale)
    f:SetSize(w, size + 8)
    return (size + 8) * scale
end

function P.Popup(well, width, height)
    local o = {}
    local a, b = PopupLine(well), PopupLine(well)
    a.holder:SetPoint("CENTER", well, "TOP", 0, -height * 0.32)
    b.holder:SetPoint("CENTER", well, "TOP", 0, -height * 0.62)
    local capA, capB = Caption(well), Caption(well)
    capA:SetPoint("TOP", well, "TOP", 0, -height * 0.32 - 30)
    capB:SetPoint("TOP", well, "TOP", 0, -height * 0.62 - 30)
    capA:SetText("A cast that missed one")
    capB:SetText("Every enemy hit (it pops in game)")
    local off = Caption(well)
    off:SetPoint("BOTTOM", well, "BOTTOM", 0, 10)
    o.lines = { a, b }
    function o:Draw()
        DrawPopupLine(a, 9, 10, width - 20)
        DrawPopupLine(b, 10, 10, width - 20)
        local on = ns.db.hits.enabled
        a:SetAlpha(on and 1 or ns.W.DIM)
        b:SetAlpha(on and 1 or ns.W.DIM)
        off:SetText(on and "" or "The hit popup is off.")
    end
    return o
end

---------------------------------------------------------------------------
-- Pull reports: the sample summary, as a popup and/or a chat line
---------------------------------------------------------------------------

function P.Summary(well, width, height)
    local o = {}
    local holder = CreateFrame("Frame", nil, well)
    holder:SetPoint("TOP", well, "TOP", 0, -14)
    holder:SetSize(1, 1)
    local box = CreateFrame("Frame", nil, holder)
    box:SetPoint("TOP", holder, "TOP", 0, 0)
    local text = box:CreateFontString(nil, "OVERLAY")
    text:SetPoint("TOP", box, "TOP", 0, 0)
    text:SetJustifyH("CENTER")
    text:SetSpacing(3)
    local chat = well:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    chat:SetPoint("BOTTOMLEFT", well, "BOTTOMLEFT", 10, 30)
    chat:SetWidth(width - 20)
    chat:SetJustifyH("LEFT")
    local note = Caption(well)
    note:SetPoint("BOTTOM", well, "BOTTOM", 0, 10)
    o.text, o.chat = text, chat
    function o:Draw()
        local popupText, chatText = ns.SummarySample()
        local mode = ns.db.summary.mode
        local popup = mode == "POPUP" or mode == "BOTH"
        local inChat = mode == "CHAT" or mode == "BOTH"
        ns.ApplyPopupFont(text, ns.db.summary.size)
        text:SetText(popupText)
        text:SetTextColor(1, 1, 1)
        local w = math.max(text:GetStringWidth() or 0, 10)
        local h = math.max(text:GetStringHeight() or 0, 10)
        local room = inChat and (height - 120) or (height - 50)
        local scale = math.min(1, (width - 20) / w, room / h)
        box:SetScale(scale)
        box:SetSize(w, h)
        if popup then box:Show() else box:Hide() end
        chat:SetText(inChat and ("|cff6fb7ffMage Pull Tracker|r: " .. chatText) or "")
        local on = ns.db.hits.enabled
        box:SetAlpha(on and 1 or ns.W.DIM)
        if not on then
            note:SetText("Needs Hit feedback on: summaries count its casts.")
        elseif mode == "OFF" then
            note:SetText("Summaries are off (/mpt pulls still lists them).")
        else
            note:SetText("Sample pull with your font and size.")
        end
    end
    return o
end

---------------------------------------------------------------------------
-- Casts left: sample action buttons, and the icon bar when it's on
---------------------------------------------------------------------------

local SAMPLE_COUNTS = { 7, 2, 1 }
local BAR_COUNTS = { 7, 2, 0 }

local function SampleButton(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.edge = f:CreateTexture(nil, "BACKGROUND")
    f.edge:SetPoint("TOPLEFT", -1, 1)
    f.edge:SetPoint("BOTTOMRIGHT", 1, -1)
    f.edge:SetColorTexture(0, 0, 0, 0.9)
    f.tex = f:CreateTexture(nil, "ARTWORK")
    f.tex:SetAllPoints()
    f.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    f.zero = f:CreateTexture(nil, "ARTWORK", nil, 1)   -- over the icon, under the count
    f.zero:SetAllPoints()
    f.zero:SetColorTexture(0.95, 0.1, 0.1, 0.5)   -- the icon bar's "none left" fill
    f.zero:Hide()
    f.count = f:CreateFontString(nil, "OVERLAY")
    return f
end

local function StyleCount(f, n)
    local c = ns.db.casts
    local a, x, y = ns.CastCountPoint()
    f.count:ClearAllPoints()
    f.count:SetPoint(a, f, a, x, y)
    ns.SetFontSafe(f.count, ns.FontFile(c.font), c.size, "OUTLINE")
    f.count:SetText(n)
    if c.lowColors and ns.CastCountColor then
        f.count:SetTextColor(ns.CastCountColor(n))
    else
        f.count:SetTextColor(1, 1, 1)
    end
end

function P.Casts(well, width, height)
    local o = { buttons = {}, icons = {} }
    local headA = Caption(well)
    headA:SetPoint("TOP", well, "TOP", 0, -12)
    headA:SetText("On your action buttons")
    local rowA = CreateFrame("Frame", nil, well)
    rowA:SetPoint("TOP", headA, "BOTTOM", 0, -8)
    rowA:SetSize(width - 20, 44)
    for i = 1, 3 do
        local f = SampleButton(rowA)
        f:SetSize(40, 40)
        f:SetPoint("CENTER", rowA, "CENTER", (i - 2) * 56, 0)
        o.buttons[i] = f
    end
    local headB = Caption(well)
    headB:SetPoint("TOP", rowA, "BOTTOM", 0, -16)
    headB:SetText("Icon bar")
    local rowB = CreateFrame("Frame", nil, well)
    rowB:SetPoint("TOP", headB, "BOTTOM", 0, -8)
    rowB:SetSize(width - 20, height - 140)
    for i = 1, 3 do o.icons[i] = SampleButton(rowB) end
    local note = Caption(well)
    note:SetPoint("BOTTOM", well, "BOTTOM", 0, 10)
    note:SetWidth(width - 20)
    o.rowA, o.rowB, o.note = rowA, rowB, note

    function o:Draw()
        local c = ns.db.casts
        local icon = Icon()
        for i, f in ipairs(self.buttons) do
            f.tex:SetTexture(icon)
            StyleCount(f, SAMPLE_COUNTS[i])
        end
        rowA:SetAlpha(c.buttons and 1 or ns.W.DIM)
        -- the icon bar: your icon size and icons per row, scaled to fit
        local size, gap, perRow = c.iconSize, 4, math.max(1, c.perRow)
        local cols = math.min(3, perRow)
        local rows = math.ceil(3 / perRow)
        local w = cols * size + (cols - 1) * gap
        local h = rows * size + (rows - 1) * gap
        local scale = math.min(1, (width - 30) / w, (height - 150) / h)
        for i, f in ipairs(self.icons) do
            local col, r = (i - 1) % perRow, math.floor((i - 1) / perRow)
            f:SetScale(scale)
            f:SetSize(size, size)
            f:ClearAllPoints()
            -- a scaled frame's offsets are scaled with it: these are in its own units
            f:SetPoint("TOPLEFT", rowB, "TOP", -w / 2 + col * (size + gap), -r * (size + gap))
            f.tex:SetTexture(icon)
            StyleCount(f, BAR_COUNTS[i])
            if BAR_COUNTS[i] == 0 and c.redZero then f.zero:Show() else f.zero:Hide() end
        end
        rowB:SetAlpha(c.bar and 1 or ns.W.DIM)
        if not (c.buttons or c.bar) then
            note:SetText("Both are off.")
        elseif c.lowColors then
            note:SetText("Yellow at 2 casts left, red at 1.")
        else
            note:SetText("Counts stay white.")
        end
    end
    return o
end

---------------------------------------------------------------------------
-- Leveling: the real panel, borrowed while the page is open
---------------------------------------------------------------------------

-- Gold (1.1.0-test9): the real gold frame, borrowed the same way
function P.Gold(well, width, height)
    local o = {}
    local spot = CreateFrame("Frame", nil, well)
    spot:SetPoint("TOP", well, "TOP", 0, -6)
    spot:SetSize(width - 8, height - 34)
    local note = Caption(well)
    note:SetPoint("BOTTOM", well, "BOTTOM", 0, 10)
    note:SetWidth(width - 20)
    o.spot, o.note = spot, note
    function o:Show() if ns.PreviewGold then ns.PreviewGold(spot) end end
    function o:Hide() if ns.PreviewGold then ns.PreviewGold(nil) end end
    function o:Draw()
        if ns.RefreshGoldFrame then ns.RefreshGoldFrame() end
        if not ns.isMage then
            note:SetText("")
        elseif not ns.db.gold.frame then
            note:SetText("Off: gold shows on the leveling panel. Shown here only.")
        else
            note:SetText("Your gold frame, live. Drag it in game while unlocked.")
        end
    end
    return o
end

function P.Leveling(well, width, height)
    local o = {}
    local spot = CreateFrame("Frame", nil, well)
    spot:SetPoint("TOP", well, "TOP", 0, -6)
    spot:SetSize(width - 8, height - 34)
    local note = Caption(well)
    note:SetPoint("BOTTOM", well, "BOTTOM", 0, 10)
    note:SetWidth(width - 20)
    o.spot, o.note = spot, note
    function o:Show() if ns.PreviewLeveling then ns.PreviewLeveling(spot) end end
    function o:Hide() if ns.PreviewLeveling then ns.PreviewLeveling(nil) end end
    function o:Draw()
        local lv = ns.db.leveling
        if not ns.isMage then
            note:SetText("")
        elseif ns.xpState == "max" then
            note:SetText("Max level: the panel has nothing to count.")
        elseif not lv.enabled then
            note:SetText("The panel is off: shown here only.")
        else
            note:SetText("Your panel, live. Drag it in game while unlocked.")
        end
    end
    return o
end
