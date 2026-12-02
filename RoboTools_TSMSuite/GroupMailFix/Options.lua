-- Group Mail Fix: options page (a child of the Suite's page), first-time setup, /robotools status.

local _, ns = ...
local Core, M, S = ns.Core, ns.MailFix, ns.Suite
local Options = Core.Options
local KINDS, MAX_ATTACH = M.KINDS, M.MAX_ATTACH

local page

-- ============================================================================
-- Status (/robotools status, minimap right-click)
-- ============================================================================

local function PrintStatus()
  local p = M.db.profile
  M:Print(("Profile \"%s\"  %s(%s, %s)|r"):format(M.db:GetProfileName(), Core.Config.CHAT.dim,
    Core.PlayerFullName(), Core.RealmFaction()))
  for _, kind in ipairs(KINDS) do
    M:Print(("  %s: %s -> %s"):format(kind.label, M.GetFlag(kind), M.GetAlt(kind) or "not set"))
  end
  local vendor = M.GetFlag(M.VENDOR)
  M:Print("  Vendor (kept in bags): " .. (vendor ~= "" and vendor or "off"))
  M:Print("  Do Not Mail groups: " .. (M.DnmText() ~= "" and M.DnmText() or "none"))
  M:Print("  Skip ungrouped items: " .. (p.skipUngrouped and "on" or "off"))
end

S.AddCommand("status", M, "Group Mail Fix: show the current profile's alts, flags and rules", PrintStatus)
S.SetMinimapAction(M, "Group Mail Fix status", PrintStatus)

-- Getting started step on the Suite page: done once this realm + faction's profile has an alt
S.AddSetupStep(M, "Set your AH and DE alts", function() return M.IsSetUp(M.db.profile) end,
  function() if page then page:Open() end end, 2)

-- Opens this page (the mailbox window's "Set up alts" button)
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

local function CheckFlag(fs, flag)
  local ok, err = M.CheckFlag(flag)
  if ok then Options.SetCheckStatus(fs, true, "OK") else Options.SetCheckStatus(fs, false, err) end
end

-- Next to an alt's box: red when it isn't one of your characters (a typo, or someone else), else nothing
local function CheckAlt(fs, kind)
  local alt = M.GetAlt(kind)
  if alt and M.IsOwnCharacter(alt) == false then
    Options.SetCheckStatus(fs, false, "Not one of your characters")
  else
    Options.SetCheckStatus(fs, true, "")
  end
end

local function CheckGroups(fs)
  local missing = M.MissingDnmGroups()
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

  -- Which profile these settings belong to (picked on the Profiles page, shared by every module)
  local profileLine = page:Text(page.title, "", "GameFontNormal", -8)
  page:Loader(function()
    profileLine:SetText(("Profile: %s%s|r"):format(Options.Code("value"), M.db:GetProfileName()))
  end)
  page:TipOver(profileLine, "Profile", "These settings belong to this realm and faction's profile. Change it " ..
    "on the Profiles page.")

  local desc = page:Text(profileLine, "A mailbox window with a tab per alt. Each Send mails up to " .. MAX_ATTACH ..
    " flagged bag items to that alt.")
  page:TipOver(desc, "Group Mail Fix", "- holds an item back, + sends a held-back one (until a reload). Do Not " ..
    "Send lists what the rules below hold back, and items to vendor. Soulbound items never go.")

  -- First-time setup line, right under the description so a new user sees it first
  local setupBanner = page:Text(desc, "", "GameFontNormal", -8)
  page:Loader(function()
    setupBanner:SetText(M.IsSetUp(M.db.profile) and "" or
      ("Set your AH and DE alts for %s below."):format(Core.RealmFaction()))
  end)

  -- Alts
  local anchor = page:Header(setupBanner, "Alts")
  for _, kind in ipairs(KINDS) do
    anchor = page:EditRow(anchor, kind.label .. " alt",
      function() return M.db.profile.alts[kind.key] end,
      function(v) M.SetAlt(kind, v) end,
      function(fs) CheckAlt(fs, kind) end,
      ("The character that gets your %s mail. Saves when you press Enter or click away."):format(kind.label))
  end
  anchor = page:CheckRow(anchor, "Ask before mailing a character that isn't yours",
    function() return not M.db.global.trustAllRecipients end,
    function(v) M.db.global.trustAllRecipients = (not v) and true or nil end, nil,
    "Your characters are the ones TradeSkillMaster knows on this account, plus accounts linked with its Account " ..
    "Syncing. A new alt counts once you've logged it in. Account-wide.")

  -- What to skip
  anchor = page:Header(anchor, "Never mail")
  anchor = page:EditRow(anchor, "Do Not Mail group(s)", M.DnmText, M.SetDnm, CheckGroups,
    "TSM group names, comma-separated. Subgroups count too. Default: DNS.")
  anchor = page:CheckRow(anchor, "Skip ungrouped items (not in any TSM group)",
    function() return M.db.profile.skipUngrouped end,
    function(v) M.db.profile.skipUngrouped = v end)

  -- Flag sources: most players leave these as they are (Quick Setup adds the sources they use)
  anchor = page:Header(anchor, "TSM flag sources")
  local FLAG_TIP = "A TSM source that gives 1 for items to send. Blank: the default."
  for _, kind in ipairs(KINDS) do
    anchor = page:EditRow(anchor, kind.label .. " flag source",
      function() return M.GetFlag(kind) end,
      function(v) M.SetFlag(kind, v) end,
      function(fs) CheckFlag(fs, M.GetFlag(kind)) end, FLAG_TIP)
  end
  local vendor = M.VENDOR
  anchor = page:EditRow(anchor, "Vendor flag source",
    function() return M.GetFlag(vendor) end,
    function(v) M.SetFlag(vendor, v) end,
    function(fs)
      local flag = M.GetFlag(vendor)
      if flag == "" then
        fs:SetText("Off")
        fs:SetTextColor(Options.RGB("dim"))
      else
        CheckFlag(fs, flag)
      end
    end, "A TSM source that gives 1 for items to vendor. Blank: off. Vendor items stay in your bags, even if " ..
    "AH or DE flags them.")

  page:Register()
end

-- No alts on a realm + faction: the mailbox window offers "Set up alts" (Panel.lua) instead of opening this
-- page at login, so players who never mail aren't interrupted
function M:OnEnable()
  CreateOptions()
  M.EnablePanel()
end
