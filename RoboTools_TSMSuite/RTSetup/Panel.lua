-- RT Setup: the setup's row (/rts setup), split off Options.lua by job, drawn in the Suite page's TSM Sync and
-- Backups while the tour is on the Suite's step (Options.lua's AddSetupFace): "Use RoboTools' TSM settings", the
-- Suite page's Apply in the step's one reload, with the two choices under the box
-- (Add to my profile, first and picked unless Start fresh was the one last applied; Start fresh). Ticked, the step's
-- last Continue asks, then backs up, applies by the choice and reloads with the rest; unticked, nothing is written to
-- TSM. What the choice changes
-- is on the box's face, under it (the player agrees first): the counts when the player's TSM isn't brand new, each
-- naming what it changes and the shared ones saying every profile has them, Start fresh's move of every character to
-- its profile, Add's "nothing of yours goes or moves", and where to restore the backup. Folded away when TSM isn't
-- there or already holds them. Its value is the choice (M.MODE_ADD / M.MODE_FRESH) while ticked, false unticked;
-- nothing is saved for it (TSMPickAtStart). Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTSetup, ns.Suite
local Options, Theme, UI = Core.Options, Core.Theme, Core.UI

local function Dim() return Options.Code("dim") end -- (read as each line is written, so a theme switch shows)
local SETUP_TEXT_WIDTH = 520 -- the box's text and what it changes
local CHOICE_ROW = 26 -- each choice's line under the box
-- (after each choice's name: why to pick it)
local CHOICE_NOTES = { [M.MODE_ADD] = " (recommended)", [M.MODE_FRESH] = (" in a new profile, \"%s\""):format(
  M.PREFERRED_PROFILE) }
local SETUP_BOX_LABEL = "Use RoboTools' TSM settings (backed up first)"
local UNTICKED_LINE = "Your TSM stays as it is. Without these settings most items get No Suggestion until you " ..
  "add your own."
local UNTICKED_AFTER_LINE = "Your TSM was left as it is, so most items get No Suggestion until you add your own " ..
  "settings (/rts setup to use RoboTools')."

-- What the choice does, as the setup shows it under the box: short on a brand-new TSM (the long one read as
-- too much), the box's tip has the long form; on a TSM with the player's own things in it, the counts
-- (why the box is ticked on a rerun, M.NewerNote, is a warn note above this text: Options.Note)
local function SetupChangeText(mode)
  if M.IsCleanTSM() then
    if mode == M.MODE_ADD then
      return ("Adds our price sources, groups and operations to the TSM profile you're on, \"%s\". No " ..
        "character changes profile."):format(tostring(M.Profile())) .. M.WaitingNote()
    end
    return ("Puts all your characters on a new TSM profile, \"%s\", with our price sources, groups " ..
      "and settings."):format(M.PREFERRED_PROFILE) .. M.WaitingNote()
  end
  return M.PreviewText(nil, true, mode) .. M.WaitingNote()
end
local SETUP_BOX_TIP = ("RoboTools' recommended custom sources, groups, operations and settings. Add to my profile " ..
  "puts them in the TSM profile you're on, beside your own. Start fresh makes a TSM profile, \"%s\", and moves " ..
  "every character to it. Your TSM is backed up first."):format(M.PREFERRED_PROFILE)

-- The pick's line in the ask before the Suite step's reload (%s = the TSM profile it goes into)
local ASK_LINES = {
  [M.MODE_ADD] = "Back up your TSM, then add RoboTools' TSM settings to your profile \"%s\".",
  [M.MODE_FRESH] = "Back up your TSM, then make the TSM profile \"%s\" and move every character to it.",
}
local function TargetProfileName(mode)
  return mode == M.MODE_FRESH and M.PREFERRED_PROFILE or M.Profile()
end

-- Whether the box starts ticked: for a new player's setup; on a rerun only when a newer version of the Preferred
-- settings is out than the one applied, so a rerun never re-applies them over the player's own TSM changes unless
-- they tick it (never applied, a skipped tour included: unticked)
local function TSMPickAtStart()
  return S.SetupPending() or M.NewerThanApplied()
end

-- The choice a row value means: M.MODE_ADD or M.MODE_FRESH, the one the box starts on for any other "ticked"
-- value, nil unticked
local function ModeOf(value)
  if value == M.MODE_ADD or value == M.MODE_FRESH then return value end
  if value then return M.Choice() end
end

-- Whether the box is offered: TSM is there and the choice it starts on would change something; before anything
-- was ever applied, either choice will do (a Start fresh always has its own profile to fill)
local function Offered()
  if M.CanApplyPreferred(M.Choice()) then return true end
  return M.db.global.applied == nil and M.CanApplyPreferred(M.MODE_FRESH)
end

S.AddSetupRow(M, { key = "tsm", order = 10,
  -- (ticked: the choice it starts on, the one last applied, else Add)
  fill = function() return TSMPickAtStart() and M.Choice() or false end,
  plan = function(value)
    local mode = ModeOf(value)
    if mode and M.CanApplyPreferred(mode) then
      return { reload = true, line = ASK_LINES[mode]:format(tostring(TargetProfileName(mode))) }
    end
    if (mode ~= nil) ~= (TSMPickAtStart() and true or false) then return {} end -- (only the line after the reload)
  end,
  -- What it says goes in the setup's one line after the reload: what the Apply did (its report, taken here so it
  -- isn't said again as a login line), why it couldn't, or that TSM was left as it is (only for someone who never
  -- applied them: one who did still has a Suggest to go on)
  apply = function(value)
    local mode = ModeOf(value)
    if not mode then return M.db.global.applied == nil and UNTICKED_AFTER_LINE or nil end
    if not M.CanApplyPreferred(mode) then return end
    local ok, why = M.Apply(nil, mode)
    if not ok then return why end
    Core.Sync.MarkSyncing() -- (this write is the sync: the next login takes TSM's groups as they are)
    return M.TakeReportLine()
  end,
  shown = Offered,
  build = function(parent, get, set)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(SETUP_TEXT_WIDTH, Options.CHECKBOX_ROW)
    local checkbox = UI.Checkbox(frame, nil, M)
    UI.SetDevName(checkbox, "Set up " .. SETUP_BOX_LABEL)
    checkbox:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    local label = Theme.Text(frame:CreateFontString(nil, "ARTWORK"), "text")
    label:SetPoint("LEFT", checkbox, "RIGHT", 6, 0)
    label:SetText(SETUP_BOX_LABEL)
    Options.AddTip(checkbox, nil, SETUP_BOX_TIP, M, label)
    local textLeft = Options.CHECKBOX_ROW + 6
    -- The two choices, both on the face while the box is ticked (a dropdown hid the recommended one): a
    -- pick of one, like radio buttons; picking one keeps the box ticked. Nothing is written until the step's reload.
    local choice = CreateFrame("Frame", nil, frame)
    choice:SetSize(SETUP_TEXT_WIDTH - textLeft, CHOICE_ROW * #M.CHOICE_ORDER)
    choice:SetPoint("TOPLEFT", checkbox, "BOTTOMLEFT", textLeft, -4)
    local picks = {}
    for index, mode in ipairs(M.CHOICE_ORDER) do
      local pick = UI.Checkbox(choice, nil, M)
      UI.SetDevName(pick, "Set up " .. M.CHOICE_LABELS[mode])
      pick:SetPoint("TOPLEFT", choice, "TOPLEFT", 0, -(index - 1) * CHOICE_ROW)
      local pickLabel = Theme.Text(choice:CreateFontString(nil, "ARTWORK"), "text")
      pickLabel:SetPoint("LEFT", pick, "RIGHT", 6, 0)
      pickLabel:SetText(M.CHOICE_LABELS[mode] .. Dim() .. CHOICE_NOTES[mode] .. "|r")
      pick:SetScript("OnClick", Core.Guard(M, "picking how to use the TSM settings in the setup", function()
        set(mode)
      end))
      pick.mode, pick.label = mode, pickLabel
      picks[index] = pick
    end
    choice.picks = picks
    local newerNote = Options.Note(frame, SETUP_TEXT_WIDTH - textLeft) -- (a newer version: why it's ticked)
    newerNote:SetPoint("TOPLEFT", choice, "BOTTOMLEFT", 0, -6)
    local changes = Theme.Text(frame:CreateFontString(nil, "ARTWORK"), "text")
    changes:SetWidth(SETUP_TEXT_WIDTH - textLeft)
    changes:SetJustifyH("LEFT")
    -- (ticking starts on the choice the box would have started on: the one last applied, else Add)
    checkbox:SetScript("OnClick", Core.Guard(M, "picking the TSM settings in the setup", function(self)
      set(self:GetChecked() and M.Choice() or false)
    end))
    function frame.Refresh()
      local mode = ModeOf(get())
      checkbox:SetChecked(mode ~= nil)
      choice:SetShown(mode ~= nil)
      for _, pick in ipairs(choice.picks) do pick:SetChecked(pick.mode == mode) end
      changes:ClearAllPoints()
      local newer = mode and M.NewerNote() or ""
      newerNote:Set(newer, "warn")
      newerNote:SetShown(newer ~= "")
      local noteRoom = 0
      if mode then
        local above = choice
        if newer ~= "" then
          above, noteRoom = newerNote, (tonumber(newerNote:GetHeight()) or 0) + 6
        end
        changes:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -6)
        changes:SetText(SetupChangeText(mode))
      else
        changes:SetPoint("TOPLEFT", checkbox, "BOTTOMLEFT", textLeft, -4)
        changes:SetText(Dim() .. UNTICKED_LINE .. "|r")
      end
      frame:SetHeight(Options.CHECKBOX_ROW + 4 + (mode and CHOICE_ROW * #M.CHOICE_ORDER + 6 or 0) + noteRoom
        + (tonumber(changes:GetStringHeight()) or 0))
    end
    frame.box, frame.changes, frame.choice, frame.newerNote = checkbox, changes, choice, newerNote
    return frame
  end,
})
