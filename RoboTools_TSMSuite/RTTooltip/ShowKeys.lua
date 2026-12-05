-- RT Tooltip: the "Show" section of its options page: when the block shows, and which key prices the whole
-- stack. Each is the core's key choice row (Options.KeyChoiceRow: the dropdown, the Custom key line and the
-- same-key note); this file only says which choices each offers and where it saves. Every pick saves right away,
-- through the editor's working copy (Options.lua).

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Options = Core.Options

local FIRST_ROW_GAP = 8 -- the "Show" header to its dropdown
local STACK_ROW_GAP = 14 -- the Show row to the Stack total row
local CATEGORY_ROW_GAP = 4 -- the Stack total row to the Category checkbox (CheckRow's own gap)

-- Builds the section's two rows under `anchor` (the "Show" header). draftOf() gives the editor's working copy
-- (nil until the page opens), changed() saves it. Returns refresh(): redraws both rows from the working copy,
-- and the section's height, for the page to place what comes after it.
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@param draftOf fun(): table|nil
---@param changed fun()
---@return fun() refresh
---@return number height
function M.CreateShowSection(page, anchor, draftOf, changed)
  -- One row for a saved setting (field = "show" or "stackKey")
  local function KeyRow(rowAnchor, gap, field, opts)
    opts.offers, opts.gap = M.KEY_OFFERS, gap
    opts.get = function()
      local draft = draftOf()
      return draft and draft[field] or M.db.global[field]
    end
    opts.set = function(choice)
      local draft = draftOf()
      if draft then draft[field] = choice end
      changed()
    end
    return Options.KeyChoiceRow(page, rowAnchor, opts)
  end

  local showRow = KeyRow(anchor, FIRST_ROW_GAP, "show", { action = M.SHOW_ACTION, usedAs = M.SHOW_LABEL,
    context = "picking when the tooltip shows" })
  local stackRow = KeyRow(showRow, STACK_ROW_GAP, "stackKey", { action = M.STACK_ACTION, usedAs = M.STACK_LABEL,
    context = "picking the stack total key", label = "Stack total key",
    tip = "Gold lines price the whole stack (their label ends in \" x20\") while this key is held. Shift " ..
      "unless you change it. Always: every stack shows its total, and a single item's price is never shown." })
  M.showRow, M.stackRow = showRow, stackRow
  M.showDropdown, M.PickShow = showRow.dropdown, showRow.Pick
  M.stackDropdown, M.PickStack = stackRow.dropdown, stackRow.Pick

  -- The Category line's checkbox (the working copy holds it like the two keys above)
  local function CategoryOn()
    local draft = draftOf()
    if draft then return draft.showCategory ~= false end
    return M.CategoryShown()
  end
  local categoryRow = page:CheckRow(stackRow, "Show the item's RT group", CategoryOn, function(on)
    local draft = draftOf()
    if draft then draft.showCategory = on end
    changed()
  end, function() end, "Adds an RT Group line (like Consumables > Potions) to the tooltip: where RoboTools files " ..
    "the item, whatever TSM group it is in. The TSM Group line above it is the item's TSM group.",
    "global.showCategory (nothing saved = on)")
  M.categoryRow = categoryRow

  local height = FIRST_ROW_GAP + Options.KeyRowHeight(false) + STACK_ROW_GAP + Options.KeyRowHeight(true)
    + Options.CHECKBOX_ROW + CATEGORY_ROW_GAP
  return function()
    showRow.Refresh()
    stackRow.Refresh()
    categoryRow.check:SetChecked(CategoryOn())
  end, height
end
