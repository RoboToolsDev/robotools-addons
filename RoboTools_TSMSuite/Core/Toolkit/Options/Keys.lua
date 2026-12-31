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
local INFO_GAP = 8 -- from the dropdown to the line under it (the Open Keybindings button, or the same-key note)
local INFO_BUTTON_WIDTH = 150
local INFO_TEXT_GAP = 10 -- from the button to the bound key beside it

--- Get a row's height. The line under the dropdown takes room only while it shows
local function GetRowHeight(hasLabel, hasInfo)
  return (hasLabel and LABEL_HEIGHT + LABEL_GAP or 0)
    + Theme.SIZE.button
    + (hasInfo and INFO_GAP + Theme.SIZE.button or 0)
end

--- Open the game's Keybindings and say in chat which row to bind
local function OpenKeybindings(M, action)
  if not Keybinds.Open() then
    M:Print("Keybindings can't open right now (in combat?). Open it again from the game menu in a moment.")
    return
  end

  -- Ours would cover parts of the game's window
  Options.CloseWindow()
  M:Print(('In Keybindings, find "%s" and bind "%s".'):format(Core.Config.TITLE, Keybinds.GetRowText(action)))
end

--- Make the line under a row's dropdown: the bound key and a button to Keybindings, or the same-key note
local function CreateInfoLine(page, holder)
  local M, options = page.M, holder.options
  local keyButton = Options.CreateSmallButton(holder, "Open Keybindings", INFO_BUTTON_WIDTH)
  keyButton:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", 0, 0)

  local keyLine = Theme.StyleText(holder:CreateFontString(nil, "ARTWORK"), "text")
  keyLine:SetPoint("LEFT", keyButton, "RIGHT", INFO_TEXT_GAP, 0)

  local sameKeyNote = Theme.StyleText(holder:CreateFontString(nil, "ARTWORK"), "dim")
  sameKeyNote:SetPoint("LEFT", holder, "BOTTOMLEFT", 0, Theme.SIZE.button / 2)

  keyButton:SetScript(
    "OnClick",
    Core.Guard(M, "opening Keybindings", function()
      OpenKeybindings(M, options.action)
    end)
  )

  Options.AddTip(
    keyButton,
    "Custom key",
    "Opens the game's Keybindings, where you bind the key. Pick one nothing else uses.",
    M
  )

  holder.keyButton, holder.keyLine, holder.sameKeyNote = keyButton, keyLine, sameKeyNote
end

--- Show the line that goes with the choice now, and size the row to it
local function RefreshInfo(holder)
  local options = holder.options
  local choice = options.get()
  local isCustom = choice == "custom"
  holder.keyButton:SetShown(isCustom)
  holder.keyLine:SetShown(isCustom)
  if isCustom then
    holder.keyLine:SetText(Keybinds.FindKeyText(options.action) or "No key bound yet")
  end

  local otherSetting
  if not isCustom then
    otherSetting = Keybinds.FindSameKey(choice, options.usedAs)
  end
  holder.sameKeyNote:SetShown(otherSetting ~= nil)

  -- Red, since two settings on one key was easy to miss in grey
  local note = ""
  if otherSetting then
    note = Options.GetCode("bad") .. "Same key as " .. otherSetting .. "|r"
  end
  holder.sameKeyNote:SetText(note)
  holder:SetHeight(GetRowHeight(options.label ~= nil, isCustom or otherSetting ~= nil))
end

--- Redraw every key row on a page, since a pick in one changes the others' notes
local function RefreshKeyRows(page)
  for _, row in ipairs(page.keyRows) do row.Refresh() end
end

--- Show a key bound or cleared in Keybindings at once, with one handler for all of a page's key rows
local function ListenForBindings(page)
  if page.isListeningForBindings then
    return
  end

  page.isListeningForBindings = true
  page.M:RegisterEvent("UPDATE_BINDINGS", function()
    if page.panel:IsShown() then
      RefreshKeyRows(page)
    end
  end, "showing the bound keys")
end

--- Add the text above a row's dropdown. Returns how far down the dropdown then starts
local function AddRowLabel(page, holder)
  local options = holder.options
  if not options.label then
    return 0
  end

  local label = Theme.StyleText(holder:CreateFontString(nil, "ARTWORK"), "text")
  label:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
  label:SetText(options.label)
  if options.tip then
    page:AddTextTip(label, nil, options.tip)
  end

  return -(LABEL_HEIGHT + LABEL_GAP)
end

--- Make holder.dropdown, of the choices the setting offers, and holder.Pick. Returns the dropdown's refresh
local function CreateChoiceDropdown(page, holder)
  local options = holder.options
  local offeredChoices = {}
  for _, choice in ipairs(options.offers) do offeredChoices[choice] = true end

  local function Pick(choice)
    Core.RunSafely(page.M, options.context or "picking a key", function()
      if offeredChoices[choice] then
        options.set(choice)
      end
      RefreshKeyRows(page)
    end)
  end

  local function GetEntries()
    local entries = {}
    for _, choice in ipairs(options.offers) do
      entries[#entries + 1] = { text = Keybinds.CHOICES[choice], value = choice }
    end
    return entries
  end

  local function IsChosen(choice) return options.get() == choice end

  local dropdown, refreshDropdown = Options.CreateDropdown(holder, DROPDOWN_WIDTH, "", GetEntries, IsChosen, Pick)
  holder.dropdown, holder.Pick = dropdown, Pick
  return refreshDropdown
end

--[[
  Make a key choice row under anchor. It doesn't load with the page: call its Refresh() from a row's Load
  options.offers: the choices, in the order shown (keys of Keybinds.CHOICES)
  options.get(), options.set(choice): the choice shown now, and what saves a pick
  options.action: the Bindings.xml action that Custom means
  options.usedAs: the label this setting gave Keybinds.UseChoice, so its "Same key as" note never names itself
  options.label, options.tip: the text above the dropdown, and its hover help
  options.gap: the space under anchor, 8 unless given
  options.context: what a pick does, in plain words for an error
  options.onRefresh(): runs after each redraw
]]
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@param options table
---@return Frame holder
function Options.CreateKeyChoiceRow(page, anchor, options)
  local holder = CreateFrame("Frame", nil, page.panel)
  holder.options = options
  holder:SetSize(DROPDOWN_WIDTH, GetRowHeight(options.label ~= nil, false))
  holder:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -(options.gap or 8))

  local dropdownTop = AddRowLabel(page, holder)
  CreateInfoLine(page, holder)

  page.keyRows = page.keyRows or {}
  local refreshDropdown = CreateChoiceDropdown(page, holder)
  holder.dropdown:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, dropdownTop)

  function holder.Refresh()
    refreshDropdown()
    RefreshInfo(holder)
    page:LayoutAgain()
    if options.onRefresh then
      options.onRefresh()
    end
  end

  page.keyRows[#page.keyRows + 1] = holder
  ListenForBindings(page)
  return holder
end
