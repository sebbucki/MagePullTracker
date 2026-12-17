-- Mage Pull Tracker | distance to the selected enemy
-- Written for MPT from Seb's merge kit (1.1.0-test15-range1), trimmed in
-- 1.1.0-test17: a band like "20-25 yd", tinted by range, above the hit
-- popup, beside the target's nameplate, or on its own movable spot.
-- test18 (Seb): green while the spell reaches, red past it; past 40 yd
-- it says "40+ yd" (no 100 yd test); Frostbolt is the default spell.
-- This listener consumes the scan clock only. No plate, combat link or
-- change to the pull's band totals is needed to measure a target.
local _, ns = ...
local R = {}
ns.TargetRange = R

local function Flag(api, ...)
    local value = ns.Ask(api, ...)
    if value == 1 or value == true then return true end
    if value == 0 or value == false then return false end
    return nil
end

-- Look at a few useful thresholds first. For example, beyond 15 but
-- inside 30 only needs the 20 and 25 tests to finish that interval.
-- Selected Classic item distances from LibRangeCheck-3.0 (LICENSE.txt).
local order = { 15, 30, 10, 5, 20, 25, 40, 35 }
local items = {
    [5]   = { 15826, 8149 },
    [10]  = { 10699, 17626, 9606 },
    [15]  = { 4559 },
    [20]  = { 10645, 4388, 1191 },
    [25]  = { 13289 },
    [30]  = { 17202, 5079, 835 },
    [35]  = { 18904, 1402, 1399 },
    [40]  = { 8348, 4945 },
}

-- Exclude cold items even if their range call would return false. Poll
-- only while a target needs data, with bounded requests and no timers.
local warm, requests = {}, {}
local nextLoad, delay = 0, 0.5
local function Prepare(now)
    if now < nextLoad then return end
    local cached = C_Item and C_Item.IsItemDataCachedByID
    local info = C_Item and C_Item.GetItemInfo or GetItemInfo
    local request = C_Item and C_Item.RequestLoadItemDataByID
    nextLoad = math.huge
    for _, group in pairs(items) do
        for _, id in ipairs(group) do
            if not warm[id] then
                if cached then
                    warm[id] = Flag(cached, id)
                elseif info then
                    warm[id] = ns.Ask(info, id) ~= nil
                else
                    warm[id] = true  -- older clients with only the range call
                end
                if not warm[id] then
                    nextLoad = now + delay
                    if request and (requests[id] or 0) < 3 then
                        requests[id] = (requests[id] or 0) + 1
                        ns.Ask(request, id)
                    end
                end
            end
        end
    end
    delay = math.min(delay * 2, 15)
end

local function ItemTest(yards)
    local query = C_Item and C_Item.IsItemInRange or IsItemInRange
    for _, id in ipairs(items[yards]) do
        if warm[id] then
            local passes = Flag(query, id, "target")
            if passes ~= nil then return passes end
        end
    end
    return nil
end

-- When no 10 yd item answers (cold item data), CheckInteractDistance
-- index 3 stands in. LibRangeCheck-3.0 has it at 8 yd; our own notes
-- and the pack counter use 10 yd. Unchecked on Forever, so only what's
-- true either way is used: a yes means within 10, a no means past 8.
-- (The kit also used index 4 at 28 yd and race adjustments; test17
-- leaves them out.)
local function Near(lo, hi)
    local near = Flag(CheckInteractDistance, "target", 3)
    if near == true and hi > 10 then return lo, 10 end
    if near == false and lo < 8 then return 8, hi end
    return lo, hi
end

-- Spell IDs locate the localized names. Querying by that name lets the
-- spellbook resolve the current rank, including talents when available
-- (Seb's Frostbolt reads 36 yd with Arctic Reach).
local spellIDs = { frost = 116, fire = 133, arcane = 5143 }
local priority = { "frost", "fire", "arcane" }
local spells, lastCast = {}, nil

local function Details(key)
    local data = ns.Ask(C_Spell and C_Spell.GetSpellInfo, key)
    if type(data) == "table" then
        local name, reach = data.name, data.maxRange
        if not ns.IsHidden(name) and type(name) == "string" then
            if ns.IsHidden(reach) then reach = nil end
            return name, reach
        end
    elseif GetSpellInfo then
        local ok, name, _, _, _, _, reach = pcall(GetSpellInfo, key)
        if ok and not ns.IsHidden(name) and type(name) == "string" then
            if ns.IsHidden(reach) then reach = nil end
            return name, reach
        end
    end
end

local function LoadSpells()
    wipe(spells)
    local learned = IsPlayerSpell or (C_SpellBook and C_SpellBook.IsSpellKnown) or IsSpellKnown
    for key, id in pairs(spellIDs) do
        if Flag(learned, id) ~= false then
            local name, base = Details(id)
            if name then
                local _, max = Details(name)
                local reach = max or base
                if type(reach) ~= "number" or reach <= 10 or reach > 100 then reach = nil end
                spells[key] = { name = name, reach = reach }
            end
        end
    end
end

local function Remember(unit, _, spellID)
    if not ns.db.targetRange.enabled or unit ~= "player" then return end
    if ns.IsHidden(spellID) or type(spellID) ~= "number" then return end
    local name = Details(spellID)
    for key, spell in pairs(spells) do
        if spell.name == name then lastCast = key return end
    end
end

-- The chosen spell (Frostbolt by default since test18), or "auto": the
-- last of them cast. One you don't know falls back to the first you do.
local function SelectedSpell()
    local choice = ns.db.targetRange.spell
    if choice ~= "auto" and spells[choice] then return spells[choice] end
    if choice == "auto" and spells[lastCast] then return spells[lastCast] end
    for _, key in ipairs(priority) do
        if spells[key] then return spells[key] end
    end
end

-- Maintain a lower bound from definite misses and an upper bound from
-- definite hits. A missing reading never advances either bound. A spell
-- can split a band but cannot reverse it.
local function Narrow(lo, hi, yards, pass)
    if pass == true then return lo, yards end
    if pass == false then return yards, hi end
    return lo, hi
end

local function Measure(now)
    Prepare(now)
    local lo, hi = 0, math.huge
    local ten
    for _, yards in ipairs(order) do
        if lo < yards and yards < hi then
            local pass = ItemTest(yards)
            if yards == 10 then ten = pass end
            lo, hi = Narrow(lo, hi, yards, pass)
        end
    end
    if ten == nil and lo < 10 and 10 < hi then lo, hi = Near(lo, hi) end
    local spell = SelectedSpell()
    local check = C_Spell and C_Spell.IsSpellInRange or IsSpellInRange
    local passes, reach
    if spell then
        passes = Flag(check, spell.name, "target")
        reach = spell.reach
        if reach and lo < reach and reach < hi then
            lo, hi = Narrow(lo, hi, reach, passes)
        end
    end
    return lo, hi, passes, reach
end

local function Round(n) return math.floor(n + 0.5) end

-- Past 40 yd it's always "40+ yd", even when a spell reaches further
-- (1.1.2, Astra's T2: a 41 yd spell read "40-41" and "41+").
function R.Text(lo, hi)
    if lo >= 40 then return "40+ yd" end
    local a = Round(lo)
    if hi == math.huge then return a .. "+ yd" end
    local b = Round(hi)
    if a == b then return "~" .. a .. " yd" end
    return a .. "-" .. b .. " yd"
end

-- Green while the spell reaches (or within 10 yd), red past it, white
-- when the game doesn't say. (test17 had orange near the spell's limit.)
local white = { 1, 1, 1 }
local function Tint(lo, hi, hit)
    if not ns.db.targetRange.color then return white end
    if hit == true or hi <= 10 then return ns.BAND_COLORS["in"] end
    if hit == false then return ns.BAND_COLORS.out end
    return white
end

-- Shared with the settings preview. The entire measurement, including
-- its unit, uses the same ordinary game font and a one-pixel shadow.
function R.Style(label)
    label:SetFont(STANDARD_TEXT_FONT, ns.db.targetRange.size, "")
    label:SetShadowColor(0, 0, 0, 1)
    label:SetShadowOffset(1, -1)
end

function R.Paint(label, lo, hi, hit)
    local text = R.Text(lo, hi)
    local color = Tint(lo, hi, hit)
    if label.mptText ~= text then
        label:SetText(text)
        label.mptText = text
    end
    if label.mptTint ~= color then
        label:SetTextColor(unpack(color))
        label.mptTint = color
    end
end

-- Where the text goes (targetRange.anchor): POPUP sits above the hit
-- popup and follows it when you move the popup; RIGHT, LEFT, TOP and
-- BOTTOM follow the target's nameplate and go back to the movable spot
-- when there's no plate; FREE is the movable spot (/mpt unlock).
local offset = {
    LEFT = { "RIGHT", -1, 0 }, RIGHT = { "LEFT", 1, 0 },
    TOP = { "BOTTOM", 0, 1 }, BOTTOM = { "TOP", 0, -1 },
}
ns.TARGET_ANCHOR_NAMES = { POPUP = "Above the hit popup", RIGHT = "Right of target's plate", LEFT = "Left of target's plate",
                           TOP = "Above target's plate", BOTTOM = "Below target's plate", FREE = "Movable spot" }

-- Above the hit popup: clear of its text at the top of its pop (1.35x).
local function PopupLift(gap) return math.floor(ns.db.hits.size * 0.68 + 0.5) + gap end

-- Returns false when the plate wouldn't take the text and it went to the
-- movable spot instead (1.1.2).
function R.Pin(label, plate, fallback, gap, popup)
    local side = ns.db.targetRange.anchor
    label:ClearAllPoints()
    if side == "POPUP" and popup then
        label:SetPoint("BOTTOM", popup, "CENTER", 0, PopupLift(gap))
        return true
    end
    local dir = offset[side]
    if plate and dir then
        local ok = pcall(label.SetPoint, label, dir[1], plate, side, dir[2] * gap, dir[3] * gap)
        if ok then return true end
        label:ClearAllPoints()
        label:SetPoint("CENTER", fallback, "CENTER", 0, 0)
        return false
    end
    label:SetPoint("CENTER", fallback, "CENTER", 0, 0)
    return true
end

local function HitPopup() return ns.hitPopup end

-- A plate that refused the text is tried again when combat ends, when the
-- target's plate changes, or after RETRY seconds; not on every scan
-- (1.1.2, Astra's T1: it stayed on the movable spot for good).
local RETRY = 2
local FELL_BACK = {}   -- attached: on the movable spot after a refusal
local handle, label, attached, refused, retryAt
local function Place()
    local opt = ns.db.targetRange
    local spot
    if opt.anchor == "POPUP" then
        spot = HitPopup()
    elseif ns.db.locked and offset[opt.anchor] then
        spot = ns.Ask(C_NamePlate and C_NamePlate.GetNamePlateForUnit, "target")
        if spot and spot.IsForbidden and Flag(spot.IsForbidden, spot) ~= false then spot = nil end
        if spot and spot.IsShown and Flag(spot.IsShown, spot) == false then spot = nil end
    end
    if attached == spot then return end
    if spot and spot == refused and GetTime() < (retryAt or 0) then return end
    local placed
    if opt.anchor == "POPUP" then placed = R.Pin(label, nil, handle, opt.gap, spot)
    else placed = R.Pin(label, spot, handle, opt.gap) end
    if placed then
        attached, refused = spot, nil
    else
        attached, refused, retryAt = FELL_BACK, spot, GetTime() + RETRY
    end
end

local function CanShow()
    if not Flag(UnitExists, "target") then return false end
    if not Flag(UnitCanAttack, "player", "target") then return false end
    local dead, why = ns.Ask(UnitIsDeadOrGhost or UnitIsDead, "target")
    if why ~= "ok" or dead == true or dead == 1 then return false end
    return true
end

local function Hide()
    if label:IsShown() then label:Hide() end
end

local function Tick()
    local opt = ns.db.targetRange
    if not opt.enabled or not ns.db.locked then return end
    if not CanShow() then Hide() return end
    local lo, hi, hit = Measure(GetTime())
    if lo == 0 and hi == math.huge then Hide() return end
    Place()
    R.Paint(label, lo, hi, hit)
    if not label:IsShown() then label:Show() end
end

-- A save from the kit's test build: its estimate, meters and combat-only
-- settings are gone (the readout is always a band in yards). A save from
-- before test18 had Auto as the spell: Frostbolt now (once; rev 2).
local function Upgrade(opt)
    opt.format, opt.units, opt.combat = nil, nil, nil
    if (opt.rev or 0) < 2 then
        if opt.spell == "auto" then opt.spell = "frost" end
        opt.rev = 2
    end
end

local function Refresh()
    local opt = ns.db.targetRange
    Upgrade(opt)
    Hide()
    attached, refused = false, nil
    if not opt.enabled then handle:Hide() return end
    handle:SetSize(math.max(86, opt.size * 6), opt.size + 8)
    -- the movable spot: its own position, and the plate positions' fallback
    if opt.anchor == "POPUP" then handle:Hide() else handle:Show() end
    R.Style(label)
    Place()
    if ns.db.locked then
        Tick()
    else
        if opt.anchor ~= "POPUP" then R.Pin(label, nil, handle, opt.gap) end
        attached = false
        R.Paint(label, 20, 25, true)
        label:Show()
    end
end

local function Reply(value)
    if value == nil then return "?" end
    return value and "yes" or "no"
end

ns.commands.range = function(arg)
    if arg ~= "debug" then ns.OpenSettings("range", 3) return end
    if not CanShow() then
        ns.Print("Select a living enemy.")
        return
    end
    local lo, hi, hit, reach = Measure(GetTime())
    local spell = SelectedSpell()
    local distance = lo == 0 and hi == math.huge and "unknown" or R.Text(lo, hi)
    ns.Print(("Target %s | %s (%s yd) %s"):format(distance, spell and spell.name or "No spell", reach or "?", Reply(hit)))
    local tests = {}
    for _, yards in ipairs({ 5, 10, 15, 20, 25, 30, 35, 40 }) do
        tests[#tests + 1] = yards .. "=" .. Reply(ItemTest(yards))
    end
    ns.Print("Item checks (yd)  " .. table.concat(tests, "  "))
    ns.Print(("Interact index 3 (8 to 10 yd): %s"):format(Reply(Flag(CheckInteractDistance, "target", 3))))
end

ns.OnReady(function()
    handle = CreateFrame("Frame", "MagePullTrackerTargetAnchor", UIParent)
    local layer = CreateFrame("Frame", "MagePullTrackerTargetRange", UIParent)
    layer:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    layer:SetSize(1, 1)
    layer:SetFrameStrata("MEDIUM")
    layer:EnableMouse(false)
    label = layer:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    layer.label = label
    LoadSpells()
    ns.MakeMovable(handle, function() return ns.db.targetRange.point end, Refresh)
    ns.On("PLAYER_TARGET_CHANGED", Tick)
    ns.On("PLAYER_ENTERING_WORLD", function()
        LoadSpells()
        Tick()
    end)
    ns.On("SPELLS_CHANGED", LoadSpells)
    ns.On("PLAYER_TALENT_UPDATE", LoadSpells)
    ns.On("PLAYER_REGEN_ENABLED", function() retryAt = 0 end)   -- try a refusing plate again
    ns.On("UNIT_SPELLCAST_SUCCEEDED", Remember, "player")
    ns.OnScan(Tick)
    Refresh()
end)
