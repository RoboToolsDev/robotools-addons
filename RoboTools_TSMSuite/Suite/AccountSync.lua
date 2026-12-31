--[[
  Linked Accounts on the Suite's page: link the player's other WoW accounts, see how each one stands, and unlink. It's
  laid out like TSM's own Account Syncing. The player only ever reads "link", never "sync".
]]

local _, ns = ...
local Core = ns.Core
local UI, Options, AccountSync = Core.UI, Core.Options, Core.AccountSync
local S = ns.Suite
local LINKING = AccountSync.LINKING

local HEADER = "Linked Accounts"
local WHAT_IT_DOES = "TSM groups, mail lines, Equipment marks, levers and RT Tooltip's settings stay the same on every "
  .. "linked account."
local NO_ACCOUNTS = "No accounts linked yet."
local HINT = "Name of a character logged in on the other account"
local LINK_TIP = "On the other account, type this character's name."
local BOTH_SIDES = "Then do the same on your other account."
local REPLACES = "If that account is already linked to others, their settings replace this account's for good. You're "
  .. "asked before their TSM groups do."
local OWN_NAME = "That's the character you're on. Type one on your other account."
local LINK_BUTTON, CANCEL_BUTTON = "Link", "Cancel"
local BOX_WIDTH, LINK_WIDTH, CHOICE_WIDTH, CANCEL_WIDTH = 360, 80, 120, 80
local MAX_NAME = 100 -- letters in a character's name, realm included
local ROW_WIDTH = 600
local ROW_HEIGHT = Core.Theme.SIZE.tsmRow
local BUTTON_GAP, BUTTONS_ABOVE = 10, 8 -- between two buttons; over the row of them
local REFRESH_SECONDS = 1 -- how often the open page looks how the accounts stand
local LOOK_SECONDS = 20 -- how often it asks whether the other accounts are still in the game
local UNLINK_POPUP = "ROBOTOOLS_SUITE_UNLINK_ACCOUNT"
local LINK_POPUP = "ROBOTOOLS_SUITE_LINK_ACCOUNT"

--[[
  What each step of linking says, as { text, state }. {other} is the character typed, and {this} is the player's own.
  LINKED has none, since the account is in the list by then.
]]
local LINKING_LINES = {
  [LINKING.WAITING] = { text = "Now type {this} under Linked Accounts on {other}'s account.", state = "warn" },
  [LINKING.OFFLINE] = { text = "{other} isn't in the game. Log in there, then link again.", state = "bad" },
  [LINKING.CHOOSE] = {
    text = "Which account's settings and TSM groups should both use? The other one's settings are replaced for good. "
      .. "It's asked before its groups are.",
    state = "warn",
  },
  [LINKING.CHOOSE_THERE] = { text = "Now pick on {other}'s account whose settings both should use.", state = "warn" },
  [LINKING.JOINING] = { text = "Linking to {other}...", state = "warn" },
  [LINKING.TWO_LINKS] = {
    text = "Both accounts are already linked to others. Unlink one of them first.",
    state = "bad",
  },
  [LINKING.FAILED] = { text = "{other}'s account stopped answering. Link again on both accounts.", state = "bad" },
}

UI.CreateConfirm(
  UNLINK_POPUP,
  "Unlink %s?\n\nIt keeps its settings and groups, but changes no longer cross.",
  function(_, id)
    AccountSync.Unlink(id)

    -- Linking asked for this unlink, so its note goes
    local _, state = AccountSync.GetLinking()
    if state == LINKING.TWO_LINKS then
      AccountSync.StopLinking()
    end

    S.page:Reload()
  end,
  { accept = "Unlink", module = S, context = "unlinking an account" }
)

--- What the section says

local TOO_OLD = "%s's account has an older RoboTools. Update it there."

--- Get how a linked account stands: its words, their color, and the hover's
---@param account table
---@return string text
---@return "good"|"warn"|"bad" state
---@return string tip
local function GetAccountStatus(account)
  if account.isBarred then
    return "Not connected",
      "bad",
      "It doesn't know the character you're on. Log in on one it knows, or unlink it and link again."
  end

  if not account.character then
    return "Offline",
      "bad",
      "Not in the game, on another realm or faction, or held up in a fight. It catches up by itself."
  end

  if account.isUpToDate then
    local Crossing = Core.SharedGroups.Crossing
    if Crossing.IsTooOld(account.id) then
      return "Update needed", "bad", TOO_OLD:format(account.character)
    end

    if Crossing.HasOtherGroups(account.id) then
      return "Connected to " .. account.character, "warn", "It shares other TSM groups than this account."
    end

    if Crossing.IsBehind(account.id) then
      return "Updating " .. account.character, "warn", "TSM groups are on their way."
    end

    return "Connected to " .. account.character, "good", "Up to date"
  end

  if account.sideToUpdate == "here" then
    return "Update needed", "bad", "This account has an older RoboTools. Update it here."
  end

  if account.sideToUpdate == "there" then
    return "Update needed", "bad", TOO_OLD:format(account.character)
  end

  return "Updating " .. account.character, "warn", "Settings are on their way. They wait while you type, drag or fight."
end

--- Write an account's line: how it stands, then its characters, but for one it already named
local function WriteAccountLine(account, text, state)
  local GetCharacterKey = Core.Messages.GetCharacterKey
  local namedKey
  if account.character and text:find(account.character, 1, true) then
    namedKey = GetCharacterKey(account.character)
  end

  local names = {}
  for _, name in ipairs(account.characters) do
    if GetCharacterKey(name) ~= namedKey then
      names[#names + 1] = name
    end
  end

  local line = Options.GetCode(state) .. text .. "|r"
  if #names == 0 then
    return line
  end
  return line .. "  |  " .. table.concat(names, ", ")
end

--- Linked accounts

local function CreateUnlinkButton(row)
  local button = UI.CreateIconButton(row, Core.Theme.SIZE.button, "delete", nil, nil, S)
  button:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  UI.SetDevName(button, "Unlink account")
  button:SetScript(
    "OnClick",
    Core.Guard(S, "asking before unlinking an account", function()
      UI.ShowConfirm(UNLINK_POPUP, row.name, nil, row.id)
    end)
  )
  Options.AddTip(button, nil, "Unlink this account.", S)
  return button
end

local function CreateRowText(row)
  local text = Core.Theme.StyleText(row:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("LEFT", row, "LEFT", 0, 0)
  text:SetPoint("RIGHT", row.unlink, "LEFT", -BUTTON_GAP, 0)
  text:SetJustifyH("LEFT")
  text:SetWordWrap(false)
  return text
end

--- Make the frame over a row's line that shows why it stands so
local function CreateRowHover(row)
  local hover = CreateFrame("Frame", nil, row)
  hover:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
  hover:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -(Core.Theme.SIZE.button + BUTTON_GAP), 0)
  -- With the characters too, when they don't all fit on the line
  UI.AddTip(hover, {
    text = function()
      return UI.IsCut(row.text) and row.tip .. "\n\n" .. row.characters or row.tip
    end,
    data = true,
    module = S,
    context = "showing how an account stands",
  })
  return hover
end

--- Get a row of the list, made on the first ask: the line, and the trash can that unlinks
local function GetAccountRow(list, index)
  local row = list.rows[index]
  if row then
    return row
  end

  row = CreateFrame("Frame", nil, list)
  row:SetSize(ROW_WIDTH, ROW_HEIGHT)
  row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
  row.unlink = CreateUnlinkButton(row)
  row.text = CreateRowText(row)
  row.hover = CreateRowHover(row)
  list.rows[index] = row
  return row
end

--- Put a linked account on its row
local function ShowAccountRow(row, account)
  local text, state, tip = GetAccountStatus(account)
  local tipBefore, charactersBefore = row.tip, row.characters
  row.id, row.name, row.tip = account.id, account.character or account.characters[#account.characters], tip
  row.characters = table.concat(account.characters, ", ")
  row.text:SetText(WriteAccountLine(account, text, state))
  row:Show()

  -- The mouse may be on it, and its hover would go on saying how it stood before
  if row.tip ~= tipBefore or row.characters ~= charactersBefore then
    UI.RefreshTip(row.hover)
  end
end

--- Show a row for every other linked account. Returns the rows' texts
local function ShowAccountRows(list)
  local shownTexts, count = {}, 0
  for _, account in ipairs(AccountSync.GetAccounts()) do
    if not account.isThis then
      count = count + 1
      local row = GetAccountRow(list, count)
      ShowAccountRow(row, account)
      shownTexts[count] = row.text:GetText()
    end
  end

  for index = count + 1, #list.rows do list.rows[index]:Hide() end
  list:SetSize(ROW_WIDTH, math.max(1, count * ROW_HEIGHT))
  return shownTexts
end

--- Add the list of linked accounts, under the notes for when it's empty. Returns the list
local function AddAccounts(page, anchor)
  local endedNote = page:AddNote(anchor)
  local emptyLine = page:AddNote(endedNote)
  local list = CreateFrame("Frame", nil, page.panel)
  list:SetPoint("TOPLEFT", emptyLine, "BOTTOMLEFT", 0, -4)
  list.rows = {}
  page.accountList, page.endedNote, page.emptyLine = list, endedNote, emptyLine

  --- Show every linked account. Returns what it shows, as one text
  function page.RefreshAccounts()
    local shownTexts = ShowAccountRows(list)
    local isEmpty = #shownTexts == 0
    local endedText = isEmpty and S.LINK_ENDED_LINES[AccountSync.GetEndedReason()] or ""
    endedNote:Set(endedText, "warn")

    local emptyText = ""
    if isEmpty and endedText == "" then
      emptyText = NO_ACCOUNTS
    end

    emptyLine:Set(emptyText)
    return table.concat(shownTexts, "\n") .. endedText
  end

  return list
end

--- Linking an account

local function StartFromThisAccount()
  AccountSync.StartFrom(true)
end

local function StartFromOtherAccount()
  AccountSync.StartFrom(false)
end

--- Add the buttons under the note: whose settings to start from, and Cancel. With none of them it folds to nothing
local function AddButtons(page, box, note)
  local row = CreateFrame("Frame", nil, page.panel)
  row:SetSize(1, 1)
  row:SetPoint("TOPLEFT", note, "BOTTOMLEFT", 0, 0)

  -- From the box down to the buttons: what has to be in view when the question comes up
  local question = CreateFrame("Frame", nil, page.panel)
  question.rtAnchorOnly = true
  question:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
  question:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

  local function CreateButton(text, width, context, onClick)
    local button = Options.CreateSmallButton(row, text, width)
    button:SetScript(
      "OnClick",
      Core.Guard(S, context, function()
        onClick()
        page:Reload()
      end)
    )
    return button
  end

  local thisButton = CreateButton("", CHOICE_WIDTH, "starting from this account's settings", StartFromThisAccount)
  local otherButton =
    CreateButton("", CHOICE_WIDTH, "starting from the other account's settings", StartFromOtherAccount)
  local cancelButton = CreateButton(CANCEL_BUTTON, CANCEL_WIDTH, "stopping to link an account", AccountSync.StopLinking)

  thisButton:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -BUTTONS_ABOVE)
  otherButton:SetPoint("LEFT", thisButton, "RIGHT", BUTTON_GAP, 0)
  page.thisButton, page.otherButton, page.cancelButton = thisButton, otherButton, cancelButton
  page.linkQuestion = question

  --- Show the buttons that are needed, the two choices by their characters' names
  function row.Place(isChoosing, canCancel, thisCharacter, otherCharacter)
    thisButton:SetShown(isChoosing)
    otherButton:SetShown(isChoosing)
    if isChoosing then
      thisButton:SetText(thisCharacter)
      otherButton:SetText(otherCharacter)
      Options.FitButton(thisButton, CHOICE_WIDTH)
      Options.FitButton(otherButton, CHOICE_WIDTH)
    end

    cancelButton:SetShown(canCancel)
    cancelButton:ClearAllPoints()
    if isChoosing then
      cancelButton:SetPoint("LEFT", otherButton, "RIGHT", BUTTON_GAP, 0)
    else
      cancelButton:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -BUTTONS_ABOVE)
    end

    row:SetHeight(canCancel and BUTTONS_ABOVE + cancelButton:GetHeight() or 1)
  end

  return row
end

--- Add the name box and its Link button
local function AddNameBox(page, anchor)
  local box = UI.CreateTextBox(page.panel, BOX_WIDTH, nil, S)
  UI.SetDevName(box, "Character to link")
  box:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  box:SetMaxLetters(MAX_NAME)
  UI.SetHint(box, HINT)

  local linkButton = Options.CreateSmallButton(page.panel, LINK_BUTTON, LINK_WIDTH)
  linkButton:SetPoint("LEFT", box, "RIGHT", BUTTON_GAP, 0)

  Options.AddTip(box, nil, LINK_TIP, S)
  Options.AddTip(linkButton, nil, LINK_TIP, S)
  page.linkBox, page.linkButton = box, linkButton
end

--- Start linking to a character, or say it's the one you're on
local function LinkCharacter(page, name)
  local box = page.linkBox
  page.isOwnName = not AccountSync.LinkTo(name)
  if not page.isOwnName then
    box:SetText("")
    box.RefreshHint()
  end

  page:Reload()
end

-- A linked account can change your groups, and Send doesn't ask about its characters: a stranger could talk you into it
UI.CreateConfirm(
  LINK_POPUP,
  "Is %s your own character?\n\nTSM doesn't know it as yours on this realm and faction. Only link your own: a "
    .. "linked account can change your TSM groups and who your mail goes to.",
  function(_, name) LinkCharacter(S.page, name) end,
  { accept = "It's mine", module = S, context = "linking an account" }
)

--[[
  Link the typed character, after asking when TSM doesn't know it as yours. Only Enter and the button do, never a click
  elsewhere: linking can replace settings
]]
local function LinkTypedCharacter(page)
  local box = page.linkBox
  local name = strtrim((gsub(box:GetText() or "", "|", "")))
  if name == "" then
    return
  end

  box:ClearFocus()
  if AccountSync.IsOwnCharacter(name) then
    return LinkCharacter(page, name)
  end

  UI.ShowConfirm(LINK_POPUP, name, nil, name)
end

--- Make Enter and the Link button link the typed name
local function SetLinkingScripts(page)
  local function OnLinkPressed() LinkTypedCharacter(page) end

  local box = page.linkBox
  box:SetScript("OnEnterPressed", Core.Guard(S, "linking an account", OnLinkPressed))
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  box:SetScript("OnEditFocusGained", function() page.isOwnName = false end)
  page.linkButton:SetScript("OnClick", Core.Guard(S, "linking an account", OnLinkPressed))
end

--- Show what linking says now: the typed name won't do, or the line for its step
local function ShowLinkingNote(page, state, character)
  local line = LINKING_LINES[state]
  if page.isOwnName then
    page.linkNote:Set(OWN_NAME, "bad")
  elseif line then
    local names = { other = character, this = Core.GetOwnCharacterName() }
    page.linkNote:Set((line.text:gsub("{(%a+)}", names)), line.state)
  else
    page.linkNote:Set("")
  end
end

--- Show how the linking goes. Returns what it shows, as one text
local function RefreshLinking(page, buttons)
  local character, state = AccountSync.GetLinking()
  local hasLine = LINKING_LINES[state] ~= nil
  -- While it asks which settings to keep, neither account is linked yet, so the question says it all
  local isAsked = state == LINKING.CHOOSE or state == LINKING.CHOOSE_THERE
  page.bothSidesLine:Set(hasLine and "" or BOTH_SIDES)
  page.replacesLine:Set((AccountSync.IsLinked() or isAsked) and "" or REPLACES)
  ShowLinkingNote(page, state, character)

  local isChoosing = state == LINKING.CHOOSE and not page.isOwnName
  local canCancel = hasLine and not page.isOwnName
  buttons.Place(isChoosing, canCancel, Core.GetOwnCharacterName(), character)
  return ("%s %s %s %s"):format(
    tostring(character),
    tostring(state),
    tostring(page.isOwnName),
    tostring(AccountSync.IsLinked())
  )
end

--- Add the name box, the notes under it and their buttons. Returns the buttons' row
local function AddLinking(page, anchor)
  AddNameBox(page, anchor)
  local bothSidesLine = page:AddNote(page.linkBox, nil, nil, -8)
  local replacesLine = page:AddNote(bothSidesLine)
  local note = page:AddNote(replacesLine, nil, nil, -8)
  local buttons = AddButtons(page, page.linkBox, note)
  page.linkNote, page.bothSidesLine, page.replacesLine = note, bothSidesLine, replacesLine

  page.isOwnName = false -- the name typed last was the player's own character
  SetLinkingScripts(page)

  function page.RefreshLinking() return RefreshLinking(page, buttons) end

  return buttons
end

--- Keep the section as things stand, each time the page loads and while it's open
local function AddRefresh(page)
  local lastShownText -- it's only laid out again when that changes
  local wasAsking = false

  local function RefreshSection()
    local shownText = table.concat({ page.RefreshAccounts(), page.RefreshGroups(), page.RefreshLinking() }, "\n")
    if shownText ~= lastShownText then
      page:LayoutAgain()
    end

    lastShownText = shownText
    local isAsking = page.thisButton:IsShown()

    -- Only scroll once it has its new layout
    if isAsking and not wasAsking then
      page:ScrollToRow(page.linkQuestion)
    end

    wasAsking = isAsking
  end

  page:AddLoader(RefreshSection)

  -- Nothing tells the page when an account comes, goes or answers, so it looks while it's open
  local nextLookAt = 0
  page.accountWatch = CreateFrame("Frame", nil, page.outer)
  UI.Throttle(page.accountWatch, REFRESH_SECONDS, function()
    if Core.GetNow() >= nextLookAt then
      nextLookAt = Core.GetNow() + LOOK_SECONDS
      AccountSync.LookNow()
    end

    RefreshSection()
  end, S, "showing how your accounts stand")
end

--- Add the section to the Suite's page. Returns the anchor for what comes next
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function S.AddLinkedAccounts(page, anchor)
  anchor = page:AddHeader(anchor, HEADER)
  anchor = page:AddText(anchor, WHAT_IT_DOES)
  anchor = AddAccounts(page, anchor)
  anchor = S.AddSharedGroups(page, anchor)
  anchor = AddLinking(page, anchor)
  AddRefresh(page)
  return anchor
end
