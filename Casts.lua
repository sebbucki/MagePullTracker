-- Mage Pull Tracker: casts left. How many more casts your mana allows, on
-- your action buttons (Bartender4 or the Blizzard bars) and on an optional
-- icon bar.
--
-- Mana is hidden from addons in combat, so we never read it. Each spell rank
-- gets a step curve (one step per cast's worth of mana) and UnitPowerPercent
-- runs that curve against your mana inside the game. The answer is hidden
-- too; a FontString can still display it. Never compare, round or do math on
-- what UnitPowerPercent returns.

local _, ns = ...

local MANA = 0
local wipe = wipe or function(t) for k in pairs(t) do t[k] = nil end end
local MAX_STEPS = 400       -- curve points per rank (way above any real cast count)
local TICK = 0.5            -- extra count refresh while anything is shown (s)

-- Spells are known by their English names in the settings. TRACKED maps any
-- name the client uses to that English name; LOCAL holds the client's name
-- (read from a spell ID at login, so non-English clients work).
ns.CAST_SPELLS = { "Arcane Explosion", "Blizzard", "Frost Nova", "Cone of Cold", "Flamestrike", "Frostbolt" }
local CAST_IDS = { ["Arcane Explosion"] = 8439, ["Blizzard"] = 8427, ["Frost Nova"] = 6131,
                   ["Cone of Cold"] = 8492, ["Flamestrike"] = 8422, ["Frostbolt"] = 8408 }   -- seen on Forever
local TRACKED, LOCAL = {}, {}
for _, name in ipairs(ns.CAST_SPELLS) do TRACKED[name] = name end

local BLIZZ_BARS = { "ActionButton", "MultiBarBottomLeftButton", "MultiBarBottomRightButton",
    "MultiBarRightButton", "MultiBarLeftButton", "MultiBar5Button", "MultiBar6Button", "MultiBar7Button" }

ns.CAST_ANCHORS = { "TOPLEFT", "TOP", "CENTER", "BOTTOM", "BOTTOMRIGHT" }
ns.CAST_ANCHOR_NAMES = { TOPLEFT = "Top left", TOP = "Top", CENTER = "Center", BOTTOM = "Bottom", BOTTOMRIGHT = "Bottom right" }
local OFFSET = { TOPLEFT = { 2, -2 }, TOP = { 0, -2 }, CENTER = { 0, 0 }, BOTTOM = { 0, 2 }, BOTTOMRIGHT = { -2, 2 } }
ns.CAST_OFFSET = OFFSET

-- Where the count sits on a button or icon: the chosen spot, nudged by the
-- X / Y offsets (1.1, Seb: so it can clear cooldown numbers, e.g. above
-- the icon). Action buttons, the icon bar and the settings preview all use it.
function ns.CastCountPoint()
    local c = ns.db.casts
    local a = OFFSET[c.anchor] and c.anchor or "CENTER"
    local off = OFFSET[a]
    return a, off[1] + (c.countX or 0), off[2] + (c.countY or 0)
end

local runtimes = {}   -- spellID -> { id, name, icon, rank, cost, curve } or false (not ours)
local maxMana         -- last readable max mana
local dirty = false   -- runtimes need a rebuild once combat ends
local overlays = {}   -- action button -> { frame, text, id }
local barEntries = {} -- icon bar: list of runtimes, in order
local seenOnBars = {} -- spellIDs found on action buttons in the last scan
local debugCasts = false
local fighting = false   -- between PLAYER_REGEN_DISABLED and _ENABLED

---------------------------------------------------------------------------
-- Spell info (hidden answers give nil)
---------------------------------------------------------------------------

local function SpellInfo(idOrName)
    if C_Spell and C_Spell.GetSpellInfo then
        local info = ns.Ask(C_Spell.GetSpellInfo, idOrName)
        if type(info) == "table" and type(info.name) == "string" and not ns.IsHidden(info.spellID) then
            return info.name, info.iconID, info.spellID
        end
        return nil
    end
    if GetSpellInfo then
        local ok, name, _, icon, _, _, _, id = pcall(GetSpellInfo, idOrName)
        if ok and type(name) == "string" then return name, icon, id end
    end
end

local function RankOf(id)
    local get = C_Spell and C_Spell.GetSpellSubtext or GetSpellSubtext
    local sub = ns.Ask(get, id)
    return type(sub) == "string" and tonumber(sub:match("(%d+)")) or nil
end

local function ManaCost(id)
    local get = C_Spell and C_Spell.GetSpellPowerCost or GetSpellPowerCost
    local costs = ns.Ask(get, id)
    if type(costs) ~= "table" then return nil end
    for _, c in ipairs(costs) do
        if type(c) == "table" and not ns.IsHidden(c.type) and not ns.IsHidden(c.cost)
            and c.type == MANA and type(c.cost) == "number" and c.cost > 0 then
            return c.cost
        end
    end
end

local function MaxMana()
    local m = ns.Ask(UnitPowerMax, "player", MANA)
    if type(m) == "number" and m > 0 then maxMana = m end
    return maxMana
end

---------------------------------------------------------------------------
-- Curves
---------------------------------------------------------------------------

local function CurveAPI()
    return C_CurveUtil and C_CurveUtil.CreateCurve and UnitPowerPercent and Enum and Enum.LuaCurveType
end

-- x = mana as a fraction of max, y = casts. One step per cast's worth.
local function BuildCurve(cost, max)
    if not CurveAPI() then return nil end
    local ok, curve = pcall(function()
        local c = C_CurveUtil.CreateCurve()
        c:SetType(Enum.LuaCurveType.Step)
        c:AddPoint(0, 0)
        for i = 1, math.min(math.floor(max / cost), MAX_STEPS) do c:AddPoint(i * cost / max, i) end
        return c
    end)
    return ok and curve or nil
end

-- 1 while the spell's cost is more than your mana, else 0: drives the red
-- "no casts left" fill on the icon bar, again without reading the mana.
local function BuildZeroCurve(cost, max)
    if not CurveAPI() then return nil end
    local ok, curve = pcall(function()
        local c = C_CurveUtil.CreateCurve()
        c:SetType(Enum.LuaCurveType.Step)
        c:AddPoint(0, 1)
        -- cost above max mana: never castable, so it stays 1 even when full
        if cost <= max then c:AddPoint(cost / max, 0) end
        return c
    end)
    return ok and curve or nil
end

-- Count colors: white at 3+ casts, yellow at 2, red at 1 and 0. In combat
-- the count is hidden, so two more step curves give the green and blue
-- parts of that color straight from the mana (red is always 1), and the
-- hidden results go to SetTextColor unread. If the game refuses hidden
-- colors, the count stays white in combat.
local YELLOW, RED = { 1, 0.82, 0 }, { 1, 0.25, 0.25 }
local countColorHow   -- what happened in combat, for /mpt castdebug

local function BuildColorCurves(cost, max)
    if not CurveAPI() then return nil end
    local ok, g, b = pcall(function()
        local function make(atLow, at2, at3)
            local c = C_CurveUtil.CreateCurve()
            c:SetType(Enum.LuaCurveType.Step)
            c:AddPoint(0, atLow)
            if 2 * cost <= max then c:AddPoint(2 * cost / max, at2) end
            if 3 * cost <= max then c:AddPoint(3 * cost / max, at3) end
            return c
        end
        return make(RED[2], YELLOW[2], 1), make(RED[3], YELLOW[3], 1)
    end)
    if ok then return g, b end
end

local function CountColor(n)
    if n >= 3 then return 1, 1, 1 end
    local c = n == 2 and YELLOW or RED
    return c[1], c[2], c[3]
end
ns.CastCountColor = CountColor   -- the settings preview colors its sample counts the same way

-- Runtime for a spell rank we track, built on first use. nil for spells we
-- don't track or can't read yet (tried again next scan).
local function Runtime(id)
    if type(id) ~= "number" then return nil end
    local rt = runtimes[id]
    if rt == nil then
        local name, icon = SpellInfo(id)
        if not name then return nil end
        local key = TRACKED[name]
        if not key then runtimes[id] = false return nil end
        local cost, max = ManaCost(id), MaxMana()
        if not (cost and max) then return nil end
        rt = { id = id, name = key, icon = icon, rank = RankOf(id), cost = cost,
               curve = BuildCurve(cost, max), zero = BuildZeroCurve(cost, max) }
        rt.gCurve, rt.bCurve = BuildColorCurves(cost, max)
        runtimes[id] = rt
    end
    if rt and ns.db.casts.spells[rt.name] then return rt end
end

-- Colors a count: from the number when it's readable, else from the
-- color curves (hidden values passed on, never read).
local function ColorCount(fs, rt, n)
    if not ns.db.casts.lowColors then fs:SetTextColor(1, 1, 1) return end
    if type(n) == "number" and not ns.IsHidden(n) then
        fs:SetTextColor(CountColor(math.floor(n + 0.5)))
        return
    end
    if rt.gCurve and rt.bCurve then
        local okG, g = pcall(UnitPowerPercent, "player", MANA, false, rt.gCurve)
        local okB, b = pcall(UnitPowerPercent, "player", MANA, false, rt.bCurve)
        if okG and okB and g ~= nil and b ~= nil and pcall(fs.SetTextColor, fs, 1, g, b) then
            countColorHow = "works"
            return
        end
    end
    countColorHow = "not possible here (count stays white in combat)"
    fs:SetTextColor(1, 1, 1)
end

-- Shows a runtime's casts left in a FontString.
local function ShowCount(fs, rt)
    if rt.curve then
        local ok, v = pcall(UnitPowerPercent, "player", MANA, false, rt.curve)
        if ok and v ~= nil then
            fs:SetFormattedText("%.0f", v)   -- v may be hidden: display only
            ColorCount(fs, rt, v)
            return
        end
    end
    -- No curve API: plain math works whenever mana is readable.
    local mana = ns.Ask(UnitPower, "player", MANA)
    if type(mana) == "number" then
        local n = math.floor(mana / rt.cost)
        fs:SetText(tostring(n))
        ColorCount(fs, rt, n)
    else
        fs:SetText("")
    end
end

-- Red fill over an icon when no casts are left (the bar's value is 0 or 1).
local function ShowZero(bar, rt)
    if not ns.db.casts.redZero then bar:SetValue(0) return end
    if rt.zero then
        local ok, v = pcall(UnitPowerPercent, "player", MANA, false, rt.zero)
        if ok and v ~= nil and pcall(bar.SetValue, bar, v) then return end   -- v may be hidden
    end
    local mana = ns.Ask(UnitPower, "player", MANA)
    bar:SetValue((type(mana) == "number" and mana < rt.cost) and 1 or 0)
end

-- Cooldown start and duration (possibly hidden: only passed on, never read).
local function SpellCooldown(id)
    if C_Spell and C_Spell.GetSpellCooldown then
        local ok, info = pcall(C_Spell.GetSpellCooldown, id)
        if ok and type(info) == "table" then return info.startTime, info.duration end
    elseif GetSpellCooldown then
        local ok, start, dur = pcall(GetSpellCooldown, id)
        if ok then return start, dur end
    end
end

---------------------------------------------------------------------------
-- Action buttons
---------------------------------------------------------------------------

-- Every LibActionButton copy that's loaded: Bartender4 uses
-- "LibActionButton-1.0", ElvUI its own "LibActionButton-1.0-ElvUI" (checked
-- in ElvUI's source). Any library named LibActionButton-1.0... counts.
local LAB_PREFIX = "LibActionButton-1.0"
local function ActionButtonLibs()
    local found = {}
    if not LibStub then return found end
    local ok = pcall(function()
        for name, lib in LibStub:IterateLibraries() do
            if type(name) == "string" and name:sub(1, #LAB_PREFIX) == LAB_PREFIX and type(lib) == "table" then
                found[lib] = name
            end
        end
    end)
    if not ok or next(found) == nil then   -- no IterateLibraries: ask for the two known names
        for _, name in ipairs({ LAB_PREFIX, LAB_PREFIX .. "-ElvUI" }) do
            local ok2, lib = pcall(LibStub, name, true)
            if ok2 and type(lib) == "table" then found[lib] = name end
        end
    end
    return found
end

-- Each library's button updates (paging, drag and drop) trigger a scan.
-- Checked on every scan, so a UI that loads late is picked up too.
local OnLabUpdate        -- set below, once the scan queue exists
local watched = {}
local function WatchLibs(libs)
    if not OnLabUpdate then return end
    for lib in pairs(libs) do
        -- Only marked once registering worked, so a failed try is retried
        -- on the next scan.
        if not watched[lib] and lib.RegisterCallback then
            if pcall(lib.RegisterCallback, ns, "OnButtonUpdate", OnLabUpdate) then watched[lib] = true end
        end
    end
end

local function AllButtons()
    local list, seen = {}, {}
    local function add(b) if b and not seen[b] then seen[b] = true; list[#list + 1] = b end end
    local libs = ActionButtonLibs()
    WatchLibs(libs)
    for lab in pairs(libs) do
        if lab.GetAllButtons then
            local ok2, set = pcall(lab.GetAllButtons, lab)
            if ok2 and type(set) == "table" then for b in pairs(set) do add(b) end end
        end
    end
    -- Blizzard buttons only while shown: bars hidden by Bartender (or turned
    -- off) never get their real action slot and all report bar 1's spells.
    for _, prefix in ipairs(BLIZZ_BARS) do
        for i = 1, 12 do
            local b = _G[prefix .. i]
            if b and b.IsVisible and b:IsVisible() then add(b) end
        end
    end
    return list
end

-- The action bar slot behind a button, or nil.
local function ButtonSlot(b)
    local slot
    if b._state_type ~= nil then
        if b._state_type ~= "action" then return nil end   -- LAB spell/item buttons hold no slot
        slot = b._state_action
    elseif b.CalculateAction then
        local ok, s = pcall(b.CalculateAction, b)   -- how Blizzard's own buttons find their slot
        if ok then slot = s end
    end
    slot = slot or b.action
    if type(slot) == "number" and not ns.IsHidden(slot) then return slot end
end

local function Usable(id) return type(id) == "number" and not ns.IsHidden(id) and id or nil end

-- The spell (rank) a button casts right now, and whether it's a macro. A
-- macro's spell can change with [combat], modifiers or target, so macro
-- buttons get re-read while you play.
local function ButtonSpell(b)
    local slot, kind, value = ButtonSlot(b)
    if slot and GetActionInfo then
        local ok, k, v = pcall(GetActionInfo, slot)
        if ok and not ns.IsHidden(k) then kind, value = k, v end
    end
    local isMacro = kind == "macro"
    if b.GetSpellId then
        local ok, id = pcall(b.GetSpellId, b)
        if ok and Usable(id) then return id, isMacro end
    end
    if kind == "spell" then return Usable(value), false end
    if isMacro and GetMacroSpell and Usable(value) then
        return Usable(ns.Ask(GetMacroSpell, value)), true
    end
    return nil, isMacro
end

local function StyleOverlay(o)
    local c = ns.db.casts
    local a, x, y = ns.CastCountPoint()
    o.text:ClearAllPoints()
    o.text:SetPoint(a, o.frame, a, x, y)
    ns.SetFontSafe(o.text, ns.FontFile(c.font), c.size, "OUTLINE")
end

-- Our text layer on a button. Made out of combat only, and never shown or
-- hidden afterwards (it sits on secure action buttons): an unused overlay
-- just has no text.
local function Overlay(b)
    local o = overlays[b]
    if o or InCombatLockdown() then return o end
    local f = CreateFrame("Frame", nil, b)
    f:SetAllPoints(b)
    f:SetFrameLevel((b:GetFrameLevel() or 1) + 5)
    local t = f:CreateFontString(nil, "OVERLAY")
    t:SetTextColor(1, 1, 1)
    o = { frame = f, text = t }
    overlays[b] = o
    StyleOverlay(o)
    return o
end

---------------------------------------------------------------------------
-- Icon bar
---------------------------------------------------------------------------

local bar = CreateFrame("Frame", "MagePullTrackerCastBar", UIParent)
bar:SetSize(40, 40)
bar:SetFrameStrata("MEDIUM")
bar:Hide()
local icons = {}

local function Icon(i)
    local f = icons[i]
    if f then return f end
    f = CreateFrame("Frame", nil, bar)
    f.edge = f:CreateTexture(nil, "BACKGROUND")
    f.edge:SetPoint("TOPLEFT", -1, 1)
    f.edge:SetPoint("BOTTOMRIGHT", 1, -1)
    f.edge:SetColorTexture(0, 0, 0, 0.9)
    f.tex = f:CreateTexture(nil, "ARTWORK")
    f.tex:SetAllPoints()
    f.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    -- red "no casts left" fill, then the cooldown swipe, then the text on top
    f.zero = CreateFrame("StatusBar", nil, f)
    f.zero:SetAllPoints()
    f.zero:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
    f.zero:SetStatusBarColor(0.95, 0.1, 0.1, 0.5)
    f.zero:SetMinMaxValues(0, 1)
    f.zero:SetValue(0)
    f.cd = CreateFrame("Cooldown", nil, f, "CooldownFrameTemplate")
    f.cd:SetAllPoints()
    pcall(f.cd.SetHideCountdownNumbers, f.cd, true)   -- our count sits there
    f.cd.noCooldownCount = true   -- the same for OmniCC (its opt-out flag; OmniCC on Forever unverified)
    local top = CreateFrame("Frame", nil, f)
    top:SetAllPoints()
    top:SetFrameLevel((f:GetFrameLevel() or 1) + 4)
    f.count = top:CreateFontString(nil, "OVERLAY")
    f.rank = top:CreateFontString(nil, "OVERLAY")
    f.rank:SetPoint("TOPLEFT", 2, -2)
    f.rank:SetTextColor(1, 0.82, 0)
    icons[i] = f
    return f
end

-- Highest rank of each tracked spell you know, then (if wanted) the lower
-- ranks that sit on your bars.
local function BuildBarEntries()
    wipe(barEntries)
    local c = ns.db.casts
    for _, name in ipairs(ns.CAST_SPELLS) do
        if c.spells[name] then
            local _, _, topID = SpellInfo(LOCAL[name] or name)
            local top = Runtime(topID)
            local list = {}
            if top then list[1] = top end
            if c.lowRanks then
                for id in pairs(seenOnBars) do
                    local rt = Runtime(id)
                    if rt and rt.name == name and rt ~= top then list[#list + 1] = rt end
                end
            end
            table.sort(list, function(x, y) return (x.cost or 0) > (y.cost or 0) end)
            for _, rt in ipairs(list) do barEntries[#barEntries + 1] = rt end
        end
    end
end

local function LayoutBar()
    local c = ns.db.casts
    -- unlocked: always shown, so it can be moved
    local show = c.bar and (#barEntries > 0 or not ns.db.locked)
        and (not c.barCombatOnly or fighting or not ns.db.locked)
    if not show then bar:Hide() return end
    local size, gap, perRow = c.iconSize, 4, math.max(1, c.perRow)
    for i, rt in ipairs(barEntries) do
        local f = Icon(i)
        f:SetSize(size, size)
        f:ClearAllPoints()
        local col, row = (i - 1) % perRow, math.floor((i - 1) / perRow)
        f:SetPoint("TOPLEFT", bar, "TOPLEFT", col * (size + gap), -row * (size + gap))
        f.tex:SetTexture(rt.icon)
        -- the count uses the same position and size as on the action buttons
        local a, x, y = ns.CastCountPoint()
        f.count:ClearAllPoints()
        f.count:SetPoint(a, f, a, x, y)
        ns.SetFontSafe(f.count, ns.FontFile(c.font), c.size, "OUTLINE")
        ns.SetFontSafe(f.rank, ns.FontFile(c.font), math.max(8, math.floor(size * 0.28)), "OUTLINE")
        -- a rank label only when the bar holds more than one rank of the spell
        local twin = false
        for _, other in ipairs(barEntries) do if other ~= rt and other.name == rt.name then twin = true end end
        f.rank:SetText(twin and rt.rank and ("R" .. rt.rank) or "")
        f.rt = rt
        f:Show()
    end
    for i = #barEntries + 1, #icons do icons[i]:Hide(); icons[i].rt = nil end
    local n = math.max(#barEntries, 1)
    local cols, rows = math.min(n, perRow), math.ceil(n / perRow)
    bar:SetSize(cols * size + (cols - 1) * gap, rows * size + (rows - 1) * gap)
    bar:Show()
end

---------------------------------------------------------------------------
-- Updating
---------------------------------------------------------------------------

-- Macro buttons: follow the spell the macro would cast right now.
local function RefreshMacros()
    for b, o in pairs(overlays) do
        if o.macro then
            local id = ButtonSpell(b)
            local newId = Runtime(id) and id or nil
            if newId ~= o.id then
                o.id = newId
                if not newId then o.text:SetText("") end
                if debugCasts then
                    local r = newId and runtimes[newId]
                    ns.Print(("%s macro now casts %s"):format(b.GetName and b:GetName() or "?",
                        r and (r.name .. (r.rank and (" rank " .. r.rank) or "")) or "nothing we track"))
                end
            end
        end
    end
end

local function UpdateCounts()
    if ns.db and ns.db.casts.buttons then RefreshMacros() end
    for _, o in pairs(overlays) do
        if o.id then
            local rt = Runtime(o.id)
            if rt then ShowCount(o.text, rt) else o.text:SetText("") end
        end
    end
    if bar:IsShown() then
        for _, f in ipairs(icons) do
            if f.rt and f:IsShown() then
                ShowCount(f.count, f.rt)
                ShowZero(f.zero, f.rt)
            end
        end
    end
end
ns.UpdateCastCounts = UpdateCounts

---------------------------------------------------------------------------
-- Cooldown swipes on the icon bar. Out of combat the game gives start and
-- duration; in combat both are hidden and SetCooldown won't take them. So:
--  1. readable: show them, and remember the lengths for this character
--     (the GCD, and each tracked spell's own cooldown);
--  2. hidden: the game's duration objects, if this client has them
--     (C_Spell.GetSpellCooldownDuration + SetCooldownFromDurationObject;
--     seen working on Forever: castdebug in combat said "swipe: duration
--     object", Seb's check 13; still only used when both exist);
--  3. otherwise our own timers: casting a tracked spell starts the GCD and
--     that spell's cooldown, with the lengths learned in step 1.
---------------------------------------------------------------------------

local GCD_LONGEST = 2      -- a readable cooldown this short is the GCD
local GCD_DEFAULT = 1.5    -- used until a GCD has been seen
local gcdStart             -- GetTime() when our last GCD began
local castAt = {}          -- tracked spell -> GetTime() of its last cast
local castStarted = {}     -- castGUID -> true for casts with a cast time
local swipeHow             -- how the first icon's swipe was shown (castdebug)
local swipeFightHow        -- the same, the last time it happened in combat

local function Readable(v) return type(v) == "number" and not ns.IsHidden(v) end

local function Learned()
    local cdb = MagePullTrackerCharDB
    if type(cdb) ~= "table" then return nil end
    cdb.cooldowns = cdb.cooldowns or {}
    return cdb.cooldowns
end

local function Learn(name, dur)
    local l = Learned()
    if not l or dur <= 0 then return end
    if dur <= GCD_LONGEST then l.gcd = dur else l[name] = dur end
end

-- Our own timer for a spell: its cooldown or the GCD, whichever ends later.
local function OwnCooldown(name)
    local l = Learned() or {}
    local now = GetTime()
    local bestS, bestD
    local at, len = castAt[name], l[name]
    if at and len and now < at + len then bestS, bestD = at, len end
    local g = l.gcd or GCD_DEFAULT
    if gcdStart and now < gcdStart + g and (not bestS or gcdStart + g > bestS + bestD) then
        bestS, bestD = gcdStart, g
    end
    return bestS, bestD
end

local function ShowCooldown(f)
    local cd, rt = f.cd, f.rt
    if not ns.db.casts.cooldowns then pcall(cd.Clear, cd) return "off" end
    local start, dur = SpellCooldown(rt.id)
    if Readable(start) and Readable(dur) then
        if dur > 0 then Learn(rt.name, dur) end
        if pcall(cd.SetCooldown, cd, start, dur) then return "game values" end
    end
    if C_Spell and C_Spell.GetSpellCooldownDuration and cd.SetCooldownFromDurationObject then
        local ok, d = pcall(C_Spell.GetSpellCooldownDuration, rt.id)
        if ok and d ~= nil and pcall(cd.SetCooldownFromDurationObject, cd, d) then return "duration object" end
    end
    local s, d = OwnCooldown(rt.name)
    if s and pcall(cd.SetCooldown, cd, s, d) then return "own timer" end
    pcall(cd.Clear, cd)
    return "none running"
end

local function UpdateCooldowns()
    for i, f in ipairs(icons) do
        if f.rt and f:IsShown() then
            local how = ShowCooldown(f)
            if i == 1 then
                swipeHow = how
                if fighting then swipeFightHow = how end
            end
        end
    end
end

-- A tracked spell's cast starts our GCD (at the start of a cast-time
-- spell, else when it goes off) and, when it goes off, its own cooldown.
-- Other spells (a wand's Shoot, say) don't touch the timers.
local function OnCast(guid, spellID, started)
    if not Readable(spellID) then return end
    local name = SpellInfo(spellID)
    local key = name and TRACKED[name]
    if not key then return end
    local now = GetTime()
    local guidOk = guid ~= nil and not ns.IsHidden(guid)
    if started then
        gcdStart = now
        if guidOk then castStarted[guid] = true end
    else
        if not (guidOk and castStarted[guid]) then gcdStart = now end
        if guidOk then castStarted[guid] = nil end
        castAt[key] = now
    end
    if bar:IsShown() then UpdateCooldowns() end
end

local function Scan()
    if not ns.db then return end
    wipe(seenOnBars)
    for _, o in pairs(overlays) do o.id = nil; o.macro = nil; o.text:SetText("") end
    local found = 0
    for _, b in ipairs(AllButtons()) do
        local id, isMacro = ButtonSpell(b)
        local rt = Runtime(id)
        if rt then seenOnBars[id] = true end
        -- macros get an overlay even when they cast something else right now
        if ns.db.casts.buttons and (rt or isMacro) then
            local o = Overlay(b)
            if o then
                o.id, o.macro = rt and id or nil, isMacro
                if rt then found = found + 1 end
            end
        end
        if debugCasts and id then
            local name = b.GetName and b:GetName() or "?"
            local r = runtimes[id]
            if r then
                ns.Print(("%s: %s%s%s, cost %s, %s"):format(name, isMacro and "macro, " or "", r.name, r.rank and (" rank " .. r.rank) or "",
                    tostring(r.cost), r.curve and "curve ok" or "no curve (plain math)"))
            end
        end
    end
    BuildBarEntries()
    LayoutBar()
    UpdateCounts()
    UpdateCooldowns()
    if debugCasts then
        for i, rt in ipairs(barEntries) do
            ns.Print(("bar %d: %s%s (spell %d), cost %s"):format(i, rt.name, rt.rank and (" rank " .. rt.rank) or "", rt.id, tostring(rt.cost)))
        end
        local first = barEntries[1]
        if first then
            local start, dur = SpellCooldown(first.id)
            local l = Learned() or {}
            local lens = {}
            for k, v in pairs(l) do if k ~= "gcd" then lens[#lens + 1] = ("%s %.0fs"):format(k, v) end end
            table.sort(lens)
            ns.Print(("count colors: %s; in combat: %s"):format(ns.db.casts.lowColors and "on" or "off",
                countColorHow or "not tried yet (run this in combat)"))
            ns.Print(("cooldown info for %s: %s; swipe: %s; in combat: %s; GCD %.2fs%s%s"):format(first.name,
                start == nil and "none" or ((ns.IsHidden(start) or ns.IsHidden(dur)) and "hidden" or "readable"),
                swipeHow or "not shown yet", swipeFightHow or "not seen yet (pull something)",
                l.gcd or GCD_DEFAULT, l.gcd and "" or " (default)",
                #lens > 0 and ("; learned " .. table.concat(lens, ", ")) or ""))
        end
        ns.Print(("scan: %d buttons with counts, %d icons on the bar, curve API %s, max mana %s")
            :format(found, #barEntries, CurveAPI() and "yes" or "NO", tostring(maxMana)))
    end
end

-- Many events can fire at once (bar paging, learning spells): scan once.
local scanQueued = false
local function QueueScan(delay)
    if scanQueued then return end
    scanQueued = true
    C_Timer.After(delay or 0.2, function() scanQueued = false; ns.Timed("action bar scan", Scan) end)
end

-- Max mana or spells changed: rebuild every curve (after combat if needed).
local function Invalidate()
    if InCombatLockdown() then dirty = true return end
    dirty = false
    wipe(runtimes)
    QueueScan()
end

function ns.RefreshCasts()
    if not ns.db then return end
    for _, o in pairs(overlays) do StyleOverlay(o) end
    Scan()
end

-- Mana events cover most changes; this tick is a safety net (regen, buffs).
local driver = CreateFrame("Frame")
driver:SetScript("OnUpdate", function(self, elapsed)
    self.wait = (self.wait or 0) - elapsed
    if self.wait > 0 then return end
    self.wait = TICK
    if ns.db and (next(overlays) or bar:IsShown()) then UpdateCounts() end
end)

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

ns.OnReady(function()
    for eng, id in pairs(CAST_IDS) do
        local name = SpellInfo(id)
        if type(name) == "string" then
            TRACKED[name] = eng
            LOCAL[eng] = name
        end
    end
    wipe(runtimes)
    ns.MakeMovable(bar, function() return ns.db.casts.point end, function() LayoutBar(); UpdateCounts(); UpdateCooldowns() end)
    OnLabUpdate = function() QueueScan() end
    WatchLibs(ActionButtonLibs())
end)

ns.On("PLAYER_ENTERING_WORLD", function() if ns.isMage then QueueScan(1) end end)
for _, e in ipairs({ "ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_PAGE_CHANGED", "UPDATE_BONUS_ACTIONBAR" }) do
    ns.On(e, function() if ns.isMage then QueueScan() end end)
end
-- New ranks, and talents that change mana costs (Frost Channeling and co.)
for _, e in ipairs({ "SPELLS_CHANGED", "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE" }) do
    ns.On(e, function() if ns.isMage then Invalidate() end end)
end
ns.On("UNIT_MAXPOWER", function(unit) if ns.isMage and unit == "player" then Invalidate() end end, "player")
ns.On("UNIT_POWER_UPDATE", function(unit) if ns.isMage and unit == "player" then UpdateCounts() end end, "player")
-- [combat], modifier and target conditions in macros
local function MacroCheck()
    if not ns.isMage then return end
    UpdateCounts()
    C_Timer.After(0.1, UpdateCounts)   -- in case the game settles the macro a moment later
end
ns.On("PLAYER_REGEN_DISABLED", MacroCheck)
ns.On("PLAYER_REGEN_DISABLED", function()
    fighting = true
    if ns.db and ns.db.casts.barCombatOnly then LayoutBar(); UpdateCounts() end
end)
ns.On("PLAYER_REGEN_ENABLED", function()
    fighting = false
    wipe(castStarted)   -- casts that never finished
    if ns.db and ns.db.casts.barCombatOnly then LayoutBar() end
end)
ns.On("MODIFIER_STATE_CHANGED", MacroCheck)
for _, e in ipairs({ "SPELL_UPDATE_COOLDOWN", "ACTIONBAR_UPDATE_COOLDOWN" }) do
    ns.On(e, function() if ns.isMage and bar:IsShown() then UpdateCooldowns() end end)
end
ns.On("PLAYER_TARGET_CHANGED", MacroCheck)
ns.On("UNIT_SPELLCAST_START", function(unit, guid, id)
    if ns.isMage and unit == "player" then OnCast(guid, id, true) end
end, "player")
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(unit, guid, id)
    if ns.isMage and unit == "player" then OnCast(guid, id, false) end
end, "player")
ns.On("PLAYER_REGEN_ENABLED", function()
    if not ns.isMage then return end
    if dirty then Invalidate() else QueueScan() end   -- also picks up buttons met in combat
end)

ns.commands.castdebug = function()
    debugCasts = not debugCasts
    ns.Print("casts debug " .. (debugCasts and "on: scanning your bars now." or "off."))
    if debugCasts then
        local names = {}
        for _, name in pairs(ActionButtonLibs()) do names[#names + 1] = name end
        table.sort(names)
        ns.Print("action button libraries: " .. (#names > 0 and table.concat(names, ", ") or "none (Blizzard bars only)"))
        Scan()
    end
end
