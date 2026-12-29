--- RT Mail: options page

local _, ns = ...
local Core, M, S = ns.Core, ns.RTMail, ns.Suite
local Options = Core.Options
local MAX_TARGET_ROWS = 6 -- how many mail lines the page has room for

-- A line reads like a sentence: Send [Item Groups] > To [Character]
local GETS_WIDTH = 230 -- a line's picks list
local TARGET_CHARACTER_WIDTH = 200 -- its character box
local LINE_ARROW_GAP = 4 -- on both sides of the arrow between the two boxes
local LINE_ARROW_SIZE = 14 -- the arrow's room between the two boxes
local LINE_MINUS_GAP = 6 -- the character box to the line's minus
local LINE_MINUS_SIZE = 18
local LINE_HEIGHT = 26 -- one line: its boxes and the gap to the next
local LINE_HEADER_HEIGHT = 18 -- the "Send" and "To" headers over the first line
local LINES_GAP = 12 -- the checkbox above to those headers

-- The pick list has only characters TSM has seen: the game can't list an account's characters
local CHARACTER_HINT = "Only characters you've logged into first show here.\nOr type the name."
local SEND_HEADER, TO_HEADER = "Send", "To"

local WHO_HEADER = "Mail Routing" -- the tour's RT Mail step lights it
local PICKS_HINT, CHARACTER_BOX_HINT = "Item Groups", "Character" -- the gray words in the two empty boxes
local PICKS_TIP = "Pick the groups to send."
local CHARACTER_TIP = "Pick or type a character."
local BAD_GROUPS = "Invalid group(s):" -- then their names, one a line
local NOT_SEEN = "This might not be your character. Double check spelling."
local REMOVE_TIP = "Remove row"

-- "Show junk items": its tip's title is "Enable" or "Disable" and these words
local JUNK_TOGGLES = "junk items in RT Mail"
local JUNK_TIP = "Grey items. While off, they never show at the mailbox."

-- A side's state (M.GetLineState) and the color of its words
local STATE_ROLES = { good = "positive", bad = "negative" }

local page

-- An optional step of Getting started, done once someone gets mail on this realm and faction
S.AddGettingStartedStep(M, "Set who gets your mail", function()
  return M.IsSetUp(M.db.profile)
end, function()
  if page then
    page:Open()
  end
end, 2, { optional = true })

--- The mail lines

--- A pick's key in the list: "role:ah" for a Suggest group, saved by its job, and "group:Sell`Mats" for any other
local function GetRolePickKey(role)
  return "role:" .. role
end

local function GetGroupPickKey(path)
  return "group:" .. tostring(path)
end

local function GetPickKey(pick)
  return pick.role and GetRolePickKey(pick.role) or GetGroupPickKey(pick.group)
end

--- Turn a list key back into its pick
local function BuildPick(key)
  local kind, value = key:match("^(%a+):(.+)$")
  return kind == "role" and { role = value } or { group = value }
end

--- List a line's picks with one ticked or unticked. A group an older version let a line pick twice goes in one click
local function BuildPicks(row, key, on)
  local untickedID = not on and Core.MailTargets.GetPickID(BuildPick(key))
  local picks = {}
  for _, pick in ipairs(row and row.picks or {}) do
    local samePick = untickedID and Core.MailTargets.GetPickID(pick) == untickedID
    if GetPickKey(pick) ~= key and not samePick then
      picks[#picks + 1] = { role = pick.role, group = pick.group }
    end
  end

  if on then
    picks[#picks + 1] = BuildPick(key)
  end

  return picks
end

--- Check whether a line shows, so there's one empty line at a time to fill in
local function IsLineShown(rows, slot)
  if rows[slot] == nil then
    return false
  end

  for earlierSlot = 1, slot - 1 do
    if (rows[earlierSlot].name or "") == "" then
      return false
    end
  end

  return true
end

--- Make a line's picks list, without the groups another line picks
local function CreatePicksList(parent, spec, slot, entry)
  local function GetLine() return spec.getLines()[slot] end
  local gets = Core.UI.CreateDropdown(parent, {

    width = GETS_WIDTH,
    module = M,
    multi = true,
    dimPlaceholder = true,
    textRole = "text",
    placeholder = PICKS_HINT,
    context = "picking which items a character gets",
    items = function()
      local items, offeredIDs = {}, {}

      -- This line's picks by GetPickID, since a group shows under the key it was saved with
      local ownPicks = {}
      for _, pick in ipairs(GetLine() and GetLine().picks or {}) do
        ownPicks[Core.MailTargets.GetPickID(pick)] = pick
      end

      for _, choice in ipairs(M.GetGroupChoices()) do
        local choicePick = Core.MailTargets.BuildGroupPick(choice.path)
        local pickId = Core.MailTargets.GetPickID(choicePick)
        if
          not offeredIDs[pickId]
          and not choice.mailsNothing
          and not M.IsPickOnOtherLine(spec.getLines(), slot, choicePick)
        then
          offeredIDs[pickId] = true
          local pick = ownPicks[pickId]
          items[#items + 1] = { key = GetPickKey(pick or choicePick), label = choice.label }
        end
      end

      -- The rest of its picks: a group TSM doesn't have, or one another line has too (an older version let it)
      for _, pick in ipairs(GetLine() and GetLine().picks or {}) do
        if not offeredIDs[Core.MailTargets.GetPickID(pick)] then
          offeredIDs[Core.MailTargets.GetPickID(pick)] = true
          items[#items + 1] = { key = GetPickKey(pick), label = Core.MailTargets.GetPickLabel(pick) }
        end
      end

      return items
    end,
    isOn = function(key)
      for _, pick in ipairs(GetLine() and GetLine().picks or {}) do
        if key == GetPickKey(pick) then
          return true
        end
      end

      return false
    end,
    set = function(key, on)
      local pick = BuildPick(key)
      if on and M.IsPickOnOtherLine(spec.getLines(), slot, pick) then
        return
      end
      spec.setPicks(slot, BuildPicks(GetLine(), key, on))
    end,
    summary = function()
      local names = {}
      for _, pick in ipairs(GetLine() and GetLine().picks or {}) do
        names[#names + 1] = Core.MailTargets.GetPickLabel(pick)
      end
      return table.concat(names, ", ")
    end,
  })

  local function GetBadGroups()
    return entry.state and entry.state.badGroups or {}
  end

  -- The last function keeps the hover while help tooltips are off, when it says why the list is red
  Options.AddTip(
    gets,
    nil,
    function()
      local badGroups = GetBadGroups()
      if #badGroups > 0 then
        return BAD_GROUPS .. "\n" .. table.concat(badGroups, "\n")
      end
      return PICKS_TIP
    end,
    M,
    nil,
    function() return #GetBadGroups() > 0 end
  )
  return gets
end

--- Check whether a line's character isn't one of the player's, as far as anyone knows
local function IsNotSeen(entry)
  return entry.state ~= nil and entry.state.characterWhy == "notSeen"
end

--- Add the character box's hover: why it's red, else what it's for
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

--- Add a line's minus. Names typed on other lines are saved with the same change, before the lines under it move up
local function AddMinus(frame, spec, slot, box)
  local minus = Core.UI.CreateGlyphButton(frame, LINE_MINUS_SIZE, function()
    return REMOVE_TIP
  end, M)

  minus.glyph:SetText("-")
  minus:SetPoint("LEFT", box, "RIGHT", LINE_MINUS_GAP, 0)
  minus:SetScript(
    "OnClick",
    Core.Guard(M, "removing a mail line", function()
      local typedNames = frame.GetTypedNames()
      frame.removing = true -- else losing the focus saves that box by itself, which can move the lines
      for _, otherEntry in ipairs(frame.lines) do
        if otherEntry.box:HasFocus() then
          otherEntry.box:ClearFocus()
        end
      end

      frame.removing = false
      spec.remove(slot, typedNames)
    end)
  )

  return minus
end

--[[
  Make the mail lines: "Send" and "To", then a line per character and one empty line to add another
  spec.getLines(): the lines to show
  spec.setPicks(slot, picks) and spec.setName(slot, name): save one change
  spec.remove(slot, typed): take a line out. typed is { [slot] = name }, the names typed but not saved yet
  spec.devName: what the dev tooltip calls a line
]]
local function CreateLines(parent, spec)
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetSize(
    GETS_WIDTH + 2 * LINE_ARROW_GAP + LINE_ARROW_SIZE + TARGET_CHARACTER_WIDTH + LINE_MINUS_GAP + LINE_MINUS_SIZE,
    LINE_HEADER_HEIGHT + LINE_HEIGHT
  )

  local sendHeader = Core.Theme.StyleText(frame:CreateFontString(nil, "ARTWORK"), "dim")
  sendHeader:SetPoint("TOPLEFT", frame, "TOPLEFT", 2, 0)
  sendHeader:SetText(SEND_HEADER)

  local toHeader = Core.Theme.StyleText(frame:CreateFontString(nil, "ARTWORK"), "dim")
  toHeader:SetPoint("TOPLEFT", frame, "TOPLEFT", GETS_WIDTH + 2 * LINE_ARROW_GAP + LINE_ARROW_SIZE + 2, 0)
  toHeader:SetText(TO_HEADER)

  frame.sendHeader, frame.toHeader = sendHeader, toHeader

  local lines = {}

  frame.lines = lines

  function frame.GetTypedNames()
    local typedNames = {}
    for slot, entry in ipairs(lines) do
      if entry.box:IsShown() and entry.GetTypedName() ~= entry.GetSavedName() then
        typedNames[slot] = entry.GetTypedName()
      end
    end

    return typedNames
  end

  for slot = 1, MAX_TARGET_ROWS do
    local entry = {}
    local top = -LINE_HEADER_HEIGHT - (slot - 1) * LINE_HEIGHT

    local gets = CreatePicksList(frame, spec, slot, entry)
    gets:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, top)

    local arrow = frame:CreateTexture(nil, "ARTWORK")
    Core.UI.SetIcon(arrow, "caretRight", "textDim")
    arrow:SetPoint("LEFT", gets, "RIGHT", LINE_ARROW_GAP, 0)

    local box = Core.UI.CreateTextBox(frame, TARGET_CHARACTER_WIDTH, nil, M)
    Core.UI.SetDevName(box, spec.devName .. " " .. slot)
    box:SetPoint("LEFT", gets, "RIGHT", 2 * LINE_ARROW_GAP + LINE_ARROW_SIZE, 0)
    box:SetTextInsets(6, Options.PICK_ARROW_ROOM, 0, 0)
    Core.UI.SetHint(box, CHARACTER_BOX_HINT)

    local function GetSavedName()
      local line = spec.getLines()[slot]
      return line and line.name or ""
    end

    local function GetTypedName() return strtrim(box:GetText() or "") end
    local pickArrow = Options.AddPickArrow(box, M.GetTargetChoices, function(choice)
      box:SetText(choice)
      spec.setName(slot, choice)
    end, M, CHARACTER_HINT)

    AddCharacterTip(box, entry)
    AddCharacterTip(pickArrow, entry, box)
    box:SetScript("OnEnterPressed", function(self)
      self:ClearFocus() -- losing the focus saves it
    end)

    box:SetScript("OnEscapePressed", function(self)
      self:SetText(GetSavedName())
      self:ClearFocus()
    end)

    --[[
      Saving can add a line, which would move the button under the mouse away before its release. So it waits until the
      click that took the focus is let go, and checks again, since a minus may have saved the name already.
    ]]
    local function SaveTyped()
      if not frame.removing and GetTypedName() ~= GetSavedName() then
        spec.setName(slot, GetTypedName())
      end
    end

    box:SetScript(
      "OnEditFocusLost",
      Core.Guard(M, "picking who gets the mail", function()
        if frame.removing then
          return
        end
        Core.UI.RunAfterMouseUp(SaveTyped, M, "picking who gets the mail")
      end)
    )

    local minus = AddMinus(frame, spec, slot, box)

    entry.gets, entry.arrow, entry.box, entry.minus, entry.GetSavedName, entry.GetTypedName =
      gets, arrow, box, minus, GetSavedName, GetTypedName
    lines[slot] = entry
  end

  function frame.Refresh()
    local currentLines, shownCount = spec.getLines(), 0
    for slot, entry in ipairs(lines) do
      local isShown = IsLineShown(currentLines, slot)
      entry.gets:SetShown(isShown)
      entry.arrow:SetShown(isShown)
      entry.box:SetShown(isShown)
      entry.minus:SetShown(isShown and not Core.MailTargets.IsBlank(currentLines[slot]))
      if isShown then
        shownCount = slot
        entry.gets:Refresh()
        if not entry.box:HasFocus() then
          entry.box:SetText(entry.GetSavedName())
        end

        entry.box.RefreshHint()
        entry.state = M.GetLineState(currentLines[slot])
        Core.UI.SetTextRole(entry.gets, STATE_ROLES[entry.state.picks])
        Core.UI.SetTextRole(entry.box, STATE_ROLES[entry.state.character])
      end
    end

    frame:SetHeight(LINE_HEADER_HEIGHT + math.max(shownCount, 1) * LINE_HEIGHT)
  end

  return frame
end

--- Options page

--- Add the top of the page's section: its header, whose lines these are, and "Show junk items"
local function AddWhoHeader(anchor)
  anchor = page:AddHeader(anchor, WHO_HEADER)

  local realmLine = page:AddText(anchor, "", "header", -8)
  page:AddLoader(function()
    realmLine:SetText(("For: %s%s|r"):format(Options.GetCode("value"), Core.GetRealmFaction()))
  end)

  page:AddTextTip(
    realmLine,
    nil,
    "Each realm and faction has its own mail lines. RoboTools uses the ones for the " .. "character you're on."
  )
  page.realmLine, page.whoHeader = realmLine, anchor
  anchor = realmLine

  -- Off by default: grey items never show at the mailbox then, not even in a picked group
  anchor = page:AddCheckRow(anchor, "Show junk items", function()
    return M.db.global.showJunk == true
  end, function(on)
    M.db.global.showJunk = on and true or false
  end, nil, { toggles = JUNK_TOGGLES, text = JUNK_TIP }, "global.showJunk")

  M.NormalizeTargets()
  return anchor
end

--- Get the saved row a line of the page shows
local function GetRowAt(slot)
  return Core.MailTargets.GetRows()[slot]
end

--- Save a change to the lines, and redraw the mailbox panel and the page
local function OnLinesChanged()
  M.NormalizeTargets()
  M.Refresh()
  page:Reload()
end

--- Add the mail lines under anchor
local function AddPageLines(anchor)
  local lines = CreateLines(page.panel, {
    devName = "Mail line",
    getLines = function() return Core.MailTargets.GetRows() end,
    setPicks = function(slot, picks)
      local row = GetRowAt(slot)
      if not row then
        return
      end

      row.picks = picks
      OnLinesChanged()
    end,
    setName = function(slot, name)
      local row = GetRowAt(slot)
      if row then
        row.name = strtrim(name or "")
      end
      OnLinesChanged()
    end,
    remove = function(slot, typedNames)
      local rows = M.CopyTargets()
      for typedSlot, name in pairs(typedNames) do
        if rows[typedSlot] then
          rows[typedSlot].name = name
        end
      end

      M.db.profile.targets = M.CopyWithoutLine(rows, slot)
      OnLinesChanged()
    end,
  })

  lines:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -LINES_GAP)
  page.mailLines = lines
  page:AddLoader(function() lines.Refresh() end)
end

--- Build the settings page
function M.CreateOptions()
  page = Options.NewPage(M, {
    parent = S.page,
    onChange = function() M.Refresh() end,
  })
  M.optionsPage = page

  local description = page:AddText(page.title, Options.GetModuleLine(M), nil, -8)
  AddPageLines(AddWhoHeader(description))

  page:Register()

  -- RT Mail's step in the setup tour, which lights the section
  S.AddSetupStep(
    M,
    { WHO_HEADER },
    { [WHO_HEADER] = "Which character gets which items by mail. Leave it empty if you don't mail to alts." }
  )
end
