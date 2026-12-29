--[[
  Linked Accounts on the Suite's page: link the player's other WoW accounts, see how each one stands, and unlink. It's
  laid out like TSM's own Account Syncing. The player only ever reads "link", never "sync".
]]

local _, ns = ...
local Core = ns.Core
local UI, Options, AccountSync = Core.UI, Core.Options, Core.AccountSync
local S = ns.Suite

local HEADER = "Linked Accounts"
local WHAT_IT_DOES = "Mail lines, Equipment marks, levers and RT Tooltip's settings stay the same on every linked "
  .. "account."
local NO_ACCOUNTS = "No accounts linked yet."
local HINT = "Name of a character logged in on the other account"
local LINK_TIP = "On the other account, type this character's name."
local BOTH_SIDES = "Then do the same on your other account."
local REPLACES = "If that account is already linked to others, their settings replace this account's for good."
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
UI.CreateConfirm(UNLINK_POPUP, "Unlink %s?\n\nIt keeps its settings, but changes no longer cross.", function(_, id)
  AccountSync.Unlink(id)

  -- Linking asked for this unlink, so its note goes
  local _, state = AccountSync.GetLinking()
  if state == AccountSync.LINKING.TWO_LINKS then
    AccountSync.StopLinking()
  end

  S.page:Reload()
end, { accept = "Unlink", module = S, context = "unlinking an account" })

--- What the section says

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
  elseif not account.character then
    return "Offline",
      "bad",
      "Not in the game, on another realm or faction, or held up in a fight. It catches up by itself."
  elseif account.isUpToDate then
    return "Connected to " .. account.character, "good", "Up to date"
  elseif account.needsUpdate == "here" then
    return "Update needed", "bad", "This account has an older RoboTools. Update it here."
  elseif account.needsUpdate == "there" then
    return "Update needed", "bad", ("%s's account has an older RoboTools. Update it there."):format(account.character)
  end

  return "Updating " .. account.character, "warn", "Settings are on their way. They wait while you type, drag or fight."
end

--- Write an account's line: how it stands, then its characters, but for one it already named
local function WriteAccountLine(account, text, state)
  local GetCharacterKey = Core.Messages.GetCharacterKey
  local isNamed = account.character and text:find(account.character, 1, true)
  local namedCharacter = isNamed and GetCharacterKey(account.character)

  local names = {}
  for _, name in ipairs(account.characters) do
    if GetCharacterKey(name) ~= namedCharacter then
      names[#names + 1] = name
    end
  end

  local line = Options.GetCode(state) .. text .. "|r"
  return #names > 0 and line .. "  |  " .. table.concat(names, ", ") or line
end

local LINKING = AccountSync.LINKING

--[[
  What each step of linking says, as { text, state }. {other} is the character typed, and {this} is the player's own.
  LINKED has none, since the account is in the list by then.
]]
local LINKING_LINES = {
  [LINKING.WAITING] = { "Now type {this} under Linked Accounts on {other}'s account.", "warn" },
  [LINKING.OFFLINE] = { "{other} isn't in the game. Log in there, then link again.", "bad" },
  [LINKING.CHOOSE] = { "Which account's settings should both use? The other one's are replaced for good.", "warn" },
  [LINKING.CHOOSE_THERE] = { "Now pick on {other}'s account whose settings both should use.", "warn" },
  [LINKING.JOINING] = { "Linking to {other}...", "warn" },
  [LINKING.TWO_LINKS] = { "Both accounts are already linked to others. Unlink one of them first.", "bad" },
  [LINKING.FAILED] = { "{other}'s account stopped answering. Link again on both accounts.", "bad" },
}

--- Linked accounts

--- Get a row of the list, made on the first ask: the line, and the trash can that unlinks
local function GetAccountRow(list, index)
  local row = list.rows[index]
  if row then
    return row
  end

  row = CreateFrame("Frame", nil, list)
  row:SetSize(ROW_WIDTH, ROW_HEIGHT)
  row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
  row.unlink = UI.CreateIconButton(row, Core.Theme.SIZE.button, "delete", nil, nil, S)
  row.unlink:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  UI.SetDevName(row.unlink, "Unlink account")
  row.unlink:SetScript(
    "OnClick",
    Core.Guard(S, "asking before unlinking an account", function()
      UI.ShowConfirm(UNLINK_POPUP, row.name, nil, row.id)
    end)
  )
  Options.AddTip(row.unlink, nil, "Unlink this account.", S)

  row.text = Core.Theme.StyleText(row:CreateFontString(nil, "ARTWORK"), "text")
  row.text:SetPoint("LEFT", row, "LEFT", 0, 0)
  row.text:SetPoint("RIGHT", row.unlink, "LEFT", -BUTTON_GAP, 0)
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)

  row.hover = CreateFrame("Frame", nil, row)
  row.hover:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
  row.hover:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -(Core.Theme.SIZE.button + BUTTON_GAP), 0)
  -- With the characters too, when they don't all fit on the line
  UI.AddTip(row.hover, {
    text = function()
      return UI.IsCut(row.text) and row.tip .. "\n\n" .. row.characters or row.tip
    end,
    data = true,
    module = S,
    context = "showing how an account stands",
  })
  list.rows[index] = row
  return row
end

local function AddAccounts(page, anchor)
  local endedNote = page:AddNote(anchor)
  local emptyLine = page:AddNote(endedNote)
  local list = CreateFrame("Frame", nil, page.panel)
  list:SetPoint("TOPLEFT", emptyLine, "BOTTOMLEFT", 0, -4)
  list.rows = {}
  page.accountList, page.endedNote, page.emptyLine = list, endedNote, emptyLine

  --- Show every linked account. Gives what it shows, as one text
  function page.RefreshAccounts()
    local shownTexts, count = {}, 0
    for _, account in ipairs(AccountSync.GetAccounts()) do
      if not account.isThis then
        count = count + 1
        local row = GetAccountRow(list, count)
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

        shownTexts[count] = row.text:GetText()
      end
    end

    for index = count + 1, #list.rows do list.rows[index]:Hide() end
    list:SetSize(ROW_WIDTH, math.max(1, count * ROW_HEIGHT))
    local endedText = count == 0 and S.LINK_ENDED_LINES[AccountSync.GetEndedReason()] or ""
    endedNote:Set(endedText, "warn")
    emptyLine:Set(count == 0 and endedText == "" and NO_ACCOUNTS or "")
    return table.concat(shownTexts, "\n") .. endedText
  end

  return list
end

--- Linking an account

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

  local function Pick(keepOwnSettings)
    return function() AccountSync.StartFrom(keepOwnSettings) end
  end

  local thisButton = CreateButton("", CHOICE_WIDTH, "starting from this account's settings", Pick(true))
  local otherButton = CreateButton("", CHOICE_WIDTH, "starting from the other account's settings", Pick(false))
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

local function AddLinking(page, anchor)
  local box = UI.CreateTextBox(page.panel, BOX_WIDTH, nil, S)
  UI.SetDevName(box, "Character to link")
  box:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  box:SetMaxLetters(MAX_NAME)
  UI.SetHint(box, HINT)
  local linkButton = Options.CreateSmallButton(page.panel, LINK_BUTTON, LINK_WIDTH)
  linkButton:SetPoint("LEFT", box, "RIGHT", BUTTON_GAP, 0)
  Options.AddTip(box, nil, LINK_TIP, S)
  Options.AddTip(linkButton, nil, LINK_TIP, S)

  local bothSidesLine = page:AddNote(box, nil, nil, -8)
  local replacesLine = page:AddNote(bothSidesLine)
  local note = page:AddNote(replacesLine, nil, nil, -8)
  local buttons = AddButtons(page, box, note)

  local isOwnName = false
  --- Link the typed character. Only Enter and the button do, never a click elsewhere: linking can replace settings
  local function LinkTypedCharacter()
    local name = strtrim((gsub(box:GetText() or "", "|", "")))
    if name == "" then
      return
    end

    isOwnName = not AccountSync.LinkTo(name)
    if not isOwnName then
      box:SetText("")
      box.RefreshHint()
    end

    box:ClearFocus()
    page:Reload()
  end

  box:SetScript("OnEnterPressed", Core.Guard(S, "linking an account", LinkTypedCharacter))
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  box:SetScript("OnEditFocusGained", function() isOwnName = false end)
  linkButton:SetScript("OnClick", Core.Guard(S, "linking an account", LinkTypedCharacter))
  page.linkBox, page.linkButton, page.linkNote = box, linkButton, note
  page.bothSidesLine, page.replacesLine = bothSidesLine, replacesLine

  --- Show how the linking goes. Gives what it shows, as one text
  function page.RefreshLinking()
    local character, state = AccountSync.GetLinking()
    local line = LINKING_LINES[state]
    -- While it asks which settings to keep, neither account is linked yet, so the question says it all
    local isAsked = state == LINKING.CHOOSE or state == LINKING.CHOOSE_THERE
    bothSidesLine:Set(line and "" or BOTH_SIDES)
    replacesLine:Set((AccountSync.IsLinked() or isAsked) and "" or REPLACES)
    if isOwnName then
      note:Set(OWN_NAME, "bad")
    elseif line then
      local names = { other = character, this = Core.GetCharacterKey() }
      note:Set((line[1]:gsub("{(%a+)}", names)), line[2])
    else
      note:Set("")
    end

    local isChoosing, canCancel = state == LINKING.CHOOSE and not isOwnName, line ~= nil and not isOwnName
    buttons.Place(isChoosing, canCancel, Core.GetCharacterKey(), character)
    return ("%s %s %s %s"):format(
      tostring(character),
      tostring(state),
      tostring(isOwnName),
      tostring(AccountSync.IsLinked())
    )
  end

  return buttons
end

--- Add the section to the Suite's page. Gives the anchor for what comes next
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function S.AddLinkedAccounts(page, anchor)
  anchor = page:AddHeader(anchor, HEADER)
  anchor = page:AddText(anchor, WHAT_IT_DOES)
  anchor = AddAccounts(page, anchor)
  anchor = AddLinking(page, anchor)

  local lastShown -- what it showed last, since it's only laid out again when that changes
  local wasAsking = false
  local function Refresh()
    local now = page.RefreshAccounts() .. "\n" .. page.RefreshLinking()
    if now ~= lastShown then
      page:LayoutAgain()
    end

    lastShown = now
    local isAsking = page.thisButton:IsShown()

    -- Only scroll once it has its new layout
    if isAsking and not wasAsking then
      page:ScrollToRow(page.linkQuestion)
    end

    wasAsking = isAsking
  end

  page:AddLoader(Refresh)
  -- Nothing tells the page when an account comes, goes or answers, so it looks while it's open
  local lookAt = 0
  page.accountWatch = CreateFrame("Frame", nil, page.outer)
  UI.Throttle(page.accountWatch, REFRESH_SECONDS, function()
    if Core.GetNow() >= lookAt then
      lookAt = Core.GetNow() + LOOK_SECONDS
      AccountSync.LookNow()
    end
    Refresh()
  end, S, "showing how your accounts stand")

  return anchor
end
