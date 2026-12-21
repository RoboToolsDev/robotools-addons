-- RT Tooltip: its blocks, Crafting and Disenchant. A block is one line in the player's list (added, moved, renamed and
-- switched off like any other) that draws a main row and the mats indented under it. This file says what each one
-- holds and whether TSM is showing its own; Tooltip.lua turns that into text, TSMBlocks.lua is the button on the page.
-- No frames here.
-- Never both: a block of ours has nothing to show while TSM's own is on.

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local TSM, Backups = Core.TSM, Core.Backups

M.BLOCK_FORMAT = "block" -- the one format a block's line has

-- A mat's name, or nil until the game (or TSM) knows it
local function MatName(item)
  local info = Core.Item.Info(item)
  return info and info.name or TSM.ItemName(Core.Item.Key(item))
end

-- { total, profit, isCrafting = true, mats = { { name, quantity, price }, ... } } for one of the item, or nil
local function CraftingBlock(itemString)
  local craft = Core.Recipes.For(itemString)
  if not craft then return nil end
  local block = { isCrafting = true, total = craft.cost, profit = craft.profit, mats = {} }
  for _, mat in ipairs(craft.mats) do
    local name = MatName(mat.item)
    -- (a mat the game is still loading is there at the next redraw)
    if name then block.mats[#block.mats + 1] = { name = name, quantity = mat.quantity, price = mat.price } end
  end
  return block
end

-- { total, mats = { { name, chance, least, most, isAbout, isUnder }, ... }, isUnknown = no guide says which mats }, or
-- nil
local function DisenchantBlock(itemString)
  local result = Core.Disenchant.For(itemString)
  if not result then return nil end
  local block = { total = result.total, isUnknown = result.mats == nil, mats = {} }
  for _, mat in ipairs(result.mats or {}) do
    local name, orName = MatName(mat.itemID), mat.orItemID and MatName(mat.orItemID)
    if name and orName then name = name .. " or " .. orName end
    if name then
      block.mats[#block.mats + 1] = { name = name, chance = mat.chance, least = mat.least, most = mat.most,
        isAbout = mat.isAbout, isUnder = mat.isUnder }
    end
  end
  return block
end

-- key -> what a block is: name = what the page calls its source (its line's own name: M.BLOCK_LABELS); tsm = the one
-- of TSM's own tooltip blocks it stands in for (TSM.OwnBlocks); read(itemString) -> its rows, or nil
M.BLOCKS = {
  ["rt:crafting"] = { name = "Crafting block", tsm = "crafting", read = CraftingBlock },
  ["rt:disenchant"] = { name = "Disenchant block", tsm = "disenchant", read = DisenchantBlock },
}

-- The blocks as sources to add (M.AllSources puts them first), a-z
---@return table[]
function M.BlockSources()
  local list = {}
  for key, block in pairs(M.BLOCKS) do
    list[#list + 1] = { key = key, name = block.name, label = M.BLOCK_LABELS[key], custom = false,
      format = M.BLOCK_FORMAT }
  end
  table.sort(list, function(a, b) return a.key < b.key end)
  return list
end

-- The block a line's source names, or nil for any other source
---@param source string|nil
---@return table|nil
function M.BlockOf(source)
  return M.BLOCKS[strtrim(source or ""):lower()]
end

-- Whether TSM is showing its own version of a block, so ours stays out (a TSM that adds nothing to tooltips isn't)
---@param block table one of M.BLOCKS
---@return boolean
function M.TSMShowsBlock(block)
  return TSM.ShowsTooltips() and TSM.OwnBlocks()[block.tsm]
end

-- What a block's line shows for an item, or nil: TSM shows its own, or there is nothing to show
---@param block table one of M.BLOCKS
---@param itemString string
---@return table|nil
function M.ReadBlock(block, itemString)
  if M.TSMShowsBlock(block) then return nil end
  return block.read(itemString)
end

-- ============================================================================
-- TSM's own two blocks, off and back on (the button on the page)
-- ============================================================================

local WHY_WAITING = "Group changes are waiting to sync. Sync or cancel them first."

-- Whether TSM is showing either of its own blocks
---@return boolean
function M.TSMShowsAnyBlock()
  return TSM.ShowsTooltips() and M.TSMBlocksOn()
end

-- Whether either of TSM's own blocks is switched on, its tooltips showing or not: what the button turns off
---@return boolean
function M.TSMBlocksOn()
  local shown = TSM.OwnBlocks()
  return shown.crafting or shown.disenchant
end

-- What the page calls the blocks that are on none of the player's lines (they'd see neither ours nor TSM's), a-z
---@return string[]
function M.MissingBlocks()
  local isOn, names = {}, {}
  for _, line in ipairs(M.Lines()) do
    local block = line.on and M.BlockOf(line.source)
    if block then isOn[block] = true end
  end
  for _, block in pairs(M.BLOCKS) do
    if not isOn[block] then names[#names + 1] = block.name end
  end
  table.sort(names)
  return names
end

-- TSM's settings to go back to later, from what they are now and what was kept before: a block that is on goes back to
-- how it is now, one that is off already to how it was. nil when both are off and nothing was kept.
local function SettingsToKeep(now, kept)
  local hasCrafting = now.craftingCost or now.detailedMats
  local hasDisenchant = now.destroy ~= TSM.OWN_BLOCKS_OFF.destroy
  if not (hasCrafting or hasDisenchant) then return kept end
  local crafting, disenchant = hasCrafting and now or kept or now, hasDisenchant and now or kept or now
  return { craftingCost = crafting.craftingCost, detailedMats = crafting.detailedMats, destroy = disenchant.destroy }
end

-- Whether TSM's blocks can be changed now: true, or false + why. Changes nothing.
---@return boolean ok, string|nil why
function M.CanChangeTSMBlocks()
  if TSM.WaitingCount() > 0 then return false, WHY_WAITING end
  local ok, why = TSM.CanWriteOwnBlocks()
  if not ok then return false, why end
  local ready, whyNot = Backups.Ready(Backups.SETUP)
  if not ready then return false, ("RoboTools can't keep a backup right now (%s)."):format(tostring(whyNot)) end
  return true
end

-- Turns TSM's own Crafting and Disenchant blocks off (what they were is kept, for turning them back on), or back on
-- as they were (TSM's own defaults when nothing was kept). After a backup, with no reload. The caller asked the player
-- first. true, or false + why.
---@param on boolean
---@return boolean ok, string|nil why
function M.SetTSMBlocks(on)
  local ok, why = M.CanChangeTSMBlocks()
  if not ok then return false, why end
  local saved = M.db.global
  local before = TSM.OwnBlockSettings()
  local done, whyNot = Backups.Before(Backups.SETUP, nil,
    { context = on and "turning TSM's tooltip blocks back on" or "turning TSM's tooltip blocks off" }, function()
      return TSM.WriteOwnBlocks(on and (saved.tsmBlocks or TSM.OWN_BLOCKS_ON) or TSM.OWN_BLOCKS_OFF)
    end)
  if not done then return false, whyNot end
  saved.tsmBlocks = not on and SettingsToKeep(before, saved.tsmBlocks) or nil
  M.SettingsChanged()
  return true
end
