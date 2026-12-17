-- RT Mail, logic: the mail lines' helpers for the page: a copy of the rows (M.CopyTargets, M.WithoutLine) and how a
-- line reads (M.LineState: good, bad or neither, side by side).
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

-- ============================================================================
-- How a line reads on the page: each side good, bad or neither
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
