-- Mage Pull Tracker: the gold frame (1.1.0-test9; session time 1.1.0-test11).
--
-- Gold frame (Gold page, "Gold in its own frame"): Gold / hour, the
-- session's gold and gold this level move off the leveling panel into a
-- small movable frame of their own, with its own position, scale and reset
-- button (gold and its clock only; Seb 2026-12-10). It shows with the
-- leveling panel off and at max level, matches the panel's style (Classic
-- pack: the game's tooltip frame and the style's colors; Ledger and Panel:
-- their own thin frame; Dock strip: a short strip), and Simple view trims
-- it to Gold / hour and Session time. Each line still follows its switch on
-- the Leveling page. Hide in combat follows the panel's.
--
-- Session time here is the gold clock: active time since the session
-- start, or since the frame's own gold reset, the same seconds Gold / hour
-- is divided by (Seb 2026-12-11, in place of dungeon resets left, which
-- other addons cover).

local _, ns = ...
local HUD = ns.HUD

---------------------------------------------------------------------------
-- 1.1.0-test9 and test10 kept a dungeon resets log and two settings for
-- Resets left (removed in test11): drop them once, at login.
---------------------------------------------------------------------------

function ns.UpgradeGold(db, cdb)
    if type(db) == "table" then
        db.resetLog = nil
        if type(db.gold) == "table" then db.gold.resets, db.gold.resetLimit = nil, nil end
    end
    if type(cdb) == "table" then cdb.copies = nil end
end

---------------------------------------------------------------------------
-- The frame
---------------------------------------------------------------------------

local TOOLTIP = ns.HasTemplate("TooltipBackdropTemplate")
local frame = CreateFrame("Frame", "MagePullTrackerGold", UIParent, TOOLTIP and "TooltipBackdropTemplate" or "BackdropTemplate")
frame:SetFrameStrata("MEDIUM")
frame:SetSize(160, 60)
if not TOOLTIP then
    frame:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
end
frame:Hide()

local function PaintBackdrop(bg, border)
    if frame.SetBackdropColor then
        frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
        frame:SetBackdropBorderColor(border[1], border[2], border[3], border[4])
    elseif frame.NineSlice then
        frame.NineSlice:SetCenterColor(bg[1], bg[2], bg[3], bg[4])
        frame.NineSlice:SetBorderColor(border[1], border[2], border[3], border[4])
    end
end

-- Text pool, like the panel's: each redraw takes what it needs.
local pool, used = {}, 0
local function Text(size, color, file, flags, text)
    used = used + 1
    local fs = pool[used]
    if not fs then
        fs = frame:CreateFontString(nil, "OVERLAY")
        pool[used] = fs
    end
    if fs.fontSize ~= size or fs.fontFile ~= file or fs.fontFlags ~= flags then
        ns.SetFontSafe(fs, file, size, flags)
        if flags == "" then fs:SetShadowOffset(1, -1) else fs:SetShadowOffset(0, 0) end
        fs.fontSize, fs.fontFile, fs.fontFlags = size, file, flags
    end
    fs:SetTextColor(color[1], color[2], color[3])
    fs:ClearAllPoints()
    fs:SetText(text)
    fs:Show()
    return fs
end
local function Width(fs) return fs:GetStringWidth() or 0 end

-- The HUD styles' thin frame: a background and four 1 px edges.
local skin = { bg = frame:CreateTexture(nil, "BACKGROUND", nil, -6), edges = {} }
for i = 1, 4 do skin.edges[i] = frame:CreateTexture(nil, "BORDER") end
local function Skin(bg, edge, lv, w, h)
    if not bg then
        skin.bg:Hide()
        for _, t in ipairs(skin.edges) do t:Hide() end
        return
    end
    skin.bg:ClearAllPoints()
    skin.bg:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    skin.bg:SetSize(w, h)
    skin.bg:SetColorTexture(bg[1], bg[2], bg[3], lv.bgAlpha or 0)
    skin.bg:Show()
    local spots = { { 0, 0, w, 1 }, { 0, -h + 1, w, 1 }, { 0, 0, 1, h }, { w - 1, 0, 1, h } }
    for i, t in ipairs(skin.edges) do
        local s = spots[i]
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", frame, "TOPLEFT", s[1], s[2])
        t:SetSize(s[3], s[4])
        t:SetColorTexture(edge[1], edge[2], edge[3], lv.borderAlpha or 0)
        t:Show()
    end
    pcall(PaintBackdrop, { 0, 0, 0, 0 }, { 0, 0, 0, 0 })
end

-- Reset button: two clicks within 3 s, like the panel's (shown when "Reset
-- button on the panel" is on). Only this icon takes the mouse, so the
-- frame stays click-through.
local CONFIRM = 3
local resetBtn = CreateFrame("Button", nil, frame)
resetBtn:SetSize(14, 14)
resetBtn:SetFrameLevel((frame:GetFrameLevel() or 1) + 5)
resetBtn.tex = resetBtn:CreateTexture(nil, "ARTWORK")
resetBtn.tex:SetAllPoints()
resetBtn.tex:SetTexture("Interface\\Buttons\\UI-RefreshButton")
resetBtn:SetAlpha(0.5)
local function ResetTip(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if self.armedAt then
        GameTooltip:AddLine("Click again to reset gold", 1, 0.4, 0.4)
    else
        GameTooltip:AddLine("Reset gold", 1, 1, 1)
        GameTooltip:AddLine("Gold, gold per hour and the session time here start over. The XP session stays.", 0.8, 0.8, 0.8, true)
    end
    GameTooltip:Show()
end
local function Disarm(self)
    self.armedAt = nil
    self.tex:SetVertexColor(1, 1, 1)
end
resetBtn:SetScript("OnEnter", function(self) self:SetAlpha(1); ResetTip(self) end)
resetBtn:SetScript("OnLeave", function(self) self:SetAlpha(0.5); GameTooltip:Hide() end)
resetBtn:SetScript("OnClick", function(self)
    if self.armedAt and GetTime() - self.armedAt <= CONFIRM then
        Disarm(self)
        ns.ResetGold()
    else
        self.armedAt = GetTime()
        self.tex:SetVertexColor(1, 0.3, 0.3)
        local armed = self.armedAt
        C_Timer.After(CONFIRM, function() if self.armedAt == armed then Disarm(self) end end)
    end
    if self:IsMouseOver() then ResetTip(self) end
end)
ns.goldResetButton = resetBtn

-- Widths only grow while the numbers tick (no twitching); a settings
-- change fits the frame again.
local sticky = {}
local function Keep(key, v)
    if not sticky[key] or v > sticky[key] then sticky[key] = v end
    return sticky[key]
end

---------------------------------------------------------------------------
-- Look: the leveling panel's current style
---------------------------------------------------------------------------

local function Look(lv)
    local style = lv.style
    if HUD and (style == "ledger" or style == "panel" or style == "dock") then
        local C, z = HUD.COLORS, HUD.Zero(lv)
        local ledger = style == "ledger"
        return {
            hud = style, file = HUD.FontFor(lv, not ledger), flags = z and "OUTLINE" or "",
            head = z and C.headZero or C.identity,
            label = ledger and (z and C.labelZero or C.ledgerLabel) or (z and C.labelZero or C.label),
            value = ledger and C.ledgerSession or C.value, big = C.big, unit = C.unit, dot = C.dot,
            bg = ledger and C.ledgerBg or C.panelBg, edge = ledger and C.bronze or C.frame,
            money = function(c, sign) return HUD.Money(c, sign) end,
        }
    end
    local L = (ns.LEVEL_LOOK and (ns.LEVEL_LOOK[style] or ns.LEVEL_LOOK.classic)) or
        { head = { 1, 0.82, 0 }, label = { 1, 0.82, 0 }, value = { 1, 1, 1 }, border = { 0.85, 0.65, 0.2 } }
    return {
        file = ns.FontFile(lv.font), flags = "", head = L.head, label = L.label, value = L.value, big = L.value,
        unit = L.label, dot = L.label, border = L.border,
        money = function(c, sign) return ns.Coins(c, sign, true) end,
    }
end

local function Hex(c)
    local function b(x) return math.floor(x * 255 + 0.5) end
    return ("|cff%02x%02x%02x"):format(b(c[1]), b(c[2]), b(c[3]))
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local previewHost, ownLevel
local function Fighting() return ns.LevelingFighting and ns.LevelingFighting() end

-- What the frame shows: { label, text } rows and the gold per hour value,
-- each following its switch (Simple view: per hour and session time only).
-- Session time follows the panel's Session time switch.
local function Rows(lv, v, look)
    local o, rows = lv.lines, {}
    local perHour = o.gph and v.goldHour and look.money(v.goldHour, false) or nil
    if not lv.simple then
        if o.gold and v.goldNet then rows[#rows + 1] = { "Session", look.money(v.goldNet, true) } end
        if o.glevel and v.goldLevel then rows[#rows + 1] = { "This level", look.money(v.goldLevel, true) } end
    end
    if o.stime and v.goldTime then rows[#rows + 1] = { "Session time", v.goldTime } end
    return perHour, rows
end

local function DrawBox(lv, v, look)
    local s = lv.size
    local f = s / 12
    local pad = look.hud and 10 or (TOOLTIP and 10 or 8)
    local y, need = -pad, 0
    local title = Text(s, look.head, look.file, look.flags, "Gold")
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", pad, y)
    need = math.max(need, Width(title) + (lv.resetButton and 22 or 0))
    local resetY = y + 1
    y = y - s - 6
    local perHour, rows = Rows(lv, v, look)
    if perHour then
        local l = Text(s, look.label, look.file, look.flags, look.hud and "Gold / hour" or "Gold / hour:")
        l:SetPoint("TOPLEFT", frame, "TOPLEFT", pad, y)
        y = y - s - 2
        local big = Text(s + 8, look.big, look.file, look.flags, perHour)
        big:SetPoint("TOPLEFT", frame, "TOPLEFT", pad, y)
        need = math.max(need, Width(l), Width(big))
        y = y - (s + 8) - 6
    end
    if #rows > 0 then
        local made, lw = {}, 0
        for _, r in ipairs(rows) do
            local l = Text(s, look.label, look.file, look.flags, look.hud and r[1] or (r[1] .. ":"))
            local val = Text(s, look.value, look.file, look.flags, r[2])
            made[#made + 1] = { l, val }
            lw = math.max(lw, Width(l))
        end
        for _, pair in ipairs(made) do
            pair[1]:SetPoint("TOPLEFT", frame, "TOPLEFT", pad, y)
            pair[2]:SetPoint("TOPLEFT", frame, "TOPLEFT", pad + lw + 10, y)
            need = math.max(need, lw + 10 + Width(pair[2]))
            y = y - s - 4
        end
        y = y - 2
    end
    local w = Keep("box", math.max(math.floor(150 * f + 0.5), math.ceil(need) + pad * 2))
    local h = math.floor(-y + pad - 4 + 0.5)
    return w, h, "TOPRIGHT", w - pad + 3, resetY
end

-- Dock strip: one short line, per hour first.
local function DrawStrip(lv, v, look)
    local s = lv.size
    local f = s / 12
    local padX = 9
    local h = math.floor(28 * f + 0.5)
    local mid = -math.floor(h / 2 + 0.5)
    local perHour, rows = Rows(lv, v, look)
    local parts = {}
    if perHour then parts[#parts + 1] = perHour .. Hex(look.unit) .. "/h|r" end
    for _, r in ipairs(rows) do
        parts[#parts + 1] = Hex(look.unit) .. r[1] .. "|r " .. r[2]
    end
    if #parts == 0 then parts[1] = Hex(look.unit) .. "Gold|r" end
    local fs = Text(s + 1, look.value, look.file, look.flags, table.concat(parts, "  " .. Hex(look.dot) .. "\194\183|r  "))
    fs:SetPoint("LEFT", frame, "TOPLEFT", padX, mid)
    local need = padX + Width(fs) + 14 + (lv.resetButton and 18 or 0) + padX
    local w = Keep("strip", math.max(math.floor(200 * f + 0.5), math.ceil(need)))
    return w, h, "RIGHT", w - padX + 2, mid
end

local function FitScale(w, h)
    local s = ns.db.gold.scale or 1
    if previewHost then
        local k = (previewHost:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
        local hw, hh = (previewHost:GetWidth() or 0) * k, (previewHost:GetHeight() or 0) * k
        if hw > 16 and hh > 16 and w > 0 and h > 0 then s = math.min(s, (hw - 16) / w, (hh - 16) / h) end
        frame:SetFrameLevel((previewHost:GetFrameLevel() or 1) + 10)
    end
    frame:SetScale(s)
end

-- Is the gold frame on? (Leveling.lua then leaves the gold lines off the
-- panel.)
function ns.GoldFrameOn() return ns.db ~= nil and ns.db.gold ~= nil and ns.db.gold.frame == true end

-- lv is the saved leveling settings themselves (not the panel's view,
-- which leaves the gold lines out while this frame shows them).
local function Draw()
    local g = ns.db and ns.db.gold
    local preview = previewHost ~= nil
    if not (g and (g.frame or preview) and ns.isMage and ns.LevelingValues and ns.HasSession and ns.HasSession()) then
        frame:Hide()
        return
    end
    local lv = ns.db.leveling
    if lv.hideInCombat and Fighting() and not preview then frame:Hide() return end
    local v = ns.LevelingValues()
    local look = Look(lv)
    used = 0
    local w, h, rp, rx, ry
    if look.hud == "dock" then w, h, rp, rx, ry = DrawStrip(lv, v, look) else w, h, rp, rx, ry = DrawBox(lv, v, look) end
    for i = used + 1, #pool do pool[i]:Hide() end
    if look.hud then
        Skin(look.bg, look.edge, lv, w, h)
    else
        Skin(nil)
        pcall(PaintBackdrop, { 0.06, 0.06, 0.08, lv.bgAlpha }, { look.border[1], look.border[2], look.border[3], lv.borderAlpha })
    end
    if lv.resetButton then
        resetBtn:ClearAllPoints()
        resetBtn:SetPoint(rp, frame, "TOPLEFT", rx, ry)
        resetBtn:Show()
    else
        resetBtn:Hide()
    end
    frame:SetSize(w, h)
    FitScale(w, h)
    frame:Show()
end
ns.RefreshGold = Draw
ns.goldFrame = frame

-- Each second: the panel's own tick redraws both while it shows; this one
-- covers the panel being off or hidden.
frame:SetScript("OnUpdate", function(self, elapsed)
    self.wait = (self.wait or 0) - elapsed
    if self.wait > 0 then return end
    self.wait = 1
    local panel = MagePullTrackerLeveling
    if not (panel and panel:IsShown()) then ns.Timed("gold frame", ns.LevelingTick) end
end)

-- From the settings: fit it again.
function ns.RefreshGoldFrame() wipe(sticky); Draw() end

-- Settings preview: the Gold page borrows the real frame, like Leveling.
function ns.PreviewGold(host)
    if previewHost == host then return end
    previewHost = host
    if host then
        ownLevel = ownLevel or frame:GetFrameLevel()
        frame.mptPreview = host
        frame:SetFrameStrata("FULLSCREEN")
        frame:SetFrameLevel((host:GetFrameLevel() or 1) + 10)
        frame:EnableMouse(false)
    else
        frame.mptPreview = nil
        frame:SetFrameStrata("MEDIUM")
        if ownLevel then frame:SetFrameLevel(ownLevel) end
        ownLevel = nil
        frame:EnableMouse(ns.db and not ns.db.locked or false)
    end
    if ns.db then ns.PlaceMovable(frame, ns.db.gold.point) end
    wipe(sticky)
    Draw()
end
function ns.GoldPreviewHost() return previewHost end

ns.On("PLAYER_REGEN_DISABLED", function() if ns.db and ns.db.leveling.hideInCombat then Draw() end end)
ns.On("PLAYER_REGEN_ENABLED", function() if ns.db and ns.db.leveling.hideInCombat then Draw() end end)

ns.OnReady(function()
    ns.UpgradeGold(ns.db, MagePullTrackerCharDB)
    ns.MakeMovable(frame, function() return ns.db.gold.point end)
end)
