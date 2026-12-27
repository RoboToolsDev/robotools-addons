-- The Suite, part of Suite.lua: the Account Sync page, under the Suite's. The player links their other WoW accounts
-- here, sees whether each one is in sync, and unlinks. Laid out like TSM's own Account Syncing: one line per account,
-- green while it is in sync, amber while settings are on their way, red when they can't cross, and why on hover. What
-- linking does is Core.AccountSync's. Loads after Suite/Options.lua; S.CreateOptions there calls
-- S.CreateAccountSyncPage.

local _, ns = ...
local Core = ns.Core
local UI, Options, AccountSync = Core.UI, Core.Options, Core.AccountSync
local S = ns.Suite

local PAGE_TITLE = "Account Sync"
local PAGE_LINE = "Mail lines, Equipment marks, levers and RT Tooltip's settings stay the same on every linked account."
local NO_ACCOUNTS = "No accounts linked yet."
local HINT = "Name of a character logged in on the other account"
local LINK_TIP = "Do the same on the other account, with this character's name."
local REPLACES = "If that account is already linked to others, their settings replace this account's for good."
local OWN_NAME = "That's the character you're on. Type one on your other account."
local LINK_BUTTON, THIS_ACCOUNT, CANCEL_BUTTON = "Link", "This Account", "Cancel"
local BOX_WIDTH, LINK_WIDTH, CHOICE_WIDTH, CANCEL_WIDTH = 360, 80, 120, 80
local MAX_NAME = 100 -- letters in a character's name, realm included
local ROW_WIDTH = 600
local ROW_HEIGHT = Core.Theme.SIZE.tsmRow
local BUTTON_GAP = 10
local REFRESH_SECONDS = 1 -- how often the open page looks how things stand
local LOOK_SECONDS = 20 -- how often it asks whether the other accounts are still in the game

local UNLINK_POPUP = "ROBOTOOLS_SUITE_UNLINK_ACCOUNT"
UI.Confirm(UNLINK_POPUP, "Unlink %s?\n\nIt keeps its settings, but changes no longer cross.", function(_, id)
  AccountSync.Unlink(id)
  local _, state = AccountSync.Linking()
  if state == AccountSync.LINKING.TWO_LINKS then AccountSync.StopLinking() end -- (it asked for this)
  S.accountSyncPage:Reload()
end, { accept = "Unlink", module = S, context = "unlinking an account" })

-- ============================================================================
-- What the page says
-- ============================================================================

-- How one linked account stands (one of AccountSync.Accounts): its words, their color, and the hover's
---@param account table
---@return string text
---@return "good"|"warn"|"bad" state
---@return string tip
local function StatusOf(account)
  if account.isBarred then
    return "Not connected", "bad",
      "It doesn't know the character you're on. Log in on one it knows, or unlink it and link again."
  elseif not account.character then
    return "Offline", "bad",
      "Not in the game, on another realm or faction, or held up in a fight. It catches up by itself."
  elseif account.isUpToDate then
    return "Connected to " .. account.character, "good", "Up to date"
  elseif account.needsUpdate == "here" then
    return "Update needed", "bad", "This account has an older RoboTools. Update it here."
  elseif account.needsUpdate == "there" then
    return "Update needed", "bad", ("%s's account has an older RoboTools. Update it there."):format(account.character)
  end
  return "Updating " .. account.character, "warn",
    "Settings are on their way. They wait while you type, drag or fight."
end

-- What the page says of the linking under way, by AccountSync.LINKING: { text, state }. {other} = the character typed,
-- {this} = the one the player is on. Once linked it says nothing: the account is in the list.
local LINKING = AccountSync.LINKING
local LINKING_LINES = {
  [LINKING.WAITING] = { "Now type {this} on {other}'s Account Sync page.", "warn" },
  [LINKING.OFFLINE] = { "{other} isn't in the game. Log in there, then link again.", "bad" },
  [LINKING.CHOOSE] = { "Which account's settings should both use? The other one's are replaced for good.", "warn" },
  [LINKING.CHOOSE_THERE] = { "Now pick on {other}'s account whose settings both should use.", "warn" },
  [LINKING.JOINING] = { "Linking to {other}...", "warn" },
  [LINKING.TWO_LINKS] = { "Both accounts are already linked to others. Unlink one of them first.", "bad" },
  [LINKING.FAILED] = { "{other}'s account stopped answering. Link again on both accounts.", "bad" },
}

-- ============================================================================
-- Linked accounts
-- ============================================================================

-- The list's index-th row: the line (hover: why), and the trash can that unlinks, as in TSM
local function AccountRow(list, index)
  local row = list.rows[index]
  if row then return row end
  row = CreateFrame("Frame", nil, list)
  row:SetSize(ROW_WIDTH, ROW_HEIGHT)
  row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
  row.unlink = UI.IconButton(row, Core.Theme.SIZE.button, "delete", nil, nil, S)
  row.unlink:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  UI.SetDevName(row.unlink, "Unlink account")
  row.unlink:SetScript("OnClick", Core.Guard(S, "asking before unlinking an account", function()
    UI.ShowConfirm(UNLINK_POPUP, row.name, nil, row.id)
  end))
  Options.AddTip(row.unlink, nil, "Unlink this account.", S)
  row.text = Core.Theme.Text(row:CreateFontString(nil, "ARTWORK"), "text")
  row.text:SetPoint("LEFT", row, "LEFT", 0, 0)
  row.text:SetPoint("RIGHT", row.unlink, "LEFT", -BUTTON_GAP, 0)
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)
  row.hover = CreateFrame("Frame", nil, row)
  row.hover:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
  row.hover:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -(Core.Theme.SIZE.button + BUTTON_GAP), 0)
  -- (the characters too when they don't all fit on the line)
  UI.AddTip(row.hover, { text = function()
    return UI.IsCut(row.text) and row.tip .. "\n\n" .. row.characters or row.tip
  end, data = true, module = S, context = "showing how an account stands" })
  list.rows[index] = row
  return row
end

local function AddAccounts(page, anchor)
  anchor = page:Header(anchor, "Linked Accounts")
  local endedNote = page:Note(anchor)
  local emptyLine = page:Note(endedNote)
  local list = CreateFrame("Frame", nil, page.panel)
  list:SetPoint("TOPLEFT", emptyLine, "BOTTOMLEFT", 0, -4)
  list.rows = {}
  page.accountList, page.endedNote, page.emptyLine = list, endedNote, emptyLine

  -- Returns what it shows, as one text
  function page.RefreshAccounts()
    local shown, count = {}, 0
    for _, account in ipairs(AccountSync.Accounts()) do
      if not account.isThis then
        count = count + 1
        local row = AccountRow(list, count)
        local text, state, tip = StatusOf(account)
        row.id, row.name, row.tip = account.id, account.character or account.characters[#account.characters], tip
        row.characters = table.concat(account.characters, ", ")
        row.text:SetText(Options.Code(state) .. text .. "|r  |  " .. row.characters)
        row:Show()
        shown[count] = row.text:GetText()
      end
    end
    for index = count + 1, #list.rows do list.rows[index]:Hide() end
    list:SetSize(ROW_WIDTH, math.max(1, count * ROW_HEIGHT))
    local ended = count == 0 and S.SYNC_ENDED_LINES[AccountSync.EndedWhy()] or ""
    endedNote:Set(ended, "warn")
    emptyLine:Set(count == 0 and ended == "" and NO_ACCOUNTS or "")
    return table.concat(shown, "\n") .. ended
  end
  return list
end

-- ============================================================================
-- Link an account
-- ============================================================================

local function AddLinking(page, anchor)
  anchor = page:Header(anchor, "Link an Account")
  local box = UI.TextBox(page.panel, BOX_WIDTH, nil, S)
  UI.SetDevName(box, "Character to link")
  box:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  box:SetMaxLetters(MAX_NAME)
  UI.SetHint(box, HINT)
  local linkButton = Options.SmallButton(page.panel, LINK_BUTTON, LINK_WIDTH)
  linkButton:SetPoint("LEFT", box, "RIGHT", BUTTON_GAP, 0)
  Options.AddTip(box, nil, LINK_TIP, S)
  Options.AddTip(linkButton, nil, LINK_TIP, S)
  local replacesLine = page:Note(box, nil, nil, -8)
  local note = page:Note(replacesLine, nil, nil, -8)

  local function Button(text, width, context, onClick)
    local button = Options.SmallButton(page.panel, text, width)
    button:SetScript("OnClick", Core.Guard(S, context, function()
      onClick()
      page:Reload()
    end))
    return button
  end
  local function Pick(mine) return function() AccountSync.StartFrom(mine) end end
  local thisButton = Button(THIS_ACCOUNT, CHOICE_WIDTH, "starting from this account's settings", Pick(true))
  local otherButton = Button("", CHOICE_WIDTH, "starting from the other account's settings", Pick(false))
  local cancelButton = Button(CANCEL_BUTTON, CANCEL_WIDTH, "stopping to link an account", AccountSync.StopLinking)
  thisButton:SetPoint("TOPLEFT", note, "BOTTOMLEFT", 0, -8)
  otherButton:SetPoint("LEFT", thisButton, "RIGHT", BUTTON_GAP, 0)

  local isOwnName = false
  -- (only Enter and the button link, never a click elsewhere: linking can replace settings)
  local function LinkTyped()
    local name = strtrim((gsub(box:GetText() or "", "|", "")))
    if name == "" then return end
    isOwnName = not AccountSync.LinkTo(name)
    if not isOwnName then
      box:SetText("")
      box.RefreshHint()
    end
    box:ClearFocus()
    page:Reload()
  end
  box:SetScript("OnEnterPressed", Core.Guard(S, "linking an account", LinkTyped))
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  box:SetScript("OnEditFocusGained", function() isOwnName = false end)
  linkButton:SetScript("OnClick", Core.Guard(S, "linking an account", LinkTyped))
  page.linkBox, page.linkButton, page.linkNote, page.replacesLine = box, linkButton, note, replacesLine
  page.thisButton, page.otherButton, page.cancelButton = thisButton, otherButton, cancelButton

  -- Returns what it shows, as one text
  function page.RefreshLinking()
    local character, state = AccountSync.Linking()
    local line = LINKING_LINES[state]
    replacesLine:Set(AccountSync.IsLinked() and "" or REPLACES)
    if isOwnName then
      note:Set(OWN_NAME, "bad")
    elseif line then
      local names = { other = character, this = Core.CharacterKey() }
      note:Set((line[1]:gsub("{(%a+)}", names)), line[2])
    else
      note:Set("")
    end
    local isChoosing = state == LINKING.CHOOSE and not isOwnName
    local canCancel = line ~= nil and not isOwnName
    thisButton:SetShown(isChoosing)
    otherButton:SetShown(isChoosing)
    if isChoosing then
      otherButton:SetText(character)
      Options.FitButton(otherButton, CHOICE_WIDTH)
    end
    cancelButton:SetShown(canCancel)
    cancelButton:ClearAllPoints()
    if isChoosing then
      cancelButton:SetPoint("LEFT", otherButton, "RIGHT", BUTTON_GAP, 0)
    else
      cancelButton:SetPoint("TOPLEFT", note, "BOTTOMLEFT", 0, -8)
    end
    return ("%s %s %s %s"):format(tostring(character), tostring(state), tostring(isOwnName),
      tostring(AccountSync.IsLinked()))
  end
end

---The Account Sync page, under the Suite's (S.CreateOptions)
function S.CreateAccountSyncPage()
  local page = Options.NewPage(S, { title = PAGE_TITLE, parent = S.page, noEnable = true })
  S.accountSyncPage = page
  local anchor = page:Text(page.title, PAGE_LINE, nil, -8)
  anchor = AddAccounts(page, anchor)
  AddLinking(page, anchor)

  local shown -- what the page showed last: it is laid out again only when that changes
  local function Refresh()
    local now = page.RefreshAccounts() .. "\n" .. page.RefreshLinking()
    if now ~= shown then page:Relayout() end
    shown = now
  end
  page:Loader(Refresh)
  -- (nothing tells the page when an account comes, goes or answers: it looks, only while it is open)
  local lookAt = 0
  page.watch = CreateFrame("Frame", nil, page.outer)
  UI.Throttle(page.watch, REFRESH_SECONDS, function()
    if Core.Now() >= lookAt then
      lookAt = Core.Now() + LOOK_SECONDS
      AccountSync.LookNow()
    end
    Refresh()
  end, S, "showing how your accounts stand")
  page:Register()
end
