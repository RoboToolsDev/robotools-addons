--[[
  The Suite's file system: an item is a file, and a group is a folder. Every module asks here where an item sits.
  The groups are TSM's own. A change made here shows at once and reaches TSM only at Sync (Core/Engine/TSM/Moves.lua).
  Do Not Sell isn't an attribute: it's read from TSM's operations (FileSystem/DNS.lua). Nothing in here prints.
]]

--[[
  Saved where the Suite says (Core.UseFileSystemStore), in global.fileSystem
  groupAttrs: { [TSM profile] = { [group path] = { dnsRole } } }, a group's job, by its path as shown. While the shared
    groups are on those have the jobs that count, and these stay with TSM's own groups (SharedGroups/Account.lua)
  attrs: an older build's jobs for the whole account. Every profile reads it until JobUpgrade.lua hands it out
  jobsHeld: { [TSM profile] = its share of attrs }, for a profile TSM couldn't read at the hand-out
  dnsGroup: what was built of the shape (DNSGroup.lua has its layout)
  dnsBefore: an older build's Do Not Sell settings, until each is compared with TSM (DNSUpgrade.lua has its layout)
  profilesSeen: the TSM profiles at the last check (ProfileMatch.lua has its layout)
  folders, files: an older build's own folders, read only by the upgrades
]]

local _, ns = ...
local Core = ns.Core
local TSM, Item, SharedGroups = Core.TSM, Core.Item, Core.SharedGroups

local FileSystem = {}
Core.FileSystem = FileSystem

local NOT_LOADED, GONE = Core.Config.WHY_NOT_LOADED, Core.Config.WHY_GROUP_GONE
local PARENT_GONE = Core.Config.WHY_PARENT_GONE
local NOT_AN_ATTR = "Do Not Sell isn't a saved group setting." -- for the old name of Do Not Sell
local NO_PROFILE = "TSM can't say which profile is in use. Nothing was changed." -- a job is saved per TSM profile
local NAME_LOADING = "Loading..."
FileSystem.DNS_ATTR = "dns" -- Do Not Sell's old name as an attribute. It's never saved
FileSystem.ROLE_ATTR = "dnsRole" -- a group's job, one of the shape's roles (DNSGroup.SHAPE)
FileSystem.DNS_BLIZZARD = "blizzard" -- FileSystem.CheckDNS's answer for an item that Blizzard leaves no way out

-- The names FileSystem.Get answers from the record. "key" is a Key item, and "id" is the item's own key
local RECORD_NAMES = {
  id = "key",
  folder = "folder",
  grouped = "grouped",
  dns = "isDNS",
  equipment = "isEquipment",
  bound = "isBound",
  set = "inSet",
  quest = "isQuest",
  key = "isKey",
}
FileSystem.RECORD_NAMES = RECORD_NAMES
-- The names it answers from the game's facts. Any other name is read as a price source
local INFO_NAMES = {
  name = "name",
  quality = "quality",
  itemlevel = "itemLevel",
  requiredlevel = "requiredLevel",
  itemtype = "itemType",
  itemsubtype = "itemSubType",
  stacksize = "stackSize",
  equiploc = "equipLoc",
  sellprice = "sellPrice",
  classid = "classID",
  subclassid = "subclassID",
  bindtype = "bindType",
  expansionid = "expansionID",
}
FileSystem.INFO_NAMES = INFO_NAMES

local getStore -- gives the saved table above, or nil
local listeners = Core.Listeners.NewList(FileSystem, "redrawing after your groups changed")

--- Take where the file system is saved from the Suite, once as it loads
---@param callback fun(): table|nil
function Core.UseFileSystemStore(callback)
  getStore = callback
end

--- Run callback() after a group, an item's group or an attribute changed
---@param callback fun()
function FileSystem.OnChanged(callback)
  listeners.Add(callback)
end

--- Forget what was worked out from the groups, then tell whoever draws them
local function TellChanged()
  -- FileSystem/DNS.lua loads after this file
  if FileSystem.ClearInferred then
    FileSystem.ClearInferred()
  end
  listeners.Tell()
end

--- Get the saved table, or nil while the settings aren't ready
local function GetStore()
  local saved = getStore and getStore()
  if type(saved) ~= "table" then
    return nil
  end
  return saved
end

--- Find the share of an older build's jobs still held for a profile
local function FindHeldShare(store, name)
  local share = type(store.jobsHeld) == "table" and store.jobsHeld[name]
  if type(share) == "table" then
    return share
  end
  return nil
end

--- Find a profile's held share, handing it out first when TSM can read the profile now
local function FindHeldJobs(store, name)
  local heldJobs = FindHeldShare(store, name)
  if heldJobs and FileSystem.UpgradeJobs and TSM.GetProfileTable("groups", name) then
    FileSystem.UpgradeJobs()
    return FindHeldShare(store, name)
  end

  return heldJobs
end

--- Find a profile's own jobs table. shouldMake: make it when it's missing
local function FindProfileJobs(store, name, shouldMake)
  if type(store.groupAttrs) ~= "table" then
    if not shouldMake then
      return nil
    end

    store.groupAttrs = {}
  end

  if type(store.groupAttrs[name]) ~= "table" then
    if not shouldMake then
      return nil
    end

    store.groupAttrs[name] = {}
  end

  return store.groupAttrs[name]
end

--[[
  Find a profile's own attributes, by group path. Nil when the settings aren't ready or TSM can't name the profile, so
  nothing is ever saved under no name. An older build's table answers for every profile until it's handed out, or a
  login step that asks before TSM lists its profiles would find no jobs.
  shouldMake: make the table when it's missing, for a write. Without it, nil can also mean nothing is saved yet
]]
local function FindOwnJobs(profile, shouldMake)
  local store = GetStore()
  if not store then
    return nil
  end

  if store.attrs ~= nil and FileSystem.UpgradeJobs then
    FileSystem.UpgradeJobs()
  end

  if type(store.attrs) == "table" then
    return store.attrs
  end

  local name = TSM.GetProfileName(profile)
  if name == "" then
    return nil
  end

  return FindHeldJobs(store, name) or FindProfileJobs(store, name, shouldMake)
end

--- Find the attributes of the groups as shown now, only to read. A profile that is named has its own, by TSM's paths
local function FindJobs(profile)
  local view = profile == nil and SharedGroups.GetView()
  return view and view.jobs or FindOwnJobs(profile)
end

--- Move every attribute to the path getNewPath(path) gives, in place, since this is the saved table
local function RepathJobs(jobs, getNewPath)
  local movedJobs = {}
  for path, values in pairs(jobs) do
    movedJobs[getNewPath(path) or path] = values
  end
  for path in pairs(jobs) do jobs[path] = nil end
  for path, values in pairs(movedJobs) do jobs[path] = values end
end

-- For the files in FileSystem/, ProfileData.lua and ProfileMatch.lua
FileSystem.parts = { GetStore = GetStore, TellChanged = TellChanged }

--- Get a saved table for one of the core's own pieces, made when it's missing
---@param name string
---@return table|nil
function FileSystem.GetSection(name)
  local store = GetStore()
  if not store then
    return nil
  end

  if type(store[name]) ~= "table" then
    store[name] = {}
  end

  return store[name]
end

--- Paths

--- Get the path of the group above. A top-level group's is ""
---@param path string
---@return string
function FileSystem.GetParent(path)
  return TSM.GetParentGroup(path)
end

--- Get a group's plain name, without its order number
---@param path string
---@return string
function FileSystem.GetName(path)
  local levels = TSM.GetPlainLevels(path)
  return levels[#levels] or ""
end

FileSystem.IsUnder = TSM.IsUnder -- (path, folder)

--- Move the attributes of a group and the groups in it to a new path in TSM, in the profile in use
local function RepathAttrs(oldPath, newPath)
  local jobs = FindOwnJobs()
  if jobs then
    RepathJobs(jobs, function(path)
      return TSM.GetPathAfterMove(path, oldPath, newPath)
    end)
  end
end

--- Do that after a rename or a move here. A shared group's job goes with it, and TSM's own group stayed where it is
local function RepathShownAttrs(oldPath, newPath)
  if not SharedGroups.GetView() then
    RepathAttrs(oldPath, newPath)
  end
end

--- Move a group's attributes after it was renamed in TSM, in the profile in use
---@param oldPath string
---@param newPath string
function FileSystem.CarryAttrs(oldPath, newPath)
  local store = GetStore()
  if not store or type(oldPath) ~= "string" or type(newPath) ~= "string" or oldPath == newPath then
    return
  end

  RepathAttrs(oldPath, newPath)
  -- DNSUpgrade.lua loads after this file
  if FileSystem.CarryDNSUpgrade then
    FileSystem.CarryDNSUpgrade(oldPath, newPath)
  end
end

--- Redraw after TSM's groups changed under us, by an edit in TSM or a Cancel
function FileSystem.Refresh()
  TellChanged()
end

-- After a Cancel, the attributes go back too, in the profile the changes were made in, whichever TSM is on now
TSM.OnWaitingCancelled(function(unmove, profile)
  local jobs = FindOwnJobs(profile)
  if not jobs or not next(jobs) then
    return
  end

  RepathJobs(jobs, unmove)
  TellChanged()
end)

--- Groups

--- List every group's path as shown now
---@return string[]
function FileSystem.GetGroupPaths()
  return TSM.GetGroupPaths()
end

--- Check whether a group shows at a path
---@param path string|nil
---@param anyCase boolean|nil
---@return boolean
function FileSystem.DoesGroupExist(path, anyCase)
  return TSM.DoesGroupExist(path, anyCase)
end

--- List the items for the tree: what's in your bags, and everything waiting to move, so a change shows until TSM has it
local function GetTreeItems()
  local items, listedMoves = {}, {} -- listedMoves: the waiting moves of items in the bags
  for _, entry in ipairs(Core.Bags.ReadSlots("bags").entries) do
    local itemString = TSM.GetItemString(entry.link)
    if itemString then
      items[itemString] = entry.link
      local move = TSM.GetWaitingMove(itemString)
      if move then
        listedMoves[move] = true
      end
    end
  end

  for itemString, move in pairs(TSM.GetWaitingMoves()) do
    if not listedMoves[move] then
      items[itemString] = move.link or true
    end
  end

  return items
end

--- Create the tree's node for one item. An item with no name from the game yet is noted in loadingItems
local function CreateFileNode(itemString, link, folder, loadingItems)
  local itemInfo = Item.GetInfo(itemString) or {}
  local name = itemInfo.name or Item.GetLinkName(link)
  if not name then
    loadingItems[Item.GetItemID(itemString) or itemString] = true
  end

  local shownLink = itemInfo.link
  if not shownLink and name then
    shownLink = link
  end

  local isDNS, dnsFrom = FileSystem.CheckDNS(itemString)
  return {
    isFile = true,
    itemString = itemString,
    path = folder,
    children = {},
    name = name or NAME_LOADING,
    link = shownLink,
    isDNS = isDNS,
    dnsFrom = dnsFrom,
    synced = not TSM.IsItemWaiting(itemString),
    kind = FileSystem.GetKind and FileSystem.GetKind(folder),
    groupType = FileSystem.GetGroupType and FileSystem.GetGroupType(folder),
  }
end

--- List the tree's item nodes by group path
local function ListFileNodes(loadingItems)
  local files = {}
  for itemString, link in pairs(GetTreeItems()) do
    local folder = FileSystem.GetItemGroup(itemString)
    -- Grey items are junk, whatever group they're in
    if folder and not Item.IsJunk(itemString) then
      local list = files[folder] or {}
      files[folder] = list
      list[#list + 1] = CreateFileNode(itemString, link, folder, loadingItems)
    end
  end

  return files
end

--- Add up a group's sync state and item count over its whole branch, its subgroups already done
local function AddUpBranch(node, counts, parentsLeft)
  node.ownSynced, node.ownItemCount = FileSystem.IsSynced(node.path), counts[node.path] or 0
  -- A subgroup that was deleted or moved away isn't a child any more, so parentsLeft says which group it was in
  node.synced, node.itemCount = node.ownSynced and not parentsLeft[node.path], node.ownItemCount
  for _, group in ipairs(node.children) do
    node.synced = node.synced and group.synced
    node.itemCount = node.itemCount + group.itemCount
  end
end

--- Put a group's items before its subgroups, like in a file explorer
local function AddFileNodes(node, list)
  table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)

  for _, group in ipairs(node.children) do list[#list + 1] = group end
  node.children = list
end

--- Fill in what the tree shows on each group, the ones inside first
local function DecorateNodes(nodes, counts, parentsLeft, files)
  for _, node in ipairs(nodes) do
    DecorateNodes(node.children, counts, parentsLeft, files)
    local isDNS, from = FileSystem.IsDNSGroup(node.path)
    node.isDNS, node.ownDNS = isDNS, isDNS and from == node.path
    AddUpBranch(node, counts, parentsLeft)

    node.kind = FileSystem.GetKind and FileSystem.GetKind(node.path)
    node.groupType = FileSystem.GetGroupType and FileSystem.GetGroupType(node.path)
    if files[node.path] then
      AddFileNodes(node, files[node.path])
    end
  end
end

--[[
  Build the group tree, with what a file browser shows. Every node has name, path, children, isDNS, synced, kind and
  groupType. A group's also has:
  ownSynced: nothing on the group itself waits for Sync. Its synced covers its whole branch
  itemCount: the items in its whole branch. ownItemCount is for the group alone
  ownDNS: the group itself makes it Do Not Sell, not a waiting edit above it
  With withFiles, a group's items (in your bags, or waiting to move) come before its subgroups, with isFile, itemString,
  link and dnsFrom.
  nodes.loading has the item IDs with no name from the game yet, or is nil. The caller draws again once they load.
]]
---@param withFiles boolean|nil
---@return table[] nodes the top-level groups
function FileSystem.BuildTree(withFiles)
  local tree, counts, parentsLeft = TSM.BuildGroupTree(), TSM.CountGroupItems(), TSM.GetParentsLeftByMoves()
  local files, loadingItems = {}, {}
  if withFiles then
    files = ListFileNodes(loadingItems)
  end

  DecorateNodes(tree, counts, parentsLeft, files)
  tree.loading = next(loadingItems) and loadingItems or nil
  return tree
end

--- Get one group's node of that tree, without its items
---@param path string
---@return table|nil node
function FileSystem.GetTreeNode(path)
  local function Find(nodes)
    for _, node in ipairs(nodes) do
      local foundNode = node.path == path and node or Find(node.children)
      if foundNode then
        return foundNode
      end
    end
  end

  return Find(FileSystem.BuildTree())
end

--- Check whether nothing about a group waits for Sync
---@param path string
---@return boolean
function FileSystem.IsSynced(path)
  return not TSM.HasWaitingChange(path)
end

--- Make a group, waiting for Sync. "Food > Fish" makes one inside the other. Gives its path, or nil + why
---@param name string
---@param parent string|nil
---@return string|nil path, string|nil reason
function FileSystem.CreateGroup(name, parent)
  parent = parent or ""
  if parent ~= "" and not FileSystem.DoesGroupExist(parent) then
    return nil, PARENT_GONE
  end

  local path, reason = TSM.AddWaitingGroup(name, parent)
  if path then
    TellChanged()
  end

  return path, reason
end

--- Rename a group, waiting for Sync. Gives its new path, or nil + why
---@param path string
---@param name string the new name
---@param isExact boolean|nil the name is the whole level, number too (the order's numbering, Core/Engine/OrderPlan.lua)
---@return string|nil path, string|nil reason
function FileSystem.RenameGroup(path, name, isExact)
  local store = GetStore()
  if not store then
    return nil, NOT_LOADED
  end

  local newPath, reason = TSM.RenameWaitingGroup(path, name, isExact)
  if not newPath then
    return nil, reason
  end

  RepathShownAttrs(path, newPath)
  TellChanged()
  return newPath
end

--- Move a group inside another, waiting for Sync. "" is the top level. Gives its new path, or nil + why
---@param path string
---@param toParent string
---@return string|nil path, string|nil reason
function FileSystem.MoveGroupInto(path, toParent)
  local store = GetStore()
  if not store then
    return nil, NOT_LOADED
  end

  local newPath, reason = TSM.MoveWaitingGroup(path, toParent)
  if not newPath then
    return nil, reason
  end

  RepathShownAttrs(path, newPath)
  TellChanged()
  return newPath
end

--- Check whether a group could move inside another. Changes nothing. Gives the path it would get, or nil + why
---@param path string
---@param toParent string
---@return string|nil path, string|nil reason
function FileSystem.CheckMoveGroupInto(path, toParent)
  return TSM.CheckGroupMove(path, toParent)
end

--- Delete a group and the groups in it, waiting for Sync. Its attributes stay saved, so a Cancel brings it all back
---@param path string
---@return boolean deleted, string|nil reason
function FileSystem.DeleteGroup(path)
  if not FileSystem.DoesGroupExist(path) then
    return false, GONE
  end

  local isDeleted, reason = TSM.DeleteWaitingGroup(path)
  if isDeleted then
    TellChanged()
  end

  return isDeleted, reason
end

--- Attributes

--- Get a group's own attribute
---@param path string
---@param name string
---@param profile string|nil
---@return any
function FileSystem.GetGroupAttr(path, name, profile)
  local jobs = FindJobs(profile)
  local attrs = jobs and jobs[path]
  if type(attrs) == "table" then
    return attrs[name]
  end

  return nil
end

--- Save one attribute. False when TSM can't name the profile it belongs to
local function SaveAttr(path, name, value, profile)
  local jobs = FindOwnJobs(profile, value ~= nil)
  if not jobs then
    return value == nil and TSM.GetProfileName(profile) ~= ""
  end

  local attrs = type(jobs[path]) == "table" and jobs[path] or {}
  attrs[name] = value
  jobs[path] = next(attrs) and attrs or nil
  return true
end

--[[
  Save a group's attribute with no check, for a group TSM only has after this same write, and for one we take back.
  Everything else uses SetGroupAttr.
]]
---@param path string
---@param name string
---@param value any
---@param profile string|nil
function FileSystem.SaveGroupAttr(path, name, value, profile)
  if name == FileSystem.DNS_ATTR then
    return
  end
  SaveAttr(path, name, value, profile)
end

--- Copy an older build's held Do Not Sell settings to a TSM profile's copy
local function CopyHeldDNS(store, fromProfile, toProfile)
  local heldSettings = store.dnsBefore
  if
    type(heldSettings) == "table"
    and type(heldSettings.profiles) == "table"
    and type(heldSettings.profiles[fromProfile]) == "table"
  then
    heldSettings.profiles[toProfile] = Core.Copy(heldSettings.profiles[fromProfile])
  end
end

--[[
  Copy the jobs and an older build's held Do Not Sell settings to a TSM profile's copy. While an older build's jobs
  aren't handed out yet, there are none to copy: every profile reads that one table.
]]
---@param fromProfile string the TSM profile copied
---@param toProfile string its copy
function FileSystem.CopyJobs(fromProfile, toProfile)
  local store = GetStore()
  if not store or type(fromProfile) ~= "string" or type(toProfile) ~= "string" or fromProfile == toProfile then
    return
  end

  -- First, since it may hand the older jobs out, and that clears store.attrs
  local jobs = FindOwnJobs(fromProfile)
  if type(store.attrs) ~= "table" then
    if type(store.groupAttrs) ~= "table" then
      store.groupAttrs = {}
    end

    local copiedJobs
    if jobs then
      copiedJobs = Core.Copy(jobs)
    end
    store.groupAttrs[toProfile] = copiedJobs
  end

  CopyHeldDNS(store, fromProfile, toProfile)
end

--- Set a group's attribute, or clear it with nil or false. Do Not Sell isn't one (FileSystem.SetDNS)
---@param path string
---@param name string
---@param value any
---@return boolean, string|nil
function FileSystem.SetGroupAttr(path, name, value)
  if name == FileSystem.DNS_ATTR then
    return false, NOT_AN_ATTR
  end

  local store = GetStore()
  if not store then
    return false, NOT_LOADED
  end

  if not FileSystem.DoesGroupExist(path) then
    return false, GONE
  end

  if SharedGroups.GetView() then
    SharedGroups.SetGroupJob(path, value or false)
    TellChanged()
    return true
  end

  local whyShared = SharedGroups.GetRefusal()
  if whyShared then
    return false, whyShared
  end

  if value == false then
    value = nil
  end

  if not SaveAttr(path, name, value) then
    return false, NO_PROFILE
  end

  TellChanged()
  return true
end

--- Get a group's attribute, its own or from the nearest group above that sets it, and the group that set it
---@param path string|nil
---@param name string
---@param profile string|nil
---@return any value, string|nil from
function FileSystem.GetInheritedAttr(path, name, profile)
  if type(path) ~= "string" or path == "" then
    return nil
  end

  local jobs = FindJobs(profile)
  if not jobs or not next(jobs) then
    return nil
  end

  local currentPath = path
  while currentPath ~= "" do
    local attrs = jobs[currentPath]
    if type(attrs) == "table" and attrs[name] ~= nil then
      return attrs[name], currentPath
    end

    currentPath = FileSystem.GetParent(currentPath)
  end

  return nil
end

--- Files

--- Get the group an item is in as shown now, or nil
---@param itemString string|nil
---@return string|nil
function FileSystem.GetItemGroup(itemString)
  if type(itemString) ~= "string" then
    return nil
  end
  return TSM.GetGroupPath(itemString)
end

--- Move an item into a group, or out of every group, waiting for Sync. False with no reason: it was there already
---@param itemString string
---@param path string|nil
---@param link string|nil kept for the after-reload message
---@return boolean changed, string|nil reason
function FileSystem.Move(itemString, path, link)
  -- From DNSGroup.lua, which loads after this file
  local refusal = path and FileSystem.GetGroupRefusal and FileSystem.GetGroupRefusal(path)
  if refusal then
    return false, refusal
  end

  local isChanged, reason = TSM.AssignGroup(itemString, path, link)
  if reason then
    return false, reason
  end

  if isChanged then
    TellChanged()
  end

  return isChanged
end

--- Check whether an item is equipment: on the Equipment list, in a set, or in the Equipment group
local function IsEquipment(itemString, facts)
  if Core.EquipmentList.Has(itemString) or facts.inSet then
    return true
  end
  return Core.DNSGroup.GetItemRole(itemString) == "equipment"
end

--[[
  Get everything the Suite knows about an item, in one record.
  facts: what only a bag slot knows, from Core.Bags.GetFacts. Without a slot they count as false
  dnsFrom: FileSystem.DNS_BLIZZARD, the group that makes it Do Not Sell, or nil
]]
---@param itemString string
---@param facts table|nil
---@return table
function FileSystem.GetItemRecord(itemString, facts)
  facts = facts or {}
  local folder = FileSystem.GetItemGroup(itemString)
  local isDNS, dnsFrom = FileSystem.CheckDNS(itemString, facts.isBound)
  local record = {
    key = Item.GetKey(itemString),
    itemString = itemString,
    folder = folder,
    grouped = folder ~= nil,
    isDNS = isDNS,
    dnsFrom = dnsFrom,
    isEquipment = IsEquipment(itemString, facts),
    isBound = facts.isBound and true or false,
    inSet = facts.inSet and true or false,
    isQuest = facts.isQuest and true or false,
    isKey = facts.isKey and true or false,
    info = Item.GetInfo(itemString) or {},
  }

  record.suggest = Core.Suggest.GetItemSuggest(itemString, {
    itemID = facts.itemID,
    isBound = record.isBound,
    inSet = record.inSet,
    isQuest = record.isQuest,
    isKey = record.isKey,
    quality = facts.quality,
  })
  return record
end

--[[
  Get one value of an item by name, for the Flag Editor: a name from the record or the game's facts, a price source, or
  "suggest" (its old name is "verdict").
]]
---@param itemString string
---@param name string
---@param facts table|nil
---@return any
function FileSystem.Get(itemString, name, facts)
  if type(name) ~= "string" or name == "" then
    return nil
  end

  local lower = name:lower()
  if lower == "suggest" or lower == "verdict" then
    return FileSystem.GetItemRecord(itemString, facts).suggest.kind
  end

  if RECORD_NAMES[lower] then
    return FileSystem.GetItemRecord(itemString, facts)[RECORD_NAMES[lower]]
  end

  if INFO_NAMES[lower] then
    local itemInfo = Item.GetInfo(itemString)
    return itemInfo and itemInfo[INFO_NAMES[lower]]
  end

  return Core.Prices.GetValue(name, itemString)
end

-- What UI.CreateGroupTree reads its groups through (options.model), so the widget never asks TSM itself
local treeModel = {
  GetNodes = function() return TSM.BuildGroupTree() end,
  GetRows = function(nodes, collapsedPaths, filter)
    return TSM.GetGroupRows(nodes, collapsedPaths, filter)
  end,
  GetCollapsed = function(nodes, currentPath, openLevels)
    return TSM.GetCollapsedGroups(nodes, currentPath, openLevels)
  end,
  IsUnder = function(path, group) return TSM.IsUnder(path, group) end,
  GetParent = function(path) return TSM.GetParentGroup(path) end,
  Format = function(path) return TSM.FormatGroup(path) end,
}

---@return table model the group tree's model (the fields are listed above)
function FileSystem.GetTreeModel()
  return treeModel
end
