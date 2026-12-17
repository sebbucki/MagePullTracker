-- Mage Pull Tracker: range engine (rewritten for 1.0.1).
--
-- Built from RANGE_REQUIREMENTS.md (approved by Seb 2026-11-27), not from
-- any earlier range code. The requirement numbers (R1..R15) below point at
-- that file. Every scan (10 per second) looks at the visible enemy
-- nameplates, decides which enemies count (R1-R7), puts each one in a band
-- (R8-R12) and hands the result to every listener of ns.OnScan(fn).
--
-- Bands: "in" (green), "mid" (orange, leeway), "out" (red), "unknown" (gray).
-- ns.scan = { in, mid, out, unknown, total, bands = { plateUnit -> band }, moving }

local _, ns = ...

local MAX_PLATES   = 40        -- R7: the game's nameplate limit
local SCAN_EVERY   = 0.1       -- R14
local SILENT_AFTER = 5         -- R15: seconds without any range answer
local RANGE_ITEM   = 4559      -- answers at 15 yd (verified in game)
local IDX_10, IDX_11 = 3, 2    -- CheckInteractDistance: 10 yd, 11 yd

local plates = {}
for i = 1, MAX_PLATES do plates[i] = "nameplate" .. i end
ns.PLATES = plates

---------------------------------------------------------------------------
-- Answers. Every game question comes back as one of three things:
-- true, false, or nil ("nothing": hidden, failed, no answer, or an answer
-- we don't understand). Some clients answer 1/0 instead of true/false;
-- 0 means no (in Lua 0 counts as true, so it's checked explicitly).
-- The second value says why it's nil (for /mpt debug).
---------------------------------------------------------------------------

local function Yes(fn, ...)
    local v, why = ns.Ask(fn, ...)
    if v == true or v == 1 then return true, "ok" end
    if v == false or v == 0 then return false, "ok" end
    if v == nil then return nil, why == "ok" and "none" or why end
    return nil, "odd"
end

---------------------------------------------------------------------------
-- Moving (R11): a movement event says so, or you're falling.
---------------------------------------------------------------------------

local movingByEvent = false
ns.On("PLAYER_STARTED_MOVING", function() movingByEvent = true end)
ns.On("PLAYER_STOPPED_MOVING", function() movingByEvent = false end)

local function IsMoving()
    return movingByEvent or Yes(IsFalling) == true
end

---------------------------------------------------------------------------
-- Which enemies count (R1-R6)
---------------------------------------------------------------------------

function ns.PlayerInCombat()
    if Yes(UnitAffectingCombat, "player") then return true end
    return Yes(InCombatLockdown) == true
end

local ACTORS = { "player", "pet" }   -- reused every scan, no new table per enemy

-- Is `who` (player or pet) linked to this enemy? Returns true, false, or
-- "hidden" when nothing linked it but one of the answers was hidden.
local function LinkedTo(unit, who)
    local hidden = false
    local threat, whyT = ns.Ask(UnitThreatSituation, who, unit)
    if threat ~= nil then return true end            -- on its threat list
    if whyT == "hidden" then hidden = true end
    local targets, whyU = Yes(UnitIsUnit, unit .. "target", who)
    if targets then return true end                  -- it's targeting `who`
    if whyU == "hidden" then hidden = true end
    return hidden and "hidden" or false
end

-- Returns counts (bool) and a short reason for /mpt debug.
local function Counts(unit)
    if Yes(UnitExists, unit) ~= true then return false, "no unit" end
    if Yes(UnitCanAttack, "player", unit) ~= true then return false, "can't attack" end
    if Yes(UnitIsDeadOrGhost, unit) == true then return false, "dead" end
    if Yes(UnitAffectingCombat, unit) ~= true then return false, "not in combat" end

    local anyHidden = false
    for _, who in ipairs(ACTORS) do
        if who == "player" or Yes(UnitExists, "pet") == true then
            local link = LinkedTo(unit, who)
            if link == true then return true, "fighting " .. (who == "player" and "you" or "your pet") end
            if link == "hidden" then anyHidden = true end
        end
    end
    if anyHidden then return true, "info hidden, counted anyway" end   -- R5
    return false, "fighting someone else"                              -- R6
end

-- Used by the hit counter too: does this enemy count right now?
function ns.FightingMe(unit)
    if not ns.PlayerInCombat() then return false end   -- R1
    return (Counts(unit))
end

---------------------------------------------------------------------------
-- Range bands (R8-R10 and the "doesn't answer" table)
---------------------------------------------------------------------------

-- y = yes, n = no, - = nothing
local function Code(v) return v == true and "y" or (v == false and "n" or "-") end

-- Standing still, or moving with leeway off: the 10 yd answer.
local STANDING = { y = "in", n = "out", ["-"] = "unknown" }

-- Moving with leeway on, keyed by 11 yd answer then 15 yd answer.
-- "--" isn't here on purpose: nothing from either means use STANDING.
local LEEWAY = {
    ["yy"] = "in",  ["yn"] = "in",  ["y-"] = "in",
    ["ny"] = "mid", ["nn"] = "out", ["n-"] = "unknown",
    ["-y"] = "mid", ["-n"] = "out",
}

-- Item range: C_Item when present, else the old global.
local function ItemInRange(unit)
    local api = C_Item and C_Item.IsItemInRange or IsItemInRange
    return Yes(api, RANGE_ITEM, unit)
end

-- Returns the band, and the three answers (for debug and R15).
local function Classify(unit, moving, leeway)
    local r10 = Yes(CheckInteractDistance, unit, IDX_10)
    if moving and leeway then
        local r11 = Yes(CheckInteractDistance, unit, IDX_11)
        local r15 = ItemInRange(unit)
        local band = LEEWAY[Code(r11) .. Code(r15)] or STANDING[Code(r10)]
        return band, r10, r11, r15
    end
    return STANDING[Code(r10)], r10, nil, nil
end
ns.ClassifyRange = Classify   -- for tests

---------------------------------------------------------------------------
-- Scan
---------------------------------------------------------------------------

local scan = { ["in"] = 0, mid = 0, out = 0, unknown = 0, total = 0, bands = {}, moving = false }
ns.scan = scan

local listeners = {}
function ns.OnScan(fn)
    local where = debugstack and debugstack(2, 1, 0)
    listeners[#listeners + 1] = { fn = fn, label = "scan in " .. (where and where:match("([%w_]+%.lua:%d+)") or "?") }
end

-- One listener's error is reported but doesn't stop the others.
local function Tell()
    for i = 1, #listeners do
        local l = listeners[i]
        local ok, err = pcall(ns.Timed, l.label, l.fn, scan)
        if not ok then
            local handler = geterrorhandler and geterrorhandler()
            if handler then handler(err) else print(err) end
        end
    end
end

-- R15: enemies are fighting you but none got any range answer for a while.
local lastAnswer, warnedSilent = nil, false

local function Scan()
    scan["in"], scan.mid, scan.out, scan.unknown, scan.total = 0, 0, 0, 0, 0
    wipe(scan.bands)
    local moving = IsMoving()
    scan.moving = moving
    if ns.PlayerInCombat() then
        local leeway = ns.db.leeway and true or false
        local answered = false
        for i = 1, MAX_PLATES do
            local unit = plates[i]
            if Counts(unit) then
                local band, r10, r11, r15 = Classify(unit, moving, leeway)
                scan[band] = scan[band] + 1
                scan.total = scan.total + 1
                scan.bands[unit] = band
                if r10 ~= nil or r11 ~= nil or r15 ~= nil then answered = true end
            end
        end
        local now = GetTime()
        if scan.total == 0 or answered then
            lastAnswer = now
        elseif not lastAnswer then
            lastAnswer = now
        elseif not warnedSilent and now - lastAnswer >= SILENT_AFTER then
            warnedSilent = true
            ns.Print("enemies are fighting you, but the game isn't giving any range answers, so they show gray. /mpt debug shows what it sees.")
        end
    else
        lastAnswer = nil
    end
    Tell()
end

---------------------------------------------------------------------------
-- /mpt debug
---------------------------------------------------------------------------

local function Show(v) return v == true and "yes" or (v == false and "no" or "nothing") end

ns.commands.debug = function()
    local moving, leeway = IsMoving(), ns.db.leeway and true or false
    ns.Print(("combat %s, moving %s, leeway %s"):format(Show(ns.PlayerInCombat()), Show(moving), leeway and "on" or "off"))
    local any = false
    for i = 1, MAX_PLATES do
        local unit = plates[i]
        if Yes(UnitExists, unit) then
            any = true
            local name = ns.Ask(UnitName, unit) or "?"
            local counts, why = Counts(unit)
            local line = ("%s %s: %s"):format(unit, name, why)
            if counts then
                local band, r10, r11, r15 = Classify(unit, moving, leeway)
                line = line .. (" | 10yd %s"):format(Show(r10))
                if moving and leeway then line = line .. (", 11yd %s, 15yd %s"):format(Show(r11), Show(r15)) end
                line = line .. " -> " .. band
            end
            ns.Print(line)
        end
    end
    if not any then ns.Print("no enemy nameplates visible.") end
end

---------------------------------------------------------------------------
-- Start (mages only)
---------------------------------------------------------------------------

ns.OnReady(function()
    if C_Item and C_Item.RequestLoadItemDataByID then
        pcall(C_Item.RequestLoadItemDataByID, RANGE_ITEM)   -- the 15 yd check needs the item loaded
    end
    -- Enemies need a nameplate to be counted. Only warn on a clear "0".
    if ns.Ask(GetCVar, "nameplateShowEnemies") == "0" then
        ns.Print("enemy nameplates are off, so nothing can be counted. Turn them on in the game's options.")
    end
    local ticker = CreateFrame("Frame")
    local wait = 0
    ticker:SetScript("OnUpdate", function(_, elapsed)
        wait = wait + elapsed
        if wait < SCAN_EVERY then return end
        wait = 0
        Scan()
    end)
end)
