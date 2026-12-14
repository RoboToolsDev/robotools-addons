-- RT Mail: options page (a child of the Suite's page; /rts mail opens it), its row on the setup panel (the same mail
-- lines, as a draft), /rts status.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTMail, ns.Suite
local Options = Core.Options
local MAX_ATTACH = M.MAX_ATTACH
local MAX_TARGET_ROWS = 6 -- how many characters the page has room for (one tab each)
local GETS_WIDTH = 230 -- the width of a line's picks list, before its character box
local TARGET_RULE_GAP = 18 -- the box to the thin line under its line (room for the red note)
local TARGET_ROW_ROOM = 22 -- from a line's label down to where the next line starts (its box, and the red note)
local TARGET_LABEL_WIDTH = 1 -- (no label on a line: the gray hints in its two boxes say what they are)
-- Under the character pick list, gray: the game can't list an account's characters, so only the ones TSM has seen
-- log in (and the one you're on) are there
local CHARACTER_HINT = "Only characters you've logged into first show here.\nOr type the name."
local TARGET_COLUMN_GAP = 8 -- between the picks list and its character box
local TARGET_CHARACTER_WIDTH = 290 -- the character box: room for its gray hint and the pick arrow
-- A line reads as a sentence, items first: "These groups of items get mailed to this character." The two gray hints:
local PICKS_HINT = "Groups of items"
local CHARACTER_BOX_HINT = "Get mailed to [select or type a character]"
local NOT_SEEN = "TSM hasn't seen this character log in"
local YOURSELF = "That's the character you're on"
local CHARACTER_TIP = "The character who gets the items picked before it. Any character but the one you're on: " ..
  "your main, an alt or another player. Pick one of yours from the arrow (the ones TSM has seen log in on this " ..
  "realm: log in on another character once to add it), or type a name. Each line is a tab at the mailbox."
-- "Show junk items" (global.showJunk): its tip under the flipping Enable / Disable title
local JUNK_TOGGLES = "junk items in RT Mail"
local JUNK_TIP = "Grey items. Off: they never show at the mailbox, even when a line picks their group. On: they " ..
  "follow your lines like any other item."
local PICKS_TIP = "Tick the groups of items (or RT flags) this line mails. An item goes to one line only: the most " ..
  "specific pick wins (a subgroup beats a group, a group beats a flag). Items the game won't let you mail never " ..
  "show up."

local page

-- ============================================================================
-- Status (/rts status, minimap right-click; /rts mail opens the page, like every module's word)
-- ============================================================================

-- "rtdisenchant" or "rtdisenchant (missing)", for chat: the TSM source an RT flag is read by
local function FlagText(flagKey)
  local flag = M.GetFlag({ key = flagKey })
  if M.CheckFlag(flag) then return flag end
  return ("%s %s(missing)|r"):format(tostring(flag), Core.Config.CHAT.error)
end

-- A line's picks for chat: groups by name, an RT flag with the source it's read by
local function PicksText(row)
  local names = {}
  for _, pick in ipairs(row.picks or {}) do
    names[#names + 1] = pick.flag and (Core.MailTargets.PickLabel(pick) .. " (" .. FlagText(pick.flag) .. ")")
      or Core.MailTargets.PickLabel(pick)
  end
  return #names > 0 and table.concat(names, ", ") or "nothing picked"
end

local function PrintStatus()
  M:Print(("Profile \"%s\"  %s(%s, %s)|r"):format(M.db:GetProfileName(), Core.Config.CHAT.dim,
    Core.PlayerFullName(), Core.RealmFaction()))
  local any = false
  for _, row in ipairs(M.CopyTargets()) do
    if not Core.MailTargets.IsBlank(row) then
      any = true
      M:Print(("  %s -> %s"):format(PicksText(row), row.name ~= "" and row.name or "nobody yet"))
    end
  end
  if not any then M:Print("  Nobody gets mail yet (/rts mail to pick who).") end
  M:Print("  Show junk items: " .. (M.db.global.showJunk and "on" or "off"))
end

S.AddCommand("status", M, "RT Mail: which items get mailed to whom", PrintStatus)
S.SetMinimapAction(M, "RT Mail status", PrintStatus)

-- Getting started step on the Suite page: optional (nothing asks for it), done once this realm + faction's profile
-- has someone who gets mail; hidden while the setup panel shows the row below, which sets the same lines
S.AddSetupStep(M, "Set who gets your mail", function() return M.IsSetUp(M.db.profile) end,
  function() if page then page:Open() end end, 2, { optional = true })

-- The profile was switched, copied or reset on the Suite page: redraw the mailbox window and this page
function M:OnProfileChanged()
  M.Refresh()
  if page and page.outer:IsVisible() then page:Reload() end
end

-- ============================================================================
-- One mail line's parts, shared by the page and the setup panel
-- ============================================================================

-- The note under a character's box: red for the character you're on (a new pick only: a name already saved is fine,
-- the lines are shared by every character of the realm), or for one TSM hasn't seen log in; else nothing
local function CheckName(status, name, isSaved)
  name = strtrim(name or "")
  if M.IsCurrentCharacter(name) and not isSaved then
    Options.SetCheckStatus(status, false, YOURSELF)
  elseif name ~= "" and M.IsOwnCharacter(name) == false then
    Options.SetCheckStatus(status, false, NOT_SEEN)
  else
    Options.SetCheckStatus(status, true, "")
  end
end

-- Whether a saved line has this character (so it isn't a new pick)
local function IsSavedName(name)
  name = strtrim(name or ""):lower()
  for _, row in ipairs(Core.MailTargets.Rows()) do
    if (row.name or ""):lower() == name then return true end
  end
  return false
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

-- A line's picks with one ticked or unticked (a new list: the line's own isn't changed)
local function PicksWith(row, key, on)
  local picks = {}
  for _, pick in ipairs(row and row.picks or {}) do
    if PickKey(pick) ~= key then picks[#picks + 1] = { flag = pick.flag, group = pick.group } end
  end
  if on then picks[#picks + 1] = PickOf(key) end
  return picks
end

-- What a line mails: a list of your groups and the RT flags, any number of them ticked. getRow() = the line it shows
-- (read only), setPicks(picks) saves a new list for it.
local function CreatePicksList(parent, getRow, setPicks)
  local gets = Core.UI.Dropdown(parent, { width = GETS_WIDTH, module = M, multi = true, dimPlaceholder = true,
    placeholder = PICKS_HINT, context = "picking which items a character gets",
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
      for _, pick in ipairs(getRow() and getRow().picks or {}) do
        if key == PickKey(pick) then return true end
      end
      return false
    end,
    set = function(key, on) setPicks(PicksWith(getRow(), key, on)) end,
    summary = function()
      local names = {}
      for _, pick in ipairs(getRow() and getRow().picks or {}) do
        names[#names + 1] = Core.MailTargets.PickLabel(pick)
      end
      return table.concat(names, ", ")
    end })
  Options.AddTip(gets, nil, PICKS_TIP, M)
  return gets
end

-- Whether a line shows: it exists, and every line above it has a character (one empty line to add another character,
-- only after the last one is set)
local function LineShown(rows, slot)
  if rows[slot] == nil then return false end
  for earlier = 1, slot - 1 do
    if (rows[earlier].name or "") == "" then return false end
  end
  return true
end

-- ============================================================================
-- Options page
-- ============================================================================

-- The saved row a line of the page shows (nil past the last one)
local function RowAt(slot)
  return Core.MailTargets.Rows()[slot]
end

-- The top of "Who gets the mail": the section's header, which profile the lines belong to, the ask-first checkbox and
-- "Show junk items". One line per character follows (AddTargetRow): each is a tab on the mail window. Returns the
-- last checkbox's row: the first line hangs under it.
local function AddWhoHeader(anchor)
  anchor = page:Header(anchor, "Who gets the mail")
  -- Which profile these lines belong to (picked on the Profiles page, shared by every module): in this section, as
  -- they're the settings that follow it
  local profileLine = page:Text(anchor, "", "header", -8)
  page:Loader(function()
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
  -- Grey items: off by default, and then never shown at the mailbox, even in a picked group. A
  -- change redraws the mailbox window (the page's onChange).
  anchor = page:CheckRow(anchor, "Show junk items",
    function() return M.db.global.showJunk == true end,
    function(on) M.db.global.showJunk = on and true or false end, nil,
    { toggles = JUNK_TOGGLES, text = JUNK_TIP }, "global.showJunk")
  M.NormalizeTargets()
  return anchor
end

-- One line of the page: its picks list, then the character's box, and a thin line under both. Saved at once.
-- Returns the anchor the next line hangs under.
local function AddTargetRow(slot, anchor)
  -- the character: pick one of yours from the arrow, or type a name (red if it isn't one of yours); its box sits
  -- after the picks list (an empty label as wide as the list holds its place)
  anchor = page:EditRow(anchor, "Character",
    function() local row = RowAt(slot) return row and row.name or "" end,
    function(name)
      local row = RowAt(slot)
      if row then row.name = strtrim(name or "") end
      M.NormalizeTargets()
      page:Reload()
    end,
    function(status) CheckName(status, RowAt(slot) and RowAt(slot).name, true) end,
    nil, M.TargetChoices, "profile.targets[" .. slot .. "].name",
    { labelWidth = TARGET_LABEL_WIDTH + GETS_WIDTH + TARGET_COLUMN_GAP, statusBelow = true, hideLabel = true,
      pickHint = CHARACTER_HINT, hint = CHARACTER_BOX_HINT, width = TARGET_CHARACTER_WIDTH })
  local characterRow = page.rows[#page.rows]
  Options.AddTip(characterRow.box, nil, CHARACTER_TIP, M)
  local label = anchor
  -- what that line mails: your groups and RT flags, any number of them
  local gets = CreatePicksList(page.panel, function() return RowAt(slot) end, function(picks)
    local row = RowAt(slot)
    if not row then return end
    row.picks = picks
    M.NormalizeTargets()
    M.Refresh()
    page:Reload()
  end)
  -- (one line: the picks, then the character's box)
  gets:SetPoint("RIGHT", characterRow.box, "LEFT", -TARGET_COLUMN_GAP, 0)
  -- a thin line between lines, like the table's cell edges
  local rule = page.panel:CreateTexture(nil, "ARTWORK")
  rule:SetColorTexture(Core.Theme.Color("border"))
  rule:SetHeight(1)
  rule:SetPoint("TOPLEFT", gets, "BOTTOMLEFT", -8, -TARGET_RULE_GAP)
  rule:SetWidth(GETS_WIDTH + TARGET_COLUMN_GAP + TARGET_CHARACTER_WIDTH + 16)
  -- (the next line starts under this one's label: every line keeps the same left edge, with room for the note)
  anchor = page:Marker(label, 0, -TARGET_ROW_ROOM)
  page:Loader(function()
    local shown = LineShown(Core.MailTargets.Rows(), slot)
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

  local description = page:Text(page.title, "Pick which groups of items get mailed to which character: each line " ..
    "is a tab at the mailbox. Each Send mails up to " .. MAX_ATTACH .. " bag items.", nil, -8)
  page:TipOver(description, nil,"-: hold an item back. +: send a held-back one (until a reload).\n" ..
    "Do Not Send lists every other item you can mail.\nSoulbound items never go.")

  local anchor = AddWhoHeader(description)
  -- (a new blank line shows up once the last one is filled in)
  page.targetRows = {}
  for slot = 1, MAX_TARGET_ROWS do anchor = AddTargetRow(slot, anchor) end

  page:Register()
end

-- ============================================================================
-- The setup panel's row under RT Mail's box (/rts setup): the same lines as the page, all optional. Its value is a
-- copy of the lines (M.CopyTargets); every change makes a new copy, and Set up saves it in one go, no reload.
-- ============================================================================

local SETUP_LINE_HEIGHT = 42 -- a line on the panel: its boxes and the red note under them
local SETUP_STATUS_WIDTH = 300

S.AddSetupRow(M, { key = "mail", order = 2, section = M.title,
  fill = function() return M.CopyTargets() end,
  plan = function(value)
    if type(value) == "table" and M.TargetsChange(value) then return {} end
  end,
  apply = function(value)
    M.SetTargets(value)
    M.Refresh()
    return "RT Mail: " .. M.TargetsText() .. "."
  end,
  build = function(parent, get, set)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(GETS_WIDTH + TARGET_COLUMN_GAP + TARGET_CHARACTER_WIDTH, SETUP_LINE_HEIGHT)
    local function Lines() return type(get()) == "table" and get() or { { name = "", picks = {} } } end
    -- (a new copy with one line changed: the draft's own table is never edited in place)
    local function Change(slot, change, quiet)
      local lines = M.CopyTargets(Lines())
      local line = lines[slot]
      if not line then return end
      change(line)
      set(M.CopyTargets(lines), quiet)
    end
    local lines = {}
    for slot = 1, MAX_TARGET_ROWS do
      local top = -(slot - 1) * SETUP_LINE_HEIGHT
      local gets = CreatePicksList(frame, function() return Lines()[slot] end, function(picks)
        Change(slot, function(line) line.picks = picks end)
      end)
      gets:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, top)
      local box = Core.UI.TextBox(frame, TARGET_CHARACTER_WIDTH, nil, M)
      Core.UI.SetDevName(box, "Set up mail line " .. slot)
      box:SetPoint("LEFT", gets, "RIGHT", TARGET_COLUMN_GAP, 0)
      box:SetTextInsets(6, Options.PICK_ARROW_ROOM, 0, 0)
      Core.UI.SetHint(box, CHARACTER_BOX_HINT)
      local status = Core.Theme.Text(frame:CreateFontString(nil, "ARTWORK"), "text")
      status:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 2, -2)
      status:SetWidth(SETUP_STATUS_WIDTH)
      status:SetJustifyH("LEFT")
      local function Saved() local line = Lines()[slot] return line and line.name or "" end
      local function Typed() return strtrim(box:GetText() or "") end
      local function PickName(name, quiet)
        Change(slot, function(line) line.name = strtrim(name or "") end, quiet)
      end
      Options.PickArrow(box, M.TargetChoices, function(choice)
        box:SetText(choice)
        PickName(choice)
      end, M, CHARACTER_HINT)
      Options.AddTip(box, nil, CHARACTER_TIP .. " Optional: set it later on RT Mail's page.", M)
      box:SetScript("OnEnterPressed", function(self)
        self:ClearFocus() -- (focus lost saves it)
      end)
      box:SetScript("OnEscapePressed", function(self)
        self:SetText(Saved())
        self:ClearFocus()
      end)
      box:SetScript("OnEditFocusLost", Core.Guard(M, "picking who gets the mail", function()
        -- (the panel closing hides a box that had the focus: nothing to pick then)
        if S.SetupOpen() and Typed() ~= Saved() then PickName(Typed()) end
      end))
      lines[slot] = { gets = gets, box = box, status = status, Saved = Saved, Typed = Typed, PickName = PickName }
    end
    function frame.Refresh()
      local current, shownCount = Lines(), 0
      for slot, entry in ipairs(lines) do
        local shown = LineShown(current, slot)
        entry.gets:SetShown(shown)
        entry.box:SetShown(shown)
        entry.status:SetShown(shown)
        if shown then
          shownCount = slot
          entry.gets:Refresh()
          if not entry.box:HasFocus() then entry.box:SetText(entry.Saved()) end
          entry.box.RefreshHint()
          CheckName(entry.status, entry.Saved(), IsSavedName(entry.Saved()))
        end
      end
      frame:SetHeight(math.max(shownCount, 1) * SETUP_LINE_HEIGHT)
    end
    -- (at the Set up click: names typed with no Enter or click away go in too, all in one copy, with no redraw: one
    -- emptied line mustn't move the others before their names are taken)
    function frame.Commit()
      local copy, changed = M.CopyTargets(Lines()), false
      for slot, entry in ipairs(lines) do
        if entry.box:IsShown() and copy[slot] and entry.Typed() ~= entry.Saved() then
          copy[slot].name, changed = entry.Typed(), true
        end
      end
      if changed then set(M.CopyTargets(copy), true) end
    end
    frame.lines = lines
    return frame
  end,
})
