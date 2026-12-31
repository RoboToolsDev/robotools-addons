-- RT Setup: what an Apply would change, in words. The counts are M.PreviewChanges's

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local Options, UI = Core.Options, Core.UI

local MAX_NAMES = 3 -- replaced names shown before "+N more"
local MAX_SKIPPED_NAMES = 2 -- skipped parts named before "and N more"
local SHARED_SWITCH = "Mill, Prospect, Transform and Vendor Trade hide too" -- TSM's other values on that switch
-- What an Apply does to TSM's Destroying window
local DESTROY_FILTER = "TSM's Destroying window follows the Suggest"

--- Color codes for the text, read as each line is written, so a theme switched in TSM shows

local function GetGoldCode()
  return Options.GetCode("key")
end

local function GetDimCode()
  return Options.GetCode("dim")
end

local function GetErrorCode()
  return Options.GetCode("bad")
end

local function GetGoodCode()
  return Options.GetCode("good")
end

--- Counts and names

--- Format "1 group" or "3 groups". plural is only given when it isn't just the word and an s
local function FormatPlural(count, singular, plural)
  return ("%d %s"):format(count, count == 1 and singular or (plural or singular .. "s"))
end

M.FormatPlural = FormatPlural

--- List the first names, then "+N more"
local function BuildNamesText(names)
  local shownNames = {}
  for index = 1, math.min(#names, MAX_NAMES) do
    shownNames[index] = names[index]
  end

  local text = table.concat(shownNames, ", ")
  if #names > MAX_NAMES then
    text = text .. (" +%d more"):format(#names - MAX_NAMES)
  end

  return text
end

--- The TSM settings a choice changes

--- Name TSM's own tooltip blocks an Apply turns off, and say whether TSM's other values on that switch go too
local function BuildBlocksOffText(changes)
  local blocksOff = changes.blocksOff
  if not (blocksOff.crafting or blocksOff.disenchant) then
    return nil, false
  end

  local blocksText = "Disenchant tooltip block"
  if blocksOff.crafting and blocksOff.disenchant then
    blocksText = "Crafting and Disenchant tooltip blocks"
  elseif blocksOff.crafting then
    blocksText = "Crafting tooltip block"
  end

  return blocksText, blocksOff.disenchant
end

--- Build the preview's line about the tooltip blocks that go off, or nil when none does
local function BuildBlocksOffLine(changes, scopeText)
  local blocksText, isShared = BuildBlocksOffText(changes)
  if not blocksText then
    return nil
  end

  local notes = {}
  if changes.blocksOff.isReplaced then
    notes[1] = "RT Tooltip has its own"
  end

  if isShared then
    notes[#notes + 1] = SHARED_SWITCH
  end

  return "- TSM's "
    .. blocksText
    .. " off"
    .. scopeText
    .. (#notes > 0 and GetDimCode() .. " (" .. table.concat(notes, "; ") .. ")|r" or "")
end

--- Build the sentence about the tooltip blocks a choice turns off, for its short texts and the tour's ask
---@param mode string|nil
---@return string
function M.BuildBlocksOffNote(mode)
  local changes = M.CanUseTSMData() and M.GetPreferredPreview(mode)
  if not changes then
    return ""
  end

  local blocksText, isShared = BuildBlocksOffText(changes)
  if not blocksText then
    return ""
  end

  return ("TSM's %s turn%s off for every profile%s.%s"):format(
    blocksText,
    blocksText:find("blocks", 1, true) and "" or "s",
    changes.blocksOff.isReplaced and ": RT Tooltip has its own" or "",
    isShared and " " .. SHARED_SWITCH .. "." or ""
  )
end

--- Build which TSM settings a choice changes, for its short texts and the tour's ask
---@param mode string|nil
---@return string
function M.BuildTSMSettingsNote(mode)
  local note = M.BuildBlocksOffNote(mode)
  if not M.CanUseTSMData() then
    return note
  end

  local changes, applyPlan = M.GetPreferredPreview(mode)
  -- Start fresh's own text says settings already
  if not (changes and changes.destroyFilter and applyPlan.rules == M.MODE_ADD) then
    return note
  end

  return (note ~= "" and note .. " " or "") .. DESTROY_FILTER .. " for every profile."
end

--- The short answers

--- Get why a setup can't be applied, or nil when it can. No snapshot means the Preferred settings
---@param snapshot table|nil
---@return string|nil
function M.GetCantApplyReason(snapshot)
  if not M.UpgradeSnapshot(snapshot or M.GetPreferred()) then
    return "This setup can't be read by this version."
  end

  local ok, reason = M.CanUseTSMData()
  if ok then
    ok, reason = M.CanChangeGroups(snapshot == nil)
  end

  if not ok then
    return tostring(reason)
  end

  return nil
end

--- List the parts a write skips, for a one-line note
---@param names string[]
---@return string
function M.BuildSkippedText(names)
  local shownNames = {}
  for index = 1, math.min(#names, MAX_SKIPPED_NAMES) do
    shownNames[index] = names[index]
  end

  local text = table.concat(shownNames, ", ")
  if #names > MAX_SKIPPED_NAMES then
    text = ("%s and %d more"):format(text, #names - MAX_SKIPPED_NAMES)
  end

  return text
end

--- Build what a preview says when there's nothing to change, and where to switch to our profile if it isn't in use
---@param isPreferred boolean|nil
---@param changes table|nil M.PreviewChanges's, for the items that wait
---@return string
function M.BuildAppliedLine(isPreferred, changes)
  if isPreferred and (M.GetAccountProfile() or M.GetProfile()) ~= M.GetTargetProfile() then
    return ('Already applied: TSM profile "%s" has them. To use it, pick it in "Every character uses".'):format(
      M.GetTargetProfile()
    )
  end

  -- An item waiting for one of our groups is no reason to apply again: any new quest item would be one
  local waitingCount = changes and changes.shape.items or 0
  if waitingCount > 0 then
    return ("Already applied. The next Apply also moves %s from your bags into RoboTools' groups."):format(
      FormatPlural(waitingCount, "item")
    )
  end

  return "Already applied. Nothing to change."
end

--- Build the preview when it needs no counts: nothing to change, or a brand-new TSM. Else nil
local function BuildPlainPreview(changes, isPreferred, applyPlan, mode)
  -- A copy that's still to be made is a change too, even with nothing to add to it
  if changes.total == 0 and not applyPlan.copyFrom then
    return GetGoodCode() .. M.BuildAppliedLine(isPreferred, changes) .. "|r"
  end

  if isPreferred and M.IsCleanTSM() then
    local alsoSets = M.BuildTSMSettingsNote(mode)
    if alsoSets ~= "" then
      alsoSets = " " .. alsoSets
    end

    if applyPlan.copyFrom then
      return (
        'This copies your TSM profile "%s" to a new one, "%s", and adds RoboTools\' recommended custom '
        .. "sources, groups and operations to it."
      ):format(tostring(applyPlan.copyFrom), applyPlan.profile) .. alsoSets
    elseif applyPlan.rules == M.MODE_ADD then
      -- stylua: ignore
      return (
        'This adds RoboTools\' recommended custom sources, groups and operations to your TSM profile "%s".'
      ):format(applyPlan.profile) .. alsoSets
    end

    return "This sets up TSM with RoboTools' recommended custom sources, groups, operations and settings." .. alsoSets
  end
end

--- The list of changes

--- Add a line like "- 3 groups (detail)", unless the count is 0. scopeText follows the count
local function AddCountLine(lines, count, singular, detail, scopeText)
  if count == 0 then
    return
  end

  lines[#lines + 1] = "- "
    .. FormatPlural(count, singular)
    .. (scopeText or "")
    .. (detail and (GetDimCode() .. " (" .. detail .. ")|r") or "")
end

--- Build "2 replace yours: a, b", or nil when nothing is replaced
local function BuildReplacedDetail(replacedNames)
  if #replacedNames == 0 then
    return nil
  end
  return ("%d replace%s yours: %s"):format(
    #replacedNames,
    #replacedNames == 1 and "s" or "",
    BuildNamesText(replacedNames)
  )
end

--- Add the custom sources: the ones written, our old ones taken out, and the player's that are kept
local function AddSourceLines(lines, sources, scopeText)
  local writtenCount = sources.new + sources.updated + #sources.replaced
  AddCountLine(lines, writtenCount, "custom source", BuildReplacedDetail(sources.replaced), scopeText)

  -- Our old sources that nothing reads go. A same-named one of the player's stays, and TSM reads it
  if #sources.removed > 0 then
    lines[#lines + 1] = "- "
      .. FormatPlural(#sources.removed, "old RoboTools custom source")
      .. " taken out"
      .. scopeText
      .. GetDimCode()
      .. " (nothing uses "
      .. (#sources.removed == 1 and "it" or "them")
      .. ": "
      .. BuildNamesText(sources.removed)
      .. ")|r"
  end

  if #sources.kept > 0 then
    lines[#lines + 1] = "- "
      .. FormatPlural(#sources.kept, "custom source")
      .. " of yours kept"
      .. GetDimCode()
      .. " (same name as ours, TSM reads yours: "
      .. BuildNamesText(sources.kept)
      .. ")|r"
  end
end

--- Build which of our groups go beside the player's own of the same name, or nil when none does
local function BuildBesideDetail(paths)
  local names = {}
  for _, path in ipairs(paths) do
    names[#names + 1] = Core.FileSystem.GetName(path)
  end

  return #names > 0 and ('%d beside yours as "%s": %s'):format(#names, UI.RT_TAG, BuildNamesText(names)) or nil
end

--- Add what Keep my TSM groups does with groups and items
local function AddKeptGroupLines(lines, changes)
  -- Our own groups: made, made beside one of the player's with that name, or an empty one of theirs taken
  local shape, groups = changes.shape, changes.groups
  AddCountLine(lines, groups.new + shape.made, "new group", BuildBesideDetail(shape.renamed))
  AddCountLine(lines, shape.taken, "group", "yours, empty with our name: used for ours")
  AddCountLine(lines, groups.changed, "group", "Base Group: RoboTools' Auctioning operation replaces TSM's default one")
  if changes.doNotSell > 0 then
    lines[#lines + 1] = "- "
      .. FormatPlural(changes.doNotSell, "group")
      .. " of yours stay Do Not Sell"
      .. GetDimCode()
      .. " (they have no operations, so Base Group's new one won't reach them)|r"
  end

  AddCountLine(lines, changes.items.new + shape.items, "item", "into RoboTools' groups")
end

--- Add what a write that replaces does with groups and items
local function AddReplacedGroupLines(lines, changes)
  local groups, items = changes.groups, changes.items
  AddCountLine(lines, groups.new, "new group")
  AddCountLine(lines, groups.changed, "group", "operations replaced")
  local movedDetail = items.moved > 0 and (items.moved .. " move") or nil
  AddCountLine(lines, items.new + items.moved, "grouped item", movedDetail)
end

--- Add the only settings the player-wins rules write
local function AddKeptSettingLines(lines, changes, scopeText)
  lines[#lines + 1] = BuildBlocksOffLine(changes, scopeText)
  if changes.destroyFilter then
    lines[#lines + 1] = "- " .. DESTROY_FILTER .. scopeText
  end

  AddCountLine(lines, changes.gathering and 1 or 0, "setting", "gathering order")
  -- The formats of our sources go with the sources, so they're listed only when nothing else changes
  local isOnlyFormats = changes.formats > 0 and changes.formats == changes.total
  AddCountLine(lines, isOnlyFormats and 1 or 0, "setting", "custom source formats", scopeText)
end

--- Add the settings a write that replaces changes: named in the setup's short box, else one count
local function AddReplacedSettingLines(lines, changes, isShort, scopeText)
  if not isShort then
    -- The gathering order and the source formats each count as one setting
    local settingCount = #changes.settings.changed + (changes.gathering and 1 or 0) + (changes.formats > 0 and 1 or 0)
    AddCountLine(lines, settingCount, "setting")
    return
  end

  -- The gathering order gets its own line, since TSM keeps it per profile
  local settingNames = M.GetSettingNames(changes)
  local namesText = #settingNames > 0 and BuildNamesText(settingNames) or nil
  AddCountLine(lines, #settingNames, "setting", namesText, scopeText)
  AddCountLine(lines, changes.gathering and 1 or 0, "setting", "gathering order")
end

--- Build the list's header: what the choice adds to or copies
local function BuildHeader(changes, applyPlan)
  if applyPlan.copyFrom then
    return ('Will copy your TSM profile "%s" to a new one, "%s"%s'):format(
      tostring(applyPlan.copyFrom),
      applyPlan.profile,
      changes.total > 0 and ", and add to the copy:" or ". It has RoboTools' settings already."
    )
  elseif applyPlan.rules == M.MODE_ADD then
    return ('Will add to your TSM profile "%s":'):format(applyPlan.profile)
  end

  return "Will change:"
end

--- Build what Keep my TSM groups leaves as it is
local function BuildStaysText(applyPlan, isSettingChanged)
  if applyPlan.copyFrom then
    return ('Your profile "%s" isn\'t changed, and the copy keeps your groups, items and operations.'):format(
      tostring(applyPlan.copyFrom)
    )
  elseif isSettingChanged then
    return "Your groups, items, operations and other settings stay."
  end

  return "Your groups, items, operations and settings stay."
end

--- Add the preview's last lines: what stays, whether every character moves, and where to restore
local function AddClosingLines(lines, closingLines, changes, applyPlan, isShort)
  local isPreferred = applyPlan.profile ~= nil -- an import's plan is empty
  local isSettingChanged = #changes.settings.changed > 0
  local isMoving = isPreferred and M.GetAccountProfile() ~= applyPlan.profile
  if applyPlan.rules == M.MODE_ADD then
    closingLines[#closingLines + 1] = GetDimCode()
      .. BuildStaysText(applyPlan, isSettingChanged)
      .. (isMoving and (' Every character moves to "%s".'):format(applyPlan.profile) or "")
      .. (isShort and " Restore anytime in RoboTools settings." or "")
      .. "|r"
  elseif isShort then
    if isMoving then
      lines[#lines + 1] = ('- Every character moves to the "%s" profile'):format(applyPlan.profile)
    end

    closingLines[#closingLines + 1] = GetDimCode() .. "Restore anytime in RoboTools settings.|r"
  elseif isPreferred then
    lines[#lines + 1] = GetDimCode()
      .. (
        'The groups and operations go into a TSM profile of their own, "%s", and '
        .. "every character moves to it. Your old profile keeps its groups. Your other sources stay."
      ):format(applyPlan.profile)
      .. "|r"
  else
    lines[#lines + 1] = GetDimCode() .. "Your other sources, groups and operations stay.|r"
  end
end

--- Build the list's lines: the header, then what changes
local function BuildChangeLines(changes, applyPlan, isShort)
  local lines = { GetGoldCode() .. BuildHeader(changes, applyPlan) .. "|r" }
  -- Custom sources and TSM settings are one set for every profile, and the setup's box says so
  local scopeText = isShort and " for every profile" or ""
  local isAdd = applyPlan.rules == M.MODE_ADD
  AddSourceLines(lines, changes.sources, scopeText)
  if isAdd then
    AddKeptGroupLines(lines, changes)
  else
    AddReplacedGroupLines(lines, changes)
  end

  -- Operations are one set for every profile too, when TSM stores them globally
  local operationsScope = ""
  if isShort and M.IsSharedPart("operations") then
    operationsScope = scopeText
  end

  local operations = changes.operations
  local operationCount = operations.new + #operations.replaced
  AddCountLine(lines, operationCount, "operation", BuildReplacedDetail(operations.replaced), operationsScope)

  if isAdd then
    AddKeptSettingLines(lines, changes, scopeText)
  else
    AddReplacedSettingLines(lines, changes, isShort, scopeText)
  end

  return lines
end

--- Build what applying a setup changes, as a list. No snapshot means the Preferred settings, by the choice in mode
function M.BuildPreviewText(snapshot, isShort, mode)
  local reason = M.GetCantApplyReason(snapshot)
  if reason then
    return GetErrorCode() .. reason .. "|r"
  end

  local setup = M.UpgradeSnapshot(snapshot or M.GetPreferred())
  local isPreferred = snapshot == nil
  local changes, applyPlan
  if isPreferred then
    changes, applyPlan = M.GetPreferredPreview(mode)
  else
    changes, applyPlan = M.PreviewChanges(setup), {}
  end

  local plainAnswer = BuildPlainPreview(changes, isPreferred, applyPlan, mode)
  if plainAnswer then
    return plainAnswer
  end

  local lines = BuildChangeLines(changes, applyPlan, isShort)
  -- The setup's box shows the last lines as a paragraph of their own, so they come back as a second value
  local closingLines = isShort and {} or lines
  AddClosingLines(lines, closingLines, changes, applyPlan, isShort)
  if isShort then
    return table.concat(lines, "\n"), table.concat(closingLines, "\n")
  end

  return table.concat(lines, "\n")
end
