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

local addonFolder, ns = ...
local Core = ns.Core

local Theme = {}
Core.Theme = Theme

-- ============================================================================
-- OKLCH -> sRGB (ported from LibTSMUtil UI/OKLCH.lua)
-- Copyright (c) 2019-present TradeSkillMaster LLC (https://tradeskillmaster.com). MIT License: the same
-- terms as this addon's own LICENSE file.
-- ============================================================================

-- An OKLCH color is a lightness, a chroma (how colorful) and a hue (an angle on the color wheel). It turns
-- into the RGB a screen shows in three steps: OKLCH -> OKLab (the same color on two color axes instead of an
-- angle) -> linear RGB (light intensity) -> sRGB (what the game takes). The numbers are OKLab's own.

local DEGREES_TO_RADIANS = math.pi / 180
-- The most chroma a lightness + hue can have and still be a real RGB color ("in gamut") is found by halving
-- the range GAMUT_ITERATIONS times; a channel may miss 0-1 by GAMUT_EPSILON and still count.
local GAMUT_EPSILON, GAMUT_ITERATIONS, MAX_CHROMA = 0.0001, 24, 0.5

-- One linear-light channel (0-1) as the sRGB value a screen takes (0-1): the standard sRGB gamma curve
local function LinearToSRGB(linear)
  if linear > 0.0031308 then return 1.055 * (linear ^ (1 / 2.4)) - 0.055 end
  return 12.92 * linear
end

-- OKLab (lightness 0-1, its green-red axis, its blue-yellow axis) -> linear r, g, b. `long`, `medium` and
-- `short` are the eye's three cone responses, which OKLab is defined through.
local function OKLabToLinearRGB(lightness, greenRed, blueYellow)
  local long = lightness + 0.3963377774 * greenRed + 0.2158037573 * blueYellow
  local medium = lightness - 0.1055613458 * greenRed - 0.0638541728 * blueYellow
  local short = lightness - 0.0894841775 * greenRed - 1.2914855480 * blueYellow
  long, medium, short = long * long * long, medium * medium * medium, short * short * short
  return 4.0767416621 * long - 3.3077115913 * medium + 0.2309699292 * short,
    -1.2684380046 * long + 2.6097574011 * medium - 0.3413193965 * short,
    -0.0041960863 * long - 0.7034186147 * medium + 1.7076147010 * short
end

-- OKLCH (lightness 0-1, chroma, hue in degrees) -> linear r, g, b
local function LCHToLinearRGB(lightness, chroma, hue)
  local hueRadians = hue * DEGREES_TO_RADIANS
  return OKLabToLinearRGB(lightness, chroma * math.cos(hueRadians), chroma * math.sin(hueRadians))
end

local function InGamut(r, g, b)
  return r >= -GAMUT_EPSILON and r <= 1 + GAMUT_EPSILON and g >= -GAMUT_EPSILON and g <= 1 + GAMUT_EPSILON
    and b >= -GAMUT_EPSILON and b <= 1 + GAMUT_EPSILON
end

-- The most chroma a lightness (0-100) and hue can have and still be a real RGB color
local function MaxChroma(lightness, hue)
  if lightness <= 0 or lightness >= 100 then return 0 end
  local low, high = 0, MAX_CHROMA
  for _ = 1, GAMUT_ITERATIONS do
    local middle = (low + high) / 2
    if InGamut(LCHToLinearRGB(lightness / 100, middle, hue)) then low = middle else high = middle end
  end
  return low
end

-- One linear channel as a whole number from 0 to 255
local function LinearToByte(linear)
  return math.floor(LinearToSRGB(math.min(math.max(linear, 0), 1)) * 255 + 0.5)
end

-- Lightness 0-100, chroma, hue in degrees -> r, g, b from 0 to 255 (chroma capped to the RGB gamut)
---@param lightness number
---@param chroma number
---@param hue number
---@return number r, number g, number b
function Theme.ToRGB(lightness, chroma, hue)
  if lightness <= 0 then return 0, 0, 0 end
  if lightness >= 100 then return 255, 255, 255 end
  chroma = math.min(chroma, MaxChroma(lightness, hue))
  local r, g, b = LCHToLinearRGB(lightness / 100, chroma, hue)
  return LinearToByte(r), LinearToByte(g), LinearToByte(b)
end

-- ============================================================================
-- TSM's themes and the roles we use
-- ============================================================================

-- A ramp is { hue, chroma }, the way TSM saves a Custom theme's: these name the two positions
local HUE, CHROMA = 1, 2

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

-- Our roles -> TSM's color token: which ramp it's on (a theme ramp's name, or ACCENT itself) and how light
---@alias RoboTools.ColorRole "background"|"box"|"boxHigh"|"border"|"outline"|"text"|"textDim"|"accent"
local ROLES = {
  background = { ramp = "neutral", lightness = 18 }, -- surface/main: window background
  box = { ramp = "neutral", lightness = 22 },     -- container/low: tabs, buttons
  boxHigh = { ramp = "neutral", lightness = 30 }, -- container/high: the open tab, a hovered button
  border = { ramp = "neutral", lightness = 40 },  -- outline/variant
  outline = { ramp = "neutral", lightness = 70 }, -- outline/main: scrollbar thumbs
  text = { ramp = "neutral", lightness = 96 },    -- on/surface
  textDim = { ramp = "neutral", lightness = 80 }, -- on/surface/low
  accent = { ramp = ACCENT, lightness = 80 },     -- accent/main
}

-- TSM's green and red (positive/main, error/main): built from its shared ramps, so they're the same in
-- every TSM theme. r, g, b from 0 to 255. Used for the market trend's up / down caret and percent.
Theme.POSITIVE = { Theme.ToRGB(76, 0.201, 151.5) }
Theme.NEGATIVE = { Theme.ToRGB(65, 0.232, 28.7) }
-- An amber between them for "check this" (a setting that needs a look); also the same in every theme
Theme.WARNING = { Theme.ToRGB(78, 0.16, 65) }

-- TSM's auction percent colors (its Theme AUCTION_PCT_COLORS), the same in every theme: a percent under
-- `below` gets that color (r, g, b from 0 to 255). Blue, green, yellow, orange, red.
local AUCTION_PERCENT_BANDS = {
  { below = 50, 32, 118, 247 }, { below = 80, 79, 247, 32 }, { below = 110, 225, 247, 32 },
  { below = 135, 247, 122, 32 }, { below = math.huge, 247, 45, 32 },
}

-- r, g, b (0-255) of the band a percent falls in
local function PercentBytes(percent)
  for _, band in ipairs(AUCTION_PERCENT_BANDS) do
    if percent < band.below then return band[1], band[2], band[3] end
  end
end

-- r, g, b (0-1) for a percent, in TSM's auction percent colors
---@param percent number
---@return number r, number g, number b
function Theme.PercentColor(percent)
  local r, g, b = PercentBytes(percent)
  return r / 255, g / 255, b / 255
end

-- "|cffRRGGBB" for a percent, in TSM's auction percent colors; close it with "|r"
---@param percent number
---@return string
function Theme.PercentCode(percent)
  return ("|cff%02x%02x%02x"):format(PercentBytes(percent))
end

-- `saved` if it's a usable ramp ({ hue, chroma }, both numbers), else nil
local function ValidRamp(saved)
  if type(saved) == "table" and type(saved[HUE]) == "number" and type(saved[CHROMA]) == "number" then
    return saved
  end
end

-- The Custom theme's ramps, read again on every call into this one table (each window opening and item tooltip
-- asks, through Theme.ReadTSMTheme, so it makes none)
local customRamps = {}
local NO_CUSTOM_THEME = {} -- what a Custom theme with nothing usable saved counts as

-- Where TSM's theme setting is read: fn(name) -> its saved value ("theme" = the theme's key, "customTheme" = the
-- Custom theme's ramps), handed over by the Suite as it loads (Suite/Stores.lua); nil until then
local themeSource

---@param read fun(name: string): any
function Theme.UseThemeSource(read)
  themeSource = read
end

local function ThemeSetting(name)
  return themeSource and themeSource(name)
end

-- The active TSM theme: its ramps { neutral, primary, secondary } and its key. TSM's Default when
-- TSM isn't loaded, the key is unknown, its saved settings look different from what we expect, or the theme
-- wasn't handed its source yet.
-- Read the ramps right away: for the Custom theme the next call fills the same table again.
---@return table ramps each ramp is { hue, chroma }
---@return string key
function Theme.TSMTheme()
  local key = ThemeSetting("theme")
  if key == "custom" then
    local custom = ThemeSetting("customTheme")
    if type(custom) ~= "table" then custom = NO_CUSTOM_THEME end
    local fallback = THEMES.default
    -- (TSM calls the Custom theme's neutral ramp "surface")
    customRamps.neutral = ValidRamp(custom.surface) or fallback.neutral
    customRamps.primary = ValidRamp(custom.primary) or fallback.primary
    customRamps.secondary = ValidRamp(custom.secondary) or fallback.secondary
    return customRamps, "custom"
  end
  if type(key) == "string" and THEMES[key] then return THEMES[key], key end
  return THEMES.default, "default"
end

-- The palette is only rebuilt when the theme's ramps change. builtFrom = the six numbers it was built from: the
-- hue and chroma of the neutral, primary and secondary ramps.
local palette
local builtFrom = {}

-- Whether the palette was built from these ramps: six comparisons, nothing made.
local function IsBuiltFrom(ramps)
  local neutral, primary, secondary = ramps.neutral, ramps.primary, ramps.secondary
  return neutral[HUE] == builtFrom[1] and neutral[CHROMA] == builtFrom[2]
    and primary[HUE] == builtFrom[3] and primary[CHROMA] == builtFrom[4]
    and secondary[HUE] == builtFrom[5] and secondary[CHROMA] == builtFrom[6]
end

-- Reads TSM's theme again and rebuilds the palette if its ramps changed. Theme.Refresh calls it (every window as it
-- opens) and so does each item tooltip, so a theme switched in TSM shows at the next window or tooltip; a color read
-- in between uses the palette as it was last read, so no paint asks TSM's saved settings. true when it rebuilt the
-- palette (the theme changed since the last read).
---@return boolean changed
function Theme.ReadTSMTheme()
  local ramps = Theme.TSMTheme()
  if palette and IsBuiltFrom(ramps) then return false end
  palette = {}
  for role, token in pairs(ROLES) do
    local ramp = type(token.ramp) == "table" and token.ramp or ramps[token.ramp]
    local r, g, b = Theme.ToRGB(token.lightness, ramp[CHROMA], ramp[HUE])
    palette[role] = { r / 255, g / 255, b / 255 }
  end
  builtFrom[1], builtFrom[2] = ramps.neutral[HUE], ramps.neutral[CHROMA]
  builtFrom[3], builtFrom[4] = ramps.primary[HUE], ramps.primary[CHROMA]
  builtFrom[5], builtFrom[6] = ramps.secondary[HUE], ramps.secondary[CHROMA]
  return true
end

-- { role = { r, g, b } (0-1) } for TSM's theme as last read (Theme.ReadTSMTheme; the first call reads it)
---@return table<RoboTools.ColorRole, number[]>
function Theme.Palette()
  if not palette then Theme.ReadTSMTheme() end
  return palette
end

-- r, g, b (0-1) for a role
---@param role RoboTools.ColorRole
---@return number r, number g, number b
function Theme.Color(role)
  local color = Theme.Palette()[role]
  return color[1], color[2], color[3]
end

-- The colors that are the same in every theme, by the name Theme.RGB takes
local FIXED_COLORS = { positive = Theme.POSITIVE, negative = Theme.NEGATIVE, warning = Theme.WARNING }

-- r, g, b (0-1) for a role, or "positive" / "negative" / "warning" (TSM's green and red and our amber, the same in
-- every theme)
---@param role RoboTools.ColorRole|"positive"|"negative"|"warning"
---@return number r, number g, number b
function Theme.RGB(role)
  local fixed = FIXED_COLORS[role]
  if fixed then return fixed[1] / 255, fixed[2] / 255, fixed[3] / 255 end
  return Theme.Color(role)
end

-- One color channel (0-1) as a whole number from 0 to 255
local function ChannelToByte(channel)
  return math.max(0, math.min(255, math.floor(channel * 255 + 0.5)))
end

-- "|cffRRGGBB" for r, g, b from 0 to 1 (the one place a color becomes a text color code); close it with "|r"
---@param r number
---@param g number
---@param b number
---@return string
function Theme.HexCode(r, g, b)
  return ("|cff%02x%02x%02x"):format(ChannelToByte(r), ChannelToByte(g), ChannelToByte(b))
end

-- "|cffRRGGBB" for a role (see Theme.RGB), to color part of a line of text; close it with "|r"
---@param role RoboTools.ColorRole|"positive"|"negative"|"warning"
---@return string
function Theme.Code(role)
  return Theme.HexCode(Theme.RGB(role))
end

-- ============================================================================
-- Sizes (px) every window shares. Change one here and every module follows.
-- ============================================================================

Theme.SIZE = {
  panel = 280,      -- side panels and popups next to TSM's windows (RT Mail, RT Group Picker)
  row = 20,         -- a list row in a side panel
  tsmRow = 24,      -- TSM's own row height (its group tree, its toolbars, its search boxes)
  windowTitle = 26, -- the title strip on top of our own windows: windows docked side by side (the bags and the
                    -- groups sidebar) share it, so their names and the toolbar rows under them line up
  button = 22,      -- buttons, dropdowns, tabs
  -- Spacing, all steps of 4 (UI.WindowChrome and UI.FooterRow place a window's parts with them; a window keeps
  -- no edge of its own)
  gap = 4,          -- between two controls in a row (the gear and the X, an icon and its label)
  pad = 8,          -- inside a docked window or side panel; between stacked controls
  edge = 12,        -- a standalone window's or popup's edge to what's in it
  section = 16,     -- between two unrelated controls or groups
  gutter = 16,      -- room a scroll list leaves on its right for the thin scrollbar
  icon = 14,        -- TSM's icons
  radius = 4,       -- rounded corners of controls (buttons, inputs, menus, section boxes)
  windowRadius = 6, -- rounded corners of windows and popups, like TSM's windows
}

-- Every window's opening and smallest size, in one table so a skin reaches them and ui-design.md's "Panel
-- resizing" table can't drift from them (test_layout compares the two). width / height = what it opens at (a saved
-- size wins), minWidth / minHeight = the smallest its grip makes it. A size left out is worked out from what the
-- window shows (said beside it).
local PANEL = Theme.SIZE.panel
Theme.SIZE.windows = {
  settings = { height = 660 },        -- width: the page list + one page; it opens at its smallest
  flagEditor = { width = 900, height = 600, minWidth = 720, minHeight = 480 },
  textWindow = { width = 620, height = 420, minWidth = 360, minHeight = 240 }, -- (a window can ask for its own)
  import = { width = 560, height = 440, minHeight = 320 }, -- RT Setup's Import a setup (a text window)
  textPopup = { width = 320, height = 112 },
  confirm = { width = 380, copyWidth = 480 }, -- height: its text; a copy popup is wider, for a whole web address
  properties = { width = 340, height = 290, minWidth = 320, minHeight = 290 }, -- RT Group Picker's Properties
  bags = { height = 400, minHeight = 160 }, -- width: whole columns; height: what it shows, after it first opens
  groupsSidebar = { width = PANEL, height = 400, minHeight = 502 }, -- height: the bags' it docks on
  mailPanel = { width = PANEL, height = 480 }, -- height: TSM's mail window it docks on
}

-- Hover tips (UI.AddTip): the gap between a tip and what it sits beside, how long the mouse rests on cut text
-- before its full text shows (seconds), the room inside that box, and how wide it grows before its text wraps
Theme.TIP = {
  gap = 4,
  revealDelay = 0.8,
  pad = 4,
  maxWidth = 320,
}

-- How solid a popup's background is (text windows, menus, small info boxes). Windows docked to
-- TSM's use the player's Window background setting instead (UI.Opacity).
Theme.POPUP_ALPHA = 0.97

-- How dark the wash is over a window while a confirm popup asks about it (UI.ShowDim). Tuned by eye in the game.
Theme.DIM_ALPHA = 0.6

-- How faint something that can't be used now is drawn (a disabled button, a grayed menu entry). Dim text alone
-- wasn't enough: a dead button read as live.
Theme.DISABLED_ALPHA = 0.45

-- The gold "look here" glow (the tour's lit section and its buttons, the group tree's row for the bag item the mouse
-- rests on): its pulse, alpha low to high and back, seconds each way; its edge's width; the wash inside a lit row
Theme.GLOW = { alphaLow = 0.35, alphaHigh = 1, seconds = 0.8, line = 2, fillAlpha = 0.25 }

-- State notes on a settings page (Page:Note): text-colored words on a strip tinted with the state's color, a bar of
-- that color on its left. The bar and tint say "a note, not a header"; the color says which state.
Theme.NOTE = {
  bar = 3,          -- the state bar's width
  fillAlpha = 0.15, -- how strong the tint behind the words is
  pad = 4,          -- the strip's edge to its words, each side (the bar sits inside it)
}

-- TSM's media folder: its fonts and icon sheet are used from there, never copied
Theme.MEDIA = "Interface\\Addons\\TradeSkillMaster\\Media\\"
-- Our own media folder (this addon's Media\): only what TSM doesn't ship, an italic for placeholders. Its folder is
-- named by the addon's folder as the game loaded it, so a copy under another folder name finds its own.
Theme.OWN_MEDIA = "Interface\\AddOns\\" .. addonFolder .. "\\Media\\"

-- ============================================================================
-- Fonts: TSM's Montserrat (text) and Roboto (numbers), from TSM's own folder
-- ============================================================================

local FONT_DIR = Theme.MEDIA .. "Fonts\\"
local SEMIBOLD = "Montserrat\\Montserrat-SemiBold.ttf"
local MEDIUM = "Montserrat\\Montserrat-Medium.ttf"
local EXTRABOLD = "Montserrat\\Montserrat-ExtraBold.ttf"
local NUMBERS = "Roboto\\Roboto-Medium.ttf"
-- role -> TSM's font file and size (TSM's name for that text style in the comment), the color role it's
-- drawn in, and the Blizzard font used if TSM's file can't be loaded
---@alias RoboTools.TextRole "headline"|"title"|"popupTitle"|"header"|"subheader"|"text"|"dim"|"windowName"
---| "number"|"glyph"|"action"|"settingsLabel"|"rtTag"
local TEXT_ROLES = {
  -- a settings page's name and a setup step's title: a size up from `title`
  headline = { file = SEMIBOLD, size = 16, color = "text", fallback = "GameFontNormalLarge" },
  -- body/medium/small
  title = { file = SEMIBOLD, size = 13, color = "text", fallback = "GameFontNormal" },
  -- a popup's title (UI.Confirm, UI.TextPopup): `title`'s font in the gold of a section header
  popupTitle = { file = SEMIBOLD, size = 13, color = "accent", fallback = "GameFontNormal" },
  -- body/medium/x-small
  header = { file = SEMIBOLD, size = 11, color = "accent", fallback = "GameFontNormalSmall" },
  -- a name under a header (a section inside its box in the bags): as bold as the header, in the text color
  subheader = { file = SEMIBOLD, size = 11, color = "text", fallback = "GameFontHighlightSmall" },
  -- body/regular/x-small
  text = { file = MEDIUM, size = 11, color = "text", fallback = "GameFontHighlightSmall" },
  dim = { file = MEDIUM, size = 11, color = "textDim", fallback = "GameFontDisableSmall" },
  -- a window's name in its title strip (the bags, the groups sidebar docked on them)
  windowName = { file = EXTRABOLD, size = 15, color = "textDim", fallback = "GameFontNormal" },
  -- the "RT" / "TSM" on a settings button: `title`'s size in the window name's weight (kitchen T62, N12 / N32)
  settingsLabel = { file = EXTRABOLD, size = 13, color = "text", fallback = "GameFontNormal" },
  -- the "(RT)" tag on a default RT group: `dim`, in the bolder weight (kitchen T62, N18)
  rtTag = { file = EXTRABOLD, size = 11, color = "textDim", fallback = "GameFontDisableSmall" },
  -- numeric/regular/x-small
  number = { file = NUMBERS, size = 11, color = "textDim", fallback = "GameFontHighlightSmall" },
  -- the < / > collapse button
  glyph = { file = EXTRABOLD, size = 16, color = "text", fallback = "GameFontNormalLarge" },
  -- a row's + / - button
  action = { file = EXTRABOLD, size = 16, color = "accent", fallback = "GameFontNormalLarge" },
}

-- TSM's font file -> the italic of it we ship (TSM ships no italic, and the game can't slant text; the font's
-- license, OFL.txt, sits beside it). A role whose file has none here stays upright when asked for italic.
local ITALIC_FILES = { [MEDIUM] = Theme.OWN_MEDIA .. "Fonts\\Montserrat-MediumItalic.ttf" }

local loadedFonts = {} -- role (+ "Italic") -> our font object, or false if its file couldn't be loaded

local function LoadedFont(role, italic)
  local key = italic and (role .. "Italic") or role
  if loadedFonts[key] == nil then
    local style = TEXT_ROLES[role]
    local path = FONT_DIR .. style.file
    if italic then path = ITALIC_FILES[style.file] end
    local font = path and CreateFont and CreateFont("RoboToolsFont_" .. key)
    local loaded = false
    if font then
      loaded = font:SetFont(path, style.size, "") ~= false and font:GetFont() ~= nil
    end
    loadedFonts[key] = loaded and font or false
  end
  return loadedFonts[key] or nil
end

-- Font object for a role: TSM's font, or the Blizzard one if TSM's file can't be loaded. italic = our italic of
-- that font (the upright one if there is none or it can't be loaded).
---@param role RoboTools.TextRole
---@param italic boolean|nil
---@return Font
function Theme.Font(role, italic)
  return (italic and LoadedFont(role, true)) or LoadedFont(role) or _G[TEXT_ROLES[role].fallback]
end

-- ============================================================================
-- Styling + refresh
-- ============================================================================

local styledTexts = setmetatable({}, { __mode = "k" }) -- FontString -> the role it's styled for
local italicTexts = setmetatable({}, { __mode = "k" }) -- FontString -> true while it's styled italic
-- told after a refresh (e.g. a tab bar re-coloring its open tab)
local refreshCallbacks = Core.Listeners.New("Theme", "painting the theme's colors again")
Theme.boxes = setmetatable({}, { __mode = "k" }) -- frame -> its UI.Box args (Core/Toolkit/UI.lua fills it)

local function ApplyText(fontString, role)
  local font = Theme.Font(role, italicTexts[fontString])
  if font then fontString:SetFontObject(font) end
  fontString:SetTextColor(Theme.Color(TEXT_ROLES[role].color))
end

-- Styles a FontString for a role (title / header / text / dim / number) and keeps it styled on refresh.
-- opts = { italic = true }: the role's italic (an empty input's placeholder: "dim" italic, UI.SetHint).
---@param fontString FontString
---@param role RoboTools.TextRole
---@param opts { italic: boolean|nil }|nil
---@return FontString fontString
function Theme.Text(fontString, role, opts)
  styledTexts[fontString] = role
  italicTexts[fontString] = opts and opts.italic or nil
  ApplyText(fontString, role)
  return fontString
end

-- Runs fn after every Theme.Refresh, for anything that paints its own colors
---@param fn fun()
function Theme.OnRefresh(fn)
  refreshCallbacks.Add(fn)
end

-- Re-applies the current theme to everything styled (cheap; a few dozen font strings and frames)
function Theme.Refresh()
  Theme.ReadTSMTheme()
  for fontString, role in pairs(styledTexts) do ApplyText(fontString, role) end
  if Theme.ApplyBoxes then Theme.ApplyBoxes() end
  refreshCallbacks.Tell()
end
