-- RT Mail: options page (a child of the Suite's page; /rts mail opens it), its step in the first-time setup,
-- /rts status.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTMail, ns.Suite
local Options = Core.Options
local MAX_ATTACH = M.MAX_ATTACH
local MAX_TARGET_ROWS = 6 -- how many characters the page has room for (one tab each)
local GETS_WIDTH = 250 -- the width of a row's picks list, beside its character box
local TARGET_RULE_GAP = 18 -- the box to the thin line under its line (room for the red note)
local TARGET_ROW_ROOM = 22 -- from a line's label down to where the next line starts (its box, and the red note)
local TARGET_LABEL_WIDTH = 1 -- (no label on a line: the columns have a heading row)
-- Under the character pick list, gray: the game can't list an account's characters, so only the ones TSM has seen
-- log in (and the one you're on) are there
local CHARACTER_HINT = "Only characters you've logged into first show here.\nOr type the name."
local TARGET_COLUMN_GAP = 8 -- between the character box and its picks list
local TARGET_CHARACTER_WIDTH = 180 -- the character box (Core.Options.Rows' control width)

local page

-- ============================================================================
-- Status (/rts status, minimap right-click; /rts mail opens the page, like every module's word)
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
  for _, kind in ipairs(M.Kinds()) do
    M:Print(("  %s (%s): %s -> %s"):format(kind.role, kind.label, FlagText(kind), M.GetAlt(kind) or "not set"))
  end
  M:Print("  Vendor (kept in bags): " .. (M.VendorHold() and FlagText(M.VENDOR) or "off"))
  M:Print("  Do Not Mail groups: " .. (M.DoNotMailText() ~= "" and M.DoNotMailText() or "none"))
  M:Print("  Skip ungrouped items: " .. (M.db.profile.skipUngrouped and "on" or "off"))
end

S.AddCommand("status", M, "RT Mail: who gets your mail (Banker, Disenchanter), flags and rules", PrintStatus)
S.SetMinimapAction(M, "RT Mail status", PrintStatus)

-- Getting started step on the Suite page: done once this realm + faction's profile has an alt
S.AddSetupStep(M, "Set your Banker and Disenchanter", function() return M.IsSetUp(M.db.profile) end,
  function() if page then page:Open() end end, 2)

-- First-run setup, step 2: who gets the mail. The button opens this page, the one page that shows its
-- settings during this step; the step stays up until its "Done" button is pressed there (ending it at the first
-- character left no way to set a second line from the setup).
local MAIL_STEP_TITLE = "Who gets your mail?"
local mailStepOpened = false
S.AddSetupGateStep(M, {
  key = "mail", order = 2,
  title = MAIL_STEP_TITLE,
  yes = "Open RT Mail settings", no = "Skip",
  isOpen = function() return mailStepOpened or not M.IsSetUp(M.db.profile) end,
  text = function()
    return "RT Mail mails your flagged items in one click: auction items to your Banker, gear to " ..
      "disenchant to your Disenchanter.\n\nSet them on RT Mail's page: pick one of your characters or " ..
      "type a name. Any character works, even your main."
  end,
  onYes = function()
    mailStepOpened = true
    if page then page:Open() end
  end,
  -- (its page shows its settings once Open RT Mail settings is clicked; before that the step's message sits over it,
  -- with RT Mail picked in the list)
  page = function() return mailStepOpened and page or nil end,
  home = function() return page end,
})

-- Running the setup again clears this profile's mail characters (asked about up front, a copy kept)
S.AddSetupReset(M, "RT Mail's characters (this profile only) are cleared so you can set them again. A copy is kept.",
  function() M.ClearTargetNames() end)

-- Whether the setup is on this step right now (the page then offers a Done button)
local function IsOnMailStep()
  local step = Options.gate and Core.SafeCall(nil, "checking the setup", Options.gate)
  return type(step) == "table" and step.title == MAIL_STEP_TITLE
end

-- The profile was switched, copied or reset on the Suite page: redraw the mailbox window and this page
function M:OnProfileChanged()
  M.Refresh()
  if page and page.outer:IsVisible() then page:Reload() end
end

-- ============================================================================
-- Options page
-- ============================================================================

-- Next to a character's box: red when TSM hasn't seen that character log in (a typo, someone else, or one of yours that
-- hasn't played since TSM started), else nothing
local function CheckAlt(status, row)
  local alt = row and row.name
  if alt and alt ~= "" and M.IsOwnCharacter(alt) == false then
    Options.SetCheckStatus(status, false, "TSM hasn't seen this character log in")
  else
    Options.SetCheckStatus(status, true, "")
  end
end

-- A pick's key in a line's picks list: "flag:ah" for an RT flag, "group:Sell`Mats" for a group. These three
-- functions are the only place the key's shape is typed.
local function FlagPickKey(flag) return "flag:" .. flag end
local function GroupPickKey(path) return "group:" .. tostring(path) end
local function PickKey(pick)
  return pick.flag and FlagPickKey(pick.flag) or GroupPickKey(pick.group)
end

-- The pick a list key stands for: { flag = "ah" } or { group = "Sell`Mats" }
local function PickOf(key)
  local kind, value = key:match("^(%a+):(.+)$")
  return kind == "flag" and { flag = value } or { group = value }
end

-- The saved row a line of the page shows (nil past the last one)
local function RowAt(slot)
  return Core.MailTargets.Rows()[slot]
end

-- The first-time setup line, right under the description so a new user sees it first, and the Done button. Returns
-- the line: the next section hangs under it.
local function AddSetupBanner(description)
  local setupBanner = page:Text(description, "", "header", -8)
  -- ...and, while the setup is on this step, a button to go on once every line is set
  -- (it sits under the last line, placed again every time the page loads, and flashes like the other buttons that
  -- ask to be clicked)
  local doneButton = Options.SmallButton(page.panel, "Done, go on with the setup", 240)
  doneButton:SetScript("OnClick", Core.Guard(M, "going on with the setup", function()
    mailStepOpened = false
    S.db.global.setupSkipped.mail = true
    Options.ReloadOpenPages()
    Options.ShowSetupHome()
  end))
  Options.AddTip(doneButton, "Done", "Set as many lines as you like first, then click this to go on.", M)
  page.doneButton = doneButton
  page:Loader(function()
    local settingUp = IsOnMailStep()
    setupBanner:SetText(settingUp and ("Set who gets your mail for %s below, then click Done."):format(
      Core.RealmFaction()) or (M.IsSetUp(M.db.profile) and "" or
      ("Set your Banker and Disenchanter for %s below."):format(Core.RealmFaction())))
    -- (only once a first character is picked: before that there's nothing to be done with)
    local showDone = settingUp and M.IsSetUp(M.db.profile)
    doneButton:SetShown(showDone)
    Options.Glow(doneButton, showDone)
  end)
  return setupBanner
end

-- The top of "Who gets the mail": the section's header, which profile the lines belong to, the ask-first checkbox
-- and the table's heading row. One line per character follows (AddTargetRow): each is a tab on the mail window.
-- Returns the heading row's left cell: the first line hangs under it.
local function AddWhoHeader(anchor)
  anchor = page:Header(anchor, "Who gets the mail")
  -- Which profile these lines belong to (picked on the Profiles page, shared by every module): in this section, as
  -- they're the settings that follow it
  local profileLine = page:Text(anchor, "", "header", -8)
  page:Loader(function()
    M.DropMissingDoNotMail() -- (so a group that's gone isn't kept on the Do Not Mail list)
    profileLine:SetText(("Profile: %s%s|r"):format(Options.Code("value"), M.db:GetProfileName()))
  end)
  page:TipOver(profileLine, "Profile", "These settings belong to this realm and faction's profile. Change it " ..
    "on the Profiles page.")
  page.profileLine, page.whoHeader = profileLine, anchor
  anchor = profileLine
  anchor = page:CheckRow(anchor, "Ask before mailing a character that isn't yours",
    function() return not M.db.global.trustAllRecipients end,
    function(ask) M.db.global.trustAllRecipients = (not ask) and true or nil end, nil,
    "Asks before a Send to someone who isn't one of your characters.\n" ..
    "Yours = the ones TSM knows on this account and accounts linked with its Account Syncing. A new alt counts " ..
    "once you've logged it in.", "global.trustAllRecipients (on = not asking)")
  M.NormalizeTargets()
  -- A table: a heading row, then one line per character, the character box and its picks list in their own columns
  local headLeft = page:Text(anchor, "Character", "header", -12)
  local headRight = Core.Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "header")
  headRight:SetPoint("TOPLEFT", headLeft, "TOPLEFT",
    TARGET_LABEL_WIDTH + 8 + TARGET_CHARACTER_WIDTH + TARGET_COLUMN_GAP, 0)
  headRight:SetText("Gets mail from which source?")
  return headLeft
end

-- What a line's character gets: a list of the RT flags and your groups, any number of them ticked
local function CreatePicksList(slot)
  return Core.UI.Dropdown(page.panel, { width = GETS_WIDTH, module = M, multi = true,
    placeholder = "Pick what they get", context = "picking what a character gets",
    items = function()
      local items = { { heading = "RT flags" } }
      for _, flag in ipairs(Core.MailTargets.FLAGS) do
        items[#items + 1] = { key = FlagPickKey(flag), label = Core.MailTargets.FLAG_LABELS[flag] }
      end
      items[#items + 1] = { heading = "Groups" }
      for _, choice in ipairs(M.GroupChoices()) do
        items[#items + 1] = { key = GroupPickKey(choice.path), label = choice.label }
      end
      return items
    end,
    isOn = function(key)
      local row = RowAt(slot)
      for _, pick in ipairs(row and row.picks or {}) do
        if key == PickKey(pick) then return true end
      end
      return false
    end,
    set = function(key, on)
      local row = RowAt(slot)
      if not row then return end
      row.picks = row.picks or {}
      for index = #row.picks, 1, -1 do
        if key == PickKey(row.picks[index]) then table.remove(row.picks, index) end
      end
      if on then row.picks[#row.picks + 1] = PickOf(key) end
      M.NormalizeTargets()
      M.Refresh()
      page:Reload()
    end,
    summary = function()
      local row = RowAt(slot)
      local names = {}
      for _, pick in ipairs(row and row.picks or {}) do names[#names + 1] = Core.MailTargets.PickLabel(pick) end
      return table.concat(names, ", ")
    end })
end

-- One line of the table: the character's box, its picks list beside it and a thin line under both. Returns the
-- anchor the next line hangs under.
local function AddTargetRow(slot, anchor)
  -- the character: pick one of yours from the arrow, or type a name (red if it isn't one of yours)
  anchor = page:EditRow(anchor, "Character",
    function() local row = RowAt(slot) return row and row.name or "" end,
    function(name)
      local row = RowAt(slot)
      if row then row.name = strtrim(name or "") end
      M.NormalizeTargets()
      page:Reload()
    end,
    function(status) CheckAlt(status, RowAt(slot)) end,
    "The character who gets this mail. Any character works: your main, an alt or another player. Pick one of " ..
      "yours from the arrow (the ones TSM has seen log in on this realm: log in on another character once to " ..
      "add it), or type a name. Each line is a tab at the mailbox.",
    M.OwnCharacters, "profile.targets[" .. slot .. "].name",
    { labelWidth = TARGET_LABEL_WIDTH, statusBelow = true, hideLabel = true, pickHint = CHARACTER_HINT })
  local characterRow = page.rows[#page.rows]
  local label = anchor
  -- what that character gets: RT flags and your groups, any number of them
  local gets = CreatePicksList(slot)
  -- (one line: the character's box, then its picks)
  gets:SetPoint("LEFT", characterRow.box, "RIGHT", TARGET_COLUMN_GAP, 0)
  -- a thin line between lines, like the table's cell edges
  local rule = page.panel:CreateTexture(nil, "ARTWORK")
  rule:SetColorTexture(Core.Theme.Color("border"))
  rule:SetHeight(1)
  rule:SetPoint("TOPLEFT", characterRow.box, "BOTTOMLEFT", -8, -TARGET_RULE_GAP)
  rule:SetWidth(TARGET_CHARACTER_WIDTH + TARGET_COLUMN_GAP + GETS_WIDTH + 16)
  Options.AddTip(gets, "What they get", "Tick the RT flags and groups this character gets. An item goes to one " ..
    "line only: the most specific pick wins (a subgroup beats a group, a group beats a flag). Items the game " ..
    "won't let you mail never show up.", M)
  -- (the next line starts under this one's label: every line keeps the same left edge, with room for the note)
  anchor = page:Marker(label, 0, -TARGET_ROW_ROOM)
  page:Loader(function()
    -- One empty line to add another character, only after the last one is set: nothing shows past the first line
    -- that has no character yet
    local shown = RowAt(slot) ~= nil
    for earlier = 1, slot - 1 do
      local before = RowAt(earlier)
      if before and (before.name or "") == "" then shown = false end
    end
    characterRow.SetShown(shown)
    gets:SetShown(shown)
    rule:SetShown(shown)
    if shown then gets:Refresh() end
  end)
  page.targetRows[slot] = { character = characterRow, gets = gets, label = label, spacer = anchor }
  return anchor
end

-- From M:OnEnable (RTMail.lua)
function M.CreateOptions()
  page = Options.NewPage(M, {
    parent = S.page,
    onChange = function() M.Refresh() end,
  })
  M.optionsPage = page

  local description = page:Text(page.title, "A mailbox window with a tab for your Banker and one for your " ..
    "Disenchanter. Each Send mails up to " .. MAX_ATTACH .. " flagged bag items.", nil, -8)
  page:TipOver(description, "RT Mail", "-: hold an item back. +: send a held-back one (until a reload).\n" ..
    "Do Not Send lists what the rules below hold back, plus items to vendor.\nSoulbound items never go.")

  local anchor = AddWhoHeader(AddSetupBanner(description))
  -- (a new blank line shows up once the last one is filled in)
  page.targetRows = {}
  for slot = 1, MAX_TARGET_ROWS do anchor = AddTargetRow(slot, anchor) end

  -- The Done button goes under the last line that shows (placed after the lines' own loaders have run)
  page:Loader(function()
    local last = 1
    for slot = 1, MAX_TARGET_ROWS do
      if page.targetRows[slot].gets:IsShown() then last = slot end
    end
    page.doneButton:ClearAllPoints()
    page.doneButton:SetPoint("TOPLEFT", page.targetRows[last].spacer, "BOTTOMLEFT", 0, -6)
  end)

  -- (The page has no box for the Do Not Mail groups, Skip ungrouped or the vendor hold: each keeps its saved value,
  -- or its default. Do Not Sell groups already hold items back.)
  page:Register()
end
