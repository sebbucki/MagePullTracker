-- Mage Pull Tracker: settings (1.1). One window: a rail of pages on the
-- left (with each module's state), the page with its tabs and rows in the
-- middle, a live preview on the right, and a footer. The same content
-- shows in our window (/mpt) and in Esc > Options > AddOns, where the
-- game's own list holds the pages ("Mage Pull Tracker" with a sub-tree)
-- and our rail and footer are hidden. It's one set of frames, moved to
-- whichever is open, so both always agree.
--
-- Look: GPT Final's (classic bronze and gold), insides from the Claude and
-- Gemini concepts (rail with groups and states, previews drawn by the
-- addon, switch-owned rows dimmed). See UI_PLAN.md; no code from the
-- concepts.

local ADDON, ns = ...
local W = ns.W

local RAIL_W    = 150
local PAD       = 16
local COL_W     = W.COL_W    -- one settings column (label | control | value)
local GAP       = 22
local PREVIEW_W = 290
local CONTENT_H = 540        -- rail + page + footer
local FOOT_H    = 40
local PAGE_H    = CONTENT_H - FOOT_H   -- page area height
local ROWS_TOP  = -62        -- first row on a page without tabs
local TABS_Y    = -58
local TAB_ROWS_TOP = -94     -- first row under the tabs
local PREV_TOP  = -58
local ESC_PAD   = 6          -- Options host: no rail, no footer, slim sides
local ESC_H     = PAGE_H + 4
ns.SETTINGS_LAYOUT = { RAIL_W = RAIL_W, PAD = PAD, COL_W = COL_W, GAP = GAP, PREVIEW_W = PREVIEW_W,
    CONTENT_H = CONTENT_H, FOOT_H = FOOT_H, PAGE_H = PAGE_H, ESC_PAD = ESC_PAD, ESC_H = ESC_H }

local host, hostFrame = "window", nil   -- where the content shows (Host below)
local escRail = false                   -- Options without a sub-tree keeps our rail

local function Wide() return not (ns.db and ns.db.ui and ns.db.ui.preview == false) end
-- Content size in a host ("window" or "esc"; the current one by default).
local function ContentWidth(kind)
    local preview = Wide() and (GAP + PREVIEW_W) or 0
    if (kind or host) == "esc" and not escRail then return ESC_PAD + COL_W + preview + ESC_PAD end
    return RAIL_W + PAD + COL_W + PAD + preview
end
local function ContentHeight(kind)
    if (kind or host) == "esc" and not escRail then return ESC_H end
    return CONTENT_H
end

-- Re-applies every setting; called after any change.
function ns.ApplyAll()
    if ns.RefreshDisplay then ns.RefreshDisplay() end
    if ns.RestyleMarkers then ns.RestyleMarkers() end
    if ns.StylePopup then ns.StylePopup() end
    if ns.StyleSummary then ns.StyleSummary() end
    if ns.RefreshLeveling then ns.RefreshLeveling() end
    if ns.RefreshGoldFrame then ns.RefreshGoldFrame() end
    if ns.RefreshCasts then ns.RefreshCasts() end
    if ns.RefreshMinimap then ns.RefreshMinimap() end
    if ns.RefreshLock then ns.RefreshLock() end
    if ns.RefreshSettings then ns.RefreshSettings() end
end

local function Version()
    local v = (C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata)
    return tostring(ns.Ask(v, ADDON, "Version") or "?")
end

---------------------------------------------------------------------------
-- Window (/mpt)
---------------------------------------------------------------------------

-- Blizzard's retail window (ButtonFrameTemplate): portrait circle with the
-- mage icon, title bar, close button. Falls back to a plain dialog box.
local RETAIL = ns.HasTemplate("ButtonFrameTemplate")
local win = CreateFrame("Frame", "MagePullTrackerSettings", UIParent, RETAIL and "ButtonFrameTemplate" or "BackdropTemplate")
win:SetSize(ContentWidth() + 12, CONTENT_H + 32)
win:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
win:SetFrameStrata("DIALOG")
win:SetToplevel(true)
win:SetClampedToScreen(true)
win:SetMovable(true)
win:EnableMouse(true)
win:RegisterForDrag("LeftButton")
win:SetScript("OnDragStart", function(self) self:StartMoving() end)
win:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
win:Hide()
UISpecialFrames[#UISpecialFrames + 1] = win:GetName()   -- the Escape key closes it

local function Hide() win:Hide() end

local function RetailChrome()
    if win.SetTitle then
        win:SetTitle("Mage Pull Tracker")
    else
        local t = (win.TitleContainer and win.TitleContainer.TitleText) or win.TitleText
        t:SetText("Mage Pull Tracker")
    end
    local file = ns.MageIcon()
    if win.SetPortraitToAsset then
        win:SetPortraitToAsset(file)
    else
        local p = (win.PortraitContainer and win.PortraitContainer.portrait) or win.portrait
        if p and SetPortraitToTexture then SetPortraitToTexture(p, file) end
    end
    local close = win.CloseButton or (win.TitleContainer and win.TitleContainer.CloseButton)
    if close then close:SetScript("OnClick", Hide) end   -- a plain hide, not the UI panel system
    if win.Inset then win.Inset:Hide() end               -- our page draws its own panels
    -- Bronze edges (GPT Final). Seb's /run tinted them fine; the look is an
    -- in-game call (UI_PLAN "In-game checks").
    local edges = win.NineSlice
    if edges and edges.GetRegions then
        for _, r in ipairs({ edges:GetRegions() }) do
            if r.SetVertexColor then pcall(r.SetVertexColor, r, 0.90, 0.68, 0.42) end
        end
    end
end

if not (RETAIL and pcall(RetailChrome)) then
    RETAIL = false
    if win.SetBackdrop then
        win:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 32,
            insets = { left = 11, right = 12, top = 12, bottom = 11 },
        })
    end
    local title = win:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -14)
    title:SetText("Mage Pull Tracker")
    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -6, -6)
    close:SetScript("OnClick", Hide)
end
ns.settingsRetail = RETAIL

---------------------------------------------------------------------------
-- Content: rail | pages | footer (moved between the two hosts)
---------------------------------------------------------------------------

local content = CreateFrame("Frame", "MagePullTrackerSettingsContent", win)
content:SetSize(ContentWidth(), CONTENT_H)
content:SetPoint("TOPLEFT", win, "TOPLEFT", 6, -26)
ns.settingsContent = content

local rail = CreateFrame("Frame", nil, content)
rail:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
rail:SetPoint("BOTTOMLEFT", content, "BOTTOMLEFT", 0, FOOT_H)
rail:SetWidth(RAIL_W)
do
    local bg = rail:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0, 0, 0.28)
    local edge = rail:CreateTexture(nil, "BORDER")
    edge:SetPoint("TOPRIGHT")
    edge:SetPoint("BOTTOMRIGHT")
    edge:SetWidth(1)
    edge:SetColorTexture(0.90, 0.68, 0.42, 0.35)
end
local railItems = CreateFrame("Frame", nil, rail)   -- moved down under the window's portrait
railItems:SetPoint("TOPLEFT", rail, "TOPLEFT", 0, -44)
railItems:SetPoint("BOTTOMRIGHT", rail, "BOTTOMRIGHT", 0, 0)

local pageArea = CreateFrame("Frame", nil, content)
pageArea:SetPoint("TOPLEFT", content, "TOPLEFT", RAIL_W + PAD, 0)
pageArea:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -PAD, FOOT_H)
ns.settingsPageArea = pageArea

local footer = CreateFrame("Frame", nil, content)
footer:SetPoint("BOTTOMLEFT", content, "BOTTOMLEFT", 0, 0)
footer:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", 0, 0)
footer:SetHeight(FOOT_H)
do
    local line = footer:CreateTexture(nil, "BORDER")
    line:SetPoint("TOPLEFT")
    line:SetPoint("TOPRIGHT")
    line:SetHeight(1)
    line:SetColorTexture(0.90, 0.68, 0.42, 0.35)
end

---------------------------------------------------------------------------
-- Controls, columns, pages
---------------------------------------------------------------------------

local controls = {}   -- everything with :Refresh() or an owner
local pages, rails = {}, {}
local current        -- the page on show
hostFrame = win

local function Track(c, page)
    if c.Refresh or c.owner then
        controls[#controls + 1] = c
        if page then page.controls[#page.controls + 1] = c end
    end
    return c
end

-- A column places rows top to bottom. :Own(fn) makes the rows that follow
-- belong to a switch: dimmed and blocked while fn() is false.
local function Column(page, parent, x, top)
    local col = { y = top, top = top, ops = {} }   -- ops: what was placed, in order (Reflow)
    function col:Add(c, indent, after)
        if not self.replay then self.ops[#self.ops + 1] = { c = c, indent = indent, after = after } end
        c:ClearAllPoints()
        c:SetPoint("TOPLEFT", parent, "TOPLEFT", x + (indent or 0), self.y)
        if c.owner == nil then c.owner = self.owner end
        local bottom = self.y - (c.height or 28)
        page.lowest = math.min(page.lowest or 0, bottom)
        page.placed = page.placed or {}
        page.placed[#page.placed + 1] = { c = c, parent = parent, x = x + (indent or 0), y = self.y, h = c.height or 28 }
        self.y = bottom - (after or 4)
        if self.replay then return c end
        return Track(c, page)
    end
    function col:Own(fn) self.owner = fn end
    function col:Space(n)
        if not self.replay then self.ops[#self.ops + 1] = { space = n or 8 } end
        self.y = self.y - (n or 8)
    end
    -- Body text (the reading pages); its width is set by Reflow.
    function col:Body(text)
        local owner = self.owner
        self.owner = false
        local b = self:Add(W.Body(parent, text, COL_W))
        self.owner = owner
        return b
    end
    -- Places everything again from the top with body text at a new width
    -- and size (the reading pages: wider while the preview's space is
    -- free). Only for one-column pages.
    function col:Reflow(width, size)
        self.replay = true
        self.y = self.top
        page.lowest, page.placed = 0, {}
        for _, op in ipairs(self.ops) do
            if op.space then
                self.y = self.y - op.space
            else
                if op.c.kind == "body" then W.SetBodyWidth(op.c, width, size) end
                self:Add(op.c, op.indent, op.after)
            end
        end
        self.replay = nil
    end
    function col:Heading(text)
        if self.y < self.top then self:Space(8) end
        local owner = self.owner
        self.owner = false   -- headings never dim
        local h = self:Add(W.Heading(parent, text), 0, 2)
        self.owner = owner
        return h
    end
    function col:Note(text, width)
        local owner = self.owner
        self.owner = false
        local n = self:Add(W.Note(parent, text, width or COL_W))
        self.owner = owner
        return n
    end
    -- Two checkboxes side by side.
    function col:Pair(a, b, gap)
        gap = gap or 200
        local y = self.y
        a.span = gap - 6
        self:Add(a)
        if b then
            b.span = COL_W - gap
            self.y = y
            self:Add(b, gap)
        end
    end
    return col
end

local SelectPage, SelectTab   -- below

-- Refreshes every control in both hosts' content (there's one content).
-- force: also redo what's skipped when nothing changed (dropdown menus,
-- slider positions), used when a page opens.
local function RefreshList(list, force)
    W.forceRefresh = force
    for _, c in ipairs(list) do
        if c.Refresh then c:Refresh() end
        if c.owner then W.SetDim(c, not c.owner()) end
    end
    W.forceRefresh = nil
end

-- Only a preview that's on screen redraws (IsVisible: the window may be
-- closed while settings change from a command).
local function Visible(f)
    local v = f.IsVisible and f:IsVisible()
    if v == nil then v = f:IsShown() end
    return v
end
local function DrawPreview(page)
    if page and page.preview and page.previewCol and Visible(page.previewCol) then
        page.preview:Draw()
    end
end

local railRefresh   -- below

function ns.RefreshSettings(force)
    RefreshList(controls, force)
    if railRefresh then railRefresh() end
    DrawPreview(current)
end

local function RefreshPage(page)
    RefreshList(page.controls, true)
    if railRefresh then railRefresh() end
    DrawPreview(page)
end

-- Page spec: key, rail (label), group, title, help, tabs, state() for the
-- rail, preview = { height, build(well, w, h), scene }, build(page, cols).
local order = {}
local function Page(spec)
    local page = CreateFrame("Frame", nil, pageArea)
    page:SetAllPoints(pageArea)
    page:Hide()
    page.key, page.spec, page.controls = spec.key, spec, {}
    pages[spec.key] = page
    order[#order + 1] = page

    local title = page:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -8)
    W.Resize(title, 20)
    W.Color(title, W.COLORS.gold)
    title:SetText(spec.title)
    page.title = title
    if spec.help then
        local help = page:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        help:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -36)
        help:SetPoint("RIGHT", page, "RIGHT", 0, 0)   -- full page width: one line above the tabs
        help:SetJustifyH("LEFT")
        W.Color(help, W.COLORS.sub)
        help:SetText(spec.help)
        if help.SetWordWrap then pcall(help.SetWordWrap, help, false) end
        page.help = help
    end

    local cols = {}
    if spec.tabs then
        local strip = CreateFrame("Frame", nil, page)
        strip:SetPoint("TOPLEFT", page, "TOPLEFT", 0, TABS_Y)
        strip:SetSize(COL_W, 28)
        page.tabFrames = {}
        page.strip = W.Tabs(strip, spec.tabs, function(i)
            if PlaySound and SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_TAB then pcall(PlaySound, SOUNDKIT.IG_CHARACTER_INFO_TAB) end
            SelectTab(page, i)
        end, "MagePullTrackerSettings_" .. spec.key .. "Tab")
        for i = 1, #spec.tabs do
            local f = CreateFrame("Frame", nil, page)
            f:SetAllPoints(page)
            f:Hide()
            page.tabFrames[i] = f
            cols[i] = Column(page, f, 0, TAB_ROWS_TOP)
        end
    else
        cols[1] = Column(page, page, 0, ROWS_TOP)
    end

    if spec.preview then
        local pv = spec.preview
        local colFrame = CreateFrame("Frame", nil, page)
        colFrame:SetPoint("TOPLEFT", page, "TOPLEFT", COL_W + GAP, PREV_TOP)
        colFrame:SetSize(PREVIEW_W, PAGE_H + PREV_TOP)
        local head = colFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        head:SetPoint("TOPLEFT", 0, 0)
        W.Resize(head, 14)
        W.Color(head, W.COLORS.gold)
        head:SetText("Preview")
        local sample = colFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        sample:SetPoint("TOPRIGHT", 0, -2)
        W.Color(sample, W.COLORS.muted)
        sample:SetText(pv.tag or "Sample")
        local wellTop = -24
        if pv.scene then wellTop = -58 end
        local well = W.Well(colFrame, PREVIEW_W, pv.height)
        well:SetPoint("TOPLEFT", colFrame, "TOPLEFT", 0, wellTop)
        page.previewCol, page.well = colFrame, well
        page.preview = pv.build(well, PREVIEW_W, pv.height)
        page.previewBottom = PREV_TOP + wellTop - pv.height
        if pv.scene then
            local items = function() return W.Items(ns.Preview.SCENES, ns.Preview.SCENE_NAMES) end
            local scene = W.Dropdown(colFrame, "Scene", items, {
                get = function() return page.preview.scene end,
                set = function(v) page.preview.scene = v end,
                apply = function() page.preview:Draw() end,
            }, { x = 56, labelW = 52, rowW = PREVIEW_W, width = PREVIEW_W - 56 })
            scene:SetPoint("TOPLEFT", colFrame, "TOPLEFT", 0, -24)
            Track(scene, page)
            page.scene = scene
        end
        -- Hide / Show preview, top right of the page
        local toggle = W.Button(page, "Hide preview", 116, function()
            ns.db.ui.preview = not Wide()
            ns.LayoutSettings()
            RefreshPage(page)
        end)
        toggle:SetPoint("TOPRIGHT", page, "TOPRIGHT", 0, -6)
        page.toggle = toggle
    end

    spec.build(page, cols)
    -- Reading pages (no preview, no tabs): body text uses the preview's
    -- width when it's shown (12 px), the settings column when it's hidden
    -- (11 px, see W.SetBodyWidth).
    if spec.prose then
        page.flow = function()
            if Wide() then cols[1]:Reflow(W.BODY_W, W.BODY_SIZE)
            else cols[1]:Reflow(COL_W, W.BODY_SIZE_NARROW) end
        end
        page.flow()
    end
    return page
end

function SelectTab(page, i)
    W.CloseDropdown()
    page.tab = i
    for k, f in ipairs(page.tabFrames) do
        if k == i then f:Show() else f:Hide() end
    end
    page.strip:Select(i)
    RefreshPage(page)
end

local function ShowPreview(page)
    local pv = page.preview
    if not pv then return end
    if Wide() then
        page.previewCol:Show()
        if pv.Show then pv:Show() end
    else
        page.previewCol:Hide()
        if pv.Hide then pv:Hide() end
    end
end

---------------------------------------------------------------------------
-- Small helpers for the pages
---------------------------------------------------------------------------

local function Is(path, want)   -- owner: a setting equals want (true by default)
    local get = W.Bind(path)
    return function()
        local v = get()
        if want == nil then return v and true or false end
        return v == want
    end
end
local function Both(a, b) return function() return a() and b() end end
local function Either(a, b) return function() return a() or b() end end
local function Pct() return { pct = true } end
local function Name(names, v) return names[v] or tostring(v) end
local function OnOff(on) return on and "on" or "off" end

---------------------------------------------------------------------------
-- Range: Counter | Nameplates | Target
---------------------------------------------------------------------------

Page({
    key = "range", rail = "Range", group = "PULL", title = "Range",
    help = "Count the pull, mark enemies and check the distance to your target.",
    tabs = { "Counter", "Nameplates", "Target" },
    state = function()
        local n = 1 + (ns.db.nameplate.enabled and 1 or 0) + (ns.db.targetRange.enabled and 1 or 0)
        return n == 3 and "On" or (n .. "/3")
    end,
    preview = { height = 318, scene = true, build = function(...) return ns.Preview.Range(...) end },
    build = function(page, T)
        local C, N = T[1], T[2]
        local p1, p2 = page.tabFrames[1], page.tabFrames[2]

        C:Heading("Range counter")
        C:Add(W.Dropdown(p1, "Style", function()
            local items = {}
            for _, key in ipairs(ns.STYLE_ORDER) do items[#items + 1] = { value = key, text = ns.styles[key].label } end
            return items
        end, "display.style"))
        C:Add(W.Slider(p1, "Size", 8, 30, 1, "display.pipSize"))
        C:Add(W.Slider(p1, "Opacity", 0.2, 1, 0.05, "display.alpha", Pct()))
        C:Heading("Pip layout")
        C:Own(Is("display.style", "pips"))
        C:Add(W.Slider(p1, "Pips per row", 4, 20, 1, "display.pipsPerRow"))
        C:Add(W.Slider(p1, "Switch to a total above", 5, 40, 1, "display.pipMax"))
        C:Own(nil)
        C:Space(6)
        C:Add(W.Check(p1, "Leeway while moving (orange band)", "leeway"))
        C:Add(W.Check(p1, "Dim while channeling Blizzard", "display.dimChannel"))
        C:Space(4)
        C:Note("Green: in Arcane Explosion range. Orange: near the edge while moving. Red: out of range. Gray: the range checks can't tell. Counts enemies with a visible nameplate. Unlock to drag the counter.")

        N:Heading("Nameplate markers")
        N:Add(W.Check(p2, "Show markers on enemy nameplates", "nameplate.enabled"))
        N:Own(Is("nameplate.enabled"))
        N:Add(W.Dropdown(p2, "Shape", function() return W.Items(ns.SHAPES, ns.SHAPE_NAMES) end, "nameplate.shape"))
        N:Add(W.Dropdown(p2, "Position", function() return W.Items(ns.ANCHORS, ns.ANCHOR_NAMES) end, "nameplate.anchor"))
        N:Add(W.Slider(p2, "Marker size", 6, 40, 1, "nameplate.size"))
        N:Add(W.Slider(p2, "Horizontal offset", -60, 60, 1, "nameplate.x"))
        N:Add(W.Slider(p2, "Vertical offset", -60, 60, 1, "nameplate.y"))
        N:Own(nil)
        N:Space(6)
        N:Add(W.Check(p2, "Blink mobs a cast missed", "nameplate.flash"))
        N:Space(4)
        N:Note("While settings are open, every visible nameplate shows the marker so you can line it up. A mob that blinks shows even with markers off.")

        local D, p3 = T[3], page.tabFrames[3]
        local enabled = Is("targetRange.enabled")
        D:Heading("Target distance")
        D:Add(W.Check(p3, "Show distance to my hostile target", "targetRange.enabled"))
        D:Own(enabled)
        D:Add(W.Slider(p3, "Text size", 10, 28, 1, "targetRange.size"))
        D:Add(W.Check(p3, "Color by range", "targetRange.color"))
        D:Add(W.Dropdown(p3, "Range spell", function()
            return W.Items({ "frost", "fire", "arcane", "auto" },
                { frost = "Frostbolt", fire = "Fireball", arcane = "Arcane Missiles", auto = "Last one cast" })
        end, "targetRange.spell"))
        D:Note("Green while the spell reaches your target (talents included), red past it. Past 40 yd it says 40+.")
        D:Heading("Position")
        D:Add(W.Dropdown(p3, "Attach to", function()
            return W.Items({ "POPUP", "RIGHT", "LEFT", "TOP", "BOTTOM", "FREE" }, ns.TARGET_ANCHOR_NAMES)
        end, "targetRange.anchor"))
        D:Own(Both(enabled, function() return ns.db.targetRange.anchor ~= "FREE" end))
        D:Add(W.Slider(p3, "Gap", 0, 36, 1, "targetRange.gap"))
        D:Note("Use /mpt unlock to drag the movable spot. The plate positions go back to it when the plate isn't shown.")
    end,
})

---------------------------------------------------------------------------
-- Casts left: Buttons | Icon bar | Spells
---------------------------------------------------------------------------

local castsOn = Either(Is("casts.buttons"), Is("casts.bar"))

Page({
    key = "casts", rail = "Casts left", group = "PULL", title = "Casts left",
    help = "Casts your mana has left, on your action buttons and on an icon bar.",
    tabs = { "Buttons", "Icon bar", "Spells" },
    state = function()
        local n = (ns.db.casts.buttons and 1 or 0) + (ns.db.casts.bar and 1 or 0)
        return n == 2 and "On" or n == 1 and "1/2" or "Off"
    end,
    preview = { height = 300, build = function(...) return ns.Preview.Casts(...) end },
    build = function(page, T)
        local B, I, S = T[1], T[2], T[3]
        local p1, p2, p3 = page.tabFrames[1], page.tabFrames[2], page.tabFrames[3]

        B:Heading("On your action buttons")
        B:Add(W.Check(p1, "Casts left on my action buttons", "casts.buttons"))
        B:Heading("The numbers")
        B:Own(castsOn)
        B:Add(W.Dropdown(p1, "Count position", function() return W.Items(ns.CAST_ANCHORS, ns.CAST_ANCHOR_NAMES) end, "casts.anchor"))
        B:Add(W.Slider(p1, "Count size", 8, 24, 1, "casts.size"))
        B:Add(W.Slider(p1, "Horizontal offset", -40, 40, 1, "casts.countX"))
        B:Add(W.Slider(p1, "Vertical offset", -40, 40, 1, "casts.countY"))
        B:Add(W.Dropdown(p1, "Font", function() return ns.FontItems(true) end, "casts.font"))
        B:Add(W.Check(p1, "Yellow at 2 casts left, red at 1", "casts.lowColors"))
        B:Own(nil)
        B:Space(4)
        B:Note("Position, size, offsets, font and colors apply to the buttons and the icon bar. Cooldown numbers on your bars (Blizzard's or OmniCC)? Move the count clear of them: Top left, or a vertical offset that lifts it above the icon. Works with Blizzard's bars, Bartender4 and ElvUI.")

        I:Heading("Icon bar")
        I:Add(W.Check(p2, "Show the icon bar", "casts.bar"))
        I:Own(Is("casts.bar"))
        I:Add(W.Check(p2, "Only in combat", "casts.barCombatOnly"))
        I:Add(W.Check(p2, "Also lower ranks on my bars", "casts.lowRanks"))
        I:Add(W.Check(p2, "Cooldown swipes", "casts.cooldowns"))
        I:Add(W.Check(p2, "Red icon at 0 casts", "casts.redZero"))
        I:Add(W.Slider(p2, "Icon size", 20, 56, 1, "casts.iconSize"))
        I:Add(W.Slider(p2, "Icons per row", 1, 12, 1, "casts.perRow"))
        I:Own(nil)
        I:Space(4)
        I:Note("Icons per row at 1 makes a column. Unlock to move the bar.")

        S:Heading("Spells to count")
        S:Own(castsOn)
        for i = 1, #ns.CAST_SPELLS, 2 do
            local a, b = ns.CAST_SPELLS[i], ns.CAST_SPELLS[i + 1]
            S:Pair(W.Check(p3, a, "casts.spells." .. a), b and W.Check(p3, b, "casts.spells." .. b))
        end
        S:Own(nil)
        S:Space(4)
        S:Note("Your highest rank shows on the icon bar; lower ranks too when they're on your bars and that option is on.")
    end,
})

---------------------------------------------------------------------------
-- Hit feedback
---------------------------------------------------------------------------

Page({
    key = "hits", rail = "Hit feedback", group = "RESULTS", title = "Hit feedback",
    help = "After each AoE cast: how many of the enemies fighting you it hit.",
    state = function() return ns.db.hits.enabled and "On" or "Off" end,
    preview = { height = 240, build = function(...) return ns.Preview.Popup(...) end },
    build = function(page, T)
        local L = T[1]
        L:Add(W.Check(page, "Show the hit popup after AoE casts", "hits.enabled"))
        L:Own(Is("hits.enabled"))
        L:Add(W.Dropdown(page, "Text", function() return W.Items(ns.TEXT_STYLES, ns.TEXT_STYLE_NAMES) end, "hits.textStyle"))
        local font = W.Dropdown(page, "Font", function()
            local items = {}
            for _, name in ipairs(ns.FontNames()) do
                items[#items + 1] = { value = name, text = name, font = ns.FontPath(name) }
            end
            return items
        end, "hits.font")
        font.extra = function() return ns.fontMissing and " |cffff5555(not found)|r" or "" end
        L:Add(font)
        L:Add(W.Dropdown(page, "Outline", function() return W.Items(ns.OUTLINES, ns.OUTLINE_NAMES) end, "hits.outline"))
        L:Add(W.Slider(page, "Popup size", 12, 60, 1, "hits.size"))
        L:Add(W.Slider(page, "Only for packs of at least", 1, 10, 1, "hits.min"))
        L:Pair(W.Check(page, "Show spell icon", "hits.icon"), W.Check(page, "Live Blizzard ticks", "hits.ticks"))
        L:Heading("Spells to track")
        for i = 1, #ns.HIT_KEYS, 2 do
            local a, b = ns.HIT_KEYS[i], ns.HIT_KEYS[i + 1]
            L:Pair(W.Check(page, ns.HIT_NAMES[a], "hits.spells." .. a), b and W.Check(page, ns.HIT_NAMES[b], "hits.spells." .. b))
        end
        L:Own(nil)
        L:Space(2)
        L:Note("Hits are estimates: enemy nameplates with combat activity right after the cast. Resists count as hits (the game hides them).")
    end,
})

---------------------------------------------------------------------------
-- Pull reports
---------------------------------------------------------------------------

local function PopupMode() local m = ns.db.summary.mode return m == "POPUP" or m == "BOTH" end

Page({
    key = "summary", rail = "Pull reports", group = "RESULTS", title = "Pull reports",
    help = "After each fight: the biggest pack, how long it took, casts, hit % and misses.",
    state = function() return (ns.db.hits.enabled and ns.db.summary.mode ~= "OFF") and "On" or "Off" end,
    preview = { height = 260, build = function(...) return ns.Preview.Summary(...) end },
    build = function(page, T)
        local L = T[1]
        L:Own(Is("hits.enabled"))
        L:Add(W.Dropdown(page, "End-of-pull summary", function() return W.Items(ns.SUM_MODES, ns.SUM_MODE_NAMES) end, "summary.mode"))
        L:Own(Both(Is("hits.enabled"), PopupMode))
        L:Add(W.Slider(page, "Summary size", 10, 30, 1, "summary.size"))
        L:Own(Is("hits.enabled"))
        L:Add(W.Check(page, "XP of each pull in the summary", "leveling.summaryXP"))
        L:Own(nil)
        L:Space(6)
        L:Add(W.Button(page, "Print my last 10 pulls", 180, function() ns.commands.pulls() end))
        L:Space(4)
        L:Note("Summaries count the same casts the hit popup shows (packs at or above its minimum), so they need Hit feedback on. ~ means two casts overlapped. The font and outline are the hit popup's. /mpt pulls lists your last 10.")
    end,
})

---------------------------------------------------------------------------
-- Alerts
---------------------------------------------------------------------------

Page({
    key = "alerts", rail = "Alerts", group = "RESULTS", title = "Alerts",
    help = "Sounds for the moments that matter. Picking a sound plays it.",
    state = function()
        local a = ns.db.alerts
        local n = (a.green and 1 or 0) + (a.sweep and 1 or 0) + (a.novaMiss and 1 or 0)
        return n == 3 and "On" or n == 0 and "Off" or (n .. "/3")
    end,
    build = function(page, T)
        local L = T[1]
        local function Sound(label, key, soundKey)
            L:Add(W.Check(page, label, "alerts." .. key))
            L:Own(Is("alerts." .. key))
            local row = W.Dropdown(page, "Sound", function() return ns.SoundItems(ns.db.alerts[soundKey]) end, {
                get = function() return ns.db.alerts[soundKey] end,
                set = function(v) ns.db.alerts[soundKey] = v; ns.PreviewSound(v) end,
                path = "alerts." .. soundKey,
            }, { width = W.CTRL_W })
            local play = W.Button(row, "Play", W.VALUE_W - 2, function() ns.PreviewSound(ns.db.alerts[soundKey]) end)
            play:SetPoint("LEFT", row, "LEFT", W.VALUE_X + 2, 0)
            row.play = play
            L:Add(row)
        end
        L:Heading("When every enemy is in range")
        Sound("Sound when every enemy is in AE range", "green", "greenSound")
        L:Add(W.Slider(page, "With at least this many", 1, 10, 1, "alerts.greenMin"))
        L:Own(nil)
        L:Heading("After a cast")
        Sound("Sound when an AoE hits them all", "sweep", "sweepSound")
        L:Own(nil)
        Sound("Sound when Frost Nova misses one", "novaMiss", "novaSound")
        L:Own(nil)
        L:Space(4)
        L:Note("Frost Nova's alert works even with the hit popup off. Resists count as hits, the game hides them. Sounds from SharedMedia packs show up in the lists.")
    end,
})

---------------------------------------------------------------------------
-- Leveling: Panel | Lines | XP bar & recap
---------------------------------------------------------------------------

local panelOn = Is("leveling.enabled")

Page({
    key = "leveling", rail = "Leveling", group = "PROGRESS", title = "Leveling",
    help = "XP per hour, time to level, kills and pulls left, session XP and gold.",
    tabs = { "Panel", "Lines", "XP bar & recap" },
    state = function() return ns.db.leveling.enabled and "On" or "Off" end,
    preview = { height = 330, tag = "Live", build = function(...) return ns.Preview.Leveling(...) end },
    build = function(page, T)
        local Pn, Ln, X = T[1], T[2], T[3]
        local p1, p2, p3 = page.tabFrames[1], page.tabFrames[2], page.tabFrames[3]

        Pn:Heading("Leveling panel")
        local show = W.Check(p1, "Show the leveling panel", "leveling.enabled")
        local hide = W.Check(p1, "Hide in combat", "leveling.hideInCombat")
        hide.owner = panelOn
        Pn:Pair(show, hide)
        Pn:Own(panelOn)
        Pn:Add(W.Dropdown(p1, "Style", function() return W.Items(ns.LEVEL_STYLES, ns.LEVEL_STYLE_NAMES) end, "leveling.style"))
        local head = W.Check(p1, "Name and level line", "leveling.header")
        local name = W.Check(p1, "Character name", "leveling.headerName")
        name.owner = Both(panelOn, Is("leveling.header"))
        Pn:Pair(head, name)
        Pn:Add(W.Slider(p1, "Text size", 9, 20, 1, "leveling.size"))
        Pn:Add(W.Dropdown(p1, "Panel font", function() return ns.FontItems(true) end, "leveling.font"))
        Pn:Add(W.Slider(p1, "Scale", 0.6, 1.6, 0.05, "leveling.scale", Pct()))
        Pn:Add(W.Slider(p1, "Background opacity", 0, 1, 0.05, "leveling.bgAlpha", Pct()))
        Pn:Add(W.Slider(p1, "Border opacity", 0, 1, 0.05, "leveling.borderAlpha", Pct()))
        local reset = W.Check(p1, "Reset button on the panel", "leveling.resetButton")
        local simple = W.Check(p1, "Simple view", "leveling.simple")
        Pn:Pair(reset, simple)
        Pn:Own(nil)
        Pn:Note("Simple view, any style: XP / hour, time to level, the XP bar and gold / hour.")
        Pn:Space(2)
        Pn:Add(W.ConfirmButton(p1, "Reset session", 140, function() ns.ResetSession() end))

        Ln:Heading("Panel lines")
        Ln:Own(panelOn)
        local keys = ns.LEVEL_LINES
        for i = 1, #keys, 2 do
            local a, b = keys[i], keys[i + 1]
            Ln:Pair(W.Check(p2, ns.LEVEL_LINE_NAMES[a], "leveling.lines." .. a),
                b and W.Check(p2, ns.LEVEL_LINE_NAMES[b], "leveling.lines." .. b))
        end
        Ln:Own(nil)
        Ln:Note("With the gold frame on (Gold page), the three gold lines show there instead.")
        Ln:Heading("Session")
        Ln:Add(W.Check(p2, "Pause while AFK", "leveling.afkPause"))
        Ln:Note("The session clock stops while you're flagged AFK, so XP, kills and gold per hour hold.")

        X:Heading("XP bar")
        X:Own(Both(panelOn, Is("leveling.lines.bar")))
        X:Pair(W.Check(p3, "Ticks every 10%", "leveling.bar.ticks"), W.Check(p3, "Rested XP on it", "leveling.bar.rested"))
        X:Add(W.Dropdown(p3, "Text", function() return W.Items(ns.BAR_TEXTS, ns.BAR_TEXT_NAMES) end, "leveling.bar.text"))
        X:Add(W.Dropdown(p3, "Color", function() return W.Items(ns.BAR_COLORS, ns.BAR_COLOR_NAMES) end, "leveling.bar.color"))
        X:Add(W.Slider(p3, "Height", 3, 30, 1, {
            get = function() return math.max(3, ns.db.leveling.bar.height) end,
            set = function(v) ns.db.leveling.bar.height = v < 4 and 0 or v end,
            path = "leveling.bar.height",
        }, {
            fmt = function(v) return v < 4 and "auto" or tostring(v) end,
            parse = function(t) if tostring(t):lower():find("auto") then return 3 end return tonumber(tostring(t):match("%-?%d+")) end,
        }))
        X:Own(nil)
        X:Note("Height at the far left (auto) follows the style. The XP bar line itself is on the Lines tab.")
        X:Heading("Level-up")
        X:Add(W.Check(p3, "Level-up recap in chat", "leveling.recap"))
    end,
})

---------------------------------------------------------------------------
-- Gold (1.1.0-test9): the gold frame and how gold is counted (dungeon
-- resets left removed in test11)
---------------------------------------------------------------------------

Page({
    key = "gold", rail = "Gold", group = "PROGRESS", title = "Gold",
    help = "Gold per hour, gold this session and level, on the panel or in a frame.",
    state = function()
        if ns.db.gold.frame then return "Frame" end
        return ns.db.leveling.enabled and "Panel" or "Off"
    end,
    preview = { height = 200, tag = "Live", build = function(...) return ns.Preview.Gold(...) end },
    build = function(page, T)
        local L = T[1]
        L:Heading("Gold frame")
        L:Add(W.Check(page, "Gold in its own frame", "gold.frame"))
        L:Own(Is("gold.frame"))
        L:Add(W.Slider(page, "Scale", 0.6, 1.6, 0.05, "gold.scale", Pct()))
        L:Own(nil)
        L:Note("Gold, gold / hour and gold this level move here from the leveling panel, with the session time. Shows with the panel off and at max level. Its reset button starts gold over; XP stays.")
        L:Heading("Counting")
        L:Add(W.Dropdown(page, "Count gold", function() return W.Items(ns.GOLD_COUNTS, ns.GOLD_COUNT_NAMES) end, "gold.count"))
        L:Add(W.Check(page, "Looted items at Auctionator prices", "leveling.itemAH"))
        L:Note("Net: all money in and out, plus loot. Looted only: coin and items you loot. Without Auctionator, items count at vendor price; greys, Bind on Pickup and quest-bound items always do.")
        L:Add(W.ConfirmButton(page, "Reset gold", 120, function() ns.ResetGold() end))
    end,
})

---------------------------------------------------------------------------
-- Interface
---------------------------------------------------------------------------

Page({
    key = "interface", rail = "Interface", group = "SETUP", title = "Interface",
    help = "Moving frames, the minimap button and this window.",
    build = function(page, T)
        local L = T[1]
        L:Heading("Frames")
        L:Add(W.Check(page, "Frames locked", "locked"))
        L:Add(W.Button(page, "Reset positions", 140, function() ns.commands.reset() end))
        L:Note("Unlock to move the counter, target distance, hit popup, summary, icon bar, leveling panel and gold frame. Drag the samples into place.")
        L:Heading("Minimap")
        L:Add(W.Check(page, "Minimap button", "minimap.show"))
        L:Note("Left click opens these settings, right click locks or unlocks. Drag it around the minimap.")
        L:Heading("Settings window")
        L:Add(W.Check(page, "Show previews", { path = "ui.preview",
            get = function() return Wide() end,
            set = function(v) ns.db.ui.preview = v end,
            apply = function() ns.LayoutSettings(); ns.RefreshSettings() end }))
        L:Note("The same pages are in Esc > Options > AddOns > Mage Pull Tracker. /mpt opens this window.")
    end,
})

---------------------------------------------------------------------------
-- Welcome (the Options entry's own page; Seb 2026-12-03)
---------------------------------------------------------------------------

Page({
    key = "welcome", rail = "Welcome", group = "SETUP", title = "Welcome to Mage Pull Tracker", prose = true,
    help = "Count the pack, blast it, see what you hit. Made for mages AoE farming.",
    build = function(page, T)
        local L = T[1]
        L:Heading("Getting started")
        L:Body("1. Keep enemy nameplates on. The addon sees enemies through them.")
        L:Body("2. Pull and watch the counter: green is in Arcane Explosion range, orange near the edge while you move, red too far.")
        L:Body("3. Cast. The popup says how many of the enemies fighting you it hit; a mob that blinks on its nameplate had no hit detected.")
        L:Body("4. To move frames: /mpt unlock (or right click the minimap button), drag, then /mpt lock.")
        L:Heading("Tips")
        L:Body("Casts left on your buttons: how many more casts your mana allows (yellow at 2, red at 1).")
        L:Body("Cooldown numbers on your bars (Blizzard's or OmniCC)? Move the count clear of them in Casts left (position and offsets).")
        L:Body("Cone of Cold reaches as far as Arcane Explosion (10 yd) but only hits enemies in front of you; the counter can't tell front from back.")
        L:Body("/mpt pulls lists your last 10 pull summaries.")
        L:Space(4)
        L:Body("Pick a page on the left, or type /mpt for the window with live previews.")
    end,
})

---------------------------------------------------------------------------
-- Help & credits
---------------------------------------------------------------------------

Page({
    key = "help", rail = "Help & credits", group = "SETUP", title = "Help & credits", prose = true,
    build = function(page, T)
        local L = T[1]
        L:Heading("Reading the counter")
        L:Body("Green: in Arcane Explosion range. Orange: near the edge while you move (leeway). Red: out of range. Gray: the game's range checks can't tell. Only enemies fighting you with a visible nameplate count, so keep enemy nameplates on.")
        L:Heading("What the game hides")
        L:Body("Addons get no combat log on WoW Forever. Hits come from combat activity on nameplates right after a cast, so resists count as hits. Cooldowns and mana are hidden in combat; casts left still work through the game's own display tools.")
        L:Heading("Credits")
        L:Body("Developed by Sebbucki with AI assistance.")
        L:Body("Credits and notices: LICENSE.txt in the addon folder.")
        local v = L:Body("Version ?")
        page.version = v
        page:SetScript("OnShow", function() v:SetText("Version " .. Version()) end)
    end,
})

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------

local function IsDiagnostic(line) return line:find("debug", 1, true) or line:find("perf", 1, true) end

Page({
    key = "commands", rail = "Commands", group = "SETUP", title = "Commands", prose = true,
    help = "Type these in chat. /magepulltracker works too.",
    build = function(page, T)
        local L = T[1]
        local plain, diag = {}, {}
        for _, line in ipairs(ns.COMMAND_HELP) do
            if IsDiagnostic(line) then diag[#diag + 1] = line else plain[#plain + 1] = line end
        end
        L:Body(table.concat(plain, "\n"))
        L:Heading("Diagnostics")
        local more = W.Body(page, table.concat(diag, "\n") .. "\nThey print what the addon sees, for bug reports.", COL_W)
        local open = false
        local button
        button = W.Button(page, "Show", 90, function()
            open = not open
            if open then more:Show() else more:Hide() end
            button:SetText(open and "Hide" or "Show")
        end)
        L:Add(button)
        L:Add(more)
        more:Hide()
        page.diagnostics = more
        page.diagButton = button
    end,
})

---------------------------------------------------------------------------
-- Overview (built last: one row per module, its settings in one line)
---------------------------------------------------------------------------

local lastMode = "POPUP"   -- Pull reports' switch turns this back on

local MODULES = {
    { name = "Range counter", page = "range", tab = 1,
      summary = function()
          local d = ns.db.display
          return ("%s, size %d, %s opacity, leeway %s"):format(Name({ pips = "Pips", bar = "Bar", total = "Total", numbers = "Numbers" }, d.style),
              d.pipSize, W.Pct(d.alpha), OnOff(ns.db.leeway))
      end },
    { name = "Nameplate markers", page = "range", tab = 2, switch = "nameplate.enabled",
      summary = function()
          local n = ns.db.nameplate
          return ("%s, %s, size %d, blink %s"):format(Name(ns.SHAPE_NAMES, n.shape), Name(ns.ANCHOR_NAMES, n.anchor):lower(),
              n.size, OnOff(n.flash))
      end },
    { name = "Target distance", page = "range", tab = 3, switch = "targetRange.enabled",
      summary = function()
          local t = ns.db.targetRange
          return ("%s, size %d, color %s"):format(Name(ns.TARGET_ANCHOR_NAMES, t.anchor), t.size, OnOff(t.color))
      end },
    { name = "Casts on buttons", page = "casts", tab = 1, switch = "casts.buttons",
      summary = function()
          local c = ns.db.casts
          local moved = (c.countX ~= 0 or c.countY ~= 0) and (" (x %d, y %d)"):format(c.countX, c.countY) or ""
          return ("%s%s, size %d, colors %s"):format(Name(ns.CAST_ANCHOR_NAMES, c.anchor), moved, c.size, OnOff(c.lowColors))
      end },
    { name = "Icon bar", page = "casts", tab = 2, switch = "casts.bar",
      summary = function()
          local c = ns.db.casts
          return ("%d px, %d per row%s"):format(c.iconSize, c.perRow, c.barCombatOnly and ", in combat only" or "")
      end },
    { name = "Hit feedback", page = "hits", switch = "hits.enabled",
      summary = function()
          local h = ns.db.hits
          return ("%s, %s %d, packs of %d+"):format(Name(ns.TEXT_STYLE_NAMES, h.textStyle), tostring(h.font), h.size, h.min)
      end },
    { name = "Pull reports", page = "summary",
      switch = { path = "summary.mode",
          get = function() return ns.db.summary.mode ~= "OFF" end,
          set = function(v)
              local m = ns.db.summary.mode
              if v then ns.db.summary.mode = (m ~= "OFF" and m) or lastMode
              else
                  if m ~= "OFF" then lastMode = m end
                  ns.db.summary.mode = "OFF"
              end
          end },
      summary = function()
          local s = ns.db.summary
          if not ns.db.hits.enabled then return "Needs Hit feedback on" end
          return ("%s, size %d"):format(Name(ns.SUM_MODE_NAMES, s.mode), s.size)
      end },
    { name = "Alerts", page = "alerts",
      summary = function()
          local a = ns.db.alerts
          local on = {}
          if a.green then on[#on + 1] = "all in range" end
          if a.sweep then on[#on + 1] = "hit them all" end
          if a.novaMiss then on[#on + 1] = "Nova miss" end
          return #on == 0 and "No sounds" or ("Sounds: " .. table.concat(on, ", "))
      end },
    { name = "Leveling panel", page = "leveling", tab = 1, switch = "leveling.enabled",
      summary = function()
          local lv = ns.db.leveling
          return ("%s%s, text %d, scale %s"):format(Name(ns.LEVEL_STYLE_NAMES, lv.style), lv.simple and " (simple)" or "",
              lv.size, W.Pct(lv.scale))
      end },
    { name = "Gold", page = "gold", noState = true,
      summary = function()
          local g = ns.db.gold
          local where = g.frame and "Own frame" or (ns.db.leveling.enabled and "On the leveling panel" or "Hidden (leveling panel off)")
          return ("%s, %s"):format(where, Name(ns.GOLD_COUNT_NAMES, g.count):lower())
      end },
    { name = "Minimap button", page = "interface", switch = "minimap.show",
      summary = function() return "Left click opens these settings" end },
}
ns.SETTINGS_MODULES = MODULES

Page({
    key = "overview", rail = "Overview", title = "Overview",
    help = "Every part of the addon in one place. Click a row to open its page.",
    build = function(page)
        local y = ROWS_TOP
        page.rows = {}
        for i, m in ipairs(MODULES) do
            local r = CreateFrame("Button", nil, page)
            r:SetPoint("TOPLEFT", page, "TOPLEFT", 0, y)
            r:SetPoint("RIGHT", page, "RIGHT", 0, 0)
            r:SetHeight(34)
            local hl = r:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetColorTexture(1, 0.82, 0, 0.08)
            if i > 1 then
                local line = r:CreateTexture(nil, "BORDER")
                line:SetPoint("TOPLEFT")
                line:SetPoint("TOPRIGHT")
                line:SetHeight(1)
                line:SetColorTexture(0.90, 0.68, 0.42, 0.15)
            end
            local name = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            name:SetPoint("LEFT", r, "LEFT", 36, 0)
            name:SetWidth(136)
            name:SetJustifyH("LEFT")
            name:SetText(m.name)
            local sum = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            sum:SetPoint("LEFT", r, "LEFT", 176, 0)
            sum:SetPoint("RIGHT", r, "RIGHT", -44, 0)
            sum:SetJustifyH("LEFT")
            if sum.SetWordWrap then pcall(sum.SetWordWrap, sum, false) end
            W.Color(sum, W.COLORS.text)
            local open = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            open:SetPoint("RIGHT", r, "RIGHT", -8, 0)
            W.Color(open, W.COLORS.muted)
            open:SetText("Open")
            if m.switch then
                local sw = W.Check(r, "", m.switch)
                sw:SetPoint("LEFT", r, "LEFT", 4, 0)
                sw:SetHitRectInsets(0, 0, 0, 0)
                sw.span = 30
                Track(sw, page)
                r.switch = sw
            else
                local always = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                always:SetPoint("LEFT", r, "LEFT", 8, 0)
                W.Color(always, W.COLORS.muted)
                always:SetText((m.page == "alerts" or m.noState) and "" or "On")
            end
            r:SetScript("OnClick", function()
                if host == "esc" and ns.OpenSettingsSub and ns.OpenSettingsSub(m.page, m.tab) then return end
                SelectPage(m.page, m.tab)
            end)
            r.Refresh = function() sum:SetText(m.summary()) end
            r.summary, r.module = sum, m
            Track(r, page)
            page.rows[i] = r
            page.lowest = math.min(page.lowest or 0, y - 34)
            y = y - 36
        end
    end,
})

---------------------------------------------------------------------------
-- Rail
---------------------------------------------------------------------------

local RAIL_ORDER = {
    "overview",
    "PULL", "range", "casts",
    "RESULTS", "hits", "summary", "alerts",
    "PROGRESS", "leveling", "gold",
    "SETUP", "welcome", "interface", "help", "commands",
}

do
    local y = 0
    for _, key in ipairs(RAIL_ORDER) do
        local page = pages[key]
        if not page then
            y = y - 8
            local g = railItems:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            g:SetPoint("TOPLEFT", railItems, "TOPLEFT", 12, y)
            W.Color(g, W.COLORS.muted)
            g:SetText(key)
            y = y - 16
        else
            local b = CreateFrame("Button", nil, railItems)
            b:SetPoint("TOPLEFT", railItems, "TOPLEFT", 4, y)
            b:SetSize(RAIL_W - 8, 22)
            local wash = b:CreateTexture(nil, "BACKGROUND")
            wash:SetAllPoints()
            wash:SetColorTexture(1, 0.78, 0.2, 0.20)
            wash:Hide()
            local bar = b:CreateTexture(nil, "BORDER")
            bar:SetPoint("TOPLEFT")
            bar:SetPoint("BOTTOMLEFT")
            bar:SetWidth(3)
            bar:SetColorTexture(1, 0.82, 0, 1)
            bar:Hide()
            local hl = b:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetColorTexture(1, 1, 1, 0.06)
            local text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            text:SetPoint("LEFT", b, "LEFT", 10, 0)
            text:SetJustifyH("LEFT")
            text:SetText(page.spec.rail)
            W.Color(text, W.COLORS.label)
            local state = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            state:SetPoint("RIGHT", b, "RIGHT", -6, 0)
            b.wash, b.bar, b.text, b.state, b.page = wash, bar, text, state, page
            b:SetScript("OnClick", function() SelectPage(key) end)
            rails[key] = b
            y = y - 24
        end
    end
end

local STATE_COLOR = { On = { 0.35, 0.85, 0.35 }, Off = { 0.55, 0.52, 0.48 } }

function railRefresh()
    for key, b in pairs(rails) do
        local fn = b.page.spec.state
        local s = fn and fn() or ""
        b.state:SetText(s)
        W.Color(b.state, STATE_COLOR[s] or W.COLORS.gold)
        local on = current == b.page
        if on then b.wash:Show(); b.bar:Show(); b.text:SetTextColor(1, 1, 1)
        else b.wash:Hide(); b.bar:Hide(); W.Color(b.text, W.COLORS.label) end
    end
end

---------------------------------------------------------------------------
-- Footer (our window only): lock, resets, version
---------------------------------------------------------------------------

local lockCheck = W.Check(footer, "Frames locked", "locked")
lockCheck:SetPoint("LEFT", footer, "LEFT", 8, -2)
Track(lockCheck)
local resetPos = W.Button(footer, "Reset positions", 120, function() ns.commands.reset() end)
resetPos:SetPoint("LEFT", footer, "LEFT", 136, -2)
local resetSession = W.ConfirmButton(footer, "Reset session", 108, function() ns.ResetSession() end)
resetSession:SetPoint("LEFT", resetPos, "RIGHT", 6, 0)
local version = footer:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
version:SetPoint("RIGHT", footer, "RIGHT", -10, -2)
version:SetJustifyH("RIGHT")
ns.settingsFooter = { lock = lockCheck, resetPositions = resetPos, resetSession = resetSession, version = version }

-- Options host: back to our window, bottom right of the page.
local openWin = W.Button(pageArea, "Open in a window", 140, function() end)
openWin:SetPoint("BOTTOMRIGHT", pageArea, "BOTTOMRIGHT", 0, 4)
openWin:Hide()
ns.settingsOpenWindow = openWin

---------------------------------------------------------------------------
-- Layout, hosts, open / close
---------------------------------------------------------------------------

-- Scales the content down when the Options panel is smaller than it.
local function Fit()
    local s = 1
    if host == "esc" and hostFrame then
        local fw, fh = hostFrame:GetWidth() or 0, hostFrame:GetHeight() or 0
        if fw > 0 and fh > 0 then s = math.min(1, fw / ContentWidth(), fh / ContentHeight()) end
    end
    content:SetScale(s)
    return s
end

function ns.LayoutSettings()
    local wide = Wide()
    content:SetSize(ContentWidth(), ContentHeight())
    win:SetSize(ContentWidth("window") + 12, CONTENT_H + 32)
    for _, page in pairs(pages) do
        if page.toggle then page.toggle:SetText(wide and "Hide preview" or "Show preview") end
        if page.flow then page.flow() end
    end
    if current then ShowPreview(current) end
    Fit()
end

function SelectPage(key, tab)
    local page = pages[key] or pages.overview
    W.CloseDropdown()
    if current and current ~= page then
        current:Hide()
        if current.preview and current.preview.Hide then current.preview:Hide() end
    end
    current = page
    page:Show()
    ShowPreview(page)
    if page.strip then
        SelectTab(page, tab or page.tab or 1)   -- refreshes the page
    else
        RefreshPage(page)
    end
end
ns.SelectSettingsPage = SelectPage

-- Moves the content into a host: "window" (our frame) or "esc" (the
-- Options canvas). Only one can show it, so the other one is closed.
local function Host(kind, frame)
    host, hostFrame = kind, frame
    content:SetParent(frame)
    content:ClearAllPoints()
    pageArea:ClearAllPoints()
    local own = kind == "window" or escRail   -- our rail and footer show
    if own then
        rail:Show()
        footer:Show()
        pageArea:SetPoint("TOPLEFT", content, "TOPLEFT", RAIL_W + PAD, 0)
        pageArea:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -PAD, FOOT_H)
    else
        rail:Hide()
        footer:Hide()
        pageArea:SetPoint("TOPLEFT", content, "TOPLEFT", ESC_PAD, -4)
        pageArea:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -ESC_PAD, 0)
    end
    if kind == "window" then
        content:SetPoint("TOPLEFT", win, "TOPLEFT", 6, -26)
        railItems:SetPoint("TOPLEFT", rail, "TOPLEFT", 0, RETAIL and -44 or -30)
        openWin:Hide()
    else
        content:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
        railItems:SetPoint("TOPLEFT", rail, "TOPLEFT", 0, -10)
        openWin:Show()
    end
    content:Show()
    ns.LayoutSettings()
end
ns.SettingsHost = function() return host, hostFrame end
ns.settingsPages, ns.settingsRails = pages, rails   -- for the tests
ns.settingsRail, ns.settingsFooterFrame = rail, footer
ns.SettingsControls = function() return controls end

-- key: the page to show (an Options sub-page); else the last one.
local function Opened(key)
    ns.settingsOpen = true
    version:SetText("v" .. Version())
    if W.fallback and not W.toldFallback then
        W.toldFallback = true
        ns.Print("some settings controls use the simple look (" .. W.fallback .. ").")
    end
    -- Everything once without rebuilding menus, then the open page in full
    -- (only its dropdown menus are rebuilt, for new fonts and sounds).
    ns.RefreshSettings()
    if key and pages[key] then
        SelectPage(key, pages[key].tab)
    else
        SelectPage(current and current.key or "overview", current and current.tab)
    end
end

local function Closed()
    W.CloseDropdown()
    if ns.PreviewLeveling then ns.PreviewLeveling(nil) end
    if ns.PreviewGold then ns.PreviewGold(nil) end
    ns.settingsOpen = false
end

local function CloseBlizzard()
    if SettingsPanel and SettingsPanel:IsShown() and HideUIPanel then pcall(HideUIPanel, SettingsPanel) end
end

win:SetScript("OnShow", function()
    if host ~= "window" then
        CloseBlizzard()
        Host("window", win)
    else
        ns.LayoutSettings()
    end
    Opened()
end)
win:SetScript("OnHide", function() if host == "window" then Closed() end end)

function ns.OpenSettings(key, tab)
    win:Show()
    if key then SelectPage(key, tab) end
end

function ns.ToggleSettings()
    if win:IsShown() then win:Hide() else ns.OpenSettings() end
end

ns.commands.config = function() ns.OpenSettings() end

-- Esc > Options > AddOns: "Mage Pull Tracker" (the Welcome page) with a
-- sub-page per rail page (Overview first), in the game's own list. Each is a canvas that
-- takes the content when it shows. Registered the way 1.0.1 and
-- 1.1.0-test1 did (sub-pages first, then the entry).
-- The entry itself shows Welcome; the Overview is the first sub-page.
local SUB_ORDER = { "overview", "range", "casts", "hits", "summary", "alerts", "leveling", "gold", "interface", "help", "commands" }
local subs = {}   -- page key -> { frame, category }
ns.settingsSubs = subs

-- Overview rows in Options open the game's sub-page (so its list
-- follows); false if that didn't work.
local function OpenSub(key, tab)
    local sub = subs[key]
    if not (sub and sub.category and SettingsPanel and SettingsPanel.SelectCategory) then return false end
    if pages[key] and tab then pages[key].tab = tab end
    local ok = pcall(SettingsPanel.SelectCategory, SettingsPanel, sub.category)
    return ok and hostFrame == sub.frame
end
ns.OpenSettingsSub = OpenSub

openWin:SetScript("OnClick", function()
    CloseBlizzard()
    ns.OpenSettings(current and current.key, current and current.tab)
end)

ns.OnReady(function()
    local function Canvas(key, name)
        local f = CreateFrame("Frame")
        f.name, f.pageKey = name, key
        f:SetScript("OnShow", function(self)
            if win:IsShown() then win:Hide() end
            Host("esc", self)
            Opened(self.pageKey)
        end)
        f:SetScript("OnHide", function(self)
            -- switching sub-pages may show the next one first
            if host == "esc" and hostFrame == self then Closed() end
        end)
        f:SetScript("OnSizeChanged", function(self)
            if host == "esc" and hostFrame == self then Fit() end
        end)
        -- A new frame already counts as shown, so Blizzard's first display
        -- of it fires no OnShow: start hidden.
        f:Hide()
        return f
    end
    local panel = Canvas("welcome", "Mage Pull Tracker")
    ns.optionsPanel = panel
    local frames = {}
    for _, key in ipairs(SUB_ORDER) do
        local f = Canvas(key, pages[key].spec.rail)
        f.parent = panel.name   -- the old Interface Options API reads this
        frames[#frames + 1] = f
        subs[key] = { frame = f }
    end
    if Settings and Settings.RegisterCanvasLayoutCategory then
        local hasSubs = Settings.RegisterCanvasLayoutSubcategory ~= nil
        escRail = not hasSubs   -- no sub-tree: the entry keeps our rail
        pcall(function()
            local cat = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
            if hasSubs then
                for _, key in ipairs(SUB_ORDER) do
                    subs[key].category = Settings.RegisterCanvasLayoutSubcategory(cat, subs[key].frame, subs[key].frame.name)
                end
            end
            Settings.RegisterAddOnCategory(cat)
            ns.optionsCategory = cat
        end)
    elseif InterfaceOptions_AddCategory then
        pcall(InterfaceOptions_AddCategory, panel)
        for _, f in ipairs(frames) do pcall(InterfaceOptions_AddCategory, f) end
    end
    -- fill in every control once, so nothing shows empty on first sight
    ns.RefreshSettings()
end)
