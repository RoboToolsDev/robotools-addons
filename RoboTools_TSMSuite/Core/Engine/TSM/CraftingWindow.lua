-- RoboToolsCore, back end: TSM's Crafting window's own frames. TSM has no API for its crafting queue list, so a
-- Shift-click on a queue line finds the line under the mouse here, by its texts. These are TSM's private frames:
-- a TSM update can change them, and then this finds no line (nothing happens), never more than that.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local MAX_PARENT_STEPS = 4 -- how far up from the frame under the mouse a queue line's frame can be
local QUEUE_COUNT_TEXT = "^%d+ / (%d+)$" -- a queue line's "can craft / queued" text (the recipe list has none)

-- A text with its color codes, icons and link codes taken out ("" for one the game keeps secret: what's under the
-- mouse can be anyone's frame)
local function PlainText(text)
  text = Core.Readable(text)
  if type(text) ~= "string" then
    return ""
  end

  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", "")
  text = text:gsub("|H.-|h(.-)|h", "%1")
  return strtrim(text)
end

--- The shown texts on a frame (its font strings), plain
local function FrameTexts(frame)
  local texts = {}
  if type(frame) ~= "table" or not frame.GetRegions then
    return texts
  end

  for _, region in ipairs({ frame:GetRegions() }) do
    local isText = type(region) == "table" and region.GetObjectType and region:GetObjectType() == "FontString"
    if isText and Core.Readable(region:IsShown()) then
      texts[#texts + 1] = PlainText(region:GetText())
    end
  end

  return texts
end

--- The name TSM shows on a queued craft's line: the crafted item's name, or the recipe's (enchants)
local function CraftName(craft)
  local name = craft.item and TSM.ItemName(craft.item)
  if name then
    return name
  end

  local spellID = TSM.RecipeSpellID(craft.recipe)
  local info = spellID and C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo and C_TradeSkillUI.GetRecipeInfo(spellID)
  return (type(info) == "table" and info.name)
    or (spellID and C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID))
    or nil
end

-- The queued craft a frame's texts are a queue line for: a "can craft / queued" text, and a name text that is a
-- queued craft's name. nil when the texts aren't a queue line. (No guessing by the count alone: TSM's mats list
-- shows "have / need" counts too.)
local function MatchCraft(texts, queue)
  local isQueueLine
  for _, text in ipairs(texts) do
    isQueueLine = isQueueLine or text:match(QUEUE_COUNT_TEXT) ~= nil
  end

  if not isQueueLine then
    return
  end

  for _, text in ipairs(texts) do
    for _, craft in ipairs(queue) do
      if text ~= "" and text == craft.name then
        return craft
      end
    end
  end
end

--- The frames under the mouse, topmost first
local function FramesUnderMouse()
  if GetMouseFoci then
    return GetMouseFoci() or {}
  end
  return { GetMouseFocus and GetMouseFocus() }
end

--- What a frame is, in a few words, for the RT Mat Link probe
local function Describe(frame, texts)
  local name = frame.GetName and frame:GetName()
  local kind = frame.GetObjectType and frame:GetObjectType() or "?"
  return ("%s%s: %s"):format(tostring(kind), name and (" " .. name) or "", table.concat(texts, " | "))
end

-- The line of TSM's crafting queue under the mouse, and its queued craft ({ recipe, item, quantity } from
-- TSM.Queue). nil when the mouse isn't on a queue line. describe = also return what it looked at, in words
-- (a list of lines), for the RT Mat Link probe.
---@param describe boolean|nil
---@return Frame|nil row, table|nil craft, string[]|nil seen
function TSM.QueueRowAt(describe)
  local queue, seen = TSM.Queue(), describe and {} or nil
  if #queue == 0 then
    return nil, nil, seen
  end

  for _, craft in ipairs(queue) do craft.name = CraftName(craft) end
  for _, focus in ipairs(FramesUnderMouse()) do
    local frame = focus
    for _ = 1, MAX_PARENT_STEPS do
      if type(frame) ~= "table" then
        break
      end

      local texts = FrameTexts(frame)
      if seen then
        seen[#seen + 1] = Describe(frame, texts)
      end

      local craft = MatchCraft(texts, queue)
      if craft then
        return frame, craft, seen
      end

      frame = frame.GetParent and frame:GetParent()
    end
  end

  return nil, nil, seen
end
