-- RT Tooltip: the top of its options page, "Visibility Settings", and the hover for where a source comes from

local _, ns = ...
local Core, M, S = ns.Core, ns.RTTooltip, ns.Suite
local Options, UI = Core.Options, Core.UI

local FIRST_ROW_GAP = 8 -- the "Visibility Settings" header to its first row
local STACK_ROW_GAP = 6 -- the first row to the second
M.SETTINGS_TITLE = "Tooltip Settings"

-- The line under Visibility Settings while TSM shows a block that's on the player's lines too
local TSM_ON_LINE = "TSM is showing its own Crafting or Disenchant block, so RoboTools' version of it is hidden. "
local TSM_OFF_ANYWHERE = "Turn TSM's off in TSM's tooltip settings, or with Apply on the Suite page."
local TSM_OFF_IN_TSM = "Turn TSM's off in TSM's tooltip settings."
local TSM_OFF_ON_TOUR = "Setup turns TSM's off when you pick a way to use your TSM groups."

-- The hover of a source whose block is hidden
local BLOCK_HIDDEN = "TSM is showing its own, so this one is hidden."

--- Build the section's two rows under anchor. Returns refresh() and the last row
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@param getDraft fun(): table|nil
---@param onChanged fun()
---@return fun() refresh
---@return Frame lastRow
function M.CreateShowSection(page, anchor, getDraft, onChanged)
  --- Make the row for a saved setting, "show" or "stackKey"
  local function CreateKeyRow(rowAnchor, gap, field, options)
    options.offers, options.gap = M.KEY_OFFERS, gap
    options.get = function()
      local draft = getDraft()
      return draft and draft[field] or M.db.global[field]
    end

    options.set = function(choice)
      local draft = getDraft()
      if draft then
        draft[field] = choice
      end
      onChanged()
    end

    return Options.CreateKeyChoiceRow(page, rowAnchor, options)
  end

  local showRow = CreateKeyRow(anchor, FIRST_ROW_GAP, "show", {
    action = M.SHOW_ACTION,
    usedAs = M.SHOW_LABEL,
    context = "picking when the tooltip shows",
    label = "Show Tooltip",
  })

  local stackRow = CreateKeyRow(showRow, STACK_ROW_GAP, "stackKey", {
    action = M.STACK_ACTION,
    usedAs = M.STACK_LABEL,
    context = "picking the stack total key",
    label = "Show Stack Prices",
    tip = 'Gold lines price the whole stack (their label ends in " x20") while this key is held. Shift '
      .. "unless you change it. Always: every stack shows its total, and a single item's price is never shown.",
  })

  M.showRow, M.stackRow = showRow, stackRow
  M.SetShowKey, M.SetStackKey = showRow.Pick, stackRow.Pick

  return function()
    showRow.Refresh()
    stackRow.Refresh()
  end, stackRow
end

--- Build the note that TSM's own block hides ours, empty when none of ours is hidden
local function BuildBlocksNoteText()
  if not M.HasHiddenBlock() then
    return ""
  end

  if not M.CanSetupTurnOffBlocks() then
    return TSM_ON_LINE .. TSM_OFF_IN_TSM
  end

  return TSM_ON_LINE .. (Options.GetGuide() and TSM_OFF_ON_TOUR or TSM_OFF_ANYWHERE)
end

--- Add the note about hidden blocks under anchor
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function M.CreateBlocksNote(page, anchor)
  local note = page:AddNote(anchor, "")
  page:AddLoader(function() note:Set(BuildBlocksNoteText(), "warn") end)
  M.blocksNote = note
  return note
end

--- Add a source's hover: where it comes from, or why a block of ours is hidden, which shows with help tooltips off too
function M.AddOriginTip(fontString, getSource)
  local function IsHiddenBlock()
    local block = M.GetSourceBlock((getSource()))
    return block ~= nil and M.IsBlockShownByTSM(block) and true or false
  end

  --- Get who the source is from and the line about it, nothing for one nobody knows
  local function GetOrigin()
    local key, tsmLabel, isCustom, isMissing = getSource()
    if not key or (isMissing and not M.SOURCE_ORIGINS[key]) then
      return
    end
    return M.GetSourceOrigin(key, tsmLabel, isCustom)
  end

  local function GetTitle()
    local from = GetOrigin()
    return from and ("From: " .. from)
  end

  local function GetText()
    local _, line = GetOrigin()
    return IsHiddenBlock() and BLOCK_HIDDEN or line
  end

  --- Give the whole text where the column cuts it off
  local function GetCutText()
    if fontString.IsTruncated and fontString:IsTruncated() then
      return fontString:GetText()
    end
  end

  UI.AddTip(fontString, {
    reveals = fontString,
    module = M,
    context = "showing where a source comes from",
    title = GetTitle,
    text = GetText,
    data = IsHiddenBlock,
    hint = GetCutText,
  })
end

--- Open the "Tooltip Settings" group under anchor. The caller closes it (Page:EndGroup) once the editor is in it
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@return FontString title
function M.CreateSettingsHead(page, anchor)
  local title = page:StartGroup(anchor, M.SETTINGS_TITLE)

  -- The tour's RT Tooltip step lights this group
  S.AddSetupStep(
    M,
    { M.SETTINGS_TITLE },
    { [M.SETTINGS_TITLE] = "The lines RoboTools adds to an item's tooltip. Add, remove or reorder them here." }
  )
  return title
end
