-- RT Mail: options page (a child of the Suite's page; /rts mail opens it), its rows on the setup panel (the same mail
-- lines, as a draft, and the ask-first box), /rts status.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTMail, ns.Suite
local Options = Core.Options
local MAX_TARGET_ROWS = 6 -- how many characters the page has room for (one tab each)
-- A line reads like a sentence: "Send [Item Groups] -> To [Character]", the same on the page and in setup
local GETS_WIDTH = 230 -- a line's picks list
local TARGET_CHARACTER_WIDTH = 200 -- its character box: the name and the pick arrow
local LINE_ARROW_GAP = 4 -- the picks list to the arrow between the two boxes, and the arrow to the character box
local LINE_ARROW_SIZE = 14 -- the arrow's room between the two boxes
local LINE_MINUS_GAP = 6 -- the character box to the line's minus
local LINE_MINUS_SIZE = 18
local LINE_HEIGHT = 26 -- one line: its boxes and the gap to the next (no note under them: the hover says what's wrong)
local LINE_HEADER_HEIGHT = 18 -- the "Send" and "To" headers over the first line
local LINES_GAP = 12 -- the checkbox above to the "Send" and "To" headers, on the page
local ASK_ROW_HEIGHT = 24 -- the ask-first box's row on the setup panel
local ASK_LABEL_GAP = 8 -- its box to its words
-- Under the character pick list, gray: the game can't list an account's characters, so only the ones TSM has seen
-- log in (and the one you're on) are there
local CHARACTER_HINT = "Only characters you've logged into first show here.\nOr type the name."
local SEND_HEADER, TO_HEADER = "Send", "To"
local PICKS_HINT, CHARACTER_BOX_HINT = "Item Groups", "Character" -- the two gray placeholders
local PICKS_TIP = "Pick the groups to send."
local CHARACTER_TIP = "Pick or type a character."
local BAD_GROUPS = "Invalid group(s):" -- then the names, one a line
local NOT_SEEN = "This might not be your character. Double check spelling."
local YOURSELF = "That's the character you're on."
local REMOVE_TIP = "Remove row"
local ASK_LABEL = "Ask before mailing a character that isn't yours"
local ASK_TIP = "Asks before mailing a character that isn't one of yours."
-- "Show junk items" (global.showJunk): its tip under the flipping Enable / Disable title
local JUNK_TOGGLES = "junk items in RT Mail"
local JUNK_TIP = "Grey items. Off: they never show at the mailbox, even when a line picks their group. On: they " ..
  "follow your lines like any other item."
-- A side's state (M.LineState) as the color of its words: green when the whole line is good, red when that side isn't
local STATE_ROLES = { good = "positive", bad = "negative" }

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
-- The mail lines, one builder for the page and the setup panel
-- ============================================================================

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

-- A line's picks with one ticked or unticked (a new list: the line's own isn't changed). Unticking a group takes off
-- every pick of it (Core.MailTargets.GroupKey): a line 2.1.3 let pick a group under its old and new name ("Mats",
-- "010 - Mats") shows it as one row, so one click clears it.
local function PicksWith(row, key, on)
  local unticked = PickOf(key).group
  local groupKey = not on and unticked and Core.MailTargets.GroupKey(unticked)
  local picks = {}
  for _, pick in ipairs(row and row.picks or {}) do
    local sameGroup = groupKey and pick.group and Core.MailTargets.GroupKey(pick.group) == groupKey
    if PickKey(pick) ~= key and not sameGroup then picks[#picks + 1] = { flag = pick.flag, group = pick.group } end
  end
  if on then picks[#picks + 1] = PickOf(key) end
  return picks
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

-- What line `slot` mails: the RT flags and your groups, any number ticked. A group another line already picks isn't
-- offered (a group sits on one line only); a group this line picks still shows, ticked, so it can be taken off,
-- even one TSM no longer has (renamed or deleted) or one another line picks too (saved by an older version). Groups
-- match as the scan matches them (Core.MailTargets.GroupKey): one TSM numbered since it was picked shows once, ticked.
-- entry.state = the line's M.LineState, for the hover.
local function CreatePicksList(parent, spec, slot, entry)
  local function Line() return spec.getLines()[slot] end
  local gets = Core.UI.Dropdown(parent, { width = GETS_WIDTH, module = M, multi = true, dimPlaceholder = true,
    textRole = "text", placeholder = PICKS_HINT, context = "picking which items a character gets",
    items = function()
      local items, offered = { { heading = "RT flags" } }, {}
      for _, flag in ipairs(Core.MailTargets.FLAGS) do
        items[#items + 1] = { key = FlagPickKey(flag), label = Core.MailTargets.FLAG_LABELS[flag] }
      end
      items[#items + 1] = { heading = "Groups" }
      local own = {} -- (this line's group picks by GroupKey: a group shows under the key it was saved with)
      for _, pick in ipairs(Line() and Line().picks or {}) do
        if pick.group then own[Core.MailTargets.GroupKey(pick.group)] = pick end
      end
      for _, choice in ipairs(M.GroupChoices()) do
        local groupKey = Core.MailTargets.GroupKey(choice.path)
        if not M.GroupOnOtherLine(spec.getLines(), slot, choice.path) then
          offered[groupKey] = true
          local pick = own[groupKey]
          items[#items + 1] = { key = pick and PickKey(pick) or GroupPickKey(choice.path), label = choice.label }
        end
      end
      -- (what the line picks always shows, so it can be taken off: a group TSM no longer has, or one an older
      -- version let two lines pick)
      for _, pick in ipairs(Line() and Line().picks or {}) do
        if pick.group and not offered[Core.MailTargets.GroupKey(pick.group)] then
          items[#items + 1] = { key = PickKey(pick), label = Core.MailTargets.PickLabel(pick) }
        end
      end
      return items
    end,
    isOn = function(key)
      for _, pick in ipairs(Line() and Line().picks or {}) do
        if key == PickKey(pick) then return true end
      end
      return false
    end,
    set = function(key, on)
      local pick = PickOf(key)
      if on and pick.group and M.GroupOnOtherLine(spec.getLines(), slot, pick.group) then return end
      spec.setPicks(slot, PicksWith(Line(), key, on))
    end,
    summary = function()
      local names = {}
      for _, pick in ipairs(Line() and Line().picks or {}) do
        names[#names + 1] = Core.MailTargets.PickLabel(pick)
      end
      return table.concat(names, ", ")
    end })
  Options.AddTip(gets, nil, function()
    local bad = entry.state and entry.state.badGroups or {}
    if #bad > 0 then return BAD_GROUPS .. "\n" .. table.concat(bad, "\n") end
    return PICKS_TIP
  end, M)
  return gets
end

-- The character box's hover: why it's red, else what it's for
local function CharacterTip(entry)
  local why = entry.state and entry.state.characterWhy
  if why == "yourself" then return YOURSELF end
  if why == "notSeen" then return NOT_SEEN end
  return CHARACTER_TIP
end

-- A line's minus, at its end: takes the line out. Names typed on other lines go in with the same change, before the
-- lines under this one move up; the focus is taken without a save of its own (frame.removing).
local function AddMinus(frame, spec, slot, box)
  local minus = Core.UI.GlyphButton(frame, LINE_MINUS_SIZE, function() return REMOVE_TIP end, M)
  minus.glyph:SetText("-")
  minus:SetPoint("LEFT", box, "RIGHT", LINE_MINUS_GAP, 0)
  minus:SetScript("OnClick", Core.Guard(M, "removing a mail line", function()
    local typed = frame.TypedNames()
    frame.removing = true
    for _, other in ipairs(frame.lines) do
      if other.box:HasFocus() then other.box:ClearFocus() end
    end
    frame.removing = false
    spec.remove(slot, typed)
  end))
  return minus
end

-- The mail lines, drawn into a frame of their own: "Send" and "To" over the first line, then one line per character
-- (the picks list, an arrow, the character box, a minus), and one empty line to add another. A line's words turn
-- green when it's good, a bad side red (its hover says why). spec = {
--   getLines = fn() -> the lines it shows (the saved ones, or a draft),
--   setPicks = fn(slot, picks), setName = fn(slot, name) -> save one change,
--   remove = fn(slot, typed) -> take a line out; typed = { [slot] = name } for names typed but not saved yet, which
--     go in with the same change (a click doesn't take the focus from a box, and the lines under it move up),
--   canSave = fn() -> false while a box losing the focus mustn't save (the setup panel closing),
--   isSaved = fn(name) -> whether that name is already on a saved line (only a new pick of yourself is red),
--   devName = what the dev tooltip calls a line ("Mail line") }
-- Returns the frame: frame.Refresh() redraws it (and sets its height), frame.lines[slot] = { gets, arrow, box,
-- minus, state, Saved, Typed }, frame.TypedNames() = the typed-but-not-saved names.
local function CreateLines(parent, spec)
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetSize(GETS_WIDTH + 2 * LINE_ARROW_GAP + LINE_ARROW_SIZE + TARGET_CHARACTER_WIDTH + LINE_MINUS_GAP
    + LINE_MINUS_SIZE, LINE_HEADER_HEIGHT + LINE_HEIGHT)
  local sendHeader = Core.Theme.Text(frame:CreateFontString(nil, "ARTWORK"), "dim")
  sendHeader:SetPoint("TOPLEFT", frame, "TOPLEFT", 2, 0)
  sendHeader:SetText(SEND_HEADER)
  local toHeader = Core.Theme.Text(frame:CreateFontString(nil, "ARTWORK"), "dim")
  toHeader:SetPoint("TOPLEFT", frame, "TOPLEFT", GETS_WIDTH + 2 * LINE_ARROW_GAP + LINE_ARROW_SIZE + 2, 0)
  toHeader:SetText(TO_HEADER)
  frame.sendHeader, frame.toHeader = sendHeader, toHeader

  local lines = {}
  frame.lines = lines
  function frame.TypedNames()
    local typed = {}
    for slot, entry in ipairs(lines) do
      if entry.box:IsShown() and entry.Typed() ~= entry.Saved() then typed[slot] = entry.Typed() end
    end
    return typed
  end
  for slot = 1, MAX_TARGET_ROWS do
    local entry = {}
    local top = -LINE_HEADER_HEIGHT - (slot - 1) * LINE_HEIGHT
    local gets = CreatePicksList(frame, spec, slot, entry)
    gets:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, top)
    -- (the line reads as a sentence: these groups -> this character)
    local arrow = frame:CreateTexture(nil, "ARTWORK")
    Core.UI.SetIcon(arrow, "caretRight", "textDim")
    arrow:SetPoint("LEFT", gets, "RIGHT", LINE_ARROW_GAP, 0)
    local box = Core.UI.TextBox(frame, TARGET_CHARACTER_WIDTH, nil, M)
    Core.UI.SetDevName(box, spec.devName .. " " .. slot)
    box:SetPoint("LEFT", gets, "RIGHT", 2 * LINE_ARROW_GAP + LINE_ARROW_SIZE, 0)
    box:SetTextInsets(6, Options.PICK_ARROW_ROOM, 0, 0)
    Core.UI.SetHint(box, CHARACTER_BOX_HINT)
    local function Saved() local line = spec.getLines()[slot] return line and line.name or "" end
    local function Typed() return strtrim(box:GetText() or "") end
    local pickArrow = Options.PickArrow(box, M.TargetChoices, function(choice)
      box:SetText(choice)
      spec.setName(slot, choice)
    end, M, CHARACTER_HINT)
    Options.AddTip(box, nil, function() return CharacterTip(entry) end, M)
    Options.AddTip(pickArrow, nil, function() return CharacterTip(entry) end, M, box)
    box:SetScript("OnEnterPressed", function(self)
      self:ClearFocus() -- (focus lost saves it)
    end)
    box:SetScript("OnEscapePressed", function(self)
      self:SetText(Saved())
      self:ClearFocus()
    end)
    box:SetScript("OnEditFocusLost", Core.Guard(M, "picking who gets the mail", function()
      if not frame.removing and spec.canSave() and Typed() ~= Saved() then spec.setName(slot, Typed()) end
    end))
    local minus = AddMinus(frame, spec, slot, box)
    entry.gets, entry.arrow, entry.box, entry.minus, entry.Saved, entry.Typed = gets, arrow, box, minus, Saved, Typed
    lines[slot] = entry
  end
  function frame.Refresh()
    local current, shownCount = spec.getLines(), 0
    for slot, entry in ipairs(lines) do
      local shown = LineShown(current, slot)
      entry.gets:SetShown(shown)
      entry.arrow:SetShown(shown)
      entry.box:SetShown(shown)
      entry.minus:SetShown(shown and not Core.MailTargets.IsBlank(current[slot]))
      if shown then
        shownCount = slot
        entry.gets:Refresh()
        if not entry.box:HasFocus() then entry.box:SetText(entry.Saved()) end
        entry.box.RefreshHint()
        entry.state = M.LineState(current[slot], spec.isSaved(entry.Saved()))
        Core.UI.SetTextRole(entry.gets, STATE_ROLES[entry.state.picks])
        Core.UI.SetTextRole(entry.box, STATE_ROLES[entry.state.character])
      end
    end
    frame:SetHeight(LINE_HEADER_HEIGHT + math.max(shownCount, 1) * LINE_HEIGHT)
  end
  return frame
end

-- ============================================================================
-- Options page
-- ============================================================================

-- The top of "Who gets the mail": the section's header, which profile the lines belong to, the ask-first checkbox and
-- "Show junk items". The mail lines follow (CreateLines): each is a tab on the mail window. Returns the last
-- checkbox's row: the lines hang under it.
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
  anchor = page:CheckRow(anchor, ASK_LABEL,
    function() return not M.db.global.trustAllRecipients end,
    function(ask) M.db.global.trustAllRecipients = (not ask) and true or nil end, nil,
    ASK_TIP, "global.trustAllRecipients (on = not asking)")
  -- Grey items: off by default, and then never shown at the mailbox, even in a picked group. A
  -- change redraws the mailbox window (the page's onChange).
  anchor = page:CheckRow(anchor, "Show junk items",
    function() return M.db.global.showJunk == true end,
    function(on) M.db.global.showJunk = on and true or false end, nil,
    { toggles = JUNK_TOGGLES, text = JUNK_TIP }, "global.showJunk")
  M.NormalizeTargets()
  return anchor
end

-- The saved row a line of the page shows (nil past the last one)
local function RowAt(slot)
  return Core.MailTargets.Rows()[slot]
end

-- After a change to the saved lines: one blank line at the end, the mailbox window and the page redrawn
local function LinesChanged()
  M.NormalizeTargets()
  M.Refresh()
  page:Reload()
end

-- The page's lines: the saved ones, each change saved at once
local function AddPageLines(anchor)
  local lines = CreateLines(page.panel, {
    devName = "Mail line",
    getLines = function() return Core.MailTargets.Rows() end,
    setPicks = function(slot, picks)
      local row = RowAt(slot)
      if not row then return end
      row.picks = picks
      LinesChanged()
    end,
    setName = function(slot, name)
      local row = RowAt(slot)
      if row then row.name = strtrim(name or "") end
      LinesChanged()
    end,
    remove = function(slot, typed)
      local rows = M.CopyTargets()
      for typedSlot, name in pairs(typed) do
        if rows[typedSlot] then rows[typedSlot].name = name end
      end
      M.db.profile.targets = M.WithoutLine(rows, slot)
      LinesChanged()
    end,
    canSave = function() return true end,
    isSaved = function() return true end, -- (the page saves at once: every name on it is a saved one)
  })
  lines:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -LINES_GAP)
  page:Loader(lines.Refresh)
  page.mailLines = lines
end

-- From M:OnEnable (RTMail.lua)
function M.CreateOptions()
  page = Options.NewPage(M, {
    parent = S.page,
    onChange = function() M.Refresh() end,
  })
  M.optionsPage = page

  local description = page:Text(page.title, Options.ModuleLine(M), nil, -8)
  AddPageLines(AddWhoHeader(description))

  page:Register()
end

-- ============================================================================
-- The setup panel's rows in RT Mail's section (/rts setup): the same lines as the page, all optional, then the
-- ask-first box. The lines' value is a copy of them (M.CopyTargets); every change makes a new copy, and Set up saves
-- it in one go, no reload. The box's value is whether to ask, saved at Set up too (Cancel changes nothing).
-- ============================================================================

-- Whether a saved line has this character (so it isn't a new pick)
local function IsSavedName(name)
  name = strtrim(name or ""):lower()
  for _, row in ipairs(Core.MailTargets.Rows()) do
    if (row.name or ""):lower() == name then return true end
  end
  return false
end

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
    local function Lines() return type(get()) == "table" and get() or { { name = "", picks = {} } } end
    -- (a new copy with one line changed: the draft's own table is never edited in place)
    local function Change(slot, change, quiet)
      local lines = M.CopyTargets(Lines())
      local line = lines[slot]
      if not line then return end
      change(line)
      set(M.CopyTargets(lines), quiet)
    end
    local frame = CreateLines(parent, {
      devName = "Set up mail line",
      getLines = Lines,
      setPicks = function(slot, picks) Change(slot, function(line) line.picks = picks end) end,
      setName = function(slot, name) Change(slot, function(line) line.name = strtrim(name or "") end) end,
      remove = function(slot, typed)
        local lines = M.CopyTargets(Lines())
        for typedSlot, name in pairs(typed) do
          if lines[typedSlot] then lines[typedSlot].name = name end
        end
        set(M.WithoutLine(lines, slot))
      end,
      -- (the panel closing hides a box that had the focus: nothing to pick then)
      canSave = function() return S.SetupOpen() end,
      isSaved = IsSavedName,
    })
    -- (at the Set up click: names typed with no Enter or click away go in too, all in one copy, with no redraw: one
    -- emptied line mustn't move the others before their names are taken)
    function frame.Commit()
      local typed = frame.TypedNames()
      if next(typed) == nil then return end
      local copy = M.CopyTargets(Lines())
      for slot, name in pairs(typed) do
        if copy[slot] then copy[slot].name = name end
      end
      set(M.CopyTargets(copy), true)
    end
    return frame
  end,
})

S.AddSetupRow(M, { key = "mailAsk", order = 3, section = M.title,
  fill = function() return not M.db.global.trustAllRecipients end,
  plan = function(value)
    if type(value) == "boolean" and value ~= (not M.db.global.trustAllRecipients) then return {} end
  end,
  apply = function(value)
    M.db.global.trustAllRecipients = (not value) and true or nil
  end,
  build = function(parent, get, set)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(GETS_WIDTH + TARGET_CHARACTER_WIDTH, ASK_ROW_HEIGHT)
    local box = Core.UI.Checkbox(frame, nil, M)
    Core.UI.SetDevName(box, "Set up ask before mailing")
    box:SetPoint("LEFT", frame, "LEFT", 0, 0)
    local label = Core.Theme.Text(frame:CreateFontString(nil, "ARTWORK"), "text")
    label:SetPoint("LEFT", box, "RIGHT", ASK_LABEL_GAP, 0)
    label:SetText(ASK_LABEL)
    Options.AddTip(box, nil, ASK_TIP, M)
    Options.AddTip(label, nil, ASK_TIP, M, box)
    box:SetScript("OnClick", Core.Guard(M, "picking whether to ask before mailing", function(self)
      set(self:GetChecked() and true or false)
    end))
    function frame.Refresh() box:SetChecked(get() ~= false) end
    frame.box, frame.label = box, label
    return frame
  end,
})
