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
-- Attributes. A group's attribute covers every file and group under it until a group further down says otherwise:
-- the deepest group that answers wins (ADR 0021). Do Not Sell (`dns`) on a group makes everything under it DNS (the
-- Suggest keeps it); off on a subgroup inside one sells again. Our groups and TSM's are 1:1, so every Confirm &
-- Reload makes TSM's operations match: a DNS group and the ones in it have none (TSM does nothing with their
-- items), a group that stops being DNS gets back what it had (ADR 0013), and one set off inside a DNS group gets
-- operations of its own.
-- Do Not Sell on an item (ADR 0014, Robot 2026-12-06): Blizzard first. An item Blizzard leaves no way out for (it
-- can't be sold and can't be moved: soulbound, no vendor price) is always DNS (FileSystem.DefaultDNS); any other
-- item is DNS only when its group is. There's no DNS set by hand on an item: the old DNS list (Core.DoNotSell) is
-- read only by FileSystem.Upgrade, which moves its items into TSM's DNS group. The hand-set file attribute is the
-- Equipment list (Core.EquipmentList); the game's own facts about an item (Core.Item.Info) are its Blizzard layer.
--
-- Where it's saved is the Suite's call (Core.UseFileSystemStore, global.fileSystem, account-wide):
--   attrs   = { [group path] = { dns = true } }  group attributes, under the path as shown (a waiting rename takes
--             them along at once; a Cancel brings them back, TSM.OnWaitingCancelled). dns = false is "off" inside
--             a Do Not Sell group (ADR 0021; a new value, no schema bump: a downgrade to 2.0.0 reads it as on,
--             which only keeps items)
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
FileSystem.ROLE_ATTR = "dnsRole" -- a group's job inside the DNS tree: "root", "equipment", "quest" or "key" (DNSGroup)
FileSystem.DNS_BLIZZARD = "blizzard" -- DNSFrom's answer for an item Blizzard makes DNS (no group needed)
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

local inferred = {} -- group path -> whether it has no TSM operation (InferredDNS); emptied when anything changes
local dnsAnswers = {} -- group path -> the answer of FileSystem.IsDNSGroup; emptied with `inferred`

local function Changed()
  inferred, dnsAnswers = {}, {}
  for _, fn in ipairs(listeners) do Core.SafeCall(FileSystem, "redrawing after your groups changed", fn) end
end

local function Store()
  local saved = getStore and getStore()
  if type(saved) ~= "table" then return nil end
  if type(saved.attrs) ~= "table" then saved.attrs = {} end
  return saved
end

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
-- { isFile = true, itemString, path = its group, name, link, isDNS, dnsFrom (FileSystem.DNSFrom), synced,
-- children = {} }. Every node has kind too: equipment, quest, key or nil (FileSystem.KindOf, Core/DNSGroup.lua), and
-- groupType: its group's type, Config.GROUP_TYPES' key (FileSystem.GroupTypeOf, Core/DNSGroup.lua).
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
      -- (a grey item is a Blizzard attribute, never a row here: Robot 2026-12-07)
      if folder and not Item.IsJunk(itemString) then
        local info = Item.Info(itemString) or {}
        local list = files[folder] or {}
        files[folder] = list
        list[#list + 1] = { isFile = true, itemString = itemString, path = folder, children = {},
          name = info.name or itemString, link = info.link, isDNS = FileSystem.IsDNS(itemString),
          dnsFrom = select(2, FileSystem.DNSFrom(itemString)),
          synced = TSM.WaitingMove(itemString) == nil, kind = FileSystem.KindOf and FileSystem.KindOf(folder),
          groupType = FileSystem.GroupTypeOf and FileSystem.GroupTypeOf(folder) }
      end
    end
  end
  local function Decorate(nodes)
    for _, node in ipairs(nodes) do
      Decorate(node.children)
      node.ownDNS = FileSystem.FolderAttr(node.path, FileSystem.DNS_ATTR) == true
      local isDNS, _, inferredOnly = FileSystem.IsDNSGroup(node.path)
      node.inferredDNS = isDNS and inferredOnly
      node.isDNS = isDNS
      node.synced = FileSystem.IsSynced(node.path)
      node.itemCount, node.kind = counts[node.path] or 0, FileSystem.KindOf and FileSystem.KindOf(node.path)
      node.groupType = FileSystem.GroupTypeOf and FileSystem.GroupTypeOf(node.path)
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
---@param exact boolean|nil the name is the whole level, number included (the order's numbering, Core/OrderPlan.lua)
---@return string|nil path, string|nil why
function FileSystem.RenameFolder(path, name, exact)
  local store = Store()
  if not store then return nil, NOT_LOADED end
  local newPath, why = TSM.RenameWaitingGroup(path, name, exact)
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
  if attrs then return attrs[name] end
  return nil
end

-- Sets (or clears, value nil / false) a group's attribute. Do Not Sell has three states (ADR 0021): true (on), false
-- (off, inside a Do Not Sell group) and nil (not set: the group above answers). A Do Not Sell change is also a
-- waiting change (backup first): at Confirm & Reload TSM's operations come off the group and the groups in it, or
-- come back when it's turned off (TSM.SyncGroupOperations). Returns true, or false + why not.
---@param path string
---@param name string
---@param value any
---@return boolean, string|nil
function FileSystem.SetFolderAttr(path, name, value)
  local store = Store()
  if not store then return false, NOT_LOADED end
  if not FileSystem.Exists(path) then return false, GONE end
  if value == false and name ~= FileSystem.DNS_ATTR then value = nil end
  if name == FileSystem.DNS_ATTR and FileSystem.FolderAttr(path, name) ~= value then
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

-- Whether TSM has no operation on a group below Base Group, at any kind (ADR 0017): the state Do Not Sell leaves a
-- group in, so RoboTools treats it as DNS = 1 (Do Not Sell inferred from the operations the player applied). Nothing
-- is written to TSM. Base Group, ungrouped items, and a group TSM doesn't have yet (a new one waiting for the reload)
-- are never inferred. The answer is kept until something changes (FileSystem.ClearInferred).
---@param path string|nil
---@return boolean
function FileSystem.InferredDNS(path)
  if type(path) ~= "string" or path == "" then return false end
  local answer = inferred[path]
  if answer == nil then
    answer = TSM.GroupHasOperations(path) == false
    inferred[path] = answer
  end
  return answer
end

-- Forgets what InferredDNS kept (TSM's operations may have changed)
function FileSystem.ClearInferred()
  inferred, dnsAnswers = {}, {}
end

-- Whether a group has the Do Not Sell setting, its own or from a group above it: the deepest group that answers
-- wins (ADR 0021), with TSM winning (ADR 0018). Walking up from the group, the first group that sets operations of
-- its own in TSM ends the walk with "no" (the player applied them there, for it and what's under it; operations
-- RoboTools gave a group don't count, TSM.IsGivenOperations), the first group with the setting answers: on says yes,
-- off says no. This is the answer every write into TSM reads (the groups whose operations come off). Returns isSet,
-- from = the group that has the setting, offFrom = the group whose off ended the walk (it gets operations).
---@param path string|nil
---@return boolean isSet, string|nil from, string|nil offFrom
function FileSystem.DNSSetting(path)
  if type(path) ~= "string" or path == "" then return false, nil end
  local answer = dnsAnswers[path]
  if not answer then
    answer = { false, nil }
    local store, walk = Store(), path
    while walk ~= "" do
      if TSM.GroupHasOwnOperations(walk) == true and not TSM.IsGivenOperations(walk) then break end
      local attrs = store and store.attrs[walk]
      local setting = attrs and attrs[FileSystem.DNS_ATTR]
      if setting ~= nil then
        answer = setting and { true, walk } or { false, nil, walk }
        break
      end
      walk = FileSystem.Parent(walk)
    end
    dnsAnswers[path] = answer
  end
  return answer[1], answer[2], answer[3]
end

-- Whether a group is Do Not Sell, and why: the setting (FileSystem.DNSSetting), else having no operation at all
-- (inferred, ADR 0017; nothing is written to TSM for it). A group TSM gave operations of its own, or sits under one
-- that has them, isn't inferred. Returns isDNS, from = the group that makes it DNS (itself when inferred),
-- inferredOnly = true when no setting was involved.
---@param path string|nil
---@return boolean isDNS, string|nil from, boolean inferredOnly
function FileSystem.IsDNSGroup(path)
  local isSet, from, offFrom = FileSystem.DNSSetting(path)
  if isSet then return true, from, false end
  if offFrom then return false, nil, false end -- (set off: an answer, never inferred, ADR 0021)
  if type(path) == "string" and path ~= "" and FileSystem.InferredDNS(path) then
    local walk = path
    while walk ~= "" do
      if TSM.GroupHasOwnOperations(walk) == true then return false, nil, false end
      walk = FileSystem.Parent(walk)
    end
    return true, path, true
  end
  return false, nil, false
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
  local refused = path and FileSystem.RefuseItems and FileSystem.RefuseItems(path) -- (a blank shape group: DNSGroup)
  if refused then return false, refused end
  local changed, why = TSM.AssignGroup(itemString, path, link)
  if why then return false, why end
  if changed then Changed() end
  return changed
end

-- Every write into TSM makes its operations match Do Not Sell, group by group: this is the answer it reads
TSM.SetDNSCheck(function(path)
  local isSet, _, offFrom = FileSystem.DNSSetting(path)
  return isSet, offFrom ~= nil
end)

-- An item's default Do Not Sell, Blizzard's answer before any group (ADR 0014): true when the game leaves it no
-- way out, it can't be sold (no vendor price) and can't be moved (soulbound: bound when picked up or a quest item,
-- or isBound = this bag slot's copy is bound). Anything Blizzard lets you vendor, mail or post is false. An item the
-- game hasn't loaded yet is false until it has.
---@param itemString string|nil
---@param isBound boolean|nil
---@return boolean
function FileSystem.DefaultDNS(itemString, isBound)
  if type(itemString) ~= "string" then return false end
  local info = Item.Info(itemString)
  if not info or info.sellPrice ~= 0 then return false end
  return isBound == true or Item.BindsOnPickup(info.bindType)
end

-- Whether an item is Do Not Sell and why: its Blizzard default first, else its group's (its own or one above it).
-- Returns isDNS, from = FileSystem.DNS_BLIZZARD, the group path that makes it DNS, or nil.
---@param itemString string|nil
---@param isBound boolean|nil
---@return boolean isDNS, string|nil from
function FileSystem.DNSFrom(itemString, isBound)
  if FileSystem.DefaultDNS(itemString, isBound) then return true, FileSystem.DNS_BLIZZARD end
  local isDNS, from = FileSystem.IsDNSGroup(FileSystem.FolderOf(itemString))
  return isDNS, from
end

-- Whether an item is Do Not Sell (FileSystem.DNSFrom without the why)
---@param itemString string|nil
---@param isBound boolean|nil
---@return boolean
function FileSystem.IsDNS(itemString, isBound)
  return (FileSystem.DNSFrom(itemString, isBound))
end

-- ============================================================================
-- The one record and the one read
-- ============================================================================

-- Everything the Suite knows about an item, in one record. facts = what only the bag slot knows ({ isBound, inSet,
-- isQuest, isKey, itemID }), when the caller has a slot; left out, they're false. Returns
-- { key, itemString, folder, grouped, isDNS, dnsFrom (FileSystem.DNS_BLIZZARD, the group that made it DNS, or nil),
-- isEquipment, isBound, inSet, isQuest, isKey, info (the game's facts, Core.Item.Info; hidden, readable), Suggest }.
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
  record.suggest = Core.Suggest.For({ itemString = itemString, itemID = facts.itemID, isBound = record.isBound,
    inSet = record.inSet, isQuest = record.isQuest, isKey = record.isKey, fresh = facts.fresh })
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
-- of the game's facts ("quality", "itemlevel", "sellprice", ...), the Suggest ("suggest" = its kind; "verdict" is
-- its old name), or any TSM
-- source ("dbmarket", "rtauction": its value, nil when TSM has none). The variable read the Flag Editor builds on.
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
  return TSM.PriceValue(name, itemString)
end

-- ============================================================================
-- Upgrade: what an earlier build saved (called at login, after the last session's moves are TSM's)
-- ============================================================================

-- Turns an earlier build's RoboTools-only folders into waiting new groups and their items into waiting moves
-- (Robot 2026-12-06: one kind of group), gives TSM's top-level DNS group the Do Not Sell attribute once, and moves
-- every item on the old hand-set DNS list (Core.DoNotSell, ADR 0014) into that group (made, waiting, when TSM has
-- none) unless it's DNS already; an item TSM has in a DNS group comes off the old list for good. A
-- folder TSM has as a group by now (a Confirm & Reload wrote it) is forgotten, and so is an item already in it;
-- the rest waits again at every login until then (a reload without Confirm & Reload cancels them). Returns how many
-- groups and item moves wait because of it.
-- (Upgrade's DNS part) Each item on the old DNS list: off the list once TSM has it in a DNS group, else a waiting
-- move into TSM's top-level DNS group. Returns how many changes wait because of it.
local function UpgradeDNSList(store, dnsGroup)
  local old, queued = Core.DoNotSell, 0
  if old.Count() == 0 then return 0 end
  if not TSM.GroupExists(dnsGroup) then
    if not TSM.AddWaitingGroup(dnsGroup, "") then return 0 end
    queued = queued + 1
    store.attrs[dnsGroup] = store.attrs[dnsGroup] or {}
    store.attrs[dnsGroup][FileSystem.DNS_ATTR] = true
  end
  for _, key in ipairs(old.Keys()) do
    local saved = TSM.CurrentGroup(key)
    if saved and FileSystem.InheritedAttr(saved, FileSystem.DNS_ATTR) == true then
      old.Remove(key)
    elseif TSM.AssignGroup(key, dnsGroup) then
      queued = queued + 1
    end
  end
  return queued
end

---@return integer folders the old folders' waiting groups and moves
---@return integer dns the old DNS list's waiting changes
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
  local dnsQueued = UpgradeDNSList(store, dnsGroup)
  if queued + dnsQueued > 0 then Changed() end
  return queued, dnsQueued
end
