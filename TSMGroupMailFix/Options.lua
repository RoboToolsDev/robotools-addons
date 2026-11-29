-- TSM Group Mail Fix: options page (Options > AddOns), minimap button, first-time setup, /gmf.

local _, ns = ...
local Core, M = ns.Core, ns.MailFix
local TSM, Options = Core.TSM, Core.Options
local KINDS, ADDON_NAME, MAX_ATTACH = M.KINDS, M.ADDON_NAME, M.MAX_ATTACH

local page, minimapIcon

-- ============================================================================
-- Status + minimap button
-- ============================================================================

local function PrintStatus()
  local p = M.db.profile
  M:Print(("Profile \"%s\"  |cff888888(%s, %s)|r"):format(M.db:GetProfileName(), Core.PlayerFullName(),
    Core.RealmFaction()))
  for _, kind in ipairs(KINDS) do
    M:Print(("  %s: %s -> %s"):format(kind.label, M.GetFlag(kind), M.GetAlt(kind) or "not set"))
  end
  M:Print("  Do Not Mail groups: " .. (M.DnmText() ~= "" and M.DnmText() or "none"))
  M:Print("  Skip ungrouped items: " .. (p.skipUngrouped and "on" or "off"))
end

local function SetMinimapHidden(hide)
  M.db.global.minimap.hide = hide
  if minimapIcon then
    if hide then minimapIcon:Hide(ADDON_NAME) else minimapIcon:Show(ADDON_NAME) end
  end
end

local function OpenOptions()
  if page then page:Open() end
end

-- Uses the LibDataBroker/LibDBIcon copies TSM already loads. No button if they're missing.
local function CreateMinimapButton()
  if not LibStub then return end
  local ldb = LibStub("LibDataBroker-1.1", true)
  local dbicon = LibStub("LibDBIcon-1.0", true)
  if not ldb or not dbicon then return end
  local obj = ldb:NewDataObject(ADDON_NAME, {
    type = "launcher",
    text = M.title,
    icon = M.ICON,
    OnClick = function(_, button)
      if button == "RightButton" then PrintStatus() else OpenOptions() end
    end,
    OnTooltipShow = function(tt)
      tt:AddLine(M.title)
      tt:AddLine("Profile: " .. M.db:GetProfileName(), 0.7, 0.7, 0.7)
      tt:AddLine(Core.RealmFaction(), 0.7, 0.7, 0.7)
      tt:AddLine("Left-click: options", 1, 1, 1)
      tt:AddLine("Right-click: status", 1, 1, 1)
    end,
  })
  dbicon:Register(ADDON_NAME, obj, M.db.global.minimap)
  minimapIcon = dbicon
end

-- ============================================================================
-- Options page
-- ============================================================================

local function CheckFlag(fs, flag)
  local ok, err = TSM.IsPriceValid(flag)
  if ok then Options.SetCheckStatus(fs, true, "OK") else Options.SetCheckStatus(fs, false, err or "Not a valid TSM source") end
end

local function CheckGroups(fs)
  local known = {}
  for _, path in ipairs(TSM.GroupPaths()) do
    for _, level in ipairs(TSM.GroupLevels(path)) do known[level] = true end
  end
  local missing = {}
  for _, name in ipairs(M.db.profile.dnmGroups) do
    if not known[name] then missing[#missing + 1] = name end
  end
  if #missing == 0 then
    Options.SetCheckStatus(fs, true, #M.db.profile.dnmGroups > 0 and "OK" or "")
  else
    Options.SetCheckStatus(fs, false, "No TSM group named: " .. table.concat(missing, ", "))
  end
end

local function CreateOptions()
  page = Options.NewPage(M, {
    onChange = function() M.Refresh() end,
    popupPrefix = "TSMGMF",
    profileText = {
      copy = "Copy every setting from \"%s\" into \"%s\"? This replaces its alts and settings.",
      reset = "Reset profile \"%s\" to the defaults? This clears its alts.",
    },
  })
  M.optionsPage = page

  local desc = page:Text(page.title, "Adds a panel next to the mailbox with a Send button per alt. Each click mails up to " ..
    MAX_ATTACH .. " bag items whose TSM flag source returns 1 to that button's alt. Soulbound items are never sent. " ..
    "Type in a box, then click Save at the bottom (or press Enter to save just that box). " ..
    "Esc undoes typing; checkboxes, the slider and profile changes save instantly. " ..
    "At the mailbox, - holds an item back and + sends a held-back one, until you log out or /reload. " ..
    "Do Not Send lists flagged items held back by the rules below.")

  -- First-time setup line, right under the description so a new user sees it first
  local setupBanner = page:Text(desc, "", "GameFontNormal", -10)
  page:Loader(function()
    setupBanner:SetText(M.IsSetUp(M.db.profile) and "" or
      ("First-time setup for %s: enter your AH and DE alts below, then click Save. " ..
      "DNS is already set as a Do Not Mail group."):format(Core.RealmFaction()))
  end)

  -- Alts
  local anchor = page:Header(setupBanner, "Alts")
  for _, kind in ipairs(KINDS) do
    anchor = page:EditRow(anchor, kind.label .. " alt",
      function() return M.db.profile.alts[kind.key] end,
      function(v) M.SetAlt(kind, v) end)
  end

  -- What to skip
  anchor = page:Header(anchor, "Never mail")
  anchor = page:EditRow(anchor, "Do Not Mail group(s)", M.DnmText, M.SetDnm, CheckGroups)
  anchor = page:Note(anchor, "TSM group names, comma-separated. Subgroups count too. Default: DNS.")
  anchor = page:CheckRow(anchor, "Skip ungrouped items (not in any TSM group)",
    function() return M.db.profile.skipUngrouped end,
    function(v) M.db.profile.skipUngrouped = v end)

  -- Flag sources
  anchor = page:Header(anchor, "TSM flag sources")
  for _, kind in ipairs(KINDS) do
    anchor = page:EditRow(anchor, kind.label .. " flag source",
      function() return M.GetFlag(kind) end,
      function(v) M.SetFlag(kind, v) end,
      function(fs) CheckFlag(fs, M.GetFlag(kind)) end)
  end
  anchor = page:Note(anchor, "Any TSM custom source that returns 1 to send. Leave blank to reset to the default.")

  -- General (all profiles)
  anchor = page:Header(anchor, "General (all profiles)")
  anchor = page:CheckRow(anchor, "Hide minimap button",
    function() return M.db.global.minimap.hide end,
    SetMinimapHidden)
  anchor = page:SliderRow(anchor, "Mailbox panel background", 0.2, 1, 0.05,
    function() return M.Panel().opacity end,
    function(v) M.Panel().opacity = v end,
    function() M.Layout() end) -- just the background, no bag rescan

  page:ProfileSection(anchor)
  page:Register()
end

-- First login on a realm + faction with no alts set: open the options panel so the
-- user can fill them in. Waits until out of combat (the settings panel is protected).
local function FirstTimeSetup()
  if M.IsSetUp(M.db.profile) then return end
  if InCombatLockdown() then
    M:RegisterEvent("PLAYER_REGEN_ENABLED", FirstTimeSetup)
    return
  end
  M:UnregisterEvent("PLAYER_REGEN_ENABLED")
  M:Print(("First-time setup for %s: enter your AH and DE alts, then click Save."):format(Core.RealmFaction()))
  OpenOptions()
end

function M:OnEnable()
  CreateOptions()
  CreateMinimapButton()
  C_Timer.After(3, FirstTimeSetup) -- let the login screen settle first
end

-- ============================================================================
-- Slash commands: /gmf or /groupmailfix
-- ============================================================================

local function PrintHelp()
  M:Print("Commands (/gmf or /groupmailfix):")
  M:Print("  /gmf opt | options - open the options panel")
  M:Print("  /gmf status - show the current profile's settings")
  M:Print("  /gmf ah <name> - set the AH alt")
  M:Print("  /gmf de <name> - set the DE alt")
  M:Print("  /gmf dnm <group, group> - set Do Not Mail groups")
  M:Print("  /gmf ungrouped on | off - skip items not in any TSM group")
  M:Print("  /gmf profile <name> - switch this realm + faction to a profile (saves a copy if new)")
  M:Print("  /gmf profiles - list saved profiles")
  M:Print("  /gmf minimap - show or hide the minimap button")
end

M:RegisterSlash("TSMGROUPMAILFIX", { "/gmf", "/groupmailfix" }, function(msg)
  local cmd, rest = strtrim(msg or ""):match("^(%S*)%s*(.-)$")
  cmd = (cmd or ""):lower()

  if cmd == "opt" or cmd == "options" then
    OpenOptions()
  elseif cmd == "status" then
    PrintStatus()
  elseif cmd == "dnm" then
    M.SetDnm(rest)
    M:Print("Do Not Mail groups: " .. (M.DnmText() ~= "" and M.DnmText() or "none"))
  elseif cmd == "ungrouped" and (rest == "on" or rest == "off") then
    M.db.profile.skipUngrouped = rest == "on"
    M:Print("Skip ungrouped items: " .. rest)
  elseif cmd == "profile" and rest ~= "" then
    M.db:UseProfile(rest, not M.db:HasProfile(rest) and M.db.profile or nil)
    M:Print("Now using profile \"" .. rest .. "\".")
  elseif cmd == "profiles" then
    local names, current = M.db:ListProfiles(), M.db:GetProfileName()
    for i, n in ipairs(names) do
      if n == current then names[i] = n .. " (current)" end
    end
    M:Print("Profiles: " .. table.concat(names, ", "))
  elseif cmd == "minimap" then
    SetMinimapHidden(not M.db.global.minimap.hide)
    M:Print("Minimap button " .. (M.db.global.minimap.hide and "hidden." or "shown."))
  else
    local handled = false
    for _, kind in ipairs(KINDS) do
      if cmd == kind.key and rest ~= "" then
        M.SetAlt(kind, rest)
        M:Print(("%s alt set to %s (profile \"%s\")."):format(kind.label, rest, M.db:GetProfileName()))
        handled = true
      end
    end
    if not handled then PrintHelp() return end
  end
  M.Refresh()
  if page and page.outer:IsVisible() then page:Reload() end
end)
