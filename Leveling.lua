-- Mage Pull Tracker: leveling panel. XP per hour, time to level, kills and
-- pulls left, XP per pull, session XP and time, net gold and gold per hour,
-- and the XP of each pull for the summary. Four looks here (the Classic
-- pack): Classic, Classic wide, Mini dashboard and Icons (saved as "inline"
-- and "modern"). HUD.lua adds Ledger, Panel and Dock strip, drawn with the
-- parts this file hands it (ns.LevelingParts). The panel can be switched
-- off; the pull XP line works either way.

local _, ns = ...

local TAU = 1800            -- XP/h: each gain fades with this time constant (s), same as LaguneXP
local AFTER_COMBAT = 2      -- XP this long after a fight still belongs to it
local KILL_AVG, PULL_AVG = 20, 10   -- recent kills / pulls the averages use
local RELOG_GAP = 15 * 60   -- a login this soon after logging out continues the session (1.1.0-test13)
local LINE_KEYS = { "xph", "ttl", "tlevel", "kills", "pulls", "xppull", "kph", "kpp", "sxp", "stime", "gold", "gph", "glevel", "bar" }
ns.LEVEL_LINES = LINE_KEYS
ns.LEVEL_LINE_NAMES = {
    xph = "XP per hour", ttl = "Time to level", tlevel = "Time on this level", kills = "Kills left", pulls = "Pulls left",
    xppull = "XP per pull", kph = "Kills per hour", kpp = "Kills per pull", sxp = "Session XP", stime = "Session time", gold = "Session gold",
    gph = "Gold per hour", glevel = "Gold this level", bar = "XP bar",
}

local cdb          -- per character saved data
local S            -- the session (cdb.session)
local last = {}    -- last XP reading: xp, max, level
local pull         -- XP of the current or just finished fight: { xp, kills, open }
local combatEndedAt = -100
local fighting = false   -- between PLAYER_REGEN_DISABLED and _ENABLED
local debugXP = false
ns.xpState = "ok"  -- ok / hidden (the game hides XP) / max (nothing to gain) / missing

---------------------------------------------------------------------------
-- Formatting
---------------------------------------------------------------------------

local function Num(n)
    local s = tostring(math.floor(math.abs(n) + 0.5))
    s = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return (n < 0 and "-" or "") .. s
end
ns.FormatNumber = Num

local function Duration(sec)
    sec = math.max(0, math.floor(sec + 0.5))
    local h, m, s = math.floor(sec / 3600), math.floor(sec % 3600 / 60), sec % 60
    if h > 0 then return ("%dh %dm"):format(h, m) end
    if m > 0 then return ("%dm %ds"):format(m, s) end
    return ("%ds"):format(s)
end

-- Copper is dropped once there's gold in the amount ("4g 96s").
-- With colored on, the numbers (and sign) are green for a gain and red for
-- a loss. Each number gets its own color code: the coin letters' colors end
-- with |r, which would cut a single outer color short.
local GAIN, LOSS = "ff55dd55", "ffff6666"
local function Coins(copper, sign, colored)
    local neg = copper < 0
    copper = math.floor(math.abs(copper) + 0.5)
    local tint = colored and copper > 0 and (neg and LOSS or GAIN) or nil
    local function n(x) return tint and ("|c%s%s|r"):format(tint, x) or tostring(x) end
    local g, s, c = math.floor(copper / 10000), math.floor(copper % 10000 / 100), copper % 100
    local parts = {}
    if g > 0 then table.insert(parts, n(g) .. "|cffffd100g|r") end
    if s > 0 then table.insert(parts, n(s) .. "|cffc7c7cfs|r") end
    if (c > 0 and g == 0) or #parts == 0 then table.insert(parts, n(c) .. "|cffeda55fc|r") end
    local prefix = neg and "-" or (sign and copper > 0 and "+" or "")
    if prefix ~= "" then prefix = n(prefix) end
    return prefix .. table.concat(parts, " ")
end
ns.Coins = Coins

---------------------------------------------------------------------------
-- Reading the game (hidden answers give nil)
---------------------------------------------------------------------------

-- Returns xp, max, level, or nil plus the reason.
local function ReadXP()
    local xp, a = ns.Ask(UnitXP, "player")
    local max, b = ns.Ask(UnitXPMax, "player")
    if a == "hidden" or b == "hidden" then return nil, nil, nil, "hidden" end
    if type(xp) ~= "number" or type(max) ~= "number" then return nil, nil, nil, "missing" end
    if max <= 0 then return nil, nil, nil, "max" end
    local level = ns.Ask(UnitLevel, "player")
    return xp, max, (type(level) == "number" and level > 0) and level or nil
end

local function ReadMoney()
    local m = ns.Ask(GetMoney)
    return type(m) == "number" and m or nil
end

-- Gold earned on the level you're on, kept per character across sessions
-- and started over at each level-up. Every gain in money counts, spending
-- doesn't (a trainer visit right after a level-up isn't a loss on the new
-- level), plus what the items you loot are worth (see "Looted items"
-- below). A level this addon first meets partway through counts from then
-- (partial), and the level-up recap leaves its gold out.
--
-- A money reading of 0 isn't trusted as a starting point (test13): if the
-- game ever reports 0 for a moment (loading, login), the jump back to your
-- real balance would otherwise count as income. A gain from a true 0
-- balance is missed instead (a brand-new character's first coins, or
-- coin after spending everything). The last GOLD_LOG_MAX counted gains
-- and skips are kept for /mpt golddebug.
local LEVEL_GOLD_VERSION = 3          -- older records (test9 to test13) start over
local GOLD_LOG_MAX = 30

local function GoldLog(g, kind, from, to)
    g.log = g.log or {}
    table.insert(g.log, { t = time(), k = kind, a = from, b = to })
    while #g.log > GOLD_LOG_MAX do table.remove(g.log, 1) end
end

-- gid: the record's own number, so loot waiting for its price finds its
-- record after a /reload even while the level reads as unknown (1.1.2).
local function StartLevelGold(level, partial)
    cdb.levelSeq = (cdb.levelSeq or 0) + 1
    cdb.levelGold = { v = LEVEL_GOLD_VERSION, level = level, earned = 0, last = ReadMoney(), partial = partial or nil,
                      items = 0, pool = 0, offset = 0, coin = 0, gid = cdb.levelSeq }
end

-- Returns the record, the gain it counted, and a gain it skipped (from a
-- 0 reading), so a vendor sale is matched only against what was counted.
local function CountLevelGold()
    local g = cdb and cdb.levelGold
    local m = ReadMoney()
    if not (g and m) then return g, 0, 0 end
    local gain, skipped = 0, 0
    if g.last and g.last > 0 and m > g.last then
        gain = m - g.last
        g.earned = (g.earned or 0) + gain
        GoldLog(g, "gain", g.last, m)
    elseif g.last and g.last > 0 and m == 0 then
        GoldLog(g, "zero", g.last, 0)
    elseif g.last == 0 and m > 0 then
        skipped = m
        GoldLog(g, "skip", 0, m)
    end
    g.last = m
    return g, gain, skipped
end

-- Rested XP left, or nil when the game hides it. nil from the game itself
-- means no rested; a hidden answer used to read as 0 too, an empty pool
-- (fixed in 1.1.0-test15, Astra's review).
local function RestedRaw()
    local r, why = ns.Ask(GetXPExhaustion)
    if why == "hidden" or why == "error" then return nil end
    if r == nil then return 0 end
    return type(r) == "number" and r or nil
end
local function Rested() return RestedRaw() or 0 end
local lastRested   -- rested pool at the last XP reading

---------------------------------------------------------------------------
-- Session and averages
---------------------------------------------------------------------------

-- afk: seconds paused so far, afkSince: when the current pause began
-- (1.1.0-test8, "Pause while AFK"). coin: coin looted this session (for
-- "Looted only"). gold0: the gold frame's own starting point after its
-- reset (nil = the session start).
local RecheckMoney   -- below, with the money events

local function NewSession()
    local t = time()
    cdb.session = { start = t, xp = 0, rateW = 0, rateAt = t, kills = {}, pulls = {}, money0 = ReadMoney(), loot = { items = 0, pool = 0, offset = 0 },
                    killBase = 0, level = { at = t, base = 0, xp = 0, pulls = 0 }, afk = 0, coin = 0 }
    S = cdb.session
    -- a 0 at the start may just be the game not having your money yet:
    -- look again shortly (a character that really has 0 stays at 0)
    if (S.money0 or 0) == 0 then RecheckMoney() end
end

-- Active time (1.1.0-test8). With "Pause while AFK" on, the time you're
-- flagged AFK doesn't count: the session clock stops, so session time,
-- kills / hour and gold / hour use active time and XP / hour doesn't fade
-- during the break. Clock(t) is wall time minus the pauses so far; it
-- stands still while AFK. The minutes before the game sets the flag still
-- count (the game decides when you're AFK).
local function Paused(t)
    if not S then return 0 end
    return (S.afk or 0) + (S.afkSince and math.max(0, t - S.afkSince) or 0)
end
local function Clock(t) return t - Paused(t) end
local function Active(t) return math.max(0, Clock(t) - S.start) end

-- Start or end a pause (t: wall time).
local function SetAFK(on, t)
    if not S then return end
    t = t or time()
    if on and not S.afkSince then
        S.afkSince = t
    elseif not on and S.afkSince then
        S.afk = (S.afk or 0) + math.max(0, t - S.afkSince)
        S.afkSince = nil
    end
end
-- UnitIsAFK is readable on Forever (Seb's R1, 2026-12-10). Turning the
-- setting off ends a pause in progress.
local function CheckAFK()
    if not (S and ns.db) then return end
    SetAFK(ns.db.leveling.afkPause and ns.Ask(UnitIsAFK, "player") == true)
end
function ns.SessionPaused() return S and S.afkSince ~= nil end

-- The XP/h sum fades over active time: decay it up to now. rateAt is on
-- the active clock (the same as wall time until the first pause).
local function Decay(t)
    local c = Clock(t)
    local dt = c - (S.rateAt or c)
    if dt > 0 then S.rateW = (S.rateW or 0) * math.exp(-dt / TAU) end
    S.rateAt = c
end

-- XP per hour. Early in a session it's a plain average; later, recent
-- gains count most, so it drops when you stop instead of freezing.
function ns.XPPerHour()
    if not S then return 0 end
    local t = time()
    Decay(t)
    local played = math.max(Active(t), 60)
    return S.rateW / (TAU * (1 - math.exp(-played / TAU))) * 3600
end

local function Push(list, v, cap)
    table.insert(list, v)
    while #list > cap do table.remove(list, 1) end
end

local function Average(list)
    if not list or #list == 0 then return nil end
    local sum = 0
    for i = 1, #list do sum = sum + list[i] end
    return sum / #list
end
local function Median(list)
    if not list or #list == 0 then return nil end
    local t = {}
    for i = 1, #list do t[i] = list[i] end
    table.sort(t)
    local n = #t
    if n % 2 == 1 then return t[(n + 1) / 2] end
    return (t[n / 2] + t[n / 2 + 1]) / 2
end

-- XP per kill: the median of recent kills, rested bonus taken out. Mobs
-- dying together can arrive as one XP update (Seb's log: +593, +593, +275
-- for 5 kills of ~296). Those gains are split before the median: the
-- smallest normal gain is the unit (gains under 40% of the median, like a
-- low-level add, don't count as the unit), and a gain within 0.2 of 2x,
-- 3x... that unit counts as that many kills. A single tougher mob at 1.5x
-- stays one kill.
local function SplitKills(list)
    local mid = Median(list)
    if not mid or mid <= 0 then return list end
    local unit
    for i = 1, #list do
        local v = list[i]
        if v >= mid * 0.4 and (not unit or v < unit) then unit = v end
    end
    if not unit or unit <= 0 then return list end
    local out = {}
    for i = 1, #list do
        local v = list[i]
        local ratio = v / unit
        local k = math.floor(ratio + 0.5)
        if k >= 2 and math.abs(ratio - k) <= 0.2 then
            for _ = 1, k do out[#out + 1] = v / k end
        else
            out[#out + 1] = v
        end
    end
    return out
end
ns.SplitKills = SplitKills

function ns.KillXP() return S and Median(SplitKills(S.kills)) end
ns.AvgKillXP = ns.KillXP
-- XP per pull: average of recent pulls, rested bonus taken out.
function ns.AvgPullXP() return S and Average(S.pulls) end

-- Kills (or pulls) to level at `per` base XP each. Rested XP doubles each
-- gain until the pool runs out.
local function Left(per)
    if not per or per <= 0 or not last.xp then return nil end
    local rem = last.max - last.xp
    local rested = RestedRaw() or 0
    if rested <= 0 then return math.ceil(rem / per) end
    if rem <= 2 * rested then return math.ceil(rem / (2 * per)) end
    return math.ceil((rem - rested) / per)
end
function ns.LevelLeft() return Left(ns.KillXP()) end

---------------------------------------------------------------------------
-- Looted items: what the items you loot are worth goes into Gold and Gold
-- this level (LaguneXP style), at the vendor price, or Auctionator's price
-- when that option is on and it has one. Selling them at a vendor later
-- isn't counted twice: vendor sales first pay off the looted items' vendor
-- value (see Sale), only the rest is new income.
--
-- What counts: every "You receive loot: ..." line the game sends you
-- (CHAT_MSG_LOOT, read with the game's own LOOT_ITEM_SELF patterns), i.e.
-- the item really went into your bags: corpses, herbs, ore, skinning,
-- containers. Conjured items ("You create") and quest rewards ("You
-- receive item") use other patterns and don't count. Each chat line has a
-- line ID; a line that arrives twice is counted once. (test15: the loot
-- window slots used before missed an item now and then on Forever.)
-- Looted coin is just money coming in.
---------------------------------------------------------------------------

local Refresh   -- panel redraw, below

local merchantOpen = false
local moneyLast                    -- money at the last PLAYER_MONEY we saw
local debugLoot = false

-- items: what looted items are worth (Auctionator or vendor price)
-- pool:   their vendor value not yet matched by a sale at a vendor
-- offset: coin from vendor sales already counted as looted items
local function LootTotals()
    if not S then return nil end
    S.loot = S.loot or {}
    local t = S.loot
    t.items, t.pool, t.offset = t.items or 0, t.pool or 0, t.offset or 0
    return t
end

local function ItemsWorth(t) return t and ((t.items or 0) - (t.offset or 0)) or 0 end

-- Item info, or nil while the game hasn't loaded it yet. GetItemInfo's 3rd
-- value is the quality, 11th the vendor price, 12th the item class, 14th
-- how it binds (documented values; on Forever the vendor price is checked,
-- the others wait for Seb's R5 /run).
local function ItemInfo(link)
    local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if type(f) ~= "function" then return nil end
    local ok, name, _, quality, _, _, _, _, _, _, _, sell, class, _, bind = pcall(f, link)
    if not ok or name == nil or ns.IsHidden(name) then return nil end   -- not cached yet
    local function n(x) return (type(x) == "number" and not ns.IsHidden(x)) and x or nil end
    return { vendor = n(sell) or 0, quality = n(quality), class = n(class), bind = n(bind) }
end

-- Auctionator's public API (Auctionator.API.v1). By link first (keeps
-- random-suffix greens apart), by item ID if that call isn't there.
local function AuctionPrice(link)
    local api = type(Auctionator) == "table" and type(Auctionator.API) == "table" and Auctionator.API.v1
    if type(api) ~= "table" then return nil end
    local p
    if type(api.GetAuctionPriceByItemLink) == "function" then
        local ok, v = pcall(api.GetAuctionPriceByItemLink, ns.name, link)
        if ok then p = v end
    end
    local id = tonumber(link:match("item:(%d+)"))
    if p == nil and id and type(api.GetAuctionPriceByItemID) == "function" then
        local ok, v = pcall(api.GetAuctionPriceByItemID, ns.name, id)
        if ok then p = v end
    end
    if type(p) ~= "number" or ns.IsHidden(p) or p <= 0 then return nil end
    return p
end

-- Items the auction house won't take stay at the vendor price even with
-- Auctionator's prices on (1.1.0-test8, Seb's call): greys, Bind on Pickup
-- and quest-bound items. Returns why, or nil for an item that can be sold
-- there. A quest-type item that isn't bound trades like any other
-- (1.1.0-test14: Dire Maul's The Emerald Dream is class 12, bind 0, vendor
-- price 0, Auctionator 50g 36s 8c, Seb's /run; test8 to test13 counted it 0).
local ENUM_BIND = type(Enum) == "table" and type(Enum.ItemBind) == "table" and Enum.ItemBind or {}
local BIND_PICKUP, BIND_QUEST = ENUM_BIND.OnAcquire or 1, ENUM_BIND.Quest or 4
local function NotForAH(info)
    if info.quality == 0 then return "grey" end
    if info.bind == BIND_PICKUP then return "Bind on Pickup" end
    if info.bind == BIND_QUEST then return "quest item" end
end
ns.NotForAH = NotForAH

-- Adds one looted stack, priced, to the session (t) and the level record
-- (g) it was looted in. info nil: the item never loaded, counts 0. quiet:
-- no redraw here (a batch of waiting items redraws once, after their held
-- sale coin is matched; 1.1.0-test16, Astra's review of test15).
local function AddItem(link, count, t, g, info, note, quiet)
    local each, from
    if info and ns.db.leveling.itemAH then
        local why = NotForAH(info)
        if why then from = "vendor, " .. why
        else each = AuctionPrice(link); from = each and "Auctionator" end
    end
    if not each then
        if not info then each, from = 0, note or "no price (item info didn't load)"
        else each = info.vendor; from = from or (info.vendor > 0 and "vendor" or "no price") end
    end
    local vend = info and info.vendor or 0
    local value = each * count
    t.items, t.pool = (t.items or 0) + value, (t.pool or 0) + vend * count
    if g then g.items, g.pool = (g.items or 0) + value, (g.pool or 0) + vend * count end
    if debugLoot then
        ns.Print(("loot: %s x%d = %s (%s%s)"):format(link, count, Coins(value), from,
            each > 0 and count > 1 and (", " .. Coins(each) .. " each") or ""))
    end
    if not quiet then Refresh() end
    return value
end

-- Item info can be late the first time an item is seen. The item waits
-- (1.1.0-test8) until the game sends its info (GET_ITEM_INFO_RECEIVED, or
-- a check once a second), then counts at its price into the session and
-- level it was looted in. After WAIT_MAX seconds of waiting (online; the
-- seconds carry over a /reload or relog) it counts 0 and /mpt lootdebug
-- says so. (Before test8: 4 tries 0.5 s apart, then 0.)
--
-- A waiting item remembers the gold period it was looted in (the gold
-- reset's number, S.goldResets), so one priced after a reset counts before
-- it. Each waiting item has a receipt number (cdb.lootSeq). Items still
-- waiting at logout or /reload are saved with the session and picked back
-- up at the next login.
--
-- A vendor sale can beat a waiting item's price: the item may be what was
-- sold. The sale coin no counted loot matched is held in a small ordered
-- list per record (rec.sales, saved with it): the coin, the gold period of
-- the sale, and the newest receipt waiting at that sale (seq). An item
-- priced later takes held coin from the oldest sales made while it waited
-- (seq >= its receipt), up to its own vendor value, the same loot-first
-- rule as MatchSale. Held coin no waiting item can match is dropped.
-- (1.1.0-test16, Astra's review of test15: test15 pooled it in memory, so
-- a reset, reload or relog before the price came in counted it wrong.)
local WAIT_MAX = 60
local waiting = {}
local polling = false
local TryWaiting

-- The gold period now: 0 before any gold reset, else the reset's number
-- (-1 for a reset saved by test9 to test15, which had no number).
local function GoldPeriod()
    if not (S and S.gold0) then return 0 end
    return S.gold0.id or -1
end

local function NextReceipt()
    if not cdb then return 0 end
    cdb.lootSeq = (cdb.lootSeq or 0) + 1
    return cdb.lootSeq
end

-- The oldest and newest receipt still waiting to count toward rec.
local function WaitingRange(rec)
    local lo, hi
    for _, w in ipairs(waiting) do
        if w.t == rec or w.g == rec then
            if not lo or w.n < lo then lo = w.n end
            if not hi or w.n > hi then hi = w.n end
        end
    end
    return lo, hi
end

-- Drops held coin that no waiting item can match any more.
local function Prune(rec)
    if type(rec) ~= "table" or rec.sales == nil then return end
    local lo = WaitingRange(rec)
    local keep = {}
    if lo and type(rec.sales) == "table" then
        for _, e in ipairs(rec.sales) do
            if type(e) == "table" and type(e.c) == "number" and type(e.seq) == "number" and e.c > 0 and e.seq >= lo then
                keep[#keep + 1] = e
            end
        end
    end
    rec.sales = #keep > 0 and keep or nil
end

-- Sale coin nothing counted could match: held for the items waiting now.
-- retire: coin from a sale that went into a 0 starting point (see Retire):
-- when it matches, the item's vendor value leaves the pool and nothing is
-- offset (1.1.2, Astra's review of 1.1.1).
local function Hold(rec, coin, retire)
    if not rec or coin <= 0 then return end
    local _, hi = WaitingRange(rec)
    if not hi then return end
    if type(rec.sales) ~= "table" then rec.sales = {} end
    table.insert(rec.sales, { c = coin, seq = hi, pid = (S and rec == S.loot) and GoldPeriod() or nil,
                              r = retire and true or nil })
end

-- A waiting item (receipt n, vendor value vend) just counted: it takes
-- held coin from the sales made while it waited, oldest first. Coin from a
-- sale before the gold reset also goes into the reset's starting point,
-- like a pre-reset item's value does. Retire coin (r) only takes the
-- vendor value out of the pool: that coin was never counted as income.
local function MatchHeld(rec, n, vend)
    local list = rec and rec.sales
    if type(list) ~= "table" or vend <= 0 then return 0 end
    local used = 0
    for _, e in ipairs(list) do
        if type(e) == "table" and type(e.c) == "number" and type(e.seq) == "number" and e.seq >= n and e.c > 0 then
            local o = math.min(e.c, vend - used, rec.pool or 0)
            if o <= 0 then break end
            e.c = e.c - o
            rec.pool = (rec.pool or 0) - o
            used = used + o
            if not e.r then
                rec.offset = (rec.offset or 0) + o
                if S and rec == S.loot and S.gold0 and e.pid ~= GoldPeriod() then
                    S.gold0.offset = (S.gold0.offset or 0) + o
                end
            end
        end
    end
    if used > 0 and cdb and rec == cdb.levelGold then GoldLog(rec, "late", used) end
    return used
end

-- A waiting item was just counted (value: what it counted as).
local function Settle(w, info, value)
    local vend = (info and info.vendor or 0) * w.count
    MatchHeld(w.t, w.n, vend)
    MatchHeld(w.g, w.n, vend)
    -- priced after the gold frame's reset: it belongs before the reset
    if S and w.t == S.loot and S.gold0 and w.period ~= GoldPeriod() then
        S.gold0.items = (S.gold0.items or 0) + (value or 0)
    end
end
local function KeepChecking()
    if #waiting > 0 and not polling then
        polling = true
        C_Timer.After(1, function() polling = false; TryWaiting() end)
    end
end
-- quiet: the caller redraws (a vendor sale matches its coin first).
TryWaiting = function(id, failed, quiet)
    local touched = {}
    for i = #waiting, 1, -1 do   -- newest first: they can match the fewest sales
        local w = waiting[i]
        if not id or w.id == id then
            local info = ItemInfo(w.link)
            if info then
                table.remove(waiting, i)
                Settle(w, info, AddItem(w.link, w.count, w.t, w.g, info, nil, true))
                touched[w.t], touched[w.g or w.t] = true, true
            elseif failed or GetTime() - w.at >= WAIT_MAX then
                table.remove(waiting, i)
                w.t.lost = (w.t.lost or 0) + 1
                Settle(w, nil, AddItem(w.link, w.count, w.t, w.g, nil, failed and "no price: the game has no info for it"
                    or "no price: its item info didn't load within a minute", true))
                touched[w.t], touched[w.g or w.t] = true, true
            end
        end
    end
    if next(touched) then
        for rec in pairs(touched) do Prune(rec) end
        if not quiet then Refresh() end
    end
    KeepChecking()
end
function ns.LootWaiting() return #waiting end

-- n, waited: a saved item's receipt and the seconds it has waited.
local function Queue(link, count, t, g, period, n, waited)
    local id = tonumber(link:match("item:(%d+)"))
    waiting[#waiting + 1] = { link = link, count = count, t = t, g = g, id = id, at = GetTime() - (waited or 0),
                              period = period, n = n or NextReceipt() }
    if id and C_Item and type(C_Item.RequestLoadItemDataByID) == "function" then pcall(C_Item.RequestLoadItemDataByID, id) end
    KeepChecking()
end

local function CountItem(link, count)
    local t = LootTotals()
    if not t then return end
    local g = cdb and cdb.levelGold
    local info = ItemInfo(link)
    if info then AddItem(link, count, t, g, info) return end
    if debugLoot then ns.Print(("loot: %s x%d waits for its item info"):format(link, count)) end
    Queue(link, count, t, g, GoldPeriod())
end

-- Logout or /reload: one more look, then what's still waiting goes into the
-- session's saved data (test15). mine: it belongs to this session (not one
-- reset since); level: the level record it counts toward; n: its receipt;
-- pid: its gold period; waited: seconds waited so far (test16).
local function SaveWaiting()
    if not S then return end
    if #waiting > 0 then TryWaiting() end
    local keep = {}
    local now = GetTime()
    for _, w in ipairs(waiting) do
        keep[#keep + 1] = { link = w.link, count = w.count, level = w.g and w.g.level or nil, gid = w.g and w.g.gid or nil,
                            pid = w.period, mine = (w.t == S.loot), n = w.n, waited = math.max(0, now - w.at) }
    end
    LootTotals().pending = #keep > 0 and keep or nil
end

-- Next login: saved items wait again. They count toward the session when it
-- carried on (resumed), and toward the level record when it's the same
-- level; after a new session only the level record gets them. One with
-- neither is dropped (test16). Held sale coin no restored item can match
-- is dropped too.
--
-- The level record: the same record (gid, 1.1.2) or, for saves without
-- one, the same level.
local function SameLevelRecord(g, e)
    if not g then return nil end
    if e.gid ~= nil and g.gid ~= nil then return g.gid == e.gid and g or nil end
    return (e.level ~= nil and g.level == e.level) and g or nil
end

-- The gold period of an item saved by test15, which kept the reset's clock
-- time (period) instead of its number: false was before any reset, the
-- current reset's time is now, any other time an older reset. Equal times
-- for two old resets can't be told apart (1.1.2, Astra's G4: a pre-reset
-- item counted in the new period).
local function SavedPeriod(e)
    if type(e.pid) == "number" then return e.pid end
    if e.period == false then return 0 end
    local now = S and S.gold0 and S.gold0.at
    if type(e.period) == "number" and now and e.period ~= now then return -2 end
    return GoldPeriod()
end

local function RestoreWaiting(old, resumed)
    local loot = type(old) == "table" and type(old.loot) == "table" and old.loot or nil
    local pend = loot and loot.pending
    if loot then loot.pending = nil end
    local g = cdb and cdb.levelGold
    if type(pend) == "table" then
        for _, e in ipairs(pend) do
            if type(e) == "table" and type(e.link) == "string" and type(e.count) == "number" then
                local mine = resumed and e.mine and true or false
                local lg = SameLevelRecord(g, e)
                if mine or lg then
                    local n = (type(e.n) == "number" and e.n > 0) and e.n or nil
                    if n and cdb and n > (cdb.lootSeq or 0) then cdb.lootSeq = n end
                    local pid = SavedPeriod(e)
                    local waited = (type(e.waited) == "number" and e.waited > 0) and e.waited or 0
                    Queue(e.link, e.count, mine and LootTotals() or {}, lg, pid, n, waited)
                    if debugLoot then ns.Print(("loot: %s x%d waits for its item info (from before the reload)"):format(e.link, e.count)) end
                end
            end
        end
    end
    Prune(S and S.loot)
    Prune(g)
end

-- A game format string as a Lua pattern: everything matched as written,
-- %s captures text, %d a number. Positional forms (%1$s) are handled for
-- other locales.
local function FormatPattern(fmt)
    local p = fmt:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
    p = p:gsub("%%%%%d*%%?%$?s", "(.+)"):gsub("%%%%%d*%%?%$?d", "(%%d+)")
    return p
end

-- The game's loot line ("You receive loot: %s", "...: %sx%d") as an
-- anchored pattern: %s captures the item link, %d the count.
local function LootPattern(fmt)
    if type(fmt) ~= "string" or ns.IsHidden(fmt) or fmt == "" then return nil end
    return "^" .. FormatPattern(fmt) .. "$"
end

-- The several-items pattern goes first: the single one would read "x3" as
-- part of the link.
local lootPatterns
local function ParseLoot(msg)
    if not lootPatterns then
        lootPatterns = {}
        local fmts = { LOOT_ITEM_SELF_MULTIPLE, LOOT_ITEM_SELF }
        for i = 1, 2 do   -- not ipairs: a missing first string must not skip the second (test15)
            local p = LootPattern(fmts[i])
            if p then lootPatterns[#lootPatterns + 1] = p end
        end
    end
    for _, p in ipairs(lootPatterns) do
        local a, b = msg:match(p)
        if a then
            local link, count = a, b
            if b and not a:find("item:", 1, true) then link, count = b, a end   -- count first in this locale
            if not link:find("item:", 1, true) then return nil end
            count = tonumber(count)
            return link, (count and count > 0) and count or 1
        end
    end
end

-- Chat line IDs already counted (the last SEEN_MAX), so a line the game
-- sends twice isn't counted twice.
local SEEN_MAX = 50
local seenLines, seenOrder = {}, {}
local function SeenBefore(id)
    if ns.IsHidden(id) or type(id) ~= "number" then return false end
    if seenLines[id] then return true end
    seenLines[id] = true
    seenOrder[#seenOrder + 1] = id
    if #seenOrder > SEEN_MAX then seenLines[table.remove(seenOrder, 1)] = nil end
    return false
end

local function LootMessage(msg, lineID)
    if ns.IsHidden(msg) or type(msg) ~= "string" then
        if debugLoot then ns.Print("loot: a loot message was hidden from addons, not counted") end
        return
    end
    local link, count = ParseLoot(msg)
    if not link then return end          -- conjured, quest reward, someone else's loot
    if SeenBefore(lineID) then
        if debugLoot then ns.Print(("loot: %s came twice (chat line %s), counted once"):format(link, tostring(lineID))) end
        return
    end
    CountItem(link, count)
end

-- Coin you loot (1.1.0-test8, for "Looted only"): the game's money lines
-- (CHAT_MSG_MONEY, readable on Forever: "You loot 13 Silver, 35 Copper",
-- Seb's R2), matched with its YOU_LOOT_MONEY and LOOT_MONEY_SPLIT strings
-- like the loot lines. The amount is read with the game's GOLD_AMOUNT,
-- SILVER_AMOUNT and COPPER_AMOUNT words ("%d Gold"; English if one is
-- missing). A line that arrives twice (same chat line ID) counts once.
local COIN_UNITS = { { "GOLD_AMOUNT", "%d Gold", 10000 }, { "SILVER_AMOUNT", "%d Silver", 100 }, { "COPPER_AMOUNT", "%d Copper", 1 } }
local coinUnits, coinLines
local function CoinValue(text)
    if not coinUnits then
        coinUnits = {}
        for _, u in ipairs(COIN_UNITS) do
            local fmt = _G[u[1]]
            if type(fmt) ~= "string" or ns.IsHidden(fmt) or not fmt:find("%d", 1, true) then fmt = u[2] end
            coinUnits[#coinUnits + 1] = { FormatPattern(fmt), u[3] }
        end
    end
    local total, found = 0, false
    for _, u in ipairs(coinUnits) do
        local n = tonumber(text:match(u[1]))
        if n then total, found = total + n * u[2], true end
    end
    return found and total or nil
end
ns.CoinValue = CoinValue

local function ParseCoin(msg)
    if not coinLines then
        coinLines = {}
        local fmts = { LOOT_MONEY_SPLIT, YOU_LOOT_MONEY }
        for i = 1, 2 do   -- not ipairs: a missing first string must not skip the second (test15)
            local p = LootPattern(fmts[i])
            if p then coinLines[#coinLines + 1] = p end
        end
    end
    for _, p in ipairs(coinLines) do
        local amount = msg:match(p)
        if amount then return CoinValue(amount) end
    end
end

local function CoinMessage(msg, lineID)
    if ns.IsHidden(msg) or type(msg) ~= "string" then
        if debugLoot then ns.Print("loot: a money line was hidden from addons, not counted") end
        return
    end
    local copper = ParseCoin(msg)
    if not copper then
        if debugLoot then ns.Print("loot: a money line we couldn't read, not counted: " .. msg) end
        return
    end
    if SeenBefore(lineID) then
        if debugLoot then ns.Print(("loot: money line %s came twice, counted once"):format(tostring(lineID))) end
        return
    end
    S.coin = (S.coin or 0) + copper
    local g = cdb and cdb.levelGold
    if g then g.coin = (g.coin or 0) + copper end
    if debugLoot then ns.Print("loot: coin " .. Coins(copper)) end
    Refresh()
end

-- Coin from selling at a vendor first pays off the looted items already
-- counted at vendor price (so vendoring your loot isn't counted twice);
-- only the rest is new income.
local function MatchSale(rec, gain)
    local o = math.min(gain, rec.pool or 0)
    rec.pool, rec.offset = (rec.pool or 0) - o, (rec.offset or 0) + o
    return o
end

-- A vendor sale. gainT: the coin the session saw; gainG: what Gold this
-- level counted (they differ after a 0 reading, see OnMoney).
local function Sale(gainT, gainG)
    if #waiting > 0 then TryWaiting(nil, nil, true) end   -- price what's waiting first (test15)
    local t = LootTotals()
    if t and gainT > 0 then Hold(t, gainT - MatchSale(t, gainT)) end
    local g = cdb and cdb.levelGold
    if g and gainG > 0 then
        local o = MatchSale(g, gainG)
        GoldLog(g, "sale", gainG, o)
        Hold(g, gainG - o)
    end
end

-- A starting point that was 0 became real at an open vendor (a character
-- that really had 0 sold something): the sale's coin went into the
-- starting point, so the loot it sold must not be matched again by a
-- later sale. Its vendor value leaves the pool; nothing is offset
-- (test16, Astra's review of test15). The sale can beat the price of the
-- item it sold: what the pool can't cover yet is held (retire) for the
-- items still waiting, so a later sale of old stock isn't matched against
-- loot that's already gone (1.1.2, Astra's G1).
local function Retire(rec, coin)
    if not (rec and coin and coin > 0) then return end
    local o = math.min(coin, math.max(0, rec.pool or 0))
    rec.pool = (rec.pool or 0) - o
    Hold(rec, coin - o, true)
end

-- A 0 (or unreadable) gold starting point is only a placeholder: the first
-- non-zero reading becomes the start (test15, Astra's review; the rule Gold
-- this level has used since 1.0.1-test13). The game may read 0 for a moment
-- at login, and the jump to your real balance isn't income. A character
-- that really starts at 0 misses its first coins in Net (Looted only still
-- counts them from chat), and a sale from 0 isn't counted twice. Returns
-- whether the starting point in use (the gold reset's, or the session's)
-- was set just now.
local function SettleBase(m)
    if not (S and type(m) == "number" and m > 0) then return false end
    local rebased = false
    if not (S.money0 and S.money0 > 0) then S.money0 = m; rebased = S.gold0 == nil end
    if S.gold0 and not (S.gold0.money and S.gold0.money > 0) then S.gold0.money = m; rebased = true end
    return rebased
end

-- moneyLast is a 0 the game sent as a money change after a real balance:
-- you spent everything, so a sale from it is matched (test16). A 0 read at
-- login or before the start is set stays untrusted.
local moneyTrust = false

-- Every PLAYER_MONEY: level gold, and vendor sales.
local function OnMoney()
    local m = ReadMoney()
    local rebased = SettleBase(m)
    local gain = 0
    if m and moneyLast and (moneyLast > 0 or moneyTrust) and m > moneyLast then gain = m - moneyLast end
    if m then
        moneyLast = m
        local base = S.gold0 and S.gold0.money or S.money0
        moneyTrust = m == 0 and (base or 0) > 0
        S.zero = moneyTrust or nil   -- kept for a /reload (1.1.2, Astra's G2)
    end
    local g, gainG, skipped = CountLevelGold()
    if not merchantOpen then return end
    -- price what's waiting first, so a retire takes their value (1.1.2)
    if (rebased or skipped > 0) and #waiting > 0 then TryWaiting(nil, nil, true) end
    -- the sale's part of the new start: the gain over a known last reading,
    -- else all of it (from 0)
    if rebased then Retire(LootTotals(), gain > 0 and gain or m); gain = 0 end
    if skipped > 0 then Retire(g, skipped) end
    if gain > 0 or gainG > 0 then Sale(gain, gainG) end
end

-- A 0 (or unreadable) reading at login, a new session or a gold reset may
-- just be the game not having your money yet: look again in 2 s. A real
-- balance then sets every reference still at 0 together: the starting
-- point, the sale tracker and Gold this level's last reading (test16: the
-- sale tracker stayed at 0, so the first sale wasn't matched).
RecheckMoney = function()
    C_Timer.After(2, function()
        if not S then return end
        local m = ReadMoney()
        if not (m and m > 0) then return end
        SettleBase(m)
        if moneyLast == nil or (moneyLast == 0 and not moneyTrust) then moneyLast, moneyTrust = m, false end
        if not moneyTrust then S.zero = nil end
        local g = cdb and cdb.levelGold
        if g and not (g.last and g.last > 0) then
            if g.last == 0 then GoldLog(g, "skip", 0, m) end
            g.last = m
        end
    end)
end

-- Our own frame, so a loot event this client doesn't know can't stop the
-- rest of the file from loading.
local lootEvents = CreateFrame("Frame")
for _, e in ipairs({ "CHAT_MSG_LOOT", "CHAT_MSG_MONEY", "MERCHANT_SHOW", "MERCHANT_CLOSED", "GET_ITEM_INFO_RECEIVED" }) do
    pcall(lootEvents.RegisterEvent, lootEvents, e)
end
lootEvents:SetScript("OnEvent", function(_, e, ...)
    if not (ns.isMage and S and ns.db) then return end
    if e == "MERCHANT_SHOW" then merchantOpen = true
    elseif e == "MERCHANT_CLOSED" then merchantOpen = false
    elseif e == "CHAT_MSG_LOOT" then
        -- text is the 1st value, the chat line ID the 11th (seen on Forever)
        LootMessage((...), (select(11, ...)))
    elseif e == "CHAT_MSG_MONEY" then
        CoinMessage((...), (select(11, ...)))
    elseif e == "GET_ITEM_INFO_RECEIVED" then
        local id, success = ...
        if #waiting > 0 and type(id) == "number" and not ns.IsHidden(id) then TryWaiting(id, success == false) end
    end
end)

-- Gold (1.1.0-test8). Two ways to count (Gold page): "net", every money
-- change plus looted items, vendor sales of looted items counted once (as
-- since test14); or "loot", coin and items you loot only, so repairs,
-- purchases, training, quest gold, mail and vendor sales don't move it.
-- Counted from the gold starting point: the session start, or the gold
-- frame's own reset (S.gold0). Per hour uses active time (AFK pause) and
-- never goes below 0, the way LaguneXP shows it.
ns.GOLD_COUNTS = { "net", "loot" }
ns.GOLD_COUNT_NAMES = { net = "Net (all money)", loot = "Looted only" }
local function LootOnly() return ns.db.gold ~= nil and ns.db.gold.count == "loot" end

local function GoldBase()
    if S.gold0 then return S.gold0 end
    return { money = S.money0, items = 0, offset = 0, coin = 0, at = S.start }
end

-- The gold frame's reset (test9, Seb's call): gold and gold per hour start
-- over from now, with a clock of their own; the XP session and Gold this
-- level carry on. A full session reset clears it.
-- id: the reset's number, the gold period of loot and sales made after it
-- (test16: the clock second before, so two resets in one second shared it).
function ns.ResetGold()
    if not S then return end
    local t = LootTotals()
    S.goldResets = (S.goldResets or 0) + 1
    local base = { money = ReadMoney(), items = t.items, offset = t.offset, coin = S.coin or 0, at = Clock(time()),
                   id = S.goldResets }
    S.gold0 = base
    if (base.money or 0) == 0 then RecheckMoney() end   -- the game may not have our money yet (as NewSession)
    Refresh()
    ns.Print("gold reset: gold and gold per hour start over. XP session kept.")
end
ns.commands.goldreset = function() ns.ResetGold() end

-- Gold since the starting point, gold per hour, and the seconds counted;
-- nil when money can't be read (net).
local function SessionGold()
    if not S then return nil end
    local t = LootTotals()
    local m = ReadMoney()
    if m and S.money0 == nil then S.money0 = m end
    if m and S.gold0 and S.gold0.money == nil then S.gold0.money = m end
    SettleBase(m)
    local b = GoldBase()
    local net
    if LootOnly() then
        net = (S.coin or 0) - (b.coin or 0) + t.items - (b.items or 0)
    else
        if not (m and b.money) then return nil end
        net = m - b.money + (t.items - t.offset) - ((b.items or 0) - (b.offset or 0))
    end
    local secs = Clock(time()) - (b.at or S.start)
    local perHour = secs >= 60 and math.max(0, net) / secs * 3600 or 0
    return net, perHour, secs
end
ns.SessionGold = SessionGold

-- Gold this level, the same way.
local function LevelGoldValue(g)
    if not g then return nil end
    if LootOnly() then return (g.coin or 0) + (g.items or 0) end
    return (g.earned or 0) + ItemsWorth(g)
end
ns.LevelGoldValue = function() return LevelGoldValue(cdb and cdb.levelGold) end

---------------------------------------------------------------------------
-- XP gains
---------------------------------------------------------------------------

local function InFight()
    return ns.PlayerInCombat() or GetTime() - combatEndedAt <= AFTER_COMBAT
end

-- Stats for the level you're on, for the level-up recap. full: the level
-- started during this session, so the counts cover all of it.
local function LevelStats()
    S.level = S.level or { at = time(), base = 0, xp = 0, pulls = 0 }
    return S.level
end

local function ClosePull()
    if pull and pull.open then
        pull.open = false
        if pull.base > 0 and S then
            Push(S.pulls, pull.base, PULL_AVG)
            LevelStats().pulls = LevelStats().pulls + 1
        end
    end
end

local function NewPull() return { xp = 0, base = 0, events = 0, open = true } end

local prevKill   -- the last kill gain: { gain, used, pull }, for a late rested drop

-- gain: all XP from this update; restedUsed: how much of it was rested bonus;
-- late: rested drop that belongs to the previous kill (the pool updated a
-- beat after its XP), taken off that kill's base.
local function AddGain(gain, restedUsed, late)
    Decay(time())
    S.rateW = S.rateW + gain
    S.xp = S.xp + gain
    local base = gain - restedUsed
    local kill = InFight()
    local lvl = LevelStats()
    lvl.xp = lvl.xp + gain
    local pk = prevKill
    if late and late > 0 and pk and #S.kills > 0 then
        local fix = math.min(late, math.floor(pk.gain / 2) - pk.used)
        if fix > 0 then
            pk.used = pk.used + fix
            S.kills[#S.kills] = S.kills[#S.kills] - fix
            S.killBase = (S.killBase or 0) - fix
            lvl.base = lvl.base - fix
            if pk.pull and pk.pull == pull then pull.base = pull.base - fix end
        end
    end
    prevKill = nil
    if kill then
        S.killBase = (S.killBase or 0) + base
        lvl.base = lvl.base + base
        Push(S.kills, base, KILL_AVG)
        if not (pull and pull.open) then pull = NewPull() end
        pull.xp = pull.xp + gain
        pull.base = pull.base + base
        pull.events = pull.events + 1
        prevKill = { gain = gain, used = restedUsed, pull = pull }
        if not ns.PlayerInCombat() and ns.RefreshSummaryXP then ns.RefreshSummaryXP(pull) end
    end
    if debugXP then
        local rest = restedUsed > 0 and (", %s base + %s rested"):format(Num(base), Num(restedUsed)) or ""
        ns.Print(("XP +%s (%s%s) now %s / %s, level %s"):format(Num(gain), kill and "kill" or "not a kill", rest,
            Num(last.xp or 0), Num(last.max or 0), tostring(last.level)))
    end
end


local function OnXP()
    if not S then return end
    local xp, max, level, why = ReadXP()
    if not xp then
        ns.xpState = why
        if debugXP then ns.Print("XP update, but the game gave no XP value (" .. why .. ")") end
        Refresh()
        return
    end
    ns.xpState = "ok"
    if last.xp and level and last.level and level > last.level and xp == last.xp then
        -- the new level with the old XP: the XP hasn't caught up yet (seen in
        -- Astra's replay of test14 half a second after PLAYER_LEVEL_UP; it
        -- counted a whole level, then the crossing again). The next reading
        -- counts the crossing once (1.1.0-test15).
        if debugXP then ns.Print(("XP update: level %s but XP still %s, waiting for the next one"):format(tostring(level), Num(xp))) end
        Refresh()
        return
    end
    local gain = 0
    if last.xp then
        if xp < last.xp then
            -- crossed a level: the rest of the old level plus what's in the new one.
            -- Move the level on now so a second event after UnitLevel catches up
            -- isn't counted again (only a level we know: test16).
            gain = (last.max - last.xp) + xp
            if last.level then last.level = math.max(last.level + 1, level or 0) end
        elseif level and last.level and level > last.level then
            gain = (last.max - last.xp) + xp   -- leveled from one big gain
        else
            gain = xp - last.xp
        end
    end
    last.xp, last.max = xp, max
    -- an unknown level stays unknown (nil), not 0: the first readable one
    -- would otherwise look like a level-up (Astra's review of test15)
    if level then last.level = math.max(last.level or 0, level) end
    -- Gold this level started without a level (hidden at login): this is it
    -- (1.1.2, Astra's G3)
    local lg = cdb and cdb.levelGold
    if level and type(lg) == "table" and lg.level == nil then lg.level = level end
    -- rested bonus in this gain = how much the rested pool shrank. Rested
    -- at most doubles a gain, so the bonus is never more than half of it:
    -- when the pool updates a beat late, one gain would otherwise look all
    -- rested (base near 0) and drag the XP-per-kill estimate down.
    local rested = RestedRaw()
    local used, late = 0, 0
    if rested and lastRested and gain > 0 then
        local drop = math.max(0, lastRested - rested)
        used = math.min(math.floor(gain / 2), drop)
        late = drop - used
    end
    lastRested = rested   -- nil while hidden: the next readable value starts over (test15)
    if gain > 0 then AddGain(gain, used, late) end
    Refresh()
end

-- The XP pull of the fight in progress (or the one that just ended). The
-- summary keeps this object for its own pull, so a quick next pull can't
-- write its XP into the last one.
function ns.LevelingPull() return pull end

-- Summary line for a pull (default: the current one; nil if it gave no XP).
-- Kills come from XP / XP per kill (XP updates can hold two mobs), hence "~".
function ns.PullXPLine(p)
    p = p or pull
    if not (ns.db.leveling.summaryXP and p and p.xp > 0) then return nil end
    local line = ("XP: %s"):format(Num(p.xp))
    if last.max and last.max > 0 then line = line .. (" (%.1f%%)"):format(p.xp / last.max * 100) end
    local per = ns.KillXP()
    local kills = per and per > 0 and math.max(1, math.floor(p.base / per + 0.5)) or p.events
    return line .. (", ~%d %s"):format(kills, kills == 1 and "kill" or "kills")
end

---------------------------------------------------------------------------
-- Panel
---------------------------------------------------------------------------

-- The game's tooltip frame (TooltipBackdropTemplate); a plain 1px box if
-- this client doesn't have it. The tooltip border is thicker, so more pad.
local TOOLTIP = ns.HasTemplate("TooltipBackdropTemplate")
local PAD = TOOLTIP and 10 or 8
local panel = CreateFrame("Frame", "MagePullTrackerLeveling", UIParent, TOOLTIP and "TooltipBackdropTemplate" or "BackdropTemplate")
panel:SetFrameStrata("MEDIUM")
panel:SetSize(200, 100)
if not TOOLTIP then
    panel:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
end
panel:Hide()

-- Background and border colors, for either frame type.
local function PaintPanel(bg, border)
    if panel.SetBackdropColor then
        panel:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
        panel:SetBackdropBorderColor(border[1], border[2], border[3], border[4])
    elseif panel.NineSlice then
        panel.NineSlice:SetCenterColor(bg[1], bg[2], bg[3], bg[4])
        panel.NineSlice:SetBorderColor(border[1], border[2], border[3], border[4])
    end
end

ns.LEVEL_STYLES = { "classic", "inline", "mini", "modern" }
ns.LEVEL_STYLE_NAMES = { classic = "Classic", inline = "Classic wide", mini = "Mini dashboard", modern = "Icons" }

-- Style colors: header, labels, values, rules, border
local LOOK = {
    classic = { head = { 1, 0.82, 0 }, label = { 1, 0.82, 0 }, value = { 1, 1, 1 },
                rule = { 1, 0.82, 0, 0.55 }, border = { 0.85, 0.65, 0.2 } },
    mini    = { head = { 1, 1, 1 }, label = { 0.78, 0.78, 0.8 }, value = { 1, 1, 1 },
                rule = { 1, 1, 1, 0.18 }, border = { 0.4, 0.4, 0.45 } },
    modern  = { head = { 0.85, 0.8, 1 }, label = { 0.95, 0.85, 0.6 }, value = { 1, 1, 1 },
                rule = { 0.6, 0.5, 0.9, 0.4 }, border = { 0.55, 0.5, 0.85 } },
}
LOOK.inline = LOOK.classic
ns.LEVEL_LOOK = LOOK   -- the gold frame matches the panel's look

-- Pools: every redraw takes what it needs and hides the rest.
local fsPool, texPool, usedFS, usedTex = {}, {}, 0, 0
-- file and flags are for the HUD styles (their own font, OUTLINE at 0%
-- background); the Classic pack leaves them out.
local function Text(size, color, file, flags)
    usedFS = usedFS + 1
    local fs = fsPool[usedFS]
    if not fs then
        fs = panel:CreateFontString(nil, "OVERLAY")
        fsPool[usedFS] = fs
    end
    file = file or ns.FontFile(ns.db.leveling.font)
    flags = flags or ""
    if fs.fontSize ~= size or fs.fontFile ~= file or fs.fontFlags ~= flags then
        ns.SetFontSafe(fs, file, size, flags)
        if flags == "" then fs:SetShadowOffset(1, -1) else fs:SetShadowOffset(0, 0) end
        fs.fontSize, fs.fontFile, fs.fontFlags = size, file, flags
    end
    fs:SetJustifyH("LEFT")
    fs:SetTextColor(color[1], color[2], color[3])
    fs:ClearAllPoints()
    fs:Show()
    return fs
end
local function Tex(color)
    usedTex = usedTex + 1
    local t = texPool[usedTex]
    if not t then
        t = panel:CreateTexture(nil, "ARTWORK")
        texPool[usedTex] = t
    end
    t:SetColorTexture(color[1], color[2], color[3], color[4] or 1)
    t:ClearAllPoints()
    t:Show()
    return t
end
-- Full width line at y (anchored both sides, so it follows the panel width).
local function Rule(y, color)
    local t = Tex(color)
    t:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, y)
    t:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD, y)
    t:SetHeight(1)
end
local function Width(fs) return fs:GetStringWidth() or 0 end

-- Digits aren't all the same width, so numbers that tick would resize the
-- panel (and slide it, it's anchored by its middle). Sizes and column
-- positions only grow; they start over when a setting changes or the
-- session resets.
local sticky = {}
local function Keep(key, v)
    if not sticky[key] or v > sticky[key] then sticky[key] = v end
    return sticky[key]
end

local BAR_TEX = "Interface\\TargetingFrame\\UI-StatusBar"
local restBar = CreateFrame("StatusBar", nil, panel)
restBar:SetStatusBarTexture(BAR_TEX)
restBar:SetStatusBarColor(0.35, 0.45, 0.95, 0.45)
local xpBar = CreateFrame("StatusBar", nil, restBar)   -- child: hides with the bar
xpBar:SetStatusBarTexture(BAR_TEX)
xpBar:SetStatusBarColor(0.55, 0.25, 0.85, 1)
xpBar:SetAllPoints(restBar)
local barBg = restBar:CreateTexture(nil, "BACKGROUND")
barBg:SetAllPoints()
barBg:SetColorTexture(0, 0, 0, 0.55)
local barEdge = restBar:CreateTexture(nil, "BORDER")
barEdge:SetPoint("TOPLEFT", -1, 1)
barEdge:SetPoint("BOTTOMRIGHT", 1, -1)
barEdge:SetColorTexture(0.5, 0.5, 0.55, 0.6)
barEdge:SetDrawLayer("BACKGROUND", -1)
local barLeft = xpBar:CreateFontString(nil, "OVERLAY")
local barRight = xpBar:CreateFontString(nil, "OVERLAY")
barLeft:SetJustifyH("LEFT")
barRight:SetJustifyH("RIGHT")

-- Reset button, bottom right under the bar. Only this 14 px icon takes the
-- mouse, so the panel stays click-through. Two clicks within 3 s, so a
-- stray click can't wipe a long session.
local CONFIRM, RESET_ROW = 3, 16
local resetBtn = CreateFrame("Button", nil, panel)
resetBtn:SetSize(14, 14)
resetBtn:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -PAD + 2, TOOLTIP and 6 or 4)
resetBtn:SetFrameLevel((panel:GetFrameLevel() or 1) + 5)
resetBtn.tex = resetBtn:CreateTexture(nil, "ARTWORK")
resetBtn.tex:SetAllPoints()
resetBtn.tex:SetTexture("Interface\\Buttons\\UI-RefreshButton")   -- same icon LaguneXP shows on Forever
resetBtn:SetAlpha(0.5)

local function ResetTip(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if self.armedAt then
        GameTooltip:AddLine("Click again to reset the session", 1, 0.4, 0.4)
    else
        GameTooltip:AddLine("Reset session", 1, 1, 1)
        GameTooltip:AddLine("XP, time, kill and pull averages and gold start over.", 0.8, 0.8, 0.8, true)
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
        ns.ResetSession()
    else
        self.armedAt = GetTime()
        self.tex:SetVertexColor(1, 0.3, 0.3)
        local armed = self.armedAt
        C_Timer.After(CONFIRM, function() if self.armedAt == armed then Disarm(self) end end)
    end
    if self:IsMouseOver() then ResetTip(self) end
end)
ns.levelingResetButton = resetBtn

---------------------------------------------------------------------------
-- What to show (shared by both styles)
---------------------------------------------------------------------------

-- Labels for the panel rows; ns.LEVEL_LINES gives their order.
local LABELS = {
    xph = "XP / hour", ttl = "To level", tlevel = "On this level", kills = "Kills left", pulls = "Pulls left", xppull = "XP / pull",
    kph = "Kills / hour", kpp = "Kills / pull",
    sxp = "Session XP", stime = "Session time", gold = "Gold", gph = "Gold / hour", glevel = "Gold this level",
}

---------------------------------------------------------------------------
-- Time on this level, from the game's /played. Asked once per UI session
-- (only when the line is on), with the chat windows briefly deaf to the
-- answer so it doesn't print. Replies other addons ask for count too.
---------------------------------------------------------------------------

local played = { base = nil, at = 0, asked = false }
local deaf = {}

local function Hear()
    for f in pairs(deaf) do f:RegisterEvent("TIME_PLAYED_MSG") end
    wipe(deaf)
end

local function AskPlayed()
    if played.asked or not RequestTimePlayed then return end
    played.asked = true
    for i = 1, (NUM_CHAT_WINDOWS or 10) do
        local f = _G["ChatFrame" .. i]
        if f and f.IsEventRegistered and f:IsEventRegistered("TIME_PLAYED_MSG") then
            f:UnregisterEvent("TIME_PLAYED_MSG")
            deaf[f] = true
        end
    end
    C_Timer.After(5, Hear)   -- never leave /played silenced
    RequestTimePlayed()
end

local function LevelTime()
    return played.base and played.base + (GetTime() - played.at) or nil
end

ns.On("TIME_PLAYED_MSG", function(total, thisLevel)
    if type(thisLevel) == "number" and not ns.IsHidden(thisLevel) then
        played.base, played.at = thisLevel, GetTime()
    end
    C_Timer.After(0, Hear)
end)

local MINI_BIG = { xph = "XP/h" }   -- the big Mini cells use short labels

local function Values()
    local v = {}
    local name = ns.Ask(UnitName, "player")
    local lv = ns.db.leveling
    if lv.headerName and type(name) == "string" then
        v.header = ("%s \194\183 Level %s"):format(name, tostring(last.level or "?"))
    else
        v.header = "Level " .. tostring(last.level or "?")
    end
    -- raw values for the HUD styles (HUD.lua formats them itself)
    v.name = type(name) == "string" and name or nil
    v.level = last.level
    if ns.xpState == "ok" and last.xp then
        v.xpCur, v.xpMax, v.rested = last.xp, last.max, Rested()
        local rate = ns.XPPerHour()
        v.xph = Num(rate)
        v.ttl = rate > 0 and Duration((last.max - last.xp) / rate * 3600) or "-"
        local k = Left(ns.KillXP())
        v.kills = k and Num(k) or "-"
        local avg = ns.AvgPullXP()
        local p = Left(avg)
        v.pulls = p and Num(p) or "-"
        v.xppull = avg and Num(avg) or "-"
        v.sxp = Num(S.xp)
        v.stime = Duration(Active(time()))
        -- kills come from XP / XP per kill (an XP update can hold two mobs)
        local per, secs = ns.KillXP(), Active(time())
        v.kph = (per and per > 0 and secs >= 60) and Num((S.killBase or 0) / per / secs * 3600) or "-"
        v.kpp = (per and per > 0 and avg) and ("%.1f"):format(avg / per) or "-"
    end
    local lt = LevelTime()
    v.tlevel = lt and Duration(lt) or "-"
    -- Gold, gold per hour, gold this level: see SessionGold
    local net, perHour = SessionGold()
    if net then
        v.gold = Coins(net, true, true)
        v.gph = Coins(perHour, false, true)
        v.goldNet, v.goldHour = net, perHour
    end
    local g = cdb and cdb.levelGold           -- counted on PLAYER_MONEY and loot
    if g then
        v.goldLevel = LevelGoldValue(g)
        v.glevel = Coins(v.goldLevel, true, true)
    end
    -- The gold frame's session time (test11): the gold clock, the seconds
    -- Gold / hour is divided by (session start, or the gold reset). Kept
    -- apart from v.stime, which needs XP and counts from the session start.
    if S then v.goldTime = Duration(math.max(0, Clock(time()) - (GoldBase().at or S.start))) end
    return v
end
ns.LevelingValues = Values   -- the gold frame draws from the same values

local function ShowBar(lv)
    return lv.lines.bar and ns.xpState == "ok" and last.xp ~= nil
end

-- What the panel draws: the saved settings, with the line switches seen
-- through Simple view (1.1: just these four, in every style) and the gold
-- frame (when it's on, the gold lines show there instead). Each line still
-- follows its own switch: Simple view only hides, it never turns one on.
local SIMPLE = { xph = true, ttl = true, bar = true, gph = true }
ns.SIMPLE_LINES = SIMPLE
local GOLD_LINES = { gold = true, gph = true, glevel = true }
ns.GOLD_LINES = GOLD_LINES
local viewLines = {}
local view = setmetatable({ lines = viewLines }, { __index = function(_, k) return ns.db.leveling[k] end })
local function View()
    local lv = ns.db.leveling
    local goldAway = ns.GoldFrameOn and ns.GoldFrameOn()
    for _, k in ipairs(LINE_KEYS) do
        local on = lv.lines[k] and true or false
        if on and lv.simple and not SIMPLE[k] then on = false end
        if on and goldAway and GOLD_LINES[k] then on = false end
        viewLines[k] = on
    end
    return view
end
ns.LevelingView = View   -- for the tests

ns.BAR_COLORS = { "purple", "blue", "mage", "green", "gold" }
ns.BAR_COLOR_NAMES = { purple = "Purple", blue = "Blue", mage = "Mage blue", green = "Green", gold = "Gold" }
local BAR_RGB = {
    purple = { 0.55, 0.25, 0.85 }, blue = { 0.2, 0.45, 0.95 }, mage = { 0.41, 0.8, 0.94 },
    green = { 0.2, 0.75, 0.3 }, gold = { 0.9, 0.7, 0.15 },
}
ns.BAR_TEXTS = { "both", "numbers", "percent", "none" }
ns.BAR_TEXT_NAMES = { both = "Numbers and %", numbers = "Numbers", percent = "Percent", none = "None" }

-- Ticks every 10%, placed once the panel (and so the bar) has its width.
local ticks = {}
for i = 1, 9 do
    local t = xpBar:CreateTexture(nil, "OVERLAY")
    t:SetColorTexture(0, 0, 0, 0.5)
    t:SetWidth(1)
    ticks[i] = t
end
local function PlaceTicks(lv, barWidth)
    for i, t in ipairs(ticks) do
        if lv.bar.ticks then
            t:ClearAllPoints()
            t:SetPoint("TOPLEFT", restBar, "TOPLEFT", math.floor(barWidth * i / 10), 0)
            t:SetPoint("BOTTOMLEFT", restBar, "BOTTOMLEFT", math.floor(barWidth * i / 10), 0)
            t:Show()
        else
            t:Hide()
        end
    end
end

local function FillBar(lv, size)
    local b = lv.bar
    local rgb = BAR_RGB[b.color] or BAR_RGB.purple
    xpBar:SetStatusBarColor(rgb[1], rgb[2], rgb[3], 1)
    local rested = Rested()
    restBar:SetMinMaxValues(0, last.max)
    restBar:SetValue(b.rested and math.min(last.max, last.xp + rested) or 0)
    xpBar:SetMinMaxValues(0, last.max)
    xpBar:SetValue(last.xp)
    local textSize = math.max(8, size - 1)
    for _, fs in ipairs({ barLeft, barRight }) do
        local file = ns.FontFile(ns.db.leveling.font)
        if fs.fontSize ~= textSize or fs.fontFile ~= file then
            ns.SetFontSafe(fs, file, textSize, "")
            fs:SetShadowOffset(1, -1)
            fs.fontSize, fs.fontFile = textSize, file
        end
    end
    local pct = ("%.1f%%"):format(last.xp / last.max * 100)
    if b.rested and rested > 0 then pct = pct .. ("  |cff8fb4ff+%.1f%% rested|r"):format(rested / last.max * 100) end
    local mode = b.text
    barLeft:SetText((mode == "both" or mode == "numbers") and ("%s / %s"):format(Num(last.xp), Num(last.max)) or "")
    barRight:SetText((mode == "both" or mode == "percent") and pct or "")
    return Width(barLeft) + Width(barRight) + 24
end

-- The bar under the rows. above: numbers on a line over a slim bar (Mini);
-- otherwise inside it, left and right, or as one centered line.
local function PlaceBar(lv, size, y, above, centered)
    if not ShowBar(lv) then restBar:Hide() return 0, y end
    local h = lv.bar.height
    local textH = (above and lv.bar.text ~= "none") and (size + 4) or 0
    local barH = h >= 4 and h or (above and 6 or size + 6)
    y = y - (above and 0 or 4)
    restBar:ClearAllPoints()
    restBar:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD + 1, y - textH)
    restBar:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD - 1, y - textH)
    restBar:SetHeight(barH)
    local w = FillBar(lv, size)
    barLeft:ClearAllPoints(); barRight:ClearAllPoints()
    if above then
        barLeft:SetPoint("BOTTOMLEFT", restBar, "TOPLEFT", -1, 3)
        barRight:SetPoint("BOTTOMRIGHT", restBar, "TOPRIGHT", 1, 3)
    elseif centered then
        local l, r = barLeft:GetText() or "", barRight:GetText() or ""
        barLeft:SetText(l ~= "" and r ~= "" and (l .. "  " .. r) or (l .. r))
        barRight:SetText("")
        barLeft:SetPoint("CENTER", restBar, "CENTER", 0, 0)
        barRight:SetPoint("RIGHT", restBar, "RIGHT", -6, 0)
    else
        barLeft:SetPoint("LEFT", restBar, "LEFT", 6, 0)
        barRight:SetPoint("RIGHT", restBar, "RIGHT", -6, 0)
    end
    restBar:Show()
    return w, y - textH - barH - 2
end

-- Name and level line with a rule under it (can be switched off).
local function Header(lv, v, look, size, y)
    if not lv.header then return 0, y end
    local head = Text(size, look.head)
    head:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, y)
    head:SetText(v.header)
    y = y - size - 5
    Rule(y, look.rule)
    return Width(head), y - 6
end

-- Label columns are as wide as their longest possible label, so switching
-- a line on or off doesn't resize the panel.
local measure = panel:CreateFontString(nil, "OVERLAY")
measure:Hide()
local labelCache = {}
local function LabelWidth(size, keys)
    local file = ns.FontFile(ns.db.leveling.font)
    local ck = file .. ":" .. size   -- widths depend on the font too
    labelCache[ck] = labelCache[ck] or {}
    local cache, w = labelCache[ck], 0
    for _, key in ipairs(keys) do
        local lw = cache[key]
        if not lw then
            ns.SetFontSafe(measure, file, size, "")
            measure:SetText(LABELS[key] .. ":")
            lw = measure:GetStringWidth() or 0
            if lw > 0 then cache[key] = lw end
        end
        w = math.max(w, lw)
    end
    return w
end
local ROW_KEYS = {}
for _, k in ipairs(LINE_KEYS) do if k ~= "bar" then ROW_KEYS[#ROW_KEYS + 1] = k end end

---------------------------------------------------------------------------
-- Styles. Each draws from y = 0 down and returns the content width and
-- the y below its last element.
---------------------------------------------------------------------------

local function HiddenNote(y, size)
    local fs = Text(size, { 1, 0.47, 0.47 })
    fs:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, y)
    fs:SetText("XP is hidden by the game right now")
    return Width(fs), y - size - 6
end

-- Classic: header, rule, aligned label/value columns, bar with % right.
local function DrawClassic(lv, v, look)
    local size, o = lv.size, lv.lines
    local width, y = 150, -PAD
    local hw; hw, y = Header(lv, v, look, size + 3, y)
    width = math.max(width, hw)
    if ns.xpState == "hidden" then
        local w; w, y = HiddenNote(y, size); width = math.max(width, w)
    end
    local valueX = PAD + 2 + LabelWidth(size, ROW_KEYS) + 14
    for _, key in ipairs(ROW_KEYS) do
        if o[key] and v[key] then
            local l = Text(size, look.label); l:SetText(LABELS[key] .. ":")
            local r = Text(size, look.value); r:SetText(v[key])
            l:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD + 2, y)
            r:SetPoint("TOPLEFT", panel, "TOPLEFT", valueX, y)
            width = math.max(width, valueX - PAD + Width(r))
            y = y - size - 4
        end
    end
    local bw; bw, y = PlaceBar(lv, size, y, false)
    return math.max(width, bw), y
end

-- Mini dashboard: big XP/h and To level, then kills | pulls, then the small
-- rows (session and gold each on one line), then a slim bar.
local function DrawMini(lv, v, look)
    local size, o = lv.size, lv.lines
    local big = math.floor(size * 1.9 + 0.5)
    local width, y = 170, -PAD
    local hw; hw, y = Header(lv, v, look, size + 2, y)
    width = math.max(width, hw)

    if ns.xpState == "hidden" then
        local w; w, y = HiddenNote(y, size); width = math.max(width, w)
    end

    -- column 2 starts at the same x on the big row and the kills | pulls row
    local function Cells(keys, labelSize, valueSize, stacked)
        local cells = {}
        for _, key in ipairs(keys) do
            if o[key] and v[key] then
                local l = Text(labelSize, look.label); l:SetText(stacked and (MINI_BIG[key] or LABELS[key]) or LABELS[key])
                local r = Text(valueSize, look.value); r:SetText(v[key])
                cells[#cells + 1] = { l = l, r = r, w = stacked and math.max(Width(l), Width(r)) or (Width(l) + 8 + Width(r)) }
            end
        end
        return cells
    end
    local bigCells = Cells({ "xph", "ttl" }, size, big, true)
    local midCells = Cells({ "kills", "pulls" }, size + 1, size + 1, false)
    local col2 = Keep("miniCol2", PAD + math.max(bigCells[1] and bigCells[1].w or 0, midCells[1] and midCells[1].w or 0) + 28)

    local function PlaceRow(cells, rowH, stacked)
        for i, c in ipairs(cells) do
            local x = i == 1 and PAD or col2
            c.l:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y)
            if stacked then
                c.r:SetPoint("TOPLEFT", c.l, "BOTTOMLEFT", 0, -2)
            else
                c.r:SetPoint("LEFT", c.l, "RIGHT", 8, 0)
            end
            width = math.max(width, x - PAD + c.w)
        end
        if #cells == 2 then
            local d = Tex(look.rule)
            d:SetPoint("TOPLEFT", panel, "TOPLEFT", col2 - 14, y + 1)
            d:SetSize(1, rowH)
        end
        y = y - rowH - 6
        Rule(y, look.rule)
        y = y - 6
    end
    if #bigCells > 0 then PlaceRow(bigCells, size + 2 + big, true) end
    if #midCells > 0 then PlaceRow(midCells, size + 3, false) end

    -- small rows: XP/pull, session "XP . time", gold "net . per hour"
    local small = {}
    if o.xppull and v.xppull then small[#small + 1] = { "XP/pull", v.xppull } end
    if o.kph and v.kph then small[#small + 1] = { "Kills/h", v.kph } end
    if o.kpp and v.kpp then small[#small + 1] = { "Kills/pull", v.kpp } end
    if o.tlevel and v.tlevel then small[#small + 1] = { "On level", v.tlevel } end
    local dot = "  \194\183  "
    local sess = {}
    if o.sxp and v.sxp then sess[#sess + 1] = v.sxp .. " XP" end
    if o.stime and v.stime then sess[#sess + 1] = v.stime end
    if #sess > 0 then small[#small + 1] = { "Session", table.concat(sess, dot) } end
    local gold = {}
    if o.gold and v.gold then gold[#gold + 1] = v.gold end
    if o.gph and v.gph then gold[#gold + 1] = v.gph .. "/h" end
    if #gold > 0 then small[#small + 1] = { "Gold", table.concat(gold, dot) } end
    if o.glevel and v.glevel then small[#small + 1] = { "Level gold", v.glevel } end
    if #small > 0 then
        local made, labelW = {}, 0
        for _, row in ipairs(small) do
            local l = Text(size, look.label); l:SetText(row[1])
            local r = Text(size, look.value); r:SetText(row[2])
            labelW = math.max(labelW, Width(l))
            made[#made + 1] = { l, r }
        end
        for _, pair in ipairs(made) do
            pair[1]:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, y)
            pair[2]:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD + labelW + 10, y)
            width = math.max(width, labelW + 10 + Width(pair[2]))
            y = y - size - 4
        end
        y = y - 2
        Rule(y, look.rule)
        y = y - 6
    end

    local bw; bw, y = PlaceBar(lv, size, y, true)
    return math.max(width, bw), y
end

-- Modern: an icon per line, values inline, related lines joined like the
-- Mini small rows. Icons are classic ones (same coin as LaguneXP).
local ICONS = {
    xph = "Spell_Holy_SealOfMight", ttl = "INV_Misc_PocketWatch_01", kills = "INV_Sword_04",
    pulls = "Ability_DualWield", session = "INV_Misc_Bag_10", gold = "INV_Misc_Coin_02",
}
local function Hex(c)
    local function b(x) return math.floor(x * 255 + 0.5) end
    return ("|cff%02x%02x%02x"):format(b(c[1]), b(c[2]), b(c[3]))
end

local function DrawModern(lv, v, look)
    local size, o = lv.size, lv.lines
    local width, y = 150, -PAD - 2
    if ns.xpState == "hidden" then
        local w; w, y = HiddenNote(y, size); width = math.max(width, w)
    end
    local rows = {}
    local function add(icon, label, value) rows[#rows + 1] = { icon, label, value } end
    if o.xph and v.xph then add(ICONS.xph, "XP/h", v.xph) end
    if o.ttl and v.ttl then add(ICONS.ttl, "To level", v.ttl) end
    if o.tlevel and v.tlevel then add(ICONS.ttl, "On this level", v.tlevel) end
    if o.kills and v.kills then add(ICONS.kills, "Kills left", v.kills) end
    if o.pulls and v.pulls then
        add(ICONS.pulls, "Pulls left", v.pulls .. ((o.xppull and v.xppull ~= "-") and (" (" .. v.xppull .. " per pull)") or ""))
    elseif o.xppull and v.xppull then
        add(ICONS.pulls, "XP / pull", v.xppull)
    end
    if o.kph and v.kph then add(ICONS.kills, "Kills / hour", v.kph) end
    if o.kpp and v.kpp then add(ICONS.pulls, "Kills / pull", v.kpp) end
    if (o.sxp and v.sxp) or (o.stime and v.stime) then
        local xpPart = o.sxp and v.sxp and (v.sxp .. " XP") or nil
        local timePart = o.stime and v.stime or nil
        add(ICONS.session, "Session", xpPart and timePart and (xpPart .. " in " .. timePart) or xpPart or timePart)
    end
    if (o.gold and v.gold) or (o.gph and v.gph) then
        local net = o.gold and v.gold or nil
        local rate = o.gph and v.gph and (v.gph .. "/h") or nil
        add(ICONS.gold, "Gold", net and rate and (net .. " (" .. rate .. ")") or net or rate)
    end
    if o.glevel and v.glevel then add(ICONS.gold, "This level", v.glevel) end
    local iconSize, label = size + 3, Hex(look.label)
    for _, r in ipairs(rows) do
        local fs = Text(size, look.value)
        fs:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD + 2, y)
        fs:SetText(("|TInterface\\Icons\\%s:%d:%d:0:0:64:64:5:59:5:59|t  %s%s:|r %s")
            :format(r[1], iconSize, iconSize, label, r[2], r[3]))
        width = math.max(width, 2 + Width(fs))
        y = y - math.max(size, iconSize) - 4
    end
    local bw; bw, y = PlaceBar(lv, size, y, false, true)   -- one centered line
    return math.max(width, bw), y
end

-- Classic wide: Classic's look in a wide box. XP stats on the left, session
-- and gold on the right, labels and values lined up in each, bar across.
-- The two columns are kept even (see EvenColumns).
local WIDE_LEFT = { "xph", "ttl", "kills", "pulls", "xppull", "kph", "kpp" }
local WIDE_RIGHT = { "sxp", "stime", "gold", "gph", "glevel", "tlevel" }
local WIDE_ALL = {}
for _, k in ipairs(WIDE_LEFT) do WIDE_ALL[#WIDE_ALL + 1] = k end
for _, k in ipairs(WIDE_RIGHT) do WIDE_ALL[#WIDE_ALL + 1] = k end

-- Evens out the shown lines: the left column gets half (the extra one if
-- the count is odd), and lines move from the bottom of the longer column
-- to the bottom of the shorter one, keeping their order.
function ns.EvenColumns(left, right)
    local want = math.ceil((#left + #right) / 2)
    local from, to, n
    if #left > want then from, to, n = left, right, #left - want
    elseif #left < want then from, to, n = right, left, want - #left end
    if n then
        local first = #from - n + 1
        for i = first, #from do to[#to + 1] = from[i] end
        for i = #from, first, -1 do from[i] = nil end
    end
    return left, right
end
local function DrawWide(lv, v, look)
    local size, o = lv.size, lv.lines
    local width, y = 220, -PAD
    local hw; hw, y = Header(lv, v, look, size + 3, y)
    width = math.max(width, hw)
    if ns.xpState == "hidden" then
        local w; w, y = HiddenNote(y, size); width = math.max(width, w)
    end
    -- labels are sized for every line, since any line can end up in
    -- either column
    local labelW = LabelWidth(size, WIDE_ALL)
    local function Column(keys, x)
        local valueX = x + labelW + 8
        local w = 0
        for n, key in ipairs(keys) do
            local l = Text(size, look.label); l:SetText(LABELS[key] .. ":")
            local r = Text(size, look.value); r:SetText(v[key])
            l:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y - (n - 1) * (size + 4))
            r:SetPoint("TOPLEFT", panel, "TOPLEFT", valueX, y - (n - 1) * (size + 4))
            w = math.max(w, valueX - x + Width(r))
        end
        return #keys, w
    end
    local function Shown(keys)
        local out = {}
        for _, key in ipairs(keys) do
            if o[key] and v[key] then out[#out + 1] = key end
        end
        return out
    end
    local left, right = ns.EvenColumns(Shown(WIDE_LEFT), Shown(WIDE_RIGHT))
    local GAP = 26
    local nl, wl = Column(left, PAD + 2)
    local rightX = nl > 0 and Keep("wideRight", PAD + 2 + wl + GAP) or PAD + 2
    local nr, wr = Column(right, rightX)
    if nl > 0 and nr > 0 then
        local d = Tex(look.rule)
        d:SetPoint("TOPLEFT", panel, "TOPLEFT", rightX - GAP / 2, y + 1)
        d:SetSize(1, math.max(nl, nr) * (size + 4) - 2)
    end
    width = math.max(width, (nr > 0 and (rightX - PAD + wr)) or (2 + wl))
    y = y - math.max(nl, nr) * (size + 4)
    local bw; bw, y = PlaceBar(lv, size, y, false)
    return math.max(width, bw), y
end

local DRAW = {
    classic = DrawClassic,
    inline = function(lv, v, look) return DrawWide(lv, v, look) end,
    mini = DrawMini,
    modern = DrawModern,
}

-- The HUD styles move the reset button and recolor the XP bar; the Classic
-- pack gets its own look back when one of its styles is picked again.
local hudChrome = false
local function ClassicChrome()
    if not hudChrome then return end
    hudChrome = false
    resetBtn:ClearAllPoints()
    resetBtn:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -PAD + 2, TOOLTIP and 6 or 4)
    restBar:SetStatusBarColor(0.35, 0.45, 0.95, 0.45)
    barBg:SetColorTexture(0, 0, 0, 0.55)
    barEdge:SetColorTexture(0.5, 0.5, 0.55, 0.6)
    if ns.HUD then ns.HUD.Leave() end
end

-- What HUD.lua draws with (it loads right after this file).
ns.LevelingParts = {
    panel = panel, Text = Text, Tex = Tex, Keep = Keep, Width = Width,
    restBar = restBar, xpBar = xpBar, barBg = barBg, barEdge = barEdge,
    barLeft = barLeft, barRight = barRight, resetBtn = resetBtn,
    PlaceTicks = PlaceTicks, PaintPanel = PaintPanel, BAR_RGB = BAR_RGB,
    Num = Num, Refresh = function() wipe(sticky); Refresh() end,
}

-- Settings preview (1.1): the Leveling page borrows the real panel and
-- shows it centered in its preview well, scaled down to fit, even when it's
-- switched off or hidden in combat. ns.PreviewLeveling(nil) gives it back.
local previewHost, ownLevel
local function FitScale(lv, w, h)
    local s = lv.scale or 1
    if previewHost then
        -- the host may sit in a scaled frame (the Options canvas): measure
        -- it in the panel's own units
        local k = (previewHost:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
        local hw, hh = (previewHost:GetWidth() or 0) * k, (previewHost:GetHeight() or 0) * k
        if hw > 16 and hh > 16 and w > 0 and h > 0 then s = math.min(s, (hw - 16) / w, (hh - 16) / h) end
        -- clicking the window raises it: keep the panel above it
        panel:SetFrameLevel((previewHost:GetFrameLevel() or 1) + 10)
    end
    panel:SetScale(s)
end

function ns.PreviewLeveling(host)
    if previewHost == host then return end
    previewHost = host
    if host then
        ownLevel = ownLevel or panel:GetFrameLevel()
        panel.mptPreview = host
        -- above the settings window (DIALOG, raised when clicked), below
        -- dropdown menus (FULLSCREEN_DIALOG)
        panel:SetFrameStrata("FULLSCREEN")
        panel:SetFrameLevel((host:GetFrameLevel() or 1) + 10)
        panel:EnableMouse(false)
    else
        panel.mptPreview = nil
        panel:SetFrameStrata("MEDIUM")
        if ownLevel then panel:SetFrameLevel(ownLevel) end
        ownLevel = nil
        panel:EnableMouse(ns.db and not ns.db.locked or false)
    end
    if ns.db then ns.PlaceMovable(panel, ns.db.leveling.point) end
    wipe(sticky)
    Refresh()
end
function ns.LevelingPreviewHost() return previewHost end

Refresh = function()
    CheckAFK()
    if ns.RefreshGold then ns.RefreshGold() end   -- the gold frame (Gold.lua) ticks with the panel
    local lv = ns.db and ns.db.leveling
    local preview = previewHost ~= nil
    if not (lv and (lv.enabled or preview) and ns.isMage and S) then panel:Hide() return end
    if lv.hideInCombat and fighting and not preview then panel:Hide() return end
    lv = View()
    if lv.lines.tlevel and not played.base then AskPlayed() end
    local hud = ns.HUD and ns.HUD.Draw[lv.style]
    if hud then
        hudChrome = true
        usedFS, usedTex = 0, 0
        local w, h = hud(lv, Values())
        for i = usedFS + 1, #fsPool do fsPool[i]:Hide() end
        for i = usedTex + 1, #texPool do texPool[i]:Hide() end
        panel:SetSize(w, h)
        FitScale(lv, w, h)
        panel:Show()
        return
    end
    ClassicChrome()
    local style = DRAW[lv.style] and lv.style or "classic"
    local look = LOOK[style]
    pcall(PaintPanel, { 0.06, 0.06, 0.08, lv.bgAlpha },
        { look.border[1], look.border[2], look.border[3], lv.borderAlpha })
    usedFS, usedTex = 0, 0
    local width, y = DRAW[style](lv, Values(), look)
    for i = usedFS + 1, #fsPool do fsPool[i]:Hide() end
    for i = usedTex + 1, #texPool do texPool[i]:Hide() end
    if lv.resetButton then
        resetBtn:Show()
        y = y - RESET_ROW + 4
    else
        resetBtn:Hide()
    end
    local w = Keep("width", width) + PAD * 2
    panel:SetSize(w, -y + PAD - 2)
    FitScale(lv, w, -y + PAD - 2)
    PlaceTicks(lv, w - PAD * 2 - 2)
    panel:Show()
end
-- A few lines for the minimap button's tooltip.
function ns.LevelingSummary()
    if not S or ns.xpState ~= "ok" or not last.xp then return {} end
    local v = Values()
    return { "XP/h: " .. v.xph, "To level: " .. v.ttl, "Kills left: " .. v.kills, "Pulls left: " .. v.pulls }
end

-- From the settings: layout may change, so fit the panel again.
ns.RefreshLeveling = function() wipe(sticky); Refresh() end
-- A plain redraw (the gold frame's tick while the panel is hidden), and
-- whether a fight is on (Hide in combat covers the gold frame too).
ns.LevelingTick = function() Refresh() end
ns.HasSession = function() return S ~= nil end
ns.LevelingFighting = function() return fighting end

-- Time based lines (XP/h, session time) tick once a second.
panel:SetScript("OnUpdate", function(self, elapsed)
    self.wait = (self.wait or 0) - elapsed
    if self.wait > 0 then return end
    self.wait = 1
    ns.Timed("leveling panel", Refresh)
end)

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

ns.On("ADDON_LOADED", function(name)
    if name ~= ns.name then return end
    MagePullTrackerCharDB = MagePullTrackerCharDB or {}
    cdb = MagePullTrackerCharDB
end)

-- First load screen of this UI session: continue the session after a
-- /reload, or after a login within RELOG_GAP of logging out (1.1.0-test13,
-- Seb: he logs out inside the instance to reset it on an alt; disconnects
-- too). The minutes logged out count as paused, like AFK, so the per-hour
-- numbers hold. Longer away, or no logout time saved (a crash before any
-- save): a new session. The game only saves addon data on logout or
-- /reload, so after a crash the session continues from its last save.
local function Resume(old, isReload)
    if not (old and old.start) then return false end
    if isReload == true then return true end
    local gap = type(old.seen) == "number" and time() - old.seen
    if not (gap and gap >= 0 and gap <= RELOG_GAP) then return false end
    if old.afkSince then   -- logged out while AFK: that pause ends at the logout
        old.afk = (old.afk or 0) + math.max(0, old.seen - old.afkSince)
        old.afkSince = nil
    end
    old.afk = (old.afk or 0) + gap
    return true
end
ns.ResumeSession = Resume   -- for the tests

ns.On("PLAYER_ENTERING_WORLD", function(isLogin, isReload)
    if not ns.isMage or not cdb or S then return end
    fighting = ns.PlayerInCombat() and true or false
    local old = cdb.session
    local resumed = Resume(old, isReload)
    if resumed then
        S = old
        S.kills, S.pulls = S.kills or {}, S.pulls or {}
    else
        NewSession()
    end
    local xp, max, level, why = ReadXP()
    if xp then last.xp, last.max, last.level = xp, max, level else ns.xpState = why end
    lastRested = RestedRaw()
    LootTotals()
    moneyLast, moneyTrust = ReadMoney(), false
    -- A 0 you really had (seen as a money change, and still 0 at the
    -- logout) stays trusted across a /reload or relog of the same session,
    -- so selling loot from it is matched (1.1.2, Astra's G2). Any other 0
    -- at login may be a placeholder (test16).
    local base = S.gold0 and S.gold0.money or S.money0
    if resumed and S.zero and moneyLast == 0 and (base or 0) > 0 then moneyTrust = true end
    S.zero = moneyTrust or nil
    if (moneyLast or 0) == 0 and not moneyTrust then RecheckMoney() end
    -- level gold: same level as last time carries on (money doesn't change
    -- while logged out, so just catch up the reading); otherwise start over.
    -- Only a level above 0 counts: a 0 or hidden level at login keeps the
    -- record, and a record started without a level takes the first one
    -- read (1.1.2, Astra's G3: a moment's 0 at login started it over).
    local lvl = ns.Ask(UnitLevel, "player")
    if not (type(lvl) == "number" and lvl > 0) then lvl = nil end
    local g = cdb.levelGold
    if type(g) ~= "table" or g.v ~= LEVEL_GOLD_VERSION or (lvl and g.level ~= nil and g.level ~= lvl) then
        StartLevelGold(lvl, true)
    else
        if lvl and g.level == nil then g.level = lvl end
        g.last = ReadMoney() or g.last
    end
    GoldLog(cdb.levelGold, "login", nil, ReadMoney())
    RestoreWaiting(old, resumed)   -- loot still waiting for its price at the logout (test15)
    CheckAFK()   -- a /reload while AFK: the pause carries on, or ends now
    Refresh()
end)

ns.On("PLAYER_FLAGS_CHANGED", function(unit)
    if unit == nil or unit == "player" then CheckAFK(); Refresh() end
end)

ns.On("PLAYER_LOGOUT", function()
    if S then
        S.seen = time()
        if S.zero and ReadMoney() ~= 0 then S.zero = nil end   -- only a 0 still there at the logout
        SaveWaiting()
    end
end)

ns.On("PLAYER_XP_UPDATE", function(unit)
    if unit == nil or unit == "player" then OnXP() end
end)
-- "Level 47! Level 46 took 1h 37m, ~412 kills in 31 pulls, 58,120 XP/h."
-- Time from /played when we have it, else since the level (or the session)
-- started. Kills and pulls only count what this addon saw.
local function Recap(newLevel, playedSecs, gold)
    if not S then return end
    local L = LevelStats()
    if ns.db.leveling.recap then
        local now = time()
        local secs = playedSecs or (now - L.at)
        -- the level can be unknown when the game hides it (1.1.2)
        local parts = { newLevel and ("|cffffd100Level %d!|r Level %d took %s"):format(newLevel, newLevel - 1, Duration(secs))
                        or ("|cffffd100Level up!|r The last level took %s"):format(Duration(secs)) }
        if not playedSecs and not L.full then parts[1] = parts[1] .. " (since you logged in)" end
        local per = ns.KillXP()
        if per and per > 0 and L.base > 0 then
            local kills = ("~%s kills"):format(Num(L.base / per))
            if L.pulls > 0 then kills = kills .. (" in %d pulls"):format(L.pulls) end
            parts[#parts + 1] = kills
        end
        if now - L.at >= 60 and L.xp > 0 then parts[#parts + 1] = Num(L.xp / (now - L.at) * 3600) .. " XP/h" end
        local earned = gold and LevelGoldValue(gold) or 0
        if gold and not gold.partial and earned > 0 then parts[#parts + 1] = Coins(earned) .. " earned" end
        ns.Print(table.concat(parts, ", ") .. ".")
    end
    S.level = { at = time(), base = 0, xp = 0, pulls = 0, full = true }
end

ns.On("PLAYER_LEVEL_UP", function(newLevel)
    if not (ns.isMage and S) then return end   -- other classes: nothing saved (test15)
    local playedSecs = LevelTime()   -- the old level's /played time, before it resets
    if played.base then played.base, played.at = 0, GetTime() end
    C_Timer.After(0.5, OnXP)
    -- a level above 0, else the one after the last we knew, else unknown
    -- (the record then takes the first level read; 1.1.2)
    local lvl = (type(newLevel) == "number" and not ns.IsHidden(newLevel) and newLevel > 0) and newLevel
        or (last.level and last.level + 1) or nil
    -- money that came in up to now belongs to the old level
    local gold = cdb and CountLevelGold()
    if cdb then StartLevelGold(lvl, false) end
    C_Timer.After(1, function() Recap(lvl, playedSecs, gold) end)   -- after the killing blow's XP
end)
ns.On("PLAYER_MONEY", function()
    if not (ns.isMage and S) then return end   -- other classes: nothing saved (test15)
    OnMoney(); Refresh()
end)

ns.On("PLAYER_REGEN_DISABLED", function()
    fighting = true
    ClosePull()
    pull = NewPull()
    if ns.db and ns.db.leveling.hideInCombat then Refresh() end
end)

ns.On("PLAYER_REGEN_ENABLED", function()
    fighting = false
    if ns.db and ns.db.leveling.hideInCombat then Refresh() end
    combatEndedAt = GetTime()
    local p = pull
    C_Timer.After(AFTER_COMBAT, function() if pull == p then ClosePull() end end)
end)

-- 1.1.0-test1 to test6 had Compact (Ledger and Panel only); Simple view
-- replaces it in every style, so a saved Compact on carries over.
function ns.UpgradeLeveling(lv)
    if lv.compact ~= nil then
        if lv.compact == true then lv.simple = true end
        lv.compact = nil
    end
end

ns.OnReady(function()
    -- 0.4/0.5 had one "session" line and one "gold" line: carry an "off" over
    -- to both halves.
    local lines = ns.db.leveling.lines
    if lines.session ~= nil then
        lines.sxp, lines.stime = lines.session, lines.session
        lines.session = nil
        if lines.gold == false then lines.gph = false end
    end
    ns.UpgradeLeveling(ns.db.leveling)
    ns.MakeMovable(panel, function() return ns.db.leveling.point end)
end)

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------

function ns.ResetSession()
    if not cdb then return end
    wipe(sticky)
    NewSession()
    pull = nil
    Refresh()
    ns.Print("leveling session reset.")
end
ns.commands.xpreset = ns.ResetSession

ns.commands.golddebug = function()
    local g = cdb and cdb.levelGold
    if not g then ns.Print("gold debug: nothing recorded yet.") return end
    local m = ReadMoney()
    ns.Print(("gold this level: level %s, earned %s%s; money now %s"):format(tostring(g.level),
        Coins(g.earned or 0), g.partial and " (counting since this version loaded)" or "", m and Coins(m) or "hidden"))
    ns.Print(("counting: %s; looted this level: coin %s, items %s"):format(LootOnly() and "looted only" or "net (all money)",
        Coins(g.coin or 0), Coins(g.items or 0)))
    if S then
        local paused = Paused(time())
        ns.Print(("session: %s active%s"):format(Duration(Active(time())),
            paused > 0 and (", " .. Duration(paused) .. " paused (AFK or logged out)" .. (S.afkSince and " (AFK now)" or "")) or ""))
    end
    if not g.log or #g.log == 0 then ns.Print("no money changes logged yet.") return end
    for _, e in ipairs(g.log) do
        local when = date("%m-%d %H:%M:%S", e.t)
        if e.k == "gain" then ns.Print(("%s  +%s  (%s to %s)"):format(when, Coins(e.b - e.a), Coins(e.a), Coins(e.b)))
        elseif e.k == "skip" then ns.Print(("%s  not counted: money read 0 just before, now %s"):format(when, Coins(e.b)))
        elseif e.k == "sale" then ns.Print(("%s  sold at a vendor +%s (%s of it was looted items, already counted)"):format(when, Coins(e.a), Coins(e.b)))
        elseif e.k == "zero" then ns.Print(("%s  money read as 0 (was %s)"):format(when, Coins(e.a)))
        elseif e.k == "late" then ns.Print(("%s  an item sold before its price loaded: %s of that sale was the item, already counted"):format(when, Coins(e.a)))
        else ns.Print(("%s  login/reload, money %s"):format(when, e.b and Coins(e.b) or "hidden")) end
    end
end

ns.commands.lootdebug = function()
    debugLoot = not debugLoot
    local api = type(Auctionator) == "table" and type(Auctionator.API) == "table" and Auctionator.API.v1
    ns.Print("loot debug " .. (debugLoot and ("on: every looted item prints here with its price. Auctionator: "
        .. (type(api) == "table" and (ns.db.leveling.itemAH and "found, used" or "found, off in settings") or "not loaded")
        .. ".") or "off."))
    if debugLoot then
        local t = LootTotals()
        if t then
            ns.Print(("looted items this session: %s, of which %s sold at a vendor since; looted coin %s"):format(
                Coins(t.items), Coins(t.offset), Coins(S.coin or 0)))
            if (t.lost or 0) > 0 or #waiting > 0 then
                ns.Print(("items whose info never loaded (counted 0): %d; waiting now: %d"):format(t.lost or 0, #waiting))
            end
        end
    end
end

ns.commands.xpdebug = function()
    debugXP = not debugXP
    ns.Print("XP debug " .. (debugXP and "on: every XP change prints here. Kill a pack and compare the count." or "off."))
    if debugXP then
        local xp, max, level, why = ReadXP()
        ns.Print(xp and ("XP %s / %s, level %s, rested %s"):format(Num(xp), Num(max), tostring(level), Num(Rested()))
            or ("XP not readable (" .. why .. ")"))
    end
end
