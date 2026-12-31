--[[
  The TSM operations and custom price sources the shared groups use (the tree in SharedGroups.lua), and Do Not Sell,
  which is a group with no operation of any kind. They cross with the groups: a group lists operations by name, and
  the name has to mean the same on every account.

  In the tree
    a group's operations: the kinds it sets itself as one text (BuildOwnText), "" when it follows the group above.
      TSM's own Base Group is the group SharedGroups.BASE, which has only that
    a group's kept: what Do Not Sell took off it, the same kind of text, to give back. "" for nothing
    tree.operations: ["Auctioning:<name>"] = "<stamp>=<all its settings as text>"
    tree.sources: [custom source's name] = "<stamp>=<format>:<price text>", those an operation in there reads
  An operation no group uses any more stays in the tree, and is never taken out of anyone's TSM
]]

local _, ns = ...
local Core = ns.Core
local TSM, DataText, SharedGroups = Core.TSM, Core.DataText, Core.SharedGroups

local BASE, BASE_GROUP = SharedGroups.BASE, TSM.BASE_GROUP
local FOLLOWS = "" -- the text of a group that sets no kind itself
local NOT_THERE = "" -- the text of an operation or a source TSM hasn't got
local OPERATION_KEY, OPERATION_KEY_PATTERN = "%s:%s", "^([^:]+):(.+)$" -- kind, name
local SOURCE_TEXT, SOURCE_PATTERN = "%s:%s", "^([^:]*):(.*)$" -- format, price text
local MAX_DEPTH = 5 -- tables in an operation's settings, one in the other
local MAX_NAME = 200 -- bytes in an operation's name

--- A group's own operations as text

local readTexts = {} -- [text] = what ReadOwnText gave: most groups share a few texts

--- Build the text of the kinds a group sets itself, from its operations as TSM saves them. isBase: it sets them all
local function BuildOwnText(savedGroup, isBase)
  local ownNames = {}
  for kind, names in pairs(type(savedGroup) == "table" and savedGroup or {}) do
    if type(names) == "table" and (names.override or isBase) then
      ownNames[kind] = {}
      for index, name in ipairs(names) do ownNames[kind][index] = name end
    end
  end

  return next(ownNames) and DataText.Serialize(ownNames) or FOLLOWS
end

--- Read the kinds a group sets itself, as { [kind] = { name, ... } }. Only read it: it's kept for the next one
local function ReadOwnText(text)
  if text == nil or text == FOLLOWS then
    return {}
  end

  if not readTexts[text] then
    readTexts[text] = DataText.Deserialize(text) or {}
  end

  return readTexts[text]
end

--- Get what an older Do Not Sell took off a TSM group, before the groups were shared, as the text of a group's kept
---@param path string
---@param profile string
---@return string
function SharedGroups.BuildKeptText(path, profile)
  return BuildOwnText(TSM.FindKeptOperations(path, profile))
end

--- Check whether another account's text can be a group's operations
---@param text any
---@return boolean
function SharedGroups.IsOwnText(text)
  if text == FOLLOWS then
    return true
  end

  local ownNames = type(text) == "string" and DataText.Deserialize(text)
  if type(ownNames) ~= "table" or not next(ownNames) then
    return false
  end

  for kind, names in pairs(ownNames) do
    if type(kind) ~= "string" or type(names) ~= "table" then
      return false
    end

    for index, name in pairs(names) do
      if type(index) ~= "number" or type(name) ~= "string" then
        return false
      end
    end
  end

  -- The same thing in another order would never be the same text on both accounts
  return DataText.Serialize(ownNames) == text
end

--- Get the text of a group that sets every kind to no operation, which is Do Not Sell
local function BuildNoneText()
  local ownNames = {}
  for _, kind in ipairs(TSM.OPERATION_KINDS) do ownNames[kind] = {} end
  return DataText.Serialize(ownNames)
end

--- Check whether any kind lists an operation
local function HasName(namesByKind)
  for _, names in pairs(namesByKind) do
    if #names > 0 then
      return true
    end
  end

  return false
end

--- What a shown group has

--- Get the operations a shown group sets itself, as text. "" is TSM's Base Group
local function GetOwnText(view, path)
  if path == BASE_GROUP then
    local base = view.saved.tree.groups[BASE]
    return base and base.operations or FOLLOWS
  end

  local group = view.shown.groups[view.shown.ids[path]]
  return group and group.operations or FOLLOWS
end

--- Get every operation a shown group has, its own and those from above, as { [kind] = { name, ... } }. Only read it
local function GetNames(view, path)
  view.operationNames = view.operationNames or {}
  if view.operationNames[path] then
    return view.operationNames[path]
  end

  local names = {}
  if path ~= BASE_GROUP then
    for kind, parentNames in pairs(GetNames(view, TSM.GetParentGroup(path))) do
      names[kind] = parentNames
    end
  end
  for kind, ownNames in pairs(ReadOwnText(GetOwnText(view, path))) do
    names[kind] = ownNames
  end
  view.operationNames[path] = names
  return names
end

--- Check whether a shown group has any operation, its own or from above. nil: TSM said nothing about any kind
---@param view table
---@param path string
---@return boolean|nil
function SharedGroups.HasOperations(view, path)
  local names = GetNames(view, path)
  if next(names) then
    return HasName(names)
  end
end

--- Check whether a shown group has an operation of its own
---@param view table
---@param path string
---@return boolean
function SharedGroups.HasOwnOperations(view, path)
  return HasName(ReadOwnText(GetOwnText(view, path)))
end

--- Check whether a shown group or any group in it has an operation
---@param view table
---@param path string
---@return boolean
function SharedGroups.DoesBranchHaveOperations(view, path)
  for _, groupPath in ipairs(view.paths) do
    if TSM.IsUnder(groupPath, path) and SharedGroups.HasOperations(view, groupPath) then
      return true
    end
  end

  return false
end

--- Do Not Sell

--- Find the nearest group from this one up that has an operation. Base Group too
local function FindGroupWithOperations(view, path)
  while not SharedGroups.HasOperations(view, path) do
    if path == BASE_GROUP then
      return nil
    end

    path = TSM.GetParentGroup(path)
  end

  return path
end

--- Get what Do Not Sell took off a shown group, as text
local function GetKeptText(view, path)
  local group = view.shown.groups[view.shown.ids[path]]
  return view.saved.tree.groups[group.id].kept or FOLLOWS
end

--- Check whether a shown group can be taken off Do Not Sell: something is there to give it
---@param view table
---@param path string
---@return boolean
function SharedGroups.CanGiveOperations(view, path)
  return FindGroupWithOperations(view, path) ~= nil or HasName(ReadOwnText(GetKeptText(view, path)))
end

--[[
  Work out the fields that turn Do Not Sell on or off for a shown group. On takes its own operations off and keeps
  them, and a group in it that sets its own keeps those. Off gives the kept ones back, or has it follow the group
  above, or gives it a copy of the nearest that has any
]]
---@param view table
---@param path string
---@param isOn boolean
---@return table fields for a group in the tree
function SharedGroups.BuildDNSFields(view, path, isOn)
  local ownText, keptText = GetOwnText(view, path), GetKeptText(view, path)
  if isOn then
    return { operations = BuildNoneText(), kept = HasName(ReadOwnText(ownText)) and ownText or keptText }
  end

  if HasName(ReadOwnText(keptText)) then
    return { operations = keptText, kept = FOLLOWS }
  end

  local parentPath = TSM.GetParentGroup(path)
  local sourcePath = FindGroupWithOperations(view, parentPath)
  if sourcePath == nil or sourcePath == parentPath then
    return { operations = FOLLOWS, kept = FOLLOWS }
  end

  return { operations = DataText.Serialize(GetNames(view, sourcePath)), kept = FOLLOWS }
end

--- What is used

--- Build the key of an operation in the tree
local function BuildOperationKey(kind, name)
  return OPERATION_KEY:format(kind, name)
end

--- Split that key
---@param key string
---@return string|nil kind, string|nil name
function SharedGroups.SplitOperationKey(key)
  return key:match(OPERATION_KEY_PATTERN)
end

--- Split a custom source's text
---@param text string
---@return string|nil format, string|nil priceText
function SharedGroups.SplitSourceText(text)
  return text:match(SOURCE_PATTERN)
end

--- Check whether a key and a text from another account can be an operation's
---@param key string
---@param text string
---@return boolean
function SharedGroups.IsOperation(key, text)
  local kind, name = SharedGroups.SplitOperationKey(key)
  local isKind = false
  for _, knownKind in ipairs(TSM.OPERATION_KINDS) do
    isKind = isKind or knownKind == kind
  end
  if not isKind or not Core.AccountSync.IsText(name, MAX_NAME) then
    return false
  end

  local operation = DataText.Deserialize(text)
  return type(operation) == "table" and DataText.Serialize(operation) == text
end

--- Check whether a name and a text from another account can be a custom price source's
---@param name string
---@param text string
---@return boolean
function SharedGroups.IsSource(name, text)
  local _, priceText = SharedGroups.SplitSourceText(text)
  return Core.Logic.Lang.IsTSMName(name) and priceText ~= nil and priceText ~= ""
end

--- Add the words of every text in an operation's settings to words
local function AddWords(words, value, depth)
  if type(value) == "string" then
    for word in value:gmatch("%a+") do words[word:lower()] = true end
  elseif type(value) == "table" and depth < MAX_DEPTH then
    for _, entry in pairs(value) do AddWords(words, entry, depth + 1) end
  end
end

local operationWords = {} -- [an operation's text] = the words in it, any of which can be a custom source's name

--- Get the words in an operation's text, as { [word] = true }. Only read it
local function GetOperationWords(text)
  if not operationWords[text] then
    operationWords[text] = {}
    AddWords(operationWords[text], DataText.Deserialize(text), 1)
  end

  return operationWords[text]
end

--[[
  List the custom sources that operations read, and the ones those read, as { [name] = its text }
    operations: [key] = an operation's text. getSourceText(name): a source's text, or nil for a word that is none
]]
---@param operations table<string, string>
---@param getSourceText fun(name: string): string|nil
---@return table<string, string>
function SharedGroups.ListUsedSources(operations, getSourceText)
  local sources = {}

  local function AddSources(words)
    for name in pairs(words) do
      local text = not sources[name] and getSourceText(name)
      if text then
        sources[name] = text
        local innerWords = {}
        AddWords(innerWords, select(2, SharedGroups.SplitSourceText(text)), 1)
        AddSources(innerWords)
      end
    end
  end

  for _, text in pairs(operations) do AddSources(GetOperationWords(text)) end
  return sources
end

local relatedNames = {} -- [an operation's text] = the operations of its kind it takes a setting from: { name, ... }

--- Get the names of the operations that one takes a setting from. Only read it
local function GetRelatedNames(text)
  if not relatedNames[text] then
    relatedNames[text] = {}
    local operation = DataText.Deserialize(text)
    local relationships = type(operation) == "table" and operation.relationships
    for _, name in pairs(type(relationships) == "table" and relationships or {}) do
      table.insert(relatedNames[text], name)
    end
  end

  return relatedNames[text]
end

--- Check that an operation and all it takes a setting from, near or far, are there
---@param key string
---@param getText fun(key: string): string|nil
---@return boolean
function SharedGroups.IsWholeOperation(key, getText)
  local seenKeys = {}

  local function IsThere(checkedKey)
    if seenKeys[checkedKey] then
      return true
    end

    seenKeys[checkedKey] = true
    local kind, text = SharedGroups.SplitOperationKey(checkedKey), getText(checkedKey)
    for _, relatedName in ipairs(text and GetRelatedNames(text) or {}) do
      if not IsThere(BuildOperationKey(kind, relatedName)) then
        return false
      end
    end

    return text ~= nil
  end

  return IsThere(key)
end

--[[
  Leave out of a group's own operations, as text, those TSM can't have yet. It drops a name it has no operation for as
  it loads, and that would look like nothing is missing. The kind stays the group's own, so it does nothing meanwhile,
  instead of what the group above does
]]
---@param ownText string
---@param canName fun(key: string): boolean
---@return string
function SharedGroups.RemoveMissingOperations(ownText, canName)
  local ownNames, isChanged = {}, false
  for kind, names in pairs(ReadOwnText(ownText)) do
    ownNames[kind] = {}
    for _, name in ipairs(names) do
      if canName(BuildOperationKey(kind, name)) then
        table.insert(ownNames[kind], name)
      else
        isChanged = true
      end
    end
  end

  return isChanged and DataText.Serialize(ownNames) or ownText
end

--- Check whether two lists have the same names in the same order
local function IsSameNames(names, otherNames)
  return names ~= nil and otherNames ~= nil and DataText.Serialize(names) == DataText.Serialize(otherNames)
end

--[[
  Put back what RemoveMissingOperations left out of a group, in each kind the player didn't touch since
    ownText: what TSM has now. textBefore: the same at the last look. sharedText: the shared group's
]]
---@param ownText string
---@param textBefore string
---@param sharedText string
---@param canName fun(key: string): boolean whether TSM had that operation at the last look
---@return string
function SharedGroups.KeepMissingOperations(ownText, textBefore, sharedText, canName)
  local writtenText = SharedGroups.RemoveMissingOperations(sharedText, canName)
  if writtenText == sharedText then
    return ownText
  end

  local namesBefore, written, shared = ReadOwnText(textBefore), ReadOwnText(writtenText), ReadOwnText(sharedText)
  local ownNames = {}
  for kind, names in pairs(ReadOwnText(ownText)) do
    local isUntouched = IsSameNames(names, namesBefore[kind]) and IsSameNames(names, written[kind])
    ownNames[kind] = isUntouched and shared[kind] or names
  end

  return next(ownNames) and DataText.Serialize(ownNames) or FOLLOWS
end

--[[
  List the operations that groups use, and those these take a setting from, as { [key] = its text }
    ownTexts: the groups' own operations as text. getText(key): an operation's text, or nil when it isn't there
]]
---@param ownTexts table<any, string>
---@param getText fun(key: string): string|nil
---@return table<string, string>
function SharedGroups.ListUsedOperations(ownTexts, getText)
  local operations, seenTexts = {}, {}

  local function AddOperation(kind, name)
    local key = BuildOperationKey(kind, name)
    local text = not operations[key] and getText(key)
    if text then
      operations[key] = text
      for _, relatedName in ipairs(GetRelatedNames(text)) do
        AddOperation(kind, relatedName)
      end
    end
  end

  for _, ownText in pairs(ownTexts) do
    if not seenTexts[ownText] then
      seenTexts[ownText] = true
      for kind, names in pairs(ReadOwnText(ownText)) do
        for _, name in ipairs(names) do AddOperation(kind, name) end
      end
    end
  end

  return operations
end

--[[
  Read what a TSM profile has now, in the shape SharedGroups.CalculateWanted gives too, or nil and why
    groups: [path] = its own operations as text, Base Group too. items: TSM's own table, so only read it
    operations: [key] = its settings as text. sources: [name] = its text. Only those the groups use, and those in the
      tree: one that no group uses for now can be edited too. "" for one in the tree that TSM hasn't got, so one the
      player makes again reads as an edit
    keptTexts: more texts like a group's own operations, whose operations have to be there as well
]]
---@param profile string
---@param tree table|nil
---@param keptTexts table<any, string>|nil
---@return table|nil read, string|nil reason
function SharedGroups.ReadTSMProfile(profile, tree, keptTexts)
  local groups, whyGroups = TSM.GetProfileTable("groups", profile)
  if not groups then
    return nil, whyGroups
  end

  local items, whyItems = TSM.GetProfileTable("groupItems", profile)
  if not items then
    return nil, whyItems
  end

  local read = { groups = {}, items = items, operations = {}, sources = {} }
  for path, savedGroup in pairs(groups) do
    if type(path) == "string" then
      read.groups[path] = BuildOwnText(savedGroup, path == BASE_GROUP)
    end
  end

  local savedOperations = TSM.GetSetupPart("operations", profile)
  local function GetOperationText(key)
    local kind, name = SharedGroups.SplitOperationKey(key)
    local kindOperations = type(savedOperations) == "table" and savedOperations[kind]
    local operation = type(kindOperations) == "table" and kindOperations[name]
    return type(operation) == "table" and DataText.Serialize(operation) or nil
  end

  local sourceTexts, formats = TSM.GetCustomSourceStrings(), TSM.GetGlobal("customFormats")
  local function GetSourceText(name)
    local format = type(formats) == "table" and formats[name]
    return sourceTexts[name] and SOURCE_TEXT:format(type(format) == "string" and format or "", sourceTexts[name])
  end

  read.operations = SharedGroups.ListUsedOperations(read.groups, GetOperationText)
  for key, text in pairs(SharedGroups.ListUsedOperations(keptTexts or {}, GetOperationText)) do
    read.operations[key] = text
  end
  for key in pairs(tree and tree.operations or {}) do
    read.operations[key] = read.operations[key] or GetOperationText(key) or NOT_THERE
  end

  read.sources = SharedGroups.ListUsedSources(read.operations, GetSourceText)
  for name in pairs(tree and tree.sources or {}) do
    read.sources[name] = read.sources[name] or GetSourceText(name) or NOT_THERE
  end
  return read
end

--- Build a TSM profile's saved groups from the groups' own texts: what one doesn't set comes from the group above
---@param ownTexts table<string, string> by path, every group above one in there too
---@return table<string, table> groups
function SharedGroups.BuildTSMGroups(ownTexts)
  local paths, groups = {}, {}
  for path in pairs(ownTexts) do paths[#paths + 1] = path end
  table.sort(paths, TSM.IsHigherGroup)

  for _, path in ipairs(paths) do
    local ownNames, savedGroup = ReadOwnText(ownTexts[path]), {}
    local parentGroup = path ~= BASE_GROUP and groups[TSM.GetParentGroup(path)] or {}
    for _, kind in ipairs(TSM.OPERATION_KINDS) do savedGroup[kind] = {} end
    for kind, names in pairs(parentGroup) do
      savedGroup[kind] = {}
      for index, name in ipairs(names) do savedGroup[kind][index] = name end
    end

    for kind, names in pairs(ownNames) do
      savedGroup[kind] = { override = true }
      for index, name in ipairs(names) do savedGroup[kind][index] = name end
    end

    groups[path] = savedGroup
  end

  return groups
end
