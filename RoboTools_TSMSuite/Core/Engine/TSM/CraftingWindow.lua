--[[
  Finds the line of TSM's crafting queue under the mouse, by its texts, since TSM has no API for that list.
  These are TSM's private frames: a TSM update can change them, and then it finds no line.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local MAX_PARENT_STEPS = 4 -- how far up from the frame under the mouse a queue line's frame can be
local QUEUE_COUNT_TEXT = "^%d+ / (%d+)$" -- a queue line's "can craft / queued" text (the recipe list has none)

--- Strip a text of its color, icon and link codes. Empty for one the game keeps secret, since any frame can be there
local function GetPlainText(text)
  text = Core.GetReadable(text)
  if type(text) ~= "string" then
    return ""
  end

  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", "")
  text = text:gsub("|H.-|h(.-)|h", "%1")
  return strtrim(text)
end

--- Get the shown texts on a frame, plain
local function GetFrameTexts(frame)
  local texts = {}
  if type(frame) ~= "table" or not frame.GetRegions then
    return texts
  end

  for _, region in ipairs({ frame:GetRegions() }) do
    local isText = type(region) == "table" and region.GetObjectType and region:GetObjectType() == "FontString"
    if isText and Core.GetReadable(region:IsShown()) then
      texts[#texts + 1] = GetPlainText(region:GetText())
    end
  end

  return texts
end

--- Get the name TSM shows on a queued craft's line: the item's name, or the recipe's for an enchant
local function GetCraftName(craft)
  local name = craft.item and TSM.GetItemName(craft.item)
  if name then
    return name
  end

  local spellID = TSM.GetRecipeSpellID(craft.recipe)
  local recipeInfo = spellID
    and C_TradeSkillUI
    and C_TradeSkillUI.GetRecipeInfo
    and C_TradeSkillUI.GetRecipeInfo(spellID)
  if type(recipeInfo) == "table" and recipeInfo.name then
    return recipeInfo.name
  end

  if spellID and C_Spell and C_Spell.GetSpellName then
    return C_Spell.GetSpellName(spellID)
  end

  return nil
end

--- Check whether any of these texts is a queue line's count
local function HasQueueCount(texts)
  for _, text in ipairs(texts) do
    if text:match(QUEUE_COUNT_TEXT) then
      return true
    end
  end

  return false
end

--- Find the queued craft these texts are the line of. A count alone won't do: TSM's mats list shows counts too
local function MatchCraft(texts, queue)
  if not HasQueueCount(texts) then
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

--- Get the frames under the mouse, topmost first
local function GetFramesUnderMouse()
  if GetMouseFoci then
    return GetMouseFoci() or {}
  end
  return { GetMouseFocus and GetMouseFocus() }
end

--- Describe a frame in a few words, for the RT Mat Link probe
local function DescribeFrame(frame, texts)
  local name = frame.GetName and frame:GetName()
  local kind = frame.GetObjectType and frame:GetObjectType() or "?"
  return ("%s%s: %s"):format(tostring(kind), name and (" " .. name) or "", table.concat(texts, " | "))
end

--- Find the line of TSM's queue under the mouse and its queued craft. shouldDescribe lists what it looked at too
---@param shouldDescribe boolean|nil
---@return Frame|nil row, table|nil craft, string[]|nil seen
function TSM.FindQueueRow(shouldDescribe)
  local queue, seenFrames = TSM.GetQueue(), shouldDescribe and {} or nil
  if #queue == 0 then
    return nil, nil, seenFrames
  end

  for _, craft in ipairs(queue) do craft.name = GetCraftName(craft) end

  for _, focus in ipairs(GetFramesUnderMouse()) do
    local frame = focus
    for _ = 1, MAX_PARENT_STEPS do
      if type(frame) ~= "table" then
        break
      end

      local texts = GetFrameTexts(frame)
      if seenFrames then
        seenFrames[#seenFrames + 1] = DescribeFrame(frame, texts)
      end

      local craft = MatchCraft(texts, queue)
      if craft then
        return frame, craft, seenFrames
      end

      frame = frame.GetParent and frame:GetParent()
    end
  end

  return nil, nil, seenFrames
end
