-- RoboToolsCore, front end: options pages, part of Options.lua: the key choice row, one setting that holds "which
-- key does this" (RT Tooltip's Show and Stack total, RT Group Picker's hover key). A label and a dropdown of the
-- choices the setting offers (the names and the check are Core.Keybinds'); under it, Custom shows the bound key and
-- a button that opens Keybindings, and a key another setting also uses shows a "Same key as <label>" note.

local _, ns = ...
local Core = ns.Core
local Options, Theme = Core.Options, Core.Theme
local Keybinds = Core.Keybinds

local DROPDOWN_WIDTH = 260
local LABEL_HEIGHT, LABEL_GAP = 12, 4 -- the label's line, and its gap to the dropdown
local INFO_GAP = 8 -- the dropdown to the line under it (the Open Keybindings button, or the same-key note)
local INFO_BUTTON_WIDTH = 150
local INFO_TEXT_GAP = 10 -- the button to the bound key beside it

--- A row's height: the line under the dropdown has its room only while it shows
local function RowHeight(hasLabel, hasInfo)
  return (hasLabel and LABEL_HEIGHT + LABEL_GAP or 0)
    + Theme.SIZE.button
    + (hasInfo and INFO_GAP + Theme.SIZE.button or 0)
end

-- The line under a row's dropdown: Custom's bound key and the button to Keybindings, or the same-key note.
-- Kept on the row as holder.keyButton, holder.keyLine and holder.sameKeyNote.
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
        Options.CloseWindow() -- (the game's window opens in front of ours, but ours would cover it in places)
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

--- Redraws a row's own line from the choice shown now, and sizes the row to it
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
  -- (red, the settings pages' "a problem" color: two settings on one key was easy to miss in the dim grey)
  holder.sameKeyNote:SetText(other and (Options.Code("bad") .. "Same key as " .. other .. "|r") or "")
  holder:SetHeight(RowHeight(opts.label ~= nil, isCustom or other ~= nil))
end

--- Every key row on a page redraws after any pick, so the notes follow each other
local function RefreshAll(page)
  for _, row in ipairs(page.keyRows) do row.Refresh() end
end

-- A key bound or cleared in Keybindings while the page is open shows at once: one handler for all of a page's
-- key rows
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

-- One key choice row under `anchor`.
-- opts.offers = the choices it offers, in the order shown (keys of Keybinds.CHOICES)
-- opts.get() = the choice shown now; opts.set(choice) saves a pick (a page with a working copy sets that and saves)
-- opts.action = the Bindings.xml action Custom means; opts.usedAs = this setting's label for Keybinds.UseChoice
--   (the other settings' "Same key as" note says it)
-- opts.label = text above the dropdown (nil = none), opts.tip = hover help on it, opts.gap = the space under anchor
--   (a positive number, default 8), opts.context = plain words for an error ("picking the hover key")
-- opts.onRefresh() (optional) runs after each redraw: for text on the page that says the key
-- The row is only as tall as what it shows, so what is anchored under it moves with it, and the page re-fits.
-- Returns the row's frame, for anchoring; holder.Refresh() redraws it from opts.get() (call it when the page loads),
-- holder.dropdown is the dropdown, holder.Pick(choice) is what a pick does, and holder.keyButton, holder.keyLine
-- and holder.sameKeyNote are the line under it. holder.opts = what it was made with.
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
