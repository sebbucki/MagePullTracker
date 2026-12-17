-- Mage Pull Tracker: end-of-pull summary. Counts the same casts the hit
-- popup shows (packs at or above the minimum), so a 1/1 cast on the last
-- mob doesn't pad the numbers.

local _, ns = ...

ns.SUM_MODES = { "POPUP", "CHAT", "BOTH", "OFF" }
ns.SUM_MODE_NAMES = { POPUP = "Popup", CHAT = "Chat", BOTH = "Popup + chat", OFF = "Off" }
local SHORT = { ae = "AE", coc = "CoC", bliz = "Blizzard", fs = "Flamestrike", nova = "Nova", bw = "Blast Wave" }
local HOLD, FADE, FADE_IN = 8, 1, 0.3
local MISS_HEX = "|cffd9736a"   -- muted warm red for a miss count on the popup
local DELAY = 0.3   -- waits for the last cast's result after combat ends

local frame = CreateFrame("Frame", "MagePullTrackerSummary", UIParent)
frame:SetFrameStrata("HIGH")
frame:SetSize(200, 60)
frame:Hide()
frame.text = frame:CreateFontString(nil, "OVERLAY")
frame.text:SetPoint("CENTER")
frame.text:SetJustifyH("CENTER")
frame.text:SetSpacing(3)

local pull    -- stats for the fight in progress
local shown   -- the finished pull on screen: { p, secs }, so late XP can update it
local recent  -- the last pull's history entry, same reason

local function NewPull()
    return { start = GetTime(), spells = {}, order = {}, biggest = 0 }
end

-- The pull in progress (or the one that just ended, until its summary is
-- out). Each cast keeps the one it was cast in (1.1.0-test16).
function ns.SummaryPull() return pull end

-- cast.pull: the pull the cast belongs to. A result that comes in after
-- that pull's summary went out is dropped, and one from a cast made before
-- a quick next fight can't land in the new pull (Astra's review of test15).
-- A cast with no pull of its own only counts while you're in combat (after
-- a /reload mid-fight there's no fight start, so the first result makes the
-- pull). Out of combat it's a late result or a cast that started no fight:
-- it never lands in the pull whose summary is about to go out (1.1.2,
-- Astra's review of 1.1.1).
function ns.RecordCast(cast, hits, total)
    local p = cast.pull
    if p then
        if p.done then return end
    else
        if not ns.PlayerInCombat() then return end
        if not pull then pull = NewPull() end
        p = pull
    end
    local s = p.spells[cast.key]
    if not s then
        s = { casts = 0, hits = 0, total = 0, clean = 0, spellID = cast.spellID }
        p.spells[cast.key] = s
        table.insert(p.order, cast.key)
    end
    s.casts = s.casts + 1
    if cast.shared then s.shared = true end
    s.hits = s.hits + hits
    s.total = s.total + total
    if hits >= total then s.clean = s.clean + 1 end
    if total > p.biggest then p.biggest = total end
end

local function Plural(n, word) return ("%d %s%s"):format(n, word, n == 1 and "" or "s") end

-- Popup text and chat line for a finished pull.
local function PullText(p, seconds, xpLine)
    local secs = math.floor(seconds + 0.5)
    local header = ("Pull: %s, %d:%02d"):format(Plural(p.biggest, "mob"), math.floor(secs / 60), secs % 60)
    local lines, chat = { "|cffffd100" .. header .. "|r" }, { header }
    if xpLine then
        table.insert(lines, "|cffc58cff" .. xpLine .. "|r")
        table.insert(chat, xpLine)
    end
    for _, key in ipairs(p.order) do
        local s = p.spells[key]
        local pct = math.floor(s.hits / s.total * 100 + 0.5)
        local misses = s.total - s.hits
        -- "~": at least one cast shared its moment with another (estimate)
        local head = ("%s, %s%d%% hit"):format(Plural(s.casts, "cast"), s.shared and "~" or "", pct)
        local missText = ("%d %s"):format(misses, misses == 1 and "miss" or "misses")
        -- The popup leaves "0 misses" off and tints a real miss count; chat
        -- and /mpt pulls keep the full text (1.1.0-test16, from Astra's
        -- look at Seb's clip).
        local shown = misses > 0 and (head .. ", " .. MISS_HEX .. missText .. "|r") or head
        local icon = ns.db.hits.icon and ns.SpellIconTag(s.spellID)
        table.insert(lines, (icon or (SHORT[key] .. ": ")) .. shown)
        table.insert(chat, SHORT[key] .. " " .. head .. ", " .. missText)
    end
    return table.concat(lines, "\n"), table.concat(chat, "  |  ")
end

local function Fit()
    local size = ns.db.summary.size
    local h = frame.text:GetStringHeight() or 0
    frame:SetSize(math.max(frame.text:GetStringWidth(), size * 4) + 8, math.max(h, size) + 8)
end

local function Show(text, keep)
    frame.text:SetText(text)
    frame.text:SetTextColor(1, 1, 1)
    Fit()
    frame.shownAt = (not keep) and GetTime() or nil
    frame:SetAlpha(keep and 1 or 0)   -- a real summary fades in
    frame:Show()
end

local function ShowsPopup() local m = ns.db.summary.mode return m == "POPUP" or m == "BOTH" end
local function ShowsChat()  local m = ns.db.summary.mode return m == "CHAT" or m == "BOTH" end

-- The sample pull (unlocked frame, settings preview): popup text, chat line.
function ns.SummarySample()
    local sample = { biggest = 10, order = { "ae", "coc" }, spells = {
        ae  = { casts = 14, hits = 129, total = 140, clean = 6, spellID = 8439 },
        coc = { casts = 2, hits = 20, total = 20, clean = 2, spellID = 8492 } } }
    local xp = ns.db.leveling.summaryXP and "XP: 4,210 (4.4%), ~10 kills" or nil
    return PullText(sample, 72, xp)
end

local function ShowSample()
    Show((ns.SummarySample()), true)
end

local function RefreshSample(locked)
    if not locked and ns.db.hits.enabled and ShowsPopup() then
        ShowSample()
    elseif not frame.shownAt then
        frame:Hide()
    end
end

function ns.StyleSummary()
    ns.ApplyPopupFont(frame.text, ns.db.summary.size)
    Fit()
end

frame:SetScript("OnUpdate", function(self)
    if not self.shownAt then return end
    local age = GetTime() - self.shownAt
    if age >= HOLD + FADE then
        self.shownAt = nil
        shown = nil
        RefreshSample(ns.db.locked)
    elseif age > HOLD then
        self:SetAlpha(1 - (age - HOLD) / FADE)
    elseif age < FADE_IN then
        self:SetAlpha(age / FADE_IN)
    else
        self:SetAlpha(1)
    end
end)

-- The last pulls, per character, for /mpt pulls.
local HISTORY = 10
local function Remember(chat)
    local cdb = MagePullTrackerCharDB
    if type(cdb) ~= "table" then return end
    cdb.pulls = cdb.pulls or {}
    local entry = { at = time(), text = chat }
    table.insert(cdb.pulls, entry)
    while #cdb.pulls > HISTORY do table.remove(cdb.pulls, 1) end
    return entry
end

ns.commands.pulls = function()
    local list = type(MagePullTrackerCharDB) == "table" and MagePullTrackerCharDB.pulls
    if not list or #list == 0 then ns.Print("no pulls yet.") return end
    ns.Print(#list == 1 and "your last pull:" or ("your last %d pulls, oldest first:"):format(#list))
    for _, e in ipairs(list) do ns.Print(date("%H:%M", e.at) .. "  " .. e.text) end
end

local function Finish(p)
    if not p then return end
    -- A Blizzard that stopped as the fight ended can still have its last
    -- tick to come: wait for it once (1.1.0-test16).
    local due = ns.HitsDueFor and ns.HitsDueFor(p)
    if due and not p.waited then
        p.waited = true
        C_Timer.After(math.max(0, due - GetTime()) + 0.05, function() ns.Timed("pull summary", Finish, p) end)
        return
    end
    -- A Blizzard still channeling after the last mob died: what it has hit
    -- so far counts now, once (1.1.2, Astra's C1: it was left out).
    if ns.HitsFlush then ns.HitsFlush(p) end
    p.done = true
    if pull == p then pull = nil end
    if #p.order == 0 or not ns.db.hits.enabled then return end
    local secs = (p.stopAt or (GetTime() - DELAY)) - p.start
    local text, chat = PullText(p, secs, p.lp and ns.PullXPLine(p.lp))
    local entry = Remember(chat)
    recent = entry and { entry = entry, p = p, secs = secs, at = GetTime() }
    if ns.db.summary.mode == "OFF" then return end
    if ShowsPopup() then
        Show(text)
        shown = { p = p, secs = secs }
    end
    if ShowsChat() then ns.Print(chat) end
end

-- XP from the last kill can land just after the summary went up: redraw
-- its text (the fade timer keeps running) and fix the history line. lp is
-- the XP pull that changed; only the summary of that same pull updates.
function ns.RefreshSummaryXP(lp)
    if recent and recent.p.lp and (lp == nil or recent.p.lp == lp) and GetTime() - recent.at < HOLD then
        local _, chat = PullText(recent.p, recent.secs, ns.PullXPLine(recent.p.lp))
        recent.entry.text = chat
    end
    if not (shown and shown.p.lp and frame.shownAt and frame:IsShown()) then return end
    if lp ~= nil and shown.p.lp ~= lp then return end
    frame.text:SetText((PullText(shown.p, shown.secs, ns.PullXPLine(shown.p.lp))))
    Fit()
end

-- The new pull first, then the hit counter's fight start with that pull,
-- so an opener cast just before combat joins this pull (1.1.2, Astra's C2).
ns.On("PLAYER_REGEN_DISABLED", function()
    if ns.isMage then pull = NewPull() end
    if ns.HitsFightStart then ns.HitsFightStart(pull) end
end)

ns.On("PLAYER_REGEN_ENABLED", function()
    local p = pull
    -- Keep this fight's XP pull now, before another fight can start.
    if p and ns.LevelingPull then p.lp = ns.LevelingPull() end
    if p then p.stopAt = GetTime() end
    if p then C_Timer.After(DELAY, function() ns.Timed("pull summary", Finish, p) end) end
end)

ns.OnReady(function()
    ns.StyleSummary()
    ns.MakeMovable(frame, function() return ns.db.summary.point end, RefreshSample)
end)
