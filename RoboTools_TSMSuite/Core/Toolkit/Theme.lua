--[[
  TSM's look for our windows: the player's TSM theme, with the fonts and icons from TSM's own folder.
  TSM's saved settings are only read here, never written.
  Theme.StyleText and UI.AddBox remember what they style, so Theme.Refresh can paint it all again after a theme switch.
]]

local addonFolder, ns = ...
local Core = ns.Core

local Theme = {}
Core.Theme = Theme

--- Settings: colors

-- CalculateMaxChroma halves its range GAMUT_ITERATIONS times. A channel may miss 0 to 1 by GAMUT_EPSILON
local GAMUT_EPSILON, GAMUT_ITERATIONS, MAX_CHROMA = 0.0001, 24, 0.5
local DEGREES_TO_RADIANS = math.pi / 180
-- The two places in a ramp, which is { hue, chroma } the way TSM saves a Custom theme's
local HUE, CHROMA = 1, 2

-- The ramps of each built-in theme (TSM's ThemeColorSets.lua)
local THEMES = {
  default = { neutral = { 196.9, 0.008 }, primary = { 197.0, 0.007 }, secondary = { 253.0, 0.022 } },
  dalaran = { neutral = { 286.9, 0.063 }, primary = { 286.9, 0.063 }, secondary = { 286.9, 0.063 } },
  swampOfSorrows = { neutral = { 169.7, 0.029 }, primary = { 169.7, 0.029 }, secondary = { 169.7, 0.029 } },
  orgrimmar = { neutral = { 32.8, 0.081 }, primary = { 32.8, 0.081 }, secondary = { 32.8, 0.081 } },
  stormwind = { neutral = { 219.1, 0.017 }, primary = { 219.1, 0.017 }, secondary = { 219.1, 0.017 } },
}
Theme.THEMES = THEMES
local NO_CUSTOM_THEME = {} -- a Custom theme with nothing usable saved
local ACCENT = { 94.2, 0.168 } -- TSM's gold, the same in every theme

-- Our roles: the ramp each one is on and how light it is, with TSM's name for that color after it
---@alias RoboTools.ColorRole "background"|"box"|"boxHigh"|"border"|"outline"|"text"|"textDim"|"accent"
local ROLES = {
  background = { ramp = "neutral", lightness = 18 }, -- surface/main: window background
  box = { ramp = "neutral", lightness = 22 }, -- container/low: tabs, buttons
  boxHigh = { ramp = "neutral", lightness = 30 }, -- container/high: the open tab, a hovered button
  border = { ramp = "neutral", lightness = 40 }, -- outline/variant
  outline = { ramp = "neutral", lightness = 70 }, -- outline/main: scrollbar thumbs
  text = { ramp = "neutral", lightness = 96 }, -- on/surface
  textDim = { ramp = "neutral", lightness = 80 }, -- on/surface/low
  accent = { ramp = ACCENT, lightness = 80 }, -- accent/main
}

-- TSM's auction percent colors, the same in every theme. A percent under below gets that r, g, b (0 to 255)
local AUCTION_PERCENT_BANDS = {
  { below = 50, 32, 118, 247 },
  { below = 80, 79, 247, 32 },
  { below = 110, 225, 247, 32 },
  { below = 135, 247, 122, 32 },
  { below = math.huge, 247, 45, 32 },
}

--- Settings: sizes in px that every window shares

Theme.SIZE = {
  panel = 280, -- side panels and popups next to TSM's windows (RT Mail, RT Group Picker)
  row = 20, -- a list row in a side panel
  tsmRow = 24, -- TSM's own row height (its group tree, its toolbars, its search boxes)
  windowTitle = 26, -- our own windows' title strip. Docked windows share it, so their names and toolbars line up
  button = 22, -- buttons, dropdowns, tabs
  -- Spacing, in steps of 4. UI.AddWindowChrome and UI.PlaceFooterRow place a window's parts with it
  gap = 4, -- between two controls in a row (the gear and the X, an icon and its label)
  pad = 8, -- inside a docked window or side panel; between stacked controls
  edge = 12, -- a standalone window's or popup's edge to what's in it
  section = 16, -- between two unrelated controls or groups
  gutter = 16, -- room a scroll list leaves on its right for the thin scrollbar
  icon = 14, -- TSM's icons
  radius = 4, -- rounded corners of controls (buttons, inputs, menus, section boxes)
  windowRadius = 6, -- rounded corners of windows and popups, like TSM's windows
}

-- Each window's opening and smallest size. test_layout compares them with ui-design.md's "Panel resizing" table
local PANEL = Theme.SIZE.panel
Theme.SIZE.windows = {
  settings = { height = 660 }, -- width: the page list and one page. It opens at its smallest
  flagEditor = { width = 900, height = 600, minWidth = 720, minHeight = 480 },
  textWindow = { width = 620, height = 420, minWidth = 360, minHeight = 240 }, -- a window can ask for its own
  import = { width = 560, height = 440, minHeight = 320 }, -- RT Setup's Import a setup
  textPopup = { width = 320, height = 112 },
  confirm = { width = 380, copyWidth = 480 }, -- height: its text; a copy popup is wider, for a whole web address
  properties = { width = 340, height = 290, minWidth = 320, minHeight = 290 }, -- RT Group Picker's Properties
  bags = { height = 400, minHeight = 160 }, -- width: whole columns; height: what it shows, after it first opens
  groupsSidebar = { width = PANEL, height = 400, minHeight = 502 }, -- height: the bags' it docks on
  mailPanel = { width = PANEL, height = 480 }, -- height: TSM's mail window it docks on
}

-- Hover tips: the gap beside a frame, seconds before cut text shows in full, and that box's pad and widest text
Theme.TIP = {
  gap = 4,
  revealDelay = 0.8,
  pad = 4,
  maxWidth = 320,
}

-- How solid popups, menus and windows with a popup's look are. The rest follow the player's setting (UI.GetOpacity)
Theme.POPUP_ALPHA = 0.97

-- How dark the wash is over a window behind a confirm popup, tuned by eye in the game. The tour's is the same
Theme.DIM_ALPHA = 0.6

-- How faint something disabled is drawn. Dim text alone wasn't enough: a dead button read as live
Theme.DISABLED_ALPHA = 0.45

-- The gold "look here" glow: its pulse (alpha low to high, seconds each way), its edge's width, a lit row's wash
Theme.GLOW = { alphaLow = 0.35, alphaHigh = 1, seconds = 0.8, line = 2, fillAlpha = 0.25 }

-- State notes on a settings page: words on a strip tinted with the state's color, with a bar of it on the left
Theme.NOTE = {
  bar = 3, -- the state bar's width
  fillAlpha = 0.15, -- how strong the tint behind the words is
  pad = 4, -- the strip's edge to its words, each side (the bar sits inside it)
}

--- Settings: fonts and media, from TSM's own folder

-- TSM's media folder. Its fonts and icon sheet are used from there, never copied
Theme.MEDIA = "Interface\\Addons\\TradeSkillMaster\\Media\\"
-- Our own media, for what TSM doesn't ship. The game gives the folder's name, so a renamed copy finds its own
Theme.OWN_MEDIA = "Interface\\AddOns\\" .. addonFolder .. "\\Media\\"

-- TSM's Montserrat (text) and Roboto (numbers)
local FONT_DIR = Theme.MEDIA .. "Fonts\\"
local SEMIBOLD = "Montserrat\\Montserrat-SemiBold.ttf"
local MEDIUM = "Montserrat\\Montserrat-Medium.ttf"
local EXTRABOLD = "Montserrat\\Montserrat-ExtraBold.ttf"
local NUMBERS = "Roboto\\Roboto-Medium.ttf"
-- Each role's font in TSM's folder, its size and color role, and the game's font for when TSM's can't be loaded
---@alias RoboTools.TextRole "headline"|"title"|"popupTitle"|"header"|"subheader"|"text"|"dim"|"windowName"
---| "number"|"glyph"|"action"|"settingsLabel"|"rtTag"
local TEXT_ROLES = {
  -- a settings page's name
  headline = { file = SEMIBOLD, size = 16, color = "text", fallback = "GameFontNormalLarge" },
  -- TSM's body/medium/small
  title = { file = SEMIBOLD, size = 13, color = "text", fallback = "GameFontNormal" },
  -- a popup's title, in the gold of a section header
  popupTitle = { file = SEMIBOLD, size = 13, color = "accent", fallback = "GameFontNormal" },
  -- TSM's body/medium/x-small
  header = { file = SEMIBOLD, size = 11, color = "accent", fallback = "GameFontNormalSmall" },
  -- a name under a header, like a section inside its box in the bags: as bold as the header
  subheader = { file = SEMIBOLD, size = 11, color = "text", fallback = "GameFontHighlightSmall" },
  -- TSM's body/regular/x-small
  text = { file = MEDIUM, size = 11, color = "text", fallback = "GameFontHighlightSmall" },
  dim = { file = MEDIUM, size = 11, color = "textDim", fallback = "GameFontDisableSmall" },
  -- a window's name in its title strip
  windowName = { file = EXTRABOLD, size = 15, color = "textDim", fallback = "GameFontNormal" },
  -- the "RT" and "TSM" on a settings button
  settingsLabel = { file = EXTRABOLD, size = 13, color = "text", fallback = "GameFontNormal" },
  -- the "(RT)" tag on a default RT group
  rtTag = { file = EXTRABOLD, size = 11, color = "textDim", fallback = "GameFontDisableSmall" },
  -- TSM's numeric/regular/x-small
  number = { file = NUMBERS, size = 11, color = "textDim", fallback = "GameFontHighlightSmall" },
  -- the < / > collapse button
  glyph = { file = EXTRABOLD, size = 16, color = "text", fallback = "GameFontNormalLarge" },
  -- a row's + / - button
  action = { file = EXTRABOLD, size = 16, color = "accent", fallback = "GameFontNormalLarge" },
}

-- The italics we ship, since TSM has none and the game can't slant text. OFL.txt beside the font is its license
local ITALIC_FILES = { [MEDIUM] = Theme.OWN_MEDIA .. "Fonts\\Montserrat-MediumItalic.ttf" }

--[[
  OKLCH to sRGB, ported from LibTSMUtil's UI/OKLCH.lua so our colors come out exactly like TSM's.
  The math is Bjorn Ottosson's OKLab.
  Copyright (c) 2019-present TradeSkillMaster LLC (https://tradeskillmaster.com). MIT License: the same
  terms as this addon's own LICENSE file.
]]

-- A color goes from OKLCH (lightness, chroma, hue) to OKLab, to linear RGB, to the sRGB a screen shows

--- Turn a linear channel into the sRGB value a screen takes, both 0 to 1 (the standard gamma curve)
local function ConvertLinearToSRGB(linear)
  if linear > 0.0031308 then
    return 1.055 * (linear ^ (1 / 2.4)) - 0.055
  end
  return 12.92 * linear
end

--- Turn OKLab into linear r, g, b. long, medium and short are the eye's three cone responses
local function ConvertOKLabToLinearRGB(lightness, greenRed, blueYellow)
  local long = lightness + 0.3963377774 * greenRed + 0.2158037573 * blueYellow
  local medium = lightness - 0.1055613458 * greenRed - 0.0638541728 * blueYellow
  local short = lightness - 0.0894841775 * greenRed - 1.2914855480 * blueYellow
  long, medium, short = long * long * long, medium * medium * medium, short * short * short
  return 4.0767416621 * long - 3.3077115913 * medium + 0.2309699292 * short,
    -1.2684380046 * long + 2.6097574011 * medium - 0.3413193965 * short,
    -0.0041960863 * long - 0.7034186147 * medium + 1.7076147010 * short
end

--- Turn OKLCH into linear r, g, b. Lightness is 0 to 1 here, and hue is in degrees
local function ConvertLCHToLinearRGB(lightness, chroma, hue)
  local hueRadians = hue * DEGREES_TO_RADIANS
  return ConvertOKLabToLinearRGB(lightness, chroma * math.cos(hueRadians), chroma * math.sin(hueRadians))
end

--- Check if linear r, g, b is a real RGB color, give or take a hair
local function IsInGamut(r, g, b)
  return r >= -GAMUT_EPSILON
    and r <= 1 + GAMUT_EPSILON
    and g >= -GAMUT_EPSILON
    and g <= 1 + GAMUT_EPSILON
    and b >= -GAMUT_EPSILON
    and b <= 1 + GAMUT_EPSILON
end

--- Calculate the most chroma a lightness (0 to 100) and a hue can have and still be a real RGB color
local function CalculateMaxChroma(lightness, hue)
  if lightness <= 0 or lightness >= 100 then
    return 0
  end

  local low, high = 0, MAX_CHROMA
  for _ = 1, GAMUT_ITERATIONS do
    local middle = (low + high) / 2
    if IsInGamut(ConvertLCHToLinearRGB(lightness / 100, middle, hue)) then
      low = middle
    else
      high = middle
    end
  end

  return low
end

--- Turn a linear channel into a whole number from 0 to 255
local function ConvertLinearToByte(linear)
  return math.floor(ConvertLinearToSRGB(math.min(math.max(linear, 0), 1)) * 255 + 0.5)
end

--- Turn OKLCH into r, g, b from 0 to 255. Lightness is 0 to 100, and chroma is cut to what RGB can show
---@param lightness number
---@param chroma number
---@param hue number
---@return number r, number g, number b
function Theme.ConvertToRGB(lightness, chroma, hue)
  if lightness <= 0 then
    return 0, 0, 0
  end

  if lightness >= 100 then
    return 255, 255, 255
  end

  chroma = math.min(chroma, CalculateMaxChroma(lightness, hue))
  local r, g, b = ConvertLCHToLinearRGB(lightness / 100, chroma, hue)
  return ConvertLinearToByte(r), ConvertLinearToByte(g), ConvertLinearToByte(b)
end

--- TSM's themes and the roles we use

-- TSM's green and red, the same in every theme, as r, g, b from 0 to 255
Theme.POSITIVE = { Theme.ConvertToRGB(76, 0.201, 151.5) }
Theme.NEGATIVE = { Theme.ConvertToRGB(65, 0.232, 28.7) }
-- An amber between them for "check this", also the same in every theme
Theme.WARNING = { Theme.ConvertToRGB(78, 0.16, 65) }
-- The colors that are the same in every theme, by the name Theme.GetRGB takes
local FIXED_COLORS = { positive = Theme.POSITIVE, negative = Theme.NEGATIVE, warning = Theme.WARNING }

--- Get the color of the band a percent falls in, as r, g, b from 0 to 255
local function GetPercentBytes(percent)
  for _, band in ipairs(AUCTION_PERCENT_BANDS) do
    if percent < band.below then
      return band[1], band[2], band[3]
    end
  end
end

--- Get a percent's auction color as r, g, b from 0 to 1
---@param percent number
---@return number r, number g, number b
function Theme.GetPercentColor(percent)
  local r, g, b = GetPercentBytes(percent)
  return r / 255, g / 255, b / 255
end

--- Get the code that starts a percent's auction color in a text. Close it with "|r"
---@param percent number
---@return string
function Theme.GetPercentCode(percent)
  return ("|cff%02x%02x%02x"):format(GetPercentBytes(percent))
end

--- Return a saved ramp when it holds a hue and a chroma
local function GetValidRamp(saved)
  if type(saved) == "table" and type(saved[HUE]) == "number" and type(saved[CHROMA]) == "number" then
    return saved
  end
end

-- The Custom theme's ramps, filled again on every call. Each item tooltip asks, so it makes no new table
local customRamps = {}

-- callback(name) that reads TSM's saved "theme" (the theme's key) and "customTheme" (the Custom theme's ramps)
local themeSource -- nil until the Suite hands it over (Suite/Stores.lua)

--- Set what reads TSM's theme setting
---@param read fun(name: string): any
function Theme.UseThemeSource(read)
  themeSource = read
end

local function GetThemeSetting(name)
  return themeSource and themeSource(name)
end

--- Get the Custom theme's ramps, with Default's for any that isn't saved right
local function GetCustomRamps()
  local customTheme = GetThemeSetting("customTheme")
  if type(customTheme) ~= "table" then
    customTheme = NO_CUSTOM_THEME
  end

  local fallbackTheme = THEMES.default
  -- TSM calls the Custom theme's neutral ramp "surface"
  customRamps.neutral = GetValidRamp(customTheme.surface) or fallbackTheme.neutral
  customRamps.primary = GetValidRamp(customTheme.primary) or fallbackTheme.primary
  customRamps.secondary = GetValidRamp(customTheme.secondary) or fallbackTheme.secondary
  return customRamps
end

--- Get the active TSM theme's ramps and key, or Default's. Use them right away: the next call fills the same table
---@return table ramps each ramp is { hue, chroma }
---@return string key
function Theme.GetTSMTheme()
  local key = GetThemeSetting("theme")
  if key == "custom" then
    return GetCustomRamps(), "custom"
  end

  if type(key) == "string" and THEMES[key] then
    return THEMES[key], key
  end

  return THEMES.default, "default"
end

-- The colors by role, rebuilt only when the ramps change. builtFrom holds the six numbers they were made from
local palette
local builtFrom = {}

--- Check if the palette was built from these ramps, without making a table
local function IsBuiltFrom(ramps)
  local neutral, primary, secondary = ramps.neutral, ramps.primary, ramps.secondary
  return neutral[HUE] == builtFrom[1]
    and neutral[CHROMA] == builtFrom[2]
    and primary[HUE] == builtFrom[3]
    and primary[CHROMA] == builtFrom[4]
    and secondary[HUE] == builtFrom[5]
    and secondary[CHROMA] == builtFrom[6]
end

--- Read TSM's theme again as a window or tooltip opens, so no paint has to. True when it rebuilt the palette
---@return boolean isChanged
function Theme.ReadTSMTheme()
  local ramps = Theme.GetTSMTheme()
  if palette and IsBuiltFrom(ramps) then
    return false
  end

  palette = {}
  for role, roleColor in pairs(ROLES) do
    local ramp = type(roleColor.ramp) == "table" and roleColor.ramp or ramps[roleColor.ramp]
    local r, g, b = Theme.ConvertToRGB(roleColor.lightness, ramp[CHROMA], ramp[HUE])
    palette[role] = { r / 255, g / 255, b / 255 }
  end

  builtFrom[1], builtFrom[2] = ramps.neutral[HUE], ramps.neutral[CHROMA]
  builtFrom[3], builtFrom[4] = ramps.primary[HUE], ramps.primary[CHROMA]
  builtFrom[5], builtFrom[6] = ramps.secondary[HUE], ramps.secondary[CHROMA]
  return true
end

--- Get the colors by role, r, g, b from 0 to 1, for TSM's theme as it was last read
---@return table<RoboTools.ColorRole, number[]>
function Theme.GetPalette()
  if not palette then
    Theme.ReadTSMTheme()
  end
  return palette
end

--- Get a role's color as r, g, b from 0 to 1
---@param role RoboTools.ColorRole
---@return number r, number g, number b
function Theme.GetColor(role)
  local color = Theme.GetPalette()[role]
  return color[1], color[2], color[3]
end

--- Get a role's color, or one that's the same in every theme, as r, g, b from 0 to 1
---@param role RoboTools.ColorRole|"positive"|"negative"|"warning"
---@return number r, number g, number b
function Theme.GetRGB(role)
  local fixedColor = FIXED_COLORS[role]
  if fixedColor then
    return fixedColor[1] / 255, fixedColor[2] / 255, fixedColor[3] / 255
  end
  return Theme.GetColor(role)
end

--- Turn a channel from 0 to 1 into a whole number from 0 to 255
local function ConvertChannelToByte(channel)
  return math.max(0, math.min(255, math.floor(channel * 255 + 0.5)))
end

--- Get the code that starts this color in a text, from r, g, b of 0 to 1. Close it with "|r"
---@param r number
---@param g number
---@param b number
---@return string
function Theme.GetHexCode(r, g, b)
  return ("|cff%02x%02x%02x"):format(ConvertChannelToByte(r), ConvertChannelToByte(g), ConvertChannelToByte(b))
end

--- Get the code that starts a role's color in a text. Close it with "|r"
---@param role RoboTools.ColorRole|"positive"|"negative"|"warning"
---@return string
function Theme.GetCode(role)
  return Theme.GetHexCode(Theme.GetRGB(role))
end

--- Fonts

local loadedFonts = {} -- role (+ "Italic") -> our font object, or false when its file couldn't be loaded

--- Get a role's font from TSM's folder (or our italic), or nil when it can't be loaded
local function GetLoadedFont(role, isItalic)
  local key = isItalic and (role .. "Italic") or role
  if loadedFonts[key] == nil then
    local style = TEXT_ROLES[role]
    local path = FONT_DIR .. style.file
    if isItalic then
      path = ITALIC_FILES[style.file]
    end

    local font = path and CreateFont and CreateFont("RoboToolsFont_" .. key)
    local isLoaded = false
    if font then
      isLoaded = font:SetFont(path, style.size, "") ~= false and font:GetFont() ~= nil
    end

    loadedFonts[key] = isLoaded and font or false
  end

  return loadedFonts[key] or nil
end

--- Get a role's font, or the game's when TSM's can't be loaded. A missing italic gives the upright one
---@param role RoboTools.TextRole
---@param isItalic boolean|nil
---@return Font
function Theme.GetFont(role, isItalic)
  local italicFont = isItalic and GetLoadedFont(role, true)
  return italicFont or GetLoadedFont(role) or _G[TEXT_ROLES[role].fallback]
end

--- Styling + refresh

local styledTexts = setmetatable({}, { __mode = "k" }) -- FontString -> the role it's styled for
local italicTexts = setmetatable({}, { __mode = "k" }) -- FontString -> true while it's styled italic
-- Told after a refresh, like a tab bar that colors its own open tab
local refreshCallbacks = Core.Listeners.NewList("Theme", "painting the theme's colors again")
Theme.boxes = setmetatable({}, { __mode = "k" }) -- frame -> its UI.AddBox args (Core/Toolkit/UI.lua fills it)

--- Give a text its role's font and color
local function ApplyText(fontString, role)
  local font = Theme.GetFont(role, italicTexts[fontString])
  if font then
    fontString:SetFontObject(font)
  end
  fontString:SetTextColor(Theme.GetColor(TEXT_ROLES[role].color))
end

--- Style a text for a role, now and at every refresh. options.italic is for an empty input's placeholder
---@param fontString FontString
---@param role RoboTools.TextRole
---@param options { italic: boolean|nil }|nil
---@return FontString fontString
function Theme.StyleText(fontString, role, options)
  styledTexts[fontString] = role
  italicTexts[fontString] = options and options.italic or nil
  ApplyText(fontString, role)
  return fontString
end

--- Run callback after every refresh, for anything that paints its own colors
---@param callback fun()
function Theme.OnRefresh(callback)
  refreshCallbacks.Add(callback)
end

--- Paint everything styled again, in TSM's theme as it is now
function Theme.Refresh()
  Theme.ReadTSMTheme()
  for fontString, role in pairs(styledTexts) do ApplyText(fontString, role) end
  if Theme.ApplyBoxes then
    Theme.ApplyBoxes()
  end

  refreshCallbacks.Tell()
end
