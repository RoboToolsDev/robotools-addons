--- RT Mail: the options page's help with the mail lines

local _, ns = ...
local Core, M = ns.Core, ns.RTMail

--- Copy every filled row, with one blank row after them
---@param rows table[]|nil the rows to copy (nil = the saved ones)
---@return table[]
function M.CopyTargets(rows)
  local copy = {}
  for _, row in ipairs(rows or Core.MailTargets.GetRows()) do
    if not Core.MailTargets.IsBlank(row) then
      local picks = {}
      for _, pick in ipairs(row.picks or {}) do
        picks[#picks + 1] = { role = pick.role, group = pick.group }
      end

      copy[#copy + 1] = { key = row.key, name = strtrim(row.name or ""), picks = picks }
    end
  end

  copy[#copy + 1] = { name = "", picks = {} }
  return copy
end

--- Copy the rows with one line taken out. slot is its place in the rows as given, before any blank line drops out
---@param rows table[]
---@param slot integer
---@return table[]
function M.CopyWithoutLine(rows, slot)
  local keptRows = {}

  for index, row in ipairs(rows) do
    if index ~= slot then
      keptRows[#keptRows + 1] = row
    end
  end

  return M.CopyTargets(keptRows)
end

--- How a line reads on the page

--- Check whether a line has the pick with this ID
local function HasPick(line, pickID)
  for _, pick in ipairs(line.picks or {}) do
    if Core.MailTargets.GetPickID(pick) == pickID then
      return true
    end
  end

  return false
end

--- Check whether another line already has a pick, since a group sits on one line only
---@param lines table[] the lines (saved or a draft)
---@param slot integer the line asking
---@param pick table the pick ({ group = path } or { role = job }; Core.MailTargets.BuildGroupPick)
---@return boolean
function M.IsPickOnOtherLine(lines, slot, pick)
  local wantedID = Core.MailTargets.GetPickID(pick)
  for index, line in ipairs(lines or {}) do
    if index ~= slot and HasPick(line, wantedID) then
      return true
    end
  end

  return false
end

--- List the labels of the picked groups TSM doesn't have
local function ListBadGroups(picks)
  local badGroups = {}

  -- No groups at all means TSM isn't there yet, so there's nothing to call bad
  local groupChoices = M.GetGroupChoices()
  if #groupChoices == 0 then
    return badGroups
  end

  -- By GetGroupKey, since a group TSM numbered after it was picked still mails
  local knownGroups = {}
  for _, choice in ipairs(groupChoices) do
    knownGroups[Core.MailTargets.GetGroupKey(choice.path)] = true
  end

  for _, pick in ipairs(picks) do
    -- A Suggest group's pick is never bad: it's saved by its job, and works before RoboTools' groups are built
    if
      pick.group
      and not Core.MailTargets.FindPickRole(pick)
      and not knownGroups[Core.MailTargets.GetGroupKey(pick.group)]
    then
      badGroups[#badGroups + 1] = Core.MailTargets.GetPickLabel(pick)
    end
  end

  return badGroups
end

--- Work out how each side of a line reads: "good", "bad", or nil when it's half filled in or TSM can't say
---@param line table|nil { name, picks }
---@return table
function M.GetLineState(line)
  local picks = line and line.picks or {}
  local state = { badGroups = ListBadGroups(picks) }

  local name = strtrim(line and line.name or "")
  local isOwn = nil -- nil when there's no name or TSM can't say
  if name ~= "" then
    isOwn = M.IsOwnCharacter(name)
  end

  if isOwn == false then
    state.characterWhy, state.character = "notSeen", "bad"
  end

  if #state.badGroups > 0 then
    state.picks = "bad"
  end

  if #picks > 0 and not state.picks and isOwn == true then
    state.picks, state.character = "good", "good"
  end

  return state
end
