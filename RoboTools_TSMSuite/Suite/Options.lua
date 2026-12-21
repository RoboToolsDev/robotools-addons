-- The Suite, part of Suite.lua: its settings pages. The Suite's own page (the parent of every module's page), the
-- Profiles page, the page a turned-off module still gets, and the Enable checkbox on every module's own page.
-- Loads right after Suite.lua; S:OnEnable there calls S.CreateOptions.

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local S = ns.Suite
local IsOptional, IsOn, SetOn, OffMessage = S.IsOptional, S.IsOn, S.SetOn, S.OffMessage

local TITLE = Core.Config.TITLE
local TSM_SYNC = "TSM Sync" -- the group that holds the Preferred settings and the TSM profile pick
local MODULES = "Modules" -- the section of module boxes
local HELP_TOOLTIPS = "Help tooltips" -- the section of the one switch for help hovers
local HELP_TOOLTIPS_TIP = "Tips that explain buttons and settings. Prices, gold and group info always show."
-- The tour's line for TSM Sync: its second sentence asks for a pick only while a setup row shows one
local TSM_LINE = "RoboTools works from TSM's prices and groups. "
local TSM_PICK = "Pick how its settings go into your TSM when the tour finishes."
local TSM_NO_PICK = "Nothing to pick here right now."
local ENABLE_ROW_WIDTH = 200 -- a module page's Enable row (its checkbox and label)
local BUG_LINK_TEXT = "Report it on GitHub" -- (Help's gold link: a click opens the address to copy)
local BUG_LINK_POPUP = "ROBOTOOLS_SUITE_BUG_LINK"
-- (centered on the settings window, which it dims; Ctrl+C copies the address and closes it, as do Esc and the X)
local BUG_LINK_LINE = "Copy the Bug Report URL below. Send your error log with it (/rts errors)."
UI.Confirm(BUG_LINK_POPUP, BUG_LINK_LINE, function() end, {
  copy = true, title = "Report a Bug: Link to GitHub", module = S, context = "closing the bug link",
})

-- Reset RoboTools Settings (Core.ResetSettings): asks first; on Accept it backs up first (a "Before
-- reset" backup in Backups, which holds the TSM setup and the RoboTools settings: restoring it is the undo),
-- resets, and only then asks for the reload (RT Setup's Apply shape: nothing shown or hidden before it). No backup
-- made = nothing reset, no reload, a chat line says why. TSM is never written.
local RESET_BUTTON = "Reset RoboTools Settings"
local RESET_POPUP = "ROBOTOOLS_SUITE_RESET"
local RESET_ASK = "Reset RoboTools Settings?\n\nEvery RoboTools setting goes back to its default, in every profile: " ..
  "RT Bags, RT Tooltip, RT Mail's lines, RT Mat Link, the look, help tooltips, which modules are on, and window " ..
  "places and sizes." ..
  "\n\nYour TSM is not touched. Kept: your profile names and Equipment marks." ..
  "%s\n\nYour UI will reload."
-- (the ask's %s, said only when it applies: the reload cancels group changes waiting to sync, as every reload
-- without Sync does, but for moves into a Do Not Sell group: RT Group Picker's exit hook keeps those and writes them)
local WAITING_CANCELLED = "\n\nGroup changes waiting to sync are cancelled, as on any reload " ..
  "(moves into a Do Not Sell group stay). Sync first to keep them."
local function WaitingNote()
  return S.WaitingChanges() > 0 and WAITING_CANCELLED or ""
end
UI.Confirm(RESET_POPUP, RESET_ASK, function()
  local reset, why = Core.ResetSettings()
  if reset then UI.Reload() else S:Print(why) end
end, { accept = "Reset", module = S, context = "resetting RoboTools' settings" })

-- Reset <Module> Settings, on every module's own page beside its Enable box (Core.ResetSettings(M)): the same
-- rules for one module. It asks first (what resets, the module's own line when it has one, spec.resetNote), backs
-- up first (the backup of the reset kind, Core/Engine/Reset.lua), resets that module only, then reloads. A module
-- already on its defaults says so in chat and asks nothing. Not on the Suite's own pages (Reset RoboTools Settings
-- is theirs) or a turned-off module's page (opts.noReset).
local RESET_MODULE_BUTTON = "Reset %s Settings"
local RESET_MODULE_POPUP = "ROBOTOOLS_SUITE_RESET_MODULE"
local RESET_MODULE_ASK = "Reset %s Settings?\n\nEvery %s setting goes back to its default, in every profile.%s" ..
  "\n\nYour TSM is not touched." ..
  "%s\n\nYour UI will reload."
local RESET_MODULE_TIP = "Puts every %s setting back to its default. Your TSM is not touched."
local ALREADY_DEFAULT = "%s is already on its defaults."
local RESET_MODULE_WIDTH = 200 -- the button at its narrowest
-- (its right end, from the Enable row's left: the page's width less the title's inset on both sides)
local RESET_MODULE_RIGHT = Options.PAGE_WIDTH - 32
-- (the popup's text is the whole ask, built per module at the click; its data is the module)
UI.Confirm(RESET_MODULE_POPUP, "%s", function(_, M)
  local reset, why = Core.ResetSettings(M)
  if reset then UI.Reload() else S:Print(why) end
end, { accept = "Reset", module = S, context = "resetting a module's settings" })

-- ============================================================================
-- What the pages share with the modules
-- ============================================================================

-- Sections other modules put on the Suite's page (RT Setup's Preferred settings and its backups). slot = "start"
-- (inside the "TSM Sync" group's RoboTools Preferred TSM Settings section) or "end" (sections of their own right
-- above Help, each starting with page:Header); build(page, anchor) adds them and returns the new anchor. Added at
-- load time, built with the page.
S.pageSections = { start = {}, ["end"] = {} }
function S.AddPageSection(slot, M, build)
  table.insert(S.pageSections[slot], { module = M, build = build })
end

local function AddModuleSections(page, slot, anchor)
  for _, section in ipairs(S.pageSections[slot]) do
    anchor = Core.SafeCall(section.module, "building its part of the Suite page", section.build, page, anchor)
      or anchor
  end
  return anchor
end

-- Whether a module was turned on or off since login: the change waits for a reload (M.enabled is what's running)
---@return boolean
function S.NeedsReload()
  for _, M in ipairs(Core.moduleOrder) do
    if IsOptional(M) and IsOn(M) ~= M.enabled then return true end
  end
  return false
end

-- Shows / hides the Reload UI button on every page, by whether a module on / off change waits for a reload
function S.RefreshReloadNeeded()
  Options.SetReloadNeeded(S.NeedsReload())
end

-- A tick in a module's box: saved at once (it runs after a reload). While the tour runs, its steps follow: a module
-- unticked loses its step, and the tour's Finish does the reload.
local function TickModule(M, on)
  SetOn(M, on)
  S.TourModulesChanged()
end
local ShownOn = IsOn

-- A module page's Reset <Module> Settings button, at the right end of its Enable row (page.resetModuleButton)
local function AddResetButton(page, row)
  local M = page.M
  local button = Options.SmallButton(page.panel, RESET_MODULE_BUTTON:format(M.title), RESET_MODULE_WIDTH)
  Options.FitButton(button, RESET_MODULE_WIDTH) -- (as wide as its text needs: the module's name is in it)
  button:SetPoint("RIGHT", row, "LEFT", RESET_MODULE_RIGHT, 0)
  button:SetScript("OnClick", Core.Guard(S, "asking before resetting a module's settings", function()
    local canReset, whyNot = Core.CanResetSettings(M)
    if not canReset then return S:Print(whyNot) end
    if Core.SettingsAtDefaults(M) then return S:Print(ALREADY_DEFAULT:format(M.title)) end
    local note = M.spec.resetNote and (" " .. M.spec.resetNote) or ""
    UI.ShowConfirm(RESET_MODULE_POPUP, RESET_MODULE_ASK:format(M.title, M.title, note, WaitingNote()), nil, M)
  end))
  Options.AddTip(button, nil, RESET_MODULE_TIP:format(M.title), S)
  page.resetModuleButton = button
end

-- Every module's own page gets a row under its title and description (the page puts page.enableRow just above its
-- first section): an Enable checkbox on the left, the same setting as its box in the Suite page's Modules list (they
-- always match), and Reset <Module> Settings on the right
Options.EnableRow = function(page)
  local M = page.M
  local canReset = M ~= S and not page.opts.noReset
  if not (IsOptional(M) or canReset) then return end
  local row = CreateFrame("Frame", nil, page.panel)
  row:SetSize(ENABLE_ROW_WIDTH, Options.CHECKBOX_ROW)
  page.enableRow = row
  if canReset then AddResetButton(page, row) end
  if not IsOptional(M) then return end
  local checkbox = UI.Checkbox(row, nil, M)
  UI.SetDevName(checkbox, "Enable " .. tostring(M.title))
  checkbox:SetPoint("LEFT", row, "LEFT", 0, 0)
  local text = Core.Theme.Text(row:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("LEFT", checkbox, "RIGHT", 6, 0)
  text:SetText("Enable")
  checkbox:SetScript("OnClick", Core.Guard(S, "turning a module on or off", function(self)
    TickModule(M, self:GetChecked() and true or false)
    S.RefreshReloadNeeded()
  end))
  -- (on the box: "Disable <module>" / "Enable <module>" by its state, the module's one line under it)
  Options.AddTip(checkbox, function() return Options.ToggleTitle(M.title, ShownOn(M)) end,
    function() return Options.ModuleLine(M) end, S)
  page.enableCheck = checkbox
  page:Loader(function() checkbox:SetChecked(ShownOn(M)) end)
end

-- ============================================================================
-- The Suite's page (parent of every module's page), section by section. Each part adds its section under
-- `anchor` and returns the anchor for what comes next (Help is the last one and returns nothing).
-- ============================================================================

-- Getting started (the steps a new player does once) is Suite/GettingStarted.lua's S.AddGettingStarted

-- Look and Feel: the settings every module's windows share. The minimap box shows the saved "hide" turned
-- around (nothing saved changes, so an old choice carries over as it was).
local function AddLookAndFeel(page, anchor)
  anchor = page:Header(anchor, Options.LOOK_AND_FEEL)
  local minimapRow = page:CheckRow(anchor, "Show minimap button",
    function() return not S.db.global.minimap.hide end,
    function(show) S.SetMinimapHidden(not show) end, function() end,
    { toggles = "minimap button" }, "global.minimap.hide (shown turned around)")
  local opacityRow = page:SliderRow(minimapRow, "Background Opacity", Core.Config.OPACITY_MIN, 1,
    Core.Config.OPACITY_STEP,
    function() return S.db.global.opacity end,
    function(opacity) S.db.global.opacity = opacity end,
    UI.RelayoutPanels, "Background Opacity of RT Windows", "global.opacity")
  return opacityRow
end

-- A module's setup rows that sit under its box while the tour runs (S.AddSetupRow's underModule: RT Bags' note
-- about another bag add-on), each shown while the module is ticked and the row has something to say. Each
-- hangs in a holder at the boxes' left edge, folded to nothing while it's hidden, so the next box hangs under it.
-- Returns what the next box hangs under.
local UNDER_MODULE_INDENT = Options.CHECKBOX_ROW + 6 -- (under the module's name, not its box)
local function AddRowsUnder(page, M, anchor)
  for _, row in ipairs(S.setupRows) do
    if row.module == M and row.underModule and row.build then
      local holder = CreateFrame("Frame", nil, page.panel)
      holder:SetSize(1, 1)
      holder:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, 0)
      local frame = S.SetupRowFrame(row.key, holder, function() page:Reload() end)
      if frame then
        frame:SetPoint("TOPLEFT", holder, "TOPLEFT", UNDER_MODULE_INDENT, -2)
        page:Loader(function()
          local shown = S.IsGuided() and IsOn(M) and S.SetupRowShown(frame)
          if shown and frame.Refresh then frame.Refresh() end
          frame:SetShown(shown and true or false)
          holder:SetHeight(shown and (tonumber(frame:GetHeight()) or 0) + 4 or 1)
        end)
        page.rowsUnderModules = page.rowsUnderModules or {}
        page.rowsUnderModules[row.key] = frame
        anchor = holder
      end
    end
  end
  return anchor
end

-- Modules: each one on or off (a change shows the Reload UI button; on the tour, its Finish reloads);
-- what each does is in its tooltip; on the tour, a module's own setup rows under its box (AddRowsUnder)
local function AddModuleChecks(page, anchor)
  anchor = page:Header(anchor, MODULES)
  for _, M in ipairs(S.ModuleList()) do
    if IsOptional(M) then
      -- (its tip: "Disable <module>" / "Enable <module>" on the box, its one line under it, plus anything it has to
      -- say right now: spec.statusNote() -> text or nil. A note stays when help tooltips are off)
      local function Note()
        return M.spec.statusNote and Core.SafeCall(M, "checking its status", M.spec.statusNote) or nil
      end
      local function Line()
        local note = Note()
        local line = Options.ModuleLine(M)
        return note and (line .. "\n\n" .. Options.Code("bad") .. note .. "|r") or line
      end
      -- (a part, RT Group Picker, sits right under its module and goes off with it: the page redraws so its box
      -- follows)
      anchor = page:CheckRow(anchor, M.title, function() return ShownOn(M) end, function(on) TickModule(M, on) end,
        function()
          S.RefreshReloadNeeded()
          page:Reload()
        end, { toggles = M.title, text = Line, data = function() return Note() ~= nil end },
        "global.enabled." .. M.name .. " (nothing saved = on)")
      anchor = AddRowsUnder(page, M, anchor)
    end
  end
  return anchor
end

-- Help tooltips: when the hovers that explain a button or a setting show (UI/Tips.lua says what counts as help)
local function AddHelpTooltips(page, anchor)
  anchor = page:Header(anchor, HELP_TOOLTIPS)
  local row = page:DropdownRow(anchor, "Show help tooltips",
    function()
      local entries = {}
      for index, choice in ipairs(UI.HELP_TIP_OFFERS) do
        entries[index] = { text = Core.Keybinds.CHOICES[choice], value = choice }
      end
      return entries
    end,
    UI.HelpTipChoice,
    function(choice) S.db.global.helpTips = choice end,
    HELP_TOOLTIPS_TIP)
  page.helpTipsDropdown = row.dropdown
  return row
end

-- Help: the commands, where to report a bug (a click opens the address in the copy window: a page's text can't be
-- selected), the error log and how many errors it holds, then Reset RoboTools Settings
local function AddHelp(page, anchor)
  anchor = page:Header(anchor, "Help")
  anchor = page:Text(anchor, "Commands: /rts (or /robotools). Found a bug?")
  anchor:SetWidth(0) -- (as wide as its words, so the link sits right after them)
  -- (the line's own font, in gold, so the two sit on one baseline)
  local linkText = Core.Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "text")
  linkText:SetPoint("LEFT", anchor, "RIGHT", 4, 0)
  linkText:SetText(Options.Code("key") .. BUG_LINK_TEXT .. "|r")
  local link = CreateFrame("Button", nil, page.panel)
  link:SetAllPoints(linkText)
  UI.SetDevName(link, BUG_LINK_TEXT)
  link:SetScript("OnClick", Core.Guard(S, "showing the bug report address", function()
    UI.ShowConfirm(BUG_LINK_POPUP, nil, nil, "https://" .. Core.Config.BUG_URL)
  end))
  Options.AddTip(link, nil, "Opens the address to copy.", S)
  page.bugLink, page.bugLinkText = link, linkText
  local errorsButton = Options.SmallButton(page.panel, "Show error log", 160)
  errorsButton:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  errorsButton:SetScript("OnClick", Core.Guard(S, "showing the error log", function() S.OpenErrorLog() end))
  local errorsText = Core.Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "dim")
  errorsText:SetPoint("LEFT", errorsButton, "RIGHT", 10, 0)
  -- (Reset under the error log)
  local resetButton = Options.SmallButton(page.panel, RESET_BUTTON, 200)
  resetButton:SetPoint("TOPLEFT", errorsButton, "BOTTOMLEFT", 0, -10)
  resetButton:SetScript("OnClick", Core.Guard(S, "asking before resetting RoboTools' settings", function()
    UI.ShowConfirm(RESET_POPUP, WaitingNote())
  end))
  Options.AddTip(resetButton, nil, "Puts every RoboTools setting back to its default. Your TSM is not touched.", S)
  page.resetButton = resetButton
  page:Loader(function()
    local thisSession, earlier = Core.Errors.Split()
    local text = #thisSession == 0 and "No errors this session." or
      (#thisSession == 1 and "1 error this session." or (#thisSession .. " errors this session."))
    if #earlier > 0 then
      text = text .. (" %s(%d from the last %d days)|r"):format(Options.Code("dim"), #earlier, Core.Errors.KEEP_DAYS)
    end
    errorsText:SetText(text)
  end)
end

-- Whether TSM Sync has a pick to make on the tour: a setup row drawn on the page itself (not one under a
-- module's box in Modules) that shows now. With none, the section only says where things stand.
local function HasSetupPick()
  for _, drawn in ipairs(S.setupRowFrames) do
    if not drawn.row.underModule and S.SetupRowShown(drawn.frame) then return true end
  end
  return false
end

-- The page, top to bottom: Getting started (the steps still to do; folded away otherwise), TSM Sync (the Preferred
-- TSM Settings and the TSM profile), Look and Feel, the modules on and off, Help tooltips (after the sections the
-- tour lights, so those stay together), Backups (RT Setup's: used less often than the sync, so it sits low), then
-- Help. The tour (/rts setup) walks it first: TSM Sync (RT Setup shows the setup's TSM box there in place of its
-- controls that write TSM), Look and Feel, Modules; Backups hides meanwhile.
local function CreateSuitePage()
  -- Named by the TOC's title when it adds to ours (a local test build's longer title), so the Options list
  -- shows which copy this is; otherwise the usual name
  local tocTitle = Core.Meta("Title")
  local name = type(tocTitle) == "string" and tocTitle:find(TITLE, 1, true) == 1 and tocTitle or TITLE
  local page = Options.NewPage(S, { title = name, shortTitle = "Suite" })
  S.page = page
  local anchor = page:Text(page.title, "Settings for the whole suite. Each module has its own page in the sidebar.",
    nil, -8)

  anchor = S.AddGettingStarted(page, anchor)

  -- (this group syncs RoboTools' settings into TSM: the Preferred settings and the TSM profile, from RT Setup)
  anchor = page:Group(anchor, TSM_SYNC)
  anchor = page:Header(anchor, Core.Config.PREFERRED_SETUP)
  anchor = AddModuleSections(page, "start", anchor)
  anchor = page:EndGroup(anchor)

  anchor = AddLookAndFeel(page, anchor)
  anchor = AddModuleChecks(page, anchor)
  anchor = AddHelpTooltips(page, anchor)
  anchor = AddModuleSections(page, "end", anchor)
  AddHelp(page, anchor)

  page:Loader(S.RefreshReloadNeeded)
  page:Register()
  -- (the tour's first step lights these, in the page's order; the other sections have no part in it)
  S.AddSetupStep(S, { TSM_SYNC, Options.LOOK_AND_FEEL, MODULES }, {
    [TSM_SYNC] = function() return TSM_LINE .. (HasSetupPick() and TSM_PICK or TSM_NO_PICK) end,
    [Options.LOOK_AND_FEEL] = "The look every RoboTools window shares.",
    [MODULES] = "Each module is one tool. Untick the ones you don't want.",
  })
end

-- Profiles: its own page under the Suite's. One profile for every module: each module's per-realm settings
-- (like RT Mail's alts) follow the profile picked here. The Suite still owns the list.
local function CreateProfilesPage()
  local page = Options.NewPage(S, {
    title = "Profiles",
    parent = S.page,
    noEnable = true,
    popupPrefix = "ROBOTOOLS",
    profileText = {
      copy = "Copy every setting from \"%s\" into \"%s\"? This replaces its settings in every module, "
        .. "like who gets RT Mail's mail.",
      reset = "Reset profile \"%s\" to the defaults? This clears its settings in every module, "
        .. "like who gets RT Mail's mail.",
    },
  })
  S.profilesPage = page
  -- (a new player wondered whether they had to do something here: the line says they don't)
  local intro = page:Text(page.title, "Automatically sets your current Faction - Realm profile. " ..
    "Most users don't need this page.", nil, -8)
  page:ProfileSection(intro)
  page:Register()
end

-- The Suite's pages, made when it starts (S:OnEnable): its own, then Profiles and Levers (Suite/Levers.lua) under it
function S.CreateOptions()
  CreateSuitePage()
  CreateProfilesPage()
  S.CreateLeversPage()
end

-- A turned-off module still gets a child page, saying why it's off, with its Enable box to turn it back on (and no
-- Reset button: that is on the page it gets while it runs)
---@param M RoboTools.Module
function S.CreateOffPage(M)
  local page = Options.NewPage(M, { parent = S.page, noReset = true })
  M.offPage = page
  local note = page:Text(page.title, "", "header", -12)
  page:EnableUnder(note)
  page:Loader(function() note:SetText(OffMessage(M) or "") end)
  page:Register()
end
