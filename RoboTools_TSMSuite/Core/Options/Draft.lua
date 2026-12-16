-- RoboToolsCore, front end: options pages, part of Options.lua: the row draft. While one is open (the guided setup),
-- a page's check boxes, sliders and drafted dropdowns show and change a draft instead of the saved setting; nothing
-- is saved until the draft is replayed (Set up), and dropping it changes nothing (Cancel). A row whose page keeps its
-- own draft (the Suite's module boxes) sets row.ownDraft and is left alone.
--
-- Every setter a drafted row has must be safe to call again later with the drafted value, after other rows' setters
-- have run (tech-debt.md: replay-safe setters).

local _, ns = ...
local Core = ns.Core
local Options = Core.Options

-- nil while no draft is open; else { entries = { [row] = entry }, order = { row, ... } }, each entry
-- { value, original, setter, after, label } (original = the saved value when the row was first changed)
local draft

-- Opens a new, empty draft (one at a time: an open one is dropped first)
function Options.OpenDraft()
  draft = { entries = {}, order = {} }
end

-- Whether a draft is open
---@return boolean
function Options.IsDrafting()
  return draft ~= nil
end

-- Whether this row's changes go into the draft now (a draft is open and the row doesn't keep its own)
---@param row table the row (what Page:Add was given)
---@return boolean
function Options.DraftsRow(row)
  return draft ~= nil and not (row and row.ownDraft)
end

-- What the row shows: its drafted value once it was changed in the draft, else what getter() says is saved
---@param row table
---@param getter fun(): any
---@return any
function Options.DraftValue(row, getter)
  local entry = draft and draft.entries[row]
  if entry and Options.DraftsRow(row) then return entry.value end
  return getter()
end

-- Puts a value in the draft for this row (the first change keeps what was saved, to tell a real change from one
-- taken back). setter(value) and after() are what the row would have run: they run at the replay.
---@param row table
---@param value any
---@param getter fun(): any
---@param setter fun(value: any)
---@param after (fun())|nil
---@param label string|nil the row's label, for the error log
function Options.SetDraftValue(row, value, getter, setter, after, label)
  if not draft then return end
  local entry = draft.entries[row]
  if not entry then
    entry = { original = getter(), setter = setter, after = after, label = label }
    draft.entries[row] = entry
    draft.order[#draft.order + 1] = row
  end
  entry.value = value
end

-- How many drafted rows hold something else than what is saved
---@return number
function Options.DraftChanges()
  local count = 0
  for _, row in ipairs(draft and draft.order or {}) do
    local entry = draft.entries[row]
    if not Core.Same(entry.value, entry.original) then count = count + 1 end
  end
  return count
end

-- Saves every changed row's drafted value with its own setter, in the order they were first changed, each on its own
-- (one that fails leaves the others saved), then runs its after(). The draft stays open (closing it is the caller's).
-- Returns how many were saved.
---@return number saved
function Options.ReplayDraft()
  local saved = 0
  for _, row in ipairs(draft and draft.order or {}) do
    local entry = draft.entries[row]
    if not Core.Same(entry.value, entry.original) then
      local context = "saving " .. tostring(entry.label or "a setting") .. " from the setup"
      Core.SafeCall(nil, context, entry.setter, entry.value)
      if entry.after then Core.SafeCall(nil, context, entry.after) end
      saved = saved + 1
    end
  end
  return saved
end

-- Closes the draft without saving anything
function Options.DropDraft()
  draft = nil
end
