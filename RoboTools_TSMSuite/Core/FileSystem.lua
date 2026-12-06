-- RoboToolsCore, back end: the Suite's file system (ADR 0012, amended 2026-12-06; ADR 0013). An item is a file, a
-- group is a folder that holds files and other groups, and a flag is an attribute (Robot's model, 2026-12-05). Every
-- module asks here what an item is and where it sits, so they can't disagree, and later the Flag Editor reads the
-- same values by name (FileSystem.Get).
--
-- Groups. One kind (Robot 2026-12-06, UAT 1q): the Suite's groups ARE TSM's groups. Every change (a new group, a
-- rename, a move, a delete, an item in or out, Do Not Sell) shows at once and reaches TSM only at Confirm & Reload,
-- through the Core groups service (Core/TSM/Moves.lua: one batch, backup first, Cancel). There are no RoboTools-only
-- folders any more; the ones an earlier build saved become waiting new groups (FileSystem.Upgrade).
-- Files. An item is in at most one group (TSM's own rule); moving it replaces its group.
-- Attributes. A group's attribute covers every file and group under it. Do Not Sell (`dns`) on any group, at any
-- level, makes everything under it DNS (the Verdict keeps it). Our groups and TSM's are 1:1, so every Confirm &
-- Reload makes TSM's operations match: a DNS group and the ones in it have none (TSM does nothing with their
-- items), and a group that stops being DNS gets back what it had (ADR 0013). The hand-set file attributes
-- are the DNS and Equipment lists (Core.DoNotSell, Core.EquipmentList); the game's own facts about an item
-- (Core.Item.Info) are its hidden Blizzard layer.
--
-- Where it's saved is the Suite's call (Core.UseFileSystemStore, global.fileSystem, account-wide like the DNS list):
--   attrs   = { [group path] = { dns = true } }  group attributes, under the path as shown (a waiting rename takes
--             them along at once; a Cancel brings them back, TSM.OnWaitingCancelled)
--   folders = { [path] = true }, files = { [item key] = path }  an earlier build's RoboTools-only folders, read only
--             by FileSystem.Upgrade until TSM has them as groups
--   dnsGroupMarked = true once TSM's top-level DNS group got the dns attribute (FileSystem.Upgrade, once)
-- Nothing in here prints: a call that can't do it returns why (the module that asked says it in chat).

local _, ns = ...
local Core = ns.Core
local TSM, Item = Core.TSM, Core.Item

local FileSystem = {}
Core.FileSystem = FileSystem

local NOT_LOADED = "The Suite's settings aren't loaded. Nothing was changed."
local GONE = "That group isn't there any more."
FileSystem.DNS_ATTR = "dns" -- the Do Not Sell attribute's name
FileSystem.SEPARATOR = TSM.GROUP_SEPARATOR

local getStore -- fn() -> the saved table above, or nil
local listeners = {} -- called after a group, a file's group or an attribute changed

-- The Suite offers where the file system is saved (called once when the Suite loads; Core.UseMovesStore's pattern)
---@param get fun(): table|nil
function Core.UseFileSystemStore(get)
  getStore = get
end

-- fn() runs after the file system changed (RT Bags and the sidebar redraw)
---@param fn fun()
function FileSystem.OnChanged(fn)
  listeners[#listeners + 1] = fn
end

local function Changed()
  for _, fn in ipairs(listeners) do Core.SafeCall(FileSystem, "redrawing after your groups changed", fn) end
end

local function Store()
  local saved = getStore and getStore()
  if type(saved) ~= "table" then return nil end
  if type(saved.attrs) ~= "table" then saved.attrs = {} end
  return saved
end

-- ============================================================================
-- Paths
-- ============================================================================

-- The group a path sits in ("Mats`Herbs" -> "Mats"; a top-level one's is "")
---@param path string
---@return string
function FileSystem.Parent(path)
  return TSM.ParentGroup(path)
end

-- A path's last level, its name
---@param path string
---@return string
function FileSystem.Name(path)
  local levels = TSM.GroupLevels(path)
  return levels[#levels] or ""
end

-- Whether `path` is `folder` itself or inside it
local function IsUnder(path, folder)
  return type(path) == "string" and (path == folder or path:sub(1, #folder + 1) == folder .. FileSystem.SEPARATOR)
end
FileSystem.IsUnder = IsUnder

-- Every attribute saved under `from` (the group and the ones in it) moves to `to`'s place
local function RepathAttrs(store, from, to)
  local attrs = {}
  for path, values in pairs(store.attrs) do attrs[TSM.MovePath(path, from, to) or path] = values end
  store.attrs = attrs
end

-- A Cancel took waiting renames and moves back: their groups' attributes go back with them
TSM.OnWaitingCancelled(function(unmove)
  local store = Store()
  if not store or not next(store.attrs) then return end
  local attrs = {}
  for path, values in pairs(store.attrs) do attrs[unmove(path)] = values end
  store.attrs = attrs
  Changed()
end)

-- ============================================================================
-- Groups
-- ============================================================================

-- Every group's path, as shown now (TSM's groups with the waiting changes)
---@return string[]
function FileSystem.FolderPaths()
  return TSM.GroupPaths()
end

-- Whether there's a group at this path (anyCase = whatever its letter case)
---@param path string|nil
---@param anyCase boolean|nil
---@return boolean
function FileSystem.Exists(path, anyCase)
  return type(path) == "string" and path ~= "" and TSM.GroupExists(path, anyCase)
end

-- The group tree, for a file browser (UI.GroupTree draws it): { name, path, children } nodes, a-z at every level,
-- each with what its columns show: isDNS (its own Do Not Sell or a group's above it), ownDNS, synced (nothing about
-- it waits for Confirm & Reload) and itemCount (its own items in TSM, not its subgroups'). withFiles: each group's
-- children start with the items you own in it (TSM.OwnedItems, plus any item with a waiting move), a-z, one per item,
-- then its subgroups:
-- { isFile = true, itemString, path = its group, name, link, isDNS, synced, children = {} }.
---@param withFiles boolean|nil
---@return table[] nodes the top-level groups
function FileSystem.Tree(withFiles)
  local tree, counts = TSM.GroupTree(), TSM.GroupItemCounts()
  local files = {} -- [group path] = its file nodes
  if withFiles then
    local items = TSM.OwnedItems()
    for itemString in pairs(TSM.WaitingMoves()) do items[itemString] = true end
    for itemString in pairs(items) do
      local folder = FileSystem.FolderOf(itemString)
      if folder then
        local info = Item.Info(itemString) or {}
        local list = files[folder] or {}
        files[folder] = list
        list[#list + 1] = { isFile = true, itemString = itemString, path = folder, children = {},
          name = info.name or itemString, link = info.link, isDNS = FileSystem.IsDNS(itemString),
          synced = TSM.WaitingMove(itemString) == nil }
      end
    end
  end
  local function Decorate(nodes)
    for _, node in ipairs(nodes) do
      Decorate(node.children)
      node.ownDNS = FileSystem.FolderAttr(node.path, FileSystem.DNS_ATTR) ~= nil
      node.isDNS = FileSystem.InheritedAttr(node.path, FileSystem.DNS_ATTR) ~= nil
      node.synced = FileSystem.IsSynced(node.path)
      node.itemCount = counts[node.path] or 0
      local list = files[node.path]
      if list then
        -- (a group's own items first, then its subgroups, like Explorer: UAT 1r N6)
        table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
        for _, group in ipairs(node.children) do list[#list + 1] = group end
        node.children = list
      end
    end
  end
  Decorate(tree)
  return tree
end

-- Whether TSM has everything the Suite shows for this group (nothing about it waits for Confirm & Reload)
---@param path string
---@return boolean
function FileSystem.IsSynced(path)
  return not TSM.GroupHasWaiting(path)
end

-- Makes a group inside `parent` ("" or nil = the top level), waiting for Confirm & Reload (backup first). name can
-- name several levels ("Food > Fish"). Returns the new path, or nil + why not.
---@param name string
---@param parent string|nil
---@return string|nil path, string|nil why
function FileSystem.NewFolder(name, parent)
  parent = parent or ""
  if parent ~= "" and not FileSystem.Exists(parent) then
    return nil, "The group it was going into isn't there any more."
  end
  local path, why = TSM.AddWaitingGroup(name, parent)
  if path then Changed() end
  return path, why
end

-- Renames a group (everything in it keeps its place in it), waiting like a move. Returns the new path, or nil + why.
---@param path string
---@param name string the new name
---@return string|nil path, string|nil why
function FileSystem.RenameFolder(path, name)
  local store = Store()
  if not store then return nil, NOT_LOADED end
  local newPath, why = TSM.RenameWaitingGroup(path, name)
  if not newPath then return nil, why end
  RepathAttrs(store, path, newPath)
  Changed()
  return newPath
end

-- Moves a group inside another (toParent = "" for the top level), waiting like every change. Returns the new path,
-- or nil + why not.
---@param path string
---@param toParent string
---@return string|nil path, string|nil why
function FileSystem.MoveFolder(path, toParent)
  local store = Store()
  if not store then return nil, NOT_LOADED end
  local newPath, why = TSM.MoveWaitingGroup(path, toParent)
  if not newPath then return nil, why end
  RepathAttrs(store, path, newPath)
  Changed()
  return newPath
end

-- Whether a group could be moved inside another (nothing changes). Returns the new path, or nil + why not.
---@param path string
---@param toParent string
---@return string|nil path, string|nil why
function FileSystem.CheckMoveFolder(path, toParent)
  return TSM.CheckGroupMove(path, toParent)
end

-- Deletes a group and the groups in it, waiting for Confirm & Reload: their items go up to the group above (out of
-- every group at the top level), the way TSM's Groups page deletes. Its attributes stay saved until then, so a
-- Cancel brings it back as it was. Returns true, or false + why not.
---@param path string
---@return boolean deleted, string|nil why
function FileSystem.DeleteFolder(path)
  if not FileSystem.Exists(path) then return false, GONE end
  local deleted, why = TSM.DeleteWaitingGroup(path)
  if deleted then Changed() end
  return deleted, why
end

-- ============================================================================
-- Attributes
-- ============================================================================

-- A group's own attribute (nil when it doesn't set it)
---@param path string
---@param name string
---@return any
function FileSystem.FolderAttr(path, name)
  local store = Store()
  local attrs = store and store.attrs[path]
  return attrs and attrs[name] or nil
end

-- Sets (or clears, value nil / false) a group's attribute. A Do Not Sell change is also a waiting change (backup
-- first): at Confirm & Reload TSM's operations come off the group and the groups in it, or come back when it's
-- turned off (TSM.SyncGroupOperations). Returns true, or false + why not.
---@param path string
---@param name string
---@param value any
---@return boolean, string|nil
function FileSystem.SetFolderAttr(path, name, value)
  local store = Store()
  if not store then return false, NOT_LOADED end
  if not FileSystem.Exists(path) then return false, GONE end
  if value == false then value = nil end
  if name == FileSystem.DNS_ATTR and (FileSystem.FolderAttr(path, name) ~= nil) ~= (value ~= nil) then
    local _, why = TSM.MarkDNSChanged(path)
    if why then return false, why end
  end
  local attrs = store.attrs[path] or {}
  attrs[name] = value
  store.attrs[path] = next(attrs) and attrs or nil
  Changed()
  return true
end

-- The attribute a group has, its own or from a group above it (the nearest one that sets it), and the group that
-- set it
---@param path string|nil
---@param name string
---@return any value, string|nil from
function FileSystem.InheritedAttr(path, name)
  local store = Store()
  if not store or type(path) ~= "string" or path == "" or not next(store.attrs) then return nil end
  local walk = path
  while walk ~= "" do
    local attrs = store.attrs[walk]
    if attrs and attrs[name] ~= nil then return attrs[name], walk end
    walk = FileSystem.Parent(walk)
  end
  return nil
end

-- ============================================================================
-- Files
-- ============================================================================

-- An item's key, the one it's filed under everywhere (Core.Item.Key)
FileSystem.Key = Item.Key

-- The group an item is in as shown now (a waiting move counts), or nil when it's in none
---@param itemString string|nil
---@return string|nil
function FileSystem.FolderOf(itemString)
  if type(itemString) ~= "string" then return nil end
  return TSM.GroupPath(itemString)
end

-- Moves an item (TSM item string) into a group, or out of every group (path nil): a waiting move, backed up first.
-- Returns true when something changed, false when it was there already, or false + why not.
---@param itemString string
---@param path string|nil
---@param link string|nil kept for the after-reload message
---@return boolean changed, string|nil why
function FileSystem.Move(itemString, path, link)
  local changed, why = TSM.AssignGroup(itemString, path, link)
  if why then return false, why end
  if changed then Changed() end
  return changed
end

-- Every write into TSM makes its operations match Do Not Sell, group by group: this is the answer it reads
TSM.SetDNSCheck(function(path)
  return FileSystem.InheritedAttr(path, FileSystem.DNS_ATTR) ~= nil
end)

-- Whether an item is Do Not Sell: on the DNS list, or in a group (or under one) with Do Not Sell on
---@param itemString string|nil
---@return boolean
function FileSystem.IsDNS(itemString)
  if Core.DoNotSell.IsDNS(itemString) then return true end
  local store = Store()
  if not store or not next(store.attrs) then return false end
  return FileSystem.InheritedAttr(FileSystem.FolderOf(itemString), FileSystem.DNS_ATTR) and true or false
end

-- ============================================================================
-- The one record and the one read
-- ============================================================================

-- Everything the Suite knows about an item, in one record. facts = what only the bag slot knows ({ isBound, inSet,
-- isQuest, isKey, itemID }), when the caller has a slot; left out, they're false. Returns
-- { key, itemString, folder, grouped, isDNS, dnsFrom (the group that made it DNS, nil = the list or none),
-- isEquipment, isBound, inSet, isQuest, isKey, info (the game's facts, Core.Item.Info; hidden, readable), verdict }.
---@param itemString string
---@param facts table|nil
---@return table
function FileSystem.Stat(itemString, facts)
  facts = facts or {}
  local folder = FileSystem.FolderOf(itemString)
  local onList = Core.DoNotSell.IsDNS(itemString)
  local _, dnsFrom = FileSystem.InheritedAttr(folder, FileSystem.DNS_ATTR)
  local record = {
    key = Item.Key(itemString), itemString = itemString, folder = folder, grouped = folder ~= nil,
    isDNS = onList or dnsFrom ~= nil, dnsFrom = not onList and dnsFrom or nil,
    isEquipment = Core.EquipmentList.Has(itemString) or facts.inSet and true or false,
    isBound = facts.isBound and true or false, inSet = facts.inSet and true or false,
    isQuest = facts.isQuest and true or false, isKey = facts.isKey and true or false,
    info = Item.Info(itemString) or {},
  }
  record.verdict = Core.Verdict.For({ itemString = itemString, itemID = facts.itemID, isBound = record.isBound,
    inSet = record.inSet, isQuest = record.isQuest, isKey = record.isKey })
  return record
end

-- The names FileSystem.Get answers from the record itself ("key" is a Key item; "id" the item's own key) ...
local RECORD_NAMES = { id = "key", folder = "folder", grouped = "grouped", dns = "isDNS", equipment = "isEquipment",
  bound = "isBound", set = "inSet", quest = "isQuest", key = "isKey" }
FileSystem.RECORD_NAMES = RECORD_NAMES
-- ... and from the game's facts (record.info); any other name is read as a TSM source
local INFO_NAMES = { name = "name", quality = "quality", itemlevel = "itemLevel", requiredlevel = "requiredLevel",
  itemtype = "itemType", itemsubtype = "itemSubType", stacksize = "stackSize", equiploc = "equipLoc",
  sellprice = "sellPrice", classid = "classID", subclassid = "subclassID", bindtype = "bindType",
  expansionid = "expansionID" }
FileSystem.INFO_NAMES = INFO_NAMES

-- One value for an item, by name: a record field ("folder", "dns", "equipment", "bound", "quest", "key", ...), one
-- of the game's facts ("quality", "itemlevel", "sellprice", ...), the verdict ("verdict" = its kind), or any TSM
-- source ("dbmarket", "rtauction": its value, nil when TSM has none). The variable read the Flag Editor builds on.
---@param itemString string
---@param name string
---@param facts table|nil
---@return any
function FileSystem.Get(itemString, name, facts)
  if type(name) ~= "string" or name == "" then return nil end
  local lower = name:lower()
  if lower == "verdict" then return FileSystem.Stat(itemString, facts).verdict.kind end
  if RECORD_NAMES[lower] then return FileSystem.Stat(itemString, facts)[RECORD_NAMES[lower]] end
  if INFO_NAMES[lower] then
    local info = Item.Info(itemString)
    return info and info[INFO_NAMES[lower]]
  end
  return TSM.PriceValue(name, itemString)
end

-- ============================================================================
-- Upgrade: what an earlier build saved (called at login, after the last session's moves are TSM's)
-- ============================================================================

-- Turns an earlier build's RoboTools-only folders into waiting new groups and their items into waiting moves
-- (Robot 2026-12-06: one kind of group), and gives TSM's top-level DNS group the Do Not Sell attribute once. A
-- folder TSM has as a group by now (a Confirm & Reload wrote it) is forgotten, and so is an item already in it;
-- the rest waits again at every login until then (a reload without Confirm & Reload cancels them). Returns how many
-- groups and item moves wait because of it.
---@return integer
function FileSystem.Upgrade()
  local store = Store()
  if not store then return 0 end
  local dnsGroup = Core.Config.DNS_GROUP
  if not store.dnsGroupMarked and TSM.GroupExists(dnsGroup) then
    store.attrs[dnsGroup] = store.attrs[dnsGroup] or {}
    store.attrs[dnsGroup][FileSystem.DNS_ATTR] = true
    store.dnsGroupMarked = true
  end
  local folders = type(store.folders) == "table" and store.folders or {}
  local files = type(store.files) == "table" and store.files or {}
  local paths, queued = {}, 0
  for path in pairs(folders) do paths[#paths + 1] = path end
  table.sort(paths) -- (a folder before the ones in it)
  local wasThere = {} -- (checked before any is made: right after login nothing else waits)
  for _, path in ipairs(paths) do wasThere[path] = TSM.GroupExists(path) end
  for _, path in ipairs(paths) do
    if wasThere[path] then
      folders[path] = nil
    elseif TSM.AddWaitingGroup(TSM.FormatGroup(path), "") then
      queued = queued + 1
    end
  end
  for key, path in pairs(files) do
    if type(path) ~= "string" or TSM.CurrentGroup(key) == path then
      files[key] = nil
    elseif TSM.GroupExists(path) and TSM.AssignGroup(key, path) then
      queued = queued + 1
    end
  end
  store.folders = next(folders) and folders or nil
  store.files = next(files) and files or nil
  if queued > 0 then Changed() end
  return queued
end
