-- RoboToolsCore, front end: the row that glows in a group tree (part of UI/GroupTree.lua, split off for room): "your
-- item is here". tree:Locate(where) finds the nearest row in view for an item, scrolls to it and pulses it in the gold
-- of the tour (Theme.GLOW). Nothing is opened for it: while its group is folded the group's row glows (or the nearest
-- one above it that shows), and as the player opens it the glow moves on, down to the item's own row.
-- It glows until something else is located, its row is right-clicked (or the item's own row clicked), tree:LetGo(), or
-- a while after tree:LetGoSoon(), so the mouse has time to get there.

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI

local ROW_HEIGHT = Theme.SIZE.tsmRow
local GLOW_LEVELS_ABOVE = 10 -- frame levels over the list: above the rows and the marks on them
local LINGER_SECONDS = 8 -- how long it still glows after tree:LetGoSoon()

-- The nearest row for a spot ({ itemString, paths = the groups (or view rows) it is in, nearest first }): the item's
-- own row, else a row of another variant of it in the same group (TSM lists the base item), else the first of its
-- paths that shows. Returns the row's place in tree.rows, or nil.
local function FindRow(tree, spot)
  local ranks, itemKey = {}, Core.Item.Key(spot.itemString)
  for rank, path in ipairs(spot.paths or {}) do
    ranks[path] = ranks[path] or rank
  end

  local bestIndex, bestRank
  for index, shown in ipairs(tree.rows) do
    local node, rank = shown.node, nil
    if not node.isFile then
      rank = ranks[node.path]
    elseif node.itemString == spot.itemString then
      return index
    elseif itemKey and ranks[node.path] == 1 and Core.Item.Key(node.itemString) == itemKey then
      rank = 0
    end

    if rank and (not bestRank or rank < bestRank) then
      bestIndex, bestRank = index, rank
    end
  end

  return bestIndex
end

-- The frame that glows, made the first time: a gold edge and a light gold wash over the row. It takes no mouse, so
-- the row under it keeps its hover, clicks and drags.
local function Glow(tree)
  if tree.glow then
    return tree.glow
  end

  local glow = CreateFrame("Frame", nil, tree.child)
  glow:SetFrameLevel(tree.child:GetFrameLevel() + GLOW_LEVELS_ABOVE)
  glow:SetHeight(ROW_HEIGHT)
  glow.fill = glow:CreateTexture(nil, "ARTWORK")
  glow.fill:SetAllPoints()
  UI.AddGlowEdge(glow)
  glow:Hide()
  tree.glow = glow
  return glow
end

local LocateMethods = {}

-- Puts the glow on the row for what is being located, as the tree shows now (tree:Refresh runs it too). Nothing is
-- located, or no row stands for it: no glow.
function LocateMethods:PlaceGlow()
  local locating = self.locating
  if not locating then
    return
  end

  local spot = Core.SafeCall(self.opts.module, "finding an item in your groups", locating.where)
  local index = type(spot) == "table" and FindRow(self, spot) or nil
  self.glowIndex = index
  local glow = Glow(self)
  if not index then
    if glow.pulse then
      glow.pulse:Stop()
    end

    glow:Hide()
    return
  end

  local node = self.rows[index].node
  local key = node.path .. "|" .. (node.itemString or "")
  -- (the player opened or shut a group on the way to it: the wait before it goes starts over, and the row it moved to
  -- comes into view, since a group lists its own items before its subgroups)
  local isNextRow = locating.key ~= nil and locating.key ~= key
  locating.key = key
  if isNextRow then
    if locating.leaving then
      self:LetGoSoon(true)
    end

    if not self.dragged then
      self:ScrollToRow(index)
    end
  end

  glow:ClearAllPoints()
  glow:SetPoint("TOPLEFT", self.child, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
  glow:SetWidth(self.listWidth)
  if glow:IsShown() then
    return
  end

  local r, g, b = Theme.Color("accent")
  glow.fill:SetColorTexture(r, g, b, Theme.GLOW.fillAlpha)
  glow:PaintEdge()
  glow:Show()
  if glow.pulse then
    glow.pulse:Play()
  end
end

-- Makes the row an item is in glow, and scrolls to it. where = fn() -> { itemString, paths } (FindRow), asked again at
-- every redraw, so the glow follows the item as it moves. Returns whether a row stands for it.
---@param where fun(): table|nil
---@return boolean
function LocateMethods:Locate(where)
  self.locating = { where = where }
  self:PlaceGlow()
  if self.glowIndex then
    self:ScrollToRow(self.glowIndex)
  end

  return self.glowIndex ~= nil
end

-- Lets the glow go at once (the mouse left the item), unless it is going on its own already (LetGoSoon: an item just
-- moved keeps its time)
function LocateMethods:LetGo()
  if self.locating and not self.locating.leaving then
    self:StopLocating()
  end
end

-- Lets the glow go in a while (nobody's mouse holds it: an item just moved). Asked again while it waits,
-- it changes nothing, unless restart = true: then the wait starts over.
---@param restart boolean|nil
function LocateMethods:LetGoSoon(restart)
  local locating = self.locating
  if not locating or (locating.leaving and not restart) then
    return
  end

  local leaving = {}
  locating.leaving = leaving
  C_Timer.After(
    LINGER_SECONDS,
    Core.Guard(self.opts.module, "letting go of an item's glow", function()
      if self.locating == locating and locating.leaving == leaving then
        self:StopLocating()
      end
    end)
  )
end

--- No glow any more
function LocateMethods:StopLocating()
  self.locating, self.glowIndex = nil, nil
  if not self.glow then
    return
  end

  if self.glow.pulse then
    self.glow.pulse:Stop()
  end

  self.glow:Hide()
end

-- Gives a UI.GroupTree its glow: tree:Locate, tree:LetGo, tree:LetGoSoon, tree:StopLocating, tree:PlaceGlow.
-- tree.glow = the frame (made at the first use), tree.glowIndex = the place in tree.rows of the row it is on.
---@param tree Frame a UI.GroupTree
function UI.AddGroupTreeLocate(tree)
  UI.AddMethods(tree, LocateMethods)
end
