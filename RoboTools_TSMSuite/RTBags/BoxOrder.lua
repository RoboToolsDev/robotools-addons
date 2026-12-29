-- RT Bags: the order of the boxes, and which ones are folded. Makes no frames

local _, ns = ...
local Core, M = ns.Core, ns.RTBags

-- The order when nothing is saved. GROUPS is the spot after the last group's box that isn't Keys
local GROUPS = "*groups*"
local DEFAULT_ORDER = { "gear", "actions", "dns", "quest", GROUPS, "junk", "all", "keys" }
-- The built-in boxes. Each sits where the player put it, until a top-level TSM group has its job
local IS_BUILT_IN = {}
for _, key in ipairs(DEFAULT_ORDER) do
  if key ~= GROUPS then
    IS_BUILT_IN[key] = true
  end
end

local SUGGEST_BOX, SUGGEST_ROW = "actions", "suggest" -- the Suggest box's key, and its checkbox's row

--- Get a box's checkbox row: its own key, except the Suggest box's
function M.GetRowKey(boxKey)
  return boxKey == SUGGEST_BOX and SUGGEST_ROW or boxKey
end

--- Check whether a box is one of RoboTools' default groups, for the "(RT)" on its heading
---@param boxKey string
---@return boolean
function M.IsDefaultBox(boxKey)
  if IS_BUILT_IN[boxKey] then
    return true
  end

  for _, top in ipairs(M.GetTopBoxKeys()) do
    if top.key == boxKey or M.GetBoxKey(top.path) == boxKey then
      return Core.DNSGroup.IsDefault(top.path)
    end
  end

  return false
end

--- Get the order the page last saved
local function GetSavedOrder()
  local saved = M.db and M.db.global
  local order = saved and saved.boxOrder
  return type(order) == "table" and #order > 0 and order or nil
end

local function FindIndex(list, key)
  for index, entry in ipairs(list) do
    if entry == key then
      return index
    end
  end
end

--- Put the built-in boxes among the groups' boxes, each right after the one it follows in the saved order
---@param groupKeys string[]
---@return string[]
function M.OrderBoxes(groupKeys)
  local result, isGroup, placed = {}, {}, {}
  for _, key in ipairs(groupKeys) do
    result[#result + 1], isGroup[key], placed[key] = key, true, true
  end

  local function InsertAfter(anchor, key)
    local after = anchor and FindIndex(result, anchor) or 0
    table.insert(result, after + 1, key)
    placed[key] = true
  end

  local function FindLastGroupBox()
    for index = #result, 1, -1 do
      if isGroup[result[index]] and result[index] ~= "keys" then
        return result[index]
      end
    end
  end

  --- Put a box right after the nearest one above it in the list that has its place already
  local function Place(key, list)
    local position = FindIndex(list, key)
    for above = (position or 1) - 1, 1, -1 do
      local entry = list[above]
      if entry == GROUPS then
        local last = FindLastGroupBox()
        if last then
          return InsertAfter(last, key)
        end
      elseif placed[entry] then
        return InsertAfter(entry, key)
      end
    end

    InsertAfter(nil, key)
  end

  -- The saved order first. A box it doesn't name takes its default place
  for _, list in ipairs({ GetSavedOrder() or DEFAULT_ORDER, DEFAULT_ORDER }) do
    for _, key in ipairs(list) do
      if IS_BUILT_IN[key] and not placed[key] then
        Place(key, list)
      end
    end
  end

  return result
end

--- List every box in order for the RT Bags page, on or off
---@return table[]
function M.GetPageBoxes()
  local labelOfBox = {}
  -- Before GetTopBoxKeys: this reads TSM's groups again
  for _, row in ipairs(M.GetGroupRows()) do
    labelOfBox[M.GetBoxKey(row.path)] = row.label
  end

  local groupKeys, pathOf = {}, {}
  for _, top in ipairs(M.GetTopBoxKeys()) do
    groupKeys[#groupKeys + 1], pathOf[top.key] = top.key, top.path
  end

  local boxes = {}
  for _, key in ipairs(M.OrderBoxes(groupKeys)) do
    local box = { key = key, path = pathOf[key], group = pathOf[key] ~= nil }
    if key == "all" then
      box.label = M.GetAllItemsLabel()
    else
      box.label = labelOfBox[key] or M.GetRowName(M.GetRowKey(key))
    end

    boxes[#boxes + 1] = box
  end

  return boxes
end

--- Move a box next to another one. A group's box moves the group in TSM too, at the next Sync
---@param key string
---@param beside string
---@param below boolean|nil
---@return boolean
function M.PlaceBox(key, beside, below)
  if key == beside then
    return false
  end

  local boxes = M.GetPageBoxes()
  local order, boxOf = {}, {}
  for _, box in ipairs(boxes) do
    boxOf[box.key] = box
    if box.key ~= key then
      order[#order + 1] = box.key
    end
  end

  local target = FindIndex(order, beside)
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
  if moved.group then
    -- Its place among the groups: right above the next group's box, else right below the last one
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
      local _, reason = Core.Order.Move(moved.path, besidePath, groupBelow)
      if reason then
        M:Print(reason)
        return false
      end
    end
  end

  M.db.global.boxOrder = order
  if not M.RefreshGroups() then
    M.Rebuild()
  end

  return true
end

--- Get a top-level group's box key, or nil for a subgroup
local function GetTopBoxKey(path)
  for _, top in ipairs(M.GetTopBoxKeys()) do
    if top.path == path then
      return top.key
    end
  end
end

--- Move a group next to one with the same parent, as the page's tree drags it
---@param path string
---@param beside string
---@param below boolean|nil
---@return boolean
function M.PlaceGroup(path, beside, below)
  M.RefreshGroups()
  local key, besideKey = GetTopBoxKey(path), GetTopBoxKey(beside)
  if key and besideKey then
    return M.PlaceBox(key, besideKey, below)
  end

  local queued, reason = Core.Order.Move(path, beside, below)
  if reason then
    M:Print(reason)
  end

  if not (queued and queued > 0) then
    return false
  end

  if not M.RefreshGroups() then
    M.Rebuild()
  end

  return true
end

--- Check whether a group can go there, so the tree draws its line only where it can
---@param path string
---@param beside string
---@param below boolean|nil
---@return boolean
function M.CanPlaceGroup(path, beside, below)
  if GetTopBoxKey(path) and GetTopBoxKey(beside) then
    return true
  end
  return Core.Order.CanMove(path, beside, below) and true or false
end

-- No Suggestion's row. It never has a TSM group, and Suggest's switch leaves it alone
local NO_SUGGESTION_ROW = "other"
local NO_SUGGESTION_TYPE = "nosuggestion" -- in Config.GROUP_TYPES

--- Make No Suggestion's row, under Suggest's group once that's built
local function BuildNoSuggestionPart(under)
  return {
    key = NO_SUGGESTION_ROW,
    label = M.GetRowName(NO_SUGGESTION_ROW),
    tip = M.GetSectionTip(NO_SUGGESTION_ROW),
    noGroup = true,
    under = under,
    groupType = NO_SUGGESTION_TYPE,
  }
end

--- List Suggest's parts as rows under it. Once its group is built, only the ones no TSM group stands for
local function GetSuggestParts(under)
  local built = {}
  if under then
    for _, key in ipairs(Core.Flags.GetShapeKeys()) do built[key] = true end
  end

  local parts = {}
  for _, row in ipairs(M.SECTION_LIST.rows()) do
    if row.parent == SUGGEST_ROW and not built[row.key] then
      parts[#parts + 1] = {
        key = row.key,
        label = row.label,
        tip = M.GetSectionTip(row.key),
        groupType = M.GetSectionRole(row.key),
        noGroup = under and true or nil,
        under = under,
      }
    end
  end

  parts[#parts + 1] = BuildNoSuggestionPart(under)
  return parts
end

-- The boxes with no TSM group behind them, as rows for every group tree (UI.SetViewRows)
M.VIEW_ROWS = {
  module = M,
  rows = function()
    local rows, waiting = {}, {}
    for _, box in ipairs(M.GetPageBoxes()) do
      if not box.group then
        local view = {
          key = box.key,
          label = box.label,
          tip = M.GetSectionTip(M.GetRowKey(box.key)),
          groupType = M.GetSectionRole(box.key),
        }
        if box.key == SUGGEST_BOX then
          view.children = GetSuggestParts()
        end

        rows[#rows + 1], waiting[#waiting + 1] = view, view
      else
        -- The views so far go right above this group
        for _, view in ipairs(waiting) do view.before = box.path end
        waiting = {}
        -- Suggest's group has its own subgroups, so only the parts without one go under it
        if box.key == SUGGEST_BOX then
          for _, part in ipairs(GetSuggestParts(box.path)) do
            rows[#rows + 1] = part
          end
        end
      end
    end

    return rows
  end,
  isOn = function(key) return M.IsRowShown(M.GetRowKey(key)) end,
  set = function(key, on)
    M.SetRowShown(M.GetRowKey(key), on)
    M.OnSectionsChanged()
  end,
  place = function(key, beside, below)
    local besideKey = type(beside) == "table" and beside.view
    if not besideKey and type(beside) == "table" then
      for _, box in ipairs(M.GetPageBoxes()) do
        if box.group and box.path == beside.path then
          besideKey = box.key
        end
      end
    end

    if besideKey and M.PlaceBox(key, besideKey, below) then
      M.OnSectionsChanged()
    end
  end,
}

-- The eye on each group in a group tree: on, the group is a section in your bags
M.GROUP_TOGGLE = {
  module = M,
  title = "Show in your bags",
  tip = "On: this group gets its own section in RT Bags.\n"
    .. "Off: its items go to the nearest group above it that's on, or where the other sections put them.\n"
    .. "It turns the groups under it the same way; each can still be switched on its own after.",
  isOn = function(path) return M.IsGroupShown(path) end,
  --- A group with a job gets the same tip as its checkbox on the RT Bags page
  tipFor = function(path)
    local boxKey = M.GetPathRoleSection(path)
    return boxKey and M.GetSectionTip(M.GetRowKey(boxKey)) or nil
  end,
  hasEye = function() return true end,
  set = function(path, on)
    M.SetGroupShown(path, on)
    M.OnSectionsChanged()
  end,
  setBranch = function(path, on)
    M.SetGroupBranchShown(path, on)
    M.OnSectionsChanged()
  end,
}

--- Which boxes are folded, kept apart for the bags and the bank

local function GetCollapsedTable(viewKey)
  local setting = viewKey == "bank" and "bankCollapsed" or "collapsed"
  if type(M.db.global[setting]) ~= "table" then
    M.db.global[setting] = {}
  end
  return M.db.global[setting]
end

-- What starts folded on a new install: the boxes you keep things in, but Other only in the bank
local FOLDED_AT_START = {
  bags = { gear = true, quest = true, keys = true },
  bank = { gear = true, quest = true, keys = true, dns = true },
}

function M.IsCollapsed(unitKey, viewKey)
  local saved = GetCollapsedTable(viewKey)[unitKey]
  if saved ~= nil then
    return saved == true
  end

  -- Bags from before schema 7 have foldNew off, so every unsaved box stays open
  return M.db.global.foldNew == true and FOLDED_AT_START[viewKey == "bank" and "bank" or "bags"][unitKey] == true
end

function M.SetCollapsed(unitKey, viewKey, folded)
  -- Open is saved too: some boxes start folded, and would fold again at the next login
  GetCollapsedTable(viewKey)[unitKey] = folded and true or false
end

function M.ToggleCollapsed(unitKey, viewKey)
  M.SetCollapsed(unitKey, viewKey, not M.IsCollapsed(unitKey, viewKey))
end

--- Get the fold key of a group tree's row: a TSM group's path, or "view:<key>"
---@param path string
---@return string
function M.GetFoldKey(path)
  local viewKey = path:match("^view:(.+)$")
  if viewKey then
    return viewKey
  end

  local role = M.GetPathRoleSection(path)
  if role then
    return role
  end

  if Core.FileSystem.GetParent(path) == "" then
    return M.GetBoxKey(path)
  end

  return M.GetGroupSectionKey(path)
end

--- List the group tree rows an item in no group stands for, nearest first (the Group Picker's glow)
---@param item table a scan's item
---@return string[] paths
function M.GetTreePaths(item)
  local paths = {}
  local function Add(sectionKey)
    paths[#paths + 1] = Core.DNSGroup.GetRolePath(M.GetSectionRole(sectionKey)) or ("view:" .. sectionKey)
  end

  local key = item.section or "all"
  Add(key)
  if key == NO_SUGGESTION_ROW or Core.Flags.Has(key) then
    Add(SUGGEST_BOX)
  end

  return paths
end

--- Get the outermost folded subgroup above a group in this window, as its fold key
---@param path string
---@param viewKey string
---@return string|nil
function M.FindFoldedGroupAbove(path, viewKey)
  local over
  local parent = Core.FileSystem.GetParent(path)
  while parent ~= "" and Core.FileSystem.GetParent(parent) ~= "" do
    local key = M.GetFoldKey(parent)
    -- One the bags don't show (its eye off) hides nothing: there'd be no label to open it again
    if M.HasFold(key) and M.IsCollapsed(key, viewKey) then
      over = key
    end

    parent = Core.FileSystem.GetParent(parent)
  end

  return over
end

--- Tell the windows and every group tree that a fold changed. Takeover.lua sets this
function M.OnFoldsChanged() end

-- The bags window's folds, offered to every group tree, so a group folds in all of them at once
M.FOLDS = {
  module = M,
  isFolded = function(path)
    local key = M.GetFoldKey(path)
    local saved = GetCollapsedTable("bags")[key]
    if saved ~= nil then
      return saved == true
    end

    -- nil leaves one the bags don't show to the tree
    if M.HasFold(key) then
      return M.IsCollapsed(key, "bags")
    end

    return nil
  end,
  setFolded = function(path, folded)
    M.SetCollapsed(M.GetFoldKey(path), "bags", folded)
    M.OnFoldsChanged()
  end,
}
