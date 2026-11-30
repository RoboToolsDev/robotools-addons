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
  local vendor = M.GetFlag(M.VENDOR)
  M:Print("  Vendor (kept in bags): " .. (vendor ~= "" and vendor or "off"))
  M:Print("  Do Not Mail groups: " .. (M.DnmText() ~= "" and M.DnmText() or "none"))
  M:Print("  Skip ungrouped items: " .. (p.skipUngrouped and "on" or "off"))
end

S.AddCommand("status", M, "Group Mail Fix: show the current profile's alts, flags and rules", PrintStatus)

-- The profile was switched, copied or reset on the Suite page: redraw the mailbox window and this page
function M:OnProfileChanged()
  M.Refresh()
  if page and page.outer:IsVisible() then page:Reload() end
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
  })
  M.optionsPage = page

  -- Which profile these settings belong to (picked on the Suite page, shared by every module)
  local profileLine = page:Text(page.title, "", "GameFontNormal", -6)
  page:Loader(function()
    profileLine:SetText(("Profile: |cffffffff%s|r  |cff888888(change it on the RoboTools TSM Suite page)|r")
      :format(M.db:GetProfileName()))
  end)

  local desc = page:Text(profileLine,
    "A mailbox window with a tab per alt. Each |cffffd100Send|r mails up to " .. MAX_ATTACH .. " flagged bag items " ..
    "to that alt.\n" ..
    "- |cffffd100-|r holds an item back, |cffffd100+|r sends a held-back one (until /reload).\n" ..
    "- Do Not Send lists what the rules below hold back, and items to vendor. Soulbound items never go.\n" ..
    "|cff999999Type in a box, then Save (or Enter). Checkboxes save right away.|r")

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
  local vendor = M.VENDOR
  anchor = page:EditRow(anchor, "Vendor flag source",
    function() return M.GetFlag(vendor) end,
    function(v) M.SetFlag(vendor, v) end,
    function(fs)
      local flag = M.GetFlag(vendor)
      if flag == "" then
        fs:SetText("Off")
        fs:SetTextColor(0.6, 0.6, 0.6)
      else
        CheckFlag(fs, flag)
      end
    end)
  anchor = page:Note(anchor, "A TSM custom source that returns 1 for items to send. Blank AH / DE = the default; " ..
    "blank Vendor = off. Vendor items stay in your bags even if AH or DE flags them.")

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
