-- Mage Pull Tracker: settings controls (1.1). One row per setting: the
-- label on the left, the control in one column and, for sliders, the value
-- in a column at the end (click the number to type one). Blizzard's retail
-- parts come first (the Settings checkbox, the slider with steppers, the
-- dropdown menu, the top tabs and the red button); if a part is missing or
-- fails to build, that control falls back to a simple version drawn by the
-- addon (the Flat* functions).
--
-- Every control is bound to one saved setting by its path in ns.db
-- ("display.pipSize"), or to a { get, set, path } table for the few that
-- need their own rules. The settings tests use the paths to check that
-- every saved setting has a control.

local _, ns = ...
local W = {}
ns.W = W

-- One settings column: label | control | value.
local COL_W   = 400
local LABEL_W = 160
local CTRL_X  = 166
local CTRL_W  = 180
local VALUE_X = 352
local VALUE_W = COL_W - VALUE_X
W.COL_W, W.LABEL_W, W.CTRL_X, W.CTRL_W, W.VALUE_X, W.VALUE_W = COL_W, LABEL_W, CTRL_X, CTRL_W, VALUE_X, VALUE_W
W.DIM = 0.38   -- alpha of rows whose switch is off

-- The look (GPT Final: classic bronze and gold). Flat fallbacks use the
-- same colors.
local C = {
    gold    = { 1.00, 0.82, 0.00 },
    label   = { 0.95, 0.85, 0.62 },   -- row labels: softer gold
    value   = { 1.00, 1.00, 1.00 },
    muted   = { 0.64, 0.58, 0.48 },   -- notes, rail groups
    bronze  = { 0.90, 0.68, 0.42 },
    fill    = { 0.11, 0.09, 0.07, 1 },
    fillHi  = { 0.18, 0.14, 0.10, 1 },
    edge    = { 0.42, 0.32, 0.20, 1 },
    edgeHi  = { 0.90, 0.68, 0.42, 1 },
    accent  = { 1.00, 0.82, 0.00, 1 },
    text    = { 0.95, 0.92, 0.85 },
    dim     = { 0.64, 0.60, 0.52 },
    sub     = { 0.80, 0.76, 0.68 },   -- the line under a page title (1.1.0-test10)
}
W.COLORS = C
local FLAT = { bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 }

local function Paint(f, fill, edge)
    f:SetBackdropColor(fill[1], fill[2], fill[3], fill[4])
    f:SetBackdropBorderColor(edge[1], edge[2], edge[3], edge[4])
end

local function Color(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
W.Color = Color

-- A font object's font at another size (titles, headings). Keeps the
-- object's font when the size can't be changed.
function W.Resize(fs, size)
    local ok, path, _, flags = pcall(fs.GetFont, fs)
    if ok and path then pcall(fs.SetFont, fs, path, size, flags or "") end
end

---------------------------------------------------------------------------
-- Bindings and changes
---------------------------------------------------------------------------

-- A path into ns.db, or { get, set, path [, apply] }. Returns get, set,
-- path, apply. apply (optional) replaces the full redraw for controls
-- that only change the settings window itself.
function W.Bind(b)
    if type(b) == "table" then return b.get, b.set, b.path, b.apply end
    local keys = {}
    for k in tostring(b):gmatch("[^%.]+") do keys[#keys + 1] = k end
    local last = table.remove(keys)
    local function Holder()
        local t = ns.db
        for _, k in ipairs(keys) do t = type(t) == "table" and t[k] or nil end
        return type(t) == "table" and t or nil
    end
    return function() local t = Holder() return t and t[last] end,
        function(v) local t = Holder() if t then t[last] = v end end,
        b, nil
end

local function Changed(apply)
    if apply then apply() else ns.ApplyAll() end
end

-- Dims a row whose switch is off, and stops clicks on it (a frame over
-- it takes the mouse, so every kind of control is covered the same way).
function W.SetDim(row, off)
    off = off and true or false
    if row.dimmed == off then return end
    row.dimmed = off
    row:SetAlpha(off and W.DIM or 1)
    local b = row.blocker
    if off and not b then
        b = CreateFrame("Frame", nil, row)
        b:SetPoint("TOPLEFT", row, "TOPLEFT", -2, 2)
        b:SetSize((row.span or COL_W) + 4, (row.height or 26) + 2)
        b:SetFrameLevel((row:GetFrameLevel() or 1) + 20)
        b:EnableMouse(true)
        if b.EnableMouseWheel then b:EnableMouseWheel(true) end
        row.blocker = b
    end
    if b then if off then b:Show() else b:Hide() end end
end

---------------------------------------------------------------------------
-- Flat button (fallback tabs, dropdowns)
---------------------------------------------------------------------------

-- A flat box button; hover lights the edge. :SetSelected(true) marks a tab.
local function FlatButton(parent, width, height)
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(width, height)
    b:SetBackdrop(FLAT)
    Paint(b, C.fill, C.edge)
    local label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("LEFT", 8, 0)
    label:SetPoint("RIGHT", -8, 0)
    Color(label, C.text)
    b:SetFontString(label)
    b.label = label
    b:SetScript("OnEnter", function(self) if not self.selected then Paint(self, C.fillHi, C.edgeHi) end end)
    b:SetScript("OnLeave", function(self) if not self.selected then Paint(self, C.fill, C.edge) end end)
    b:SetScript("OnMouseDown", function(self) self.label:SetPoint("LEFT", 9, -1) end)
    b:SetScript("OnMouseUp", function(self) self.label:SetPoint("LEFT", 8, 0) end)
    local underline = b:CreateTexture(nil, "OVERLAY")
    underline:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
    underline:SetPoint("BOTTOMLEFT", 1, 1)
    underline:SetPoint("BOTTOMRIGHT", -1, 1)
    underline:SetHeight(2)
    underline:Hide()
    function b:SetSelected(on)
        self.selected = on
        if on then
            Paint(self, C.fillHi, C.edgeHi)
            underline:Show()
            self.label:SetTextColor(1, 1, 1)
        else
            Paint(self, C.fill, C.edge)
            underline:Hide()
            Color(self.label, C.dim)
        end
    end
    return b
end
W.FlatButton = FlatButton

---------------------------------------------------------------------------
-- Flat dropdown list (one shared list; from the fork, seb4)
---------------------------------------------------------------------------

local ROWS, ROW_H = 12, 22

local catcher = CreateFrame("Button", nil, UIParent)   -- click outside = close
catcher:SetAllPoints(UIParent)
catcher:SetFrameStrata("FULLSCREEN_DIALOG")
catcher:Hide()

local list = CreateFrame("Frame", "MagePullTrackerDropdown", UIParent, "BackdropTemplate")
list:SetFrameStrata("FULLSCREEN_DIALOG")
list:SetFrameLevel(catcher:GetFrameLevel() + 10)
list:SetClampedToScreen(true)
list:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
list:SetBackdropColor(0.07, 0.06, 0.05, 0.98)
list:SetBackdropBorderColor(C.edgeHi[1], C.edgeHi[2], C.edgeHi[3], 1)
list:EnableMouse(true)
list:EnableMouseWheel(true)
list:Hide()
list.rows, list.offset = {}, 0

local thumb = list:CreateTexture(nil, "OVERLAY")
thumb:SetColorTexture(0.6, 0.6, 0.65, 0.8)
thumb:SetWidth(4)

local function CloseFlatList()
    list:Hide()
    catcher:Hide()
    list.owner = nil
end
catcher:SetScript("OnClick", CloseFlatList)

local function Render()
    local items = list.items
    local n = #items
    local visible = math.min(n, ROWS)
    local scrolls = n > ROWS
    for i = 1, ROWS do
        local row = list.rows[i]
        if not row and i <= visible then
            row = CreateFrame("Button", nil, list)
            row:SetHeight(ROW_H)
            row:SetPoint("TOPLEFT", 4, -4 - (i - 1) * ROW_H)
            local hl = row:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetColorTexture(1, 1, 1, 0.12)
            row.sel = row:CreateTexture(nil, "BACKGROUND")
            row.sel:SetAllPoints()
            row.sel:SetColorTexture(1, 0.82, 0, 0.16)
            row.label = row:CreateFontString(nil, "OVERLAY")
            row.label:SetPoint("LEFT", 8, 0)
            row.label:SetPoint("RIGHT", -4, 0)
            row.label:SetJustifyH("LEFT")
            row:SetScript("OnClick", function(self)
                local pick, owner = list.onPick, list.owner
                CloseFlatList()
                if pick then pick(self.value) end
                if owner then owner:Refresh() end
            end)
            list.rows[i] = row
        end
        if row then
            local item = items[i + list.offset]
            if i <= visible and item then
                row:SetPoint("RIGHT", list, "RIGHT", scrolls and -10 or -4, 0)
                row.value = item.value
                -- Rows with a font are drawn in that font (preview).
                local ok = ns.SetFontSafe(row.label, item.font or STANDARD_TEXT_FONT, item.font and 15 or 12, "")
                local text = item.text
                if item.font and not ok then text = text .. " |cff888888(not found)|r" end
                row.label:SetText(text)
                local selected = item.value == list.current
                if selected then row.label:SetTextColor(1, 0.82, 0) else row.label:SetTextColor(1, 1, 1) end
                if selected then row.sel:Show() else row.sel:Hide() end
                row:Show()
            else
                row:Hide()
            end
        end
    end
    list:SetHeight(visible * ROW_H + 8)
    if scrolls then
        local track = visible * ROW_H
        local h = math.max(12, track * ROWS / n)
        thumb:ClearAllPoints()
        thumb:SetPoint("TOPRIGHT", -3, -4 - (track - h) * list.offset / (n - ROWS))
        thumb:SetHeight(h)
        thumb:Show()
    else
        thumb:Hide()
    end
end

list:SetScript("OnMouseWheel", function(self, delta)
    self.offset = math.max(0, math.min(#self.items - ROWS, self.offset - delta))
    Render()
end)

local function Open(owner, items, current, onPick)
    if list:IsShown() and list.owner == owner then
        CloseFlatList()   -- clicking the button again closes it
        return
    end
    list.owner, list.items, list.current, list.onPick = owner, items, current, onPick
    list.offset = 0
    for i, item in ipairs(items) do   -- scroll so the current choice is visible
        if item.value == current then
            list.offset = math.max(0, math.min(#items - ROWS, i - math.ceil(ROWS / 2)))
        end
    end
    list:ClearAllPoints()
    list:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2)
    list:SetWidth(owner:GetWidth())
    catcher:Show()
    list:Show()
    Render()
end

-- List items from a list of values and a value -> name table.
function W.Items(values, names)
    local out = {}
    for _, v in ipairs(values) do table.insert(out, { value = v, text = names[v] }) end
    return out
end

---------------------------------------------------------------------------
-- Which retail parts this client has
---------------------------------------------------------------------------

local HAS = {
    check    = ns.HasTemplate("SettingsCheckboxTemplate"),
    slider   = ns.HasTemplate("MinimalSliderWithSteppersTemplate") and MinimalSliderWithSteppersMixin ~= nil,
    dropdown = ns.HasTemplate("WowStyle1DropdownTemplate"),
    tab      = ns.HasTemplate("PanelTopTabButtonTemplate") and PanelTemplates_SelectTab ~= nil
               and PanelTemplates_DeselectTab ~= nil,
    input    = ns.HasTemplate("InputBoxTemplate"),
    inset    = ns.HasTemplate("InsetFrameTemplate"),
}
W.HAS = HAS

-- A template's own enter/leave/click scripts may expect fields that only
-- Blizzard's settings rows set. Keep them, but never let them error.
local function Soften(frame, script)
    local own = frame:GetScript(script)
    if own then frame:SetScript(script, function(...) pcall(own, ...) end) end
    return own
end

-- Builds the retail part; if anything goes wrong, hides the half-built
-- frame and uses the simple version, and remembers why (shown once in
-- chat when the settings open, so it can be reported).
local function Pick(retail, have, flat, ...)
    if have then
        W.building = nil
        local ok, c = pcall(retail, ...)
        if ok and c then return c end
        if W.building then W.building:Hide() end
        W.fallback = W.fallback or tostring(c)
    end
    return flat(...)
end

local function Label(parent, text, width)
    local t = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    t:SetPoint("LEFT", parent, "LEFT", 0, 0)
    t:SetJustifyH("LEFT")
    if width then
        t:SetWidth(width)
        if t.SetWordWrap then pcall(t.SetWordWrap, t, false) end
    end
    Color(t, C.label)
    t:SetText(text)
    return t
end

---------------------------------------------------------------------------
-- Checkbox row: the box, its label to the right (clickable too)
---------------------------------------------------------------------------

local function CheckLabel(b, label)
    local t = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    t:SetPoint("LEFT", b, "RIGHT", 4, 0)
    t:SetJustifyH("LEFT")
    Color(t, C.label)
    t:SetText(label)
    b.label = t
    return t
end

local function RetailCheck(parent, label, bind)
    local get, set, path, apply = W.Bind(bind)
    local b = CreateFrame("CheckButton", nil, parent, "SettingsCheckboxTemplate")
    W.building = b
    b:SetSize(26, 26)
    -- Blizzard's hover shade is anchored two parents up (one settings row in
    -- their panel). Here that would be the whole window, so it stays off.
    if b.HoverBackground then
        b.HoverBackground:SetAlpha(0)
        b.HoverBackground:Hide()
    end
    local t = CheckLabel(b, label)
    b:SetHitRectInsets(0, -math.min(330, (t:GetStringWidth() or 200) + 8), 0, 0)
    Soften(b, "OnEnter")
    Soften(b, "OnLeave")
    local own = b:GetScript("OnClick")
    b:SetScript("OnClick", function(self, ...)
        if own then pcall(own, self, ...) end
        set(self:GetChecked() and true or false)
        Changed(apply)
    end)
    b.Refresh = function(self) self:SetChecked(get() and true or false) end
    b.height, b.path, b.kind = 26, path, "check"
    return b
end

local function FlatCheck(parent, label, bind)
    local get, set, path, apply = W.Bind(bind)
    local b = CreateFrame("CheckButton", nil, parent, "BackdropTemplate")
    b:SetSize(18, 18)
    b:SetBackdrop(FLAT)
    Paint(b, C.fill, C.edge)
    b:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
    b:SetHitRectInsets(0, -300, 0, 0)   -- the label is clickable too
    CheckLabel(b, label)
    b.label:SetPoint("LEFT", b, "RIGHT", 7, 0)
    b:SetScript("OnEnter", function(self) Paint(self, C.fillHi, C.edgeHi) end)
    b:SetScript("OnLeave", function(self) Paint(self, C.fill, C.edge) end)
    b:SetScript("OnClick", function(self)
        set(self:GetChecked() and true or false)
        Changed(apply)
    end)
    b.Refresh = function(self) self:SetChecked(get() and true or false) end
    b.height, b.path, b.kind = 24, path, "check"
    return b
end

function W.Check(...) return Pick(RetailCheck, HAS.check, FlatCheck, ...) end

---------------------------------------------------------------------------
-- Slider row: label | slider with < > | value (click to type)
---------------------------------------------------------------------------

local function RetailSliderPart(row, minV, maxV, step, onMove)
    local s = CreateFrame("Frame", nil, row, "MinimalSliderWithSteppersTemplate")
    W.building = s
    s:SetPoint("LEFT", row, "LEFT", CTRL_X - 4, 0)
    s:SetSize(CTRL_W, 20)
    local M = MinimalSliderWithSteppersMixin
    local steps = math.max(1, math.floor((maxV - minV) / step + 0.5))
    s:Init(minV, minV, maxV, steps, {})   -- no labels: the value has its own column
    local quiet = false
    s:RegisterCallback(M.Event.OnValueChanged, function(_, v)
        if not quiet then onMove(v) end
    end, row)
    return s, function(v)
        quiet = true
        if s.SetValue then s:SetValue(v) else s.Slider:SetValue(v) end
        quiet = false
    end
end

local function FlatSliderPart(row, minV, maxV, step, onMove)
    local bar = CreateFrame("Slider", nil, row)
    bar:SetOrientation("HORIZONTAL")
    bar:SetPoint("LEFT", row, "LEFT", CTRL_X, 0)
    bar:SetSize(CTRL_W - 8, 14)
    bar:EnableMouse(true)
    bar:SetMinMaxValues(minV, maxV)
    bar:SetValueStep(step)
    if bar.SetObeyStepOnDrag then bar:SetObeyStepOnDrag(true) end
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetColorTexture(C.fill[1], C.fill[2], C.fill[3], 1)
    track:SetPoint("LEFT")
    track:SetPoint("RIGHT")
    track:SetHeight(4)
    bar:SetThumbTexture("Interface\\Buttons\\WHITE8x8")
    local knob = bar:GetThumbTexture()
    if knob then
        knob:SetSize(8, 14)
        knob:SetVertexColor(C.bronze[1], C.bronze[2], C.bronze[3])
        local done = bar:CreateTexture(nil, "ARTWORK")   -- the filled part
        done:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.7)
        done:SetPoint("LEFT", track, "LEFT")
        done:SetPoint("RIGHT", knob, "CENTER")
        done:SetHeight(4)
    end
    local quiet = false
    bar:SetScript("OnValueChanged", function(_, v) if not quiet then onMove(v) end end)
    bar:EnableMouseWheel(true)
    bar:SetScript("OnMouseWheel", function(self, dir)
        local low, high = self:GetMinMaxValues()
        self:SetValue(math.min(high, math.max(low, self:GetValue() + dir * step)))
    end)
    return bar, function(v)
        quiet = true
        bar:SetValue(v)
        quiet = false
    end
end

-- "75%" and back.
function W.Pct(v) return ("%d%%"):format(math.floor(v * 100 + 0.5)) end
local function Number(text) return tonumber(tostring(text or ""):match("%-?%d+%.?%d*")) end
function W.ParsePct(text) local n = Number(text) return n and n / 100 end

-- The typed-value box: one, moved to whichever slider's value was clicked.
local edit
local function EditBox()
    if edit then return edit end
    if HAS.input then
        local ok, e = pcall(CreateFrame, "EditBox", "MagePullTrackerValueEdit", UIParent, "InputBoxTemplate")
        if ok then edit = e end
    end
    if not edit then
        edit = CreateFrame("EditBox", "MagePullTrackerValueEdit", UIParent, "BackdropTemplate")
        if edit.SetBackdrop then
            edit:SetBackdrop(FLAT)
            Paint(edit, C.fill, C.edgeHi)
        end
        edit:SetFontObject("GameFontHighlight")
        edit:SetTextInsets(4, 4, 0, 0)
    end
    edit:SetAutoFocus(false)
    edit:SetFrameStrata("FULLSCREEN_DIALOG")
    edit:SetSize(VALUE_W + 6, 22)
    edit:SetJustifyH("RIGHT")
    edit:Hide()
    local function Done(self, apply)
        local row = self.row
        self.row = nil
        self:Hide()
        if apply and row then row:Type(self:GetText()) end
        if row then row:Refresh() end
    end
    edit:SetScript("OnEnterPressed", function(self) Done(self, true) end)
    edit:SetScript("OnEscapePressed", function(self) Done(self, false) end)
    edit:SetScript("OnEditFocusLost", function(self) if self.row then Done(self, false) end end)
    return edit
end
W.EditBox = EditBox

-- opt: { pct = true } (0..1 shown as %), or fmt(v) -> text and
-- parse(text) -> value for the typed box.
local function SliderRow(parent, label, minV, maxV, step, bind, opt)
    opt = opt or {}
    local get, set, path, apply = W.Bind(bind)
    local fmt = opt.fmt or (opt.pct and W.Pct) or tostring
    local parse = opt.parse or (opt.pct and W.ParsePct) or Number
    local row = CreateFrame("Frame", nil, parent)
    row:SetSize(COL_W, 28)
    row.height, row.path, row.kind = 28, path, "slider"
    row.min, row.max, row.step = minV, maxV, step
    row.label = Label(row, label, LABEL_W)

    local value = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    value:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    value:SetJustifyH("RIGHT")
    value:SetWidth(VALUE_W)
    Color(value, C.value)
    row.value = value

    local last
    local function Snap(v)
        v = math.floor(v / step + 0.5) * step
        return math.min(maxV, math.max(minV, v))
    end
    local function Use(v)
        v = Snap(v)
        value:SetText(fmt(v))
        if v == last then return end
        last = v
        set(v)
        Changed(apply)
    end
    local function Build(kind)
        if kind == "retail" then return RetailSliderPart(row, minV, maxV, step, Use) end
        return FlatSliderPart(row, minV, maxV, step, Use)
    end
    local part, setTo
    if HAS.slider then
        W.building = nil
        local ok, a, b = pcall(Build, "retail")
        if ok and a then part, setTo = a, b
        else
            if W.building then W.building:Hide() end
            W.fallback = W.fallback or tostring(a)
        end
    end
    if not part then part, setTo = Build("flat") end
    row.slider = part

    -- the value column: click to type a number
    local hit = CreateFrame("Button", nil, row)
    hit:SetPoint("TOPLEFT", row, "TOPLEFT", VALUE_X, 0)
    hit:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
    local under = hit:CreateTexture(nil, "HIGHLIGHT")
    under:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.6)
    under:SetPoint("BOTTOMLEFT", 8, 3)
    under:SetPoint("BOTTOMRIGHT", 0, 3)
    under:SetHeight(1)
    hit:SetScript("OnClick", function()
        local e = EditBox()
        e.row = row
        e:ClearAllPoints()
        e:SetPoint("RIGHT", row, "RIGHT", 2, 0)
        local v = get()
        local shown = fmt(v)
        e:SetText((tostring(shown):gsub("%%$", "")))
        e:Show()
        e:SetFocus()
        if e.HighlightText then e:HighlightText() end
    end)
    row.valueButton = hit

    -- a typed value: clamped, snapped to the step, then saved
    function row:Type(text)
        local v = parse(text)
        if type(v) ~= "number" then return false end
        v = Snap(v)
        setTo(v)
        Use(v)
        return true
    end
    row.Refresh = function()
        local v = get()
        if type(v) ~= "number" then return end
        value:SetText(fmt(v))
        if v == last and not W.forceRefresh then return end
        last = v
        setTo(v)
    end
    return row
end
W.Slider = SliderRow

---------------------------------------------------------------------------
-- Dropdown row: label | Blizzard's dropdown (menu items read on open)
---------------------------------------------------------------------------

-- The menu reuses its buttons, so a row drawn in a preview font is put back
-- to the menu's own font before it shows something else. The game's menu
-- blocks SetFont on its rows (even looking it up is reported as an error),
-- so rows only ever get SetFontObject, and our notes about a row are kept
-- here, not on the row itself.
local function RowText(button)
    if button.fontString then return button.fontString end
    if button.Text then return button.Text end
    for _, r in ipairs({ button:GetRegions() }) do
        if r.GetObjectType and r:GetObjectType() == "FontString" then return r end
    end
end
local rowFont = setmetatable({}, { __mode = "k" })   -- row text -> the menu's own font object
local function PreviewFont(font)
    return function(button)
        local fs = RowText(button)
        if not fs then return end
        if rowFont[fs] == nil then
            local ok, own = pcall(fs.GetFontObject, fs)
            rowFont[fs] = ok and own or false
        end
        local obj = font and ns.PreviewFontObject(font, 14) or rowFont[fs]
        if obj then pcall(fs.SetFontObject, fs, obj) end
    end
end

-- opt (all optional): width of the dropdown, x where it starts, rowW and
-- labelW for rows outside the settings column (the preview's Scene).
local function DropRow(parent, label, opt)
    opt = opt or {}
    local row = CreateFrame("Frame", nil, parent)
    row.x = opt.x or CTRL_X
    row.span = opt.rowW or COL_W
    row:SetSize(row.span, 30)
    row.height, row.kind = 30, "dropdown"
    row.label = Label(row, label, opt.labelW or LABEL_W)
    row.labelText = label
    row.width = opt.width or (row.span - row.x)
    return row
end

local function RetailDropdown(parent, label, items, bind, opt)
    local get, set, path, apply = W.Bind(bind)
    local row = DropRow(parent, label, opt)
    W.building = row
    row.path = path
    local d = CreateFrame("DropdownButton", nil, row, "WowStyle1DropdownTemplate")
    d:SetPoint("LEFT", row, "LEFT", row.x - 2, 0)
    d:SetWidth(row.width)
    local function Selected(value)
        local ok, v = pcall(get)
        return ok and v == value
    end
    local function Generate(_, root)
        local list = items()
        if root.SetScrollMode and #list > 12 then root:SetScrollMode(12 * 20) end
        for _, item in ipairs(list) do
            local value = item.value
            local r = root:CreateRadio(item.text,
                function() return Selected(value) end,
                function() set(value); Changed(apply) end,
                value)
            if r and r.AddInitializer then r:AddInitializer(PreviewFont(item.font)) end
        end
    end
    -- Building a menu is costly: it's set up on the first refresh (the
    -- saved settings exist by then) and rebuilt only when the value
    -- changed or the page is opened (new fonts or sounds may be there).
    local ready, shown = false, nil
    row.Refresh = function(self)
        self.label:SetText(label .. (self.extra and self.extra() or ""))
        local v = get()
        if not ready then
            ready, shown = true, v
            d:SetupMenu(Generate)
        elseif v ~= shown or W.forceRefresh then
            shown = v
            d:GenerateMenu()
        end
    end
    row.dropdown = d
    return row
end

local function FlatDropdown(parent, label, items, bind, opt)
    local get, set, path, apply = W.Bind(bind)
    local row = DropRow(parent, label, opt)
    row.path = path
    local b = FlatButton(row, row.width, 22)
    b:SetPoint("LEFT", row, "LEFT", row.x, 0)
    b.label:SetJustifyH("LEFT")
    local arrow = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    arrow:SetPoint("RIGHT", -8, 0)
    arrow:SetText("v")
    Color(arrow, C.gold)
    b.label:SetPoint("RIGHT", arrow, "LEFT", -4, 0)
    b.Refresh = function(self)
        local v, text = get(), nil
        for _, item in ipairs(items()) do
            if item.value == v then text = item.text end
        end
        self:SetText(tostring(text or v))
    end
    b:SetScript("OnClick", function(self)
        Open(self, items(), get(), function(v)
            set(v)
            Changed(apply)
        end)
    end)
    row.Refresh = function(self)
        self.label:SetText(label .. (self.extra and self.extra() or ""))
        b:Refresh()
    end
    row.dropdown = b
    return row
end

-- items(): list of { value, text, font? }, built each time it opens.
-- opt.width: a narrower dropdown (leaves the value column free).
function W.Dropdown(...) return Pick(RetailDropdown, HAS.dropdown, FlatDropdown, ...) end

-- Closes any open dropdown (ours or Blizzard's), e.g. on a page switch.
function W.CloseDropdown()
    CloseFlatList()
    if edit and edit:IsShown() then edit.row = nil; edit:Hide() end
    local get = Menu and Menu.GetManager
    if get then
        local ok, manager = pcall(get)
        if ok and manager and manager.CloseMenus then pcall(manager.CloseMenus, manager) end
    end
end

---------------------------------------------------------------------------
-- Buttons, headings, notes
---------------------------------------------------------------------------

-- Blizzard's standard red button (UIPanelButtonTemplate, works on Forever).
function W.Button(parent, label, width, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width or 140, 22)
    b:SetText(label)
    b:SetScript("OnClick", onClick)
    b.height, b.kind = 26, "button"
    return b
end

-- A reset button that asks twice, like the frames' reset icons (1.1.0-test16,
-- Astra's review of test15): the first click turns it into "Click again"
-- for 3 s, the second one runs it. Slash commands stay immediate.
local CONFIRM_TIME = 3
function W.ConfirmButton(parent, label, width, onConfirm)
    local b = W.Button(parent, label, width)
    local function Disarm(self)
        self.armedAt = nil
        self:SetText(label)
    end
    b:SetScript("OnClick", function(self)
        if self.armedAt and GetTime() - self.armedAt <= CONFIRM_TIME then
            Disarm(self)
            onConfirm()
        else
            local armed = GetTime()
            self.armedAt = armed
            self:SetText("Click again")
            C_Timer.After(CONFIRM_TIME, function() if self.armedAt == armed then Disarm(self) end end)
        end
    end)
    b:SetScript("OnHide", Disarm)
    return b
end

-- A gold heading for a group of rows.
function W.Heading(parent, text)
    local h = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h:SetJustifyH("LEFT")
    W.Resize(h, 14)
    Color(h, C.gold)
    h:SetText(text)
    h.height, h.kind = 20, "heading"
    return h
end

function W.Note(parent, text, width)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetWidth(width or COL_W)
    fs:SetJustifyH("LEFT")
    Color(fs, C.muted)
    fs:SetText(text)
    fs.height, fs.kind = math.max(14, (fs:GetStringHeight() or 12) + 6), "note"
    return fs
end

-- Body text for the reading pages (Welcome, Help & credits, Commands),
-- 1.1.0-test10: the row label font (GameFontHighlight, 12 on Forever per
-- Seb's /run 2026-12-10; notes are GameFontHighlightSmall, 10), warm white,
-- 2 px between lines. Notes stay small for the hints under controls. The
-- width follows the page (W.SetBodyWidth): these pages use the preview's
-- empty space when it's shown. With previews hidden the page is only the
-- settings column wide, and Welcome at 12 there would come too close to
-- Options' "Open in a window" button, so the text drops to 11.
W.BODY_W, W.BODY_SPACING = 520, 2
W.BODY_SIZE, W.BODY_SIZE_NARROW = 12, 11
function W.SetBodyWidth(fs, width, size)
    W.Resize(fs, size or W.BODY_SIZE)
    fs:SetWidth(width)
    fs.span = width
    fs.height = math.max(16, (fs:GetStringHeight() or 14) + 4)
end
function W.Body(parent, text, width)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetJustifyH("LEFT")
    if fs.SetSpacing then pcall(fs.SetSpacing, fs, W.BODY_SPACING) end
    Color(fs, C.text)
    fs:SetText(text)
    fs.kind = "body"
    W.SetBodyWidth(fs, width or COL_W, W.BODY_SIZE)
    return fs
end

---------------------------------------------------------------------------
-- Tabs on a page (Counter | Nameplates). Blizzard's top tabs, or flat ones.
---------------------------------------------------------------------------

-- prefix: tab names (prefix .. i). Blizzard's tab helpers can look a tab's
-- parts up by its name, so the tabs get one.
local function RetailTabs(parent, labels, onSelect, prefix)
    local strip = { tabs = {}, kind = "retail" }
    for i, text in ipairs(labels) do
        local t = CreateFrame("Button", prefix and (prefix .. i) or nil, parent, "PanelTopTabButtonTemplate")
        W.building = t
        t:SetID(i)
        t:SetText(text)
        if PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, t, 12) end
        if i == 1 then
            t:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
        else
            t:SetPoint("LEFT", strip.tabs[i - 1], "RIGHT", 2, 0)
        end
        Soften(t, "OnEnter")
        Soften(t, "OnLeave")
        t:SetScript("OnClick", function() onSelect(i) end)
        strip.tabs[i] = t
    end
    function strip:Select(i)
        for k, t in ipairs(self.tabs) do
            if k == i then pcall(PanelTemplates_SelectTab, t) else pcall(PanelTemplates_DeselectTab, t) end
        end
        self.selected = i
    end
    return strip
end

local function FlatTabs(parent, labels, onSelect)
    local strip = { tabs = {}, kind = "flat" }
    for i, text in ipairs(labels) do
        local t = FlatButton(parent, 104, 24)
        t.label:SetJustifyH("CENTER")
        t:SetText(text)
        t:SetPoint("TOPLEFT", parent, "TOPLEFT", (i - 1) * 108, 0)
        t:SetScript("OnClick", function() onSelect(i) end)
        strip.tabs[i] = t
    end
    function strip:Select(i)
        for k, t in ipairs(self.tabs) do t:SetSelected(k == i) end
        self.selected = i
    end
    return strip
end

function W.Tabs(...) return Pick(RetailTabs, HAS.tab, FlatTabs, ...) end

---------------------------------------------------------------------------
-- The preview well: a dark recessed panel that clips what's drawn in it.
---------------------------------------------------------------------------

function W.Well(parent, width, height)
    local well = CreateFrame("Frame", nil, parent, HAS.inset and "InsetFrameTemplate" or "BackdropTemplate")
    well:SetSize(width, height)
    if not HAS.inset and well.SetBackdrop then
        well:SetBackdrop(FLAT)
        Paint(well, { 0.04, 0.035, 0.03, 0.95 }, C.edge)
    end
    local bg = well:CreateTexture(nil, "BACKGROUND", nil, 1)
    bg:SetPoint("TOPLEFT", 3, -3)
    bg:SetPoint("BOTTOMRIGHT", -3, 3)
    bg:SetColorTexture(0.05, 0.045, 0.04, 0.9)
    well.bg = bg
    -- Drawings inside stay inside (unverified on Forever: pcall'd).
    if well.SetClipsChildren then pcall(well.SetClipsChildren, well, true) end
    return well
end
