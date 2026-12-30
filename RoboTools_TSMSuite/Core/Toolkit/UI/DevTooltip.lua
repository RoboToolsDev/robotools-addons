--[[
  The RT Dev Tooltip: with debug mode and it both on (/rts debug on, /rts dtt on), holding Ctrl+Alt over something of
  ours shows what it's made of, so a screenshot carries the data
]]

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI

--- Settings

local DEV_TOOLTIP_INTERVAL = 0.1 -- seconds between looks
local MAX_PARENT_STEPS = 12 -- how far up from the frame under the mouse
local BOX_EDGE = 8 -- the box's edge to its text
local BOX_MIN_WIDTH = 200
local BOX_GAP = 4 -- to the tooltip or the frame it sits by
local NAME_COLOR_ROLE = "textDim" -- the field names

-- Never a field on the frame: the game's item buttons stay untouched, so the blocked-action report never lists us
local tags = setmetatable({}, { __mode = "k" }) -- frame -> { kind, module, fields, name, failed }
local driver -- an empty frame for the event and the update. It has to stay shown, or OnUpdate stops
local box, lines, header
local shownFrame, shownText -- the frame the box shows, and its text
local elapsed = 0 -- seconds since the last look

--- The switches, and a frame's name and size

--- Check if debug mode and the dev tooltip are both on
---@return boolean
function UI.IsDevTooltipOn()
  return Core.IsDebugOn() and Core.IsDebugSettingOn("devTooltip")
end

--- Turn the dev tooltip on or off. It only goes on in debug mode
---@param isOn boolean
---@return boolean changed
function UI.SetDevTooltip(isOn)
  return Core.SetDebugSetting("devTooltip", isOn and true or false)
end

--- Get a frame's own name, or nil
---@param frame Frame|nil
---@return string|nil
function UI.GetFrameName(frame)
  local name = type(frame) == "table" and frame.GetName and frame:GetName()
  if type(name) == "string" and name ~= "" then
    return name
  end
end

--- Write a size in whole pixels, like "280x420"
---@param width number
---@param height number
---@return string
function UI.GetSizeText(width, height)
  return ("%dx%d"):format(width + 0.5, height + 0.5)
end

--- Tagging frames

--[[
  Tag a frame for the dev tooltip. Tagging it again replaces the first tag
  kind: what it is in words, like "bag item"
  fields(frame): the owner's { name, value } lines, under the ones every frame gets
  name: what to call it when its own text doesn't say
]]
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

--- Name a tagged frame, after a builder tagged it
---@param frame Frame
---@param name string|fun(frame: Frame): string
function UI.SetDevName(frame, name)
  local tag = tags[frame]
  if tag then
    tag.name = name
  end
end

--- Add { name, value } lines to a tagged frame, after the ones its builder gave
---@param frame Frame
---@param moreFields fun(frame: Frame): table
function UI.AddDevFields(frame, moreFields)
  local tag = tags[frame]
  if not tag then
    return
  end

  local getEarlierFields = tag.fields
  tag.fields = function(self)
    local ownFields = getEarlierFields and getEarlierFields(self)
    if type(ownFields) ~= "table" then
      ownFields = {}
    end

    local extraFields = moreFields(self)
    if type(extraFields) == "table" then
      for _, field in ipairs(extraFields) do
        ownFields[#ownFields + 1] = field
      end
    end

    return ownFields
  end
end

--- Set a tagged frame's owner, for a builder that couldn't know its module
---@param frame Frame
---@param module RoboTools.Module
function UI.SetDevOwner(frame, module)
  local tag = tags[frame]
  if tag and module then
    tag.module = module
  end
end

--- What the box says

--- Get the owner's name: its module's title, else the nearest RoboTools frame above it
local function GetOwnerName(frame, tag)
  if type(tag.module) == "table" and tag.module.title then
    return tag.module.title
  end

  local steps, parentFrame = 0, frame
  while parentFrame and steps <= MAX_PARENT_STEPS do
    local name = parentFrame.GetName and parentFrame:GetName()
    if type(name) == "string" and name:find("^RoboTools") then
      return name
    end

    parentFrame = parentFrame.GetParent and parentFrame:GetParent() or nil
    steps = steps + 1
  end

  return "unknown"
end

local function AddLine(fields, name, value)
  fields[#fields + 1] = { name, value }
end

--- Get what the tag calls its frame, or nil
local function FindTagName(frame, tag)
  local tagName = tag.name -- text, or a function for a name that changes
  if type(tagName) == "function" then
    tagName = Core.RunSafely(tag.module or "RT Dev Tooltip", "naming an element for the dev tooltip", tagName, frame)
  end

  if type(tagName) ~= "string" or tagName == "" then
    return nil
  end

  return tagName
end

--- Add the lines for what a frame says about itself: shown, enabled and size
local function AddStateLines(fields, frame)
  if frame.IsShown then
    AddLine(fields, "Shown", tostring(frame:IsShown() and true or false))
  end

  if frame.IsEnabled then
    AddLine(fields, "Enabled", tostring(frame:IsEnabled() and true or false))
  end

  local width, height = frame.GetWidth and tonumber(frame:GetWidth()), frame.GetHeight and tonumber(frame:GetHeight())
  if width and height then
    AddLine(fields, "Size", UI.GetSizeText(width, height))
  end
end

--- Add the owner's own lines. One that fails isn't asked again
local function AddOwnerLines(fields, frame, tag)
  if not tag.fields or tag.failed then
    return
  end

  local ownFields =
    Core.RunSafely(tag.module or "RT Dev Tooltip", "reading an element's fields for the dev tooltip", tag.fields, frame)

  if type(ownFields) ~= "table" then
    tag.failed = true
    AddLine(fields, "Fields", "failed, see /rts errors")
    return
  end

  for _, field in ipairs(ownFields) do
    AddLine(fields, tostring(field[1]), tostring(field[2]))
  end
end

--- Get a tagged frame's lines, and the box's title
local function GetTagFields(frame, tag)
  local fields = {}
  local name = UI.GetFrameName(frame)
  local text = frame.GetText and frame:GetText()
  if type(text) ~= "string" or text == "" then
    text = nil
  end

  local kind = tag.kind or (frame.GetObjectType and frame:GetObjectType()) or "frame"
  local tagName = FindTagName(frame, tag)
  local title = ("%s: %s"):format(kind, text or tagName or name or "unnamed")

  AddLine(fields, "Owner", GetOwnerName(frame, tag))
  if tagName and tagName ~= text then
    AddLine(fields, "Name", tagName)
  end

  if name then
    AddLine(fields, "Frame", name)
  end

  if text then
    AddLine(fields, "Text", text)
  end

  AddStateLines(fields, frame)
  AddOwnerLines(fields, frame, tag)
  return fields, title
end

--- Get the tagged frame under the mouse, or the nearest tagged one it's inside
local function FindTaggedUnderMouse()
  local frame, steps = UI.GetMouseTopFrame(), 0
  while frame and steps <= MAX_PARENT_STEPS do
    -- Asking one of the game's protected frames for its parent is an error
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

--- The box

--- Make the box, hidden, with its title and its lines
local function CreateBox()
  box = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  box:SetFrameStrata("TOOLTIP")
  box:SetClampedToScreen(true)
  box:EnableMouse(false) -- so clicks still reach what's under it
  box:Hide()
  UI.AddPopupBox(box)

  header = Theme.StyleText(box:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
  header:SetPoint("TOPLEFT", BOX_EDGE, -BOX_EDGE)
  header:SetJustifyH("LEFT")

  lines = Theme.StyleText(box:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  lines:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -BOX_GAP)
  lines:SetJustifyH("LEFT")
  lines:SetSpacing(2)
end

--- Place the box above the game's tooltip or the frame, or below when there's no room
local function PlaceBox(frame)
  box:ClearAllPoints()
  local isTooltipShown = GameTooltip and GameTooltip.IsShown and Core.GetReadable(GameTooltip:IsShown())
  local anchor = isTooltipShown and GameTooltip or frame
  box:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, BOX_GAP)

  -- On a tooltip whose size is secret, so is where the box ends up
  local top = tonumber(box.GetTop and Core.GetReadable(box:GetTop()))
  local screenTop = UIParent.GetTop and tonumber(UIParent:GetTop())
  if top and screenTop and top > screenTop then
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -BOX_GAP)
  end

  if box.SetFrameLevel and anchor.GetFrameLevel then
    box:SetFrameLevel((tonumber(Core.GetReadable(anchor:GetFrameLevel())) or 0) + 1)
  end
end

local function HideBox()
  shownFrame, shownText = nil, nil
  if box then
    box:Hide()
  end
end

--- Put the title and the lines in the box, and size it to them
local function FillBox(title, texts)
  header:SetText(title)
  -- The tool's name, its version and the time go last
  texts[#texts + 1] = ("%sRT Dev Tooltip  v%s  %s|r"):format(
    Theme.GetCode(NAME_COLOR_ROLE),
    Core.GetVersion(),
    date and date("%H:%M:%S") or ""
  )
  lines:SetText(table.concat(texts, "\n"))

  local widest = math.max(tonumber(header:GetStringWidth()) or 0, tonumber(lines:GetStringWidth()) or 0)
  local textHeight = (tonumber(header:GetStringHeight()) or 0) + BOX_GAP + (tonumber(lines:GetStringHeight()) or 0)
  box:SetSize(math.max(BOX_MIN_WIDTH, widest + BOX_EDGE * 2), textHeight + BOX_EDGE * 2)
end

--- Show the box for a frame, laid out again only when its text changed
local function ShowBox(frame, tag)
  local fields, title = GetTagFields(frame, tag)
  local texts = {}
  for _, field in ipairs(fields) do
    texts[#texts + 1] = ("%s%s:|r %s"):format(Theme.GetCode(NAME_COLOR_ROLE), field[1], field[2])
  end

  local text = title .. "\n" .. table.concat(texts, "\n")
  if box and box:IsShown() and shownFrame == frame and shownText == text then
    return
  end

  if not box then
    CreateBox()
  end

  local isNew = not (box:IsShown() and shownFrame == frame)
  shownFrame, shownText = frame, text
  FillBox(title, texts)
  if isNew then
    -- Picks up a theme switched in TSM, once per hover
    if not box:IsShown() then
      Theme.Refresh()
    end

    PlaceBox(frame)
  end

  box:Show()
end

--- Watching the keys

--- Check if Ctrl+Alt is held without Shift, which is the key for stack totals and comparing
local function AreKeysHeld()
  local keys = Core.Keybinds
  return keys.IsModifierHeld("ctrl") and keys.IsModifierHeld("alt") and not keys.IsModifierHeld("shift")
end

--- Show what's under the mouse while the keys are held, else stop looking
local function LookUnderMouse()
  if not (UI.IsDevTooltipOn() and AreKeysHeld()) then
    HideBox()
    if driver then
      driver:SetScript("OnUpdate", nil)
    end

    return
  end

  local frame, tag = FindTaggedUnderMouse()
  if frame then
    ShowBox(frame, tag)
  else
    HideBox()
  end
end

--- Start looking when the keys go down, and stop when they're let go
local function OnModifierChanged()
  if UI.IsDevTooltipOn() and AreKeysHeld() then
    elapsed = 0
    driver:SetScript("OnUpdate", function(_, seconds)
      elapsed = elapsed + (tonumber(seconds) or 0)
      if elapsed < DEV_TOOLTIP_INTERVAL then
        return
      end

      elapsed = 0
      Core.RunSafely("RT Dev Tooltip", "looking at what is under the mouse", LookUnderMouse)
    end)

    Core.RunSafely("RT Dev Tooltip", "looking at what is under the mouse", LookUnderMouse)
  else
    LookUnderMouse()
  end
end

--- Start or stop the dev tooltip, as its two switches say. Nothing is registered while they're off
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
