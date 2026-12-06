-- RT Setup: "Add item groups to TSM" (RTSetup.lua is the module; this is part of it). An opt-in step that makes the
-- catalog's groups in the player's TSM (Core.Catalog: 7 top-level groups, each with its subgroups) and puts the
-- items they own in them. The groups sit under Base Group, so they inherit its Auctioning operation: posting is
-- unchanged (it's still gated by the RT flags). Items already in a group the player made are never moved, and
-- DNS is never touched. Asks first (the page's popup), backs up first (the same backup Apply and Restore use,
-- so Restore undoes it), then the caller reloads.
-- Running it again is the update: it moves only items still in Base Group, or in a catalog group whose rule has
-- changed since. Which baseline it last added is remembered in global.catalogApplied.

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local TSM, Catalog = Core.TSM, Core.Catalog

-- What adding the item groups would do to the active TSM profile, without doing it:
-- { moves = { { key = the item's key in TSM's items table, path = its catalog group }, ... },
--   newGroups = catalog groups TSM doesn't have yet, existingGroups = ones it has (used as they are),
--   known = how many owned items the catalog has a place for, toMove = how many of them move,
--   inPlace = already in their catalog group, kept = in a group of the player's, left alone }
-- or false + why (TSM's saved data isn't as expected)
---@return table|false plan, string|nil why
function M.CatalogPlan()
  local ok, why = M.Check()
  if not ok then return false, why end
  local groups, whyGroups = TSM.ProfileTable("groups")
  if not groups then return false, whyGroups end
  local items, whyItems = TSM.ProfileTable("groupItems")
  if not items then return false, whyItems end
  local plan = { moves = {}, newGroups = 0, existingGroups = 0, known = 0, toMove = 0, inPlace = 0, kept = 0 }
  for _, path in ipairs(Catalog.Paths()) do
    if type(groups[path]) == "table" then
      plan.existingGroups = plan.existingGroups + 1
    else
      plan.newGroups = plan.newGroups + 1
    end
  end
  for itemString in pairs(TSM.OwnedItems()) do
    local path = Catalog.Path(itemString)
    if path then
      plan.known = plan.known + 1
      local key = TSM.StoredItemKey(itemString, items)
      local current = key and items[key] or nil
      if current == path then
        plan.inPlace = plan.inPlace + 1
      elseif current == nil or current == "" or Catalog.Has(current) then
        -- (in no group, or in a catalog group the rules now put elsewhere)
        plan.moves[#plan.moves + 1] = { key = key or TSM.NewItemKey(itemString), path = path }
        plan.toMove = plan.toMove + 1
      else
        plan.kept = plan.kept + 1
      end
    end
  end
  return plan
end

-- Whether adding the item groups would change anything now (false too when TSM's data isn't as expected)
---@return boolean
function M.CatalogHasChanges()
  local plan = M.CatalogPlan()
  return plan and (plan.newGroups > 0 or plan.toMove > 0) or false
end

-- Backs up the TSM setup, makes the catalog's groups, and moves the owned items in. The caller reloads the UI.
-- true + the plan, or false + why. Nothing is written unless the check passes.
---@return table|boolean result, string|nil why
function M.AddCatalogGroups()
  local ok, whyCheck = M.Check()
  if not ok then return false, whyCheck end
  -- (waiting group moves are cancelled first, so the plan below sees TSM's groups as they are)
  if TSM.WaitingCount() > 0 then TSM.CancelWaiting() end
  local plan, why = M.CatalogPlan()
  if not plan then return false, why end
  M.Save(true)
  for _, path in ipairs(Catalog.Paths()) do
    local made, whyNot = TSM.CreateGroup(path)
    if not made then return false, whyNot end
  end
  local sorted = {}
  for _, move in ipairs(plan.moves) do sorted[move.key] = move.path end
  local written, whyWrite = TSM.WriteGroupData(nil, "groupItems", sorted, true)
  if not written then return false, whyWrite end
  M.db.global.catalogApplied = { version = Catalog.VERSION, at = time and time() or 0 }
  M.db.global.report = { what = "applied", label = ("the item groups (%d items sorted)"):format(plan.toMove),
    skipped = {} }
  return plan
end

-- The catalog baseline last added to TSM (a date), or nil when it never was
---@return string|nil
function M.CatalogAppliedVersion()
  local applied = M.db.global.catalogApplied
  return type(applied) == "table" and applied.version or nil
end
