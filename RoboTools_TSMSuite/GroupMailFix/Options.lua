-- Group Mail Fix: options page (a child of the Suite's page), first-time setup, /robotools status.

local _, ns = ...
local Core, M, S = ns.Core, ns.MailFix, ns.Suite
local TSM, Options = Core.TSM, Core.Options
local KINDS, MAX_ATTACH = M.KINDS, M.MAX_ATTACH

local page

-- ============================================================================
-- Status (/robotools status, minimap right-click)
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

S.AddCommand("status", M, "Group Mail Fix: show the current profile's alts, flags and rules", PrintStatus)

-- Minimap tooltip line
S.statusLine = function()
  if M.enabled then return "Group Mail Fix profile: " .. M.db:GetProfileName() end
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
    parent = S.page,
    onChange = function() M.Refresh() end,
    popupPrefix = "ROBOTOOLS_MAILFIX",
    profileText = {
      copy = "Copy every setting from \"%s\" into \"%s\"? This replaces its alts and settings.",
      reset = "Reset profile \"%s\" to the defaults? This clears its alts.",
    },
  })
  M.optionsPage = page

  local desc = page:Text(page.title, "Adds a window next to the mailbox with a tab per alt. Each Send click mails up to " ..
    MAX_ATTACH .. " bag items whose TSM flag source returns 1 to that tab's alt. Soulbound items are never sent. " ..
    "Type in a box, then click Save at the bottom (or press Enter to save just that box). " ..
    "Esc undoes typing; checkboxes and profile changes save instantly. " ..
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
  anchor = page:Note(anchor, "Any TSM custom source that returns 1 to send. Leave blank to reset to the default. " ..
    "The panel background and minimap button are on the RoboTools TSM Suite page.")

  page:ProfileSection(anchor)
  page:Register()
end

-- First login on a realm + faction with no alts set: open this page so the user can fill them in.
-- Waits until out of combat (the settings panel is protected).
local function FirstTimeSetup()
  if M.IsSetUp(M.db.profile) then return end
  if InCombatLockdown() then
    M:RegisterEvent("PLAYER_REGEN_ENABLED", FirstTimeSetup, "opening first-time setup after combat")
    return
  end
  M:UnregisterEvent("PLAYER_REGEN_ENABLED")
  M:Print(("First-time setup for %s: enter your AH and DE alts, then click Save."):format(Core.RealmFaction()))
  page:Open()
end

function M:OnEnable()
  CreateOptions()
  M.EnablePanel()
  C_Timer.After(3, Core.Guard(M, "opening first-time setup", FirstTimeSetup)) -- let the login screen settle first
end
