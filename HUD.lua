-- Mage Pull Tracker: the leveling HUD styles added in 1.1, Ledger, Panel
-- and Dock strip. Layouts and colors follow Seb's HUD refinement sheet
-- (Designs\HUD Refinement, reference only); the drawing below is our own.
-- They draw on the leveling panel from Leveling.lua with its text and
-- texture pools, XP bar and reset button; Leveling.lua's Refresh hands over
-- when one of these styles is picked. The four older styles (the Classic
-- pack) stay as they were.
--
-- Shared rules: a line switched off drops out, a group with nothing left
-- drops out, Simple view keeps XP / hour, time to level, the XP bar and
-- gold per hour (Leveling.lua hands over the lines already filtered; the
-- Dock strip loses its tray and tray button), and with
-- background and border both at 0% the text gets an outline so it reads on
-- any ground. Widths only grow during a session (like the Classic pack),
-- so ticking numbers don't make the panel twitch.

local _, ns = ...
local P = ns.LevelingParts
if not P then return end

local panel = P.panel
local HUD = { Draw = {} }
ns.HUD = HUD

for _, key in ipairs({ "ledger", "panel", "dock" }) do
    ns.LEVEL_STYLES[#ns.LEVEL_STYLES + 1] = key
end
ns.LEVEL_STYLE_NAMES.ledger = "Ledger"
ns.LEVEL_STYLE_NAMES.panel = "Panel"
ns.LEVEL_STYLE_NAMES.dock = "Dock strip"

---------------------------------------------------------------------------
-- Colors (from the refinement sheet's refined palette)
---------------------------------------------------------------------------

local function C(hex)
    return { tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255,
             tonumber(hex:sub(5, 6), 16) / 255, hex = hex }
end
local COL = {
    -- values
    big = C("f8f4e9"), value = C("f4efe4"), ledgerPace = C("f6f0e3"),
    ledgerPull = C("f0ede4"), ledgerSession = C("ede6d8"),
    -- labels
    keyLabel = C("eed18b"), ledgerLabel = C("d5c79f"), label = C("cbc7bb"),
    labelZero = C("f5e7c7"), head = C("d4cdbd"), headZero = C("f5e8cd"),
    identity = C("d3c8b3"), unit = C("c5c0b3"), dot = C("8f897c"),
    -- XP line
    xpNums = C("dbd5c8"), ledgerNums = C("e4e2dc"), xpZero = C("faf6ec"),
    pct = C("f8f4e9"), rested = C("a5c5ed"),
    -- accents
    pulls = C("e3c57e"), lvl = C("dfc68a"), trayHead = C("e4ce98"),
    dash = C("c4bdb1"), hidden = C("ff7878"),
    -- coins
    coinNum = C("f1eade"), coinG = C("e8c15a"), coinS = C("c8cfd8"), coinC = C("d48a5e"),
    plus = C("e1d9c7"), neg = C("e9a295"),
    -- XP bar
    xp = C("8651bb"), rest = C("597eae"), track = C("232127"), edge = C("131014"),
    -- frames
    ledgerBg = C("0f0d0c"), bronze = C("b69456"), bronzeHi = C("ebce8e"),
    panelBg = C("11100f"), frame = C("686252"),
}
HUD.COLORS = COL

local function Paint(c, s) return "|cff" .. c.hex .. tostring(s) .. "|r" end

-- A value in its color; "-" (nothing yet) in a muted gray.
local function Val(text, color)
    if text == nil then return nil end
    if text == "-" then return Paint(COL.dash, "-") end
    return Paint(color, text)
end

-- Coins with colored unit letters. Copper is dropped once there's gold, as
-- in the Classic pack. sign: show "+" on a gain. A loss is red, units keep
-- their colors.
local function Money(copper, sign)
    if type(copper) ~= "number" then return Paint(COL.dash, "-") end
    local neg = copper < 0
    copper = math.floor(math.abs(copper) + 0.5)
    local numC = neg and COL.neg or COL.coinNum
    local g, s, c = math.floor(copper / 10000), math.floor(copper % 10000 / 100), copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = Paint(numC, P.Num(g)) .. Paint(COL.coinG, "g") end
    if s > 0 then parts[#parts + 1] = Paint(numC, s) .. Paint(COL.coinS, "s") end
    if (c > 0 and g == 0) or #parts == 0 then parts[#parts + 1] = Paint(numC, c) .. Paint(COL.coinC, "c") end
    local prefix = neg and Paint(COL.neg, "-") or ((sign and copper > 0) and Paint(COL.plus, "+") or "")
    return prefix .. table.concat(parts, " ")
end
HUD.Money = Money

-- The formatted value of a panel line, or nil when there's nothing to show
-- (line off, or no reading yet).
local MONEY_KEYS = { gold = { "goldNet", true }, gph = { "goldHour", false }, glevel = { "goldLevel", true } }
local function Line(lv, v, key, color)
    if not lv.lines[key] then return nil end
    local m = MONEY_KEYS[key]
    if m then
        if v[m[1]] == nil then return nil end
        return Money(v[m[1]], m[2])
    end
    return Val(v[key], color)
end

---------------------------------------------------------------------------
-- Fonts and text
---------------------------------------------------------------------------

-- Ledger uses the game font (Friz Quadrata), Panel and Dock strip Arial
-- Narrow, unless a panel font is picked in the settings. Arial Narrow only
-- on clients written in Latin letters; elsewhere the game font, which has
-- the client's own letters.
local LATIN = { enUS = true, enGB = true, deDE = true, frFR = true, esES = true, esMX = true, itIT = true, ptBR = true }
local NARROW = "Fonts\\ARIALN.TTF"
local function FontFor(lv, narrow)
    if lv.font and lv.font ~= ns.DEFAULT_FONT then return ns.FontFile(lv.font) end
    if narrow then
        local loc = GetLocale and GetLocale()
        if loc == nil or LATIN[loc] then return NARROW end
    end
    return STANDARD_TEXT_FONT
end
HUD.FontFor = FontFor

-- Background and border both at 0%: outlined text, brighter labels.
local function Zero(lv)
    return (lv.bgAlpha or 0) <= 0.001 and (lv.borderAlpha or 0) <= 0.001
end
HUD.Zero = Zero

local function Identity(lv, v)
    local lvl = "Lv " .. tostring(v.level or "?")
    if lv.headerName and v.name then return v.name .. " \194\183 " .. lvl end
    return lvl
end

local function W(fs) return P.Width(fs) end

-- Placement waits until the width is known. Sides: "L" left edge x from the
-- left, "A" right edge x from the left, "R" right edge x from the right.
local function Sheet()
    local sh = { items = {} }
    function sh:Put(fs, side, x, y, point) self.items[#self.items + 1] = { fs, side, x, y, point } end
    function sh:Place(width)
        for _, it in ipairs(self.items) do
            local fs, side, x, y, point = it[1], it[2], it[3], it[4], it[5]
            if side == "L" then
                fs:SetJustifyH("LEFT")
                fs:SetPoint(point or "TOPLEFT", panel, "TOPLEFT", x, y)
            else
                fs:SetJustifyH("RIGHT")
                fs:SetPoint(point or "TOPRIGHT", panel, "TOPLEFT", side == "A" and x or (width - x), y)
            end
        end
    end
    return sh
end

-- XP text for the bar: numbers left, percent and rested right (per the bar
-- text setting). restedWord: " rested" where there's room for it.
local function XPText(lv, v, restedWord)
    if not v.xpCur or not v.xpMax or v.xpMax <= 0 then return nil, nil end
    local mode = lv.bar.text
    local left, right
    if mode == "both" or mode == "numbers" then left = P.Num(v.xpCur) .. " / " .. P.Num(v.xpMax) end
    if mode == "both" or mode == "percent" then
        right = Paint(COL.pct, ("%.1f%%"):format(v.xpCur / v.xpMax * 100))
        if lv.bar.rested and (v.rested or 0) > 0 then
            right = right .. "  " .. Paint(COL.rested, ("+%.1f%%%s"):format(v.rested / v.xpMax * 100, restedWord or ""))
        end
    end
    return left, right
end

local function RestedPct(lv, v)
    if not (lv.bar.rested and v.xpMax and v.xpMax > 0) then return nil end
    if (v.rested or 0) <= 0 then return "-" end
    return ("+%.1f%%"):format(v.rested / v.xpMax * 100)
end

---------------------------------------------------------------------------
-- Frame, XP bar, buttons
---------------------------------------------------------------------------

local skin
local function Skin(style, lv, w, h)
    if not skin then
        skin = { bg = panel:CreateTexture(nil, "BACKGROUND", nil, -6), hi = panel:CreateTexture(nil, "BORDER"), edges = {} }
        for i = 1, 4 do skin.edges[i] = panel:CreateTexture(nil, "BORDER") end
        HUD.skin = skin   -- for the offline tests
    end
    local bg = style == "ledger" and COL.ledgerBg or COL.panelBg
    local edge = style == "ledger" and COL.bronze or COL.frame
    local ba = lv.borderAlpha or 0
    skin.bg:ClearAllPoints()
    skin.bg:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, 0)
    skin.bg:SetSize(w, h)
    skin.bg:SetColorTexture(bg[1], bg[2], bg[3], lv.bgAlpha or 0)
    skin.bg:Show()
    local spots = { { 0, 0, w, 1 }, { 0, -h + 1, w, 1 }, { 0, 0, 1, h }, { w - 1, 0, 1, h } }
    for i, t in ipairs(skin.edges) do
        local s = spots[i]
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", panel, "TOPLEFT", s[1], s[2])
        t:SetSize(s[3], s[4])
        t:SetColorTexture(edge[1], edge[2], edge[3], ba)
        t:Show()
    end
    -- Ledger: a faint lighter line inside the top edge
    if style == "ledger" then
        skin.hi:ClearAllPoints()
        skin.hi:SetPoint("TOPLEFT", panel, "TOPLEFT", 1, -1)
        skin.hi:SetSize(w - 2, 1)
        skin.hi:SetColorTexture(COL.bronzeHi[1], COL.bronzeHi[2], COL.bronzeHi[3], 0.22 * ba)
        skin.hi:Show()
    else
        skin.hi:Hide()
    end
    -- the panel's own (tooltip) frame stays out of sight
    pcall(P.PaintPanel, { 0, 0, 0, 0 }, { 0, 0, 0, 0 })
end

-- Bar height: the style's own unless one is set in the settings.
local function BarH(lv, default)
    local h = lv.bar.height or 0
    return h >= 4 and h or default
end

-- The XP bar between x1 (from the left) and x2 (from the right) at y.
local function Bar(lv, v, x1, x2, y, h, width)
    local rb, xb = P.restBar, P.xpBar
    rb:ClearAllPoints()
    rb:SetPoint("TOPLEFT", panel, "TOPLEFT", x1, y)
    rb:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -x2, y)
    rb:SetHeight(h)
    local col = (lv.bar.color == "purple" and COL.xp) or P.BAR_RGB[lv.bar.color] or COL.xp
    xb:SetStatusBarColor(col[1], col[2], col[3], 1)
    rb:SetStatusBarColor(COL.rest[1], COL.rest[2], COL.rest[3], 1)
    P.barBg:SetColorTexture(COL.track[1], COL.track[2], COL.track[3], 0.9)
    P.barEdge:SetColorTexture(COL.edge[1], COL.edge[2], COL.edge[3], 1)
    rb:SetMinMaxValues(0, v.xpMax)
    rb:SetValue(lv.bar.rested and math.min(v.xpMax, v.xpCur + (v.rested or 0)) or 0)
    xb:SetMinMaxValues(0, v.xpMax)
    xb:SetValue(v.xpCur)
    P.barLeft:SetText("")
    P.barRight:SetText("")
    rb:Show()
    P.PlaceTicks(lv, width)
end

local function NoBar() P.restBar:Hide() end

-- Reset button: point on the button, x from the left, y.
local function Reset(lv, point, x, y)
    local b = P.resetBtn
    if not (lv.resetButton and y) then b:Hide() return end
    b:ClearAllPoints()
    b:SetPoint(point, panel, "TOPLEFT", x, y)
    b:Show()
end

-- Dock strip: open/close button for the detail tray, a small chevron drawn
-- with lines (no texture file needed).
local dockBtn = CreateFrame("Button", nil, panel)
dockBtn:SetSize(14, 14)
dockBtn:SetFrameLevel((panel:GetFrameLevel() or 1) + 5)
dockBtn:Hide()
local chevron = {}
if dockBtn.CreateLine then
    for i = 1, 2 do
        local l = dockBtn:CreateLine(nil, "ARTWORK")
        l:SetThickness(1.5)
        chevron[i] = l
    end
else
    dockBtn.text = dockBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    dockBtn.text:SetPoint("CENTER")
end
local function DrawChevron(open, bright)
    local c = bright and COL.big or COL.unit
    if #chevron == 2 then
        local d = open and 1 or -1   -- open: points up (click to close)
        chevron[1]:SetStartPoint("CENTER", dockBtn, -4, -2 * d)
        chevron[1]:SetEndPoint("CENTER", dockBtn, 0, 2 * d)
        chevron[2]:SetStartPoint("CENTER", dockBtn, 0, 2 * d)
        chevron[2]:SetEndPoint("CENTER", dockBtn, 4, -2 * d)
        for _, l in ipairs(chevron) do l:SetColorTexture(c[1], c[2], c[3], 1) end
    else
        dockBtn.text:SetText(open and "-" or "+")
        dockBtn.text:SetTextColor(c[1], c[2], c[3])
    end
end
dockBtn:SetScript("OnClick", function()
    local lv = ns.db.leveling
    lv.dockOpen = not lv.dockOpen
    P.Refresh()
end)
dockBtn:SetScript("OnEnter", function(self)
    DrawChevron(ns.db.leveling.dockOpen, true)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(ns.db.leveling.dockOpen and "Hide the details" or "Show the details", 1, 1, 1)
    GameTooltip:Show()
end)
dockBtn:SetScript("OnLeave", function()
    DrawChevron(ns.db.leveling.dockOpen, false)
    GameTooltip:Hide()
end)
HUD.dockButton = dockBtn

-- Back to a Classic pack style: hide what only the HUD styles use.
function HUD.Leave()
    if skin then
        skin.bg:Hide(); skin.hi:Hide()
        for _, t in ipairs(skin.edges) do t:Hide() end
    end
    dockBtn:Hide()
end

-- A 1 px rule across the inner width at y.
local function Hairline(padX, y, alpha)
    local t = P.Tex({ 1, 1, 1, alpha })
    t:SetPoint("TOPLEFT", panel, "TOPLEFT", padX, y)
    t:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -padX, y)
    t:SetHeight(1)
end

local function HiddenNote(T, sh, size, x, y)
    local fs = T(size, COL.hidden, "XP is hidden by the game right now")
    sh:Put(fs, "L", x, y)
    return W(fs)
end

---------------------------------------------------------------------------
-- Ledger (228 px at text size 12): name and level, XP line and bar, then
-- Pace, Pulls and Session groups as label / value rows. Game font.
---------------------------------------------------------------------------

local LEDGER_GROUPS = {
    { { "xph", "XP / hour" }, { "ttl", "To level" }, { "pulls", "Pulls left" } },
    { { "xppull", "XP / pull" }, { "kpp", "Kills / pull" }, { "kph", "Kills / hour" }, { "kills", "Kills left" } },
    { { "tlevel", "On this level" }, { "sxp", "Session XP" }, { "stime", "Session time" }, { "gold", "Gold" },
      { "gph", "Gold / hour" }, { "glevel", "Gold this level" } },
}
local LEDGER_SIMPLE = { { { "xph", "XP / hour" }, { "ttl", "To level" } }, { { "gph", "Gold / hour" } } }

HUD.Draw.ledger = function(lv, v)
    local s = lv.size
    local f = s / 12
    local z = Zero(lv)
    local file, flags = FontFor(lv, false), z and "OUTLINE" or ""
    local function T(size, color, text) local fs = P.Text(size, color, file, flags); fs:SetText(text); return fs end
    local padX, padY = 10, 8
    local sh, need, y = Sheet(), 0, -padY
    local resetY, barY, barH

    if lv.header then
        local id = T(s - 1, z and COL.headZero or COL.identity, Identity(lv, v))
        sh:Put(id, "L", padX, y)
        need = math.max(need, W(id) + (lv.resetButton and 22 or 0))
        if lv.resetButton then resetY = y + 2 end
        y = y - (s - 1) - 6
    end
    if ns.xpState == "hidden" then
        need = math.max(need, HiddenNote(T, sh, s - 1, padX, y))
        y = y - s - 4
    end
    if v.xpCur then
        local l, r = XPText(lv, v, "")
        if l or r then
            local lw, rw = 0, 0
            if l then local fs = T(s - 1, z and COL.xpZero or COL.ledgerNums, l); sh:Put(fs, "L", padX, y); lw = W(fs) end
            if r then local fs = T(s - 1, COL.pct, r); sh:Put(fs, "R", padX, y); rw = W(fs) end
            need = math.max(need, lw + rw + 12)
            y = y - (s - 1) - 4
        end
        if lv.lines.bar then
            barY, barH = y, BarH(lv, math.floor(8 * f + 0.5))
            y = y - barH - 8
        else
            y = y - 4
        end
    end

    local first = true
    for gi, group in ipairs(lv.simple and LEDGER_SIMPLE or LEDGER_GROUPS) do
        local pace = gi == 1
        local valueColor = pace and COL.ledgerPace or (gi == 2 and COL.ledgerPull or COL.ledgerSession)
        local labelColor = pace and COL.keyLabel or (z and COL.labelZero or COL.ledgerLabel)
        local rows = {}
        for _, item in ipairs(group) do
            local key = item[1]
            local text = Line(lv, v, key, key == "xph" and COL.big or valueColor)
            if text then rows[#rows + 1] = { item[2], text } end
        end
        if #rows > 0 then
            if not first then y = y - 6 end
            first = false
            local vs = pace and s + 2 or s
            for _, row in ipairs(rows) do
                local l = T(s, labelColor, row[1])
                local r = T(vs, valueColor, row[2])
                sh:Put(l, "L", padX, y - (vs - s))
                sh:Put(r, "R", padX, y)
                need = math.max(need, W(l) + 14 + W(r))
                y = y - vs - 3
            end
        end
    end

    -- no name line to sit on: the reset button gets its own row
    if lv.resetButton and not resetY then
        y = y - 2
        resetY = y
        y = y - 16
    end
    local width = P.Keep("ledgerW", math.max(math.floor(228 * f + 0.5), math.ceil(need) + padX * 2))
    sh:Place(width)
    if barY then Bar(lv, v, padX, padX, barY, barH, width - padX * 2) else NoBar() end
    Reset(lv, "TOPRIGHT", width - padX + 3, resetY)
    dockBtn:Hide()
    local height = math.floor(-y + padY - 3 + 0.5)
    Skin("ledger", lv, width, height)
    return width, height
end

---------------------------------------------------------------------------
-- Panel (256 px at text size 12): XP / hour big with To level and Pulls
-- left beside it, XP bar with its numbers under it, a two-column grid, and
-- name, level and time on this level at the bottom. Arial Narrow.
---------------------------------------------------------------------------

local PANEL_LEFT = { { "xppull", "XP/pull" }, { "kpp", "Kills/pull" }, { "kph", "Kills/h" }, { "kills", "Kills left" } }
local PANEL_RIGHT = { { "sxp", "Session XP" }, { "stime", "Session" }, { "gold", "Gold" }, { "gph", "Gold/h" },
                      { "glevel", "Level gold" } }

HUD.Draw.panel = function(lv, v)
    local s, o = lv.size, lv.lines
    local f = s / 12
    local z = Zero(lv)
    local file, flags = FontFor(lv, true), z and "OUTLINE" or ""
    local function T(size, color, text) local fs = P.Text(size, color, file, flags); fs:SetText(text); return fs end
    local padX, padY = 11, 9
    local sh, need, y = Sheet(), 0, -padY
    local barY, barH, resetY
    local head = z and COL.headZero or COL.head

    if ns.xpState == "hidden" then
        need = math.max(need, HiddenNote(T, sh, s, padX, y))
        y = y - s - 6
    end

    -- headline: XP / hour (big) left, To level and Pulls left right
    local big, sub = s + 8, s + 4
    local cells = {}
    local HERO = { xph = { "XP / hour", COL.big, big }, ttl = { "To level", COL.value, sub }, pulls = { "Pulls left", COL.pulls, sub } }
    for _, key in ipairs({ "xph", "ttl", "pulls" }) do
        local text = Line(lv, v, key, HERO[key][2])
        if text then
            local h = HERO[key]
            local lab, val = T(s, head, h[1]), T(h[3], h[2], text)
            cells[key] = { lab = lab, val = val, w = math.max(W(lab), W(val)) }
        end
    end
    if cells.xph or cells.ttl or cells.pulls then
        local drop = cells.xph and (big - sub) or 0   -- bottoms line up with the big number
        if cells.xph then
            sh:Put(cells.xph.lab, "L", padX, y)
            sh:Put(cells.xph.val, "L", padX, y - s - 2)
        end
        local rx = padX
        for _, key in ipairs({ "pulls", "ttl" }) do
            local c = cells[key]
            if c then
                sh:Put(c.lab, "R", rx, y - drop)
                sh:Put(c.val, "R", rx, y - drop - s - 2)
                rx = rx + c.w + math.floor(18 * f + 0.5)
            end
        end
        need = math.max(need, (cells.xph and (cells.xph.w + 16) or 0) + (rx - padX))
        y = y - (s + 2) - (cells.xph and big or sub) - 7
    end

    -- XP bar, numbers under it
    if v.xpCur then
        if o.bar then
            barY, barH = y, BarH(lv, math.floor(6 * f + 0.5))
            y = y - barH - 4
        end
        local l, r = XPText(lv, v, " rested")
        if l or r then
            local lw, rw = 0, 0
            if l then local fs = T(s, z and COL.xpZero or COL.xpNums, l); sh:Put(fs, "L", padX, y); lw = W(fs) end
            if r then local fs = T(s, COL.pct, r); sh:Put(fs, "R", padX, y); rw = W(fs) end
            need = math.max(need, lw + rw + 14)
            y = y - s - 6
        elseif barY then
            y = y - 3
        end
    end

    -- the grid (not in Simple view)
    if not lv.simple then
        local labelC = z and COL.labelZero or COL.label
        local function Column(items)
            local rows, lw, vw = {}, 0, 0
            for _, item in ipairs(items) do
                local text = Line(lv, v, item[1], COL.value)
                if text then
                    local l, r = T(s + 1, labelC, item[2]), T(s + 1, COL.value, text)
                    rows[#rows + 1] = { l, r }
                    lw, vw = math.max(lw, W(l)), math.max(vw, W(r))
                end
            end
            return rows, (#rows > 0) and (lw + 10 + vw) or 0
        end
        local left, wl = Column(PANEL_LEFT)
        local right, wr = Column(PANEL_RIGHT)
        if #left + #right > 0 then
            y = y - 1
            Hairline(padX, y, z and 0.16 or 0.08)
            y = y - 7
            local leftW = math.max(math.floor(102 * f + 0.5), wl)
            local rightW = math.max(math.floor(118 * f + 0.5), wr)
            local rowH = s + 5
            for i, row in ipairs(left) do
                sh:Put(row[1], "L", padX, y - (i - 1) * rowH)
                sh:Put(row[2], "A", padX + leftW, y - (i - 1) * rowH)
            end
            local rightX = (#left > 0) and (padX + leftW + 14) or padX
            for i, row in ipairs(right) do
                sh:Put(row[1], "L", rightX, y - (i - 1) * rowH)
                sh:Put(row[2], "R", padX, y - (i - 1) * rowH)
            end
            need = math.max(need, (#left > 0 and (leftW + 14) or 0) + (#right > 0 and rightW or 0))
            y = y - math.max(#left, #right) * rowH - 2
        end
    end

    -- footer: name and level, time on this level (and gold per hour in
    -- Simple view), reset button on the right
    local parts = {}
    if lv.header then parts[#parts + 1] = Identity(lv, v) end
    if o.tlevel and v.tlevel then parts[#parts + 1] = "On level " .. Val(v.tlevel, z and COL.headZero or COL.identity) end
    if lv.simple then
        local gph = Line(lv, v, "gph")
        if gph then parts[#parts + 1] = gph .. Paint(COL.unit, "/h") end
    end
    if #parts > 0 or lv.resetButton then
        y = y - 1
        if #parts > 0 then
            local fs = T(s, z and COL.headZero or COL.identity, table.concat(parts, " \194\183 "))
            sh:Put(fs, "L", padX, y)
            need = math.max(need, W(fs) + (lv.resetButton and 22 or 0))
        end
        resetY = y + 2
        y = y - math.max(s, 14) - 2
    end

    local width = P.Keep("panelW", math.max(math.floor(256 * f + 0.5), math.ceil(need) + padX * 2))
    sh:Place(width)
    if barY then Bar(lv, v, padX, padX, barY, barH, width - padX * 2) else NoBar() end
    Reset(lv, "TOPRIGHT", width - padX + 3, resetY)
    dockBtn:Hide()
    local height = math.floor(-y + padY - 2 + 0.5)
    Skin("panel", lv, width, height)
    return width, height
end

---------------------------------------------------------------------------
-- Dock strip (524 px at text size 12): one line with level, XP %, pace,
-- pulls and gold per hour, a thin XP rail under it, and a detail tray that
-- opens below (button on the right). The tray hangs under the panel's
-- frame, so opening it doesn't move the strip. Arial Narrow.
---------------------------------------------------------------------------

local TRAY = {
    { { "xph", "XP/h", "big" }, { "ttl", "To level" }, { "pulls", "Pulls left", "pulls" }, { "kills", "Kills left" } },
    { { "xppull", "XP/pull" }, { "kpp", "Kills/pull" }, { "kph", "Kills/h" } },
    { { "sxp", "Session XP" }, { "stime", "Session" }, { "gold", "Gold" }, { "gph", "Gold/h" }, { "glevel", "Level gold" } },
}
local TRAY_W = { 138, 106, 96, 128 }   -- design widths at text size 12 (minimums)

HUD.Draw.dock = function(lv, v)
    local s, o = lv.size, lv.lines
    local f = s / 12
    local z = Zero(lv)
    local file, flags = FontFor(lv, true), z and "OUTLINE" or ""
    local function T(size, color, text) local fs = P.Text(size, color, file, flags); fs:SetText(text); return fs end
    local padX = 9
    local stripH = math.floor(28 * f + 0.5)
    local mid = -math.floor(stripH / 2 + 0.5)
    local sh = Sheet()
    local dot = "  " .. Paint(COL.dot, "\194\183") .. "  "
    local function Unit(t) return " " .. Paint(COL.unit, t) end

    -- the strip, in groups with a thin divider between them
    local groups = {}
    local g = {}
    if lv.header then g[#g + 1] = Paint(COL.lvl, "Lv " .. tostring(v.level or "?")) end
    if v.xpCur and v.xpMax and v.xpMax > 0 and (lv.bar.text == "both" or lv.bar.text == "percent") then
        g[#g + 1] = Paint(COL.pct, ("%.1f%%"):format(v.xpCur / v.xpMax * 100))
        local r = RestedPct(lv, v)
        if r and r ~= "-" then g[#g + 1] = Paint(COL.rested, r) end
    end
    if ns.xpState == "hidden" then g[#g + 1] = Paint(COL.hidden, "XP hidden") end
    if #g > 0 then groups[#groups + 1] = table.concat(g, " ") end
    g = {}
    local xph = Line(lv, v, "xph", COL.big)
    if xph then g[#g + 1] = xph .. Unit("XP/h") end
    local ttl = Line(lv, v, "ttl", COL.value)
    if ttl then g[#g + 1] = ttl .. Unit("to level") end
    if #g > 0 then groups[#groups + 1] = table.concat(g, dot) end
    g = {}
    local pulls = Line(lv, v, "pulls", COL.pulls)
    if pulls then g[#g + 1] = pulls .. Unit("pulls") end
    local per = Line(lv, v, "xppull", COL.value)
    if per then g[#g + 1] = per .. Unit("/p") end
    if #g > 0 then groups[#groups + 1] = table.concat(g, dot) end
    local gph = Line(lv, v, "gph")
    if gph then groups[#groups + 1] = gph .. Paint(COL.unit, "/h") end

    local x = padX
    for i, text in ipairs(groups) do
        local fs = T(s + 1, COL.value, text)
        sh:Put(fs, "L", x, mid, "LEFT")
        x = x + W(fs)
        if i < #groups then
            local d = P.Tex({ 1, 1, 1, z and 0.26 or 0.14 })
            d:SetPoint("TOPLEFT", panel, "TOPLEFT", x + 10, mid + 6)
            d:SetSize(1, 12)
            x = x + 21
        end
    end
    local tray = not lv.simple   -- Simple view: the strip alone, no tray or tray button
    local buttons = (tray and 14 or 0) + (lv.resetButton and 18 or 0)
    local need = x + 14 + buttons + padX

    -- the XP rail
    local railH, barOn = 0, v.xpCur and o.bar
    if barOn then railH = BarH(lv, 4) end

    -- the tray
    local trayH, trayNeed = 0, 0
    if tray and lv.dockOpen then
        local top = -(stripH + railH) - 7
        local labelC = z and COL.labelZero or COL.label
        local rowH = s + 5
        local cols = {}
        -- column 1: who, XP, rested, time on this level
        local c1 = { rows = {} }
        if lv.header then c1.title = T(s, COL.trayHead, Identity(lv, v)) end
        if v.xpCur and v.xpMax then c1.rows[#c1.rows + 1] = { "XP", P.Num(v.xpCur) .. " / " .. P.Num(v.xpMax) } end
        local rp = v.xpCur and RestedPct(lv, v)
        if rp then c1.rows[#c1.rows + 1] = { "Rested", Val(rp, COL.rested) } end
        local tl = Line(lv, v, "tlevel", COL.value)
        if tl then c1.rows[#c1.rows + 1] = { "On level", tl } end
        cols[1] = c1
        for i, items in ipairs(TRAY) do
            local c = { rows = {} }
            for _, item in ipairs(items) do
                local text = Line(lv, v, item[1], COL[item[3] or "value"])
                if text then c.rows[#c.rows + 1] = { item[2], text } end
            end
            cols[i + 1] = c
        end
        local cx, most = 10, 0
        for i, c in ipairs(cols) do
            if c.title or #c.rows > 0 then
                local lw, vw, made = 0, 0, {}
                for _, row in ipairs(c.rows) do
                    local l, r = T(s, labelC, row[1]), T(s, COL.value, row[2])
                    made[#made + 1] = { l, r }
                    lw, vw = math.max(lw, W(l)), math.max(vw, W(r))
                end
                local cw = math.max(math.floor(TRAY_W[i] * f + 0.5), lw + 10 + vw, c.title and W(c.title) or 0)
                local ry = top
                if c.title then
                    sh:Put(c.title, "L", cx, ry)
                    ry = ry - rowH
                end
                for _, pair in ipairs(made) do
                    sh:Put(pair[1], "L", cx, ry)
                    sh:Put(pair[2], "A", cx + cw, ry)
                    ry = ry - rowH
                end
                most = math.max(most, (c.title and 1 or 0) + #made)
                cx = cx + cw + 12
            end
        end
        if most > 0 then
            trayH = 7 + most * rowH + 5
            trayNeed = cx - 12 + 10
        end
    end

    local width = P.Keep("dockW", math.max(math.floor(524 * f + 0.5), math.ceil(need), math.ceil(trayNeed)))
    sh:Place(width)
    if barOn then Bar(lv, v, 1, 1, -stripH, railH, width - 2) else NoBar() end
    local bx = width - padX
    if lv.resetButton then
        Reset(lv, "RIGHT", bx + 2, mid)
        bx = bx - 18
    else
        Reset(lv, "RIGHT", nil, nil)
    end
    if tray then
        dockBtn:ClearAllPoints()
        dockBtn:SetPoint("RIGHT", panel, "TOPLEFT", bx, mid)
        DrawChevron(lv.dockOpen, false)
        dockBtn:Show()
    else
        dockBtn:Hide()
    end
    Skin("dock", lv, width, stripH + railH + trayH)
    return width, stripH + railH
end
