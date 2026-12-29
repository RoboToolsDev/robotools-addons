-- RT Setup: what an Apply would change, in words (RTSetup.lua is the module; this is part of its UI, split off
-- Options.lua by job). The counts come from Plan.lua's M.Preview; this file only says them: the Suite
-- page's preview and its Start fresh tip, and the setup's short box (Panel.lua). Loads before Options.lua,
-- which takes M.Plural from here. Keep the player-facing text short.

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local Options, UI = Core.Options, Core.UI

-- Color codes for the text (close each with "|r"): gold = the word to notice, dim = less important, good = nothing
-- left to do, error = a problem. Read as each line is written, so a theme switched in TSM shows
local function Gold()
  return Options.Code("key")
end

local function Dim()
  return Options.Code("dim")
end

local function ErrorRed()
  return Options.Code("bad")
end

local function Good()
  return Options.Code("good")
end

local MAX_NAMES = 3 -- replaced names shown inline before "+N more"

-- "1 group" / "3 groups" (many = the plural when it isn't just the word + s)
local function Plural(count, one, many)
  return ("%d %s"):format(count, count == 1 and one or (many or one .. "s"))
end

M.Plural = Plural -- (Options.lua says counts the same way)

--- The first MAX_NAMES names, then "+N more"
local function Names(names)
  local shown = {}
  for index = 1, math.min(#names, MAX_NAMES) do shown[index] = names[index] end
  local text = table.concat(shown, ", ")
  if #names > MAX_NAMES then
    text = text .. (" +%d more"):format(#names - MAX_NAMES)
  end

  return text
end

-- What an Apply turns off of TSM's own tooltip blocks, by its counts (M.Preview's changes): "Crafting and Disenchant
-- tooltip blocks", or nil when none goes; and whether the switch it shares with TSM's other break-down values goes too
local function BlocksOff(changes)
  local off = changes.blocksOff
  if not (off.crafting or off.disenchant) then
    return nil, false
  end

  return off.crafting and off.disenchant and "Crafting and Disenchant tooltip blocks"
    or off.crafting and "Crafting tooltip block"
    or "Disenchant tooltip block",
    off.disenchant
end

local SHARED_SWITCH = "Mill, Prospect, Transform and Vendor Trade hide too" -- (TSM's other values on that switch)

--- The same as a line of the preview's list, or nil (shared = what the lines about every profile's settings end on)
local function BlocksOffLine(changes, shared)
  local what, isShared = BlocksOff(changes)
  if not what then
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
    .. what
    .. " off"
    .. shared
    .. (#notes > 0 and Dim() .. " (" .. table.concat(notes, "; ") .. ")|r" or "")
end

-- The same as a sentence or two for a choice's short texts and the tour's ask ("" when none goes): said before it
-- happens
---@param mode string|nil
---@return string
function M.BlocksOffNote(mode)
  local changes = M.Check() and M.PreferredPreview(mode)
  if not changes then
    return ""
  end

  local what, isShared = BlocksOff(changes)
  if not what then
    return ""
  end

  return ("TSM's %s turn%s off for every profile%s.%s"):format(
    what,
    what:find("blocks", 1, true) and "" or "s",
    changes.blocksOff.isReplaced and ": RT Tooltip has its own" or "",
    isShared and " " .. SHARED_SWITCH .. "." or ""
  )
end

-- What an Apply does to TSM's Destroying window, for the preview's list and the short texts
local DESTROY_FILTER = "TSM's Destroying window follows the Suggest"

-- The TSM settings a choice changes, as a few sentences for its short texts and the tour's ask ("" when none): the
-- tooltip blocks that go off, and the Destroying filter for the player-wins rules (Start fresh's text says settings)
---@param mode string|nil
---@return string
function M.TSMSettingsNote(mode)
  local note = M.BlocksOffNote(mode)
  if not M.Check() then
    return note
  end

  local changes, plan = M.PreferredPreview(mode)
  if not (changes and changes.destroyFilter and plan.rules == M.MODE_ADD) then
    return note
  end

  return (note ~= "" and note .. " " or "") .. DESTROY_FILTER .. " for every profile."
end

-- Why a setup can't be applied at all, uncolored (nil when it can): this version can't read the setup (the Preferred
-- settings when snapshot is nil), or TSM's saved data isn't where it expects
---@param snapshot table|nil
---@return string|nil
function M.CantApplyWhy(snapshot)
  if not M.UpgradeSnapshot(snapshot or M.Preferred()) then
    return "This setup can't be read by this version."
  end

  local ok, why = M.Check()
  if not ok then
    return tostring(why)
  end

  return nil
end

-- The parts a write skips, for a one-line note that names them (the Preferred settings' and a backup's, on the Suite
-- page): the first WONT_FIT_SHOWN names, then "and N more"
local WONT_FIT_SHOWN = 2
---@param names string[]
---@return string
function M.SkippedNames(names)
  local shown = {}
  for index = 1, math.min(#names, WONT_FIT_SHOWN) do
    shown[index] = names[index]
  end

  local text = table.concat(shown, ", ")
  if #names > WONT_FIT_SHOWN then
    text = ("%s and %d more"):format(text, #names - WONT_FIT_SHOWN)
  end

  return text
end

-- What a preview says when there's nothing to change, uncolored (the Suite page shows it as a good note, a preview
-- in green): the settings sit in a profile of their own, so with the account on another one (isPreferred: the
-- Preferred settings, not a shared setup) it's because that profile is already full, not because nothing's wrong,
-- so it says where to switch to it. An item that waits to go into one of our groups is no reason to apply again (any
-- new quest item would be one), but the line names it.
---@param isPreferred boolean|nil
---@param changes table|nil M.Preview's, for the items that wait
---@return string
function M.AppliedLine(isPreferred, changes)
  if isPreferred and (M.AccountProfile() or M.Profile()) ~= M.TargetProfile() then
    return ('Already applied: TSM profile "%s" has them. To use it, pick it in "Every character uses".'):format(
      M.TargetProfile()
    )
  end

  local waiting = changes and changes.shape.items or 0
  if waiting > 0 then
    return ("Already applied. The next Apply also moves %s from your bags into RoboTools' groups."):format(
      Plural(waiting, "item")
    )
  end

  return "Already applied. Nothing to change."
end

-- The preview when it has no counts to give (nil when it has): nothing to change, or a brand-new TSM, which has
-- nothing of the player's to replace (just what it does)
-- plan = M.ApplyPlan's for the Preferred settings ({} for an imported setup), mode = the choice it is for
local function PlainPreview(changes, isPreferred, plan, mode)
  -- (a Keep that adds nothing still makes the copy: never "Already applied")
  if changes.total == 0 and not plan.copyFrom then
    return Good() .. M.AppliedLine(isPreferred, changes) .. "|r"
  end

  if isPreferred and M.IsCleanTSM() then
    local alsoSets = M.TSMSettingsNote(mode)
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

-- The preview's last lines, after the counts: what stays and where it goes (the profile move, the player-wins
-- rules' "nothing of yours goes"), and on the setup's box (short) where to restore. closing = where the closing
-- sentence goes: on the box its own paragraph, else the same list as the counts.
local function AddClosingLines(lines, closing, isPreferred, plan, short, isSettingChanged)
  local moves = isPreferred and M.AccountProfile() ~= plan.profile
  if plan.rules == M.MODE_ADD then
    -- (nothing of the player's is deleted, and the profile they are on isn't written: said on both pages, so the
    -- default choice reads as safe)
    local stays = plan.copyFrom
        and ('Your profile "%s" isn\'t changed, and the copy keeps your groups, items and operations.'):format(
          tostring(plan.copyFrom)
        )
      or isSettingChanged and "Your groups, items, operations and other settings stay."
      or "Your groups, items, operations and settings stay."
    closing[#closing + 1] = Dim()
      .. stays
      .. (moves and (' Every character moves to "%s".'):format(plan.profile) or "")
      .. (short and " Restore anytime in RoboTools settings." or "")
      .. "|r"
  elseif short then
    if moves then
      lines[#lines + 1] = ('- Every character moves to the "%s" profile'):format(plan.profile)
    end

    closing[#closing + 1] = Dim() .. "Restore anytime in RoboTools settings.|r"
  elseif isPreferred then
    -- (its groups and operations go into a TSM profile of their own; the player's stays as it is)
    lines[#lines + 1] = Dim()
      .. (
        'The groups and operations go into a TSM profile of their own, "%s", and '
        .. "every character moves to it. Your old profile keeps its groups. Your other sources stay."
      ):format(plan.profile)
      .. "|r"
  else
    lines[#lines + 1] = Dim() .. "Your other sources, groups and operations stay.|r"
  end
end

-- What applying a setup changes, as a short list: the Preferred settings (no snapshot given) or an imported
-- one. short (the setup's box): each line names what it changes, the ones every profile shares say so,
-- the profile move is one line (left out when every character is on that profile already), and the closing sentence
-- (what stays, the restore line) comes back as a second value, its own paragraph on the box ("" or nil when none).
-- mode = the Preferred settings' choice, M.MODE_ADD for Keep my TSM groups, else Start fresh; what it
-- says follows that choice's plan (M.ApplyPlan): the copy it makes first, what the player-wins rules add, or what
-- Start fresh's empty profile gets.
function M.PreviewText(snapshot, short, mode)
  local why = M.CantApplyWhy(snapshot)
  if why then
    return ErrorRed() .. why .. "|r"
  end

  local setup = M.UpgradeSnapshot(snapshot or M.Preferred())
  local isPreferred = snapshot == nil
  local changes, plan
  if isPreferred then
    changes, plan = M.PreferredPreview(mode)
  else
    changes, plan = M.Preview(setup), {}
  end

  local isAdd = plan.rules == M.MODE_ADD
  local plainAnswer = PlainPreview(changes, isPreferred, plan, mode)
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

  local lines = { Gold() .. header .. "|r" }
  -- "- 3 groups (detail)", left out when the count is 0
  local function AddLine(count, what, detail)
    if count == 0 then
      return
    end
    lines[#lines + 1] = "- " .. Plural(count, what) .. (detail and (Dim() .. " (" .. detail .. ")|r") or "")
  end

  -- "2 replace yours: a, b" for a list of replaced names (nil when there are none)
  local function ReplacedDetail(replaced)
    if #replaced == 0 then
      return nil
    end
    return ("%d replace%s yours: %s"):format(#replaced, #replaced == 1 and "s" or "", Names(replaced))
  end

  local sources, groups, items, operations = changes.sources, changes.groups, changes.items, changes.operations
  -- (short: custom sources and TSM settings are one set for every profile, so their lines say so)
  local shared = short and " for every profile" or ""
  local function SharedLine(count, one, detail)
    if count == 0 then
      return
    end
    lines[#lines + 1] = "- " .. Plural(count, one) .. shared .. (detail and (Dim() .. " (" .. detail .. ")|r") or "")
  end

  SharedLine(sources.new + sources.updated + #sources.replaced, "custom source", ReplacedDetail(sources.replaced))
  -- (RoboTools' old sources that nothing reads go; a same-named one of the player's stays, and TSM reads it)
  if #sources.removed > 0 then
    lines[#lines + 1] = "- "
      .. Plural(#sources.removed, "old RoboTools custom source")
      .. " taken out"
      .. shared
      .. Dim()
      .. " (nothing uses "
      .. (#sources.removed == 1 and "it" or "them")
      .. ": "
      .. Names(sources.removed)
      .. ")|r"
  end

  if #sources.kept > 0 then
    lines[#lines + 1] = "- "
      .. Plural(#sources.kept, "custom source")
      .. " of yours kept"
      .. Dim()
      .. " (same name as ours, TSM reads yours: "
      .. Names(sources.kept)
      .. ")|r"
  end

  if isAdd then
    -- (RoboTools' own groups: the ones made, those made beside a group of the player's with the same name, the
    -- player's empty ones taken for a job, and the kept items that move into them)
    local shape = changes.shape
    local renamed = {}
    for _, path in ipairs(shape.renamed) do
      renamed[#renamed + 1] = Core.FileSystem.Name(path)
    end

    AddLine(
      groups.new + shape.made,
      "new group",
      #renamed > 0 and ('%d beside yours as "%s": %s'):format(#renamed, UI.RT_TAG, Names(renamed)) or nil
    )
    AddLine(shape.taken, "group", "yours, empty with our name: used for ours")
    AddLine(groups.changed, "group", "Base Group: RoboTools' Auctioning operation replaces TSM's default one")
    if changes.doNotSell > 0 then
      lines[#lines + 1] = "- "
        .. Plural(changes.doNotSell, "group")
        .. " of yours stay Do Not Sell"
        .. Dim()
        .. " (they have no operations, so Base Group's new one won't reach them)|r"
    end

    AddLine(items.new + shape.items, "item", "into RoboTools' groups")
  else
    AddLine(groups.new, "new group")
    AddLine(groups.changed, "group", "operations replaced")
    AddLine(items.new + items.moved, "grouped item", items.moved > 0 and (items.moved .. " move") or nil)
  end

  -- (operations are one set for every profile too when TSM stores them globally)
  local OperationsLine = short and M.IsSharedPart("operations") and SharedLine or AddLine
  OperationsLine(operations.new + #operations.replaced, "operation", ReplacedDetail(operations.replaced))
  if isAdd then
    -- (the player-wins rules write only these TSM settings; the gathering order only while it is still TSM's own; a
    -- source's format only comes with a new source, counted there)
    lines[#lines + 1] = BlocksOffLine(changes, shared)
    if changes.destroyFilter then
      lines[#lines + 1] = "- " .. DESTROY_FILTER .. shared
    end

    AddLine(changes.gathering and 1 or 0, "setting", "gathering order")
  elseif short then
    -- (named: the shared settings, then the gathering order on a line of its own, since TSM keeps it per profile)
    local settingNames = M.SettingNames(changes)
    SharedLine(#settingNames, "setting", #settingNames > 0 and Names(settingNames) or nil)
    AddLine(changes.gathering and 1 or 0, "setting", "gathering order")
  else
    -- (the gathering order and the source formats each count as one setting)
    AddLine(#changes.settings.changed + (changes.gathering and 1 or 0) + (changes.formats > 0 and 1 or 0), "setting")
  end

  -- (short: the closing sentence comes back apart, the box's own paragraph under the list; else it ends the list)
  local closing = short and {} or lines
  AddClosingLines(lines, closing, isPreferred, plan, short, #changes.settings.changed > 0)
  if short then
    return table.concat(lines, "\n"), table.concat(closing, "\n")
  end

  return table.concat(lines, "\n")
end
