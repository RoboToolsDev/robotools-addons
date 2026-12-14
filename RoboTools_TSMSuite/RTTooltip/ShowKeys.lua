-- RT Tooltip: the top of its options page. "Visibility Settings": when the block shows, and which key prices the
-- whole stack, each the core's key choice row (Options.KeyChoiceRow: the dropdown, the Custom key line and the
-- same-key note); this file only says which choices each offers and where it saves. Then the head of the
-- "Tooltip Settings" group: its Reset button, the "Use RT Default Tooltip Settings" box and the Heading section
-- (Options.lua adds Your lines and Add sources under it). Every pick saves right away, through the editor's working
-- copy (Options.lua).

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Options, UI = Core.Options, Core.UI

local FIRST_ROW_GAP = 8 -- the "Visibility Settings" header to its first row
local STACK_ROW_GAP = 6 -- the Show Tooltip row to the Show Stack Prices row
local RESET_GAP = 8 -- the "Tooltip Settings" title to its Reset button
local RESET_WIDTH = 150
local HEADING_BOX_WIDTH = 200
M.SETTINGS_TITLE = "Tooltip Settings"
M.DEFAULTS_LABEL = "Use RT Default Tooltip Settings"
M.RESET_TIP = "Resets the tooltip lines and order to default."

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

-- The words every swatch on the page shows on hover
function M.TipSwatch(swatch)
  UI.AddTip(swatch, { text = "Select a color. Right-click to reset to default color.", module = M,
    context = "showing a color swatch's tip" })
end

-- A source's hover: "From: <who>" and its line (M.SourceOrigin), and its full name when the row cuts it.
-- sourceOf() = the source's key, tsmLabel, whether it's one of your custom sources, and whether TSM doesn't have
-- it (then only a source the table knows says where it's from), read as the hover shows.
function M.AddOriginTip(fontString, sourceOf)
  local function Origin()
    local key, tsmLabel, isCustom, missing = sourceOf()
    if not key or (missing and not M.SOURCE_ORIGINS[key]) then return end
    return M.SourceOrigin(key, tsmLabel, isCustom)
  end
  UI.AddTip(fontString, { module = M, context = "showing where a source comes from",
    title = function() local from = Origin() return from and ("From: " .. from) end,
    text = function() local _, line = Origin() return line end,
    hint = function()
      if fontString.IsTruncated and fontString:IsTruncated() then return (sourceOf()) end
    end })
end

-- Whether the working copy is RoboTools' defaults: the default lines in their order, heading and heading color
local function OnDefaults(draft)
  return draft ~= nil and (draft.heading == "" or draft.heading == M.HEADING) and draft.headingColor == nil
    and M.SameLines(draft.lines, M.DEFAULT_LINES)
end
M.OnDefaults = OnDefaults

-- The Heading section: the block's heading text and its color. Returns its header, which the line editor sits
-- under.
local function AddHeadingSection(page, anchor, draftOf, changed)
  local panel = page.panel
  local headingLabel = page:Header(anchor, "Heading")
  local headingBox = UI.TextBox(panel, HEADING_BOX_WIDTH, nil, M)
  UI.SetDevName(headingBox, "Tooltip heading")
  headingBox:SetPoint("TOPLEFT", headingLabel, "BOTTOMLEFT", 0, -8)
  headingBox:SetScript("OnTextChanged", Core.Guard(M, "renaming the tooltip heading", function(box, typedByPlayer)
    if not typedByPlayer then return end
    draftOf().heading = strtrim(box:GetText() or "")
    changed()
  end))
  headingBox:SetScript("OnEnterPressed", function(box) box:ClearFocus() end)
  headingBox:SetScript("OnEscapePressed", function(box) box:ClearFocus() end)
  M.headingBox = headingBox
  local headingSwatch = Options.ColorSwatch(panel, M,
    function()
      local draft = draftOf()
      return draft.headingColor or M.DefaultHeadingColor(), draft.headingColor == nil
    end,
    function(color)
      draftOf().headingColor = color
      changed()
    end)
  headingSwatch:SetPoint("LEFT", headingBox, "RIGHT", 10, 0)
  M.TipSwatch(headingSwatch)
  M.headingSwatch = headingSwatch
  return headingLabel
end

-- Opens the "Tooltip Settings" group under anchor: its title, the Reset button under it (askReset() asks first),
-- the "Use RT Default Tooltip Settings" box, then the Heading section. Ticking the box resets too (it asks the
-- same); any edit unticks it, since the box shows whether you're on the defaults. The page shows every setting
-- either way. Returns the Heading header (the line editor goes under it) and refresh(), which redraws the
-- box from the working copy. The caller closes the group (Page:EndGroup) once the editor is in it.
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@param draftOf fun(): table|nil
---@param changed fun()
---@param askReset fun()
---@return FontString headingLabel
---@return fun() refresh
function M.CreateSettingsHead(page, anchor, draftOf, changed, askReset)
  local title = page:Group(anchor, M.SETTINGS_TITLE)
  local resetButton = Options.SmallButton(page.panel, "Reset to defaults", RESET_WIDTH)
  resetButton:SetPoint("TOPLEFT", title, "BOTTOMLEFT", Options.GROUP.indent, -RESET_GAP)
  resetButton:SetScript("OnClick", Core.Guard(M, "resetting the tooltip lines", askReset))
  Options.AddTip(resetButton, nil, M.RESET_TIP, M)
  M.resetButton = resetButton

  local defaultsRow
  local function Refresh()
    if defaultsRow then defaultsRow.check:SetChecked(OnDefaults(draftOf())) end
  end
  defaultsRow = page:CheckRow(resetButton, M.DEFAULTS_LABEL, function() return OnDefaults(draftOf()) end,
    function(on)
      if on then askReset() end
      Refresh() -- (shown as it is until the popup's yes resets it; unticking changes nothing)
    end,
    function() end,
    "On: RoboTools' default lines, order and heading. Ticking it resets yours; any change unticks it.")
  M.defaultsRow = defaultsRow
  return AddHeadingSection(page, defaultsRow, draftOf, changed), Refresh
end
