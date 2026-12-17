-- Mage Pull Tracker: sound alerts. Every enemy fighting you in Arcane
-- Explosion range ("full green"), an AoE that hit them all, and Frost Nova
-- missing one. Built-in sounds come from the game's SOUNDKIT table; any
-- sound registered with LibSharedMedia can be picked too.

local _, ns = ...

ns.SOUNDS = { "ready", "quest", "raid", "alarm" }
ns.SOUND_NAMES = { ready = "Ready check", quest = "Quest complete", raid = "Raid warning", alarm = "Alarm clock" }
local KIT = { ready = "READY_CHECK", quest = "IG_QUEST_LIST_COMPLETE", raid = "RAID_WARNING", alarm = "ALARM_CLOCK_WARNING_3" }
local GAP = 2   -- the same alert at most once every 2 s
local SM = "sm:"   -- saved values for SharedMedia sounds: "sm:" .. its name

-- the alert -> its built-in default, used when a SharedMedia sound is gone
local FALLBACK = { green = "greenSound", sweep = "sweepSound", nova = "novaSound" }

local function Media()
    return LibStub and LibStub("LibSharedMedia-3.0", true)
end

local function MediaName(sound)
    if type(sound) == "string" and sound:sub(1, #SM) == SM then return sound:sub(#SM + 1) end
end

-- A SharedMedia sound's file, or nil when it isn't registered (anymore).
local function MediaFile(name)
    local lsm = Media()
    if not lsm then return nil end
    local ok, file = pcall(lsm.Fetch, lsm, "sound", name, true)
    if ok and file and file ~= "" then return file end
end

-- Plays one sound value now. Returns true if it played.
local function Play(sound)
    local name = MediaName(sound)
    if name then
        local file = MediaFile(name)
        if not file or not PlaySoundFile then return false end
        return (pcall(PlaySoundFile, file, "Master"))
    end
    local id = KIT[sound] and SOUNDKIT and SOUNDKIT[KIT[sound]]
    if not id or not PlaySound then return false end
    return (pcall(PlaySound, id, "Master"))
end

local last = {}

-- Plays the alert's sound. A missing SharedMedia sound falls back to the
-- alert's default, so the alert still goes off. Returns true if it played.
function ns.PlayAlert(which, sound)
    local now = GetTime()
    if which and last[which] and now - last[which] < GAP then return false end
    local played = Play(sound)
    if not played and which and MediaName(sound) then
        local key = FALLBACK[which]
        played = key and Play(ns.defaults.alerts[key]) or false
    end
    if played and which then last[which] = now end
    return played
end

function ns.SoundName(sound)
    local name = MediaName(sound)
    if name then return name end
    return ns.SOUND_NAMES[sound] or tostring(sound)
end

-- Dropdown list: the built-ins, then every SharedMedia sound. A saved
-- SharedMedia sound that's no longer installed stays listed, marked.
function ns.SoundItems(current)
    local items = {}
    for _, v in ipairs(ns.SOUNDS) do items[#items + 1] = { value = v, text = ns.SOUND_NAMES[v] } end
    local lsm, seen = Media(), {}
    if lsm and lsm.List then
        local ok, names = pcall(lsm.List, lsm, "sound")
        if ok and type(names) == "table" then
            for _, name in ipairs(names) do
                if name ~= "None" and MediaFile(name) then
                    seen[name] = true
                    items[#items + 1] = { value = SM .. name, text = name .. " |cff7f9fbf(SharedMedia)|r" }
                end
            end
        end
    end
    local missing = MediaName(current)
    if missing and not seen[missing] then
        items[#items + 1] = { value = current, text = missing .. " |cff888888(not found)|r" }
    end
    return items
end

-- Settings preview: plays now, no spam guard.
function ns.PreviewSound(sound)
    if not Play(sound) then
        ns.Print(("the sound \"%s\" isn't available right now."):format(ns.SoundName(sound)))
    end
end

-- Full green: plays once when the last enemy steps into range.
local wasGreen = false
ns.OnReady(function()
    ns.OnScan(function(s)
        local a = ns.db.alerts
        -- Every counted enemy green, none gray (R13).
        local green = s.total >= a.greenMin and s["in"] == s.total and (s.unknown or 0) == 0
        if green and not wasGreen and a.green then ns.PlayAlert("green", a.greenSound) end
        wasGreen = green
    end)
end)
