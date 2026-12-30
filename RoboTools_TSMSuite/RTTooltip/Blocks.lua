--[[
  RT Tooltip: its blocks, Crafting and Disenchant. A block is one line in the player's list that draws a table. It has
  nothing to show while TSM's own is on, so there are never both.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local TSM = Core.TSM

M.BLOCK_FORMAT = "block"

--- Get a mat's name in its quality's color, or nil until the game or TSM knows it
local function GetMatName(item)
  local itemInfo = Core.Item.GetInfo(item)
  local name = itemInfo and itemInfo.name or TSM.GetItemName(Core.Item.GetKey(item))
  return name and Core.Item.GetQualityText(name, itemInfo and itemInfo.quality)
end

--- Get what crafting one takes
local function GetCraftingBlock(itemString)
  local craft = Core.Recipes.CalculateCraft(itemString)
  if not craft then
    return nil
  end

  local block = { isCrafting = true, total = craft.cost, profit = craft.profit, mats = {} }
  for _, mat in ipairs(craft.mats) do
    local name = GetMatName(mat.item)

    -- A mat the game is still loading is there at the next redraw
    if name then
      block.mats[#block.mats + 1] = { name = name, quantity = mat.quantity, price = mat.price }
    end
  end

  return block
end

--- Get a disenchant mat's name, "this or that" where the item can give either
local function GetDisenchantMatName(mat)
  local name, orName = GetMatName(mat.itemID), mat.orItemID and GetMatName(mat.orItemID)
  if name and orName then
    return name .. " or " .. orName
  end
  return name
end

--- Get what disenchanting one gives. isUnknown means no guide says which mats, isSum that every row has a value
local function GetDisenchantBlock(itemString)
  local result = Core.Disenchant.GetItemDisenchant(itemString)
  if not result then
    return nil
  end

  local block = { total = result.total, isUnknown = result.mats == nil, isSum = result.mats ~= nil, mats = {} }
  for _, mat in ipairs(result.mats or {}) do
    -- No price, or two mats: nothing to add up
    if not mat.worth then
      block.isSum = false
    end

    local name = GetDisenchantMatName(mat)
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

--- Calculate a block's total row for this many of the item. A disenchant's rows are rounded first, so they add up
---@param block table what M.ReadBlock gives
---@param quantity number
---@return number|nil
function M.CalculateBlockTotal(block, quantity)
  if not block.isSum then
    return block.total and block.total * quantity
  end

  local sum = 0
  for _, mat in ipairs(block.mats) do
    sum = sum + math.floor(mat.worth * quantity + 0.5)
  end

  return sum
end

-- The blocks, by source key. tsm is the one of TSM's own tooltip blocks it stands in for
M.BLOCKS = {
  ["rt:crafting"] = {
    name = "Crafting block",
    variable = "rtcraftingblock",
    tsm = "crafting",
    read = GetCraftingBlock,
  },
  ["rt:disenchant"] = {
    name = "Disenchant block",
    variable = "rtdisenchantblock",
    tsm = "disenchant",
    read = GetDisenchantBlock,
  },
}

--- List the blocks as sources to add
---@return table[]
function M.GetBlockSources()
  local blockSources = {}
  for key, block in pairs(M.BLOCKS) do
    blockSources[#blockSources + 1] =
      { key = key, name = block.name, label = M.BLOCK_LABELS[key], custom = false, format = M.BLOCK_FORMAT }
  end

  table.sort(blockSources, function(a, b) return a.key < b.key end)
  return blockSources
end

--- Get the block a line's source names
---@param source string|nil
---@return table|nil
function M.GetSourceBlock(source)
  return M.BLOCKS[strtrim(source or ""):lower()]
end

--- Get the variable name the page shows for a source
---@param source string|nil
---@return string
function M.GetVariableName(source)
  local block = M.GetSourceBlock(source)
  if block then
    return block.variable
  end

  if M.IsSuggest(source) then
    return "rtsuggest"
  end

  return source or ""
end

--- Check whether TSM shows its own version of a block, so ours stays out
---@param block table one of M.BLOCKS
---@return boolean
function M.IsBlockShownByTSM(block)
  return TSM.DoesShowTooltips() and TSM.GetTSMBlocksShown()[block.tsm]
end

--- Read what a block's line shows for an item
---@param block table one of M.BLOCKS
---@param itemString string
---@return table|nil
function M.ReadBlock(block, itemString)
  if M.IsBlockShownByTSM(block) then
    return nil
  end
  return block.read(itemString)
end

--- Check which of TSM's blocks have one of ours on the player's lines
local function FindBlocksOnLines()
  local blocksOn = { crafting = false, disenchant = false }
  for _, line in ipairs(M.GetLines()) do
    local block = line.on and M.GetSourceBlock(line.source)
    if block then
      blocksOn[block.tsm] = true
    end
  end

  return blocksOn
end

--- Check whether a block on the player's lines is hidden because TSM shows its own
---@return boolean
function M.HasHiddenBlock()
  local blocksOn = FindBlocksOnLines()
  for _, block in pairs(M.BLOCKS) do
    if blocksOn[block.tsm] and M.IsBlockShownByTSM(block) then
      return true
    end
  end

  return false
end

--[[
  So RoboTools' setup turns off only the blocks ours replace. It goes by the module's switch, since setup may have just
  changed it and not reloaded yet.
]]
TSM.SetBlockStandIns(function()
  local isOn = M.db ~= nil and (not Core.enabledCheck or Core.enabledCheck(M))
  if isOn then
    return FindBlocksOnLines()
  end
  return { crafting = false, disenchant = false }
end)

--- Check whether RoboTools' setup would turn off a block of TSM's
---@return boolean
function M.CanSetupTurnOffBlocks()
  return next(TSM.GetSettingsWithBlocksOff()) ~= nil
end
