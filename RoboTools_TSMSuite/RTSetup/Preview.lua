-- RT Setup: what an Apply would change, in words (RTSetup.lua is the module; this is part of its UI, split off
-- Options.lua by job). The counts come from Compare.lua's M.Preview; this file only says them: the Suite
-- page's preview and its Start fresh tip, and the setup's short box (Panel.lua). Loads before Options.lua,
-- which takes M.Plural from here. Keep the player-facing text short.

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local Options, UI = Core.Options, Core.UI

-- Color codes for the text (close each with "|r"): gold = the word to notice, dim = less important, good = nothing
-- left to do, error = a problem. Read as each line is written, so a theme switched in TSM shows
local function Gold() return Options.Code("key") end
local function Dim() return Options.Code("dim") end
local function ErrorRed() return Options.Code("bad") end
local function Good() return Options.Code("good") end
local MAX_NAMES = 3 -- replaced names shown inline before "+N more"

-- "1 group" / "3 groups" (many = the plural when it isn't just the word + s)
local function Plural(count, one, many)
  return ("%d %s"):format(count, count == 1 and one or (many or one .. "s"))
end
M.Plural = Plural -- (Options.lua's asks say counts the same way)

-- The first MAX_NAMES names, then "+N more"
local function Names(names)
  local shown = {}
  for index = 1, math.min(#names, MAX_NAMES) do shown[index] = names[index] end
  local text = table.concat(shown, ", ")
  if #names > MAX_NAMES then text = text .. (" +%d more"):format(#names - MAX_NAMES) end
  return text
end

-- The preview when it has no counts to give (nil when it has): nothing to change, or a brand-new TSM, which has
-- nothing of the player's to replace (just what it does)
local function PlainPreview(changes, isPreferred, isAdd)
  if changes.total == 0 then
    -- (Start fresh's settings sit in a profile of their own: with the account on another one, Apply is grey
    -- because that profile is already full, not because nothing's wrong, so say where to switch to it)
    if isPreferred and not isAdd and (M.AccountProfile() or M.Profile()) ~= M.PREFERRED_PROFILE then
      return Good() .. ("Already applied: the \"%s\" profile has them. To use it, pick it in " ..
        "\"Every character uses\".|r"):format(M.PREFERRED_PROFILE)
    end
    return Good() .. "Already applied. Nothing to change.|r"
  end
  if isPreferred and M.IsCleanTSM() then
    if isAdd then
      return ("This adds RoboTools' recommended custom sources, groups and operations to your TSM profile \"%s\".")
        :format(tostring(M.Profile()))
    end
    return "This sets up TSM with RoboTools' recommended custom sources, groups, operations and settings."
  end
end

-- The preview's last lines, after the counts: what stays and where it goes (the profile move, Add's "nothing of
-- yours goes or moves"), and on the setup's box (short) where to restore
local function AddClosingLines(lines, isPreferred, isAdd, short)
  if isAdd then
    -- (Add deletes and moves nothing of the player's: said on both pages, so the default choice reads as safe)
    lines[#lines + 1] = Dim() .. "Your groups, items, operations and settings stay. No character changes profile." ..
      (short and " Restore anytime in RoboTools settings." or "") .. "|r"
  elseif short then
    if M.AccountProfile() ~= M.PREFERRED_PROFILE then
      lines[#lines + 1] = ("- Every character moves to the \"%s\" profile"):format(M.PREFERRED_PROFILE)
    end
    lines[#lines + 1] = Dim() .. "Restore anytime in RoboTools settings.|r"
  elseif isPreferred then
    -- (its groups and operations go into a TSM profile of their own; the player's stays as it is)
    lines[#lines + 1] = Dim() .. ("The groups and operations go into a TSM profile of their own, \"%s\", and " ..
      "every character moves to it. Your old profile keeps its groups. Your other sources stay."):format(
      M.PREFERRED_PROFILE) .. "|r"
  else
    lines[#lines + 1] = Dim() .. "Your other sources, groups and operations stay.|r"
  end
end

-- What applying a setup changes, as a short list: the Preferred settings (no snapshot given) or an imported
-- one. short (the setup's box): each line names what it changes, the ones every profile shares say so,
-- the profile move is one line (left out when every character is on that profile already), and the restore line
-- comes last. mode = M.MODE_ADD for the Preferred settings' Add to my profile (what it adds, and that nothing of
-- the player's goes or moves), else Start fresh.
function M.PreviewText(snapshot, short, mode)
  local setup = M.UpgradeSnapshot(snapshot or M.Preferred())
  if not setup then return ErrorRed() .. "This setup can't be read by this version.|r" end
  local ok, why = M.Check()
  if not ok then return ErrorRed() .. why .. "|r" end
  local isPreferred = snapshot == nil
  local isAdd = isPreferred and mode == M.MODE_ADD
  mode = isAdd and M.MODE_ADD or nil
  local changes = M.Preview(setup, M.TargetProfile(snapshot, mode), mode)
  local plainAnswer = PlainPreview(changes, isPreferred, isAdd)
  if plainAnswer then return plainAnswer end
  local lines = { Gold() .. (isAdd and ("Will add to your TSM profile \"%s\":"):format(tostring(M.Profile()))
    or "Will change:") .. "|r" }
  -- "- 3 groups (detail)", left out when the count is 0
  local function AddLine(count, what, detail)
    if count == 0 then return end
    lines[#lines + 1] = "- " .. Plural(count, what) .. (detail and (Dim() .. " (" .. detail .. ")|r") or "")
  end
  -- "2 replace yours: a, b" for a list of replaced names (nil when there are none)
  local function ReplacedDetail(replaced)
    if #replaced == 0 then return nil end
    return ("%d replace%s yours: %s"):format(#replaced, #replaced == 1 and "s" or "", Names(replaced))
  end
  local sources, groups, items, operations = changes.sources, changes.groups, changes.items, changes.operations
  -- (short: custom sources and TSM settings are one set for every profile, so their lines say so)
  local shared = short and " for every profile" or ""
  local function SharedLine(count, one, detail)
    if count == 0 then return end
    lines[#lines + 1] = "- " .. Plural(count, one) .. shared .. (detail and (Dim() .. " (" .. detail .. ")|r") or "")
  end
  SharedLine(sources.new + sources.updated + #sources.replaced, "custom source", ReplacedDetail(sources.replaced))
  -- (RoboTools' old sources that nothing reads go; a same-named one of the player's stays, and TSM reads it)
  if #sources.removed > 0 then
    lines[#lines + 1] = "- " .. Plural(#sources.removed, "old RoboTools custom source") .. " taken out" .. shared ..
      Dim() .. " (nothing uses " .. (#sources.removed == 1 and "it" or "them") .. ": " .. Names(sources.removed)
      .. ")|r"
  end
  if #sources.kept > 0 then
    lines[#lines + 1] = "- " .. Plural(#sources.kept, "custom source") .. " of yours kept" .. Dim() ..
      " (same name as ours, TSM reads yours: " .. Names(sources.kept) .. ")|r"
  end
  if isAdd then
    -- (RoboTools' own groups: the ones made, those made beside a group of the player's with the same name, the
    -- player's empty ones taken for a job, and the kept items that move into them)
    local shape = changes.shape
    local renamed = {}
    for _, path in ipairs(shape.renamed) do renamed[#renamed + 1] = Core.FileSystem.Name(path) end
    AddLine(groups.new + shape.made, "new group",
      #renamed > 0 and ("%d beside yours as \"%s\": %s"):format(#renamed, UI.RT_TAG, Names(renamed)) or nil)
    AddLine(shape.taken, "group", "yours, empty with our name: used for ours")
    AddLine(groups.changed, "group", "Base Group gets our Auctioning: yours is TSM's stock one")
    if changes.doNotSell > 0 then
      lines[#lines + 1] = "- " .. Plural(changes.doNotSell, "group") .. " of yours stay Do Not Sell" .. Dim() ..
        " (they have no operations, so Base Group's new one won't reach them)|r"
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
    -- (Add writes no TSM setting; the gathering order only while it is still TSM's own, on a line of its own; a
    -- source's format only comes with a new source, counted there)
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
  AddClosingLines(lines, isPreferred, isAdd, short)
  return table.concat(lines, "\n")
end

