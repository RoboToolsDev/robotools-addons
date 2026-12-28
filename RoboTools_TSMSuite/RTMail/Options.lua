--- RT Mail: its options page, under the Suite's page (/rts mail opens it)

local _, ns = ...
local Core, M, S = ns.Core, ns.RTMail, ns.Suite
local Options = Core.Options
local MAX_TARGET_ROWS = 6 -- how many mail lines the page has room for (a tab each)

-- A line reads like a sentence: Send [Item Groups] > To [Character]
local GETS_WIDTH = 230 -- a line's picks list
local TARGET_CHARACTER_WIDTH = 200 -- its character box, with the pick arrow in it
local LINE_ARROW_GAP = 4 -- the picks list to the arrow between the two boxes, and the arrow to the character box
local LINE_ARROW_SIZE = 14 -- the arrow's room between the two boxes
local LINE_MINUS_GAP = 6 -- the character box to the line's minus
local LINE_MINUS_SIZE = 18
local LINE_HEIGHT = 26 -- one line: its boxes and the gap to the next
local LINE_HEADER_HEIGHT = 18 -- the "Send" and "To" headers over the first line
local LINES_GAP = 12 -- the checkbox above to those headers

-- Under the character pick list, which has only characters TSM has seen: the game can't list an account's characters
local CHARACTER_HINT = "Only characters you've logged into first show here.\nOr type the name."
local SEND_HEADER, TO_HEADER = "Send", "To"

local WHO_HEADER = "Mail Routing" -- the page's one section. The tour's RT Mail step lights it
local PICKS_HINT, CHARACTER_BOX_HINT = "Item Groups", "Character" -- the gray words in the two empty boxes
local PICKS_TIP = "Pick the groups to send."
local CHARACTER_TIP = "Pick or type a character."
local BAD_GROUPS = "Invalid group(s):" -- then their names, one a line
local NOT_SEEN = "This might not be your character. Double check spelling."
local REMOVE_TIP = "Remove row"

-- "Show junk items" (global.showJunk). Its tip's title is "Enable" or "Disable" and these words
local JUNK_TOGGLES = "junk items in RT Mail"
local JUNK_TIP = "Grey items. While off, they never show at the mailbox."

-- A side's state (M.LineState) and the color of its words: green once the whole line is good, red where a side is bad
local STATE_ROLES = { good = "positive", bad = "negative" }

local page

-- An optional step of Getting started on the Suite's page, done once someone gets mail on this realm and faction
S.AddGettingStartedStep(M, "Set who gets your mail", function()
  return M.IsSetUp(M.db.profile)
end, function()
  if page then
    page:Open()
  end
end, 2, { optional = true })

--- The mail lines

--[[
  A pick's key in the list: "role:ah" for one of the Suggest's groups, saved by its job, and "group:Sell`Mats" for any
  other. Only these four functions know what a key looks like.
]]
local function RolePickKey(role)
  return "role:" .. role
end

local function GroupPickKey(path)
  return "group:" .. tostring(path)
end

local function PickKey(pick)
  return pick.role and RolePickKey(pick.role) or GroupPickKey(pick.group)
end

--- Turn a list key back into its pick: { role = "ah" } or { group = "Sell`Mats" }
local function PickOf(key)
  local kind, value = key:match("^(%a+):(.+)$")
  return kind == "role" and { role = value } or { group = value }
end

--[[
  List a line's picks with one ticked or unticked, as a new list.
  Unticking takes off every pick of that group (Core.MailTargets.PickId). An older version let a line pick a group under
  its old and its new name ("Mats", "010 - Mats"), which show as one row, so one click clears both.
]]
local function PicksWith(row, key, on)
  local unticked = not on and Core.MailTargets.PickId(PickOf(key))
  local picks = {}
  for _, pick in ipairs(row and row.picks or {}) do
    local samePick = unticked and Core.MailTargets.PickId(pick) == unticked
    if PickKey(pick) ~= key and not samePick then
      picks[#picks + 1] = { role = pick.role, group = pick.group }
    end
  end

  if on then
    picks[#picks + 1] = PickOf(key)
  end

  return picks
end

--- Check whether a line shows: every line above it has a character, so there's one empty line at a time to fill in
local function LineShown(rows, slot)
  if rows[slot] == nil then
    return false
  end

  for earlier = 1, slot - 1 do
    if (rows[earlier].name or "") == "" then
      return false
    end
  end

  return true
end

--[[
  Make a line's picks list: the player's groups, RoboTools' Suggest groups among them, any number ticked.
  Left out are a group another line picks, since a group sits on one line only, and one that would mail nothing
  (M.GroupChoices). What this line already picks always shows, ticked, so it can be taken off.
  Picks match like the scan's (Core.MailTargets.PickId), so a group TSM numbered since it was picked shows once.
  entry.state is the line's M.LineState, for the hover.
]]
local function CreatePicksList(parent, spec, slot, entry)
  local function Line() return spec.getLines()[slot] end
  local gets = Core.UI.Dropdown(parent, {

    width = GETS_WIDTH,
    module = M,
    multi = true,
    dimPlaceholder = true,
    textRole = "text",
    placeholder = PICKS_HINT,
    context = "picking which items a character gets",
    items = function()
      local items, offered = {}, {}

      -- This line's picks by PickId, since a group shows under the key it was saved with
      local own = {}
      for _, pick in ipairs(Line() and Line().picks or {}) do
        own[Core.MailTargets.PickId(pick)] = pick
      end

      for _, choice in ipairs(M.GroupChoices()) do
        local choicePick = Core.MailTargets.PickOfGroup(choice.path)
        local pickId = Core.MailTargets.PickId(choicePick)
        if
          not offered[pickId]
          and not choice.mailsNothing
          and not M.PickOnOtherLine(spec.getLines(), slot, choicePick)
        then
          offered[pickId] = true
          local pick = own[pickId]
          items[#items + 1] = { key = PickKey(pick or choicePick), label = choice.label }
        end
      end

      --[[
        The rest of its picks: a group TSM no longer has, one another line has too (an older version let it), or a
        Suggest group TSM hasn't got yet.
      ]]
      for _, pick in ipairs(Line() and Line().picks or {}) do
        if not offered[Core.MailTargets.PickId(pick)] then
          offered[Core.MailTargets.PickId(pick)] = true
          items[#items + 1] = { key = PickKey(pick), label = Core.MailTargets.PickLabel(pick) }
        end
      end

      return items
    end,
    isOn = function(key)
      for _, pick in ipairs(Line() and Line().picks or {}) do
        if key == PickKey(pick) then
          return true
        end
      end

      return false
    end,
    set = function(key, on)
      local pick = PickOf(key)
      if on and M.PickOnOtherLine(spec.getLines(), slot, pick) then
        return
      end
      spec.setPicks(slot, PicksWith(Line(), key, on))
    end,
    summary = function()
      local names = {}
      for _, pick in ipairs(Line() and Line().picks or {}) do
        names[#names + 1] = Core.MailTargets.PickLabel(pick)
      end
      return table.concat(names, ", ")
    end,
  })

  local function BadGroups()
    return entry.state and entry.state.badGroups or {}
  end

  -- The last function keeps the hover while help tooltips are off, when it says why the list is red
  Options.AddTip(
    gets,
    nil,
    function()
      local bad = BadGroups()
      if #bad > 0 then
        return BAD_GROUPS .. "\n" .. table.concat(bad, "\n")
      end
      return PICKS_TIP
    end,
    M,
    nil,
    function() return #BadGroups() > 0 end
  )
  return gets
end

--- Check whether a line's character isn't one of the player's, as far as anyone knows
local function IsNotSeen(entry)
  return entry.state ~= nil and entry.state.characterWhy == "notSeen"
end

--- Add the character box's hover: why it's red, which shows with help tooltips off too, else what it's for
local function AddCharacterTip(frame, entry, anchor)
  Options.AddTip(
    frame,
    nil,
    function() return IsNotSeen(entry) and NOT_SEEN or CHARACTER_TIP end,
    M,
    anchor,
    function() return IsNotSeen(entry) end
  )
end

--[[
  Add a line's minus, which takes the line out. Names typed on other lines are saved with the same change, before the
  lines under this one move up. frame.removing keeps a box from saving on its own as it loses the focus.
]]
local function AddMinus(frame, spec, slot, box)
  local minus = Core.UI.GlyphButton(frame, LINE_MINUS_SIZE, function()
    return REMOVE_TIP
  end, M)

  minus.glyph:SetText("-")
  minus:SetPoint("LEFT", box, "RIGHT", LINE_MINUS_GAP, 0)
  minus:SetScript(
    "OnClick",
    Core.Guard(M, "removing a mail line", function()
      local typed = frame.TypedNames()
      frame.removing = true
      for _, other in ipairs(frame.lines) do
        if other.box:HasFocus() then
          other.box:ClearFocus()
        end
      end

      frame.removing = false
      spec.remove(slot, typed)
    end)
  )

  return minus
end

--[[
  Make the mail lines, in a frame of their own: "Send" and "To", then a line per character (the picks list, an arrow,
  the character box and a minus), and one empty line to add another. A good line's words turn green, and a bad side's
  turn red, with a hover that says why.

  spec.getLines(): the lines to show
  spec.setPicks(slot, picks) and spec.setName(slot, name): save one change
  spec.remove(slot, typed): take a line out. typed is { [slot] = name }, the names typed but not saved yet, which go in
    with the same change: a click doesn't take the focus from a box, and the lines under it move up
  spec.devName: what the dev tooltip calls a line

  Returns the frame. frame.Refresh() redraws it and sets its height, and frame.TypedNames() gives the names typed but
  not saved. frame.lines[slot] is { gets, arrow, box, minus, state, Saved, Typed }.
]]
local function CreateLines(parent, spec)
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetSize(
    GETS_WIDTH + 2 * LINE_ARROW_GAP + LINE_ARROW_SIZE + TARGET_CHARACTER_WIDTH + LINE_MINUS_GAP + LINE_MINUS_SIZE,
    LINE_HEADER_HEIGHT + LINE_HEIGHT
  )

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
      if entry.box:IsShown() and entry.Typed() ~= entry.Saved() then
        typed[slot] = entry.Typed()
      end
    end

    return typed
  end

  for slot = 1, MAX_TARGET_ROWS do
    local entry = {}
    local top = -LINE_HEADER_HEIGHT - (slot - 1) * LINE_HEIGHT

    local gets = CreatePicksList(frame, spec, slot, entry)
    gets:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, top)

    -- The arrow between the two boxes, so a line reads as a sentence
    local arrow = frame:CreateTexture(nil, "ARTWORK")
    Core.UI.SetIcon(arrow, "caretRight", "textDim")
    arrow:SetPoint("LEFT", gets, "RIGHT", LINE_ARROW_GAP, 0)

    local box = Core.UI.TextBox(frame, TARGET_CHARACTER_WIDTH, nil, M)
    Core.UI.SetDevName(box, spec.devName .. " " .. slot)
    box:SetPoint("LEFT", gets, "RIGHT", 2 * LINE_ARROW_GAP + LINE_ARROW_SIZE, 0)
    box:SetTextInsets(6, Options.PICK_ARROW_ROOM, 0, 0)
    Core.UI.SetHint(box, CHARACTER_BOX_HINT)

    local function Saved()
      local line = spec.getLines()[slot]
      return line and line.name or ""
    end

    local function Typed() return strtrim(box:GetText() or "") end
    local pickArrow = Options.PickArrow(box, M.TargetChoices, function(choice)
      box:SetText(choice)
      spec.setName(slot, choice)
    end, M, CHARACTER_HINT)

    AddCharacterTip(box, entry)
    AddCharacterTip(pickArrow, entry, box)
    box:SetScript("OnEnterPressed", function(self)
      self:ClearFocus() -- losing the focus saves it
    end)

    box:SetScript("OnEscapePressed", function(self)
      self:SetText(Saved())
      self:ClearFocus()
    end)

    --[[
      Saving redraws, and can add a line. So it waits until the click that took the focus is let go, or the button under
      the mouse would move away before its release. It checks again then, since a minus may have saved the name already.
    ]]
    local function SaveTyped()
      if not frame.removing and Typed() ~= Saved() then
        spec.setName(slot, Typed())
      end
    end

    box:SetScript(
      "OnEditFocusLost",
      Core.Guard(M, "picking who gets the mail", function()
        if frame.removing then
          return
        end
        Core.UI.AfterMouseUp(SaveTyped, M, "picking who gets the mail")
      end)
    )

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
        if not entry.box:HasFocus() then
          entry.box:SetText(entry.Saved())
        end

        entry.box.RefreshHint()
        entry.state = M.LineState(current[slot])
        Core.UI.SetTextRole(entry.gets, STATE_ROLES[entry.state.picks])
        Core.UI.SetTextRole(entry.box, STATE_ROLES[entry.state.character])
      end
    end

    frame:SetHeight(LINE_HEADER_HEIGHT + math.max(shownCount, 1) * LINE_HEIGHT)
  end

  return frame
end

--- Options page

--[[
  Add the top of the page's section under anchor: its header, which realm and faction the lines are for, and "Show junk
  items". Returns that checkbox's row, which the mail lines go under.
]]
local function AddWhoHeader(anchor)
  anchor = page:Header(anchor, WHO_HEADER)

  -- Every realm and faction has its own lines, and this says whose these are
  local realmLine = page:Text(anchor, "", "header", -8)
  page:Loader(function()
    realmLine:SetText(("For: %s%s|r"):format(Options.Code("value"), Core.RealmFaction()))
  end)

  page:TipOver(
    realmLine,
    nil,
    "Each realm and faction has its own mail lines. RoboTools uses the ones for the " .. "character you're on."
  )
  page.realmLine, page.whoHeader = realmLine, anchor
  anchor = realmLine

  -- Off by default: grey items never show at the mailbox then, not even in a picked group
  anchor = page:CheckRow(anchor, "Show junk items", function()
    return M.db.global.showJunk == true
  end, function(on)
    M.db.global.showJunk = on and true or false
  end, nil, { toggles = JUNK_TOGGLES, text = JUNK_TIP }, "global.showJunk")

  M.NormalizeTargets()
  return anchor
end

--- Get the saved row a line of the page shows, or nil past the last one
local function RowAt(slot)
  return Core.MailTargets.Rows()[slot]
end

--- Save a change to the lines: one blank line at the end, then the mailbox panel and the page redrawn
local function LinesChanged()
  M.NormalizeTargets()
  M.Refresh()
  page:Reload()
end

--- Add the mail lines under anchor. Each change is saved right away
local function AddPageLines(anchor)
  local lines = CreateLines(page.panel, {
    devName = "Mail line",
    getLines = function() return Core.MailTargets.Rows() end,
    setPicks = function(slot, picks)
      local row = RowAt(slot)
      if not row then
        return
      end

      row.picks = picks
      LinesChanged()
    end,
    setName = function(slot, name)
      local row = RowAt(slot)
      if row then
        row.name = strtrim(name or "")
      end
      LinesChanged()
    end,
    remove = function(slot, typed)
      local rows = M.CopyTargets()
      for typedSlot, name in pairs(typed) do
        if rows[typedSlot] then
          rows[typedSlot].name = name
        end
      end

      M.db.profile.targets = M.WithoutLine(rows, slot)
      LinesChanged()
    end,
  })

  lines:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -LINES_GAP)
  page.mailLines = lines
  page:Loader(function() lines.Refresh() end)
end

--- Build the settings page (M:OnEnable calls this)
function M.CreateOptions()
  page = Options.NewPage(M, {
    parent = S.page,
    onChange = function() M.Refresh() end,
  })
  M.optionsPage = page

  local description = page:Text(page.title, Options.ModuleLine(M), nil, -8)
  AddPageLines(AddWhoHeader(description))

  page:Register()

  -- The setup's page for RT Mail, whose tour step lights the section
  S.AddSetupStep(
    M,
    { WHO_HEADER },
    { [WHO_HEADER] = "Which character gets which items by mail. Leave it empty if you don't mail to alts." }
  )
end
