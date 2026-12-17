-- Mage Pull Tracker: hit counter. After an AoE cast, shows how many of the
-- enemies fighting you it hit ("9 hit  1 miss"), blinks the missed ones,
-- and pops when it gets them all.
--
-- Forever has no combat log for addons, so this watches UNIT_COMBAT on
-- enemy nameplates. Tested on Forever: an instant AoE's hits arrive in the
-- same frame as UNIT_SPELLCAST_SUCCEEDED, while ticks and other noise come
-- 0.2 s or more later, so a short window catches the cast's hits only.
-- Channels (Blizzard) count every enemy hit at least once while channeling.
-- The event's details are hidden, so a resist counts as a hit.

local _, ns = ...

local SPELLS = {   -- spell name -> settings key, short label (used without icon)
    ["Arcane Explosion"] = { key = "ae",   label = "" },
    ["Cone of Cold"]     = { key = "coc",  label = "CoC " },
    ["Flamestrike"]      = { key = "fs",   label = "Flamestrike " },
    ["Frost Nova"]       = { key = "nova", label = "Nova " },
    ["Blast Wave"]       = { key = "bw",   label = "Blast Wave " },
    ["Blizzard"]         = { key = "bliz", label = "Blizzard ", channel = true },
}
ns.HIT_KEYS = { "ae", "coc", "bliz", "fs", "nova", "bw" }
-- One spell ID each, seen on Forever (/mpt castdebug, 2026-11-22). At login
-- their names are read in the client's language, so non-English clients
-- work too. Blast Wave has no verified ID yet: English name only.
ns.SPELL_IDS = { ae = 8439, coc = 8492, fs = 8422, nova = 6131, bliz = 8427 }
ns.HIT_NAMES = { ae = "Arcane Explosion", coc = "Cone of Cold", bliz = "Blizzard",
                 fs = "Flamestrike", nova = "Frost Nova", bw = "Blast Wave" }
ns.TEXT_STYLES = { "hitmiss", "fraction", "classic", "missonly" }
-- "missonly" was called Misses only until 1.1.0-test16; the saved key stays.
ns.TEXT_STYLE_NAMES = { hitmiss = "Hit / Miss", fraction = "Fraction", classic = "Classic", missonly = "Miss count" }

local WINDOW = 0.1          -- seconds after a cast that count as its hits
local FINALIZE = 0.15       -- when an instant cast's result is shown
local CHANNEL_GRACE = 0.3   -- after a channel ends, wait for its last tick
local TICK_SPAN = 0.25      -- a tick's hits can spread over a few frames with big packs:
                            -- hits this close to a tick's first hit belong to that tick
                            -- (ticks are ~0.85 s apart), and the tick shows once it closes
local HOLD, FADE = 1.5, 0.8
local MISS_MARK_TIME = 1.5  -- pips show misses this long, like the plate blink (2.5 until 1.1.0-test16)
local SAMPLE_SPELL = 8439   -- Arcane Explosion, for the unlocked preview

local GOLD  = { 1.00, 0.82, 0.00 }
local WHITE = { 1, 1, 1 }

local debugOn = false

---------------------------------------------------------------------------
-- Spell info
---------------------------------------------------------------------------

local spellCache, iconCache = {}, {}

local function SpellName(id)
    if C_Spell and C_Spell.GetSpellInfo then
        local info = ns.Ask(C_Spell.GetSpellInfo, id)
        return type(info) == "table" and info.name or nil
    elseif GetSpellInfo then
        return (ns.Ask(GetSpellInfo, id))
    end
end

local function SpellOf(id)
    if not id or ns.IsHidden(id) then return nil end
    local c = spellCache[id]
    if c == nil then
        local name = SpellName(id)
        c = (name and not ns.IsHidden(name) and SPELLS[name]) or false
        spellCache[id] = c
    end
    return c or nil
end

function ns.SpellIcon(id)
    if not id then return nil end
    local c = iconCache[id]
    if c == nil then
        local fn = (C_Spell and C_Spell.GetSpellTexture) or GetSpellTexture
        local icon = ns.Ask(fn, id)
        c = icon or false
        iconCache[id] = c
    end
    return c or nil
end

-- Inline icon for multi-line text (the summary).
function ns.SpellIconTag(id)
    local icon = ns.SpellIcon(id)
    return icon and ("|T%s:0:0:0:0:64:64:5:59:5:59|t "):format(tostring(icon)) or nil
end

---------------------------------------------------------------------------
-- Which mob is which: its GUID when the game shows it, else the plate.
---------------------------------------------------------------------------

local function MobKey(unit)
    local g = ns.Ask(UnitGUID, unit)
    if type(g) == "string" then return g end
    return unit
end

local function IsEnemyPlate(unit)
    return type(unit) == "string" and unit:find("^nameplate%d") ~= nil
        and ns.Ask(UnitCanAttack, "player", unit) == true
end

---------------------------------------------------------------------------
-- Popup frame: icon + text, pop, fade
---------------------------------------------------------------------------

local popup = CreateFrame("Frame", "MagePullTrackerHits", UIParent)
ns.hitPopup = popup   -- target distance can sit above it (1.1.0-test17)
popup:SetFrameStrata("HIGH")
popup:SetSize(120, 30)
popup:Hide()
popup.text = popup:CreateFontString(nil, "OVERLAY")
popup.icon = popup:CreateTexture(nil, "OVERLAY")
popup.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
popup.icon:Hide()
ns.popup = popup

-- Icon left of the text, the pair centered. Icon size and gap come from the
-- same font size, so they stay in step while popping. Returns icon width.
local function Layout(size)
    local t, ic = popup.text, popup.icon
    t:ClearAllPoints()
    if not ic:IsShown() then
        t:SetPoint("CENTER", popup, "CENTER", 0, 0)
        return 0
    end
    local s = math.floor(size * 0.95 + 0.5)
    local gap = math.max(3, math.floor(size * 0.2 + 0.5))
    ic:SetSize(s, s)
    t:SetPoint("CENTER", popup, "CENTER", (s + gap) / 2, 0)
    ic:ClearAllPoints()
    ic:SetPoint("RIGHT", t, "LEFT", -gap, 0)
    return s + gap
end

local function Fit()
    local size = ns.db.hits.size
    local w = math.max(popup.text:GetStringWidth(), size * 0.6) + Layout(size)
    popup:SetSize(w + 8, size + 8)
end

function ns.StylePopup()
    popup.popStart = nil
    ns.ApplyPopupFont(popup.text, ns.db.hits.size)
    Fit()
end

-- Crit-style pop: up to 1.35x fast, settle back. Done by hand so the text
-- and icon are sized from the same number every frame.
local PEAK, UP, DOWN = 1.35, 0.07, 0.16
local function PopScale(t)
    if t < UP then
        local x = t / UP
        return 1 + (PEAK - 1) * (1 - (1 - x) * (1 - x))
    end
    local x = (t - UP) / DOWN
    if x >= 1 then return 1, true end
    local e = x < 0.5 and 2 * x * x or 1 - (-2 * x + 2) ^ 2 / 2
    return PEAK - (PEAK - 1) * e
end

local function StepPop(self)
    local scale, done = PopScale(GetTime() - self.popStart)
    local base = ns.db.hits.size
    local size = done and base or math.floor(base * scale + 0.5)
    if size ~= self.popSize then
        self.popSize = size
        self.text:SetFont(self.popPath, size, self.popFlags)
        Layout(size)
    end
    if done then self.popStart = nil end
end

local function Show(text, color, icon, pop, keep)
    popup.text:SetText(text)
    popup.text:SetTextColor(color[1], color[2], color[3])
    if icon then
        popup.icon:SetTexture(icon)
        popup.icon:Show()
    else
        popup.icon:Hide()
    end
    popup.popStart = nil
    Fit()
    popup.shownAt = (not keep) and GetTime() or nil
    popup:SetAlpha(1)
    popup:Show()
    if pop then
        local path, _, flags = popup.text:GetFont()
        if path then
            popup.popPath, popup.popFlags = path, flags
            popup.popSize = ns.db.hits.size
            popup.popStart = GetTime()
        end
    end
end

local function ShowSample()
    local text, color = ns.FormatHits(10, 10, false)
    local icon = ns.db.hits.icon and ns.SpellIcon(SAMPLE_SPELL) or nil
    Show(text, color, icon, false, true)
end

popup:SetScript("OnUpdate", function(self)
    if self.popStart then StepPop(self) end
    if not self.shownAt then return end
    local age = GetTime() - self.shownAt
    if age >= HOLD + FADE then
        self.shownAt = nil
        if ns.db.locked or not ns.db.hits.enabled then self:Hide() else ShowSample() end
    elseif age > HOLD then
        self:SetAlpha(1 - (age - HOLD) / FADE)
    end
end)

---------------------------------------------------------------------------
-- Text styles
---------------------------------------------------------------------------

-- Returns text, color, and whether it's a clean sweep.
function ns.FormatHits(hits, total, isTick)
    local miss = total - hits
    local all = miss <= 0
    local ratioColor = (hits / total >= 0.7) and WHITE or ns.BAND_COLORS.out
    local missText = ns.BAND_HEX.out .. miss .. " miss|r"
    local style = ns.db.hits.textStyle
    if style == "fraction" then
        return ("%d/%d"):format(hits, total), all and GOLD or ratioColor, all
    elseif style == "classic" then
        if isTick then return ("%d/%d"):format(hits, total), all and GOLD or ratioColor, all end
        if all then return ("%d/%d Perfect!"):format(hits, total), GOLD, true end
        return ("%d/%d hit"):format(hits, total), ratioColor, false
    elseif style == "missonly" then
        -- Miss count: a clean cast says "12 hit" in gold, as the default does
        -- (it showed "12/12" until 1.1.0-test16)
        if all then return ("%d hit"):format(hits), GOLD, true end
        return ("%d miss"):format(miss), ns.BAND_COLORS.out, false
    end
    -- hitmiss (default)
    if all then return ("%d hit"):format(hits), GOLD, true end
    return ("%d hit  %s"):format(hits, missText), WHITE, false
end

---------------------------------------------------------------------------
-- Results
---------------------------------------------------------------------------

local function CountTotal(hitKeys)
    local total, missed = 0, {}
    for i = 1, 40 do
        local unit = ns.PLATES[i]
        if UnitExists(unit) and not hitKeys[MobKey(unit)] and ns.FightingMe(unit) then
            total = total + 1
            table.insert(missed, unit)
        end
    end
    return total, missed
end

-- Tells the pips which bands the missed mobs were in, for a moment. Every
-- shown result replaces the last one's marks, a clean one with none
-- (1.1.0-test16, Astra's review of test15: a clean cast left the previous
-- cast's rings up for 2.5 s).
local function MarkMissesOnPips(missed)
    if #missed == 0 then ns.missMarks = nil return end
    local marks = { ["in"] = 0, mid = 0, out = 0, unknown = 0, untilT = GetTime() + MISS_MARK_TIME }
    for _, unit in ipairs(missed) do
        local band = ns.scan.bands[unit]
        if band then marks[band] = marks[band] + 1 end
    end
    ns.missMarks = marks
end

-- Fights (1.1.0-test16): bumped when a fight starts (ns.HitsFightStart,
-- called by the summary once it has made the new pull). A cast keeps the
-- fight it was cast in, and the summary pull it belongs to.
local fight, inFight, fightAt = 0, false, nil

-- Every cast still waiting for its result (instants and channels, also a
-- channel in its grace after a new one started), so the summary can find
-- them (1.1.2, Astra's review of 1.1.1).
local live = {}

-- Casts are numbered; the newest shown result owns the popup, rings and
-- blinks. An older result that comes in later still counts in its pull's
-- summary but doesn't take the display back (1.1.2, Astra's C4).
local castSeq, shownSeq = 0, 0

local function CountHits(cast)
    local hits = 0
    for _ in pairs(cast.hits) do hits = hits + 1 end
    return hits
end

-- This result now owns the display: the last one's miss cues go.
local function TakeDisplay(cast)
    shownSeq = cast.seq
    ns.missMarks = nil
    if ns.ClearFlashes then ns.ClearFlashes() end
end

local function Finish(cast)
    cast.finished = true
    live[cast] = nil
    -- A Blizzard stopped before its first tick hit nothing at all: that's a
    -- cancel (or moved mobs), not a cast that missed everyone.
    if cast.ticks and #cast.ticks == 0 then
        if debugOn then ns.Print(cast.name .. ": no ticks landed, not counted") end
        return
    end
    local hits = CountHits(cast)
    if cast.fight ~= fight then
        -- A new fight started before this result was in: the plates on
        -- screen are the next pack now, so nothing can be counted as a
        -- miss. Its hits go to its own pull (if that summary isn't out yet);
        -- no popup, marks, blinks or alerts in the new fight. A cast with
        -- no pull of its own counts nowhere (1.1.2: it used to fall back to
        -- the new fight's pull).
        if debugOn then ns.Print(("%s: %d hit, finished after a new fight started (no misses counted)"):format(cast.name, hits)) end
        if cast.pull and not cast.silent and hits > 0 and hits >= ns.db.hits.min and ns.RecordCast then ns.RecordCast(cast, hits, hits) end
        return
    end
    local others, missed = CountTotal(cast.hits)
    local total = hits + others
    if debugOn then
        ns.Print(("%s: %d hit, %d total (popup needs %d+)%s%s"):format(cast.name, hits, total, ns.db.hits.min,
            cast.silent and ", alert only" or "", cast.shared and ", shared the moment with another cast" or ""))
        if cast.ticks then
            local parts = {}
            for _, t in ipairs(cast.ticks) do table.insert(parts, ("+%.2f(%d)"):format(t.t - cast.t, t.n)) end
            ns.Print("  ticks: " .. (#parts > 0 and table.concat(parts, " ") or "none"))
        end
    end
    if total == 0 then return end
    -- Frost Nova left someone free: warn, whatever the pack size.
    if cast.key == "nova" and #missed > 0 and ns.db.alerts.novaMiss and ns.PlayAlert then
        ns.PlayAlert("nova", ns.db.alerts.novaSound)
    end
    if cast.silent or total < ns.db.hits.min then return end
    if ns.RecordCast then ns.RecordCast(cast, hits, total) end
    -- A newer cast's result is already up: this one only counts in the
    -- summary (1.1.2, Astra's C4: Blizzard's late result took the popup
    -- back from the Arcane Explosion cast after it).
    if cast.seq < shownSeq then
        if debugOn then ns.Print(("%s: a newer cast's result is showing, this one only counts in the summary"):format(cast.name)) end
        return
    end
    -- This result replaces the last one's miss cues: the old blinks stop
    -- and the pips show only this cast's misses (none when clean).
    TakeDisplay(cast)
    if #missed > 0 and ns.db.nameplate.flash then
        for _, unit in ipairs(missed) do ns.FlashUnit(unit) end
    end
    MarkMissesOnPips(missed)
    local text, color, all = ns.FormatHits(hits, total, false)
    if cast.shared then text = "~" .. text end
    local icon = ns.db.hits.icon and ns.SpellIcon(cast.spellID) or nil
    Show((icon and "" or cast.label) .. text, color, icon, all)
    if all and ns.db.alerts.sweep and ns.PlayAlert then ns.PlayAlert("sweep", ns.db.alerts.sweepSound) end
end

-- Live Blizzard tick: this tick's hits out of everyone fighting you now.
-- A shown tick replaces the last result, so its miss rings and blinks go
-- too (1.1.2, Astra's C3). A tick never takes the popup from a newer cast.
local function ShowTick(cast, tick)
    if cast.finished or cast.fight ~= fight or not ns.db.hits.enabled or not ns.db.hits.ticks then return end
    if cast.seq < shownSeq then return end
    local others = CountTotal(tick.seen)
    local total = tick.n + others
    if total < ns.db.hits.min then return end
    TakeDisplay(cast)
    local text, color = ns.FormatHits(tick.n, total, true)
    local icon = ns.db.hits.icon and ns.SpellIcon(cast.spellID) or nil
    Show((icon and "" or cast.label) .. text, color, icon, true)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local recent = {}       -- plate unit -> time of its last UNIT_COMBAT
local recentFight = {}  -- plate unit -> the fight that activity came in
-- Instant casts collecting hits. Several can be open at once: a Cone of
-- Cold queued during Flamestrike goes off in the same frame, and tested on
-- Forever both casts' hits then land together, right after both events.
local open = {}
local channel       -- channel collecting hits

-- A cast in a fight belongs to that fight's pull. One made out of combat
-- has none yet: if a fight starts while it's still open (the opener), it
-- joins that fight and its pull, once (1.1.2, Astra's C2). After a /reload
-- in combat there's no fight start; the summary makes a pull on the first
-- result then.
local function NewCast(info, id, silent)
    castSeq = castSeq + 1
    local cast = { t = GetTime(), key = info.key, label = info.label, name = ns.HIT_NAMES[info.key],
                   spellID = id, hits = {}, silent = silent, seq = castSeq,
                   fight = fight, inFight = inFight,
                   pull = (inFight or ns.PlayerInCombat()) and ns.SummaryPull and ns.SummaryPull() or nil }
    live[cast] = true
    return cast
end

-- Results still to come for a summary pull, and when the last one is due,
-- so the summary can wait for a Blizzard whose last tick is still pending.
-- A channel still going isn't due: the summary takes what it hit so far
-- (ns.HitsFlush).
function ns.HitsDueFor(p)
    local due
    for c in pairs(live) do
        if not c.finished and c.pull == p then
            local at
            if c.ticks then at = c.stopAt and c.stopAt + CHANNEL_GRACE else at = c.t + FINALIZE end
            if at and (not due or at > due) then due = at end
        end
    end
    return due
end

-- The summary is going out: a cast of this pull that hasn't finished (a
-- Blizzard still channeling after the last mob died) counts what it has hit
-- so far, once. Its own result later shows as usual but can't count again
-- (the pull is done). A channel with no hits yet counts nothing (1.1.2,
-- Astra's C1: the summary dropped it).
function ns.HitsFlush(p)
    for c in pairs(live) do
        if not c.finished and not c.recorded and c.pull == p and not c.silent
                and not (c.ticks and #c.ticks == 0) then
            local hits = CountHits(c)
            if hits > 0 then
                local total = hits
                if c.fight == fight then total = hits + CountTotal(c.hits) end
                if total >= ns.db.hits.min and ns.RecordCast then
                    ns.RecordCast(c, hits, total)
                    c.recorded = true
                    if debugOn then ns.Print(("%s: still going at the pull's end, %d hit counted in its summary"):format(c.name, hits)) end
                end
            end
        end
    end
end

-- Returns the spell info if we follow this cast, and whether it's silent:
-- Frost Nova is followed for the miss alert even when its popup is off.
local function Tracked(id)
    if not ns.isMage then return nil end
    local info = SpellOf(id)
    if not info then return nil end
    local shown = ns.db.hits.enabled and ns.db.hits.spells[info.key]
    local alert = info.key == "nova" and ns.db.alerts.novaMiss
    if shown or alert then return info, not shown end
end

ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, _, id)
    local info, silent = Tracked(id)
    if not info or info.channel then return end
    local cast = NewCast(info, id, silent)
    -- Hits from this same frame that came in just before the cast event,
    -- from this fight only. An opener's hit can come in the frame its fight
    -- starts, just before the start (1.1.2).
    for unit, t in pairs(recent) do
        local f = recentFight[unit]
        if t == cast.t and IsEnemyPlate(unit)
                and (f == cast.fight or (fightAt == cast.t and f == cast.fight - 1)) then
            cast.hits[MobKey(unit)] = true
        end
    end
    -- Another instant cast still collecting in this moment: the hits can't
    -- be told apart, so both counts are estimates and show a "~".
    for i = 1, #open do
        if open[i].fight == cast.fight and cast.t - open[i].t <= WINDOW then open[i].shared, cast.shared = true, true end
    end
    -- A Blizzard just stopped and still waiting for a last tick: this
    -- cast's hits and that tick can't be told apart. The channel stops
    -- collecting here and both show a "~" (1.1.2, Astra's C4: the channel
    -- took this cast's hits as its own).
    local ch = channel
    if ch and ch.stopping and not ch.finished and not ch.closed and ch.fight == cast.fight then
        ch.closed, ch.shared, cast.shared = true, true, true
    end
    open[#open + 1] = cast
    C_Timer.After(FINALIZE, function()
        for i = #open, 1, -1 do
            if open[i] == cast then table.remove(open, i) end
        end
        Finish(cast)
    end)
end, "player")

ns.On("UNIT_SPELLCAST_CHANNEL_START", function(_, _, id)
    if not ns.isMage then return end
    -- Dim the counter while channeling Blizzard (even if not tracked).
    local any = SpellOf(id)
    if any and any.channel and ns.SetDimmed then ns.SetDimmed(true) end
    local info, silent = Tracked(id)
    if not info or not info.channel then return end
    -- A channel that never got its stop (shouldn't happen) can't wait forever.
    if channel and not channel.stopping then live[channel] = nil end
    channel = NewCast(info, id, silent)
    channel.ticks = {}
end, "player")

ns.On("UNIT_SPELLCAST_CHANNEL_STOP", function()
    if ns.SetDimmed then ns.SetDimmed(false) end
    local cast = channel
    if not cast or cast.stopping then return end
    cast.stopping, cast.stopAt = true, GetTime()
    C_Timer.After(CHANNEL_GRACE, function()
        if channel == cast then channel = nil end
        Finish(cast)
    end)
end, "player")

ns.On("UNIT_COMBAT", function(unit)
    if not ns.isMage then return end
    if type(unit) ~= "string" or not unit:find("^nameplate%d") then return end
    local now = GetTime()
    recent[unit], recentFight[unit] = now, fight
    -- every instant cast of this moment gets the hit (the game doesn't
    -- say which spell it was). Activity from a fight that started after
    -- the cast is the next pack's, not this cast's (1.1.2, Astra's C2).
    if #open > 0 and IsEnemyPlate(unit) then
        local key = MobKey(unit)
        for i = 1, #open do
            if open[i].fight == fight and now - open[i].t <= WINDOW then open[i].hits[key] = true end
        end
    end
    local ch = channel
    if ch and ch.fight == fight and not ch.closed and IsEnemyPlate(unit) then
        local key = MobKey(unit)
        ch.hits[key] = true
        -- Group hits into ticks by time, then show each tick once it closes.
        local tick = ch.ticks[#ch.ticks]
        if not (tick and now - tick.t <= TICK_SPAN) then
            tick = { t = now, n = 0, seen = {} }
            table.insert(ch.ticks, tick)
            local thisTick = tick
            C_Timer.After(TICK_SPAN, function() ShowTick(ch, thisTick) end)
        end
        if not tick.seen[key] then
            tick.seen[key] = true
            tick.n = tick.n + 1
        end
    end
end)

-- A new fight starts clear: no rings or blinks left from the last one. A
-- cast made just before combat started (the opener) joins this fight and
-- its pull, once: it's in the fight from then on, so the next fight can't
-- take it too. The summary calls this with the pull it just made, so the
-- opener gets the new pull, not the last one (1.1.2, Astra's C2; until
-- then this ran on its own PLAYER_REGEN_DISABLED, before the summary's).
function ns.HitsFightStart(p)
    fight = fight + 1
    inFight = true
    fightAt = GetTime()
    ns.missMarks = nil
    if ns.ClearFlashes then ns.ClearFlashes() end
    for c in pairs(live) do
        if not c.finished and not c.inFight then
            c.fight, c.pull, c.inFight, c.opener = fight, p, true, true
        end
    end
end
ns.On("PLAYER_REGEN_ENABLED", function() inFight = false end)

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------

ns.OnReady(function()
    local byKey = {}
    for _, info in pairs(SPELLS) do byKey[info.key] = info end
    for key, id in pairs(ns.SPELL_IDS) do
        local name = SpellName(id)
        if type(name) == "string" and not SPELLS[name] then SPELLS[name] = byKey[key] end
    end
    wipe(spellCache)
    ns.StylePopup()
    ns.MakeMovable(popup, function() return ns.db.hits.point end, function(locked)
        if not locked and ns.db.hits.enabled then
            ShowSample()
        elseif not popup.shownAt then
            popup:Hide()
        end
    end)
end)

ns.commands.hitdebug = function()
    debugOn = not debugOn
    ns.Print("hit counter debug " .. (debugOn and "on: every tracked cast prints its count." or "off."))
end

-- /mpt text [style]: hit text style from chat (also in the settings)
ns.commands.text = function(arg)
    if arg and ns.TEXT_STYLE_NAMES[arg] then
        ns.db.hits.textStyle = arg
        ns.Print("hit text: " .. ns.TEXT_STYLE_NAMES[arg])
        if not ns.db.locked then ShowSample() end
    else
        ns.Print("hit text styles: hitmiss, fraction, classic, missonly (now: " .. ns.db.hits.textStyle .. ")")
    end
end
