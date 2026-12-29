-- RT Setup: the tour's TSM step, and the box with its two picks, which the Suite's page shows too

local _, ns = ...
local Core, M, S = ns.Core, ns.RTSetup, ns.Suite
local Options, Theme, UI = Core.Options, Core.Theme, Core.UI

--- Get the dim color, read as each line is written, so a theme switch shows
local function GetDimCode()
  return Options.GetCode("dim")
end

local SETUP_TEXT_WIDTH = 520
local CHOICE_ROW = 26 -- each choice's line
local PARAGRAPH_GAP = Theme.SIZE.pad -- between the text's list and its closing paragraph
-- Why to pick each choice, after its name
local CHOICE_NOTES = { [M.MODE_ADD] = " (recommended)", [M.MODE_FRESH] = " with only RoboTools' groups" }
local SETUP_BOX_LABEL = "How to use your TSM groups"
local UNPICKED_LINE = "Pick one to update TSM. With neither picked, your TSM stays as it is."

--- Write what a choice does and its closing paragraph: a sentence on a brand-new TSM, else the counts
local function GetSetupChangeText(mode)
  local plan = M.GetApplyPlan(mode)
  local waitingNote = (M.GetWaitingNote():gsub("^\n+", ""))
  local alsoSets = M.IsCleanTSM() and M.GetTSMSettingsNote(mode) or ""
  if alsoSets ~= "" then
    alsoSets = " " .. alsoSets
  end

  if M.IsCleanTSM() and plan.copyFrom then
    return (
      'Copies your TSM profile "%s" to "%s", adds our price sources, groups and operations, and moves '
      .. "every character to it."
    ):format(tostring(plan.copyFrom), plan.profile) .. alsoSets,
      waitingNote
  elseif M.IsCleanTSM() and plan.rules == M.MODE_FRESH then
    -- stylua: ignore
    return (
      'Puts all your characters on a new TSM profile, "%s", with our price sources, groups '
      .. "and settings."
    ):format(plan.profile) .. alsoSets,
      waitingNote
  end

  local text, closingText = M.BuildPreviewText(nil, true, mode)
  closingText = closingText or ""
  if waitingNote ~= "" then
    closingText = closingText ~= "" and (closingText .. "\n" .. waitingNote) or waitingNote
  end

  return text, closingText
end

local SETUP_BOX_TIP = "RoboTools' recommended custom sources, groups, operations and settings go into a TSM "
  .. 'profile named "%s", and every character moves to it. Keep my TSM groups copies the profile you\'re on into it '
  .. "first and adds ours beside your own. Start fresh makes it with only ours. The profile you're on isn't changed."

--- Write a choice's line for the ask before the tour's reload. It names the profile it writes
local function GetChoiceLine(mode)
  local plan = M.GetApplyPlan(mode)
  local move = M.GetAccountProfile() == plan.profile and "" or " and move every character to it"
  if plan.copyFrom then
    return (
      'Back up your TSM, then copy your TSM profile "%s" to a new one, "%s", add RoboTools\' TSM settings '
      .. "to the copy%s."
    ):format(tostring(plan.copyFrom), plan.profile, move)
  elseif plan.rules == M.MODE_ADD then
    return ('Back up your TSM, then add what your TSM profile "%s" is missing of RoboTools\' TSM settings%s.'):format(
      plan.profile,
      move
    )
  end

  return ('Back up your TSM, then make the TSM profile "%s" with only RoboTools\' TSM settings%s.'):format(
    plan.profile,
    move
  )
end

--- Write the ask's whole line, with the TSM settings the choice changes
local function GetAskLine(mode)
  local alsoSets = M.GetTSMSettingsNote(mode)
  return GetChoiceLine(mode) .. (alsoSets ~= "" and " " .. alsoSets or "")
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
  local headFrame = CreateFrame("Frame", nil, frame)
  headFrame:SetSize(SETUP_TEXT_WIDTH, Options.CHECKBOX_ROW)
  headFrame:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
  local label = Theme.StyleText(headFrame:CreateFontString(nil, "ARTWORK"), "text")
  label:SetPoint("LEFT", headFrame, "LEFT", 0, 0)
  label:SetText(SETUP_BOX_LABEL)
  Options.AddTip(headFrame, nil, function()
    return SETUP_BOX_TIP:format(M.GetTargetProfile())
  end, M, label)

  -- One pick at a time, like radio buttons. A pick writes nothing by itself
  local choice = CreateFrame("Frame", nil, frame)
  choice:SetSize(SETUP_TEXT_WIDTH, CHOICE_ROW * #M.CHOICE_ORDER)
  choice:SetPoint("TOPLEFT", headFrame, "BOTTOMLEFT", 0, -4)
  local picks = {}
  for index, mode in ipairs(M.CHOICE_ORDER) do
    local pick = UI.CreateCheckbox(choice, nil, M)
    UI.SetDevName(pick, "Set up " .. M.CHOICE_LABELS[mode])
    pick:SetPoint("TOPLEFT", choice, "TOPLEFT", 0, -(index - 1) * CHOICE_ROW)
    local pickLabel = Theme.StyleText(choice:CreateFontString(nil, "ARTWORK"), "text")
    pickLabel:SetPoint("LEFT", pick, "RIGHT", 6, 0)
    pickLabel:SetText(M.CHOICE_LABELS[mode] .. GetDimCode() .. CHOICE_NOTES[mode] .. "|r")
    pick:SetScript(
      "OnClick",
      Core.Guard(M, "picking how to set up TSM", function()
        local isUnpick = GetValueMode(getter()) == mode and canUnpick()
        setter(not isUnpick and mode)
      end)
    )
    pick.mode, pick.label = mode, pickLabel
    picks[index] = pick
  end

  choice.picks = picks
  -- The room for what the caller puts under the picks
  local slot = CreateFrame("Frame", nil, frame)
  slot:SetSize(SETUP_TEXT_WIDTH, 0)
  slot:SetPoint("TOPLEFT", choice, "BOTTOMLEFT", 0, 0)
  local newerNote = Options.CreateNote(frame, SETUP_TEXT_WIDTH) -- about a newer version
  newerNote:SetPoint("TOPLEFT", slot, "BOTTOMLEFT", 0, -6)
  local changes = Theme.StyleText(frame:CreateFontString(nil, "ARTWORK"), "text")
  changes:SetWidth(SETUP_TEXT_WIDTH)
  changes:SetJustifyH("LEFT")
  -- What stays, and where to restore
  local closingLabel = Theme.StyleText(frame:CreateFontString(nil, "ARTWORK"), "text")
  closingLabel:SetWidth(SETUP_TEXT_WIDTH)
  closingLabel:SetJustifyH("LEFT")
  closingLabel:SetPoint("TOPLEFT", changes, "BOTTOMLEFT", 0, -PARAGRAPH_GAP)
  function frame.Refresh()
    local mode = GetValueMode(getter())
    for _, pick in ipairs(choice.picks) do
      pick:SetChecked(pick.mode == mode)
    end

    local slotRoom = slotHeight and slotHeight() or 0
    slot:SetHeight(slotRoom)
    changes:ClearAllPoints()
    local newerText = mode and not noNewerNote and M.GetNewerNote() or ""
    newerNote:Set(newerText, "warn")
    newerNote:SetShown(newerText ~= "")
    local noteRoom = 0
    if newerText ~= "" then
      noteRoom = (tonumber(newerNote:GetHeight()) or 0) + 6
      changes:SetPoint("TOPLEFT", newerNote, "BOTTOMLEFT", 0, -6)
    else
      changes:SetPoint("TOPLEFT", slot, "BOTTOMLEFT", 0, -6)
    end

    local text, closingText = "", ""
    if mode then
      text, closingText = GetSetupChangeText(mode)
    else
      text = GetDimCode() .. UNPICKED_LINE .. "|r"
    end

    changes:SetText(text)
    closingLabel:SetText(closingText)
    closingLabel:SetShown(closingText ~= "")
    local closingRoom = closingText ~= "" and (PARAGRAPH_GAP + (tonumber(closingLabel:GetStringHeight()) or 0)) or 0
    frame:SetHeight(
      Options.CHECKBOX_ROW
        + 4
        + CHOICE_ROW * #M.CHOICE_ORDER
        + slotRoom
        + 6
        + noteRoom
        + (tonumber(changes:GetStringHeight()) or 0)
        + closingRoom
    )
  end

  frame.label, frame.changes, frame.choice, frame.newerNote = label, changes, choice, newerNote
  frame.closing, frame.slot = closingLabel, slot
  return frame
end

-- For the page's own box
M.IsChoiceOffered = IsOffered

S.AddSetupRow(M, {
  key = "tsm",
  order = 10,
  fill = function() return IsTSMPickedAtStart() and M.GetChoice() or false end,
  plan = function(value)
    local mode = GetValueMode(value)
    if mode then
      -- The ask names the profile TSM has now
      Core.ProfileMatch.Run()
    end

    if mode and M.CanApplyPreferred(mode) then
      return { reload = true, line = GetAskLine(mode) }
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
