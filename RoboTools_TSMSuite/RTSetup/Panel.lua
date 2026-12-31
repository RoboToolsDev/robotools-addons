-- RT Setup: the tour's TSM step, and the box with its two picks, which the Suite's page shows too

local _, ns = ...
local Core, M, S = ns.Core, ns.RTSetup, ns.Suite
local Options, Theme, UI = Core.Options, Core.Theme, Core.UI

local SETUP_TEXT_WIDTH = 520
local CHOICE_ROW_HEIGHT = 26 -- each choice's line
local TITLE_GAP = 4 -- between the box's title and the two picks
local NOTE_GAP = 6 -- above the newer version's note, and above what the choice changes
local PARAGRAPH_GAP = Theme.SIZE.pad -- between the text's list and its closing paragraph
-- Why to pick each choice, after its name
local CHOICE_NOTES = { [M.MODE_ADD] = " (recommended)", [M.MODE_FRESH] = " with only RoboTools' groups" }
local SETUP_BOX_LABEL = "How to use your TSM groups"
local UNPICKED_LINE = "Pick one to update TSM. With neither picked, your TSM stays as it is."
local SETUP_BOX_TIP = "RoboTools' recommended custom sources, groups, operations and settings go into a TSM "
  .. 'profile named "%s", and every character moves to it. Keep my TSM groups copies the profile you\'re on into it '
  .. "first and adds ours beside your own. Start fresh makes it with only ours. The profile you're on isn't changed."

--- Get the dim color, read as each line is written, so a theme switch shows
local function GetDimCode()
  return Options.GetCode("dim")
end

--- Build the one sentence a brand-new TSM gets, or nil when the counts say more
local function BuildCleanText(mode)
  if not M.IsCleanTSM() then
    return nil
  end

  local applyPlan = M.GetApplyPlan(mode)
  local alsoSets = M.BuildTSMSettingsNote(mode)
  if alsoSets ~= "" then
    alsoSets = " " .. alsoSets
  end

  if applyPlan.copyFrom then
    return (
      'Copies your TSM profile "%s" to "%s", adds our price sources, groups and operations, and moves '
      .. "every character to it."
    ):format(tostring(applyPlan.copyFrom), applyPlan.profile) .. alsoSets
  elseif applyPlan.rules == M.MODE_FRESH then
    -- stylua: ignore
    return (
      'Puts all your characters on a new TSM profile, "%s", with our price sources, groups '
      .. "and settings."
    ):format(applyPlan.profile) .. alsoSets
  end
end

--- Build what a choice does and its closing paragraph: a sentence on a brand-new TSM, else the counts
local function BuildSetupChangeText(mode)
  local waitingNote = (M.BuildWaitingNote():gsub("^\n+", ""))
  local cleanText = BuildCleanText(mode)
  if cleanText then
    return cleanText, waitingNote
  end

  local text, closingText = M.BuildPreviewText(nil, true, mode)
  closingText = closingText or ""
  if waitingNote ~= "" then
    closingText = closingText ~= "" and (closingText .. "\n" .. waitingNote) or waitingNote
  end

  return text, closingText
end

--- Build a choice's line for the ask before the tour's reload. It names the profile it writes
local function BuildChoiceLine(mode)
  local applyPlan = M.GetApplyPlan(mode)
  local move = M.GetAccountProfile() == applyPlan.profile and "" or " and move every character to it"
  if applyPlan.copyFrom then
    return (
      'Back up your TSM, then copy your TSM profile "%s" to a new one, "%s", add RoboTools\' TSM settings '
      .. "to the copy%s."
    ):format(tostring(applyPlan.copyFrom), applyPlan.profile, move)
  elseif applyPlan.rules == M.MODE_ADD then
    return ('Back up your TSM, then add what your TSM profile "%s" is missing of RoboTools\' TSM settings%s.'):format(
      applyPlan.profile,
      move
    )
  end

  return ('Back up your TSM, then make the TSM profile "%s" with only RoboTools\' TSM settings%s.'):format(
    applyPlan.profile,
    move
  )
end

--- Build the ask's whole line, with the TSM settings the choice changes
local function BuildAskLine(mode)
  local alsoSets = M.BuildTSMSettingsNote(mode)
  return BuildChoiceLine(mode) .. (alsoSets ~= "" and " " .. alsoSets or "")
end

--- Check whether a choice starts picked. On a rerun only for a newer version, so it never writes TSM unasked
local function IsTSMPickedAtStart()
  return S.IsSetupPending() or M.IsNewerThanApplied()
end

--- Get the choice a row's value means. true is the one the box starts on
local function GetValueMode(value)
  if value == M.MODE_ADD or value == M.MODE_FRESH then
    return value
  end

  if value then
    return M.GetChoice()
  end
end

--- Get the choice picked in the tour right now
---@return string|nil
function M.GetSetupPick()
  return GetValueMode(S.setupDraft and S.setupDraft.rows.tsm)
end

--- Check whether either choice would change something
local function IsOffered()
  return M.CanApplyPreferred(M.MODE_ADD) or M.CanApplyPreferred(M.MODE_FRESH)
end

--- Make the box's title, with the long form in its hover. Returns the title's frame and its text
local function CreateBoxTitle(frame)
  local titleFrame = CreateFrame("Frame", nil, frame)
  titleFrame:SetSize(SETUP_TEXT_WIDTH, Options.CHECKBOX_ROW)
  titleFrame:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
  local label = Theme.StyleText(titleFrame:CreateFontString(nil, "ARTWORK"), "text")
  label:SetPoint("LEFT", titleFrame, "LEFT", 0, 0)
  label:SetText(SETUP_BOX_LABEL)
  Options.AddTip(titleFrame, nil, function()
    return SETUP_BOX_TIP:format(M.GetTargetProfile())
  end, M, label)

  return titleFrame, label
end

--- Make one choice's checkbox with its name, the index-th row. onClick(mode) is what a click does
local function CreatePick(choice, index, mode, onClick)
  local pick = UI.CreateCheckbox(choice, nil, M)
  UI.SetDevName(pick, "Set up " .. M.CHOICE_LABELS[mode])
  pick:SetPoint("TOPLEFT", choice, "TOPLEFT", 0, -(index - 1) * CHOICE_ROW_HEIGHT)
  local pickLabel = Theme.StyleText(choice:CreateFontString(nil, "ARTWORK"), "text")
  pickLabel:SetPoint("LEFT", pick, "RIGHT", 6, 0)
  pickLabel:SetText(M.CHOICE_LABELS[mode] .. GetDimCode() .. CHOICE_NOTES[mode] .. "|r")
  pick:SetScript(
    "OnClick",
    Core.Guard(M, "picking how to set up TSM", function() onClick(mode) end)
  )
  pick.mode, pick.label = mode, pickLabel
  return pick
end

--- Make the two picks under the title. One at a time, like radio buttons, and a pick writes nothing by itself
local function CreateChoicePicks(frame, titleFrame, onClick)
  local choice = CreateFrame("Frame", nil, frame)
  choice:SetSize(SETUP_TEXT_WIDTH, CHOICE_ROW_HEIGHT * #M.CHOICE_ORDER)
  choice:SetPoint("TOPLEFT", titleFrame, "BOTTOMLEFT", 0, -TITLE_GAP)
  local picks = {}
  for index, mode in ipairs(M.CHOICE_ORDER) do
    picks[index] = CreatePick(choice, index, mode, onClick)
  end

  choice.picks = picks
  return choice
end

local function CreateParagraph(frame)
  local paragraph = Theme.StyleText(frame:CreateFontString(nil, "ARTWORK"), "text")
  paragraph:SetWidth(SETUP_TEXT_WIDTH)
  paragraph:SetJustifyH("LEFT")
  return paragraph
end

--- Show the note about a newer version and put the changes' text under it. Returns the room the note takes
local function PlaceNewerNote(frame, mode, noNewerNote)
  local changes, newerNote = frame.changes, frame.newerNote
  changes:ClearAllPoints()
  local newerText = ""
  if mode and not noNewerNote then
    newerText = M.BuildNewerNote()
  end

  newerNote:Set(newerText, "warn")
  newerNote:SetShown(newerText ~= "")
  if newerText == "" then
    changes:SetPoint("TOPLEFT", frame.slot, "BOTTOMLEFT", 0, -NOTE_GAP)
    return 0
  end

  local noteRoom = (tonumber(newerNote:GetHeight()) or 0) + NOTE_GAP
  changes:SetPoint("TOPLEFT", newerNote, "BOTTOMLEFT", 0, -NOTE_GAP)
  return noteRoom
end

--- Say what the picked choice changes. Returns the room the closing paragraph takes
local function ShowChangeText(frame, mode)
  local text, closingText = "", ""
  if mode then
    text, closingText = BuildSetupChangeText(mode)
  else
    text = GetDimCode() .. UNPICKED_LINE .. "|r"
  end

  local closingLabel = frame.closing
  frame.changes:SetText(text)
  closingLabel:SetText(closingText)
  closingLabel:SetShown(closingText ~= "")
  return closingText ~= "" and (PARAGRAPH_GAP + (tonumber(closingLabel:GetStringHeight()) or 0)) or 0
end

--- Redraw the box for the picked choice, and make it as tall as what it shows
local function RefreshChoiceBox(frame, mode, noNewerNote, slotHeight)
  for _, pick in ipairs(frame.choice.picks) do
    pick:SetChecked(pick.mode == mode)
  end

  local slotRoom = slotHeight and slotHeight() or 0
  frame.slot:SetHeight(slotRoom)
  local noteRoom = PlaceNewerNote(frame, mode, noNewerNote)
  local closingRoom = ShowChangeText(frame, mode)
  frame:SetHeight(
    Options.CHECKBOX_ROW
      + TITLE_GAP
      + CHOICE_ROW_HEIGHT * #M.CHOICE_ORDER
      + slotRoom
      + NOTE_GAP
      + noteRoom
      + (tonumber(frame.changes:GetStringHeight()) or 0)
      + closingRoom
  )
end

--[[
  Make the box with the two picks and what the picked one changes, for the tour and the Suite's page.
  canUnpick: whether a click on the picked one takes it back. noNewerNote: leaves out the note about a newer version.
  slotHeight: the room to keep under the picks for what the caller puts there.
]]
---@param parent Frame
---@param getter fun(): any
---@param setter fun(value: any)
---@param canUnpick fun(): boolean
---@param noNewerNote boolean|nil
---@param slotHeight (fun(): number)|nil
---@return Frame
function M.CreateChoiceBox(parent, getter, setter, canUnpick, noNewerNote, slotHeight)
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetSize(SETUP_TEXT_WIDTH, Options.CHECKBOX_ROW)
  local titleFrame, label = CreateBoxTitle(frame)
  local choice = CreateChoicePicks(frame, titleFrame, function(mode)
    local isUnpick = GetValueMode(getter()) == mode and canUnpick()
    setter(not isUnpick and mode)
  end)

  -- The room for what the caller puts under the picks
  local slot = CreateFrame("Frame", nil, frame)
  slot:SetSize(SETUP_TEXT_WIDTH, 0)
  slot:SetPoint("TOPLEFT", choice, "BOTTOMLEFT", 0, 0)
  local newerNote = Options.CreateNote(frame, SETUP_TEXT_WIDTH) -- about a newer version
  newerNote:SetPoint("TOPLEFT", slot, "BOTTOMLEFT", 0, -NOTE_GAP)
  local changes = CreateParagraph(frame)
  -- What stays, and where to restore
  local closingLabel = CreateParagraph(frame)
  closingLabel:SetPoint("TOPLEFT", changes, "BOTTOMLEFT", 0, -PARAGRAPH_GAP)

  frame.label, frame.changes, frame.choice, frame.newerNote = label, changes, choice, newerNote
  frame.closing, frame.slot = closingLabel, slot
  function frame.Refresh()
    RefreshChoiceBox(frame, GetValueMode(getter()), noNewerNote, slotHeight)
  end

  return frame
end

-- For the page's own box
M.IsChoiceOffered = IsOffered

S.AddSetupRow(M, {
  key = "tsm",
  order = 10,
  fill = function()
    if IsTSMPickedAtStart() then
      return M.GetChoice()
    end
    return false
  end,
  plan = function(value)
    local mode = GetValueMode(value)
    if mode then
      -- The ask names the profile TSM has now
      Core.ProfileMatch.Run()
    end

    if mode and M.CanApplyPreferred(mode) then
      return { reload = true, line = BuildAskLine(mode) }
    end
  end,
  --- What it returns is said after the reload. The report is taken here, so no login line says it again
  apply = function(value)
    local mode = GetValueMode(value)
    if not (mode and M.CanApplyPreferred(mode)) then
      return
    end

    local ok, reason = M.Apply(nil, mode)
    if not ok then
      return reason
    end

    Core.Sync.MarkSyncing() -- this write is the sync, so the next login takes TSM's groups as they are
    return M.TakeReportLine()
  end,
  shown = IsOffered,
  --- Only a rerun's pick can be taken back
  build = function(parent, getter, setter)
    return M.CreateChoiceBox(parent, getter, setter, function()
      return not S.IsSetupPending()
    end)
  end,
})
