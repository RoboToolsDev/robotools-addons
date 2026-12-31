--[[
  What the player sees of the groups linked accounts share (Core/Engine/SharedGroups): their line under Linked Accounts,
  the question before this account takes the others' groups, the question about groups that are gone from TSM, and what
  they say in chat. The waiting changes' footer is Suite/Sync.lua's.

  Whose groups all of them get follows whose settings they start from: that account shares its own by itself, and the
  one that was linked to it is asked. Nothing opens at a login: a line in chat says where to go
]]

local _, ns = ...
local Core = ns.Core
local UI, Options, SharedGroups, AccountSync = Core.UI, Core.Options, Core.SharedGroups, Core.AccountSync
local TSM = Core.TSM
local S = ns.Suite

local SHARE_BUTTON, TAKE_BUTTON, STOP_BUTTON = "Share this account's groups", "Take their groups", "Stop"
local BUTTON_WIDTH, BUTTON_ABOVE = 120, 8
local AT_LOGIN = "login" -- the check point's name (Suite.lua)
local JOIN_POPUP, LOSS_POPUP = "ROBOTOOLS_SUITE_JOIN_GROUPS", "ROBOTOOLS_SUITE_LOST_GROUPS"

local NOT_SHARED = "Your TSM groups aren't shared yet. The other accounts can take them once they are."
local NEEDS_SETUP = "Your TSM groups aren't shared yet. Finish the setup first: /rts setup."
local OFFERED = "%s shares its TSM groups: %s."
local OTHER_OFFERED = "%s shares other TSM groups: %s. Take them here, or take this account's groups there."
local OFFER_ON_PAGE = "%s shares its TSM groups. Take them under Linked Accounts: /rts."
local COMING_IN = "TSM groups are on their way: %s so far. You see your own until all of them are here."
local WAITS_FOR_GIVER = "TSM groups are on their way: %s so far. They go on once that account is in the game."
local SHARED = 'Your TSM groups are shared, from the TSM profile "%s".'
local JOINED = "Your linked accounts' groups are here. Click Sync to put them in TSM."

--- Words

--- Write a count with its word
local function FormatCount(count, word)
  return ("%d %s%s"):format(count, word, count == 1 and "" or "s")
end

local function FormatCounts(groupCount, itemCount)
  return FormatCount(groupCount, "group") .. " and " .. FormatCount(itemCount, "item")
end

--- Name an account by the character it's in the game with
local function GetAccountName(offer)
  return offer.character and offer.character .. "'s account" or "Your other account"
end

--- Taking the others' groups

--- Take the offered groups, or say why not
local function JoinGroups()
  local isJoining, reason = SharedGroups.Join()
  if not isJoining then
    S:Print(reason)
  end

  S.page:Reload()
end

UI.CreateConfirm(JOIN_POPUP, "%s", JoinGroups, {
  accept = TAKE_BUTTON,
  cancel = "Not now",
  title = "Linked Accounts",
  isPatient = true, -- it can come up in the game the player isn't looking at, and the settings still have to cross
  module = S,
  context = "taking your other account's groups",
})

--- Ask before this account's groups are replaced, with what goes and what comes
local function AskToJoin()
  local offer = SharedGroups.GetOffer()
  if not offer then
    return
  end

  if S.IsSetupPending() then
    return S:Print(NEEDS_SETUP)
  end

  local groupCount, itemCount = SharedGroups.CountTSM()
  local text = ('Take the TSM groups from %s?\n\nThose %s replace the %s in your TSM profile "%s".'):format(
    offer.character or "your other account",
    FormatCounts(offer.groups, offer.items),
    FormatCounts(groupCount, itemCount),
    TSM.GetProfileName()
  )
  UI.ShowConfirm(
    JOIN_POPUP,
    text .. "\n\nThey go into TSM when you click Sync. A backup is made first, and it stays until you delete it."
  )
end

-- Asked right away by the account the player just linked. Any other time it's a line in chat
SharedGroups.OnOffered(function(offer)
  local _, state = AccountSync.GetLinking()
  local isJustLinked = state == AccountSync.LINKING.LINKED
  if isJustLinked and offer.isOther then
    -- The player picked this account's groups, and the other one is asked
  elseif isJustLinked and not S.IsSetupPending() then
    AskToJoin()
  else
    S:Print(OFFER_ON_PAGE:format(GetAccountName(offer)))
  end

  S.page:Reload()
end)

SharedGroups.OnJoined(function()
  S:Print(JOINED)
  S.page:Reload()
end)

--- Sharing this account's

--- Share this account's groups, or say why not
local function ShareGroups()
  local isStarted, reason = SharedGroups.Start()
  if not isStarted then
    S:Print(reason)
  end
end

--- Share them by itself when all accounts start from this one's settings. What stands in the way is tried again later
local function ShareWhenPicked()
  if SharedGroups.ShouldStart() and not S.IsSetupPending() then
    SharedGroups.Start()
  end
end

AccountSync.Meeting.OnListLearned(ShareWhenPicked)
Core.Sync.OnCheck(ShareWhenPicked)

--- Groups that are gone from TSM

local lossText -- what the question says, while it waits for its answer
local isLossSaid = false -- whether the player heard of it since it was found

--- Answer what the groups that are gone are, for every account, and say what that did
local function AnswerLoss(isDelete, text)
  lossText = nil
  S:Print(SharedGroups.AnswerLoss(isDelete) and text or "Those groups are back in TSM already.")
end

local function DeleteLost()
  AnswerLoss(true, AccountSync.IsLinked() and "Deleted on every linked account." or "Deleted in RoboTools too.")
end

local function BringBackLost()
  AnswerLoss(false, "They go back into TSM when you click Sync, or with your next reload.")
end

UI.CreateConfirm(LOSS_POPUP, "%s", BringBackLost, {
  accept = "Bring them back",
  cancel = "Delete everywhere",
  title = "TSM groups are gone",
  module = S,
  context = "answering what happened to your groups",
  onCancel = DeleteLost,
  isChoice = true,
})

SharedGroups.OnLoss(function(loss)
  lossText = ("%s are gone from TSM on this account. %s still %s them."):format(
    FormatCounts(loss.groups, loss.items),
    AccountSync.IsLinked() and "Your linked accounts" or "RoboTools",
    AccountSync.IsLinked() and "have" or "has"
  )
end)

--- Ask about the groups that are gone: once while playing, and each time the player opens the bags or syncs
function S.AskAboutLoss()
  if lossText and not UI.IsConfirmShown(LOSS_POPUP) then
    UI.ShowConfirm(LOSS_POPUP, lossText .. "\n\nDelete them on every account, or bring them back?")
  end
end

--- Add what the shared groups have to say at a login
function S.AddGroupLoginLines()
  S.AddLoginLine(S, "saying why the shared groups weren't written", function()
    local reason = SharedGroups.TakeWriteProblem()
    return reason and ("Your groups couldn't be written into TSM: %s. They still wait."):format(reason)
  end)
end

--- Tell the player once about groups that are gone: a line in chat at a login, else the question
local function TellLoss(reason)
  if not SharedGroups.HasLoss() then
    lossText, isLossSaid = nil, false
    return
  end

  if isLossSaid or not lossText then
    return
  end

  isLossSaid = true
  if reason == AT_LOGIN then
    S:Print(lossText .. " Type /rts sync to say what to do.")
  else
    S.AskAboutLoss()
  end
end

-- What a look at TSM found. It comes after the login lines, so these can't be among them
Core.Sync.OnCheck(function(reason)
  TellLoss(reason)
  if reason ~= AT_LOGIN then
    return
  end

  local count = SharedGroups.TakeRefusedCount()
  if count > 0 then
    S:Print(("TSM didn't take %s. Your other accounts keep them."):format(FormatCount(count, "change")))
  end
end)

--- On the page

--- Get what the page says about the groups: its words, their color, and the button's words and callback
local function GetGroupsState()
  local saved, offer = SharedGroups.GetSaved(), SharedGroups.GetOffer()
  if offer and not (saved and saved.joining) then
    return (offer.isOther and OTHER_OFFERED or OFFERED):format(
      GetAccountName(offer),
      FormatCounts(offer.groups, offer.items)
    ),
      "warn",
      TAKE_BUTTON,
      AskToJoin
  end

  if saved and saved.joining then
    local text = SharedGroups.Crossing.HasGiver() and COMING_IN or WAITS_FOR_GIVER
    return text:format(FormatCounts(SharedGroups.CountTree())), "warn", STOP_BUTTON, SharedGroups.Stop
  end

  if saved and saved.profile then
    return SHARED:format(saved.profile), "good"
  end

  if S.IsSetupPending() then
    return NEEDS_SETUP, "warn"
  end

  return NOT_SHARED, "warn", SHARE_BUTTON, ShareGroups
end

--- Add the groups' line and its button to Linked Accounts. Returns the anchor for what comes next
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function S.AddSharedGroups(page, anchor)
  local note = page:AddNote(anchor, nil, nil, -8)
  local row = CreateFrame("Frame", nil, page.panel)
  row:SetSize(1, 1)
  row:SetPoint("TOPLEFT", note, "BOTTOMLEFT", 0, 0)

  local button = Options.CreateSmallButton(row, "", BUTTON_WIDTH)
  button:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -BUTTON_ABOVE)
  UI.SetDevName(button, "Shared groups")
  page.groupsNote, page.groupsButton = note, button

  button:SetScript(
    "OnClick",
    Core.Guard(S, "sharing your TSM groups", function()
      local _, _, _, onClick = GetGroupsState()
      if onClick then
        onClick()
      end

      page:Reload()
    end)
  )

  --- Show how the groups stand. Returns what it shows, as one text
  function page.RefreshGroups()
    local text, state, buttonText = "", nil, nil
    if AccountSync.IsLinked() then
      text, state, buttonText = GetGroupsState()
    end

    note:Set(text, state)
    button:SetShown(buttonText ~= nil)
    if buttonText then
      button:SetText(buttonText)
      Options.FitButton(button, BUTTON_WIDTH)
    end

    row:SetHeight(buttonText and BUTTON_ABOVE + Options.BUTTON_HEIGHT or 1)
    return text .. tostring(buttonText)
  end

  return row
end
