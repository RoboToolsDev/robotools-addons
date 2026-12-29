-- RoboToolsCore, front end: the RT Dev Tooltip. With debug mode and the dev tooltip both on
-- (/rts debug on, /rts dtt on), holding Ctrl+Alt over an element of ours shows a box listing the fields that
-- element uses. Take a screenshot while the keys are held and the shot carries the data.
--
-- Frames register with UI.AddDevInfo(frame, kind, module, fields). The tag sits in a weak table here, never as a
-- field on the frame (the game's item buttons stay untouched, and the blocked-action report never lists us).
-- `fields` (optional) is fn(frame) -> { { name, value }, ... }: the owner's own lines, under the ones every tag
-- gets (kind, owner, frame name, text, shown, enabled, size). The box decides nothing and never calls TSM: every
-- value comes from its owner.
--
-- Cost while it's off: none (no event, no update). While both switches are on: one event (a modifier key changed);
-- only while Ctrl+Alt (Shift up) is held, an update every DEV_TOOLTIP_INTERVAL walks up from the frame under the mouse
-- to the nearest tagged one. GameTooltip is never touched, and the box ignores the mouse, so the clicks under it
-- keep working.

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI

local DEV_TOOLTIP_INTERVAL = 0.1 -- seconds between looks at what's under the mouse while the keys are held
local MAX_PARENT_STEPS = 12 -- how far up from the frame under the mouse to look for a tagged one
local BOX_EDGE = 8 -- the box's edge to its text
local BOX_MIN_WIDTH = 200
local BOX_GAP = 4 -- the box to the tooltip (or element) it sits by
local NAME_COLOR_ROLE = "textDim" -- the field names; the values are in the text color

local tags = setmetatable({}, { __mode = "k" }) -- frame -> { kind, module, fields, failed }
local driver -- a hidden frame: the event and the update
local box, lines, header -- the box, its text, its header line
local shownFor, shownText -- the tagged frame the box shows now, and the text it holds

-- Whether both switches are on
---@return boolean
function UI.IsDevTooltipOn()
  return Core.IsDebugOn() and Core.DebugSetting("devTooltip")
end

-- Turns the dev tooltip on or off; on only works while debug mode is on (returns false then)
---@param on boolean
---@return boolean changed
function UI.SetDevTooltip(on)
  return Core.SetDebugSetting("devTooltip", on and true or false)
end

-- A frame's own name, or nil when it has none (an anonymous frame, or nothing at all)
---@param frame Frame|nil
---@return string|nil
function UI.FrameName(frame)
  local name = type(frame) == "table" and frame.GetName and frame:GetName()
  if type(name) == "string" and name ~= "" then
    return name
  end
end

-- A size as the dev tooltip writes it, in whole pixels ("280x420")
---@param width number
---@param height number
---@return string
function UI.SizeText(width, height)
  return ("%dx%d"):format(width + 0.5, height + 0.5)
end

-- Registers a frame for the dev tooltip. kind = what it is in words ("bag item", "button"); module = its owner
-- (M, for the owner line and error messages); fields = fn(frame) -> { { name, value }, ... } (optional); name = what to
-- call it when the frame's own text doesn't say (a button whose label is a text of its own, a text box's row label).
-- Registering again replaces the tag (a builder's default, then a module's richer one).
---@param frame Frame
---@param kind string
---@param module RoboTools.Module|nil
---@param fields (fun(frame: Frame): table)|nil
---@param name (string|fun(frame: Frame): string)|nil
function UI.AddDevInfo(frame, kind, module, fields, name)
  if type(frame) ~= "table" then
    return
  end
  tags[frame] = { kind = kind, module = module, fields = fields, name = name }
end

-- Gives an already tagged frame a name for the box's title and a Name line (a caller that knows what the element is
-- called, after a builder tagged it). Nothing happens for a frame that isn't tagged.
---@param frame Frame
---@param name string|fun(frame: Frame): string
function UI.SetDevName(frame, name)
  local tag = tags[frame]
  if tag then
    tag.name = name
  end
end

-- Adds lines to an already tagged frame, after the ones its builder gave (a settings row adds the saved key and the
-- value to the checkbox, text box or slider it made). moreFields = fn(frame) -> { { name, value }, ... }. Nothing
-- happens for a frame that isn't tagged.
---@param frame Frame
---@param moreFields fun(frame: Frame): table
function UI.AddDevFields(frame, moreFields)
  local tag = tags[frame]
  if not tag then
    return
  end

  local before = tag.fields
  tag.fields = function(self)
    local own = before and before(self)
    if type(own) ~= "table" then
      own = {}
    end

    local more = moreFields(self)
    if type(more) == "table" then
      for _, field in ipairs(more) do own[#own + 1] = field end
    end

    return own
  end
end

-- Sets the owner of an already tagged frame (a builder that couldn't be told its module); nothing for an untagged one
---@param frame Frame
---@param module RoboTools.Module
function UI.SetDevOwner(frame, module)
  local tag = tags[frame]
  if tag and module then
    tag.module = module
  end
end

--- The owner's name for the Owner line: its module's title, else the nearest named RoboTools frame above it
local function OwnerName(frame, tag)
  if type(tag.module) == "table" and tag.module.title then
    return tag.module.title
  end

  local steps, above = 0, frame
  while above and steps <= MAX_PARENT_STEPS do
    local name = above.GetName and above:GetName()
    if type(name) == "string" and name:find("^RoboTools") then
      return name
    end

    above = above.GetParent and above:GetParent() or nil
    steps = steps + 1
  end

  return "unknown"
end

-- The lines every tagged frame gets, then its owner's; and a title for the top of the box: what kind of element it
-- is and what to call it (its text, else its frame name), the first thing a reader wants
local function FieldsOf(frame, tag)
  local fields = {}
  local function Add(name, value) fields[#fields + 1] = { name, value } end
  local name = UI.FrameName(frame)
  local text = frame.GetText and frame:GetText()
  if type(text) ~= "string" or text == "" then
    text = nil
  end

  local kind = tag.kind or (frame.GetObjectType and frame:GetObjectType()) or "frame"
  local tagName = tag.name -- (a string, or fn(frame) -> string for a name that changes, like a tooltip's title)
  if type(tagName) == "function" then
    tagName = Core.SafeCall(tag.module or "RT Dev Tooltip", "naming an element for the dev tooltip", tagName, frame)
  end

  if type(tagName) ~= "string" or tagName == "" then
    tagName = nil
  end

  local title = ("%s: %s"):format(kind, text or tagName or name or "unnamed")
  Add("Owner", OwnerName(frame, tag))
  if tagName and tagName ~= text then
    Add("Name", tagName)
  end

  if name then
    Add("Frame", name)
  end

  if text then
    Add("Text", text)
  end

  if frame.IsShown then
    Add("Shown", tostring(frame:IsShown() and true or false))
  end

  if frame.IsEnabled then
    Add("Enabled", tostring(frame:IsEnabled() and true or false))
  end

  local width, height = frame.GetWidth and tonumber(frame:GetWidth()), frame.GetHeight and tonumber(frame:GetHeight())
  if width and height then
    Add("Size", UI.SizeText(width, height))
  end

  if tag.fields and not tag.failed then
    local own = Core.SafeCall(
      tag.module or "RT Dev Tooltip",
      "reading an element's fields for the dev tooltip",
      tag.fields,
      frame
    )
    if type(own) == "table" then
      for _, field in ipairs(own) do
        Add(tostring(field[1]), tostring(field[2]))
      end
    else
      tag.failed = true -- (logged once: it isn't asked again; /rts errors says what broke)
      Add("Fields", "failed, see /rts errors")
    end
  end

  return fields, title
end

-- The nearest tagged frame at or above the frame under the mouse. A forbidden frame (a protected game frame the
-- game won't let our code ask about) ends the search: asking it for its parent is an error from tainted code.
local function TaggedUnderMouse()
  local frame, steps = UI.MouseTopFrame(), 0
  while frame and steps <= MAX_PARENT_STEPS do
    if frame.IsForbidden and frame:IsForbidden() == true then
      return
    end

    if tags[frame] then
      return frame, tags[frame]
    end

    frame = frame.GetParent and frame:GetParent() or nil
    steps = steps + 1
  end
end

local function CreateBox()
  box = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  box:SetFrameStrata("TOOLTIP")
  box:SetClampedToScreen(true)
  box:EnableMouse(false) -- (so the clicks under it still reach the item)
  box:Hide()
  UI.PopupBox(box)
  header = Theme.Text(box:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
  header:SetPoint("TOPLEFT", BOX_EDGE, -BOX_EDGE)
  header:SetJustifyH("LEFT")
  lines = Theme.Text(box:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  lines:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -BOX_GAP)
  lines:SetJustifyH("LEFT")
  lines:SetSpacing(2)
end

--- Where the box sits: above the game's tooltip (below it when there's no room), else above the element
local function PlaceBox(frame)
  box:ClearAllPoints()
  local tooltipUp = GameTooltip and GameTooltip.IsShown and GameTooltip:IsShown()
  local anchor = tooltipUp and GameTooltip or frame
  box:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, BOX_GAP)
  local top, screenTop = tonumber(box.GetTop and box:GetTop()), UIParent.GetTop and tonumber(UIParent:GetTop())
  if top and screenTop and top > screenTop then
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -BOX_GAP)
  end

  if box.SetFrameLevel and anchor.GetFrameLevel then
    box:SetFrameLevel((tonumber(anchor:GetFrameLevel()) or 0) + 1)
  end
end

local function HideBox()
  shownFor, shownText = nil, nil
  if box then
    box:Hide()
  end
end

--- Draws the box for a tagged frame, laying it out again only when its text changed
local function ShowBox(frame, tag)
  local fields, title = FieldsOf(frame, tag)
  local texts = {}
  for _, field in ipairs(fields) do
    texts[#texts + 1] = ("%s%s:|r %s"):format(Theme.Code(NAME_COLOR_ROLE), field[1], field[2])
  end

  local text = title .. "\n" .. table.concat(texts, "\n")
  if box and box:IsShown() and shownFor == frame and shownText == text then
    return
  end

  if not box then
    CreateBox()
  end

  local isNew = not (box:IsShown() and shownFor == frame)
  shownFor, shownText = frame, text
  -- (the element's kind and name on top; the tool's own name, version and the time go last)
  header:SetText(title)
  texts[#texts + 1] = ("%sRT Dev Tooltip  v%s  %s|r"):format(
    Theme.Code(NAME_COLOR_ROLE),
    Core.Version(),
    date and date("%H:%M:%S") or ""
  )
  lines:SetText(table.concat(texts, "\n"))
  local widest = math.max(tonumber(header:GetStringWidth()) or 0, tonumber(lines:GetStringWidth()) or 0)
  local textHeight = (tonumber(header:GetStringHeight()) or 0) + BOX_GAP + (tonumber(lines:GetStringHeight()) or 0)
  box:SetSize(math.max(BOX_MIN_WIDTH, widest + BOX_EDGE * 2), textHeight + BOX_EDGE * 2)
  if isNew then
    if not box:IsShown() then
      Theme.Refresh()
    end -- picks up a TSM theme switch, once per hover

    PlaceBox(frame)
  end

  box:Show()
end

--- Ctrl+Alt held, Shift not: the keys that bring the box up (Shift is the stack total key and the compare tooltips')
local function KeysHeld()
  local keys = Core.Keybinds
  return keys.ModifierHeld("ctrl") and keys.ModifierHeld("alt") and not keys.ModifierHeld("shift")
end

local elapsed = 0

--- One look at what's under the mouse: while the keys are held, show the nearest tagged element; else drop out
local function Look()
  if not (UI.IsDevTooltipOn() and KeysHeld()) then
    HideBox()
    if driver then
      driver:SetScript("OnUpdate", nil)
    end

    return
  end

  local frame, tag = TaggedUnderMouse()
  if frame then
    ShowBox(frame, tag)
  else
    HideBox()
  end
end

--- A modifier key went down or up: start looking while the keys are held, stop when they're let go
local function OnModifierChanged()
  if UI.IsDevTooltipOn() and KeysHeld() then
    elapsed = 0
    driver:SetScript("OnUpdate", function(_, seconds)
      elapsed = elapsed + (tonumber(seconds) or 0)
      if elapsed < DEV_TOOLTIP_INTERVAL then
        return
      end

      elapsed = 0
      Core.SafeCall("RT Dev Tooltip", "looking at what is under the mouse", Look)
    end)

    Core.SafeCall("RT Dev Tooltip", "looking at what is under the mouse", Look)
  else
    Look()
  end
end

-- Turns the machinery on or off to match the two switches: nothing at all registered while they're off. Called at
-- login (the Suite's OnEnable) and whenever a switch changes.
function UI.RefreshDevTooltip()
  if UI.IsDevTooltipOn() then
    if not driver then
      driver = CreateFrame("Frame", nil, UIParent)
    end

    Core.RegisterEvent(driver, "MODIFIER_STATE_CHANGED", OnModifierChanged, "showing the dev tooltip")
    OnModifierChanged()
  else
    if driver then
      Core.UnregisterEvent(driver, "MODIFIER_STATE_CHANGED")
      driver:SetScript("OnUpdate", nil)
    end

    HideBox()
  end
end

Core.OnDebugChanged(function() UI.RefreshDevTooltip() end)
