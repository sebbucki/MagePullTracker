-- Mage Pull Tracker: core. Shared namespace, saved settings, events, slash
-- commands. Other files hang their features off the namespace (ns).

local ADDON, ns = ...
ns.name = ADDON

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------

ns.defaults = {
    locked  = true,
    leeway  = true,
    display = {
        style   = "pips",                         -- pips / bar / total / numbers
        -- 46 below the hit popup (it was -140, 30 below, until 1.1.0-test16:
        -- a popping "20 hit" could touch two rows of pips or the 21+ total).
        -- New installs and Reset positions only; a saved position stays.
        point   = { "CENTER", "CENTER", 0, -156 },
        scale   = 1,
        alpha   = 1,
        pipSize = 14,
        pipsPerRow = 10,
        pipMax  = 20,    -- above this many enemies, pips switch to a total
        dimChannel = true,   -- dim while channeling Blizzard
    },
    -- Target distance (1.1.0-test17, from Seb's merge kit): a band like
    -- "20-25 yd" for your hostile target.
    targetRange = {
        enabled = true,
        size = 16,
        color = true,
        spell = "frost",  -- frost / fire / arcane / auto (last cast); Frostbolt since test18
        anchor = "POPUP", -- POPUP above the hit popup; RIGHT/LEFT/TOP/BOTTOM of the target's plate; FREE
        gap = 8,
        -- the movable spot (FREE, and where plate positions go without a
        -- plate): just above the hit popup, clear of the counter and summary
        point = { "CENTER", "CENTER", 0, -76 },
    },
    nameplate = {
        enabled = true,
        shape   = "square",    -- see ns.SHAPES (Nameplates.lua)
        anchor  = "TOP",       -- TOP / BOTTOM / LEFT / RIGHT of the plate
        x = 0, y = -4,
        size    = 10,
        flash   = true,        -- blink mobs a cast missed
    },
    hits = {
        enabled   = true,
        min       = 3,         -- only for packs at least this big
        spells    = { ae = true, coc = true, bliz = true, fs = false, nova = false, bw = false },
        icon      = true,
        ticks     = true,      -- Blizzard: pop each tick live
        textStyle = "hitmiss", -- hitmiss / fraction / classic / missonly
        font      = "Morpheus",
        outline   = "OUTLINE",
        size      = 24,
        point     = { "CENTER", "CENTER", 0, -110 },
    },
    summary = {
        mode  = "POPUP",       -- POPUP / CHAT / BOTH / OFF
        size  = 15,
        point = { "CENTER", "CENTER", 0, -240 },
    },
    alerts = {               -- sounds; the sound names come from ns.SOUNDS
        green     = false,   -- every enemy fighting you is in Arcane Explosion range
        greenMin  = 3,       -- ... and there are at least this many
        sweep     = false,   -- an AoE hit every enemy fighting you
        novaMiss  = true,    -- Frost Nova missed an enemy fighting you
        greenSound = "ready", sweepSound = "quest", novaSound = "raid",
    },
    minimap = { show = true, angle = 205 },
    ui = { preview = true },   -- settings window: previews shown (1.1)
    leveling = {
        enabled   = true,      -- the panel (pull XP in the summary works without it)
        size      = 12,
        font      = "default", -- "default" = the game font
        bgAlpha     = 0.75,    -- panel background
        borderAlpha = 0.8,     -- panel outline
        summaryXP = true,      -- "XP: ..." line in the end-of-pull summary
        resetButton = true,    -- reset icon on the panel
        hideInCombat = false,
        header    = true,      -- name and level line (Icons style has none)
        headerName = true,     -- character name in it
        scale     = 1,
        bar       = { height = 0, ticks = true, rested = true, text = "both", color = "purple" },   -- height 0 = style default
        style     = "panel",   -- classic / inline (Classic wide) / mini / modern (Icons); HUD.lua: ledger / panel / dock
                               -- (new installs start on Panel since 1.1; a saved style stays)
        simple    = false,     -- Simple view, every style: XP / hour, time to level, the XP bar, gold / hour
        dockOpen  = true,      -- Dock strip: detail tray open (its own button on the strip)
        recap     = true,      -- level-up recap in chat
        lines     = { xph = true, ttl = true, tlevel = false, kills = true, pulls = true, xppull = true,
                      kph = true, kpp = false, sxp = true,
                      stime = true, gold = true, gph = true, bar = true,
                      glevel = false },   -- extra, off to keep the panel short
        itemAH    = true,      -- looted items at Auctionator's price when it has one (else vendor; greys, BoP and quest items always vendor). On by default since 1.1.0-test12 (Seb: matches KiwiFarm and KillTracker); without Auctionator it changes nothing
        afkPause  = true,      -- session clock stops while you're flagged AFK (XP, kills and gold per hour)
        point     = { "CENTER", "CENTER", 380, -180 },
    },
    gold = {                   -- 1.1.0-test8 / test9 (Gold.lua)
        count    = "net",      -- net: every money change plus looted items; loot: looted coin and items only
        frame    = false,      -- gold in its own frame instead of on the leveling panel
        scale    = 1,
        point    = { "CENTER", "CENTER", 380, -60 },
    },
    casts = {
        buttons  = true,       -- casts left on your action buttons
        anchor   = "CENTER",
        size     = 16,
        countX   = 0,          -- count nudged from its spot (px), e.g. above the icon
        countY   = 0,
        bar      = false,      -- the separate icon bar
        barCombatOnly = false, -- icon bar only while in combat
        cooldowns = true,      -- icon bar: cooldown swipes
        redZero  = true,       -- icon bar: red icon when no casts are left
        lowColors = true,      -- count yellow at 2 casts left, red at 1 and 0
        font     = "default",  -- counts and rank text ("default" = the game font)
        lowRanks = true,       -- icon bar: also lower ranks that are on your bars
        iconSize = 36,
        perRow   = 12,         -- icon bar: 12 = one long row, 1 = a column
        spells   = { ["Arcane Explosion"] = true, ["Blizzard"] = true, ["Frost Nova"] = true,
                     ["Cone of Cold"] = true, ["Flamestrike"] = true, ["Frostbolt"] = true },
        point    = { "CENTER", "CENTER", 0, -300 },
    },
}

-- Adds any setting the saved table is missing, at every depth, and leaves
-- the rest alone (so new options appear after an update).
local function FillMissing(into, from)
    for key, want in pairs(from) do
        local have = into[key]
        if type(want) ~= "table" then
            if have == nil then into[key] = want end
        else
            if type(have) ~= "table" then
                have = {}
                into[key] = have
            end
            FillMissing(have, want)
        end
    end
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

function ns.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff6fb7ffMage Pull Tracker|r: " .. tostring(msg))
end

-- True for values the game hides from addons (Forever / Midnight API).
function ns.IsHidden(v)
    return issecretvalue ~= nil and issecretvalue(v) == true
end

-- Calls an API safely. Returns the first result, or nil when the call
-- fails or the answer is hidden. The second return says which.
function ns.Ask(fn, ...)
    if type(fn) ~= "function" then return nil, "missing" end
    local ok, r = pcall(fn, ...)
    if not ok then return nil, "error" end
    if ns.IsHidden(r) then return nil, "hidden" end
    return r, "ok"
end

-- True when the game has this XML template (the retail-look parts).
function ns.HasTemplate(name)
    local info = C_XMLUtil and C_XMLUtil.GetTemplateInfo
    return ns.Ask(info, name) ~= nil
end

---------------------------------------------------------------------------
-- The addon's icon: the mage class icon. Tries the icon file, then the
-- class picture sheet, then Arcane Intellect, whichever this client has.
---------------------------------------------------------------------------

local MAGE_FILE = "Interface\\Icons\\ClassIcon_Mage"
local CLASS_SHEET = "Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes"
local BACKUP = "Interface\\Icons\\Spell_Holy_MagicalSentry"
local TRIM = { 0.08, 0.92, 0.08, 0.92 }

-- Returns the texture path and its { left, right, top, bottom } coords.
function ns.MageIcon()
    if ns.Ask(GetFileIDFromPath, MAGE_FILE) then return MAGE_FILE, TRIM end
    local c = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS.MAGE
    if type(c) == "table" and c[4] then
        local pad = 0.01   -- the sheet's pictures have a soft edge
        return CLASS_SHEET, { c[1] + pad, c[2] - pad, c[3] + pad, c[4] - pad }
    end
    return BACKUP, TRIM
end

function ns.SetMageIcon(texture)
    local file, c = ns.MageIcon()
    texture:SetTexture(file)
    texture:SetTexCoord(c[1], c[2], c[3], c[4])
    return file, c
end

---------------------------------------------------------------------------
-- Events: any file can listen with ns.On(event, fn)
---------------------------------------------------------------------------

local listeners = {}
local hub = CreateFrame("Frame")

-- /mpt perf: prints any of our work that takes 1 ms or more, to find
-- stutters. Off by default; costs nothing then.
local perf = false
function ns.Timed(label, fn, ...)
    local clock = debugprofilestop
    if not (perf and clock) then return fn(...) end
    local t = clock()
    local a, b, c = fn(...)
    local ms = clock() - t
    if ms >= 1 then ns.Print(("%s: %.1f ms"):format(label, ms)) end
    return a, b, c
end

-- Where a listener was registered ("Casts.lua:532"), for /mpt perf.
local labels = {}
local function Where()
    local s = debugstack and debugstack(3, 1, 0)
    return s and s:match("([%w_]+%.lua:%d+)") or "?"
end

function ns.On(event, fn, unit)
    labels[fn] = labels[fn] or Where()
    if not listeners[event] then
        listeners[event] = {}
        if unit then
            hub:RegisterUnitEvent(event, unit)
        else
            hub:RegisterEvent(event)
        end
    end
    table.insert(listeners[event], fn)
end

-- Each listener runs on its own: an error in one is still reported, but
-- doesn't stop the others from getting the event.
local function Report(err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then handler(err) else print(err) end
end
hub:SetScript("OnEvent", function(_, event, ...)
    local list = listeners[event]
    if not list then return end
    for i = 1, #list do
        local ok, err
        if perf then
            ok, err = pcall(ns.Timed, event .. " in " .. (labels[list[i]] or "?"), list[i], ...)
        else
            ok, err = pcall(list[i], ...)
        end
        if not ok then Report(err) end
    end
end)

-- Called by feature files once settings are ready.
local readyFns = {}
function ns.OnReady(fn) table.insert(readyFns, fn) end

---------------------------------------------------------------------------
-- Startup
---------------------------------------------------------------------------

ns.On("ADDON_LOADED", function(name)
    if name ~= ADDON then return end
    MagePullTrackerDB = MagePullTrackerDB or {}
    FillMissing(MagePullTrackerDB, ns.defaults)
    ns.db = MagePullTrackerDB
    -- Left over from the Mage Range import (removed in 1.0.1).
    ns.db.imported, ns.db.mapped = nil, nil
end)

-- Running Mage Range next to us gives two range counters: say so once.
local function IsLoaded(name)
    local fn = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
    return ns.Ask(fn, name) == true
end

ns.On("PLAYER_LOGIN", function()
    local _, class = UnitClass("player")
    ns.isMage = (class == "MAGE")
    if not ns.isMage then return end
    for _, fn in ipairs(readyFns) do fn() end
    if IsLoaded("MageRange") then
        ns.Print("Mage Range is enabled too, so you'll see two range counters. You can turn one off in the AddOns list.")
    end
end)

---------------------------------------------------------------------------
-- Slash commands: /mpt (or /magepulltracker)
---------------------------------------------------------------------------

ns.commands = {}

-- After a command changes a setting: redraw everything, settings included.
local function Apply()
    if ns.ApplyAll then ns.ApplyAll() elseif ns.RefreshLock then ns.RefreshLock() end
end

ns.commands.lock = function()
    ns.db.locked = true
    Apply()
    ns.Print("locked.")
end

ns.commands.unlock = function()
    ns.db.locked = false
    Apply()
    ns.Print("unlocked: drag the display, then /mpt lock.")
end

ns.commands.style = function(arg)
    local styles = ns.styles or {}
    if arg and styles[arg] then
        ns.db.display.style = arg
        Apply()
        ns.Print("style: " .. arg)
    else
        local names = {}
        for k in pairs(styles) do table.insert(names, k) end
        table.sort(names)
        ns.Print("styles: " .. table.concat(names, ", ") .. " (now: " .. ns.db.display.style .. ")")
    end
end

ns.commands.leeway = function()
    ns.db.leeway = not ns.db.leeway
    Apply()
    ns.Print("leeway while moving " .. (ns.db.leeway and "on." or "off."))
end

ns.commands.perf = function()
    perf = not perf
    if perf and not debugprofilestop then ns.Print("timing isn't available in this client.") perf = false return end
    ns.Print(perf and "perf on: anything of ours taking 1 ms or more prints here. /mpt perf again to stop."
        or "perf off.")
end

ns.commands.reset = function()
    ns.db.display.point = { unpack(ns.defaults.display.point) }
    ns.db.targetRange.point = { unpack(ns.defaults.targetRange.point) }
    ns.db.hits.point = { unpack(ns.defaults.hits.point) }
    ns.db.summary.point = { unpack(ns.defaults.summary.point) }
    ns.db.leveling.point = { unpack(ns.defaults.leveling.point) }
    ns.db.casts.point = { unpack(ns.defaults.casts.point) }
    ns.db.gold.point = { unpack(ns.defaults.gold.point) }
    Apply()
    ns.Print("positions reset.")
end

ns.commands.xp = function()
    ns.db.leveling.enabled = not ns.db.leveling.enabled
    if ns.ApplyAll then ns.ApplyAll() end
    ns.Print("leveling panel " .. (ns.db.leveling.enabled and "shown." or "hidden."))
end

ns.commands.bar = function()
    ns.db.casts.bar = not ns.db.casts.bar
    if ns.ApplyAll then ns.ApplyAll() end
    ns.Print("icon bar " .. (ns.db.casts.bar and "shown." or "hidden."))
end

ns.COMMAND_HELP = {
    "/mpt - settings window",
    "/mpt lock, /mpt unlock - lock or move the frames",
    "/mpt range - target distance settings",
    "/mpt xp - show or hide the leveling panel",
    "/mpt bar - show or hide the icon bar",
    "/mpt xpreset - start a new leveling session",
    "/mpt goldreset - start gold and gold per hour over (XP stays)",
    "/mpt pulls - your last 10 pull summaries",
    "/mpt reset - reset all positions",
    "/mpt style pips/bar/total/numbers - counter style",
    "/mpt leeway - range leeway while moving",
    "/mpt xpdebug, castdebug, hitdebug, lootdebug, golddebug, debug - print what the addon sees",
    "/mpt range debug - check target distance",
    "/mpt perf - print anything of ours that takes 1 ms or more",
}

ns.commands.help = function()
    for _, line in ipairs(ns.COMMAND_HELP) do ns.Print(line) end
end

SLASH_MAGEPULLTRACKER1 = "/mpt"
SLASH_MAGEPULLTRACKER2 = "/magepulltracker"
SlashCmdList.MAGEPULLTRACKER = function(msg)
    if not ns.db then return end
    if not ns.isMage then ns.Print("this addon is for mages.") return end
    local cmd, arg = strtrim(msg or ""):lower():match("^(%S*)%s*(.-)$")
    local fn = ns.commands[cmd ~= "" and cmd or "config"]
    if fn then fn(arg ~= "" and arg or nil) else ns.commands.help() end
end
