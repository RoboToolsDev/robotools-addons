-- RT Setup: what an Apply would change, in words. The counts are M.PreviewChanges's

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local Options, UI = Core.Options, Core.UI

-- Color codes for the text, read as each line is written, so a theme switched in TSM shows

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

local MAX_NAMES = 3 -- replaced names shown before "+N more"

--- Write "1 group" or "3 groups". plural is only given when it isn't just the word and an s
local function WritePlural(count, singular, plural)
  return ("%d %s"):format(count, count == 1 and singular or (plural or singular .. "s"))
end

M.WritePlural = WritePlural

--- List the first names, then "+N more"
local function WriteNames(names)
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

--- Name TSM's own tooltip blocks an Apply turns off, and say whether TSM's other values on that switch go too
local function BuildBlocksOffText(changes)
  local blocksOff = changes.blocksOff
  if not (blocksOff.crafting or blocksOff.disenchant) then
    return nil, false
  end

  return blocksOff.crafting and blocksOff.disenchant and "Crafting and Disenchant tooltip blocks"
    or blocksOff.crafting and "Crafting tooltip block"
    or "Disenchant tooltip block",
    blocksOff.disenchant
end

local SHARED_SWITCH = "Mill, Prospect, Transform and Vendor Trade hide too" -- TSM's other values on that switch

--- Write the preview's line about the tooltip blocks that go off, or nil when none does
local function GetBlocksOffLine(changes, scopeText)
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

--- Write the sentence about the tooltip blocks a choice turns off, for its short texts and the tour's ask
---@param mode string|nil
---@return string
function M.GetBlocksOffNote(mode)
  local changes = M.Check() and M.GetPreferredPreview(mode)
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

-- What an Apply does to TSM's Destroying window
local DESTROY_FILTER = "TSM's Destroying window follows the Suggest"

--- Write which TSM settings a choice changes, for its short texts and the tour's ask
---@param mode string|nil
---@return string
function M.GetTSMSettingsNote(mode)
  local note = M.GetBlocksOffNote(mode)
  if not M.Check() then
    return note
  end

  local changes, plan = M.GetPreferredPreview(mode)
  -- Start fresh's own text says settings already
  if not (changes and changes.destroyFilter and plan.rules == M.MODE_ADD) then
    return note
  end

  return (note ~= "" and note .. " " or "") .. DESTROY_FILTER .. " for every profile."
end

--- Get why a setup can't be applied, or nil when it can. No snapshot means the Preferred settings
---@param snapshot table|nil
---@return string|nil
function M.GetCantApplyReason(snapshot)
  if not M.UpgradeSnapshot(snapshot or M.GetPreferred()) then
    return "This setup can't be read by this version."
  end

  local ok, reason = M.Check()
  if not ok then
    return tostring(reason)
  end

  return nil
end

local WONT_FIT_SHOWN = 2 -- names shown before "and N more"

--- List the parts a write skips, for a one-line note
---@param names string[]
---@return string
function M.BuildSkippedText(names)
  local shownNames = {}
  for index = 1, math.min(#names, WONT_FIT_SHOWN) do
    shownNames[index] = names[index]
  end

  local text = table.concat(shownNames, ", ")
  if #names > WONT_FIT_SHOWN then
    text = ("%s and %d more"):format(text, #names - WONT_FIT_SHOWN)
  end

  return text
end

--- Write what a preview says when there's nothing to change, and where to switch to our profile if it isn't in use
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
      WritePlural(waitingCount, "item")
    )
  end

  return "Already applied. Nothing to change."
end

--- Write the preview when it needs no counts: nothing to change, or a brand-new TSM. Else nil
local function WritePlainPreview(changes, isPreferred, plan, mode)
  -- A Keep that adds nothing still makes the copy, so it's never "Already applied"
  if changes.total == 0 and not plan.copyFrom then
    return GetGoodCode() .. M.BuildAppliedLine(isPreferred, changes) .. "|r"
  end

  if isPreferred and M.IsCleanTSM() then
    local alsoSets = M.GetTSMSettingsNote(mode)
    if alsoSets ~= "" then
      alsoSets = " " .. alsoSets
    end

    if plan.copyFrom then
      return (
        'This copies your TSM profile "%s" to a new one, "%s", and adds RoboTools\' recommended custom '
        .. "sources, groups and operations to it."
      ):format(tostring(plan.copyFrom), plan.profile) .. alsoSets
    elseif plan.rules == M.MODE_ADD then
      -- stylua: ignore
      return (
        'This adds RoboTools\' recommended custom sources, groups and operations to your TSM profile "%s".'
      ):format(plan.profile) .. alsoSets
    end

    return "This sets up TSM with RoboTools' recommended custom sources, groups, operations and settings." .. alsoSets
  end
end

--- Add the preview's last lines: what stays, whether every character moves, and where to restore
local function AddClosingLines(lines, closingLines, isPreferred, plan, isShort, isSettingChanged)
  local moves = isPreferred and M.GetAccountProfile() ~= plan.profile
  if plan.rules == M.MODE_ADD then
    local staysText = plan.copyFrom
        and ('Your profile "%s" isn\'t changed, and the copy keeps your groups, items and operations.'):format(
          tostring(plan.copyFrom)
        )
      or isSettingChanged and "Your groups, items, operations and other settings stay."
      or "Your groups, items, operations and settings stay."
    closingLines[#closingLines + 1] = GetDimCode()
      .. staysText
      .. (moves and (' Every character moves to "%s".'):format(plan.profile) or "")
      .. (isShort and " Restore anytime in RoboTools settings." or "")
      .. "|r"
  elseif isShort then
    if moves then
      lines[#lines + 1] = ('- Every character moves to the "%s" profile'):format(plan.profile)
    end

    closingLines[#closingLines + 1] = GetDimCode() .. "Restore anytime in RoboTools settings.|r"
  elseif isPreferred then
    lines[#lines + 1] = GetDimCode()
      .. (
        'The groups and operations go into a TSM profile of their own, "%s", and '
        .. "every character moves to it. Your old profile keeps its groups. Your other sources stay."
      ):format(plan.profile)
      .. "|r"
  else
    lines[#lines + 1] = GetDimCode() .. "Your other sources, groups and operations stay.|r"
  end
end

--- Write what applying a setup changes, as a list. No snapshot means the Preferred settings, by the choice in mode
function M.BuildPreviewText(snapshot, isShort, mode)
  local reason = M.GetCantApplyReason(snapshot)
  if reason then
    return GetErrorCode() .. reason .. "|r"
  end

  local setup = M.UpgradeSnapshot(snapshot or M.GetPreferred())
  local isPreferred = snapshot == nil
  local changes, plan
  if isPreferred then
    changes, plan = M.GetPreferredPreview(mode)
  else
    changes, plan = M.PreviewChanges(setup), {}
  end

  local isAdd = plan.rules == M.MODE_ADD
  local plainAnswer = WritePlainPreview(changes, isPreferred, plan, mode)
  if plainAnswer then
    return plainAnswer
  end

  local header = "Will change:"
  if plan.copyFrom then
    header = ('Will copy your TSM profile "%s" to a new one, "%s"%s'):format(
      tostring(plan.copyFrom),
      plan.profile,
      changes.total > 0 and ", and add to the copy:" or ". It has RoboTools' settings already."
    )
  elseif isAdd then
    header = ('Will add to your TSM profile "%s":'):format(plan.profile)
  end

  local lines = { GetGoldCode() .. header .. "|r" }
  --- Add a line like "- 3 groups (detail)", unless the count is 0
  local function AddLine(count, singular, detail)
    if count == 0 then
      return
    end
    lines[#lines + 1] = "- "
      .. WritePlural(count, singular)
      .. (detail and (GetDimCode() .. " (" .. detail .. ")|r") or "")
  end

  --- Write "2 replace yours: a, b", or nil when nothing is replaced
  local function GetReplacedDetail(replacedNames)
    if #replacedNames == 0 then
      return nil
    end
    return ("%d replace%s yours: %s"):format(
      #replacedNames,
      #replacedNames == 1 and "s" or "",
      WriteNames(replacedNames)
    )
  end

  local sources, groups, items, operations = changes.sources, changes.groups, changes.items, changes.operations
  -- Custom sources and TSM settings are one set for every profile, and the setup's box says so
  local scopeText = isShort and " for every profile" or ""
  local function AddSharedLine(count, singular, detail)
    if count == 0 then
      return
    end
    lines[#lines + 1] = "- "
      .. WritePlural(count, singular)
      .. scopeText
      .. (detail and (GetDimCode() .. " (" .. detail .. ")|r") or "")
  end

  AddSharedLine(sources.new + sources.updated + #sources.replaced, "custom source", GetReplacedDetail(sources.replaced))
  -- Our old sources that nothing reads go. A same-named one of the player's stays, and TSM reads it
  if #sources.removed > 0 then
    lines[#lines + 1] = "- "
      .. WritePlural(#sources.removed, "old RoboTools custom source")
      .. " taken out"
      .. scopeText
      .. GetDimCode()
      .. " (nothing uses "
      .. (#sources.removed == 1 and "it" or "them")
      .. ": "
      .. WriteNames(sources.removed)
      .. ")|r"
  end

  if #sources.kept > 0 then
    lines[#lines + 1] = "- "
      .. WritePlural(#sources.kept, "custom source")
      .. " of yours kept"
      .. GetDimCode()
      .. " (same name as ours, TSM reads yours: "
      .. WriteNames(sources.kept)
      .. ")|r"
  end

  if isAdd then
    -- Our own groups: made, made beside one of the player's with that name, or an empty one of theirs taken
    local shape = changes.shape
    local renamed = {}
    for _, path in ipairs(shape.renamed) do
      renamed[#renamed + 1] = Core.FileSystem.GetName(path)
    end

    AddLine(
      groups.new + shape.made,
      "new group",
      #renamed > 0 and ('%d beside yours as "%s": %s'):format(#renamed, UI.RT_TAG, WriteNames(renamed)) or nil
    )
    AddLine(shape.taken, "group", "yours, empty with our name: used for ours")
    AddLine(groups.changed, "group", "Base Group: RoboTools' Auctioning operation replaces TSM's default one")
    if changes.doNotSell > 0 then
      lines[#lines + 1] = "- "
        .. WritePlural(changes.doNotSell, "group")
        .. " of yours stay Do Not Sell"
        .. GetDimCode()
        .. " (they have no operations, so Base Group's new one won't reach them)|r"
    end

    AddLine(items.new + shape.items, "item", "into RoboTools' groups")
  else
    AddLine(groups.new, "new group")
    AddLine(groups.changed, "group", "operations replaced")
    AddLine(items.new + items.moved, "grouped item", items.moved > 0 and (items.moved .. " move") or nil)
  end

  -- Operations are one set for every profile too, when TSM stores them globally
  local AddOperationsLine = isShort and M.IsSharedPart("operations") and AddSharedLine or AddLine
  AddOperationsLine(operations.new + #operations.replaced, "operation", GetReplacedDetail(operations.replaced))
  if isAdd then
    -- The player-wins rules write only these settings
    lines[#lines + 1] = GetBlocksOffLine(changes, scopeText)
    if changes.destroyFilter then
      lines[#lines + 1] = "- " .. DESTROY_FILTER .. scopeText
    end

    AddLine(changes.gathering and 1 or 0, "setting", "gathering order")
    -- The formats of our sources go with the sources, so they're listed only when nothing else changes
    local isOnlyFormats = changes.formats > 0 and changes.formats == changes.total
    AddSharedLine(isOnlyFormats and 1 or 0, "setting", "custom source formats")
  elseif isShort then
    -- The gathering order gets its own line, since TSM keeps it per profile
    local settingNames = M.GetSettingNames(changes)
    AddSharedLine(#settingNames, "setting", #settingNames > 0 and WriteNames(settingNames) or nil)
    AddLine(changes.gathering and 1 or 0, "setting", "gathering order")
  else
    -- The gathering order and the source formats each count as one setting
    AddLine(#changes.settings.changed + (changes.gathering and 1 or 0) + (changes.formats > 0 and 1 or 0), "setting")
  end

  -- The setup's box shows the last lines as a paragraph of their own, so they come back as a second value
  local closingLines = isShort and {} or lines
  AddClosingLines(lines, closingLines, isPreferred, plan, isShort, #changes.settings.changed > 0)
  if isShort then
    return table.concat(lines, "\n"), table.concat(closingLines, "\n")
  end

  return table.concat(lines, "\n")
end
