-- Mage Pull Tracker: fonts for the hit popup and summary. The game's own
-- fonts, any registered with LibSharedMedia, and a custom file dropped in
-- the addon's Fonts folder.

local ADDON, ns = ...

ns.BUILTIN_FONTS = {
    { name = "Friz Quadrata", path = "Fonts\\FRIZQT__.TTF" },
    { name = "Arial Narrow",  path = "Fonts\\ARIALN.TTF" },
    { name = "Morpheus",      path = "Fonts\\MORPHEUS.TTF" },
    { name = "Skurri",        path = "Fonts\\SKURRI.TTF" },
    { name = "Custom font",   path = "Interface\\AddOns\\" .. ADDON .. "\\Fonts\\custom.ttf" },
}
ns.OUTLINES = { "OUTLINE", "THICKOUTLINE", "NONE" }
ns.OUTLINE_NAMES = { OUTLINE = "Outline", THICKOUTLINE = "Thick outline", NONE = "None (shadow)" }

local function LSM()
    return LibStub and LibStub("LibSharedMedia-3.0", true)
end

-- Every font name: built-in first, then SharedMedia's (sorted).
function ns.FontNames()
    local names, seen = {}, {}
    for _, f in ipairs(ns.BUILTIN_FONTS) do
        table.insert(names, f.name)
        seen[f.name] = true
    end
    local lsm = LSM()
    if lsm then
        local extra = {}
        for _, n in ipairs(lsm:List("font") or {}) do
            if not seen[n] then
                table.insert(extra, n)
                seen[n] = true
            end
        end
        table.sort(extra)
        for _, n in ipairs(extra) do table.insert(names, n) end
    end
    return names
end

function ns.FontPath(name)
    for _, f in ipairs(ns.BUILTIN_FONTS) do
        if f.name == name then return f.path end
    end
    local lsm = LSM()
    if lsm and lsm:IsValid("font", name) then return lsm:Fetch("font", name) end
    return nil
end

-- For the leveling panel and the cast counts: "default" (or a font that
-- isn't there) means the game's own font.
ns.DEFAULT_FONT = "default"
function ns.FontFile(name)
    return (name and name ~= ns.DEFAULT_FONT and ns.FontPath(name)) or STANDARD_TEXT_FONT
end

-- Dropdown items: "Game default" first, then every font, each shown in itself.
function ns.FontItems(withDefault)
    local items = {}
    if withDefault then items[1] = { value = ns.DEFAULT_FONT, text = "Game default", font = STANDARD_TEXT_FONT } end
    for _, name in ipairs(ns.FontNames()) do
        items[#items + 1] = { value = name, text = name, font = ns.FontPath(name) }
    end
    return items
end

-- Sets a font by path. A file that doesn't load leaves the standard font
-- in place; returns false in that case.
function ns.SetFontSafe(fs, path, size, flags)
    local function norm(p) return type(p) == "string" and p:lower():gsub("/", "\\") or "" end
    fs:SetFont(STANDARD_TEXT_FONT, size, flags)
    local std = fs:GetFont()
    if not path then return false end
    local called, ret = pcall(fs.SetFont, fs, path, size, flags)
    local cur = fs:GetFont()
    local ok = called and ret ~= false and (cur ~= std or norm(path) == norm(STANDARD_TEXT_FONT))
    if not ok then fs:SetFont(STANDARD_TEXT_FONT, size, flags) end
    return ok
end

-- A font object in a given font, for places that don't allow SetFont on
-- their text (the game's dropdown menus: the menu blocks SetFont on its
-- rows, SetFontObject is allowed). nil if the font doesn't load.
local previewFonts, previewCount = {}, 0
function ns.PreviewFontObject(path, size)
    if not path then return nil end
    local key = path .. ":" .. size
    if previewFonts[key] ~= nil then return previewFonts[key] or nil end
    local obj
    if CreateFont then
        previewCount = previewCount + 1
        local ok, o = pcall(CreateFont, "MagePullTrackerPreviewFont" .. previewCount)
        if ok and o and ns.SetFontSafe(o, path, size, "") then obj = o end
    end
    previewFonts[key] = obj or false
    return obj
end

ns.fontMissing = false   -- the chosen popup font couldn't be loaded

-- Applies the popup font setting (font + outline) at a size.
function ns.ApplyPopupFont(fs, size)
    local outline = ns.db.hits.outline
    local flags = outline == "NONE" and "" or outline
    ns.fontMissing = not ns.SetFontSafe(fs, ns.FontPath(ns.db.hits.font), size, flags)
    if outline == "NONE" then
        fs:SetShadowOffset(1, -1)
        fs:SetShadowColor(0, 0, 0, 1)
    else
        fs:SetShadowOffset(0, 0)
    end
end
