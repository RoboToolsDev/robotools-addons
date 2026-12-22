-- RT Tooltip: the top of its options page. "Visibility Settings": when the block shows, and which key prices the
-- whole stack, each the core's key choice row (Options.KeyChoiceRow: the dropdown, the Custom key line and the
-- same-key note); this file only says which choices each offers and where it saves. Then the title of the
-- "Tooltip Settings" group (Options.lua adds Your lines and Add sources under it), and the hover both lists use for
-- where a source comes from. Every pick saves right away, through the editor's working copy (Options.lua). Back to
-- the defaults is the page's own Reset RT Tooltip Settings button, beside its Enable box (the Suite adds it to every
-- module's page).
-- The tour (/rts setup) lights "Tooltip Settings" as RT Tooltip's step.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTTooltip, ns.Suite
local Options, UI = Core.Options, Core.UI

local FIRST_ROW_GAP = 8 -- the "Visibility Settings" header to its first row
local STACK_ROW_GAP = 6 -- the Show Tooltip row to the Show Stack Prices row
M.SETTINGS_TITLE = "Tooltip Settings"

-- Builds the section's two rows under `anchor` (the "Visibility Settings" header). draftOf() gives the editor's
-- working copy (nil until the page opens), changed() saves it. Returns refresh(): redraws both rows from the
-- working copy, and the last row, for the page to put what comes next under it.
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@param draftOf fun(): table|nil
---@param changed fun()
---@return fun() refresh
---@return Frame lastRow
function M.CreateShowSection(page, anchor, draftOf, changed)
  -- One row for a saved setting (field = "show" or "stackKey")
  local function KeyRow(rowAnchor, gap, field, opts)
    opts.offers, opts.gap = M.KEY_OFFERS, gap
    opts.get = function()
      local draft = draftOf()
      return draft and draft[field] or M.db.global[field]
    end
    opts.set = function(choice)
      local draft = draftOf()
      if draft then draft[field] = choice end
      changed()
    end
    return Options.KeyChoiceRow(page, rowAnchor, opts)
  end

  -- The Show row keeps room under its dropdown for the Custom key line or the same-key note. While neither shows,
  -- the Stack row moves up into that room, so the two dropdowns sit close.
  local infoRoom = Options.KeyRowHeight(false) - Core.Theme.SIZE.button
  local showRow, stackRow
  local function PlaceStackRow()
    if not stackRow then return end
    local hasInfo = showRow.keyButton:IsShown() or showRow.sameKeyNote:IsShown()
    stackRow:ClearAllPoints()
    stackRow:SetPoint("TOPLEFT", showRow, "BOTTOMLEFT", 0, -STACK_ROW_GAP + (hasInfo and 0 or infoRoom))
    page:Relayout()
  end
  showRow = KeyRow(anchor, FIRST_ROW_GAP, "show", { action = M.SHOW_ACTION, usedAs = M.SHOW_LABEL,
    context = "picking when the tooltip shows", label = "Show Tooltip", onRefresh = PlaceStackRow })
  stackRow = KeyRow(showRow, STACK_ROW_GAP, "stackKey", { action = M.STACK_ACTION, usedAs = M.STACK_LABEL,
    context = "picking the stack total key", label = "Show Stack Prices",
    tip = "Gold lines price the whole stack (their label ends in \" x20\") while this key is held. Shift " ..
      "unless you change it. Always: every stack shows its total, and a single item's price is never shown." })
  M.showRow, M.stackRow = showRow, stackRow
  M.PickShow, M.PickStack = showRow.Pick, stackRow.Pick

  return function()
    showRow.Refresh()
    stackRow.Refresh()
  end, stackRow
end

-- The line under Visibility Settings while TSM shows a block that is on the player's lines too: ours is hidden, and
-- where TSM's goes off. Returns it, for the page to put what comes next under it.
local TSM_ON_LINE = "TSM is showing its own Crafting or Disenchant block, so RoboTools' version of it is hidden. "
local TSM_OFF_ANYWHERE, TSM_OFF_IN_TSM, TSM_OFF_ON_TOUR =
  "Turn TSM's off in TSM's tooltip settings, or with Apply on the Suite page.",
  "Turn TSM's off in TSM's tooltip settings.",
  "Setup turns TSM's off when you pick a way to use your TSM groups."
local function BlocksNoteText()
  if not M.IsBlockHidden() then return "" end
  if not M.CanSetupTurnOff() then return TSM_ON_LINE .. TSM_OFF_IN_TSM end
  return TSM_ON_LINE .. (Options.Guide() and TSM_OFF_ON_TOUR or TSM_OFF_ANYWHERE)
end

---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function M.CreateBlocksNote(page, anchor)
  local note = page:Note(anchor, "")
  page:Loader(function() note:Set(BlocksNoteText(), "warn") end)
  M.blocksNote = note
  return note
end

-- A source's hover: "From: <who>" and its line (M.SourceOrigin), and the text in full when the row cuts it (which
-- spells out in place while help tooltips are off). A block of ours that is hidden because TSM shows its own says so
-- instead, help tooltips or not: it's why its name is amber.
-- sourceOf() = the source's key, tsmLabel, whether it's one of your custom sources, and whether TSM doesn't have
-- it (then only a source the table knows says where it's from), read as the hover shows.
local BLOCK_HIDDEN = "TSM is showing its own, so this one is hidden."
function M.AddOriginTip(fontString, sourceOf)
  local function IsHiddenBlock()
    local block = M.BlockOf((sourceOf()))
    return block ~= nil and M.TSMShowsBlock(block) and true or false
  end
  local function Origin()
    local key, tsmLabel, isCustom, missing = sourceOf()
    if not key or (missing and not M.SOURCE_ORIGINS[key]) then return end
    return M.SourceOrigin(key, tsmLabel, isCustom)
  end
  UI.AddTip(fontString, { reveals = fontString, module = M, context = "showing where a source comes from",
    title = function() local from = Origin() return from and ("From: " .. from) end,
    text = function()
      local _, line = Origin()
      return IsHiddenBlock() and BLOCK_HIDDEN or line
    end,
    data = IsHiddenBlock,
    hint = function()
      if fontString.IsTruncated and fontString:IsTruncated() then return fontString:GetText() end
    end })
end

-- Opens the "Tooltip Settings" group under anchor. The page shows every setting, on the tour too. Returns the group's
-- title (the line editor goes under it, the group's first section). The caller closes the group (Page:EndGroup) once
-- the editor is in it.
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@return FontString title
function M.CreateSettingsHead(page, anchor)
  local title = page:Group(anchor, M.SETTINGS_TITLE)
  -- (the tour's RT Tooltip step lights this group; Visibility Settings has none)
  S.AddSetupStep(M, { M.SETTINGS_TITLE },
    { [M.SETTINGS_TITLE] = "The lines RoboTools adds to an item's tooltip. Add, remove or reorder them here." })
  return title
end
