-- RT Mail: options page (a child of the Suite's page; /rts mail opens it), its row on the setup panel (the Banker
-- and Disenchanter), /rts status.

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

-- Getting started step on the Suite page: done once this realm + faction's profile has an alt (hidden while the
-- setup panel shows the row below, which sets the same two names)
S.AddSetupStep(M, "Set your Banker and Disenchanter", function() return M.IsSetUp(M.db.profile) end,
  function() if page then page:Open() end end, 2, "mail")

-- ============================================================================
-- The setup panel's row under RT Mail's box (/rts setup): the Banker and the Disenchanter, each a box with a pick
-- list (your characters, never the one you're on) or a typed name; both optional. Its value is
-- { ah = name, de = name } ("" = not set); Set up saves the ones that changed, no reload.
-- ============================================================================

local SETUP_LABEL_WIDTH = 100 -- "Disenchanter" before its box on the panel
local SETUP_STATUS_WIDTH = 220 -- the red note beside a box
local SETUP_LINE_HEIGHT = 26
local PICK_ARROW_ROOM = 22 -- the pick arrow inside the box's right end
local YOURSELF = "That's the character you're on"

-- The names as they are now, by kind key
local function MailNames()
  local names = {}
  for _, kind in ipairs(M.KINDS) do names[kind.key] = M.GetAlt(kind) or "" end
  return names
end

-- The kinds whose picked name differs from what is set (a new pick of the character you're on is never saved: the
-- panel marks it red; one saved before stays)
local function ChangedKinds(value)
  local changed = {}
  for _, kind in ipairs(M.KINDS) do
    local name = strtrim(type(value) == "table" and value[kind.key] or "")
    if name ~= (M.GetAlt(kind) or "") and not M.IsCurrentCharacter(name) then changed[#changed + 1] = kind end
  end
  return changed
end

S.AddSetupRow(M, { key = "mail", order = 2,
  fill = MailNames,
  plan = function(value)
    if #ChangedKinds(value) > 0 then return {} end
  end,
  apply = function(value)
    local said = {}
    for _, kind in ipairs(ChangedKinds(value)) do
      local name = strtrim(value[kind.key] or "")
      M.SetAlt(kind, name)
      said[#said + 1] = ("%s: %s"):format(kind.role, name ~= "" and name or "not set")
    end
    M.Refresh()
    return "RT Mail: " .. table.concat(said, ", ") .. "."
  end,
  build = function(parent, get, set)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(SETUP_LABEL_WIDTH + TARGET_CHARACTER_WIDTH + SETUP_STATUS_WIDTH + 16,
      SETUP_LINE_HEIGHT * #M.KINDS)
    local boxes = {}
    -- (a copy of the draft's names with one changed: the draft's own table is never edited in place)
    local function Pick(key, name, quiet)
      local value = {}
      for kindKey, name in pairs(get() or {}) do value[kindKey] = name end
      value[key] = strtrim(name or "")
      set(value, quiet)
    end
    for index, kind in ipairs(M.KINDS) do
      local label = Core.Theme.Text(frame:CreateFontString(nil, "ARTWORK"), "text")
      label:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -(index - 1) * SETUP_LINE_HEIGHT - 4)
      label:SetWidth(SETUP_LABEL_WIDTH)
      label:SetJustifyH("LEFT")
      label:SetText(kind.role)
      local box = Core.UI.TextBox(frame, TARGET_CHARACTER_WIDTH, nil, M)
      Core.UI.SetDevName(box, "Set up " .. kind.role)
      box:SetPoint("LEFT", label, "RIGHT", 8, 0)
      box:SetTextInsets(6, PICK_ARROW_ROOM, 0, 0)
      local status = Core.Theme.Text(frame:CreateFontString(nil, "ARTWORK"), "text")
      status:SetPoint("LEFT", box, "RIGHT", 10, 0)
      status:SetWidth(SETUP_STATUS_WIDTH)
      status:SetJustifyH("LEFT")
      Options.PickArrow(box, M.TargetChoices, function(choice)
        box:SetText(choice)
        Pick(kind.key, choice)
      end, M, CHARACTER_HINT)
      Options.AddTip(box, nil, ("Who gets your %s mail (%s). Pick one of your characters or type a name. " ..
        "Optional: leave it empty to set it later on RT Mail's page."):format(kind.label, kind.job), M)
      local function Typed() return strtrim(box:GetText() or "") end
      local function Saved() return strtrim((get() or {})[kind.key] or "") end
      box:SetScript("OnEnterPressed", function(self)
        self:ClearFocus() -- (focus lost saves it)
      end)
      box:SetScript("OnEscapePressed", function(self)
        self:SetText(Saved())
        self:ClearFocus()
      end)
      box:SetScript("OnEditFocusLost", Core.Guard(M, "picking who gets the mail", function()
        -- (the panel closing hides a box that had the focus: nothing to pick then)
        if S.SetupOpen() and Typed() ~= Saved() then Pick(kind.key, Typed()) end
      end))
      boxes[#boxes + 1] = { kind = kind, box = box, status = status, Typed = Typed, Saved = Saved }
    end
    function frame.Refresh()
      for _, entry in ipairs(boxes) do
        local name = entry.Saved()
        if not entry.box:HasFocus() then entry.box:SetText(name) end
        -- (a name already saved is fine on any character: the names are shared by every character of the realm)
        if M.IsCurrentCharacter(name) and name ~= (M.GetAlt(entry.kind) or "") then
          Options.SetCheckStatus(entry.status, false, YOURSELF)
        elseif name ~= "" and M.IsOwnCharacter(name) == false then
          Options.SetCheckStatus(entry.status, false, "TSM hasn't seen this character log in")
        else
          Options.SetCheckStatus(entry.status, true, "")
        end
      end
    end
    -- (at the Set up click: a name typed with no Enter or click away goes in too, with no redraw)
    function frame.Commit()
      for _, entry in ipairs(boxes) do
        if entry.Typed() ~= entry.Saved() then Pick(entry.kind.key, entry.Typed(), true) end
      end
    end
    frame.boxes = boxes
    return frame
  end,
})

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

-- A line right under the description while no one gets mail yet, so a new user sees it first. Returns the line: the
-- next section hangs under it.
local function AddSetupBanner(description)
  local setupBanner = page:Text(description, "", "header", -8)
  page:Loader(function()
    setupBanner:SetText(M.IsSetUp(M.db.profile) and "" or
      ("Set your Banker and Disenchanter for %s below."):format(Core.RealmFaction()))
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
  page:TipOver(profileLine, nil,"These settings belong to this realm and faction's profile. Change it " ..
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
    "The character who gets this mail. Any character but the one you're on: your main, an alt or another " ..
      "player. Pick one of yours from the arrow (the ones TSM has seen log in on this realm: log in on another " ..
      "character once to add it), or type a name. Each line is a tab at the mailbox.",
    M.TargetChoices, "profile.targets[" .. slot .. "].name",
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
  page:TipOver(description, nil,"-: hold an item back. +: send a held-back one (until a reload).\n" ..
    "Do Not Send lists what the rules below hold back, plus items to vendor.\nSoulbound items never go.")

  local anchor = AddWhoHeader(AddSetupBanner(description))
  -- (a new blank line shows up once the last one is filled in)
  page.targetRows = {}
  for slot = 1, MAX_TARGET_ROWS do anchor = AddTargetRow(slot, anchor) end

  -- (The page has no box for the Do Not Mail groups, Skip ungrouped or the vendor hold: each keeps its saved value,
  -- or its default. Do Not Sell groups already hold items back.)
  page:Register()
end
