-- The Suite, part of Suite.lua: its settings pages. The Suite's own page (the parent of every module's page), the
-- Profiles page, the page a turned-off module still gets, and the Enable checkbox on every module's own page.
-- Loads right after Suite.lua; S:OnEnable there calls S.CreateOptions.

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local S = ns.Suite
local IsOptional, IsOn, SetOn, OffMessage = S.IsOptional, S.IsOn, S.SetOn, S.OffMessage

local TITLE = Core.Config.TITLE
local ENABLE_ROW_WIDTH = 200 -- a module page's Enable row (its checkbox and label)

-- ============================================================================
-- What the pages share with the modules
-- ============================================================================

-- Sections other modules put on the Suite's page (RT Setup's Preferred settings, Share, Backups).
-- Both slots sit in the "Your TSM setup" group: slot = "start" (inside its RoboTools Preferred TSM Settings
-- section) or "main" (sections of their own after it, each starting with page:Header);
-- build(page, anchor) adds them and returns the new anchor. Added at load time, built with the page.
S.pageSections = { start = {}, main = {} }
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

-- Every module's own page gets an Enable checkbox on the left, under its title and description (the page
-- puts page.enableRow just above its first section): the same setting as its box in the Suite page's
-- Modules list (they always match)
Options.EnableRow = function(page)
  local M = page.M
  if not IsOptional(M) then return end
  local row = CreateFrame("Frame", nil, page.panel)
  row:SetSize(ENABLE_ROW_WIDTH, Options.CHECKBOX_ROW)
  local checkbox = UI.Checkbox(row, nil, M)
  UI.SetDevName(checkbox, "Enable " .. tostring(M.title))
  checkbox:SetPoint("LEFT", row, "LEFT", 0, 0)
  local text = Core.Theme.Text(row:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("LEFT", checkbox, "RIGHT", 6, 0)
  text:SetText("Enable")
  page.enableRow = row
  checkbox:SetScript("OnClick", Core.Guard(S, "turning a module on or off", function(self)
    SetOn(M, self:GetChecked() and true or false)
    S.RefreshReloadNeeded()
  end))
  Options.AddTip(checkbox, "Enable " .. M.title, "Turns this module on or off.\nTakes effect after a reload.", S)
  page.enableCheck = checkbox
  page:Loader(function() checkbox:SetChecked(IsOn(M)) end)
end

-- ============================================================================
-- The Suite's page (parent of every module's page), section by section. Each part adds its section under
-- `anchor` and returns the anchor for what comes next (Help is the last one and returns nothing).
-- ============================================================================

-- Getting started: one row per module setup step (modules that are on), a button and Done / To do; a step still
-- to do glows. page.setupRows = the rows.
local function AddGettingStarted(page, anchor)
  anchor = page:Header(anchor, "Getting started")
  local stepRows = {}
  for _, step in ipairs(S.setupSteps) do
    -- (the Suite page is built before the other modules start, so ask the on / off setting itself)
    if IsOn(step.module) then
      local button = Options.SmallButton(page.panel, step.label, 300)
      button:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
      button:SetScript("OnClick", Core.Guard(step.module, "opening a setup step", function() step.open() end))
      local mark = Core.Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "text") -- "Done" / "To do"
      mark:SetPoint("LEFT", button, "RIGHT", 8, 0)
      stepRows[#stepRows + 1] = { step = step, button = button, mark = mark }
      anchor = button
    end
  end
  page.setupRows = stepRows
  page:Loader(function()
    for _, stepRow in ipairs(stepRows) do
      local step = stepRow.step
      local done = Core.SafeCall(step.module, "checking a setup step", step.isDone)
      stepRow.mark:SetText(done and (Options.Code("good") .. "Done|r") or (Options.Code("dim") .. "To do|r"))
      Options.Glow(stepRow.button, not done)
    end
  end)
  return anchor
end

-- Look: the settings every module's windows share
local function AddLook(page, anchor)
  anchor = page:Header(anchor, "Look (all modules)")
  anchor = page:SliderRow(anchor, "Window background", 0.2, 1, 0.05,
    function() return S.db.global.opacity end,
    function(opacity) S.db.global.opacity = opacity end,
    UI.RelayoutPanels, "How see-through your bags, the mailbox and crafting windows are.", "global.opacity")
  return page:CheckRow(anchor, "Hide minimap button",
    function() return S.db.global.minimap.hide end,
    S.SetMinimapHidden, function() end, "/rts opt still opens these settings.", "global.minimap.hide")
end

-- Modules: each one on or off (a change shows the Reload UI button); what each does is in its tooltip
local function AddModuleChecks(page, anchor)
  anchor = page:Header(anchor, "Modules")
  for _, M in ipairs(S.ModuleList()) do
    if IsOptional(M) then
      -- (its tip: what it does, plus anything it has to say right now: spec.statusNote() -> text or nil)
      local function Tip()
        local note = M.spec.statusNote and Core.SafeCall(M, "checking its status", M.spec.statusNote)
        local description = tostring(M.spec.description or "")
        return note and (description .. "\n\n" .. Options.Code("bad") .. note .. "|r") or description
      end
      -- (a part, RT Group Picker, sits right under its module and goes off with it: the page redraws so its box
      -- follows)
      anchor = page:CheckRow(anchor, M.title, function() return IsOn(M) end, function(on) SetOn(M, on) end,
        function()
          S.RefreshReloadNeeded()
          page:Reload()
        end, Tip, "global.enabled." .. M.name .. " (nothing saved = on)")
    end
  end
  return anchor
end

-- Help: the commands, where to report a bug, the error log and how many errors it holds
local function AddHelp(page, anchor)
  anchor = page:Header(anchor, "Help")
  anchor = page:Text(anchor, "Commands: /rts (or /robotools). Found a bug? Report it at " ..
    Core.Config.BUG_URL .. " with the error log below.")
  local errorsButton = Options.SmallButton(page.panel, "Show error log", 160)
  errorsButton:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  errorsButton:SetScript("OnClick", Core.Guard(S, "showing the error log", function() S.OpenErrorLog() end))
  local errorsText = Core.Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "dim")
  errorsText:SetPoint("LEFT", errorsButton, "RIGHT", 10, 0)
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

-- The page, top to bottom, is the order a new player goes in: the Preferred TSM Settings, then the setup steps
-- (Banker and Disenchanter), then Look, then the rest of your TSM setup (profile, share and backups), then the
-- modules on and off, then Help.
local function CreateSuitePage()
  -- Named by the TOC's title when it adds to ours (a local test build's longer title), so the Options list
  -- shows which copy this is; otherwise the usual name
  local tocTitle = Core.Meta("Title")
  local name = type(tocTitle) == "string" and tocTitle:find(TITLE, 1, true) == 1 and tocTitle or TITLE
  local page = Options.NewPage(S, { title = name, shortTitle = "Suite" })
  S.page = page
  local anchor = page:Text(page.title, "Tools for TradeSkillMaster. Each module has its own page under this one.",
    nil, -8)

  anchor = page:Group(anchor, "Your TSM setup")
  anchor = page:Header(anchor, "RoboTools Preferred TSM Settings")
  anchor = AddModuleSections(page, "start", anchor)
  anchor = page:EndGroup(anchor)

  anchor = page:Group(anchor, TITLE)
  anchor = AddGettingStarted(page, anchor)
  anchor = AddLook(page, anchor)
  anchor = page:EndGroup(anchor)

  -- (everything in this group changes TSM itself: the TSM profile, share and backups, from RT Setup)
  anchor = page:Group(anchor, "Your TSM profile and backups")
  anchor = AddModuleSections(page, "main", anchor)
  anchor = page:EndGroup(anchor)

  anchor = AddModuleChecks(page, anchor)
  AddHelp(page, anchor)

  page:Loader(S.RefreshReloadNeeded)
  page:Register()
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
        .. "like RT Mail's Banker and Disenchanter.",
      reset = "Reset profile \"%s\" to the defaults? This clears its settings in every module, "
        .. "like RT Mail's Banker and Disenchanter.",
    },
  })
  S.profilesPage = page
  -- (a new player wondered whether they had to do something here: the first line says they don't)
  local intro = page:Text(page.title, "Most players never need this page. Every realm and faction gets its own " ..
    "profile on its own, and your characters there share it.", nil, -8)
  page:ProfileSection(intro, "A profile holds the settings that differ by realm, like RT Mail's Banker and " ..
    "Disenchanter.")
  page:Register()
end

-- The Suite's two pages, made when it starts (S:OnEnable): its own, then Profiles under it
function S.CreateOptions()
  CreateSuitePage()
  CreateProfilesPage()
end

-- A turned-off module still gets a child page, saying why it's off, with its Enable box to turn it back on
---@param M RoboTools.Module
function S.CreateOffPage(M)
  local page = Options.NewPage(M, { parent = S.page })
  M.offPage = page
  local note = page:Text(page.title, "", "header", -12)
  page:EnableUnder(note)
  page:Loader(function() note:SetText(OffMessage(M) or "") end)
  page:Register()
end
