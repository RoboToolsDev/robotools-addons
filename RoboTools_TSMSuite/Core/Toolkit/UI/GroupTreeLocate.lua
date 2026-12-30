-- The row that glows in a group tree to show where an item is. Nothing opens for it: a folded group's own row glows

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI

local ROW_HEIGHT = Theme.SIZE.tsmRow
local GLOW_LEVELS_ABOVE = 10 -- above the rows and the marks on them
local LINGER_SECONDS = 8 -- how long it still glows after tree:LetGoSoon()

--- Find the nearest row for an item: its own, a variant's (TSM lists the base item), else a group's it is in
local function FindRow(tree, spot)
  local ranks, itemKey = {}, Core.Item.GetKey(spot.itemString)
  -- The lowest rank wins: 0 for a variant of the item in its own group, then its groups in order
  for rank, path in ipairs(spot.paths or {}) do
    ranks[path] = ranks[path] or rank
  end

  local bestIndex, bestRank
  for index, shownRow in ipairs(tree.rows) do
    local node, rank = shownRow.node, nil
    if not node.isFile then
      rank = ranks[node.path]
    elseif node.itemString == spot.itemString then
      return index
    elseif itemKey and ranks[node.path] == 1 and Core.Item.GetKey(node.itemString) == itemKey then
      rank = 0
    end

    if rank and (not bestRank or rank < bestRank) then
      bestIndex, bestRank = index, rank
    end
  end

  return bestIndex
end

--- Get the frame that glows. It takes no mouse, so the row under it keeps its hover, clicks and drags
local function GetGlow(tree)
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

local function HideGlow(glow)
  if glow.pulse then
    glow.pulse:Stop()
  end

  glow:Hide()
end

--- Bring the glowing row into view when it's another one than last time
local function FollowToRow(tree, locating, index)
  local node = tree.rows[index].node
  local rowKey = node.path .. "|" .. (node.itemString or "")
  local isOtherRow = locating.rowKey ~= nil and locating.rowKey ~= rowKey
  locating.rowKey = rowKey
  if not isOtherRow then
    return
  end

  -- The player folded or opened a group on the way, so the wait starts over
  if locating.leaveToken then
    tree:LetGoSoon(true)
  end

  if not tree.dragged then
    tree:ScrollToRow(index)
  end
end

--- Put the glow frame on tree.rows[index], and light it if it was out
local function ShowGlow(tree, glow, index)
  glow:ClearAllPoints()
  glow:SetPoint("TOPLEFT", tree.child, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
  glow:SetWidth(tree.listWidth)
  if glow:IsShown() then
    return
  end

  local r, g, b = Theme.GetColor("accent")
  glow.fill:SetColorTexture(r, g, b, Theme.GLOW.fillAlpha)
  glow:PaintEdge()
  glow:Show()
  if glow.pulse then
    glow.pulse:Play()
  end
end

local LocateMethods = {}

--- Put the glow on the item's row as the tree shows now. Every redraw runs it
function LocateMethods:PlaceGlow()
  local locating = self.locating
  if not locating then
    return
  end

  local spot = Core.RunSafely(self.options.module, "finding an item in your groups", locating.getSpot)
  local index = type(spot) == "table" and FindRow(self, spot) or nil
  self.glowIndex = index
  local glow = GetGlow(self)
  if not index then
    HideGlow(glow)
    return
  end

  FollowToRow(self, locating, index)
  ShowGlow(self, glow, index)
end

--[[
  Make an item's row glow, and scroll to it. Returns whether it has a row
  getSpot(): gives { itemString, paths }, its groups or view rows nearest first. It's asked again on every redraw
]]
---@param getSpot fun(): table|nil
---@return boolean
function LocateMethods:Locate(getSpot)
  self.locating = { getSpot = getSpot }
  self:PlaceGlow()
  if self.glowIndex then
    self:ScrollToRow(self.glowIndex)
  end

  return self.glowIndex ~= nil
end

--- Stop the glow now, unless it's on its way out already
function LocateMethods:LetGo()
  if self.locating and not self.locating.leaveToken then
    self:StopLocating()
  end
end

--- Stop the glow in a while. Asking again changes nothing, unless restart starts the wait over
---@param restart boolean|nil
function LocateMethods:LetGoSoon(restart)
  local locating = self.locating
  if not locating or (locating.leaveToken and not restart) then
    return
  end

  -- A new one for each wait, so an older timer finds it changed and does nothing
  local leaveToken = {}
  locating.leaveToken = leaveToken
  C_Timer.After(
    LINGER_SECONDS,
    Core.Guard(self.options.module, "letting go of an item's glow", function()
      if self.locating == locating and locating.leaveToken == leaveToken then
        self:StopLocating()
      end
    end)
  )
end

--- Stop the glow
function LocateMethods:StopLocating()
  self.locating, self.glowIndex = nil, nil
  if self.glow then
    HideGlow(self.glow)
  end
end

--- Give a group tree its glow
---@param tree Frame a UI.CreateGroupTree
function UI.AddGroupTreeLocate(tree)
  UI.AddMethods(tree, LocateMethods)
end
