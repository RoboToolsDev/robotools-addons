-- RT Bags: the order of the boxes and their folds (RTBags.lua is the module; this is part of it, logic only). One
-- order everywhere:
-- every TSM group's box (Equipment, Quest and Keys included) sits where TSM's numbered
-- order puts it, so a drag in the Group Picker, on the RT Bags page or in /tsm moves it in the bags too. The boxes
-- that are no TSM group (Suggest, Other, Junk, Full Inventory, and Equipment / Quest / Keys before their groups are
-- built) can be dragged too: each is saved as "right after the box above it" (global.boxOrder, the whole order as the
-- page last saved it), so it rides along when the groups move. Nothing saved = the default order.
-- Keys: a group's box is "box:<its plain name, lowercase>", a built-in one its section key ("gear", "quest", "keys",
-- "dns", "junk"), Suggest "actions", Full Inventory "all". Plain names, so numbering a group never loses its place.

local _, ns = ...
local Core, M = ns.Core, ns.RTBags

-- Where the boxes go when nothing is saved: today's order. GROUPS stands for "after the last group box that isn't
-- Keys", so Junk and Full Inventory sit right above Keys, below the player's groups.
local GROUPS = "*groups*"
local DEFAULT_ORDER = { "gear", "actions", "dns", "quest", GROUPS, "junk", "all", "keys" }
-- The built-in boxes: each floats (sits where the player put it) until a top-level TSM group has its job
local IS_BUILT_IN = {}
for _, key in ipairs(DEFAULT_ORDER) do
  if key ~= GROUPS then
    IS_BUILT_IN[key] = true
  end
end

local SUGGEST_BOX, SUGGEST_ROW = "actions", "suggest" -- the Suggest box's key, and its checkbox's row

--- A built-in box's checkbox row (M.IsRowShown, M.SectionTip...): its own key, except the Suggest box's
function M.RowKeyOf(boxKey)
  return boxKey == SUGGEST_BOX and SUGGEST_ROW or boxKey
end

-- Whether a box in the bags is one of RoboTools' default groups, for the "(RT)" tag on its heading: a built-in box
-- (its group built or not yet, like a view row in a group tree), or the box of a top-level group the core calls a
-- default (Core.DNSGroup.IsDefault). A box of the player's own groups isn't, wherever it sits.
---@param boxKey string
---@return boolean
function M.IsDefaultBox(boxKey)
  if IS_BUILT_IN[boxKey] then
    return true
  end

  for _, top in ipairs(M.TopBoxKeys()) do
    if top.key == boxKey or M.BoxKey(top.path) == boxKey then
      return Core.DNSGroup.IsDefault(top.path)
    end
  end

  return false
end

--- The order the page last saved (a list of keys), or nil
local function SavedOrder()
  local saved = M.db and M.db.global
  local order = saved and saved.boxOrder
  return type(order) == "table" and #order > 0 and order or nil
end

local function IndexOf(list, key)
  for index, entry in ipairs(list) do
    if entry == key then
      return index
    end
  end
end

-- The boxes in order. groupKeys = the TSM groups' boxes in TSM's order (they keep that order among themselves). Every
-- built-in box that isn't one of them floats: it goes right after the box it follows in the saved order (or the
-- default), skipping any that aren't there. Returns the full list of keys.
---@param groupKeys string[]
---@return string[]
function M.OrderBoxes(groupKeys)
  local result, isGroup, placed = {}, {}, {}
  for _, key in ipairs(groupKeys) do
    result[#result + 1], isGroup[key], placed[key] = key, true, true
  end

  local function InsertAfter(anchor, key)
    local after = anchor and IndexOf(result, anchor) or 0
    table.insert(result, after + 1, key)
    placed[key] = true
  end

  local function LastGroupBox()
    for index = #result, 1, -1 do
      if isGroup[result[index]] and result[index] ~= "keys" then
        return result[index]
      end
    end
  end

  --- Puts key right after the nearest box above it in `list` that is already placed
  local function Place(key, list)
    local position = IndexOf(list, key)
    for above = (position or 1) - 1, 1, -1 do
      local entry = list[above]
      if entry == GROUPS then
        local last = LastGroupBox()
        if last then
          return InsertAfter(last, key)
        end
      elseif placed[entry] then
        return InsertAfter(entry, key)
      end
    end

    InsertAfter(nil, key)
  end

  -- (the saved order first; a built-in box it doesn't name takes its default place)
  for _, list in ipairs({ SavedOrder() or DEFAULT_ORDER, DEFAULT_ORDER }) do
    for _, key in ipairs(list) do
      if IS_BUILT_IN[key] and not placed[key] then
        Place(key, list)
      end
    end
  end

  return result
end

-- Every box the RT Bags page lists, in order, shown or not: { key, label, path (a group's), group = true for a
-- top-level TSM group's box }. Reads TSM's groups again first.
---@return table[]
function M.PageBoxes()
  local labelOfBox = {}
  for _, row in ipairs(M.GroupRows()) do
    labelOfBox[M.BoxKey(row.path)] = row.label
  end -- (reads the tree again)

  local groupKeys, pathOf = {}, {}
  for _, top in ipairs(M.TopBoxKeys()) do
    groupKeys[#groupKeys + 1], pathOf[top.key] = top.key, top.path
  end

  local boxes = {}
  for _, key in ipairs(M.OrderBoxes(groupKeys)) do
    local box = { key = key, path = pathOf[key], group = pathOf[key] ~= nil }
    if key == "all" then
      box.label = M.AllItemsLabel()
    else -- (one of the player's own groups: its name; a built-in box: its row's name)
      box.label = labelOfBox[key] or M.RowName(M.RowKeyOf(key))
    end

    boxes[#boxes + 1] = box
  end

  return boxes
end

-- Moves a box on the RT Bags page next to another (below = right after it). A TSM group's box moves the group in TSM
-- too (its number, Core.Order.Move: waiting for Sync, like any group move); the order the page shows is
-- saved, so the boxes that aren't groups stay where they were dropped. Says why in chat when it can't. Returns whether
-- anything changed.
---@param key string
---@param beside string
---@param below boolean|nil
---@return boolean
function M.PlaceBox(key, beside, below)
  if key == beside then
    return false
  end

  local boxes = M.PageBoxes()
  local order, boxOf = {}, {}
  for _, box in ipairs(boxes) do
    boxOf[box.key] = box
    if box.key ~= key then
      order[#order + 1] = box.key
    end
  end

  local target = IndexOf(order, beside)
  if not (boxOf[key] and target) then
    return false
  end

  if below then
    target = target + 1
  end

  table.insert(order, target, key)
  local unchanged = true
  for index, box in ipairs(boxes) do
    if order[index] ~= box.key then
      unchanged = false
    end
  end

  if unchanged then
    return false
  end

  local moved = boxOf[key]
  if moved.group then -- (its place among the groups: right above the next group box, else right below the last one)
    local besidePath, groupBelow
    for index = target + 1, #order do
      if boxOf[order[index]].group then
        besidePath = boxOf[order[index]].path
        break
      end
    end

    if not besidePath then
      for index = target - 1, 1, -1 do
        if boxOf[order[index]].group then
          besidePath, groupBelow = boxOf[order[index]].path, true
          break
        end
      end
    end

    if besidePath then
      local _, why = Core.Order.Move(moved.path, besidePath, groupBelow)
      if why then
        M:Print(why)
        return false
      end
    end
  end

  M.db.global.boxOrder = order
  if not M.GroupsChanged() then
    M.Rebuild()
  end

  return true
end

--- The top-level box a group is, or nil for a subgroup (TSM's groups as they were last read)
local function TopBoxKey(path)
  for _, top in ipairs(M.TopBoxKeys()) do
    if top.path == path then
      return top.key
    end
  end
end

-- Moves a group next to one beside it (same parent; below = right after it), as the RT Bags page's tree drags it: a
-- top-level group is its box (M.PlaceBox, so the boxes that are no group stay where they were), a subgroup moves
-- among its neighbors in TSM (its number, Core.Order.Move). Either waits for Sync like any group move.
-- Says why in chat when it can't. Returns whether anything changed.
---@param path string
---@param beside string
---@param below boolean|nil
---@return boolean
function M.PlaceGroup(path, beside, below)
  M.GroupsChanged()
  local key, besideKey = TopBoxKey(path), TopBoxKey(beside)
  if key and besideKey then
    return M.PlaceBox(key, besideKey, below)
  end

  local queued, why = Core.Order.Move(path, beside, below)
  if why then
    M:Print(why)
  end

  if not (queued and queued > 0) then
    return false
  end

  if not M.GroupsChanged() then
    M.Rebuild()
  end

  return true
end

-- Whether a group can go next to `beside` (the tree draws the line only where it can)
---@param path string
---@param beside string
---@param below boolean|nil
---@return boolean
function M.CanPlaceGroup(path, beside, below)
  if TopBoxKey(path) and TopBoxKey(beside) then
    return true
  end
  return Core.Order.CanMove(path, beside, below) and true or false
end

-- The boxes that have no TSM group behind them (RoboTools' own groups not built yet, or one of them deleted), offered
-- through the core (UI.SetViewRows) as views among a group tree's top-level groups (RT Group Picker's), in the bags'
-- order, with the same names and the same switch as their checkbox on the RT Bags page, so the
-- Picker, the page and the bags always list the same things. A view dragged there moves here too (M.PlaceBox).
-- No Suggestion's row in a group tree: a part of the Suggest box with no TSM group, ever (it's what's left once no flag
-- applies). It sits last under Suggest, as a view's part or under Suggest's built group, with its own switch. Suggest's
-- switch leaves it alone (M.SetRowShown: it turns Vendor, Disenchant and AH only). It reads as a default RT row like
-- the rest: the "(RT)" tag and a Group Type of its own, No Suggestion's gold coin.
local NO_SUGGESTION_ROW = "other"
local NO_SUGGESTION_TYPE = "nosuggestion" -- its Group Type (Config.GROUP_TYPES)
local function NoSuggestionPart(under)
  return {
    key = NO_SUGGESTION_ROW,
    label = M.RowName(NO_SUGGESTION_ROW),
    tip = M.SectionTip(NO_SUGGESTION_ROW),
    noGroup = true,
    under = under,
    groupType = NO_SUGGESTION_TYPE,
  }
end

-- Suggest's parts (its flag rows, Vendor, Disenchant, AH, then No Suggestion) as its view's children: the rows under
-- it in a group tree, each its own switch (the RT Bags page's Item Groups read like the Group Picker's tree). With
-- Suggest's group built (under = its path), only the parts no TSM group stands for: a flag row added after the shape
-- (Core.Flags.ShapeKeys has RoboTools' three), then No Suggestion.
local function SuggestParts(under)
  local built = {}
  if under then
    for _, key in ipairs(Core.Flags.ShapeKeys()) do built[key] = true end
  end

  local parts = {}
  for _, row in ipairs(M.SECTION_LIST.rows()) do
    if row.parent == SUGGEST_ROW and not built[row.key] then
      parts[#parts + 1] = {
        key = row.key,
        label = row.label,
        tip = M.SectionTip(row.key),
        groupType = M.SectionRole(row.key),
        noGroup = under and true or nil,
        under = under,
      }
    end
  end

  parts[#parts + 1] = NoSuggestionPart(under)
  return parts
end

M.VIEW_ROWS = {
  module = M,
  rows = function()
    local rows, waiting = {}, {}
    for _, box in ipairs(M.PageBoxes()) do
      if not box.group then
        -- (Full Inventory has its switch too, like its group's eye)
        local view = {
          key = box.key,
          label = box.label,
          tip = M.SectionTip(M.RowKeyOf(box.key)),
          groupType = M.SectionRole(box.key),
        }
        if box.key == SUGGEST_BOX then
          view.children = SuggestParts()
        end

        rows[#rows + 1], waiting[#waiting + 1] = view, view
      else -- (the views waiting for a group to sit above: this one)
        for _, view in ipairs(waiting) do view.before = box.path end
        waiting = {}
        -- (Suggest's group built: its subgroups are Vendor, Disenchant and AH; a later flag row and No Suggestion go
        -- under it)
        if box.key == SUGGEST_BOX then
          for _, part in ipairs(SuggestParts(box.path)) do
            rows[#rows + 1] = part
          end
        end
      end
    end

    return rows
  end,
  isOn = function(key) return M.IsRowShown(M.RowKeyOf(key)) end,
  set = function(key, on)
    M.SetRowShown(M.RowKeyOf(key), on)
    M.SectionsChanged()
  end,
  place = function(key, beside, below)
    local besideKey = type(beside) == "table" and beside.view
    if not besideKey and type(beside) == "table" then
      for _, box in ipairs(M.PageBoxes()) do
        if box.group and box.path == beside.path then
          besideKey = box.key
        end
      end
    end

    if besideKey and M.PlaceBox(key, besideKey, below) then
      M.SectionsChanged()
    end
  end,
}

-- The eye on each group in a group tree (RT Group Picker's): on = that group is a section in your bags. Off:
-- its items fold into the nearest group above it that's on (the deepest one wins).
M.GROUP_TOGGLE = {
  module = M,
  title = "Show in your bags",
  tip = "On: this group gets its own section in RT Bags.\n"
    .. "Off: its items go to the nearest group above it that's on, or where the other sections put them.\n"
    .. "It turns the groups under it the same way; each can still be switched on its own after.",
  isOn = function(path) return M.IsGroupShown(path) end,
  -- (a group with a job, Suggest's or Equipment's: what its box holds, like its checkbox's tip on the RT Bags page)
  tipFor = function(path)
    local boxKey = M.RoleSection(path)
    return boxKey and M.SectionTip(M.RowKeyOf(boxKey)) or nil
  end,
  -- (every group has its eye, Full Inventory too: one click does the same on every row)
  hasEye = function() return true end,
  set = function(path, on)
    M.SetGroupShown(path, on)
    M.SectionsChanged()
  end,
  setBranch = function(path, on)
    M.SetGroupBranchShown(path, on)
    M.SectionsChanged()
  end,
}

--- The folds: which boxes are folded, kept per window (viewKey "bags", the default, or "bank")

local function CollapsedTable(viewKey)
  local setting = viewKey == "bank" and "bankCollapsed" or "collapsed"
  if type(M.db.global[setting]) ~= "table" then
    M.db.global[setting] = {}
  end
  return M.db.global[setting]
end

-- The boxes a new install starts with folded, per window: what you keep (Equipment, Quest, Keys; in the bank Other
-- too). What you act on starts open: Suggest, Other in the bags, Full Inventory and your own groups' boxes.
local FOLDED_AT_START = {
  bags = { gear = true, quest = true, keys = true },
  bank = { gear = true, quest = true, keys = true, dns = true },
}

function M.IsCollapsed(unitKey, viewKey)
  local saved = CollapsedTable(viewKey)[unitKey]
  if saved ~= nil then
    return saved == true
  end

  -- (a new install: global.foldNew. Anyone who had the bags before schema 7 keeps every unsaved box open.)
  return M.db.global.foldNew == true and FOLDED_AT_START[viewKey == "bank" and "bank" or "bags"][unitKey] == true
end

-- Folds or opens a unit, or a section inside a box (a subgroup, a Suggest part). Open is saved as false, not left
-- out: some sections start folded, and one left out would fold again at the next login.
function M.SetCollapsed(unitKey, viewKey, folded)
  CollapsedTable(viewKey)[unitKey] = folded and true or false
end

--- Folds / unfolds a unit or a section (clicking its header)
function M.ToggleCollapsed(unitKey, viewKey)
  M.SetCollapsed(unitKey, viewKey, not M.IsCollapsed(unitKey, viewKey))
end

-- The fold key in the bags of a group tree's row (a TSM group's path, or a view row's "view:<key>"): a view's is its
-- box's (or Suggest part's) key; a top-level group's is its box's, a subgroup's is its section's, and a group with a
-- job is its built-in box or section
---@param path string
---@return string
function M.FoldKeyOf(path)
  local viewKey = path:match("^view:(.+)$")
  if viewKey then
    return viewKey
  end

  local role = M.RoleSection(path)
  if role then
    return role
  end

  if Core.FileSystem.Parent(path) == "" then
    return M.BoxKey(path)
  end

  return M.GroupSectionKey(path)
end

-- The other way round, for an item in no group: the group tree rows its spot in the bags stands for, nearest first (the
-- Group Picker's glow). Its section's row, then Suggest's when it is a part of Suggest; an item in no section sits in
-- Full Inventory only. A row is the group with that job, or the view while TSM hasn't got one.
---@param item table a scan's item
---@return string[] paths
function M.TreePathsOf(item)
  local paths = {}
  local function Add(sectionKey)
    paths[#paths + 1] = Core.DNSGroup.PathOf(M.SectionRole(sectionKey)) or ("view:" .. sectionKey)
  end

  local key = item.section or "all"
  Add(key)
  if key == NO_SUGGESTION_ROW or Core.Flags.Has(key) then
    Add(SUGGEST_BOX)
  end

  return paths
end

-- The folded subgroup a group's section sits inside in this window, as its fold key (the outermost, when several
-- between it and its top-level group are folded), or nil. Its box's own fold is the box's business, and a group the
-- bags don't show (its eye off) hides nothing: there would be no label to open it again.
---@param path string
---@param viewKey string
---@return string|nil
function M.FoldedGroupOver(path, viewKey)
  local over
  local parent = Core.FileSystem.Parent(path)
  while parent ~= "" and Core.FileSystem.Parent(parent) ~= "" do
    local key = M.FoldKeyOf(parent)
    if M.HasFold(key) and M.IsCollapsed(key, viewKey) then
      over = key
    end

    parent = Core.FileSystem.Parent(parent)
  end

  return over
end

-- Says a fold changed in the bags window: the windows and every group tree catch up (Takeover.lua sets the real
-- one; until then nothing listens)
function M.FoldsChanged() end

-- The bags window's folds, offered to every group tree that asks (the Group Picker's, this module's settings page):
-- one fold for a group in all three places, both ways (kitchen T62, N29). The bank keeps its own.
M.FOLDS = {
  module = M,
  isFolded = function(path)
    local key = M.FoldKeyOf(path)
    local saved = CollapsedTable("bags")[key]
    if saved ~= nil then
      return saved == true
    end

    -- (a box or section the bags show: folded or open as it starts; one they don't show: the tree's own start)
    if M.HasFold(key) then
      return M.IsCollapsed(key, "bags")
    end

    return nil
  end,
  setFolded = function(path, folded)
    M.SetCollapsed(M.FoldKeyOf(path), "bags", folded)
    M.FoldsChanged()
  end,
}
