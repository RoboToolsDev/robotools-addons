-- Group Mail Fix: options page (a child of the Suite's page), first-time setup, /robotools status.

local _, ns = ...
local Core, M, S = ns.Core, ns.MailFix, ns.Suite
local Options = Core.Options
local KINDS, MAX_ATTACH = M.KINDS, M.MAX_ATTACH

local page

-- ============================================================================
-- Status (/robotools status, minimap right-click)
-- ============================================================================

-- "rtdisenchant" or "rtdisenchant (missing)", for chat
local function FlagText(kind)
  local flag = M.GetFlag(kind)
  if M.CheckFlag(flag) then return flag end
  return ("%s %s(missing)|r"):format(flag, Core.Config.CHAT.error)
end

local function PrintStatus()
  M:Print(("Profile \"%s\"  %s(%s, %s)|r"):format(M.db:GetProfileName(), Core.Config.CHAT.dim,
    Core.PlayerFullName(), Core.RealmFaction()))
  for _, kind in ipairs(KINDS) do
    M:Print(("  %s (%s): %s -> %s"):format(kind.role, kind.label, FlagText(kind), M.GetAlt(kind) or "not set"))
  end
  M:Print("  Vendor (kept in bags): " .. (M.VendorHold() and FlagText(M.VENDOR) or "off"))
  M:Print("  Do Not Mail groups: " .. (M.DoNotMailText() ~= "" and M.DoNotMailText() or "none"))
  M:Print("  Skip ungrouped items: " .. (M.db.profile.skipUngrouped and "on" or "off"))
end

S.AddCommand("status", M, "Group Mail Fix: show who gets your mail (Banker, Disenchanter), flags and rules",
  PrintStatus)
S.SetMinimapAction(M, "Group Mail Fix status", PrintStatus)

-- Getting started step on the Suite page: done once this realm + faction's profile has an alt, or the player
-- said nobody gets their mail (skipped the step below)
S.AddSetupStep(M, "Set your Banker and Disenchanter", function() return M.IsSetUp(M.db.profile) or M.SaidNoAlts() end,
  function() if page then page:Open() end end, 2)

-- First-run setup, step 2: who gets the mail. The button opens this page, the one page that shows its
-- settings during this step; the step is done once a Banker or Disenchanter is set. Skip means nobody: no
-- Banker or Disenchanter is asked for after that (M.SaidNoAlts).
S.AddSetupGateStep(M, {
  key = M.SETUP_STEP, order = 2,
  title = "Who gets your mail?",
  yes = "Open Group Mail Fix settings", no = "Skip",
  isOpen = function() return not M.IsSetUp(M.db.profile) end,
  text = function()
    return "Group Mail Fix mails your flagged items in one click: auction items to your Banker, gear to " ..
      "disenchant to your Disenchanter.\n\nSet them on Group Mail Fix's page: pick one of your characters or " ..
      "type a name. Any character works, even your main.\n\nNo bank alt? Skip: nothing asks again, and the " ..
      "mailbox only shows a tab for someone you set later."
  end,
  onYes = function() if page then page:Open() end end,
  page = function() return page end,
})

-- Opens this page (the mailbox window's gear, and its "Set a Banker" button while none is set)
function M.OpenOptions()
  if page then page:Open() end
end

-- The profile was switched, copied or reset on the Suite page: redraw the mailbox window and this page
function M:OnProfileChanged()
  M.Refresh()
  if page and page.outer:IsVisible() then page:Reload() end
end

-- ============================================================================
-- Options page
-- ============================================================================

-- A flag's line: its source name, then Found, or a red Missing that says how to get it (Off for Vendor when
-- its hold is turned off)
local function ShowFlag(kind, value, status)
  value:SetText(M.FlagName(kind))
  if kind == M.VENDOR and not M.VendorHold() then
    value:SetTextColor(Options.RGB("dim"))
    status:SetText("Off")
    status:SetTextColor(Options.RGB("dim"))
    return
  end
  value:SetTextColor(Options.RGB("value"))
  if M.CheckFlag(M.GetFlag(kind)) then
    Options.SetCheckStatus(status, true, "Found")
  else
    Options.SetCheckStatus(status, false, "Missing: run Quick Setup or add it in TSM")
  end
end

-- Hover help for a flag's line: what it's for ("mail to your AH alt"), plus TSM's own reason when it's missing
local function FlagTip(kind, purpose)
  return function()
    local flag = M.GetFlag(kind)
    local found, err = M.CheckFlag(flag)
    local tip = ("A TSM custom source that gives 1 for items to %s. Found in your TSM custom sources on its own, " ..
      "nothing to set up."):format(purpose)
    if flag ~= "" and not found then
      tip = tip .. ("\n\nMissing: %s. Quick Setup on the RoboTools TSM Suite page adds it, or make a custom " ..
        "source named %s in TSM."):format(err, flag)
    end
    return tip
  end
end

-- Next to an alt's box: red when it isn't one of your characters (a typo, or someone else), else nothing
local function CheckAlt(status, kind)
  local alt = M.GetAlt(kind)
  if alt and M.IsOwnCharacter(alt) == false then
    Options.SetCheckStatus(status, false, "Not one of your characters")
  else
    Options.SetCheckStatus(status, true, "")
  end
end

-- Next to the Do Not Mail box: OK, or red with the names TSM has no group for
local function CheckGroups(status)
  local missing = M.MissingDoNotMailGroups()
  if #missing == 0 then
    Options.SetCheckStatus(status, true, #M.db.profile.dnmGroups > 0 and "OK" or "")
  else
    Options.SetCheckStatus(status, false, "No TSM group named: " .. table.concat(missing, ", "))
  end
end

-- From M:OnEnable (Settings.lua)
function M.CreateOptions()
  page = Options.NewPage(M, {
    parent = S.page,
    onChange = function() M.Refresh() end,
  })
  M.optionsPage = page

  -- Which profile these settings belong to (picked on the Profiles page, shared by every module)
  local profileLine = page:Text(page.title, "", "GameFontNormal", -8)
  page:Loader(function()
    profileLine:SetText(("Profile: %s%s|r"):format(Options.Code("value"), M.db:GetProfileName()))
  end)
  page:TipOver(profileLine, "Profile", "These settings belong to this realm and faction's profile. Change it " ..
    "on the Profiles page.")

  local description = page:Text(profileLine, "A mailbox window with a tab for your Banker and one for your " ..
    "Disenchanter. Each Send mails up to " .. MAX_ATTACH .. " flagged bag items.")
  page:TipOver(description, "Group Mail Fix", "-: hold an item back. +: send a held-back one (until a reload).\n" ..
    "Do Not Send lists what the rules below hold back, plus items to vendor.\nSoulbound items never go.")

  -- First-time setup line, right under the description so a new user sees it first
  local setupBanner = page:Text(description, "", "GameFontNormal", -8)
  page:Loader(function()
    setupBanner:SetText((M.IsSetUp(M.db.profile) or M.SaidNoAlts()) and "" or
      ("Set your Banker and Disenchanter for %s below."):format(Core.RealmFaction()))
  end)

  -- Who gets the mail (saved under alts: the saved name stays)
  local anchor = page:Header(setupBanner, "Who gets the mail")
  for _, kind in ipairs(KINDS) do
    anchor = page:EditRow(anchor, kind.role,
      function() return M.db.profile.alts[kind.key] end,
      function(name) M.SetAlt(kind, name) end,
      function(status) CheckAlt(status, kind) end,
      ("The character who %s and gets your %s mail.\nAny character works: your main, an alt or another " ..
        "player. Pick one of yours from the arrow, or type a name."):format(kind.job, kind.label),
      M.OwnCharacters)
  end
  anchor = page:CheckRow(anchor, "Ask before mailing a character that isn't yours",
    function() return not M.db.global.trustAllRecipients end,
    function(ask) M.db.global.trustAllRecipients = (not ask) and true or nil end, nil,
    "Asks before a Send to someone who isn't one of your characters.\n" ..
    "Yours = the ones TSM knows on this account and accounts linked with its Account Syncing. A new alt counts " ..
    "once you've logged it in.")

  -- What to skip
  anchor = page:Header(anchor, "Never mail")
  anchor = page:EditRow(anchor, "Do Not Mail group(s)", M.DoNotMailText, M.SetDoNotMail, CheckGroups,
    "TSM group names, comma-separated. Subgroups count too. Default: DNS.")
  anchor = page:CheckRow(anchor, "Skip ungrouped items (not in any TSM group)",
    function() return M.db.profile.skipUngrouped end,
    function(skip) M.db.profile.skipUngrouped = skip end, nil,
    "On: items in no TSM group stay in your bags (Do Not Send > Ungrouped).\nOff: they mail like grouped ones.")

  -- The TSM flags, found on their own (Quick Setup adds them for a new player)
  anchor = page:Header(anchor, "TSM flags")
  for _, kind in ipairs(KINDS) do
    anchor = page:InfoRow(anchor, kind.label .. " flag", function(value, status) ShowFlag(kind, value, status) end,
      FlagTip(kind, "mail to your " .. kind.role))
  end
  local vendor = M.VENDOR
  anchor = page:InfoRow(anchor, "Vendor flag", function(value, status) ShowFlag(vendor, value, status) end,
    FlagTip(vendor, "vendor"))
  anchor = page:CheckRow(anchor, "Keep items to vendor in your bags", M.VendorHold,
    function(on)
      M.SetVendorHold(on)
      page:Reload() -- the Vendor flag line shows Off / Found
    end, nil,
    "On: items your vendor flag marks stay in your bags (Do Not Send > Vendor), even when the AH or DE flag " ..
    "marks them too.\nOff: they mail like anything else the AH or DE flag marks.")

  page:Register()
end
