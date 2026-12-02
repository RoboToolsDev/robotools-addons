-- RoboToolsCore: TSM's look for our windows. Reads the player's TSM theme (TSM > Settings > Appearance >
-- Themes) and uses TSM's fonts, so our side panels match TSM's windows next to them. Read-only: TSM's saved
-- settings are never written, and TSM's font files are used from its own folder, never copied.
--
-- TSM 4.15 builds every theme color from three OKLCH ramps (Neutral / Primary / Secondary: a hue and a
-- chroma each), and each UI role is a lightness step on one ramp (LibTSMApp Service/ThemeColorSets.lua).
-- The OKLCH -> RGB math is ported from LibTSMUtil (Source/UI/OKLCH.lua, MIT license, TradeSkillMaster),
-- which implements Bjorn Ottosson's OKLab, so our colors come out exactly like TSM's.
--
-- Theme.Text(fontString, role) and UI.Box(frame, ...) register what they style; Theme.Refresh() re-applies
-- the current theme to all of it (side panels call it each time they show, so a theme switch in TSM shows
-- up without a /reload). Always on: every module's UI follows the player's TSM theme.

local _, ns = ...
local Core = ns.Core

local Theme = {}
Core.Theme = Theme

-- ============================================================================
-- OKLCH -> sRGB (ported from LibTSMUtil UI/OKLCH.lua)
-- Copyright (c) 2019-present TradeSkillMaster LLC (https://tradeskillmaster.com). MIT License: the same
-- terms as this addon's own LICENSE file.
-- ============================================================================

local DEG_TO_RAD = math.pi / 180
local GAMUT_EPSILON, GAMUT_ITERATIONS, MAX_CHROMA = 0.0001, 24, 0.5

local function FromLinear(c)
  if c > 0.0031308 then return 1.055 * (c ^ (1 / 2.4)) - 0.055 end
  return 12.92 * c
end

local function OKLabToLinearRGB(L, A, B)
  local l = L + 0.3963377774 * A + 0.2158037573 * B
  local m = L - 0.1055613458 * A - 0.0638541728 * B
  local s = L - 0.0894841775 * A - 1.2914855480 * B
  l, m, s = l * l * l, m * m * m, s * s * s
  return 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
end

local function LCHToLinearRGB(l, c, h)
  local hrad = h * DEG_TO_RAD
  return OKLabToLinearRGB(l, c * math.cos(hrad), c * math.sin(hrad))
end

local function InGamut(r, g, b)
  return r >= -GAMUT_EPSILON and r <= 1 + GAMUT_EPSILON and g >= -GAMUT_EPSILON and g <= 1 + GAMUT_EPSILON
    and b >= -GAMUT_EPSILON and b <= 1 + GAMUT_EPSILON
end

local function MaxChroma(l, h)
  if l <= 0 or l >= 100 then return 0 end
  local low, high = 0, MAX_CHROMA
  for _ = 1, GAMUT_ITERATIONS do
    local mid = (low + high) / 2
    if InGamut(LCHToLinearRGB(l / 100, mid, h)) then low = mid else high = mid end
  end
  return low
end

local function Channel(v)
  return math.floor(FromLinear(math.min(math.max(v, 0), 1)) * 255 + 0.5)
end

-- Lightness 0-100, chroma, hue in degrees -> r, g, b from 0 to 255 (chroma capped to the RGB gamut)
---@param l number
---@param c number
---@param h number
---@return number r, number g, number b
function Theme.ToRGB(l, c, h)
  if l <= 0 then return 0, 0, 0 end
  if l >= 100 then return 255, 255, 255 end
  c = math.min(c, MaxChroma(l, h))
  local r, g, b = LCHToLinearRGB(l / 100, c, h)
  return Channel(r), Channel(g), Channel(b)
end

-- ============================================================================
-- TSM's themes and the roles we use
-- ============================================================================

-- Hue and chroma of each built-in theme's ramps (TSM's ThemeColorSets.lua)
local THEMES = {
  default = { neutral = { 196.9, 0.008 }, primary = { 197.0, 0.007 }, secondary = { 253.0, 0.022 } },
  dalaran = { neutral = { 286.9, 0.063 }, primary = { 286.9, 0.063 }, secondary = { 286.9, 0.063 } },
  swampOfSorrows = { neutral = { 169.7, 0.029 }, primary = { 169.7, 0.029 }, secondary = { 169.7, 0.029 } },
  orgrimmar = { neutral = { 32.8, 0.081 }, primary = { 32.8, 0.081 }, secondary = { 32.8, 0.081 } },
  stormwind = { neutral = { 219.1, 0.017 }, primary = { 219.1, 0.017 }, secondary = { 219.1, 0.017 } },
}
Theme.THEMES = THEMES
local ACCENT = { 94.2, 0.168 } -- TSM's gold, the same in every theme

-- Our roles -> TSM's color token (ramp, lightness step)
---@alias RoboTools.ColorRole "bg"|"box"|"boxHigh"|"border"|"outline"|"text"|"textDim"|"accent"
local ROLES = {
  bg = { "neutral", 18 },      -- surface/main: window background
  box = { "neutral", 22 },     -- container/low: tabs, buttons
  boxHigh = { "neutral", 30 }, -- container/high: the open tab, a hovered button
  border = { "neutral", 40 },  -- outline/variant
  outline = { "neutral", 70 }, -- outline/main: scrollbar thumbs
  text = { "neutral", 96 },    -- on/surface
  textDim = { "neutral", 80 }, -- on/surface/low
  accent = { ACCENT, 80 },     -- accent/main
}

-- TSM's green and red (positive/main, error/main): built from its shared ramps, so they're the same in
-- every TSM theme. r, g, b from 0 to 255. Used for the market trend's up / down caret and percent.
Theme.POSITIVE = { Theme.ToRGB(76, 0.201, 151.5) }
Theme.NEGATIVE = { Theme.ToRGB(65, 0.232, 28.7) }

-- TSM's auction percent colors (its Theme AUCTION_PCT_COLORS), the same in every theme: a percent under the
-- first number gets that r, g, b (0-255). Blue, green, yellow, orange, red.
Theme.AUCTION_PCT = {
  { 50, 32, 118, 247 }, { 80, 79, 247, 32 }, { 110, 225, 247, 32 }, { 135, 247, 122, 32 }, { math.huge, 247, 45, 32 },
}

local function PercentBand(pct)
  for _, band in ipairs(Theme.AUCTION_PCT) do
    if pct < band[1] then return band end
  end
end

-- r, g, b (0-1) for a percent, in TSM's auction percent colors
---@param pct number
---@return number r, number g, number b
function Theme.PercentColor(pct)
  local band = PercentBand(pct)
  return band[2] / 255, band[3] / 255, band[4] / 255
end

-- "|cffRRGGBB" for a percent, in TSM's auction percent colors; close it with "|r"
---@param pct number
---@return string
function Theme.PercentCode(pct)
  local band = PercentBand(pct)
  return ("|cff%02x%02x%02x"):format(band[2], band[3], band[4])
end

local function Ramp(v)
  if type(v) == "table" and type(v[1]) == "number" and type(v[2]) == "number" then return v end
end

-- The active TSM theme: its ramps { neutral, primary, secondary } and its key. TSM's Default when
-- TSM isn't loaded, the key is unknown, or its saved settings look different from what we expect.
---@return table ramps each ramp is { hue, chroma }
---@return string key
function Theme.TSMTheme()
  local key = Core.TSM.Global("theme")
  if key == "custom" then
    local c = Core.TSM.Global("customTheme")
    if type(c) ~= "table" then c = {} end
    local d = THEMES.default
    return { neutral = Ramp(c.surface) or d.neutral, primary = Ramp(c.primary) or d.primary,
      secondary = Ramp(c.secondary) or d.secondary }, "custom"
  end
  if type(key) == "string" and THEMES[key] then return THEMES[key], key end
  return THEMES.default, "default"
end

local palette, paletteSig

-- { role = { r, g, b } (0-1) } for the active TSM theme
---@return table<RoboTools.ColorRole, number[]>
function Theme.Palette()
  local ramps = Theme.TSMTheme()
  local sig = table.concat({ ramps.neutral[1], ramps.neutral[2], ramps.primary[1], ramps.primary[2],
    ramps.secondary[1], ramps.secondary[2] }, ",")
  if sig ~= paletteSig then
    palette = {}
    for role, spec in pairs(ROLES) do
      local ramp = type(spec[1]) == "table" and spec[1] or ramps[spec[1]]
      local r, g, b = Theme.ToRGB(spec[2], ramp[2], ramp[1])
      palette[role] = { r / 255, g / 255, b / 255 }
    end
    paletteSig = sig
  end
  return palette
end

-- r, g, b (0-1) for a role
---@param role RoboTools.ColorRole
---@return number r, number g, number b
function Theme.Color(role)
  local c = Theme.Palette()[role]
  return c[1], c[2], c[3]
end

-- r, g, b (0-1) for a role, or "positive" / "negative" (TSM's green / red, the same in every theme)
---@param role RoboTools.ColorRole|"positive"|"negative"
---@return number r, number g, number b
function Theme.RGB(role)
  if role == "positive" or role == "negative" then
    local c = role == "positive" and Theme.POSITIVE or Theme.NEGATIVE
    return c[1] / 255, c[2] / 255, c[3] / 255
  end
  return Theme.Color(role)
end

-- "|cffRRGGBB" for a role (see Theme.RGB), to color part of a line of text; close it with "|r"
---@param role RoboTools.ColorRole|"positive"|"negative"
---@return string
function Theme.Code(role)
  local r, g, b = Theme.RGB(role)
  local function Byte(v) return math.max(0, math.min(255, math.floor(v * 255 + 0.5))) end
  return ("|cff%02x%02x%02x"):format(Byte(r), Byte(g), Byte(b))
end

-- ============================================================================
-- Sizes (px) every window shares. Change one here and every module follows.
-- ============================================================================

Theme.SIZE = {
  panel = 280,      -- side panels and popups next to TSM's windows (Craft Links, Group Mail Fix, Group Picker)
  row = 20,         -- a list row in a side panel
  tsmRow = 24,      -- TSM's own row height (its group tree, its toolbars, its search boxes)
  button = 22,      -- buttons, dropdowns, tabs
  pad = 8,          -- padding inside a window
  gutter = 16,      -- room a scroll list leaves on its right for the thin scrollbar
  icon = 14,        -- TSM's icons
  radius = 4,       -- rounded corners of controls (buttons, inputs, menus, section boxes)
  windowRadius = 6, -- rounded corners of windows and popups, like TSM's windows
}

-- How solid a popup's background is (the picker, text windows, menus, small info boxes). Windows docked to
-- TSM's use the player's Window background setting instead (UI.Opacity).
Theme.POPUP_ALPHA = 0.97

-- TSM's media folder: its fonts and icon sheet are used from there, never copied
Theme.MEDIA = "Interface\\Addons\\TradeSkillMaster\\Media\\"

-- ============================================================================
-- Fonts: TSM's Montserrat (text) and Roboto (numbers), from TSM's own folder
-- ============================================================================

local FONT_DIR = Theme.MEDIA .. "Fonts\\"
-- role -> TSM font file and size (TSM's text style), its color role, then the Blizzard font used if TSM's
-- file can't be loaded
---@alias RoboTools.TextRole "title"|"header"|"text"|"dim"|"windowName"|"number"|"glyph"|"action"
local TEXT_ROLES = {
  title = { "Montserrat\\Montserrat-SemiBold.ttf", 13, "text", "GameFontNormal" },        -- body/medium/small
  header = { "Montserrat\\Montserrat-SemiBold.ttf", 11, "accent", "GameFontNormalSmall" }, -- body/medium/x-small
  text = { "Montserrat\\Montserrat-Medium.ttf", 11, "text", "GameFontHighlightSmall" },     -- body/regular/x-small
  dim = { "Montserrat\\Montserrat-Medium.ttf", 11, "textDim", "GameFontDisableSmall" },
  windowName = { "Montserrat\\Montserrat-ExtraBold.ttf", 13, "textDim", "GameFontNormal" }, -- a window's name (bags)
  number = { "Roboto\\Roboto-Medium.ttf", 11, "textDim", "GameFontHighlightSmall" },        -- numeric/regular/x-small
  glyph = { "Montserrat\\Montserrat-ExtraBold.ttf", 16, "text", "GameFontNormalLarge" },  -- the < / > collapse button
  action = { "Montserrat\\Montserrat-ExtraBold.ttf", 16, "accent", "GameFontNormalLarge" }, -- a row's + / - button
}
Theme.TEXT_ROLES = TEXT_ROLES

local fonts = {} -- role -> our font object, or false if TSM's file couldn't be loaded

local function TSMFont(role)
  if fonts[role] == nil then
    local spec = TEXT_ROLES[role]
    local f = CreateFont and CreateFont("RoboToolsFont_" .. role)
    local ok = false
    if f then
      ok = f:SetFont(FONT_DIR .. spec[1], spec[2], "") ~= false and f:GetFont() ~= nil
    end
    fonts[role] = ok and f or false
  end
  return fonts[role] or nil
end

-- Font object for a role: TSM's font, or the Blizzard one if TSM's file can't be loaded
---@param role RoboTools.TextRole
---@return table font
function Theme.Font(role)
  return TSMFont(role) or _G[TEXT_ROLES[role][4]]
end

-- ============================================================================
-- Styling + refresh
-- ============================================================================

local texts = setmetatable({}, { __mode = "k" }) -- FontString -> role
local refreshers = {} -- fn() run after a refresh (e.g. a tab bar re-coloring its open tab)
Theme.boxes = setmetatable({}, { __mode = "k" }) -- frame -> its UI.Box args (Core/UI.lua fills it)

local function ApplyText(fs, role)
  local spec = TEXT_ROLES[role]
  local font = Theme.Font(role)
  if font then fs:SetFontObject(font) end
  fs:SetTextColor(Theme.Color(spec[3]))
end

-- Styles a FontString for a role (title / header / text / dim / number) and keeps it styled on refresh
---@param fs table a FontString
---@param role RoboTools.TextRole
---@return table fs
function Theme.Text(fs, role)
  texts[fs] = role
  ApplyText(fs, role)
  return fs
end

-- Runs fn after every Theme.Refresh, for anything that paints its own colors
---@param fn fun()
function Theme.OnRefresh(fn)
  refreshers[#refreshers + 1] = fn
end

-- Re-applies the current theme to everything styled (cheap; a few dozen font strings and frames)
function Theme.Refresh()
  for fs, role in pairs(texts) do ApplyText(fs, role) end
  if Theme.ApplyBoxes then Theme.ApplyBoxes() end
  for _, fn in ipairs(refreshers) do fn() end
end
