-- RoboToolsCore, back end: the Suite's file system (ADR 0012). An item is a file, a folder holds files and
-- other folders, and a flag is an attribute (Robot's model, 2026-12-05). Every module asks here what an item is and
-- where it sits, so they can't disagree, and later the Flag Editor reads the same values by name (FileSystem.Get).
--
-- Folders. A folder is either an RT folder (the Suite's own, saved here; nothing is written to TSM) or a TSM group
-- (TSM's own tree, read through the core; changes to it go through the Core groups service, Core/TSM/Moves.lua, so
-- they wait for Confirm & Reload with a backup first, like every other change to TSM's groups). Both live in one tree
-- under one kind of path ("Mats`Herbs", TSM's separator), and an RT folder can sit inside a TSM group.
-- Files. An item is in at most one folder. Its RT folder, when it has one, is saved here (files[key]); otherwise its
-- folder is its TSM group. Moving an item into an RT folder takes it out of its TSM group (a file is in one place),
-- into a TSM group drops its RT folder.
-- Attributes. A folder's attribute covers every file and folder under it (Do Not Sell on a folder keeps everything
-- in it). The hand-set file attributes are the DNS and Equipment lists (Core.DoNotSell, Core.EquipmentList).
--
-- Where it's saved is the Suite's call (Core.UseFileSystemStore, global.fileSystem, account-wide like the DNS list):
--   folders = { [path] = true }            the RT folders (TSM groups aren't copied in)
--   files   = { [item key] = path }         items in an RT folder
--   attrs   = { [path] = { dns = true } }  folder attributes, for RT folders and TSM groups alike
-- Nothing in here prints: a call that can't do it returns why (the module that asked says it in chat).

local _, ns = ...
local Core = ns.Core
local TSM, Item = Core.TSM, Core.Item

local FileSystem = {}
Core.FileSystem = FileSystem

local PARENT_GONE = "The folder it was going into isn't there any more." -- (said when a folder vanished mid-action)

local NAME_SEPARATOR = ">" -- typed between a folder and one inside it: "Food > Fish"
FileSystem.SEPARATOR = TSM.GROUP_SEPARATOR

local getStore -- fn() -> the saved table above, or nil
local listeners = {} -- called after a folder, a file's folder or an attribute changed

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
  for _, fn in ipairs(listeners) do Core.SafeCall(FileSystem, "redrawing after your folders changed", fn) end
end

local function Store()
  local saved = getStore and getStore()
  if type(saved) ~= "table" then return nil end
  for _, name in ipairs({ "folders", "files", "attrs" }) do
    if type(saved[name]) ~= "table" then saved[name] = {} end
  end
  return saved
end

-- ============================================================================
-- Paths
-- ============================================================================

-- The folder a path sits in ("Mats`Herbs" -> "Mats"; a top-level one's is "")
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

local function Join(parent, name)
  if parent == nil or parent == "" then return name end
  return parent .. FileSystem.SEPARATOR .. name
end

-- Whether `path` is `folder` itself or inside it
local function IsUnder(path, folder)
  return type(path) == "string" and (path == folder or path:sub(1, #folder + 1) == folder .. FileSystem.SEPARATOR)
end
FileSystem.IsUnder = IsUnder

-- `path` with the `from` part at its front replaced by `to` (a folder renamed or moved: everything in it follows)
local function Repath(path, from, to)
  if IsUnder(path, from) then return to .. path:sub(#from + 1) end
  return path
end

-- Takes typed folder names ("Food > Fish") apart into levels under `parent`. Returns the new path, or nil + why.
local function NewPath(name, parent)
  local levels = TSM.GroupLevels(parent or "")
  local parentDepth = #levels
  for level in (type(name) == "string" and name or ""):gmatch("[^" .. NAME_SEPARATOR .. "]+") do
    level = strtrim(level)
    if level ~= "" then levels[#levels + 1] = level end
  end
  if #levels == parentDepth then return nil, "A folder needs a name." end
  local path = table.concat(levels, FileSystem.SEPARATOR)
  if #TSM.GroupLevels(path) ~= #levels then return nil, "A folder's name can't have a ` in it." end
  return path
end

-- ============================================================================
-- Folders
-- ============================================================================

-- Whether a path is an RT folder (the Suite's own)
---@param path string|nil
---@return boolean
function FileSystem.IsRTFolder(path)
  local store = Store()
  return store ~= nil and type(path) == "string" and store.folders[path] == true
end

-- Whether a path is a TSM group (waiting ones count)
---@param path string|nil
---@return boolean
function FileSystem.IsTSMFolder(path)
  return type(path) == "string" and path ~= "" and TSM.GroupExists(path)
end

-- Every folder's path: the RT folders and the TSM groups, each once
---@return string[]
function FileSystem.FolderPaths()
  local paths, seen = {}, {}
  for _, path in ipairs(TSM.GroupPaths()) do
    if type(path) == "string" and not seen[path] then
      paths[#paths + 1] = path
      seen[path] = true
    end
  end
  local store = Store()
  for path in pairs(store and store.folders or {}) do
    if not seen[path] then
      paths[#paths + 1] = path
      seen[path] = true
    end
  end
  return paths
end

-- Whether there's a folder at this path (anyCase = whatever its letter case)
---@param path string|nil
---@param anyCase boolean|nil
---@return boolean
function FileSystem.Exists(path, anyCase)
  if type(path) ~= "string" or path == "" then return false end
  for _, existing in ipairs(FileSystem.FolderPaths()) do
    if existing == path or (anyCase and existing:lower() == path:lower()) then return true end
  end
  return false
end

-- The folder tree: { name, path, children, isRT, isTSM } nodes, a-z at every level (UI.GroupTree draws it). A
-- level above an RT folder that is no folder itself shows as a plain container.
---@return table[] nodes the top-level folders
function FileSystem.Tree()
  local nodes = TSM.GroupTree(FileSystem.FolderPaths())
  local function Mark(list)
    for _, node in ipairs(list) do
      node.isRT = FileSystem.IsRTFolder(node.path)
      node.isTSM = FileSystem.IsTSMFolder(node.path)
      Mark(node.children)
    end
  end
  Mark(nodes)
  return nodes
end

-- Makes a folder: an RT folder, or a TSM group when inTSM (that one waits for Confirm & Reload, backup first). name
-- can name several levels ("Food > Fish"). A TSM group can only go inside a TSM group (or at the top level). Returns
-- the new path, or nil + why not.
---@param name string
---@param parent string|nil "" or nil = the top level
---@param inTSM boolean|nil
---@return string|nil path, string|nil why
function FileSystem.NewFolder(name, parent, inTSM)
  parent = parent or ""
  if parent ~= "" and not FileSystem.Exists(parent) then return nil, PARENT_GONE end
  if inTSM then
    if parent ~= "" and not FileSystem.IsTSMFolder(parent) then
      return nil, "A TSM group can only go inside another TSM group, or at the top level."
    end
    local path, why = TSM.AddWaitingGroup(name, parent)
    if path then Changed() end
    return path, why
  end
  local store = Store()
  if not store then return nil, "The Suite's settings aren't loaded. Nothing was changed." end
  local path, why = NewPath(name, parent)
  if not path then return nil, why end
  if FileSystem.Exists(path, true) then return nil, ("There's already a folder %s."):format(TSM.FormatGroup(path)) end
  -- (the levels between the parent and it are made too, as RT folders)
  local walk, levels = parent, TSM.GroupLevels(path)
  for index = #TSM.GroupLevels(parent) + 1, #levels do
    walk = Join(walk, levels[index])
    if not FileSystem.Exists(walk) then store.folders[walk] = true end
  end
  Changed()
  return path
end

-- Repaths everything the Suite saves under `from` (RT folders, files in them, attributes) to `to`
local function RepathStore(store, from, to)
  local folders, attrs = {}, {}
  for path in pairs(store.folders) do folders[Repath(path, from, to)] = true end
  for path, values in pairs(store.attrs) do attrs[Repath(path, from, to)] = values end
  store.folders, store.attrs = folders, attrs
  for fileKey, path in pairs(store.files) do store.files[fileKey] = Repath(path, from, to) end
end

-- Whether any TSM group sits at `path` or under it
local function HasTSMUnder(path)
  for _, groupPath in ipairs(TSM.GroupPaths()) do
    if IsUnder(groupPath, path) then return true end
  end
  return false
end

-- Moves a folder to a new path (a rename keeps its parent, a move keeps its name), everything in it along. A TSM
-- group goes through the Core groups service (waiting). Returns the new path, or nil + why not.
local function Relocate(from, to)
  local store = Store()
  if not store then return nil, "The Suite's settings aren't loaded. Nothing was changed." end
  if not FileSystem.Exists(from) then return nil, "That folder isn't there any more." end
  if to == from then return nil, "It's already there." end
  if IsUnder(to, from) then return nil, "A folder can't go inside itself." end
  if FileSystem.Exists(to, true) and to:lower() ~= from:lower() then
    return nil, ("There's already a folder %s."):format(TSM.FormatGroup(to))
  end
  if FileSystem.IsTSMFolder(from) then
    local toParent = FileSystem.Parent(to)
    if toParent ~= "" and not FileSystem.IsTSMFolder(toParent) then
      return nil, "A TSM group can only go inside another TSM group, or at the top level."
    end
    local path, why
    if toParent == FileSystem.Parent(from) then
      path, why = TSM.RenameWaitingGroup(from, FileSystem.Name(to))
    else
      path, why = TSM.MoveWaitingGroup(from, toParent)
      if path and FileSystem.Name(to) ~= FileSystem.Name(from) then
        path, why = TSM.RenameWaitingGroup(path, FileSystem.Name(to))
      end
    end
    if not path then return nil, why end
    to = path
  elseif HasTSMUnder(from) then
    return nil, "This folder holds TSM groups: move or rename those in their own TSM group, or in TSM."
  end
  RepathStore(store, from, to)
  Changed()
  return to
end

-- Renames a folder (everything in it keeps its place in it). Returns the new path, or nil + why not.
---@param path string
---@param name string the new name
---@return string|nil path, string|nil why
function FileSystem.RenameFolder(path, name)
  name = strtrim(type(name) == "string" and name or "")
  if name == "" then return nil, "A folder needs a name." end
  if name:find(FileSystem.SEPARATOR, 1, true) or name:find(NAME_SEPARATOR, 1, true) then
    return nil, "A folder's name can't have a ` or a > in it."
  end
  return Relocate(path, Join(FileSystem.Parent(path), name))
end

-- Moves a folder inside another (toParent = "" for the top level). Returns the new path, or nil + why not.
---@param path string
---@param toParent string
---@return string|nil path, string|nil why
function FileSystem.MoveFolder(path, toParent)
  if type(path) ~= "string" or type(toParent) ~= "string" then return nil, "That folder isn't there any more." end
  if toParent ~= "" and not FileSystem.Exists(toParent) then return nil, PARENT_GONE end
  if toParent == FileSystem.Parent(path) then return nil, "It's already there." end
  return Relocate(path, Join(toParent, FileSystem.Name(path)))
end

-- Whether a folder could be moved inside another (nothing changes). Returns the new path, or nil + why not.
---@param path string
---@param toParent string
---@return string|nil path, string|nil why
function FileSystem.CheckMoveFolder(path, toParent)
  if not FileSystem.Exists(path) then return nil, "That folder isn't there any more." end
  if toParent ~= "" and not FileSystem.Exists(toParent) then return nil, PARENT_GONE end
  local to = Join(toParent, FileSystem.Name(path))
  if toParent == FileSystem.Parent(path) then return nil, "It's already there." end
  if IsUnder(to, path) or IsUnder(toParent, path) then return nil, "A folder can't go inside itself." end
  if FileSystem.Exists(to, true) then return nil, ("There's already a folder %s."):format(TSM.FormatGroup(to)) end
  if FileSystem.IsTSMFolder(path) then
    if toParent ~= "" and not FileSystem.IsTSMFolder(toParent) then
      return nil, "A TSM group can only go inside another TSM group, or at the top level."
    end
  elseif HasTSMUnder(path) then
    return nil, "This folder holds TSM groups."
  end
  return to
end

-- Deletes an RT folder and the RT folders in it. Its items go up to the folder above it (when that's an RT folder),
-- else out of any folder. TSM groups are deleted in TSM for now (the Core groups service can't delete one yet).
-- Returns true, or false + why not.
---@param path string
---@return boolean deleted, string|nil why
function FileSystem.DeleteFolder(path)
  local store = Store()
  if not store then return false, "The Suite's settings aren't loaded. Nothing was changed." end
  if not FileSystem.Exists(path) then return false, "That folder isn't there any more." end
  if HasTSMUnder(path) then
    return false, "That's a TSM group (or holds one): delete TSM groups on TSM's Groups page (Open in TSM Groups)."
  end
  local parent = FileSystem.Parent(path)
  local keepParent = parent ~= "" and FileSystem.IsRTFolder(parent)
  for folder in pairs(store.folders) do
    if IsUnder(folder, path) then store.folders[folder] = nil end
  end
  for attrPath in pairs(store.attrs) do
    if IsUnder(attrPath, path) then store.attrs[attrPath] = nil end
  end
  for fileKey, filePath in pairs(store.files) do
    if IsUnder(filePath, path) then store.files[fileKey] = keepParent and parent or nil end
  end
  Changed()
  return true
end

-- ============================================================================
-- Attributes
-- ============================================================================

-- A folder's own attribute (nil when it doesn't set it)
---@param path string
---@param name string
---@return any
function FileSystem.FolderAttr(path, name)
  local store = Store()
  local attrs = store and store.attrs[path]
  return attrs and attrs[name] or nil
end

-- Sets (or clears, value nil / false) a folder's attribute. Returns true, or false + why not.
---@param path string
---@param name string
---@param value any
---@return boolean, string|nil
function FileSystem.SetFolderAttr(path, name, value)
  local store = Store()
  if not store then return false, "The Suite's settings aren't loaded. Nothing was changed." end
  if not FileSystem.Exists(path) then return false, "That folder isn't there any more." end
  if value == false then value = nil end
  local attrs = store.attrs[path] or {}
  attrs[name] = value
  store.attrs[path] = next(attrs) and attrs or nil
  Changed()
  return true
end

-- The attribute a folder has, its own or from a folder above it (the nearest one that sets it), and the folder
-- that set it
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

-- The RT folder an item is in, or nil (it's in a TSM group, or in no folder)
---@param itemString string|nil
---@return string|nil
function FileSystem.RTFolderOf(itemString)
  local store, key = Store(), Item.Key(itemString)
  local rtPath = store and key and store.files[key]
  return rtPath and FileSystem.IsRTFolder(rtPath) and rtPath or nil
end

-- The folder an item is in: its RT folder, else its TSM group (a waiting move counts: TSM.GroupPath), else nil
---@param itemString string|nil
---@return string|nil
function FileSystem.FolderOf(itemString)
  if type(itemString) ~= "string" then return nil end
  return FileSystem.RTFolderOf(itemString) or TSM.GroupPath(itemString)
end

-- Whether an item is in an RT folder
---@param itemString string|nil
---@return boolean
function FileSystem.InRTFolder(itemString)
  return FileSystem.RTFolderOf(itemString) ~= nil
end

-- Moves an item (TSM item string) into a folder, or out of any folder (path nil). Into an RT folder: saved at once,
-- and the item leaves its TSM group (a waiting move). Into a TSM group: a waiting move, and it leaves its RT folder.
-- Returns true when something changed, false when it was there already, or false + why not.
---@param itemString string
---@param path string|nil
---@param link string|nil kept for the after-reload message
---@return boolean changed, string|nil why
function FileSystem.Move(itemString, path, link)
  local store, key = Store(), Item.Key(itemString)
  if not store or not key then return false, "The Suite's settings aren't loaded. Nothing was changed." end
  if path ~= nil and not FileSystem.Exists(path) then
    return false, ("There's no folder %s any more. Nothing was changed."):format(TSM.FormatGroup(path))
  end
  local hadRT = FileSystem.IsRTFolder(store.files[key])
  if path ~= nil and FileSystem.IsRTFolder(path) and not FileSystem.IsTSMFolder(path) then
    if store.files[key] == path then return false end
    -- (out of its TSM group first: a file is in one place)
    if TSM.CurrentGroup(itemString) ~= nil then
      local _, why = TSM.AssignGroup(itemString, nil, link)
      if why then return false, why end
    end
    store.files[key] = path
    Changed()
    return true
  end
  -- A TSM group, or out of every folder
  local changed, why = TSM.AssignGroup(itemString, path, link)
  if why then return false, why end
  if hadRT then
    store.files[key] = nil
    changed = true
  end
  if changed then Changed() end
  return changed
end

-- Whether an item is Do Not Sell: on the DNS list, or in a folder (or under one) with Do Not Sell on
---@param itemString string|nil
---@return boolean
function FileSystem.IsDNS(itemString)
  if Core.DoNotSell.IsDNS(itemString) then return true end
  local store = Store()
  if not store or not next(store.attrs) then return false end
  return FileSystem.InheritedAttr(FileSystem.FolderOf(itemString), "dns") and true or false
end

-- ============================================================================
-- The one record and the one read
-- ============================================================================

-- Everything the Suite knows about an item, in one record. facts = what only the bag slot knows ({ isBound, inSet,
-- isQuest, isKey, itemID }), when the caller has a slot; left out, they're false. Returns
-- { key, itemString, folder, inRTFolder, inTSMGroup, isDNS, dnsFrom (the folder that made it DNS, nil = the list),
-- isEquipment, isBound, inSet, isQuest, isKey, verdict }.
---@param itemString string
---@param facts table|nil
---@return table
function FileSystem.Stat(itemString, facts)
  facts = facts or {}
  local folder = FileSystem.FolderOf(itemString)
  local onList = Core.DoNotSell.IsDNS(itemString)
  local _, dnsFrom = FileSystem.InheritedAttr(folder, "dns")
  local record = {
    key = Item.Key(itemString), itemString = itemString, folder = folder,
    inRTFolder = FileSystem.InRTFolder(itemString), inTSMGroup = folder ~= nil and FileSystem.IsTSMFolder(folder),
    isDNS = onList or dnsFrom ~= nil, dnsFrom = not onList and dnsFrom or nil,
    isEquipment = Core.EquipmentList.Has(itemString) or facts.inSet and true or false,
    isBound = facts.isBound and true or false, inSet = facts.inSet and true or false,
    isQuest = facts.isQuest and true or false, isKey = facts.isKey and true or false,
  }
  record.verdict = Core.Verdict.For({ itemString = itemString, itemID = facts.itemID, isBound = record.isBound,
    inSet = record.inSet, isQuest = record.isQuest, isKey = record.isKey })
  return record
end

-- The names FileSystem.Get answers from the record itself; any other name is read as a TSM source
local RECORD_NAMES = { key = "key", folder = "folder", dns = "isDNS", equipment = "isEquipment", bound = "isBound",
  set = "inSet", quest = "isQuest", key = "isKey", rtfolder = "inRTFolder", tsmgroup = "inTSMGroup" }
FileSystem.RECORD_NAMES = RECORD_NAMES

-- One value for an item, by name: a record field ("folder", "dns", "equipment", "bound", "quest", "key", ...), the
-- verdict ("verdict" = its kind), or any TSM source ("dbmarket", "rtauction": its value, nil when TSM has none).
-- The variable read the Flag Editor builds on.
---@param itemString string
---@param name string
---@param facts table|nil
---@return any
function FileSystem.Get(itemString, name, facts)
  if type(name) ~= "string" or name == "" then return nil end
  local key = name:lower()
  if key == "verdict" then return FileSystem.Stat(itemString, facts).verdict.kind end
  local field = RECORD_NAMES[key]
  if field then return FileSystem.Stat(itemString, facts)[field] end
  return TSM.PriceValue(name, itemString)
end
