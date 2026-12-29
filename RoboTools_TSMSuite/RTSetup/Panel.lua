-- RT Setup: the setup's row (/rts setup), split off Options.lua by job, drawn in the Suite page's TSM Sync and
-- Backups while the tour runs (Options.lua's AddSetupFace; outside the tour the page draws the same box with a pick
-- of its own, M.ChoiceBox): the TSM step's one question,
-- Keep my TSM groups or Start fresh, as a pick of one. Both write RoboTools' TSM profile and move every character
-- to it (M.ApplyPlan); there is no "leave my TSM alone" here: that is the welcome popup's Cancel. A new player's
-- setup starts on Keep and one of the two stays picked; on a rerun neither is picked unless a newer version is out
-- (then the one last applied is), and a click on the picked one takes the pick back, so a rerun never writes TSM
-- unasked. With a pick, the tour's Finish asks, then backs up, applies by it and reloads with the rest; with
-- none, nothing is written to TSM. What the pick changes is on the face, under the picks (the player agrees first):
-- the counts when the player's TSM isn't brand new, each naming what it changes and the shared ones saying every
-- profile has them, the copy Keep makes, the move of every character, and where to restore the backup. Folded away
-- when TSM isn't there or neither choice has anything to do. Its value is the choice (M.MODE_ADD / M.MODE_FRESH), or
-- false with none picked; nothing is saved for it (TSMPickAtStart). Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTSetup, ns.Suite
local Options, Theme, UI = Core.Options, Core.Theme, Core.UI

local function Dim()
  return Options.Code("dim")
end -- (read as each line is written, so a theme switch shows)

local SETUP_TEXT_WIDTH = 520 -- the box's text and what it changes
local CHOICE_ROW = 26 -- each choice's line under the box's title
local PARAGRAPH_GAP = Theme.SIZE.pad -- between the text's list and its closing paragraph
-- (after each choice's name: why to pick it)
local CHOICE_NOTES = { [M.MODE_ADD] = " (recommended)", [M.MODE_FRESH] = " with only RoboTools' groups" }
local SETUP_BOX_LABEL = "How to use your TSM groups"
local UNPICKED_LINE = "Pick one to update TSM. With neither picked, your TSM stays as it is."

-- What the choice does, as the setup shows it under the picks: short on a brand-new TSM (the long one read as
-- too much), the title's tip has the long form; on a TSM with the player's own things in it, the counts
-- (why one is picked on a rerun, M.NewerNote, is a warn note above this text: Options.Note)
-- Returns the text and its closing paragraph (what stays, where to restore, the waiting moves: "" when none), which
-- the box puts SIZE.pad under it (paragraphs are font strings of their own, never a blank line inside one).
local function SetupChangeText(mode)
  local plan = M.ApplyPlan(mode)
  local waiting = (M.WaitingNote():gsub("^\n+", ""))
  local alsoSets = M.IsCleanTSM() and M.TSMSettingsNote(mode) or ""
  if alsoSets ~= "" then
    alsoSets = " " .. alsoSets
  end

  if M.IsCleanTSM() and plan.copyFrom then
    return (
      'Copies your TSM profile "%s" to "%s", adds our price sources, groups and operations, and moves '
      .. "every character to it."
    ):format(tostring(plan.copyFrom), plan.profile) .. alsoSets,
      waiting
  elseif M.IsCleanTSM() and plan.rules == M.MODE_FRESH then
    -- stylua: ignore
    return (
      'Puts all your characters on a new TSM profile, "%s", with our price sources, groups '
      .. "and settings."
    ):format(plan.profile) .. alsoSets,
      waiting
  end

  local text, closing = M.PreviewText(nil, true, mode)
  closing = closing or ""
  if waiting ~= "" then
    closing = closing ~= "" and (closing .. "\n" .. waiting) or waiting
  end

  return text, closing
end

local SETUP_BOX_TIP = "RoboTools' recommended custom sources, groups, operations and settings go into a TSM "
  .. 'profile named "%s", and every character moves to it. Keep my TSM groups copies the profile you\'re on into it '
  .. "first and adds ours beside your own. Start fresh makes it with only ours. The profile you're on isn't changed."

--- The pick's line in the ask before the tour's reload, by its plan: it names the profile it writes
local function ChoiceLine(mode)
  local plan = M.ApplyPlan(mode)
  local move = M.AccountProfile() == plan.profile and "" or " and move every character to it"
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

-- ...and what else it changes: the TSM settings it sets (its own tooltip blocks off, the Destroying filter)
local function AskLine(mode)
  local alsoSets = M.TSMSettingsNote(mode)
  return ChoiceLine(mode) .. (alsoSets ~= "" and " " .. alsoSets or "")
end

-- Whether a choice starts picked: for a new player's setup; on a rerun only when a newer version of the Preferred
-- settings is out than the one applied, so a rerun never re-applies them over the player's own TSM changes unless
-- they pick one (never applied, a skipped tour included: none picked)
local function TSMPickAtStart()
  return S.SetupPending() or M.NewerThanApplied()
end

-- The choice a row value means: M.MODE_ADD or M.MODE_FRESH, the one the box starts on for any other true value, nil
-- with none picked
local function ModeOf(value)
  if value == M.MODE_ADD or value == M.MODE_FRESH then
    return value
  end

  if value then
    return M.Choice()
  end
end

-- The choice picked on the tour's box now, nil with none picked (or no tour running)
---@return string|nil
function M.SetupPick()
  return ModeOf(S.setupDraft and S.setupDraft.rows.tsm)
end

-- Whether the box is offered: TSM is there and one of the choices would change something (until TSM has the
-- "RoboTools" profile both do: each makes it)
local function Offered()
  return M.CanApplyPreferred(M.MODE_ADD) or M.CanApplyPreferred(M.MODE_FRESH)
end

-- The box's title, the two picks and what the pick changes: one builder for the tour's row (below) and the Suite
-- page's own box outside the tour (Options.lua), so the full settings mirror the tour. get() = the value now (a
-- mode, true = the one it starts on, or false / nil = none), set(value) = a pick, canUnpick() = whether a click on the
-- picked one takes it back (the tour's rerun; never on the page), noNewerNote = true leaves out the box's own note on
-- a newer version (the page: its version line's note says it already), slotHeight() = the room to keep right under
-- the picks for what the caller puts there (the page: "Every character uses"; nil = none). Returns the frame, with
-- Refresh(), label, changes, choice (its picks), slot (the room under the picks) and newerNote.
---@param parent Frame
---@param get fun(): any
---@param set fun(value: any)
---@param canUnpick fun(): boolean
---@param noNewerNote boolean|nil
---@param slotHeight (fun(): number)|nil
---@return Frame
function M.ChoiceBox(parent, get, set, canUnpick, noNewerNote, slotHeight)
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetSize(SETUP_TEXT_WIDTH, Options.CHECKBOX_ROW)
  -- (the box's title: a line of text with the long form in its tip, no box to tick)
  local head = CreateFrame("Frame", nil, frame)
  head:SetSize(SETUP_TEXT_WIDTH, Options.CHECKBOX_ROW)
  head:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
  local label = Theme.Text(head:CreateFontString(nil, "ARTWORK"), "text")
  label:SetPoint("LEFT", head, "LEFT", 0, 0)
  label:SetText(SETUP_BOX_LABEL)
  Options.AddTip(head, nil, function()
    return SETUP_BOX_TIP:format(M.TargetProfile())
  end, M, label)

  -- The two choices, both on the face: a pick of one, like radio buttons. Nothing is written by a pick (the tour's
  -- Finish or the page's Apply asks first). On a tour's rerun a click on the picked one takes it back.
  local choice = CreateFrame("Frame", nil, frame)
  choice:SetSize(SETUP_TEXT_WIDTH, CHOICE_ROW * #M.CHOICE_ORDER)
  choice:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -4)
  local picks = {}
  for index, mode in ipairs(M.CHOICE_ORDER) do
    local pick = UI.Checkbox(choice, nil, M)
    UI.SetDevName(pick, "Set up " .. M.CHOICE_LABELS[mode])
    pick:SetPoint("TOPLEFT", choice, "TOPLEFT", 0, -(index - 1) * CHOICE_ROW)
    local pickLabel = Theme.Text(choice:CreateFontString(nil, "ARTWORK"), "text")
    pickLabel:SetPoint("LEFT", pick, "RIGHT", 6, 0)
    pickLabel:SetText(M.CHOICE_LABELS[mode] .. Dim() .. CHOICE_NOTES[mode] .. "|r")
    pick:SetScript(
      "OnClick",
      Core.Guard(M, "picking how to set up TSM", function()
        local unpick = ModeOf(get()) == mode and canUnpick()
        set(not unpick and mode)
      end)
    )
    pick.mode, pick.label = mode, pickLabel
    picks[index] = pick
  end

  choice.picks = picks
  -- (the room under the picks the caller fills; what the pick changes sits under it, flush with the title)
  local slot = CreateFrame("Frame", nil, frame)
  slot:SetSize(SETUP_TEXT_WIDTH, 0)
  slot:SetPoint("TOPLEFT", choice, "BOTTOMLEFT", 0, 0)
  local newerNote = Options.Note(frame, SETUP_TEXT_WIDTH) -- (a newer version: why one is picked)
  newerNote:SetPoint("TOPLEFT", slot, "BOTTOMLEFT", 0, -6)
  local changes = Theme.Text(frame:CreateFontString(nil, "ARTWORK"), "text")
  changes:SetWidth(SETUP_TEXT_WIDTH)
  changes:SetJustifyH("LEFT")
  -- (the closing paragraph: what stays and where to restore, a pad under the list)
  local closing = Theme.Text(frame:CreateFontString(nil, "ARTWORK"), "text")
  closing:SetWidth(SETUP_TEXT_WIDTH)
  closing:SetJustifyH("LEFT")
  closing:SetPoint("TOPLEFT", changes, "BOTTOMLEFT", 0, -PARAGRAPH_GAP)
  function frame.Refresh()
    local mode = ModeOf(get())
    for _, pick in ipairs(choice.picks) do
      pick:SetChecked(pick.mode == mode)
    end

    local slotRoom = slotHeight and slotHeight() or 0
    slot:SetHeight(slotRoom)
    changes:ClearAllPoints()
    local newer = mode and not noNewerNote and M.NewerNote() or ""
    newerNote:Set(newer, "warn")
    newerNote:SetShown(newer ~= "")
    local noteRoom = 0
    if newer ~= "" then
      noteRoom = (tonumber(newerNote:GetHeight()) or 0) + 6
      changes:SetPoint("TOPLEFT", newerNote, "BOTTOMLEFT", 0, -6)
    else
      changes:SetPoint("TOPLEFT", slot, "BOTTOMLEFT", 0, -6)
    end

    local text, closingText = "", ""
    if mode then
      text, closingText = SetupChangeText(mode)
    else
      text = Dim() .. UNPICKED_LINE .. "|r"
    end

    changes:SetText(text)
    closing:SetText(closingText)
    closing:SetShown(closingText ~= "")
    local closingRoom = closingText ~= "" and (PARAGRAPH_GAP + (tonumber(closing:GetStringHeight()) or 0)) or 0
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
  frame.closing, frame.slot = closing, slot
  return frame
end

-- Whether the box has something to offer (the tour's row and the page's own box alike)
M.ChoiceOffered = Offered

S.AddSetupRow(M, {
  key = "tsm",
  order = 10,
  -- (picked: the choice it starts on, the one last applied, else Keep)
  fill = function() return TSMPickAtStart() and M.Choice() or false end,
  plan = function(value)
    local mode = ModeOf(value)
    if mode then
      Core.ProfileMatch.Run()
    end -- (the ask names the profile TSM has now)

    if mode and M.CanApplyPreferred(mode) then
      return { reload = true, line = AskLine(mode) }
    end
  end,
  -- What it says goes in the setup's one line after the reload: what the Apply did (its report, taken here so it
  -- isn't said again as a login line), or why it couldn't
  apply = function(value)
    local mode = ModeOf(value)
    if not (mode and M.CanApplyPreferred(mode)) then
      return
    end

    local ok, why = M.Apply(nil, mode)
    if not ok then
      return why
    end

    Core.Sync.MarkSyncing() -- (this write is the sync: the next login takes TSM's groups as they are)
    return M.TakeReportLine()
  end,
  shown = Offered,
  -- (a new player's setup keeps one picked; a rerun's pick can be taken back)
  build = function(parent, get, set)
    return M.ChoiceBox(parent, get, set, function()
      return not S.SetupPending()
    end)
  end,
})
