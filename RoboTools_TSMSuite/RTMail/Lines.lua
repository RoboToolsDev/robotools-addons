-- RT Mail, logic: the mail lines as a draft (the setup panel's row). The panel edits a copy of the rows; the copy is
-- compared with the saved rows and saved in one go at Set up. The saved rows are never edited through a draft.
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
      for _, pick in ipairs(row.picks or {}) do picks[#picks + 1] = { flag = pick.flag, group = pick.group } end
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
      if pick.flag ~= otherPick.flag or pick.group ~= otherPick.group then return false end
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

-- Whether saving a draft's rows would change anything
---@param rows table[]
---@return boolean
function M.TargetsChange(rows)
  return not M.SameTargets(M.DropNewSelfPicks(rows), Core.MailTargets.Rows())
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
