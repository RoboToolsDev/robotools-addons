--[[
  The flag registry: Vendor, Disenchant and AH as rows of data. A decider answers each row, and Core.Suggest takes the
  first row by priority that says yes. RoboTools' own three can only be copied, and what this file hands out are copies.
  Nothing here is saved yet.
  key: the name that gets saved (a Suggest group's job, RT Bags' section, RT Mail's pick), so it never changes
  label, suggestion: its name, and the words after "Suggest: "
  source, oldSource: the flag's formula name in TSM, now and before the rename
  priority: lowest first
  readOnly: one of RoboTools' own
  decider, answersAs: what answers it, and the key it's answered under. A copy is answered like the row it came from
  takesJunk: the row a grey item says
  shape: it has a blank group under Suggest in TSM (Core.DNSGroup.SHAPE). Never on a row added later
  groupName: that group's name. TSM has it, and it's found there by it, so it never follows the label
  icon: its group type's icon
  move: the action it stands for (Flags.MOVE)
  color, meaning: RT Tooltip's default line color, and the line that says where it comes from
  holds: what its section in RT Bags holds, for the row's tip
]]

local _, ns = ...
local Core = ns.Core
local Config = Core.Config

local Flags = {}
Core.Flags = Flags

-- Why a change to the rows was refused
Flags.WHY_READ_ONLY = "RoboTools' own flags can't be changed or removed, only copied."
Flags.WHY_NO_ROW = "There's no flag by that name."
Flags.WHY_KEY_TAKEN = "That name is taken: a flag or a RoboTools box already has it."
Flags.WHY_SOURCE_TAKEN = "Another flag already goes by that formula name."
Flags.WHY_BAD_ROW = "A flag needs a name, a label, the words it suggests, a priority and what decides it."
Flags.WHY_DECIDER_TAKEN = "A decider by that name is already there."
Flags.WHY_BAD_DECIDER = "A decider needs a name, the answers it gives and a function."

-- What Flags.ChangeRow can change in a player's row
local CHANGEABLE = { label = true, suggestion = true, priority = true, color = true }

-- The action a flag stands for. Compare with these, never with a flag's key
Flags.MOVE = { vendor = "vendor", disenchant = "disenchant", auction = "auction" }

-- The keys the default decider answers under
local DEFAULT_ANSWERS = { "vendor", "de", "ah" }

-- RoboTools' own rows. Priority only breaks a tie between custom formulas: the default ones flag one action by gold
local DEFAULT_ROWS = {
  {
    key = "vendor",
    label = "Vendor",
    suggestion = "Vendor Item",
    source = "rtvendor",
    oldSource = "zvendornow",
    groupName = "Vendor",
    priority = 10,
    takesJunk = true,
    move = Flags.MOVE.vendor,
    color = Config.LINE_COLORS.vendorSell, -- green, like Vendor Sell
    meaning = "Flag: selling to a vendor pays the most.",
    holds = "Items your vendor flag says to sell to a vendor.",
  },
  {
    key = "de",
    label = "Disenchant",
    suggestion = "Disenchant",
    source = "rtdisenchant",
    oldSource = "zdenow",
    groupName = "Disenchant",
    priority = 20,
    move = Flags.MOVE.disenchant,
    color = { 0.459, 0.016, 0.494 }, -- purple
    meaning = "Flag: disenchanting pays more than the AH or vendor.",
    holds = "Items your disenchant flag says to disenchant.",
  },
  {
    key = "ah",
    label = "AH",
    suggestion = "Post Auction",
    source = "rtauction",
    oldSource = "zpostaucnow",
    groupName = "AH",
    priority = 30,
    move = Flags.MOVE.auction,
    color = { 0.969, 0.388, 0 }, -- orange
    meaning = "Flag: posting on the AH pays the most.",
    holds = "Items your auction flag says to post on the auction house.",
  },
}

local rows = {} -- key -> row
local deciders = {} -- id -> { id, answers, inputs, decide }
local keysByPriority = {} -- the row keys by priority, then by key so a tie always goes the same way
local keysBySource = {} -- a flag's formula name, new or old, in lowercase -> its key
local reservedKeys = { keep = true } -- what a new flag can't have, with the group types: Keep, and what modules reserve

-- Told after a row is added, changed or removed
local changedListeners = Core.Listeners.NewList(Flags, "asking again after the flag rows changed")

--- Work the key order and the formula names out again from the rows
local function RebuildLookups()
  keysByPriority, keysBySource = {}, {}
  for key, row in pairs(rows) do
    keysByPriority[#keysByPriority + 1] = key
    if row.source then
      keysBySource[row.source:lower()] = key
    end

    if row.oldSource then
      keysBySource[row.oldSource:lower()] = key
    end
  end

  table.sort(keysByPriority, function(a, b)
    if rows[a].priority ~= rows[b].priority then
      return rows[a].priority < rows[b].priority
    end
    return a < b
  end)
end

--[[
  The default decider: one rule over the five nets answers RoboTools' three rows. Where a net has no value the flags'
  own formulas do. Then Blizzard's limits move an answer the item can't use.
]]

--- Work the three flags out from the nets, the way their formulas in Logic/Formulas.lua do. 1 = 1 copper
---@param inputs { ahNet: number, deNet: number, vendorNet: number, vendorFloor: number, vendorSell: number }
---@param canBeDisenchanted boolean
---@param isBound boolean|nil
---@return { ah: boolean, de: boolean, vendor: boolean }
function Flags.DecideByNets(inputs, canBeDisenchanted, isBound)
  -- TSM's destroy value also counts transforming, so an essence could get a flag until the game loads its stack size
  local deNet = canBeDisenchanted and inputs.deNet or 0
  local priceToBeat = math.max(inputs.vendorFloor, deNet)
  local shouldPost = inputs.ahNet > 1 and inputs.ahNet >= priceToBeat
  local shouldDisenchant = deNet > inputs.vendorNet and priceToBeat > inputs.ahNet
  local shouldVendor = inputs.vendorSell >= 1
    and inputs.vendorNet >= deNet
    and (inputs.vendorFloor > inputs.ahNet or inputs.ahNet <= 1)

  -- Soulbound, and the AH would pay the most: it can't be posted, so the next best of the other two it is
  if isBound and shouldPost then
    shouldDisenchant = deNet > inputs.vendorNet
    shouldVendor = not shouldDisenchant and inputs.vendorSell >= 1
  end

  return { ah = shouldPost, de = shouldDisenchant, vendor = shouldVendor }
end

--[[
  Move what the flags say to what the game allows. Disenchant on something that can't be means post it, or vendor it
  when it's soulbound. A soulbound item to disenchant is vendored without Enchanting, and none is ever posted
]]
---@param flaggedKeys { ah: boolean, de: boolean, vendor: boolean } what the nets rule (or the flags' formulas) said
---@param item string|number
---@param isBound boolean
---@return { ah: boolean, de: boolean, vendor: boolean }
function Flags.ApplyBlizzardLimits(flaggedKeys, item, isBound)
  local Item = Core.Item
  local shouldPost, shouldDisenchant = flaggedKeys.ah and true or false, flaggedKeys.de and true or false
  local shouldVendor = flaggedKeys.vendor and true or false
  if shouldDisenchant and not Item.CanBeDisenchanted(item) then
    shouldDisenchant = false
    if isBound then
      shouldVendor = true
    else
      shouldPost = true
    end
  elseif shouldDisenchant and Item.ShouldVendorInsteadOfDisenchant(isBound) then
    shouldDisenchant, shouldVendor = false, true
  end

  -- A soulbound item can't be posted
  if isBound then
    shouldPost = false
  end

  return { ah = shouldPost, de = shouldDisenchant, vendor = shouldVendor }
end

--- Read the nets for an item, or nil when one has no value. A missing vendor price counts as 0
local function ReadNetInputs(read)
  local nets = Config.NET_SOURCES
  local ahNet, deNet = read(nets.ahNet), read(nets.deNet)
  local vendorNet, vendorFloor = read(nets.vendorNet), read(nets.vendorFloor)
  if not (ahNet and deNet and vendorNet and vendorFloor) then
    return nil
  end

  return {
    ahNet = ahNet,
    deNet = deNet,
    vendorNet = vendorNet,
    vendorFloor = vendorFloor,
    vendorSell = read(nets.vendorSell) or 0,
  }
end

--- Read what the three flags' own formulas say, for an item where a net has no value
local function ReadFormulaAnswers(read)
  local flaggedKeys = {}
  for _, key in ipairs(DEFAULT_ANSWERS) do
    flaggedKeys[key] = read(rows[key].source) ~= nil
  end
  return flaggedKeys
end

--- Answer RoboTools' three rows for an item: what was ruled, then what Blizzard's limits leave of it
local function DecideByDefault(question)
  local inputs = ReadNetInputs(question.read)
  local flaggedKeys
  if inputs then
    flaggedKeys = Flags.DecideByNets(inputs, Core.Item.CanBeDisenchanted(question.item), question.isBound)
  else
    flaggedKeys = ReadFormulaAnswers(question.read)
  end

  return flaggedKeys, Flags.ApplyBlizzardLimits(flaggedKeys, question.item, question.isBound)
end

local function GetNetSourceNames()
  local names = {}
  for _, name in pairs(Config.NET_SOURCES) do names[#names + 1] = name end
  table.sort(names)
  return names
end

--- The deciders

local function IsValidDecider(decider)
  return type(decider) == "table"
    and type(decider.id) == "string"
    and type(decider.answers) == "table"
    and type(decider.decide) == "function"
end

--[[
  Add a decider, which answers one or more rows
  answers: the keys it answers under. inputs: the names of the prices it reads
  decide: callback(question) -> flagged, says. What it says before and after Blizzard's limits, each a table of
    { [answer key] = boolean }
    question = { itemString, item = the item ID or else the item string, isBound, read = Core.Prices.CreateReader's }
]]
---@param decider { id: string, answers: string[], inputs: string[]|nil, decide: fun(question: table): table, table }
---@return boolean ok
---@return string|nil reason
function Flags.AddDecider(decider)
  if not IsValidDecider(decider) then
    return false, Flags.WHY_BAD_DECIDER
  end

  if deciders[decider.id] then
    return false, Flags.WHY_DECIDER_TAKEN
  end

  deciders[decider.id] = {
    id = decider.id,
    answers = Core.Copy(decider.answers),
    inputs = Core.Copy(decider.inputs or {}),
    decide = decider.decide,
  }
  return true
end

--- Run a decider for one item
---@param id string the decider's id (Flags.GetDecider)
---@param question table see Flags.AddDecider
---@return table flagged
---@return table says
function Flags.RunDecider(id, question)
  return deciders[id].decide(question)
end

--- Get which decider answers a row, and the key it answers it under
---@param key string
---@return string|nil deciderId
---@return string|nil answerKey
function Flags.GetDecider(key)
  local row = rows[key]
  if not row then
    return nil
  end
  return row.decider, row.answersAs or row.key
end

--- List the names of the prices a row's decider reads
---@param key string
---@return string[]
function Flags.GetInputs(key)
  local row = rows[key]
  local decider = row and deciders[row.decider]
  if not decider then
    return {}
  end
  return Core.Copy(decider.inputs)
end

--- The rows

local function IsReservedKey(key)
  return Config.GROUP_TYPES[key] ~= nil or reservedKeys[key] == true
end

--- Keep the names a module uses beside the flag keys, like RT Bags' boxes, from ever being a new flag's
---@param keys string[]
function Flags.ReserveKeys(keys)
  for _, key in ipairs(keys) do reservedKeys[key] = true end
end

--- Check a row's fields. A key is letters, digits and _, so it never reads like RT Bags' "group:<path>"
local function IsValidRow(row)
  return type(row) == "table"
    and type(row.key) == "string"
    and row.key:find("^[%w_]+$") ~= nil
    and type(row.label) == "string"
    and type(row.suggestion) == "string"
    and type(row.priority) == "number"
    and deciders[row.decider] ~= nil
end

--- Keep a row, new or changed, and tell whoever listens
local function PutRow(row)
  rows[row.key] = row
  RebuildLookups()
  changedListeners.Tell()
end

--- Check whether a formula name is already another row's, new or old
local function IsSourceTaken(name)
  return type(name) == "string" and keysBySource[name:lower()] ~= nil
end

--- Put the fields a player can change into a row, skipping the others
local function ApplyChangeableFields(row, fields)
  for field, value in pairs(fields or {}) do
    if CHANGEABLE[field] then
      row[field] = value
    end
  end
end

--- Add a player's row. It's never the junk row and never gets a group in TSM, so those fields don't count
---@param row table the row's fields (see the top of this file); readOnly, takesJunk, shape and groupName are ignored
---@return boolean ok
---@return string|nil reason
function Flags.Add(row)
  if not IsValidRow(row) then
    return false, Flags.WHY_BAD_ROW
  end

  if rows[row.key] or IsReservedKey(row.key) then
    return false, Flags.WHY_KEY_TAKEN
  end

  if IsSourceTaken(row.source) or IsSourceTaken(row.oldSource) then
    return false, Flags.WHY_SOURCE_TAKEN
  end

  local newRow = Core.Copy(row)
  newRow.readOnly, newRow.takesJunk, newRow.shape, newRow.groupName = false, nil, nil, nil
  PutRow(newRow)
  return true
end

--- Change a player's row. Fields it can't change are skipped
---@param key string
---@param fields table
---@return boolean ok
---@return string|nil reason
function Flags.ChangeRow(key, fields)
  local row = rows[key]
  if not row then
    return false, Flags.WHY_NO_ROW
  end

  if row.readOnly then
    return false, Flags.WHY_READ_ONLY
  end

  local changedRow = Core.Copy(row)
  ApplyChangeableFields(changedRow, fields)

  if not IsValidRow(changedRow) then
    return false, Flags.WHY_BAD_ROW
  end

  PutRow(changedRow)
  return true
end

--- Remove a player's row
---@param key string
---@return boolean ok
---@return string|nil reason
function Flags.Remove(key)
  local row = rows[key]
  if not row then
    return false, Flags.WHY_NO_ROW
  end

  if row.readOnly then
    return false, Flags.WHY_READ_ONLY
  end

  rows[key] = nil
  RebuildLookups()
  changedListeners.Tell()
  return true
end

--- Copy a row under a new key, for the player to change. It's answered like the original, without its formula names
---@param key string the row to copy
---@param newKey string
---@param fields table|nil
---@return boolean ok
---@return string|nil reason
function Flags.Copy(key, newKey, fields)
  local row = rows[key]
  if not row then
    return false, Flags.WHY_NO_ROW
  end

  local copy = Core.Copy(row)
  copy.key, copy.answersAs = newKey, row.answersAs or row.key
  copy.source, copy.oldSource, copy.takesJunk, copy.shape, copy.groupName = nil, nil, nil, nil, nil
  copy.holds = nil -- its words name the original
  ApplyChangeableFields(copy, fields)

  return Flags.Add(copy)
end

--- Get a copy of a row
---@param key string
---@return table|nil
function Flags.GetRow(key)
  if not rows[key] then
    return nil
  end
  return Core.Copy(rows[key])
end

--- List the row keys by priority, the one order every list shows them in
---@return string[]
function Flags.GetKeys()
  return Core.Copy(keysByPriority)
end

--- List the keys of the rows with a group in TSM, by priority. The same from the moment this file has loaded
---@return string[]
function Flags.GetShapeKeys()
  local keys = {}
  for _, key in ipairs(keysByPriority) do
    if rows[key].shape then
      keys[#keys + 1] = key
    end
  end

  return keys
end

--- Check whether a key is a row's
---@param key string|nil
---@return boolean
function Flags.Has(key)
  return key ~= nil and rows[key] ~= nil
end

--- Get a row's label ("Disenchant")
---@param key string|nil
---@return string|nil
function Flags.GetLabel(key)
  return key and rows[key] and rows[key].label
end

--- Get the action a row's flag stands for, one of Flags.MOVE
---@param key string|nil
---@return string|nil
function Flags.GetMove(key)
  return key and rows[key] and rows[key].move
end

--- Get the name a row's group under Suggest is built with, or nil when it has none
---@param key string|nil
---@return string|nil
function Flags.GetGroupName(key)
  return key and rows[key] and rows[key].groupName
end

--- Get a row's icon
---@param key string|nil
---@return string|nil
function Flags.GetIcon(key)
  return key and rows[key] and rows[key].icon
end

--- Check whether a row is one of RoboTools' own
---@param key string
---@return boolean
function Flags.IsDefault(key)
  return rows[key] ~= nil and rows[key].readOnly == true
end

--- Get which row a formula name is, by its new or its old name
---@param source string|nil
---@return string|nil
function Flags.GetSourceKey(source)
  if type(source) ~= "string" then
    return nil
  end
  return keysBySource[strtrim(source):lower()]
end

--- Get a row's formula name in TSM
---@param key string
---@return string|nil
function Flags.GetSource(key)
  return rows[key] and rows[key].source
end

--- List the formula names a row goes by, the new one first
---@param key string
---@return string[]
function Flags.GetNames(key)
  local row, names = rows[key], {}
  if row and row.source then
    names[#names + 1] = row.source
  end

  if row and row.oldSource then
    names[#names + 1] = row.oldSource
  end

  return names
end

--- Get what a row's section in RT Bags holds, in words
---@param key string|nil
---@return string|nil
function Flags.GetHoldsText(key)
  return key and rows[key] and rows[key].holds
end

--- Get what a row suggests, the words after "Suggest: "
---@param key string|nil
---@return string|nil
function Flags.GetSuggestion(key)
  return key and rows[key] and rows[key].suggestion
end

--- Find the row a grey item says
---@return string|nil
function Flags.FindJunkKey()
  for _, key in ipairs(keysByPriority) do
    if rows[key].takesJunk then
      return key
    end
  end
end

--- Run callback() after a row is added, changed or removed
---@param callback fun()
function Flags.OnChanged(callback)
  changedListeners.Add(callback)
end

--- Start-up

Flags.AddDecider({ id = "default", answers = DEFAULT_ANSWERS, inputs = GetNetSourceNames(), decide = DecideByDefault })
for _, row in ipairs(DEFAULT_ROWS) do
  row.decider, row.readOnly, row.shape, row.icon = "default", true, true, Config.SUGGEST_ICON
  rows[row.key] = row
end

RebuildLookups()
