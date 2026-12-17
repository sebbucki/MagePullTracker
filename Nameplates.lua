-- Mage Pull Tracker: nameplate indicators. A small marker on each enemy
-- fighting you, colored by its range band, plus a blink on mobs a cast
-- missed (ns.FlashUnit).

local _, ns = ...

local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local SQRT2 = math.sqrt(2)
local FLASH_TIME, FLASH_SCALE = 1.5, 1.6
local WHITE = { 1, 1, 1 }

ns.SHAPES = { "square", "circle", "diamond", "arrow", "seal", "quatrefoil", "drop", "dart", "iconround", "icon" }
ns.SHAPE_NAMES = { square = "Square", circle = "Circle", diamond = "Diamond", arrow = "Arrow",
    seal = "Arcane seal", quatrefoil = "Quatrefoil", drop = "Mana drop", dart = "Dart",
    iconround = "AE icon, round", icon = "AE icon, square" }
-- Icon markers: the spell icon in a frame of the band's color, square or
-- round (the round one uses the same circle mask as the Circle shape).
-- Full color when in range, gray and darker otherwise. (Idea from
-- Guidemmo's Mage AOE Guide; see HANDOFF provenance.)
local ICON_DIM = 0.5
-- Our own round-icon textures (tools/make_textures.py draws them): a ring
-- tinted with the band color and a circle mask, each at 16, 32 and 64 px.
-- The smallest one at least as big as the marker on screen is used, so the
-- game only shrinks them a little (big textures shrunk a lot look jagged).
local MEDIA = "Interface\\AddOns\\MagePullTracker\\Media\\"
local RING_ICON_INSET = 0.135   -- icon starts inside the ring (fraction of size)
local function TextureSize(m, s)
    local px = s * ((m.GetEffectiveScale and m:GetEffectiveScale()) or 1)
    if GetPhysicalScreenSize then
        local ok, _, h = pcall(GetPhysicalScreenSize)
        if ok and type(h) == "number" and h > 0 then px = px * h / 768 end
    end
    if px <= 16 then return 16 elseif px <= 32 then return 32 end
    return 64
end
local ICON_FALLBACK = "Interface\\Icons\\INV_Misc_QuestionMark"
ns.ANCHORS = { "TOP", "BOTTOM", "LEFT", "RIGHT" }
ns.ANCHOR_NAMES = { TOP = "Above", BOTTOM = "Below", LEFT = "Left", RIGHT = "Right" }
local OPPOSITE = { TOP = "BOTTOM", BOTTOM = "TOP", LEFT = "RIGHT", RIGHT = "LEFT" }
-- Where the marker's center is, relative to the plate's anchor point, in
-- marker sizes (Above: half a marker up from the plate's top edge, ...).
local CENTER_SHIFT = { TOP = { 0, 0.5 }, BOTTOM = { 0, -0.5 }, LEFT = { -0.5, 0 }, RIGHT = { 0.5, 0 } }
-- The arrow always points at the nameplate.
local ARROW_TURN = { TOP = 0, BOTTOM = math.pi, LEFT = math.pi / 2, RIGHT = -math.pi / 2 }
-- Drawn marker art (1.0.1-test16; tools/make_marker_art.py, sources in
-- "Arcane Markers\Masters\SOURCES.txt"): white body tinted with the band
-- color, black outline. Drawn pointing down; `turn` ones are rotated to
-- point at the nameplate like the arrow.
local ART = {
    seal       = { file = "Seal" },
    quatrefoil = { file = "Quatrefoil" },
    drop       = { file = "Drop", turn = true },
    dart       = { file = "Dart", turn = true },
}

local markers = {}     -- plate frame -> marker
local flashUntil = {}  -- plate frame -> time the blink ends
local styleGen = 1     -- bumped when a setting changes; markers restyle lazily

function ns.RestyleMarkers() styleGen = styleGen + 1 end

-- The plate frame for a unit, or nil. Forbidden plates (friendly ones in
-- instances) can't be touched by addons, so they count as missing.
local findPlate = C_NamePlate and C_NamePlate.GetNamePlateForUnit
local function PlateOf(unit)
    if not findPlate then return nil end
    local found, plate = pcall(findPlate, unit)
    if not found or not plate then return nil end
    if plate.IsForbidden and plate:IsForbidden() then return nil end
    return plate
end

---------------------------------------------------------------------------
-- Building shapes
---------------------------------------------------------------------------

-- Gets (or makes once) a named part of a marker, and shows it.
-- Newer clients snap textures to whole screen pixels, which can make
-- small scaled art and circle masks look jagged. Turn that off where the
-- client has the calls (1.0.1-test7; how much it helps is an in-game call).
local function Smooth(r)
    if r and r.SetSnapToPixelGrid then pcall(r.SetSnapToPixelGrid, r, false) end
    if r and r.SetTexelSnappingBias then pcall(r.SetTexelSnappingBias, r, 0) end
    return r
end

local function Part(m, key, make)
    local p = m.parts[key]
    if not p then
        p = Smooth(make())
        if p.mptMask then Smooth(p.mptMask) end
        m.parts[key] = p
    end
    p:Show()
    return p
end

-- A line between two points (relative to the marker's center), stretched
-- past its ends by extA / extB.
local function Line(line, m, x1, y1, x2, y2, thick, extA, extB)
    local dx, dy = x2 - x1, y2 - y1
    local len = math.sqrt(dx * dx + dy * dy)
    if len > 0 then
        local ux, uy = dx / len, dy / len
        x1, y1 = x1 - ux * extA, y1 - uy * extA
        x2, y2 = x2 + ux * extB, y2 + uy * extB
    end
    line:SetStartPoint("CENTER", m, x1, y1)
    line:SetEndPoint("CENTER", m, x2, y2)
    line:SetThickness(thick)
end

local function BlackLine(m, layer)
    local l = m:CreateLine(nil, layer)
    l:SetColorTexture(0, 0, 0, 1)
    return l
end

-- Put the marker on its plate at a scale (1, or bigger while blinking).
-- It's anchored by its center, and the offsets are divided by the scale:
-- a scaled frame's offsets are scaled with it, so without that a blinking
-- marker with big offsets jumped away from its plate (1.0.1-test5, Seb's
-- video with -60 offsets). This way it grows in place.
local function Place(m, plate, scale)
    local o = ns.db.nameplate
    local anchor = OPPOSITE[o.anchor] and o.anchor or "TOP"
    local shift = CENTER_SHIFT[anchor]
    local cx, cy = o.x + shift[1] * o.size, o.y + shift[2] * o.size
    m:SetScale(scale)
    m:ClearAllPoints()
    m:SetPoint("CENTER", plate, anchor, cx / scale, cy / scale)
    m.placedScale = scale
end

local function Style(m, plate)
    local o = ns.db.nameplate
    m.gen = styleGen
    for _, p in pairs(m.parts) do p:Hide() end
    wipe(m.fills)
    wipe(m.tints)
    m.icon = nil

    local s = o.size
    local anchor = OPPOSITE[o.anchor] and o.anchor or "TOP"
    m:SetSize(s, s)
    Place(m, plate, 1)

    local shape = o.shape
    if (shape == "diamond" or shape == "arrow") and not m.CreateLine then shape = "square" end
    if shape == "circle" and not m.CreateMaskTexture then shape = "square" end
    if shape == "iconround" and not m.CreateMaskTexture then shape = "icon" end
    local art = ART[shape]

    if shape == "circle" then
        Part(m, "cBorder", function()
            local mask = m:CreateMaskTexture()
            mask:SetTexture(CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            mask:SetAllPoints()
            local t = m:CreateTexture(nil, "BACKGROUND")
            t:SetAllPoints()
            t:SetColorTexture(0, 0, 0, 1)
            t:AddMaskTexture(mask)
            return t
        end)
        table.insert(m.fills, Part(m, "cFill", function()
            local mask = m:CreateMaskTexture()
            mask:SetTexture(CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            mask:SetPoint("TOPLEFT", 1, -1)
            mask:SetPoint("BOTTOMRIGHT", -1, 1)
            local t = m:CreateTexture(nil, "ARTWORK")
            t:SetAllPoints()
            t:AddMaskTexture(mask)
            return t
        end))

    elseif shape == "diamond" then
        -- A square turned 45 degrees: one thick line corner to corner.
        local a = s / SQRT2
        local h = a / (2 * SQRT2)
        Line(Part(m, "dBorder", function() return BlackLine(m, "BACKGROUND") end), m, -h, -h, h, h, a, 0, 0)
        local af = math.max(1, a - 2)
        local hf = af / (2 * SQRT2)
        local fill = Part(m, "dFill", function() return m:CreateLine(nil, "ARTWORK") end)
        Line(fill, m, -hf, -hf, hf, hf, af, 0, 0)
        table.insert(m.fills, fill)

    elseif shape == "arrow" then
        -- A chevron pointing at the nameplate.
        local h = s / 2
        local t = math.max(2, math.floor(s * 0.2 + 0.5))
        local turn = ARROW_TURN[anchor]
        local c, sn = math.cos(turn), math.sin(turn)
        local function R(x, y) return x * c - y * sn, x * sn + y * c end
        local tx, ty = R(0, -h / 2)
        for i, side in ipairs({ -1, 1 }) do
            local ex, ey = R(side * h, h / 2)
            Line(Part(m, "aBorder" .. i, function() return BlackLine(m, "BACKGROUND") end),
                m, ex, ey, tx, ty, t + 2, 1, t / 2 + 1)
            local fill = Part(m, "aFill" .. i, function() return m:CreateLine(nil, "ARTWORK") end)
            Line(fill, m, ex, ey, tx, ty, t, 0, t / 2)
            table.insert(m.fills, fill)
        end

    elseif art then
        local tex = Part(m, "artTex", function()
            local t = m:CreateTexture(nil, "ARTWORK")
            t:SetAllPoints()
            return t
        end)
        tex:SetTexture(MEDIA .. art.file .. TextureSize(m, s))
        if tex.SetRotation then tex:SetRotation(art.turn and ARROW_TURN[anchor] or 0) end
        table.insert(m.tints, tex)

    elseif shape == "iconround" then
        -- The icon cut round by our circle mask, under our ring texture
        -- (black edge baked in, ring tinted with the band color). Insets and
        -- texture sizes are set on every restyle so they follow the size.
        local n = TextureSize(m, s)
        m.icon = Part(m, "rIcon", function()
            local tex = m:CreateTexture(nil, "ARTWORK")
            local mask = m:CreateMaskTexture()
            tex:AddMaskTexture(mask)
            tex.mptMask = mask
            return tex
        end)
        local inset = s * RING_ICON_INSET
        m.icon:ClearAllPoints()
        m.icon:SetPoint("TOPLEFT", inset, -inset)
        m.icon:SetPoint("BOTTOMRIGHT", -inset, inset)
        m.icon.mptMask:SetTexture(MEDIA .. "Circle" .. n, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        m.icon.mptMask:ClearAllPoints()
        m.icon.mptMask:SetAllPoints(m.icon)
        m.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        m.icon:SetTexture(ns.SpellIcon(ns.SPELL_IDS.ae) or ICON_FALLBACK)
        local ring = Part(m, "rRingTex", function()
            local tex = m:CreateTexture(nil, "OVERLAY")
            tex:SetAllPoints()
            return tex
        end)
        ring:SetTexture(MEDIA .. "Ring" .. n)
        table.insert(m.tints, ring)

    elseif shape == "icon" then
        table.insert(m.fills, Part(m, "iFrame", function()
            local t = m:CreateTexture(nil, "BACKGROUND")
            t:SetAllPoints()
            return t
        end))
        m.icon = Part(m, "iIcon", function()
            local t = m:CreateTexture(nil, "ARTWORK")
            t:SetTexCoord(0.07, 0.93, 0.07, 0.93)   -- trim the icon's own edge
            return t
        end)
        -- The colored edge scales with the marker size (set on every restyle).
        local inset = math.max(1, math.floor(s / 12 + 0.5))
        m.icon:ClearAllPoints()
        m.icon:SetPoint("TOPLEFT", inset, -inset)
        m.icon:SetPoint("BOTTOMRIGHT", -inset, inset)
        m.icon:SetTexture(ns.SpellIcon(ns.SPELL_IDS.ae) or ICON_FALLBACK)

    else -- square
        Part(m, "sBorder", function()
            local t = m:CreateTexture(nil, "BACKGROUND")
            t:SetAllPoints()
            t:SetColorTexture(0, 0, 0, 1)
            return t
        end)
        table.insert(m.fills, Part(m, "sFill", function()
            local t = m:CreateTexture(nil, "ARTWORK")
            t:SetPoint("TOPLEFT", 1, -1)
            t:SetPoint("BOTTOMRIGHT", -1, 1)
            return t
        end))
    end
end

-- store: which table keeps the marker (the settings preview has its own,
-- so a scan never hides it).
local function MarkerFor(plate, store)
    store = store or markers
    local m = store[plate]
    if not m then
        m = CreateFrame("Frame", nil, plate)
        m.parts, m.fills, m.tints = {}, {}, {}
        store[plate] = m
    end
    if m.gen ~= styleGen then Style(m, plate) end
    return m
end

---------------------------------------------------------------------------
-- Showing
---------------------------------------------------------------------------

-- Colors and places a marker: its band color, or the blink's red / white
-- (bigger) while flashing.
local function ShowMarker(m, plate, color, flashing)
    if flashing then
        color = (math.floor(GetTime() * 5) % 2 == 0) and WHITE or ns.BAND_COLORS.out
    end
    local scale = flashing and FLASH_SCALE or 1
    if m.placedScale ~= scale then Place(m, plate, scale) end
    for _, f in ipairs(m.fills) do f:SetColorTexture(color[1], color[2], color[3], 1) end
    for _, t in ipairs(m.tints) do t:SetVertexColor(color[1], color[2], color[3]) end
    if m.icon then
        local lit = flashing or color == ns.BAND_COLORS["in"]
        local v = lit and 1 or ICON_DIM
        m.icon:SetDesaturated(not lit)
        m.icon:SetVertexColor(v, v, v)
    end
    m:Show()
end

local function Paint(unit, color)
    local plate = PlateOf(unit)
    if not plate then return end
    local untilT = flashUntil[plate]
    local flashing = untilT and GetTime() < untilT
    if untilT and not flashing then flashUntil[plate] = nil end
    -- A blinking mob shows even when the indicator is turned off.
    if not ((color and ns.db.nameplate.enabled) or flashing) then
        local m = markers[plate]
        if m then m:Hide() end
        return
    end
    ShowMarker(MarkerFor(plate), plate, color, flashing)
end

local function OnScan(s)
    for _, m in pairs(markers) do m:Hide() end
    -- Unlocked or settings open: show on every plate to line them up.
    local preview = not ns.db.locked or ns.settingsOpen
    for i = 1, 40 do
        local unit = ns.PLATES[i]
        if UnitExists(unit) then
            local band = s.bands[unit]
            local color = band and ns.BAND_COLORS[band]
            if not color and preview then color = ns.BAND_COLORS["in"] end
            Paint(unit, color)
        end
    end
end

-- Blink a mob's marker (called by the hit counter for misses).
function ns.FlashUnit(unit)
    local plate = PlateOf(unit)
    if plate then flashUntil[plate] = GetTime() + FLASH_TIME end
end

-- Stop every blink: a newer cast result or a new fight replaces them
-- (1.1.0-test16). The next scan paints the markers normally.
function ns.ClearFlashes() wipe(flashUntil) end

-- Settings preview (1.1): the same marker on a mock plate frame, with the
-- same rules (hidden when the indicator is off, unless it's blinking).
local previewMarkers = {}
function ns.PreviewMarker(plate, color, flashing)
    if not ((color and ns.db.nameplate.enabled) or flashing) then
        local m = previewMarkers[plate]
        if m then m:Hide() end
        return nil
    end
    local m = MarkerFor(plate, previewMarkers)
    ShowMarker(m, plate, color or ns.BAND_COLORS["in"], flashing)
    return m
end

ns.On("NAME_PLATE_UNIT_REMOVED", function(unit)
    local plate = PlateOf(unit)
    if plate then
        flashUntil[plate] = nil
        if markers[plate] then markers[plate]:Hide() end
    end
end)

ns.OnReady(function() ns.OnScan(OnScan) end)
