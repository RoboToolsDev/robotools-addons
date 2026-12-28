--[[
  RT Tooltip: its blocks, Crafting and Disenchant. A block is one line in the player's list, added, moved, renamed and
  switched off like any other, that draws a table: a title, a row per mat and a total.
  This file says what each one holds, and Drawing.lua turns that into text. No frames here.
  A block of ours has nothing to show while TSM's own is on, so there are never both. RoboTools' setup turns TSM's off
  (TSM.OwnBlocksOff).
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local TSM = Core.TSM

M.BLOCK_FORMAT = "block" -- the one format a block's line has

--- Get a mat's name in its quality's color, or nil until the game or TSM knows it
local function MatName(item)
  local info = Core.Item.Info(item)
  local name = info and info.name or TSM.ItemName(Core.Item.Key(item))
  return name and Core.Item.QualityText(name, info and info.quality)
end

--- Get what crafting one takes, { total, profit, isCrafting, mats = { { name, quantity, price }, ... } }, or nil
local function CraftingBlock(itemString)
  local craft = Core.Recipes.For(itemString)
  if not craft then
    return nil
  end

  local block = { isCrafting = true, total = craft.cost, profit = craft.profit, mats = {} }
  for _, mat in ipairs(craft.mats) do
    local name = MatName(mat.item)

    -- A mat the game is still loading is there at the next redraw
    if name then
      block.mats[#block.mats + 1] = { name = name, quantity = mat.quantity, price = mat.price }
    end
  end

  return block
end

--[[
  Get what disenchanting one gives, { total, isSum, isUnknown, mats }, or nil.
  total: TSM's destroy value, or nil when a mat has no price. isUnknown: no guide says which mats.
  isSum: every row has a value, so the total shown is theirs.
  mats: { { name, chance, least, most, isAbout, isUnder, price, worth }, ... }
]]
local function DisenchantBlock(itemString)
  local result = Core.Disenchant.For(itemString)
  if not result then
    return nil
  end

  local block = { total = result.total, isUnknown = result.mats == nil, isSum = result.mats ~= nil, mats = {} }
  for _, mat in ipairs(result.mats or {}) do
    -- No price, or two mats: nothing to add up
    if not mat.worth then
      block.isSum = false
    end

    local name, orName = MatName(mat.itemID), mat.orItemID and MatName(mat.orItemID)
    if name and orName then
      name = name .. " or " .. orName
    end

    if name then
      block.mats[#block.mats + 1] = {
        name = name,
        chance = mat.chance,
        least = mat.least,
        most = mat.most,
        isAbout = mat.isAbout,
        isUnder = mat.isUnder,
        price = mat.price,
        worth = mat.worth,
      }
    else
      -- A mat the game is still loading has no row yet
      block.isSum = false
    end
  end

  return block
end

--[[
  Get what a block's total row says for this many of the item, or nil.
  A recipe's is its cost. A disenchant's is the sum of its rows as they read, each rounded so they add up on screen, or
  TSM's destroy value where a row has no value. The Suggest goes by TSM's value either way (rules.md section 8).
]]
---@param block table what M.ReadBlock gives
---@param quantity number
---@return number|nil
function M.BlockTotal(block, quantity)
  if not block.isSum then
    return block.total and block.total * quantity
  end

  local sum = 0
  for _, mat in ipairs(block.mats) do
    sum = sum + math.floor(mat.worth * quantity + 0.5)
  end

  return sum
end

--[[
  The blocks, by source key
  name: what the page calls it under Add sources (its line's own name is in M.BLOCK_LABELS)
  variable: the variable name the page shows for it
  tsm: the one of TSM's own tooltip blocks it stands in for (TSM.OwnBlocks)
  read(itemString): gets its rows, or nil
]]
M.BLOCKS = {
  ["rt:crafting"] = { name = "Crafting block", variable = "rtcraftingblock", tsm = "crafting", read = CraftingBlock },
  ["rt:disenchant"] = {
    name = "Disenchant block",
    variable = "rtdisenchantblock",
    tsm = "disenchant",
    read = DisenchantBlock,
  },
}

--- List the blocks as sources to add, from A to Z (for M.AllSources)
---@return table[]
function M.BlockSources()
  local list = {}
  for key, block in pairs(M.BLOCKS) do
    list[#list + 1] =
      { key = key, name = block.name, label = M.BLOCK_LABELS[key], custom = false, format = M.BLOCK_FORMAT }
  end

  table.sort(list, function(a, b) return a.key < b.key end)
  return list
end

--- Get the block a line's source names, or nil for any other source
---@param source string|nil
---@return table|nil
function M.BlockOf(source)
  return M.BLOCKS[strtrim(source or ""):lower()]
end

--- Get the variable name the page shows for a source: a block's own, the Suggest's, else the source as it is
---@param source string|nil
---@return string
function M.VariableName(source)
  local block = M.BlockOf(source)
  return block and block.variable or M.IsSuggest(source) and "rtsuggest" or source or ""
end

--- Check whether TSM shows its own version of a block, so ours stays out. A TSM that adds nothing to tooltips doesn't
---@param block table one of M.BLOCKS
---@return boolean
function M.TSMShowsBlock(block)
  return TSM.ShowsTooltips() and TSM.OwnBlocks()[block.tsm]
end

--- Read what a block's line shows for an item, or nil when TSM shows its own or there's nothing to show
---@param block table one of M.BLOCKS
---@param itemString string
---@return table|nil
function M.ReadBlock(block, itemString)
  if M.TSMShowsBlock(block) then
    return nil
  end
  return block.read(itemString)
end

--- Check which of TSM's blocks have one of ours on the player's lines: { crafting = bool, disenchant = bool }
local function BlocksOnLines()
  local isOn = { crafting = false, disenchant = false }
  for _, line in ipairs(M.Lines()) do
    local block = line.on and M.BlockOf(line.source)
    if block then
      isOn[block.tsm] = true
    end
  end

  return isOn
end

--- Check whether a block on the player's lines is hidden because TSM shows its own
---@return boolean
function M.IsBlockHidden()
  local isOn = BlocksOnLines()
  for _, block in pairs(M.BLOCKS) do
    if isOn[block.tsm] and M.TSMShowsBlock(block) then
      return true
    end
  end

  return false
end

--[[
  Tell the core which of TSM's blocks have one of ours to take their place, so RoboTools' setup turns only those off.
  There are none while RT Tooltip is switched off. That goes by its switch, not by whether it runs yet: a module ticked
  on or off follows at the next reload, and setup's own reload is that one.
]]
TSM.SetBlockStandIns(function()
  local isOn = M.db ~= nil and (not Core.enabledCheck or Core.enabledCheck(M))
  return isOn and BlocksOnLines() or { crafting = false, disenchant = false }
end)

--- Check whether RoboTools' setup would turn off a block of TSM's (it can't when TSM keeps the setting another way)
---@return boolean
function M.CanSetupTurnOff()
  return next(TSM.OwnBlocksOff()) ~= nil
end
