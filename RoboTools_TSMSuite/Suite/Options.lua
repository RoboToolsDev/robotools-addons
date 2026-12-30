-- The Suite's own settings page, a turned-off module's page, and the Enable row on every module's page

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local S = ns.Suite
local IsOptional, IsOn, SetOn, GetOffMessage = S.IsOptional, S.IsOn, S.SetOn, S.GetOffMessage

local TITLE = Core.Config.TITLE
local TSM_SYNC = "TSM Sync" -- the group with the Preferred settings and the TSM profile pick
local MODULES = "Modules" -- the section of module boxes
local HELP_TOOLTIPS = "Help tooltips" -- the section of the help hovers' switch
local HELP_TOOLTIPS_TIP = "Tips that explain buttons and settings. Prices, gold and group info always show."
-- The tour's line for TSM Sync. Its second half depends on whether there's a pick to make
local TSM_LINE = "RoboTools works from TSM's prices and groups. "
local TSM_PICK = "Pick how its settings go into your TSM when the tour finishes."
local TSM_NO_PICK = "Nothing to pick here right now."
local ENABLE_ROW_WIDTH = 200 -- a module page's Enable row (its checkbox and label)
local UNDER_MODULE_INDENT = Options.CHECKBOX_ROW + 6 -- under the module's name, not its box
local ERROR_LOG_WIDTH = 160 -- Help's Show error log button
local BUG_LINK_TEXT = "Report it on GitHub" -- the gold link in Help
local BUG_LINK_POPUP = "ROBOTOOLS_SUITE_BUG_LINK"
-- Ctrl+C copies the address and closes it
local BUG_LINK_LINE = "Copy the Bug Report URL below. Send your error log with it (/rts errors)."

-- Reset RoboTools Settings. No backup is made, so the ask says it can't be undone
local RESET_BUTTON = "Reset RoboTools Settings"
local RESET_WIDTH = 200
local RESET_POPUP = "ROBOTOOLS_SUITE_RESET"
local CANT_BE_UNDONE = "\n\nThis can't be undone."
local RESET_ASK = "Reset RoboTools Settings?\n\nEvery RoboTools setting goes back to its default: "
  .. "RT Bags, RT Tooltip, RT Mail's lines on every realm, RT Mat Link, the look, help tooltips, which modules are on, "
  .. "and window places and sizes."
  .. "\n\nYour TSM is not touched. Kept: your Equipment marks."
  .. CANT_BE_UNDONE
  .. "%s\n\nYour UI will reload."
-- Any reload without Sync cancels these. RT Group Picker's exit hook only keeps moves into a Do Not Sell group
local WAITING_CANCELLED = "\n\nGroup changes waiting to sync are cancelled, as on any reload "
  .. "(moves into a Do Not Sell group stay). Sync first to keep them."

-- The same for one module, from its own page. A module's spec.resetNote is its own line in the ask
local RESET_MODULE_BUTTON = "Reset %s Settings"
local RESET_MODULE_POPUP = "ROBOTOOLS_SUITE_RESET_MODULE"
local RESET_MODULE_ASK = "Reset %s Settings?\n\nEvery %s setting goes back to its default.%s"
  .. "\n\nYour TSM is not touched."
  .. CANT_BE_UNDONE
  .. "%s\n\nYour UI will reload."
local RESET_MODULE_TIP = "Puts every %s setting back to its default. Your TSM is not touched."
local ALREADY_DEFAULT = "%s is already on its defaults."
local RESET_MODULE_WIDTH = 200 -- the button at its narrowest
-- The button's right end from the row's left: the page's width less the title's inset on both sides
local RESET_MODULE_RIGHT = Options.PAGE_WIDTH - 32

-- Enter in its box still answers yes, and that needs a function to call. There's nothing to do, so it's empty
UI.CreateConfirm(BUG_LINK_POPUP, BUG_LINK_LINE, function() end, {
  copy = true,
  title = "Report a Bug: Link to GitHub",
  module = S,
  context = "closing the bug link",
})

local function GetWaitingNote()
  return S.CountWaitingChanges() > 0 and WAITING_CANCELLED or ""
end

--[[
  Reset one module's settings, or all of them with none, and reload. Says what stopped it. Nothing is shown or hidden
  between the two, since that could block the reload. TSM is never read or written.
]]
local function ResetAndReload(M)
  local isReset, reason = Core.ResetSettings(M)
  if isReset then
    UI.Reload()
  else
    S:Print(reason)
  end
end

UI.CreateConfirm(RESET_POPUP, RESET_ASK, function()
  ResetAndReload()
end, { accept = "Reset", module = S, context = "resetting RoboTools' settings" })

-- The ask is written at the click, for the module that's passed along
UI.CreateConfirm(RESET_MODULE_POPUP, "%s", function(_, M)
  ResetAndReload(M)
end, { accept = "Reset", module = S, context = "resetting a module's settings" })

--- What the pages share with the modules

S.pageSections = {}

--[[
  Add a module's part to the Suite page's TSM Sync group, as a file loads. The first one fills the Preferred settings
  section, and one after it starts its own. build(page, anchor) returns the new anchor.
]]
function S.AddPageSection(M, build)
  table.insert(S.pageSections, { module = M, build = build })
end

--- Add the modules' parts of the TSM Sync group
local function AddModuleSections(page, anchor)
  for _, section in ipairs(S.pageSections) do
    anchor = Core.RunSafely(section.module, "building its part of the Suite page", section.build, page, anchor)
      or anchor
  end
  return anchor
end

--- Check whether a module was turned on or off since login, so it waits for a reload
---@return boolean
function S.NeedsReload()
  for _, M in ipairs(Core.moduleOrder) do
    if IsOptional(M) and IsOn(M) ~= M.enabled then
      return true
    end
  end

  return false
end

--- Show the Reload UI button on every page while a module change waits. The tour hides it, since its Finish reloads
function S.RefreshReloadNeeded()
  Options.SetReloadNeeded(S.NeedsReload())
end

--- Turn a module on or off from its box. It's saved at once, and a running tour's steps follow
local function SwitchModule(M, isOn)
  SetOn(M, isOn)
  S.OnTourModulesChanged()
end

--- Add a module page's Reset button, at the right end of its Enable row
local function AddResetButton(page, row)
  local M = page.M
  local button = Options.CreateSmallButton(page.panel, RESET_MODULE_BUTTON:format(M.title), RESET_MODULE_WIDTH)
  Options.FitButton(button, RESET_MODULE_WIDTH)
  button:SetPoint("RIGHT", row, "LEFT", RESET_MODULE_RIGHT, 0)
  button:SetScript(
    "OnClick",
    Core.Guard(S, "asking before resetting a module's settings", function()
      local canReset, reason = Core.CanResetSettings(M)
      if not canReset then
        return S:Print(reason)
      end

      if Core.AreSettingsAtDefaults(M) then
        return S:Print(ALREADY_DEFAULT:format(M.title))
      end

      local note = M.spec.resetNote and (" " .. M.spec.resetNote) or ""
      UI.ShowConfirm(RESET_MODULE_POPUP, RESET_MODULE_ASK:format(M.title, M.title, note, GetWaitingNote()), nil, M)
    end)
  )
  Options.AddTip(button, nil, RESET_MODULE_TIP:format(M.title), S)
  page.resetModuleButton = button
end

--- Add the Enable box to a module page's row, with its label
local function AddEnableCheck(page, row)
  local M = page.M
  local checkbox = UI.CreateCheckbox(row, nil, M)
  UI.SetDevName(checkbox, "Enable " .. tostring(M.title))
  checkbox:SetPoint("LEFT", row, "LEFT", 0, 0)

  local text = Core.Theme.StyleText(row:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("LEFT", checkbox, "RIGHT", 6, 0)
  text:SetText("Enable")

  checkbox:SetScript(
    "OnClick",
    Core.Guard(S, "turning a module on or off", function(self)
      SwitchModule(M, self:GetChecked() and true or false)
      S.RefreshReloadNeeded()
    end)
  )

  -- The tip is titled Enable or Disable, with the module's one line under it
  Options.AddTip(checkbox, function()
    return Options.BuildToggleTitle(M.title, IsOn(M))
  end, function()
    return Options.GetDescriptionLine(M)
  end, S)

  page.enableCheck = checkbox
  page:AddLoader(function() checkbox:SetChecked(IsOn(M)) end)
end

--- Add the row under a module page's title: its Enable box and its Reset button
function Options.CreateEnableRow(page)
  local M = page.M
  local canReset = M ~= S and not page.options.noReset
  if not (IsOptional(M) or canReset) then
    return
  end

  local row = CreateFrame("Frame", nil, page.panel)
  row:SetSize(ENABLE_ROW_WIDTH, Options.CHECKBOX_ROW)
  page.enableRow = row
  if canReset then
    AddResetButton(page, row)
  end

  if IsOptional(M) then
    AddEnableCheck(page, row)
  end
end

--- The Suite's page. Each part adds its section under `anchor` and returns the next anchor. Help is last, with none

--- Add Look and Feel, the settings our windows share
local function AddLookAndFeel(page, anchor)
  anchor = page:AddHeader(anchor, Options.LOOK_AND_FEEL)

  -- The box shows the saved "hide" turned around
  local minimapRow = page:AddCheckRow(anchor, "Show minimap button", function()
    return not S.db.global.minimap.hide
  end, function(isShown)
    S.SetMinimapHidden(not isShown)
  end, nil, { toggles = "minimap button" }, "global.minimap.hide (shown turned around)")

  local opacityRow = page:AddSliderRow(
    minimapRow,
    "Background Opacity",
    Core.Config.OPACITY_MIN,
    1,
    Core.Config.OPACITY_STEP,
    function() return S.db.global.opacity end,
    function(opacity) S.db.global.opacity = opacity end,
    UI.LayoutPanels,
    "Background Opacity of RT Windows",
    "global.opacity"
  )
  return opacityRow
end

--- Add one setup row under a module's box. Returns the anchor for what comes next
local function AddRowUnderModule(page, row, anchor)
  local holder = CreateFrame("Frame", nil, page.panel)
  holder:SetSize(1, 1)
  holder:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, 0)
  local frame = S.CreateSetupRowFrame(row.key, holder, function()
    page:Reload()
  end)
  if not frame then
    return anchor
  end

  frame:SetPoint("TOPLEFT", holder, "TOPLEFT", UNDER_MODULE_INDENT, -2)
  page:AddLoader(function()
    local isShown = S.IsTourRunning() and IsOn(row.module) and S.IsSetupRowShown(frame)
    if isShown and frame.Refresh then
      frame.Refresh()
    end

    frame:SetShown(isShown and true or false)

    if isShown then
      holder:SetHeight((tonumber(frame:GetHeight()) or 0) + 4)
    else
      holder:SetHeight(1)
    end
  end)

  page.rowsUnderModules = page.rowsUnderModules or {}
  page.rowsUnderModules[row.key] = frame
  return holder
end

--- Add a module's setup rows under its box, for the tour. Each one folds to nothing while it's hidden
local function AddRowsUnderModule(page, M, anchor)
  for _, row in ipairs(S.setupRows) do
    if row.module == M and row.underModule and row.build then
      anchor = AddRowUnderModule(page, row, anchor)
    end
  end

  return anchor
end

--- Add a module's box to Modules. Returns the anchor for what comes next
local function AddModuleCheck(page, M, anchor)
  --- Get what the module has to say right now. Its tip shows this even with help tooltips off
  local function GetNote()
    return M.spec.statusNote and Core.RunSafely(M, "checking its status", M.spec.statusNote) or nil
  end

  local function GetLine()
    local note = GetNote()
    local line = Options.GetDescriptionLine(M)
    return note and (line .. "\n\n" .. Options.GetCode("bad") .. note .. "|r") or line
  end

  -- A part goes off with its module, so the page redraws and its box follows
  return page:AddCheckRow(anchor, M.title, function()
    return IsOn(M)
  end, function(isOn)
    SwitchModule(M, isOn)
  end, function()
    S.RefreshReloadNeeded()
    page:Reload()
  end, {
    toggles = M.title,
    text = GetLine,
    data = function() return GetNote() ~= nil end,
  }, "global.enabled." .. M.name .. " (nothing saved = on)")
end

--- Add Modules, a box for each one. On the tour, a module's own setup rows go under its box
local function AddModuleChecks(page, anchor)
  anchor = page:AddHeader(anchor, MODULES)
  for _, M in ipairs(S.GetModuleList()) do
    if IsOptional(M) then
      anchor = AddModuleCheck(page, M, anchor)
      anchor = AddRowsUnderModule(page, M, anchor)
    end
  end

  return anchor
end

--- Add the switch for help tooltips. UI/Tips.lua says what counts as help
local function AddHelpTooltips(page, anchor)
  anchor = page:AddHeader(anchor, HELP_TOOLTIPS)

  local function ListChoices()
    local entries = {}
    for index, choice in ipairs(UI.HELP_TIP_OFFERS) do
      entries[index] = { text = Core.Keybinds.CHOICES[choice], value = choice }
    end
    return entries
  end

  local row = page:AddDropdownRow(anchor, "Show help tooltips", ListChoices, UI.GetHelpTipChoice, function(choice)
    S.db.global.helpTips = choice
  end, HELP_TOOLTIPS_TIP)
  page.helpTipsDropdown = row.dropdown
  return row
end

--- Add the gold link after the Help line, which opens the bug report address
local function AddBugLink(page, anchor)
  -- In the line's own font, so both sit on one baseline
  local linkText = Core.Theme.StyleText(page.panel:CreateFontString(nil, "ARTWORK"), "text")
  linkText:SetPoint("LEFT", anchor, "RIGHT", 4, 0)
  linkText:SetText(Options.GetCode("key") .. BUG_LINK_TEXT .. "|r")

  -- A page's text can't be selected, so a click opens the address in a window to copy from
  local link = CreateFrame("Button", nil, page.panel)
  link:SetAllPoints(linkText)
  UI.SetDevName(link, BUG_LINK_TEXT)
  link:SetScript(
    "OnClick",
    Core.Guard(S, "showing the bug report address", function()
      UI.ShowConfirm(BUG_LINK_POPUP, nil, nil, "https://" .. Core.Config.BUG_URL)
    end)
  )
  Options.AddTip(link, nil, "Opens the address to copy.", S)
  page.bugLink, page.bugLinkText = link, linkText
end

local function AddResetAllButton(page, anchor)
  local button = Options.CreateSmallButton(page.panel, RESET_BUTTON, RESET_WIDTH)
  button:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  button:SetScript(
    "OnClick",
    Core.Guard(S, "asking before resetting RoboTools' settings", function()
      UI.ShowConfirm(RESET_POPUP, GetWaitingNote())
    end)
  )
  Options.AddTip(button, nil, "Puts every RoboTools setting back to its default. Your TSM is not touched.", S)
  page.resetButton = button
end

--- Count the errors in words: this session's, then the earlier ones still kept
local function BuildErrorCountText()
  local thisSession, earlierErrors = Core.Errors.Split()
  local text
  if #thisSession == 0 then
    text = "No errors this session."
  elseif #thisSession == 1 then
    text = "1 error this session."
  else
    text = #thisSession .. " errors this session."
  end

  if #earlierErrors > 0 then
    text = text
      .. (" %s(%d from the last %d days)|r"):format(Options.GetCode("dim"), #earlierErrors, Core.Errors.KEEP_DAYS)
  end

  return text
end

--- Add Help: the commands, the bug link, the error log and Reset
local function AddHelp(page, anchor)
  anchor = page:AddHeader(anchor, "Help")
  anchor = page:AddText(anchor, "Commands: /rts (or /robotools). Found a bug?")
  -- As wide as its words, so the link sits right after them
  anchor:SetWidth(0)
  AddBugLink(page, anchor)

  local errorsButton = Options.CreateSmallButton(page.panel, "Show error log", ERROR_LOG_WIDTH)
  errorsButton:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  errorsButton:SetScript(
    "OnClick",
    Core.Guard(S, "showing the error log", function() S.OpenErrorLog() end)
  )

  local errorsText = Core.Theme.StyleText(page.panel:CreateFontString(nil, "ARTWORK"), "dim")
  errorsText:SetPoint("LEFT", errorsButton, "RIGHT", 10, 0)
  AddResetAllButton(page, errorsButton)
  page:AddLoader(function() errorsText:SetText(BuildErrorCountText()) end)
end

--- Check whether TSM Sync has a pick to make on the tour. A row under a module's box doesn't count
local function HasSetupPick()
  for _, drawnRow in ipairs(S.setupRowFrames) do
    if not drawnRow.row.underModule and S.IsSetupRowShown(drawnRow.frame) then
      return true
    end
  end

  return false
end

--- Add the Suite's own step in the tour: what it lights, in the page's order
local function AddTourStep()
  S.AddSetupStep(S, { TSM_SYNC, Options.LOOK_AND_FEEL, MODULES }, {
    [TSM_SYNC] = function()
      return TSM_LINE .. (HasSetupPick() and TSM_PICK or TSM_NO_PICK)
    end,
    [Options.LOOK_AND_FEEL] = "The look every RoboTools window shares.",
    [MODULES] = "Each module is one tool. Untick the ones you don't want.",
  })
end

--- Make the Suite's page, top to bottom. The three sections the tour lights stay together
local function CreateSuitePage()
  -- A dev copy's TOC has a longer title, and the list shows it, so you can tell which copy this is
  local tocTitle = Core.GetMeta("Title")
  local name = type(tocTitle) == "string" and tocTitle:find(TITLE, 1, true) == 1 and tocTitle or TITLE

  local page = Options.NewPage(S, { title = name, shortTitle = "Suite" })
  S.page = page
  local anchor =
    page:AddText(page.title, "Settings for the whole suite. Each module has its own page in the sidebar.", nil, -8)

  anchor = S.AddGettingStarted(page, anchor)
  anchor = page:StartGroup(anchor, TSM_SYNC)
  anchor = page:AddHeader(anchor, Core.Config.PREFERRED_SETUP)
  anchor = AddModuleSections(page, anchor)
  anchor = page:EndGroup(anchor)

  anchor = AddLookAndFeel(page, anchor)
  anchor = AddModuleChecks(page, anchor)
  anchor = AddHelpTooltips(page, anchor)
  -- Only in test builds until groups cross too. An account linked in one keeps it in any build, or it couldn't unlink
  if Core.IsTestBuild() or Core.AccountSync.GetSavedLink() then
    anchor = S.AddLinkedAccounts(page, anchor)
  end

  AddHelp(page, anchor)

  page:AddLoader(S.RefreshReloadNeeded)
  page:Register()
  AddTourStep()
end

--- Make the Suite's pages as it starts: its own, then Levers
function S.CreateOptions()
  CreateSuitePage()
  S.CreateLeversPage()
end

--- Make a turned-off module's page: why it's off, and its Enable box to turn it back on
---@param M RoboTools.Module
function S.CreateOffPage(M)
  local page = Options.NewPage(M, { parent = S.page, noReset = true })
  M.offPage = page
  local note = page:AddText(page.title, "", "header", -12)
  page:PlaceEnableRow(note)
  page:AddLoader(function() note:SetText(GetOffMessage(M) or "") end)
  page:Register()
end
