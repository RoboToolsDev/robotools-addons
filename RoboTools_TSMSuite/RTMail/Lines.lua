--[[
  RT Mail: the options page's help with the mail lines: a copy of them to edit, one taken out, and whether each side of
  a line reads as good, bad or neither.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTMail

--- Copy every filled row, its picks too, with one blank row after them
---@param rows table[]|nil the rows to copy (nil = the saved ones)
---@return table[]
function M.CopyTargets(rows)
  local copy = {}
  for _, row in ipairs(rows or Core.MailTargets.Rows()) do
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

--[[
  Copy the rows with one line taken out (its minus). The others keep their keys and order.
  slot is its place in the rows as given, so it's found before a blank line above it drops out of the copy.
]]
---@param rows table[]
---@param slot integer
---@return table[]
function M.WithoutLine(rows, slot)
  local kept = {}

  for index, row in ipairs(rows) do
    if index ~= slot then
      kept[#kept + 1] = row
    end
  end

  return M.CopyTargets(kept)
end

--- How a line reads on the page: each side good, bad or neither

--[[
  Check whether another line already has a pick, since a group sits on one line only, the Suggest's groups too.
  Compared by Core.MailTargets.PickId: a group by its path without the numbers, upper or lower case alike, and a Suggest
  group by its job.
]]
---@param lines table[] the lines (saved or a draft)
---@param slot integer the line asking
---@param pick table the pick ({ group = path } or { role = job }; Core.MailTargets.PickOfGroup)
---@return boolean
function M.PickOnOtherLine(lines, slot, pick)
  local wanted = Core.MailTargets.PickId(pick)
  for index, line in ipairs(lines or {}) do
    if index ~= slot then
      for _, other in ipairs(line.picks or {}) do
        if Core.MailTargets.PickId(other) == wanted then
          return true
        end
      end
    end
  end

  return false
end

--[[
  Work out how a line reads, both sides: { picks, character, badGroups = { name, ... }, characterWhy }
  picks and character are each "good", "bad" or nil. Good is for the whole line at once: it will mail. Bad is for that
  side alone. nil is neither: the line is empty or half filled in, the other side is bad, or TSM can't say.
  badGroups: the groups TSM doesn't have, renamed or deleted since they were picked.
  characterWhy: "notSeen" when it isn't one of the player's, as far as TSM and the linked accounts know.
  The character you're on is never bad. Every character on the realm and faction shares the lines, so its line is fine
  on the others, and the pick list never offers it.
]]
---@param line table|nil { name, picks }
---@return table
function M.LineState(line)
  local state, picks = { badGroups = {} }, line and line.picks or {}

  -- No groups at all means TSM isn't there yet, so there's nothing to call bad
  local paths = M.GroupChoices()
  if #paths > 0 then
    -- By GroupKey, since a group TSM numbered after it was picked still mails
    local known = {}
    for _, choice in ipairs(paths) do
      known[Core.MailTargets.GroupKey(choice.path)] = true
    end

    for _, pick in ipairs(picks) do
      -- A Suggest group's pick is never bad: it's saved by its job, and works before RoboTools' groups are built
      if pick.group and not Core.MailTargets.PickRole(pick) and not known[Core.MailTargets.GroupKey(pick.group)] then
        state.badGroups[#state.badGroups + 1] = Core.MailTargets.PickLabel(pick)
      end
    end
  end

  local name = strtrim(line and line.name or "")
  local own = nil -- true or false, or nil when there's no name or TSM can't say
  if name ~= "" then
    own = M.IsOwnCharacter(name)
  end

  if own == false then
    state.characterWhy = "notSeen"
  end

  if #state.badGroups > 0 then
    state.picks = "bad"
  end

  if state.characterWhy then
    state.character = "bad"
  end

  if #picks > 0 and not state.picks and own == true and not state.characterWhy then
    state.picks, state.character = "good", "good"
  end

  return state
end
