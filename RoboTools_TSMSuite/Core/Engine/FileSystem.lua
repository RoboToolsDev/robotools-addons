--[[
  The Suite's file system: an item is a file, and a group is a folder. Every module asks here where an item sits.
  The groups are TSM's own. A change made here shows at once and reaches TSM only at Sync (Core/Engine/TSM/Moves.lua).
  Do Not Sell isn't an attribute: it's read from TSM's operations (FileSystem/DNS.lua). Nothing in here prints.
]]

--[[
  Saved where the Suite says (Core.UseFileSystemStore), in global.fileSystem
  groupAttrs: { [TSM profile] = { [group path] = { dnsRole } } }, a group's job, by its path as shown
  attrs: an older build's jobs for the whole account. Every profile reads it until JobUpgrade.lua hands it out
  jobsHeld: { [TSM profile] = its share of attrs }, for a profile TSM couldn't read at the hand-out
  dnsGroup: what was built of the shape (DNSGroup.lua has its layout)
  dnsBefore: an older build's Do Not Sell settings, until each is compared with TSM (DNSUpgrade.lua has its layout)
  profilesSeen: the TSM profiles at the last check (ProfileMatch.lua has its layout)
  folders, files: an older build's own folders, read only by the upgrades
]]

local _, ns = ...
local Core = ns.Core
local TSM, Item = Core.TSM, Core.Item

local FileSystem = {}
Core.FileSystem = FileSystem

local NOT_LOADED, GONE = Core.Config.WHY_NOT_LOADED, Core.Config.WHY_GROUP_GONE
local PARENT_GONE = Core.Config.WHY_PARENT_GONE
local NOT_AN_ATTR = "Do Not Sell isn't a saved group setting." -- for the old name of Do Not Sell
local NO_PROFILE = "TSM can't say which profile is in use. Nothing was changed." -- a job is saved per TSM profile
FileSystem.DNS_ATTR = "dns" -- Do Not Sell's old name as an attribute. It's never saved
FileSystem.ROLE_ATTR = "dnsRole" -- a group's job, one of the shape's roles (DNSGroup.SHAPE)
FileSystem.DNS_BLIZZARD = "blizzard" -- FileSystem.DNSFrom's answer for an item that Blizzard leaves no way out

local getStore -- gives the saved table above, or nil
local listeners = Core.Listeners.New(FileSystem, "redrawing after your groups changed")

--- Take where the file system is saved from the Suite, once as it loads
---@param get fun(): table|nil
function Core.UseFileSystemStore(get)
  getStore = get
end

--- Run fn() after a group, an item's group or an attribute changed
---@param fn fun()
function FileSystem.OnChanged(fn)
  listeners.Add(fn)
end

local function Changed()
  -- FileSystem/DNS.lua loads after this file
  if FileSystem.ClearInferred then
    FileSystem.ClearInferred()
  end
  listeners.Tell()
end

local function Store()
  local saved = getStore and getStore()
  if type(saved) ~= "table" then
    return nil
  end
  return saved
end

--[[
  Get a profile's attributes, by group path. Nil when the settings aren't ready or TSM can't name the profile, so
  nothing is ever saved under no name. An older build's table answers for every profile until it's handed out, or a
  login step that asks before TSM lists its profiles would find no jobs.
  make: make the table when it's missing, for a write. Without it, nil can also mean nothing is saved yet
]]
local function JobsOf(profile, make)
  local store = Store()
  if not store then
    return nil
  end

  if store.attrs ~= nil and FileSystem.UpgradeJobs then
    FileSystem.UpgradeJobs()
  end

  if type(store.attrs) == "table" then
    return store.attrs
  end

  local name = TSM.ProfileName(profile)
  if name == "" then
    return nil
  end

  local held = type(store.jobsHeld) == "table" and store.jobsHeld[name]
  if type(held) == "table" and FileSystem.UpgradeJobs and TSM.ProfileTable("groups", name) then
    -- TSM can read this profile now, so hand its share out before anything reads it
    FileSystem.UpgradeJobs()
    held = type(store.jobsHeld) == "table" and store.jobsHeld[name]
  end

  if type(held) == "table" then
    return held
  end

  if type(store.groupAttrs) ~= "table" then
    if not make then
      return nil
    end

    store.groupAttrs = {}
  end

  local jobs = store.groupAttrs[name]
  if type(jobs) ~= "table" then
    if not make then
      return nil
    end

    jobs = {}
    store.groupAttrs[name] = jobs
  end

  return jobs
end

--- Move every attribute to the path where(path) gives, in place, since this is the saved table
local function Repath(jobs, where)
  local moved = {}
  for path, values in pairs(jobs) do moved[where(path) or path] = values end
  for path in pairs(jobs) do jobs[path] = nil end
  for path, values in pairs(moved) do jobs[path] = values end
end

FileSystem.parts = { Store = Store, Changed = Changed }

--- Get a saved table for one of the core's own pieces, made when it's missing
---@param name string
---@return table|nil
function FileSystem.Section(name)
  local store = Store()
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
function FileSystem.Parent(path)
  return TSM.ParentGroup(path)
end

--- Get a group's plain name, without its order number
---@param path string
---@return string
function FileSystem.Name(path)
  local levels = TSM.PlainLevels(path)
  return levels[#levels] or ""
end

FileSystem.IsUnder = TSM.IsUnder -- (path, folder)

--- Move the attributes of a group and the groups in it to a new path, in the profile in use
local function RepathAttrs(from, to)
  local jobs = JobsOf()
  if jobs then
    Repath(jobs, function(path) return TSM.MovePath(path, from, to) end)
  end
end

--- Move a group's attributes after it was renamed in TSM, in the profile in use
---@param from string
---@param to string
function FileSystem.CarryAttrs(from, to)
  local store = Store()
  if not store or type(from) ~= "string" or type(to) ~= "string" or from == to then
    return
  end

  RepathAttrs(from, to)
  -- DNSUpgrade.lua loads after this file
  if FileSystem.CarryDNSUpgrade then
    FileSystem.CarryDNSUpgrade(from, to)
  end
end

--- Redraw after TSM's groups changed under us, by an edit in TSM or a Cancel
function FileSystem.Refresh()
  Changed()
end

-- After a Cancel, the attributes go back too, in the profile the changes were made in, whichever TSM is on now
TSM.OnWaitingCancelled(function(unmove, profile)
  local jobs = JobsOf(profile)
  if not jobs or not next(jobs) then
    return
  end

  Repath(jobs, unmove)
  Changed()
end)

--- Groups

--- List every group's path as shown now
---@return string[]
function FileSystem.FolderPaths()
  return TSM.GroupPaths()
end

--- Check whether a group shows at a path
---@param path string|nil
---@param anyCase boolean|nil
---@return boolean
function FileSystem.Exists(path, anyCase)
  return TSM.GroupExists(path, anyCase)
end

--- List the items for the tree: what's in your bags, and everything waiting to move, so a change shows until TSM has it
local function TreeItems()
  local items, listed = {}, {} -- listed: the waiting moves of items in the bags
  for _, entry in ipairs(Core.Bags.Read("bags").entries) do
    local itemString = TSM.ItemString(entry.link)
    if itemString then
      items[itemString] = entry.link
      local move = TSM.WaitingMove(itemString)
      if move then
        listed[move] = true
      end
    end
  end

  for itemString, move in pairs(TSM.WaitingMoves()) do
    if not listed[move] then
      items[itemString] = move.link or true
    end
  end

  return items
end

local NAME_LOADING = "Loading..."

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
function FileSystem.Tree(withFiles)
  local tree, counts, left = TSM.GroupTree(), TSM.GroupItemCounts(), TSM.WaitingLeftParents()
  local files, loading = {}, {} -- the item nodes by group path
  if withFiles then
    for itemString, link in pairs(TreeItems()) do
      local folder = FileSystem.FolderOf(itemString)
      -- Grey items are junk, whatever group they're in
      if folder and not Item.IsJunk(itemString) then
        local info = Item.Info(itemString) or {}
        local name = info.name or Item.LinkName(link)
        if not name then
          loading[Item.ItemID(itemString) or itemString] = true
        end

        local list = files[folder] or {}
        files[folder] = list
        local isDNS, dnsFrom = FileSystem.DNSFrom(itemString)
        list[#list + 1] = {
          isFile = true,
          itemString = itemString,
          path = folder,
          children = {},
          name = name or NAME_LOADING,
          link = info.link or (name and link) or nil,
          isDNS = isDNS,
          dnsFrom = dnsFrom,
          synced = TSM.WaitingMove(itemString) == nil,
          kind = FileSystem.KindOf and FileSystem.KindOf(folder),
          groupType = FileSystem.GroupTypeOf and FileSystem.GroupTypeOf(folder),
        }
      end
    end
  end

  local function Decorate(nodes)
    for _, node in ipairs(nodes) do
      Decorate(node.children)
      local isDNS, from = FileSystem.IsDNSGroup(node.path)
      node.isDNS, node.ownDNS = isDNS, isDNS and from == node.path
      node.ownSynced, node.ownItemCount = FileSystem.IsSynced(node.path), counts[node.path] or 0
      -- A subgroup that was deleted or moved away isn't a child any more, so `left` says which group it was in
      node.synced, node.itemCount = node.ownSynced and not left[node.path], node.ownItemCount
      for _, group in ipairs(node.children) do
        node.synced = node.synced and group.synced
        node.itemCount = node.itemCount + group.itemCount
      end

      node.kind = FileSystem.KindOf and FileSystem.KindOf(node.path)
      node.groupType = FileSystem.GroupTypeOf and FileSystem.GroupTypeOf(node.path)
      local list = files[node.path]
      if list then
        -- A group's own items first, like in a file explorer
        table.sort(list, function(a, b)
          return a.name:lower() < b.name:lower()
        end)

        for _, group in ipairs(node.children) do list[#list + 1] = group end
        node.children = list
      end
    end
  end

  Decorate(tree)
  tree.loading = next(loading) and loading or nil
  return tree
end

--- Get one group's node of that tree, without its items
---@param path string
---@return table|nil node
function FileSystem.TreeNode(path)
  local function Find(nodes)
    for _, node in ipairs(nodes) do
      local found = node.path == path and node or Find(node.children)
      if found then
        return found
      end
    end
  end

  return Find(FileSystem.Tree())
end

--- Check whether nothing about a group waits for Sync
---@param path string
---@return boolean
function FileSystem.IsSynced(path)
  return not TSM.GroupHasWaiting(path)
end

--- Make a group, waiting for Sync. "Food > Fish" makes one inside the other. Gives its path, or nil + why
---@param name string
---@param parent string|nil
---@return string|nil path, string|nil why
function FileSystem.NewFolder(name, parent)
  parent = parent or ""
  if parent ~= "" and not FileSystem.Exists(parent) then
    return nil, PARENT_GONE
  end

  local path, why = TSM.AddWaitingGroup(name, parent)
  if path then
    Changed()
  end

  return path, why
end

--- Rename a group, waiting for Sync. Gives its new path, or nil + why
---@param path string
---@param name string the new name
---@param exact boolean|nil the name is the whole level, number too (the order's numbering, Core/Engine/OrderPlan.lua)
---@return string|nil path, string|nil why
function FileSystem.RenameFolder(path, name, exact)
  local store = Store()
  if not store then
    return nil, NOT_LOADED
  end

  local newPath, why = TSM.RenameWaitingGroup(path, name, exact)
  if not newPath then
    return nil, why
  end

  RepathAttrs(path, newPath)
  Changed()
  return newPath
end

--- Move a group inside another, waiting for Sync. "" is the top level. Gives its new path, or nil + why
---@param path string
---@param toParent string
---@return string|nil path, string|nil why
function FileSystem.MoveFolder(path, toParent)
  local store = Store()
  if not store then
    return nil, NOT_LOADED
  end

  local newPath, why = TSM.MoveWaitingGroup(path, toParent)
  if not newPath then
    return nil, why
  end

  RepathAttrs(path, newPath)
  Changed()
  return newPath
end

--- Check whether a group could move inside another. Changes nothing. Gives the path it would get, or nil + why
---@param path string
---@param toParent string
---@return string|nil path, string|nil why
function FileSystem.CheckMoveFolder(path, toParent)
  return TSM.CheckGroupMove(path, toParent)
end

--- Delete a group and the groups in it, waiting for Sync. Its attributes stay saved, so a Cancel brings it all back
---@param path string
---@return boolean deleted, string|nil why
function FileSystem.DeleteFolder(path)
  if not FileSystem.Exists(path) then
    return false, GONE
  end

  local deleted, why = TSM.DeleteWaitingGroup(path)
  if deleted then
    Changed()
  end

  return deleted, why
end

--- Attributes

--- Get a group's own attribute
---@param path string
---@param name string
---@param profile string|nil
---@return any
function FileSystem.FolderAttr(path, name, profile)
  local jobs = JobsOf(profile)
  local attrs = jobs and jobs[path]
  if type(attrs) == "table" then
    return attrs[name]
  end

  return nil
end

--- Save one attribute. False when TSM can't name the profile it belongs to
local function SaveAttr(path, name, value, profile)
  local jobs = JobsOf(profile, value ~= nil)
  if not jobs then
    return value == nil and TSM.ProfileName(profile) ~= ""
  end

  local attrs = type(jobs[path]) == "table" and jobs[path] or {}
  attrs[name] = value
  jobs[path] = next(attrs) and attrs or nil
  return true
end

--[[
  Save a group's attribute with no check, for a group TSM only has after this same write, and for one we take back.
  Everything else uses SetFolderAttr.
]]
---@param path string
---@param name string
---@param value any
---@param profile string|nil
function FileSystem.SaveFolderAttr(path, name, value, profile)
  if name == FileSystem.DNS_ATTR then
    return
  end
  SaveAttr(path, name, value, profile)
end

--[[
  Copy the jobs and an older build's held Do Not Sell settings to a TSM profile's copy. While an older build's jobs
  aren't handed out yet, there are none to copy: every profile reads that one table.
]]
---@param from string the TSM profile copied
---@param to string its copy
function FileSystem.CopyJobs(from, to)
  local store = Store()
  if not store or type(from) ~= "string" or type(to) ~= "string" or from == to then
    return
  end

  local jobs = JobsOf(from)
  if type(store.attrs) ~= "table" then
    if type(store.groupAttrs) ~= "table" then
      store.groupAttrs = {}
    end

    store.groupAttrs[to] = jobs and Core.Copy(jobs) or nil
  end

  local held = store.dnsBefore
  if type(held) == "table" and type(held.profiles) == "table" and type(held.profiles[from]) == "table" then
    held.profiles[to] = Core.Copy(held.profiles[from])
  end
end

--- Set a group's attribute, or clear it with nil or false. Do Not Sell isn't one (FileSystem.SetDNS)
---@param path string
---@param name string
---@param value any
---@return boolean, string|nil
function FileSystem.SetFolderAttr(path, name, value)
  if name == FileSystem.DNS_ATTR then
    return false, NOT_AN_ATTR
  end

  local store = Store()
  if not store then
    return false, NOT_LOADED
  end

  if not FileSystem.Exists(path) then
    return false, GONE
  end

  if value == false then
    value = nil
  end

  if not SaveAttr(path, name, value) then
    return false, NO_PROFILE
  end

  Changed()
  return true
end

--- Get a group's attribute, its own or from the nearest group above that sets it, and the group that set it
---@param path string|nil
---@param name string
---@param profile string|nil
---@return any value, string|nil from
function FileSystem.InheritedAttr(path, name, profile)
  if type(path) ~= "string" or path == "" then
    return nil
  end

  local jobs = JobsOf(profile)
  if not jobs or not next(jobs) then
    return nil
  end

  local walk = path
  while walk ~= "" do
    local attrs = jobs[walk]
    if type(attrs) == "table" and attrs[name] ~= nil then
      return attrs[name], walk
    end

    walk = FileSystem.Parent(walk)
  end

  return nil
end

--- Files

--- Get the group an item is in as shown now, or nil
---@param itemString string|nil
---@return string|nil
function FileSystem.FolderOf(itemString)
  if type(itemString) ~= "string" then
    return nil
  end
  return TSM.GroupPath(itemString)
end

--- Move an item into a group, or out of every group, waiting for Sync. False with no reason: it was there already
---@param itemString string
---@param path string|nil
---@param link string|nil kept for the after-reload message
---@return boolean changed, string|nil why
function FileSystem.Move(itemString, path, link)
  -- From DNSGroup.lua, which loads after this file
  local refused = path and FileSystem.RefuseItems and FileSystem.RefuseItems(path)
  if refused then
    return false, refused
  end

  local changed, why = TSM.AssignGroup(itemString, path, link)
  if why then
    return false, why
  end

  if changed then
    Changed()
  end

  return changed
end

--[[
  Get everything the Suite knows about an item, in one record.
  facts: what only a bag slot knows, from Core.Bags.FactsOf. Without a slot they count as false
  dnsFrom: FileSystem.DNS_BLIZZARD, the group that makes it Do Not Sell, or nil
]]
---@param itemString string
---@param facts table|nil
---@return table
function FileSystem.Stat(itemString, facts)
  facts = facts or {}
  local folder = FileSystem.FolderOf(itemString)
  local isDNS, dnsFrom = FileSystem.DNSFrom(itemString, facts.isBound)
  local record = {
    key = Item.Key(itemString),
    itemString = itemString,
    folder = folder,
    grouped = folder ~= nil,
    isDNS = isDNS,
    dnsFrom = dnsFrom,
    isEquipment = Core.EquipmentList.Has(itemString)
      or facts.inSet and true
      or Core.DNSGroup.ItemRole(itemString) == "equipment"
      or false,
    isBound = facts.isBound and true or false,
    inSet = facts.inSet and true or false,
    isQuest = facts.isQuest and true or false,
    isKey = facts.isKey and true or false,
    info = Item.Info(itemString) or {},
  }
  record.suggest = Core.Suggest.For(itemString, {
    itemID = facts.itemID,
    isBound = record.isBound,
    inSet = record.inSet,
    isQuest = record.isQuest,
    isKey = record.isKey,
    quality = facts.quality,
  })
  return record
end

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
    return FileSystem.Stat(itemString, facts).suggest.kind
  end

  if RECORD_NAMES[lower] then
    return FileSystem.Stat(itemString, facts)[RECORD_NAMES[lower]]
  end

  if INFO_NAMES[lower] then
    local info = Item.Info(itemString)
    return info and info[INFO_NAMES[lower]]
  end

  return Core.Prices.Value(name, itemString)
end

-- What UI.GroupTree reads its groups through (opts.model), so the widget never asks TSM itself
local treeModel = {
  Nodes = function() return TSM.GroupTree() end,
  Rows = function(nodes, collapsed, filter)
    return TSM.GroupRows(nodes, collapsed, filter)
  end,
  Collapsed = function(nodes, current, openLevels)
    return TSM.CollapsedGroups(nodes, current, openLevels)
  end,
  IsUnder = function(path, group) return TSM.IsUnder(path, group) end,
  Parent = function(path) return TSM.ParentGroup(path) end,
  Format = function(path) return TSM.FormatGroup(path) end,
}

---@return table model the group tree's model (the fields are listed above)
function FileSystem.TreeModel()
  return treeModel
end
