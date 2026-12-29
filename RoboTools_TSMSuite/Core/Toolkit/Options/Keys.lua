--[[
  The settings pages: the key choice row, for a setting that holds which key does something (RT Tooltip's Show).
  Under its dropdown: Custom's bound key and a button to Keybindings, or a note that another setting has the same key.
]]

local _, ns = ...
local Core = ns.Core
local Options, Theme = Core.Options, Core.Theme
local Keybinds = Core.Keybinds

local DROPDOWN_WIDTH = 260
local LABEL_HEIGHT, LABEL_GAP = 12, 4 -- the label's line, and its gap to the dropdown
local INFO_GAP = 8 -- the dropdown to the line under it (the Open Keybindings button, or the same-key note)
local INFO_BUTTON_WIDTH = 150
local INFO_TEXT_GAP = 10 -- the button to the bound key beside it

--- Get a row's height. The line under the dropdown takes room only while it shows
local function RowHeight(hasLabel, hasInfo)
  return (hasLabel and LABEL_HEIGHT + LABEL_GAP or 0)
    + Theme.SIZE.button
    + (hasInfo and INFO_GAP + Theme.SIZE.button or 0)
end

--- Make the line under a row's dropdown: the bound key and a button to Keybindings, or the same-key note
local function CreateInfoLine(page, holder)
  local M, opts = page.M, holder.opts
  local keyButton = Options.SmallButton(holder, "Open Keybindings", INFO_BUTTON_WIDTH)
  keyButton:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", 0, 0)
  local keyLine = Theme.Text(holder:CreateFontString(nil, "ARTWORK"), "text")
  keyLine:SetPoint("LEFT", keyButton, "RIGHT", INFO_TEXT_GAP, 0)
  local sameKeyNote = Theme.Text(holder:CreateFontString(nil, "ARTWORK"), "dim")
  sameKeyNote:SetPoint("LEFT", holder, "BOTTOMLEFT", 0, Theme.SIZE.button / 2)
  keyButton:SetScript(
    "OnClick",
    Core.Guard(M, "opening Keybindings", function()
      if Keybinds.Open() then
        -- Ours would cover parts of the game's window
        Options.CloseWindow()
        M:Print(('In Keybindings, find "%s" and bind "%s".'):format(Core.Config.TITLE, Keybinds.RowText(opts.action)))
      else
        M:Print("Keybindings can't open right now (in combat?). Open it again from the game menu in a moment.")
      end
    end)
  )
  Options.AddTip(
    keyButton,
    "Custom key",
    "Opens the game's Keybindings, where you bind the key. Pick one " .. "nothing else uses.",
    M
  )
  holder.keyButton, holder.keyLine, holder.sameKeyNote = keyButton, keyLine, sameKeyNote
end

--- Show the line that goes with the choice now, and size the row to it
local function RefreshInfo(holder)
  local opts = holder.opts
  local choice = opts.get()
  local isCustom = choice == "custom"
  holder.keyButton:SetShown(isCustom)
  holder.keyLine:SetShown(isCustom)
  if isCustom then
    holder.keyLine:SetText(Keybinds.KeyText(opts.action) or "No key bound yet")
  end

  local other = not isCustom and Keybinds.SameKey(choice, opts.usedAs) or nil
  holder.sameKeyNote:SetShown(other ~= nil)
  -- Red, since two settings on one key was easy to miss in grey
  holder.sameKeyNote:SetText(other and (Options.Code("bad") .. "Same key as " .. other .. "|r") or "")
  holder:SetHeight(RowHeight(opts.label ~= nil, isCustom or other ~= nil))
end

--- Redraw every key row on a page, since a pick in one changes the others' notes
local function RefreshAll(page)
  for _, row in ipairs(page.keyRows) do row.Refresh() end
end

--- Show a key bound or cleared in Keybindings at once, with one handler for all of a page's key rows
local function ListenForBindings(page)
  if page.keyRowsListening then
    return
  end

  page.keyRowsListening = true
  page.M:RegisterEvent("UPDATE_BINDINGS", function()
    if page.panel:IsShown() then
      RefreshAll(page)
    end
  end, "showing the bound keys")
end

--[[
  Make a key choice row under anchor. It doesn't load with the page: call its Refresh() from a row's Load
  opts.offers: the choices, in the order shown (keys of Keybinds.CHOICES)
  opts.get(), opts.set(choice): the choice shown now, and what saves a pick
  opts.action: the Bindings.xml action that Custom means
  opts.usedAs: the label this setting gave Keybinds.UseChoice, so its "Same key as" note never names itself
  opts.label, opts.tip: the text above the dropdown, and its hover help
  opts.gap: the space under anchor, 8 unless given
  opts.context: what a pick does, in plain words for an error
  opts.onRefresh(): runs after each redraw
]]
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@param opts table
---@return Frame holder
function Options.KeyChoiceRow(page, anchor, opts)
  local M, panel = page.M, page.panel
  local offered = {}
  for _, choice in ipairs(opts.offers) do offered[choice] = true end

  local holder = CreateFrame("Frame", nil, panel)
  holder.opts = opts
  holder:SetSize(DROPDOWN_WIDTH, RowHeight(opts.label ~= nil, false))
  holder:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -(opts.gap or 8))

  local dropdownTop = 0
  if opts.label then
    local label = Theme.Text(holder:CreateFontString(nil, "ARTWORK"), "text")
    label:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
    label:SetText(opts.label)
    if opts.tip then
      page:TipOver(label, nil, opts.tip)
    end

    dropdownTop = -(LABEL_HEIGHT + LABEL_GAP)
  end

  CreateInfoLine(page, holder)

  page.keyRows = page.keyRows or {}
  local function Pick(choice)
    Core.SafeCall(M, opts.context or "picking a key", function()
      if offered[choice] then
        opts.set(choice)
      end
      RefreshAll(page)
    end)
  end

  local dropdown, refreshDropdown = Options.Dropdown(holder, DROPDOWN_WIDTH, "", function()
    local entries = {}
    for _, choice in ipairs(opts.offers) do
      entries[#entries + 1] = { text = Keybinds.CHOICES[choice], value = choice }
    end
    return entries
  end, function(choice)
    return opts.get() == choice
  end, Pick)

  dropdown:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, dropdownTop)

  function holder.Refresh()
    refreshDropdown()
    RefreshInfo(holder)
    page:Relayout()
    if opts.onRefresh then
      opts.onRefresh()
    end
  end

  holder.dropdown, holder.Pick = dropdown, Pick
  page.keyRows[#page.keyRows + 1] = holder
  ListenForBindings(page)
  return holder
end
