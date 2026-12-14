-- RT Mail, logic: the mail lines as a draft (the setup panel's row). The panel edits a copy of the rows; the copy is
-- compared with the saved rows and saved in one go at Set up. The saved rows are never edited through a draft.
-- Also how a line reads (M.LineState: good, bad or neither, side by side) for the page and the panel alike.
-- Part of RTMail.lua (loads right after it).

local _, ns = ...
local Core, M = ns.Core, ns.RTMail

-- A copy of some rows: every filled row (its key, character and picks, each pick copied), then one blank row
---@param rows table[]|nil the rows to copy (nil = the saved ones)
---@return table[]
function M.CopyTargets(rows)
  local copy = {}
  for _, row in ipairs(rows or Core.MailTargets.Rows()) do
    if not Core.MailTargets.IsBlank(row) then
      local picks = {}
      for _, pick in ipairs(row.picks or {}) do picks[#picks + 1] = { role = pick.role, group = pick.group } end
      copy[#copy + 1] = { key = row.key, name = strtrim(row.name or ""), picks = picks }
    end
  end
  copy[#copy + 1] = { name = "", picks = {} }
  return copy
end

-- Whether two lists of rows say the same: the same characters with the same picks, in the same order (blank rows
-- and keys don't count)
---@param first table[]
---@param second table[]
---@return boolean
function M.SameTargets(first, second)
  local a, b = M.CopyTargets(first or {}), M.CopyTargets(second or {})
  if #a ~= #b then return false end
  for index, row in ipairs(a) do
    local other = b[index]
    if row.name ~= other.name or #row.picks ~= #other.picks then return false end
    for pickIndex, pick in ipairs(row.picks) do
      local otherPick = other.picks[pickIndex]
      if pick.role ~= otherPick.role or pick.group ~= otherPick.group then return false end
    end
  end
  return true
end

-- A draft's rows without a new pick of the character you're on (a mail can't go to yourself): that row's character is
-- left empty. A name already saved stays, on any character (the lines are shared by every character of the realm).
---@param rows table[]
---@return table[]
function M.DropNewSelfPicks(rows)
  local saved = {}
  for _, row in ipairs(Core.MailTargets.Rows()) do saved[strtrim(row.name or ""):lower()] = true end
  local copy = M.CopyTargets(rows)
  for _, row in ipairs(copy) do
    if M.IsCurrentCharacter(row.name) and not saved[row.name:lower()] then row.name = "" end
  end
  return M.CopyTargets(copy)
end

-- Saves a draft's rows as the mail targets (never a new pick of the character you're on): a row that came from a
-- saved one keeps its key (so its tab and held-back moves stay with it), a new one gets the next key
---@param rows table[]
function M.SetTargets(rows)
  M.db.profile.targets = M.DropNewSelfPicks(rows)
  M.NormalizeTargets()
end

-- A copy of some rows with one line taken out (the line's minus); the others keep their keys and order. The line goes
-- by its place in the rows as given, before any line left blank above it drops out (so it's never its neighbor).
---@param rows table[]
---@param slot integer
---@return table[]
function M.WithoutLine(rows, slot)
  local kept = {}
  for index, row in ipairs(rows) do
    if index ~= slot then kept[#kept + 1] = row end
  end
  return M.CopyTargets(kept)
end

-- Whether saving a draft's rows would change anything
---@param rows table[]
---@return boolean
function M.TargetsChange(rows)
  return not M.SameTargets(M.DropNewSelfPicks(rows), Core.MailTargets.Rows())
end

-- ============================================================================
-- How a line reads on the page and on the setup panel: each side good, bad or neither
-- ============================================================================

-- Whether another line than this one already has this pick (a group sits on one line only, the Suggest's groups
-- too). Matched as the scan matches it (Core.MailTargets.PickId: numbers aside, a Suggest group by its job).
---@param lines table[] the lines (saved or a draft)
---@param slot integer the line asking
---@param pick table the pick ({ group = path } or { role = job }; Core.MailTargets.PickOfGroup)
---@return boolean
function M.PickOnOtherLine(lines, slot, pick)
  local wanted = Core.MailTargets.PickId(pick)
  for index, line in ipairs(lines or {}) do
    if index ~= slot then
      for _, other in ipairs(line.picks or {}) do
        if Core.MailTargets.PickId(other) == wanted then return true end
      end
    end
  end
  return false
end

-- What a line says, side by side. { picks = state, character = state, badGroups = { "Name", ... }, characterWhy }
-- with state "good" (the whole line will mail: every group it picks exists and TSM has seen its character on this
-- account), "bad" (that side is wrong) or nil (neither yet: half filled in, or TSM can't say). Each group is checked
-- on its own: only the ones TSM doesn't have (renamed or deleted since) are bad. characterWhy = "yourself" (a new
-- pick of the character you're on) or "notSeen" (TSM hasn't seen it on this account). isSaved = the name is already
-- on a saved line (the lines are shared by every character of the realm, so that one is fine on any of them).
---@param line table|nil { name, picks }
---@param isSaved boolean|nil
---@return table
function M.LineState(line, isSaved)
  local state, picks = { badGroups = {} }, line and line.picks or {}
  local paths = M.GroupChoices()
  if #paths > 0 then -- (no groups at all = TSM isn't there yet: nothing to call bad)
    local known = {} -- (by Core.MailTargets.GroupKey: a group TSM numbered since it was picked still mails)
    for _, choice in ipairs(paths) do known[Core.MailTargets.GroupKey(choice.path)] = true end
    for _, pick in ipairs(picks) do
      -- (a Suggest group's pick is never bad: it's saved by its job and works before RoboTools' groups are built)
      if pick.group and not Core.MailTargets.PickRole(pick) and not known[Core.MailTargets.GroupKey(pick.group)] then
        state.badGroups[#state.badGroups + 1] = Core.MailTargets.PickLabel(pick)
      end
    end
  end
  local name = strtrim(line and line.name or "")
  local own = nil -- (true / false, or nil when TSM can't say or there's no name)
  if name ~= "" then own = M.IsOwnCharacter(name) end
  if M.IsCurrentCharacter(name) and not isSaved then
    state.characterWhy = "yourself"
  elseif own == false then
    state.characterWhy = "notSeen"
  end
  if #state.badGroups > 0 then state.picks = "bad" end
  if state.characterWhy then state.character = "bad" end
  if #picks > 0 and not state.picks and own == true and not state.characterWhy then
    state.picks, state.character = "good", "good"
  end
  return state
end

-- One line of chat for what the mail lines are: "Bankalt gets Auction, Potions; Dealt gets Disenchant"
---@param rows table[]|nil (nil = the saved ones)
---@return string
function M.TargetsText(rows)
  local lines = {}
  for _, row in ipairs(M.CopyTargets(rows)) do
    if not Core.MailTargets.IsBlank(row) then
      local picks = {}
      for _, pick in ipairs(row.picks) do picks[#picks + 1] = Core.MailTargets.PickLabel(pick) end
      local gets = #picks > 0 and table.concat(picks, ", ") or "nothing picked yet"
      lines[#lines + 1] = row.name ~= "" and (row.name .. " gets " .. gets) or (gets .. " (no character yet)")
    end
  end
  if #lines == 0 then return "nobody gets mail" end
  return table.concat(lines, "; ")
end
