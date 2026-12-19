-- RoboToolsCore, back end: the flag registry. The move flags (Vendor, Disenchant, AH) are rows of data, each
-- answered by a decider; Core.Suggest walks the rows by priority after its fixed steps (keep, junk).
-- A row: key (a saved name: the Suggest group's job, RT Bags' section, RT Mail's pick; it never changes), label,
-- suggestion (the words after "Suggest: "), source / oldSource (the flag's formula name in TSM now and before the
-- rename; optional for a player's row), priority (lowest first), readOnly, decider (the id of what answers it),
-- answersAs (the key its decider answers it under: a copy answers like the row it was copied from), takesJunk (the
-- row a grey item says), shape (it has a blank group under Suggest in TSM, Core.DNSGroup.SHAPE: RoboTools' three
-- only, so a row added later never makes a TSM group), groupName (the name that group is built with: written into
-- TSM and found there by it, so it never follows the label), icon (its group type's icon), move (what doing it is:
-- Flags.MOVE; RT Mail's disenchanter check reads it), color (RT Tooltip's default line color), meaning (RT
-- Tooltip's origin line) and holds (what its section in RT Bags holds: the hover tip of its row there).
-- RoboTools' three rows are read-only: changing or removing one is refused with a reason, and the registry only ever
-- hands out copies of a row. Flags.Copy makes an editable row that answers like its default. Nothing here is saved:
-- a player's own row, its editor and a Copy button come later.

local _, ns = ...
local Core = ns.Core
local Config = Core.Config

local Flags = {}
Core.Flags = Flags

-- Why a change to the rows was refused (Flags.Add, Change, Remove, Copy, AddDecider)
Flags.WHY_READ_ONLY = "RoboTools' own flags can't be changed or removed, only copied."
Flags.WHY_NO_ROW = "There's no flag by that name."
Flags.WHY_KEY_TAKEN = "That name is taken: a flag or a RoboTools box already has it."
Flags.WHY_SOURCE_TAKEN = "Another flag already goes by that formula name."
Flags.WHY_BAD_ROW = "A flag needs a name, a label, the words it suggests, a priority and what decides it."
Flags.WHY_DECIDER_TAKEN = "A decider by that name is already there."
Flags.WHY_BAD_DECIDER = "A decider needs a name, the answers it gives and a function."

-- What a player's row may change (Flags.Change); its key, readOnly and what it answers as never change
local CHANGEABLE = { label = true, suggestion = true, priority = true, color = true }

-- What doing a flag is (a row's move): the words a reader compares with, never a flag's key
Flags.MOVE = { vendor = "vendor", disenchant = "disenchant", auction = "auction" }

local rows = {}     -- key -> row (never handed out: Flags.Row copies)
local deciders = {} -- id -> { id, answers, inputs, decide }
local order = {}    -- the row keys by priority (then key, so a tie always walks the same way)
local bySource = {} -- a flag's formula name, new or old, lowercase -> its key

-- told after a row is added, changed or removed (Core.Suggest asks again)
local changed = Core.Listeners.New(Flags, "asking again after the flag rows changed")

local function Rebuild()
  order, bySource = {}, {}
  for key, row in pairs(rows) do
    order[#order + 1] = key
    if row.source then bySource[row.source:lower()] = key end
    if row.oldSource then bySource[row.oldSource:lower()] = key end
  end
  table.sort(order, function(a, b)
    if rows[a].priority ~= rows[b].priority then return rows[a].priority < rows[b].priority end
    return a < b
  end)
end

-- ============================================================================
-- The default decider: one rule over the five nets answers all three of RoboTools' rows together (the flags' own
-- formulas where a net has no value), then Blizzard's limits move an answer an item can't use.
-- ============================================================================

-- The three flags worked out in Lua from the nets, the same way the rtauction, rtdisenchant and rtvendor formulas
-- do (Logic/Formulas.lua). The disenchant value only counts when the item can really be disenchanted:
-- TSM's destroy value also counts transforming, milling and prospecting, which would hand an essence, an herb or an
-- ore a disenchant flag it can't use. 1 = 1 copper.
---@param inputs { ahNet: number, deNet: number, vendorNet: number, vendorFloor: number, vendorSell: number }
---@param canBeDisenchanted boolean
---@param isBound boolean|nil
---@return { ah: boolean, de: boolean, vendor: boolean }
function Flags.NetsRule(inputs, canBeDisenchanted, isBound)
  local deNet = canBeDisenchanted and inputs.deNet or 0
  local bar = math.max(inputs.vendorFloor, deNet) -- (what the AH has to beat: the vendor bar or the disenchant net)
  local postToAH = inputs.ahNet > 1 and inputs.ahNet >= bar
  local disenchant = deNet > inputs.vendorNet and bar > inputs.ahNet
  local sellToVendor = inputs.vendorSell >= 1 and inputs.vendorNet >= deNet
    and (inputs.vendorFloor > inputs.ahNet or inputs.ahNet <= 1)
  -- (a soulbound item that can't be disenchanted and would have gone to the AH can't be posted: it's vendored, if it
  -- has a vendor price)
  if isBound and not canBeDisenchanted and postToAH and inputs.vendorSell >= 1 then sellToVendor = true end
  return { ah = postToAH, de = disenchant, vendor = sellToVendor }
end

-- What the flags mean for one item after Blizzard's limits: { ah, de, vendor } (true = do that). A DE flag on
-- something that can't be disenchanted means post it (vendor it when it's soulbound, since a soulbound item can't be
-- posted); a soulbound DE item on a character without Enchanting means vendor it. A soulbound item never says post,
-- whatever its AH flag says (it can't be posted). The one rule RT Bags, RT Mail, RT Tooltip and RT Group Picker all
-- follow, through Core.Suggest.
---@param flagged { ah: boolean, de: boolean, vendor: boolean } what the nets rule (or the flags' formulas) said
---@param item string|number
---@param isBound boolean
---@return { ah: boolean, de: boolean, vendor: boolean }
function Flags.BlizzardLimits(flagged, item, isBound)
  local Item = Core.Item
  local post, disenchant = flagged.ah and true or false, flagged.de and true or false
  local sell = flagged.vendor and true or false
  if disenchant and not Item.CanBeDisenchanted(item) then
    disenchant = false
    if isBound then sell = true else post = true end
  elseif disenchant and Item.VendorInsteadOfDisenchant(isBound) then
    disenchant, sell = false, true
  end
  if isBound then post = false end -- (soulbound: can't be posted, so no AH whatever the flag says)
  return { ah = post, de = disenchant, vendor = sell }
end

local DEFAULT_ANSWERS = { "vendor", "de", "ah" }

-- The numbers the three flags are worked out from, by the Suite (Core.Prices: the default logic's formulas over
-- TSM's own prices), or nil when one of the nets has no value (an item with no price data at all)
local function NetInputs(read)
  local nets = Config.NET_SOURCES
  local ahNet, deNet = read(nets.ahNet), read(nets.deNet)
  local vendorNet, vendorFloor = read(nets.vendorNet), read(nets.vendorFloor)
  if not (ahNet and deNet and vendorNet and vendorFloor) then return nil end
  return { ahNet = ahNet, deNet = deNet, vendorNet = vendorNet, vendorFloor = vendorFloor,
    vendorSell = read(nets.vendorSell) or 0 }
end

-- What the three flags' own formulas say (each 1 or nothing): the answer for an item a net has no value for, as
-- the flag sources in TSM gave it before the Suite worked the flags out
local function FormulaAnswers(read)
  local flagged = {}
  for _, key in ipairs(DEFAULT_ANSWERS) do flagged[key] = read(rows[key].source) ~= nil end
  return flagged
end

local function DefaultDecide(ask)
  local Item = Core.Item
  local inputs = NetInputs(ask.read)
  local flagged = inputs and Flags.NetsRule(inputs, Item.CanBeDisenchanted(ask.item), ask.isBound)
    or FormulaAnswers(ask.read)
  return flagged, Flags.BlizzardLimits(flagged, ask.item, ask.isBound)
end

local function DefaultInputs()
  local inputs = {}
  for _, name in pairs(Config.NET_SOURCES) do inputs[#inputs + 1] = name end
  table.sort(inputs)
  return inputs
end

-- ============================================================================
-- The deciders
-- ============================================================================

-- Adds a decider: { id, answers = { the keys it answers under }, inputs = { the names it reads }, decide =
-- fn(ask) -> flagged, says }. ask = { itemString, item (the item ID, else the item string), isBound, read (the
-- Suite's price read for the item, Core.Prices.Reader) }; flagged = what it says before Blizzard's limits, says =
-- after, each { [answer key] = true / false }.
---@param decider { id: string, answers: string[], inputs: string[]|nil, decide: fun(ask: table): table, table }
---@return boolean ok
---@return string|nil why
function Flags.AddDecider(decider)
  if type(decider) ~= "table" or type(decider.id) ~= "string" or type(decider.answers) ~= "table"
    or type(decider.decide) ~= "function" then return false, Flags.WHY_BAD_DECIDER end
  if deciders[decider.id] then return false, Flags.WHY_DECIDER_TAKEN end
  deciders[decider.id] = { id = decider.id, answers = Core.Copy(decider.answers),
    inputs = Core.Copy(decider.inputs or {}), decide = decider.decide }
  return true
end

-- Runs a decider for one item (Core.Suggest keeps the answer for the session)
---@param id string the decider's id (Flags.AnsweredBy)
---@param ask table see Flags.AddDecider
---@return table flagged
---@return table says
function Flags.Decide(id, ask)
  return deciders[id].decide(ask)
end

-- Which decider answers a row, and the key it answers it under; nil for no such row
---@param key string
---@return string|nil deciderId
---@return string|nil answerKey
function Flags.AnsweredBy(key)
  local row = rows[key]
  if not row then return nil end
  return row.decider, row.answersAs or row.key
end

-- The names a row's decider reads (its declared inputs, sorted): what a change to a source would make it answer
-- again
---@param key string
---@return string[]
function Flags.Inputs(key)
  local row = rows[key]
  local decider = row and deciders[row.decider]
  return decider and Core.Copy(decider.inputs) or {}
end

-- ============================================================================
-- The rows
-- ============================================================================

-- A key a built-in box already has can't be a new flag's: a group type, Keep, or a name a module reserved
-- (Flags.Reserve: RT Bags' own boxes and sections, which share one list of keys with the flag rows)
local reserved = { keep = true }
local function Reserved(key)
  return Config.GROUP_TYPES[key] ~= nil or reserved[key] == true
end

-- Keeps names a module uses beside the flag keys (a section or box key) from ever being a new flag's
---@param keys string[]
function Flags.Reserve(keys)
  for _, key in ipairs(keys) do reserved[key] = true end
end

-- (a key is a plain name, letters, digits and _, so it never reads like a group section's "group:<path>")
local function CheckRow(row)
  return type(row) == "table" and type(row.key) == "string" and row.key:find("^[%w_]+$") ~= nil
    and type(row.label) == "string"
    and type(row.suggestion) == "string" and type(row.priority) == "number" and deciders[row.decider] ~= nil
end

local function Put(row)
  rows[row.key] = row
  Rebuild()
  changed.Tell()
end

-- Whether a formula name (any case) is already another row's, new or old
local function SourceTaken(name)
  return type(name) == "string" and bySource[name:lower()] ~= nil
end

-- Adds a player's row (editable, not saved yet). Refused when a field is missing, the decider isn't there, the key
-- is a row's or a built-in box's, or a formula name is another row's. A new row is never the junk row (a grey item
-- says RoboTools' Vendor) and never has a group in the shape (nothing is made in TSM for it).
---@param row table the row's fields (see the top of this file); readOnly, takesJunk, shape and groupName are ignored
---@return boolean ok
---@return string|nil why
function Flags.Add(row)
  if not CheckRow(row) then return false, Flags.WHY_BAD_ROW end
  if rows[row.key] or Reserved(row.key) then return false, Flags.WHY_KEY_TAKEN end
  if SourceTaken(row.source) or SourceTaken(row.oldSource) then return false, Flags.WHY_SOURCE_TAKEN end
  local added = Core.Copy(row)
  added.readOnly, added.takesJunk, added.shape, added.groupName = false, nil, nil, nil
  Put(added)
  return true
end

-- Changes a player's row (label, suggestion, priority, color). RoboTools' own rows are refused.
---@param key string
---@param fields table
---@return boolean ok
---@return string|nil why
function Flags.Change(key, fields)
  local row = rows[key]
  if not row then return false, Flags.WHY_NO_ROW end
  if row.readOnly then return false, Flags.WHY_READ_ONLY end
  local changedRow = Core.Copy(row)
  for field, value in pairs(fields or {}) do
    if CHANGEABLE[field] then changedRow[field] = value end
  end
  if not CheckRow(changedRow) then return false, Flags.WHY_BAD_ROW end
  Put(changedRow)
  return true
end

-- Removes a player's row. RoboTools' own rows are refused.
---@param key string
---@return boolean ok
---@return string|nil why
function Flags.Remove(key)
  local row = rows[key]
  if not row then return false, Flags.WHY_NO_ROW end
  if row.readOnly then return false, Flags.WHY_READ_ONLY end
  rows[key] = nil
  Rebuild()
  changed.Tell()
  return true
end

-- Copies a row under a new key: editable, answered by the same decider the same way, without the flag's formula
-- names (they stay the original's), not the junk row and with no group in the shape. fields = what the copy changes
-- (as Flags.Change).
---@param key string the row to copy
---@param newKey string
---@param fields table|nil
---@return boolean ok
---@return string|nil why
function Flags.Copy(key, newKey, fields)
  local row = rows[key]
  if not row then return false, Flags.WHY_NO_ROW end
  local copy = Core.Copy(row)
  copy.key, copy.answersAs = newKey, row.answersAs or row.key
  copy.source, copy.oldSource, copy.takesJunk, copy.shape, copy.groupName = nil, nil, nil, nil, nil
  copy.holds = nil -- (its words name the original: a copy's RT Bags tip reads from its own label)
  for field, value in pairs(fields or {}) do
    if CHANGEABLE[field] then copy[field] = value end
  end
  return Flags.Add(copy)
end

-- A copy of one row, or nil
---@param key string
---@return table|nil
function Flags.Row(key)
  return rows[key] and Core.Copy(rows[key]) or nil
end

-- The row keys by priority: the order the Suggest walks them
---@return string[]
function Flags.Keys()
  return Core.Copy(order)
end

-- The order lists show the flags in today: AH, Disenchant, Vendor, the walk's order turned around (every list will
-- read the walk's order instead, Vendor first)
---@return string[]
function Flags.ListOrder()
  local list = {}
  for index = #order, 1, -1 do list[#list + 1] = order[index] end
  return list
end

-- The keys of the rows with a group in the shape (blank groups under Suggest in TSM), by priority: RoboTools' three,
-- Vendor, Disenchant, AH. Fixed once the file has loaded (a row added later never has one), so the shape reads it
-- at load.
---@return string[]
function Flags.ShapeKeys()
  local keys = {}
  for _, key in ipairs(order) do
    if rows[key].shape then keys[#keys + 1] = key end
  end
  return keys
end

-- Whether a key is a row's
---@param key string|nil
---@return boolean
function Flags.Has(key)
  return key ~= nil and rows[key] ~= nil
end

-- A row's label ("Disenchant"); nil for no such row
---@param key string|nil
---@return string|nil
function Flags.Label(key)
  return key and rows[key] and rows[key].label
end

-- What doing a row's flag is (one of Flags.MOVE); nil for no such row or a row that doesn't say
---@param key string|nil
---@return string|nil
function Flags.Move(key)
  return key and rows[key] and rows[key].move
end

-- The name a row's blank group under Suggest is built with in TSM; nil for a row with no group in the shape
---@param key string|nil
---@return string|nil
function Flags.GroupName(key)
  return key and rows[key] and rows[key].groupName
end

-- A row's group type icon; nil for no such row or a row without one
---@param key string|nil
---@return string|nil
function Flags.Icon(key)
  return key and rows[key] and rows[key].icon
end

-- Whether a row is one of RoboTools' own (read-only)
---@param key string
---@return boolean
function Flags.IsDefault(key)
  return rows[key] ~= nil and rows[key].readOnly == true
end

-- Which row a formula name is, under its new or its old name (any case, spaces trimmed); nil for any other name
---@param source string|nil
---@return string|nil
function Flags.KeyOf(source)
  if type(source) ~= "string" then return nil end
  return bySource[strtrim(source):lower()]
end

-- A row's formula name in TSM now (nil for a row without one)
---@param key string
---@return string|nil
function Flags.Source(key)
  return rows[key] and rows[key].source
end

-- Every name a row goes by: its formula name now, then the one before the rename (for a list of every source that
-- is that flag, like the Flag Editor's)
---@param key string
---@return string[]
function Flags.Names(key)
  local row, names = rows[key], {}
  if row and row.source then names[#names + 1] = row.source end
  if row and row.oldSource then names[#names + 1] = row.oldSource end
  return names
end

-- What a row's section in RT Bags holds, in words (its row's hover tip); nil for no such row or a row that doesn't
-- say
---@param key string|nil
---@return string|nil
function Flags.Holds(key)
  return key and rows[key] and rows[key].holds
end

-- What a row suggests, in words (the words after "Suggest: "); nil for no such row
---@param key string|nil
---@return string|nil
function Flags.Suggestion(key)
  return key and rows[key] and rows[key].suggestion
end

-- The row a grey item says (junk is vendored, whatever the flags say)
---@return string
function Flags.JunkKey()
  for _, key in ipairs(order) do
    if rows[key].takesJunk then return key end
  end
end

-- fn() runs after a row is added, changed or removed
---@param fn fun()
function Flags.OnChanged(fn)
  changed.Add(fn)
end

-- ============================================================================
-- RoboTools' own rows: Vendor beats Disenchant beats AH (the default logic flags one action by gold value, so the
-- priority only breaks a tie between custom formulas). color = its RT Tooltip line's default color (r, g, b from 0
-- to 1), a saved-settings default the player can change on that page, like Config.LINE_COLORS. Each has its blank
-- group under Suggest in TSM, with Suggest's gold coin.
-- ============================================================================

Flags.AddDecider({ id = "default", answers = DEFAULT_ANSWERS, inputs = DefaultInputs(), decide = DefaultDecide })
for _, row in ipairs({
  { key = "vendor", label = "Vendor", suggestion = "Vendor Item", source = "rtvendor", oldSource = "zvendornow",
    groupName = "Vendor", priority = 10, takesJunk = true, move = Flags.MOVE.vendor,
    color = Config.LINE_COLORS.vendorSell, -- (green, like Vendor Sell)
    meaning = "Flag: selling to a vendor pays the most.",
    holds = "Items your vendor flag says to sell to a vendor." },
  { key = "de", label = "Disenchant", suggestion = "Disenchant", source = "rtdisenchant", oldSource = "zdenow",
    groupName = "Disenchant", priority = 20, move = Flags.MOVE.disenchant, color = { 0.459, 0.016, 0.494 }, -- (purple)
    meaning = "Flag: disenchanting pays more than the AH or vendor.",
    holds = "Items your disenchant flag says to disenchant." },
  { key = "ah", label = "AH", suggestion = "Post Auction", source = "rtauction", oldSource = "zpostaucnow",
    groupName = "AH", priority = 30, move = Flags.MOVE.auction, color = { 0.969, 0.388, 0 }, -- (orange)
    meaning = "Flag: posting on the AH pays the most.",
    holds = "Items your auction flag says to post on the auction house." },
}) do
  row.decider, row.readOnly, row.shape, row.icon = "default", true, true, Config.SUGGEST_ICON
  rows[row.key] = row
end
Rebuild()
