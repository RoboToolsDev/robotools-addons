-- RoboToolsCore, back end: the Suite's file system. An item is a file, a group is a folder that holds files and
-- other groups, and a flag is an attribute. Every module asks here what an item is and where it sits, so they can't
-- disagree, and the Flag Editor reads the same values by name (FileSystem.Get).
--
-- Groups. The Suite's groups ARE TSM's groups: TSM is the disk, our windows are views of it. Every change made here
-- (a new group, rename, move, delete, an item in or out, Do Not Sell) shows at once and reaches TSM only at Sync
-- (Core/Engine/TSM/Moves.lua: one batch, backup first, Cancel).
-- Files. An item is in at most one group (TSM's own rule). Attributes: a group's covers every file and group under it
-- until a deeper group answers. Do Not Sell is not one of them: it is read from TSM's operations, and a click on it
-- here is an edit that waits for Sync like the rest (Core/Engine/FileSystem/DNS.lua has it all, an item's Do Not Sell
-- included). The hand-set file attribute is the Equipment list; the game's own facts (Core.Item.Info) are an item's
-- Blizzard layer. What an earlier build saved (its own folders, the hand-set Do Not Sell list) is read only by the
-- upgrade, Core/Engine/FileSystem/Upgrade.lua.
--
-- Where it's saved is the Suite's call (Core.UseFileSystemStore, global.fileSystem, account-wide):
--   groupAttrs = { [TSM profile] = { [group path] = { dnsRole = "equipment" } } }  group attributes, per TSM profile
--             (a group in one profile never takes a job from a same-named group in another), under the path
--             as shown (a waiting rename takes them along at once; a Cancel brings them back in the batch's profile,
--             TSM.OnWaitingCancelled)
--   attrs   = what an earlier build saved for the whole account, the same shape without the profile: handed out to the
--             profiles once (Core/Engine/FileSystem/JobUpgrade.lua), then gone; until then every profile reads it,
--             as before.
--             An earlier build also saved `dns` here: the Suite's settings upgrade moved those out, into dnsBefore
--   jobsHeld = { [TSM profile] = that table } a profile TSM couldn't read at the hand-out keeps its share here (and
--             reads it) until it can
--   dnsBefore = those saved Do Not Sell settings, held until each is compared with TSM once per TSM profile
--             (Core/Engine/FileSystem/DNSUpgrade.lua says what it holds); gone once every profile is done
--   profilesSeen = the TSM profiles listed at the last check, to tell a renamed or copied one (Core/Engine/
--             ProfileMatch.lua says what it holds)
--   folders, files: an earlier build's RoboTools-only folders, read only by Upgrade
-- Nothing in here prints: a call that can't do it returns why (the module that asked says it in chat).

local _, ns = ...
local Core = ns.Core
local TSM, Item = Core.TSM, Core.Item

local FileSystem = {}
Core.FileSystem = FileSystem

local NOT_LOADED, GONE = Core.Config.WHY_NOT_LOADED, Core.Config.WHY_GROUP_GONE
local PARENT_GONE = Core.Config.WHY_PARENT_GONE
local NOT_AN_ATTR = "Do Not Sell isn't a saved group setting." -- (SetFolderAttr's answer for the retired name)
local NO_PROFILE = "TSM can't say which profile is in use. Nothing was changed." -- (a job is saved per TSM profile)
FileSystem.DNS_ATTR = "dns" -- the name Do Not Sell had as a saved attribute: the two calls that save one refuse it
FileSystem.ROLE_ATTR = "dnsRole" -- a group's job inside the DNS tree: "root", "equipment", "quest" or "key" (DNSGroup)
FileSystem.DNS_BLIZZARD = "blizzard" -- DNSFrom's answer for an item Blizzard makes DNS (no group needed)

local getStore -- fn() -> the saved table above, or nil
-- told after a group, a file's group or an attribute changed
local listeners = Core.Listeners.New(FileSystem, "redrawing after your groups changed")

-- The Suite offers where the file system is saved (called once when the Suite loads; Core.UseMovesStore's pattern)
---@param get fun(): table|nil
function Core.UseFileSystemStore(get)
  getStore = get
end

-- fn() runs after the file system changed (RT Bags and the sidebar redraw)
---@param fn fun()
function FileSystem.OnChanged(fn)
  listeners.Add(fn)
end

local function Changed()
  -- (Core/Engine/FileSystem/DNS.lua, loaded next: what it kept of the groups' Do Not Sell is read again)
  if FileSystem.ClearInferred then FileSystem.ClearInferred() end
  listeners.Tell()
end

local function Store()
  local saved = getStore and getStore()
  if type(saved) ~= "table" then return nil end
  return saved
end

-- A TSM profile's group attributes, { [group path] = { dnsRole } } (profile nil = the one in use). make = made when
-- missing, for a write. nil while the Suite's settings aren't ready, or TSM can't name the profile (nothing is ever
-- saved under no name). Until an earlier build's account-wide table is handed out (FileSystem.UpgradeJobs, the first
-- read once TSM lists its profiles), every profile reads that one table, as it did: a login step that reads jobs
-- before TSM can list its profiles must not see none. A profile TSM couldn't read at the hand-out reads its held share.
local function JobsOf(profile, make)
  local store = Store()
  if not store then return nil end
  if store.attrs ~= nil and FileSystem.UpgradeJobs then FileSystem.UpgradeJobs() end
  if type(store.attrs) == "table" then return store.attrs end
  local name = TSM.ProfileName(profile)
  if name == "" then return nil end
  local held = type(store.jobsHeld) == "table" and store.jobsHeld[name]
  if type(held) == "table" and FileSystem.UpgradeJobs and TSM.ProfileTable("groups", name) then
    FileSystem.UpgradeJobs() -- (TSM can read that profile now: its share is handed out before anything reads it)
    held = type(store.jobsHeld) == "table" and store.jobsHeld[name]
  end
  if type(held) == "table" then return held end
  if type(store.groupAttrs) ~= "table" then
    if not make then return nil end
    store.groupAttrs = {}
  end
  local jobs = store.groupAttrs[name]
  if type(jobs) ~= "table" then
    if not make then return nil end
    jobs = {}
    store.groupAttrs[name] = jobs
  end
  return jobs
end

-- Every attribute in that table moves to the path where(path) gives it, in place (the table stays the one saved)
local function Repath(jobs, where)
  local moved = {}
  for path, values in pairs(jobs) do moved[where(path) or path] = values end
  for path in pairs(jobs) do jobs[path] = nil end
  for path, values in pairs(moved) do jobs[path] = values end
end
FileSystem.parts = { Store = Store, Changed = Changed } -- (what Core/Engine/FileSystem/Upgrade.lua takes at its top)

-- A small table the file system keeps beside its attributes for a core piece of its own (Core.DNSGroup keeps what it
-- has offered and built here), made when first asked. nil until the Suite's settings are ready.
---@param name string
---@return table|nil
function FileSystem.Section(name)
  local store = Store()
  if not store then return nil end
  if type(store[name]) ~= "table" then store[name] = {} end
  return store[name]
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
  local levels = TSM.PlainLevels(path)
  return levels[#levels] or ""
end

FileSystem.IsUnder = TSM.IsUnder -- (path, folder): whether `path` is `folder` itself or inside it

-- Every attribute saved under `from` (the group and the ones in it) moves to `to`'s place, in the profile in use
local function RepathAttrs(from, to)
  local jobs = JobsOf()
  if jobs then Repath(jobs, function(path) return TSM.MovePath(path, from, to) end) end
end

-- A group renamed in TSM keeps its attributes, and the groups in it theirs, in the profile in use (Core.Sync matched
-- the old path to the new)
---@param from string
---@param to string
function FileSystem.CarryAttrs(from, to)
  local store = Store()
  if not store or type(from) ~= "string" or type(to) ~= "string" or from == to then return end
  RepathAttrs(from, to)
  -- (Core/Engine/FileSystem/DNSUpgrade.lua, loaded later: an earlier build's Do Not Sell setting it holds follows)
  if FileSystem.CarryDNSUpgrade then FileSystem.CarryDNSUpgrade(from, to) end
end

-- TSM's groups changed under us (an edit made in TSM, or a Cancel): what was kept is forgotten and the views redraw
function FileSystem.Refresh()
  Changed()
end

-- A Cancel took waiting renames and moves back: their groups' attributes go back with them, in the profile the batch
-- was made in (whichever profile TSM is on now)
TSM.OnWaitingCancelled(function(unmove, profile)
  local jobs = JobsOf(profile)
  if not jobs or not next(jobs) then return end
  Repath(jobs, unmove)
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
  return TSM.GroupExists(path, anyCase)
end

-- The items the tree lists: { [item string] = a link to it, or true }: what is in your bags now, keyring included, plus
-- every item whose move waits for Sync, wherever it is, so a change can be seen until TSM has it. (Everything every
-- character owns would bury what is in the bags.)
local function TreeItems()
  local items, listed = {}, {} -- listed[a waiting move] = its item is in the bags, under the bags' own item string
  for _, entry in ipairs(Core.Bags.Read("bags").entries) do
    local itemString = TSM.ItemString(entry.link)
    if itemString then
      items[itemString] = entry.link
      local move = TSM.WaitingMove(itemString)
      if move then listed[move] = true end
    end
  end
  for itemString, move in pairs(TSM.WaitingMoves()) do
    if not listed[move] then items[itemString] = move.link or true end
  end
  return items
end

local NAME_LOADING = "Loading..." -- an item the game hasn't told us the name of yet

-- The group tree, for a file browser (UI.GroupTree draws it): { name, path, children } nodes in TSM's order,
-- each with what its columns show: isDNS (FileSystem.IsDNSGroup), ownDNS (the group itself makes it so, not a
-- waiting edit on a group above), synced (nothing about
-- it or its branch waits for Sync, a subgroup deleted or moved away included; ownSynced = the group alone) and
-- itemCount (its items in TSM, its
-- subgroups' included; ownItemCount = the group alone). withFiles: each group's
-- children start with the items of it in your bags right now (plus any item with a waiting move), a-z, one per item,
-- then its subgroups:
-- { isFile = true, itemString, path = its group, name, link, isDNS, dnsFrom (FileSystem.DNSFrom), synced,
-- children = {} }. nodes.loading = { [item ID] = true } for each item the game hasn't told the name of yet (nil when
-- none): the caller draws again once it has.
-- Every node has kind: equipment, quest, key or nil (FileSystem.KindOf, Core/Engine/DNSGroup.lua),
-- and groupType: its group's type, GroupTypeInfo's key (FileSystem.GroupTypeOf, Core/Engine/DNSGroup.lua).
---@param withFiles boolean|nil
---@return table[] nodes the top-level groups
function FileSystem.Tree(withFiles)
  local tree, counts, left = TSM.GroupTree(), TSM.GroupItemCounts(), TSM.WaitingLeftParents()
  local files, loading = {}, {} -- files[group path] = its file nodes
  if withFiles then
    for itemString, link in pairs(TreeItems()) do
      local folder = FileSystem.FolderOf(itemString)
      -- (a grey item is junk by Blizzard's own quality, whatever its group: never a row here)
      if folder and not Item.IsJunk(itemString) then
        local info = Item.Info(itemString) or {}
        local name = info.name or Item.LinkName(link)
        if not name then loading[Item.ItemID(itemString) or itemString] = true end
        local list = files[folder] or {}
        files[folder] = list
        local isDNS, dnsFrom = FileSystem.DNSFrom(itemString)
        list[#list + 1] = { isFile = true, itemString = itemString, path = folder, children = {},
          name = name or NAME_LOADING, link = info.link or (name and link) or nil,
          isDNS = isDNS, dnsFrom = dnsFrom,
          synced = TSM.WaitingMove(itemString) == nil, kind = FileSystem.KindOf and FileSystem.KindOf(folder),
          groupType = FileSystem.GroupTypeOf and FileSystem.GroupTypeOf(folder) }
      end
    end
  end
  local function Decorate(nodes)
    for _, node in ipairs(nodes) do
      Decorate(node.children)
      local isDNS, from = FileSystem.IsDNSGroup(node.path)
      node.isDNS, node.ownDNS = isDNS, isDNS and from == node.path
      node.ownSynced, node.ownItemCount = FileSystem.IsSynced(node.path), counts[node.path] or 0
      -- (like a folder: a change waiting anywhere under a group grays its mark, and its count is its whole branch.
      -- Its subgroups are done already and are all its children here; an item's own waiting move already shows in
      -- the group it moves into or out of; a subgroup deleted or moved away is no child any more, so the group it
      -- left is asked for)
      node.synced, node.itemCount = node.ownSynced and not left[node.path], node.ownItemCount
      for _, group in ipairs(node.children) do
        node.synced = node.synced and group.synced
        node.itemCount = node.itemCount + group.itemCount
      end
      node.kind = FileSystem.KindOf and FileSystem.KindOf(node.path)
      node.groupType = FileSystem.GroupTypeOf and FileSystem.GroupTypeOf(node.path)
      local list = files[node.path]
      if list then
        -- (a group's own items first, then its subgroups, the way a file explorer lists a folder)
        table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
        for _, group in ipairs(node.children) do list[#list + 1] = group end
        node.children = list
      end
    end
  end
  Decorate(tree)
  tree.loading = next(loading) and loading or nil
  return tree
end

-- One group's node of that tree (its groups only, no items), or nil when there's no group at this path
---@param path string
---@return table|nil node
function FileSystem.TreeNode(path)
  local function Find(nodes)
    for _, node in ipairs(nodes) do
      local found = node.path == path and node or Find(node.children)
      if found then return found end
    end
  end
  return Find(FileSystem.Tree())
end

-- Whether TSM has everything the Suite shows for this group (nothing about it waits for Sync)
---@param path string
---@return boolean
function FileSystem.IsSynced(path)
  return not TSM.GroupHasWaiting(path)
end

-- Makes a group inside `parent` ("" or nil = the top level), waiting for Sync (backup first). name can
-- name several levels ("Food > Fish"). Returns the new path, or nil + why not.
---@param name string
---@param parent string|nil
---@return string|nil path, string|nil why
function FileSystem.NewFolder(name, parent)
  parent = parent or ""
  if parent ~= "" and not FileSystem.Exists(parent) then
    return nil, PARENT_GONE
  end
  local path, why = TSM.AddWaitingGroup(name, parent)
  if path then Changed() end
  return path, why
end

-- Renames a group (everything in it keeps its place in it), waiting like a move. Returns the new path, or nil + why.
---@param path string
---@param name string the new name
---@param exact boolean|nil the name is the whole level, number too (the order's numbering, Core/Engine/OrderPlan.lua)
---@return string|nil path, string|nil why
function FileSystem.RenameFolder(path, name, exact)
  local store = Store()
  if not store then return nil, NOT_LOADED end
  local newPath, why = TSM.RenameWaitingGroup(path, name, exact)
  if not newPath then return nil, why end
  RepathAttrs(path, newPath)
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
  RepathAttrs(path, newPath)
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

-- Deletes a group and the groups in it, waiting for Sync: their items go up to the group above (out of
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

-- A group's own attribute (nil when it doesn't set it), in the TSM profile in use or the one given
---@param path string
---@param name string
---@param profile string|nil
---@return any
function FileSystem.FolderAttr(path, name, profile)
  local jobs = JobsOf(profile)
  local attrs = jobs and jobs[path]
  if type(attrs) == "table" then return attrs[name] end
  return nil
end

-- Saves one attribute of a group as it is, in that profile (a group left with no attribute isn't kept in the table)
-- (true when saved, or when there was nothing to clear; false when TSM can't name the profile it belongs to)
local function SaveAttr(path, name, value, profile)
  local jobs = JobsOf(profile, value ~= nil)
  if not jobs then return value == nil and TSM.ProfileName(profile) ~= "" end
  local attrs = type(jobs[path]) == "table" and jobs[path] or {}
  attrs[name] = value
  jobs[path] = next(attrs) and attrs or nil
  return true
end

-- Saves a group's attribute with no check and nothing queued, for a group TSM gets in the same write (the shape
-- written straight into a profile: the group is there after the reload; the take-back). Everything else uses
-- SetFolderAttr. profile = the TSM profile it belongs to (nil = the one in use).
---@param path string
---@param name string
---@param value any
---@param profile string|nil
function FileSystem.SaveFolderAttr(path, name, value, profile)
  if name == FileSystem.DNS_ATTR then return end -- (not an attribute any more: nothing saves it)
  SaveAttr(path, name, value, profile)
end

-- A TSM profile's copy (Core.DNSGroup.CopyProfile) gets a copy of what the file system saves for the profile's
-- groups: their jobs, and an earlier build's Do Not Sell settings held there (Core/Engine/FileSystem/DNSUpgrade.lua),
-- so a group in the copy is ours, or kept, exactly as in the profile it came from. `from` keeps its own. While an
-- earlier build's account-wide jobs aren't handed out yet there is nothing to copy: every profile reads that one table.
---@param from string the TSM profile copied
---@param to string its copy
function FileSystem.CopyJobs(from, to)
  local store = Store()
  if not store or type(from) ~= "string" or type(to) ~= "string" or from == to then return end
  local jobs = JobsOf(from)
  if type(store.attrs) ~= "table" then
    if type(store.groupAttrs) ~= "table" then store.groupAttrs = {} end
    store.groupAttrs[to] = jobs and Core.Copy(jobs) or nil
  end
  local held = store.dnsBefore
  if type(held) == "table" and type(held.profiles) == "table" and type(held.profiles[from]) == "table" then
    held.profiles[to] = Core.Copy(held.profiles[from])
  end
end

-- Sets (or clears, value nil / false) a group's attribute. Returns true, or false + why not. Do Not Sell isn't
-- one (FileSystem.SetDNS, FileSystem/DNS.lua: an edit that waits for Sync), so that name is refused.
---@param path string
---@param name string
---@param value any
---@return boolean, string|nil
function FileSystem.SetFolderAttr(path, name, value)
  if name == FileSystem.DNS_ATTR then return false, NOT_AN_ATTR end
  local store = Store()
  if not store then return false, NOT_LOADED end
  if not FileSystem.Exists(path) then return false, GONE end
  if value == false then value = nil end
  if not SaveAttr(path, name, value) then return false, NO_PROFILE end
  Changed()
  return true
end

-- The attribute a group has, its own or from a group above it (the nearest one that sets it), and the group that
-- set it, in the TSM profile in use or the one given
---@param path string|nil
---@param name string
---@param profile string|nil
---@return any value, string|nil from
function FileSystem.InheritedAttr(path, name, profile)
  if type(path) ~= "string" or path == "" then return nil end
  local jobs = JobsOf(profile)
  if not jobs or not next(jobs) then return nil end
  local walk = path
  while walk ~= "" do
    local attrs = jobs[walk]
    if type(attrs) == "table" and attrs[name] ~= nil then return attrs[name], walk end
    walk = FileSystem.Parent(walk)
  end
  return nil
end

-- ============================================================================
-- Files
-- ============================================================================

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
  local refused = path and FileSystem.RefuseItems and FileSystem.RefuseItems(path) -- (a blank shape group: DNSGroup)
  if refused then return false, refused end
  local changed, why = TSM.AssignGroup(itemString, path, link)
  if why then return false, why end
  if changed then Changed() end
  return changed
end

-- ============================================================================
-- The one record and the one read
-- ============================================================================

-- Everything the Suite knows about an item, in one record. facts = what only the bag slot knows ({ isBound, inSet,
-- isQuest, isKey, itemID, quality }: Core.Bags.FactsOf for a bag copy), when the caller has a slot; left out, they're
-- false. Returns
-- { key, itemString, folder, grouped, isDNS, dnsFrom (FileSystem.DNS_BLIZZARD, the group that made it DNS, or nil),
-- isEquipment, isBound, inSet, isQuest, isKey, info (the game's facts, Core.Item.Info), suggest (Suggest.For's) }.
---@param itemString string
---@param facts table|nil
---@return table
function FileSystem.Stat(itemString, facts)
  facts = facts or {}
  local folder = FileSystem.FolderOf(itemString)
  local isDNS, dnsFrom = FileSystem.DNSFrom(itemString, facts.isBound)
  local record = {
    key = Item.Key(itemString), itemString = itemString, folder = folder, grouped = folder ~= nil,
    isDNS = isDNS, dnsFrom = dnsFrom,
    isEquipment = Core.EquipmentList.Has(itemString) or facts.inSet and true
      or Core.DNSGroup.ItemRole(itemString) == "equipment" or false,
    isBound = facts.isBound and true or false, inSet = facts.inSet and true or false,
    isQuest = facts.isQuest and true or false, isKey = facts.isKey and true or false,
    info = Item.Info(itemString) or {},
  }
  record.suggest = Core.Suggest.For(itemString, { itemID = facts.itemID, isBound = record.isBound,
    inSet = record.inSet, isQuest = record.isQuest, isKey = record.isKey, quality = facts.quality })
  return record
end

-- The names FileSystem.Get answers from the record itself ("key" is a Key item; "id" the item's own key) ...
local RECORD_NAMES = { id = "key", folder = "folder", grouped = "grouped", dns = "isDNS", equipment = "isEquipment",
  bound = "isBound", set = "inSet", quest = "isQuest", key = "isKey" }
FileSystem.RECORD_NAMES = RECORD_NAMES
-- ... and from the game's facts (record.info); any other name is read as a price source
local INFO_NAMES = { name = "name", quality = "quality", itemlevel = "itemLevel", requiredlevel = "requiredLevel",
  itemtype = "itemType", itemsubtype = "itemSubType", stacksize = "stackSize", equiploc = "equipLoc",
  sellprice = "sellPrice", classid = "classID", subclassid = "subclassID", bindtype = "bindType",
  expansionid = "expansionID" }
FileSystem.INFO_NAMES = INFO_NAMES

-- One value for an item, by name: a record field ("folder", "dns", "equipment", "bound", "quest", "key", ...), one
-- of the game's facts ("quality", "itemlevel", "sellprice", ...), the Suggest ("suggest" = its kind; "verdict" is
-- its old name), or any price source ("dbmarket", "ahnet", "rtauction": its value, nil when there is none; the
-- default logic's names are the Suite's when TSM doesn't keep them, Core.Prices.Value). The variable read the Flag
-- Editor builds on.
---@param itemString string
---@param name string
---@param facts table|nil
---@return any
function FileSystem.Get(itemString, name, facts)
  if type(name) ~= "string" or name == "" then return nil end
  local lower = name:lower()
  if lower == "suggest" or lower == "verdict" then return FileSystem.Stat(itemString, facts).suggest.kind end
  if RECORD_NAMES[lower] then return FileSystem.Stat(itemString, facts)[RECORD_NAMES[lower]] end
  if INFO_NAMES[lower] then
    local info = Item.Info(itemString)
    return info and info[INFO_NAMES[lower]]
  end
  return Core.Prices.Value(name, itemString)
end

-- What the core's group tree (UI.GroupTree's opts.model) reads its groups through, so the widget itself never asks
-- where the folders come from: TSM's groups today. Nodes() = the default tree (TSM.GroupTree's shape), Rows(nodes,
-- collapsed, filter) = the rows shown, Collapsed(nodes, current, openLevels) = what starts shut, IsUnder(path, group),
-- Parent(path), Format(path) = a group's name as the tree shows it. Each asks TSM when it is called.
local treeModel = {
  Nodes = function() return TSM.GroupTree() end,
  Rows = function(nodes, collapsed, filter) return TSM.GroupRows(nodes, collapsed, filter) end,
  Collapsed = function(nodes, current, openLevels) return TSM.CollapsedGroups(nodes, current, openLevels) end,
  IsUnder = function(path, group) return TSM.IsUnder(path, group) end,
  Parent = function(path) return TSM.ParentGroup(path) end,
  Format = function(path) return TSM.FormatGroup(path) end,
}

---@return table model the group tree's model (the fields are listed above)
function FileSystem.TreeModel()
  return treeModel
end
