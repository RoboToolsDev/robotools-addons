-- The Suite, part of Suite.lua: the Levers page, under the Suite's. Every number of the default logic that is our
-- choice (Core.Levers), section by section, each with its value, its default, one line in its tip and a Reset;
-- account-wide, saved as soon as it's typed. A lever change waits for Update TSM, so the Suggest and TSM's custom
-- sources switch together (Core.Prices.Waiting says which levers wait). The write is RT Setup's, offered with
-- S.SetLeverWriter (the Suite never calls a module). Loads after Suite/Options.lua; S.CreateOptions there calls
-- S.CreateLeversPage.

local _, ns = ...
local Core = ns.Core
local UI, Options, Levers, Prices = Core.UI, Core.Options, Core.Levers, Core.Prices
local S = ns.Suite

local PAGE_TITLE = "Levers"
local UPDATE_BUTTON = "Update TSM"
local UPDATE_POPUP = "ROBOTOOLS_SUITE_UPDATE_TSM"
local UPDATE_WIDTH = 140
local RESET_BUTTON = "Reset"
local RESET_WIDTH = 60

-- What RT Setup offers: plan() -> what Update TSM would do (RTSetup's M.PlanLeverWrite) or nil, check() -> true, or
-- false + why (asked before the ask; changes nothing), write() -> runs inside the reload (UI.Reload's prepare) and
-- keeps what stopped it for the line after the reload, waitingNote() -> the ask's line about group moves it cancels
-- ("" for none)
local updater

---RT Setup offers the write behind Update TSM (once, when its files load)
---@param M RoboTools.Module
---@param offer { plan: function, check: function, write: function, waitingNote: function }
function S.SetLeverWriter(M, offer)
  updater = { module = M, plan = offer.plan, check = offer.check, write = offer.write, waitingNote = offer.waitingNote }
end

local function Plural(count, one, many)
  return count == 1 and one or many
end

-- The ask, from the plan: which levers change in TSM (from what to what), RoboTools' old sources it takes out, the
-- player's same-named sources it leaves, the backup, waiting group moves, the reload
local function AskText(plan)
  local lines = {}
  for _, waiting in ipairs(plan.waiting) do
    local lever = Levers.Info(waiting.name)
    lines[#lines + 1] = ("%s: %s to %s"):format(
      lever.title,
      Levers.Text(waiting.name, waiting.inTSM),
      Levers.Text(waiting.name, waiting.wanted)
    )
  end

  local text = "Update TSM?\n\nRoboTools writes its custom sources in TSM again with your levers"
  if #lines > 0 then
    text = text .. ":\n" .. table.concat(lines, "\n")
    if plan.formulasChanged then
      text = text .. "\nIt also brings TSM up to this version of RoboTools' default logic."
    end
  elseif plan.formulasChanged then
    text = text
      .. ". This version of RoboTools changed its default logic, and TSM still has its custom sources "
      .. "from before."
  else
    text = text .. ". The ones in TSM now aren't any RoboTools wrote (an edit in TSM or an imported setup)."
  end

  if #plan.removed > 0 then
    text = text
      .. ("\n\nIt takes out %d old RoboTools custom %s nothing uses: %s."):format(
        #plan.removed,
        Plural(#plan.removed, "source", "sources"),
        table.concat(plan.removed, ", ")
      )
  end

  if #plan.kept > 0 then
    text = text
      .. ("\n\nYour own %s %s yours: TSM reads it there, not the levers."):format(
        table.concat(plan.kept, ", "),
        Plural(#plan.kept, "stays", "stay")
      )
  end

  local note = updater.waitingNote
    and Core.SafeCall(updater.module, "counting waiting group moves", updater.waitingNote)
  return text .. (note or "") .. "\n\nYour UI will reload."
end

-- The Accept: the reload is asked for first and the write runs in it (UI.Reload's prepare: the
-- write cancels waiting group moves, which redraws footers, and a reload asked for after that can be blocked). What
-- stops it is said after the reload; the check before the ask makes that rare.
UI.Confirm(UPDATE_POPUP, "%s", function()
  if updater then
    UI.Reload(nil, updater.write)
  end
end, { accept = UPDATE_BUTTON, module = S, context = "updating TSM with your levers" })

-- The Update TSM section: one line on where TSM stands with the levers, and the button (lit while it has something
-- to write: a lever waits, TSM's short list isn't a write of ours, or a formula changed since that write)
local function AddUpdateSection(page, anchor)
  anchor = page:Header(anchor, "Your Levers in TSM")
  local stateNote = page:Note(anchor)
  local button = Options.SmallButton(page.panel, UPDATE_BUTTON, UPDATE_WIDTH)
  button:SetPoint("TOPLEFT", stateNote, "BOTTOMLEFT", 0, -10)
  Options.AddTip(button, nil, "Writes RoboTools' custom sources in TSM again with your levers, then reloads.", S)
  button:SetScript(
    "OnClick",
    Core.Guard(S, "asking before updating TSM", function()
      local plan = updater and updater.plan()
      if not plan or not plan.outOfDate then
        return page:Reload()
      end

      -- (a write that would be refused says why now, before the ask)
      local ok, why = updater.check()
      if not ok then
        return S:Print(why)
      end

      UI.ShowConfirm(UPDATE_POPUP, AskText(plan))
    end)
  )
  page.updateButton, page.updateNote = button, stateNote
  -- (also the page's onChange: a lever typed or reset moves the line and the button at once). A line that asks for
  -- a look is a state note (warn: Update TSM has work; bad: it can't); the all-is-well lines stay plain.
  function page.RefreshUpdate()
    local waiting, from, text, state = Prices.Waiting(), Prices.LeversFrom(), nil, nil
    if not updater then
      text, state = "TSM can't be updated from here right now.", "bad"
    elseif #waiting > 0 then
      text, state =
        ("%d changed %s %s for Update TSM. Until then TSM and the Suggest keep the old %s."):format(
          #waiting,
          Plural(#waiting, "lever", "levers"),
          Plural(#waiting, "waits", "wait"),
          Plural(#waiting, "value", "values")
        ),
        "warn"
    elseif from == "unmatched" then
      text, state =
        "RoboTools' custom sources in TSM aren't the ones it wrote (an edit in TSM or an imported "
          .. "setup). Update TSM writes them from these levers.",
        "warn"
    elseif from == "wanted" then
      text = "Your TSM has none of RoboTools' custom sources, so the Suggest uses these levers as you change them."
    elseif Prices.FormulasChanged() then
      text, state =
        "This version of RoboTools changed its default logic. Update TSM writes its custom sources in "
          .. "TSM again from these levers.",
        "warn"
    else
      text = "TSM and the Suggest use these levers."
    end

    stateNote:Set(text, state)
    local can = updater ~= nil and Prices.OutOfDate()
    button:SetEnabled(can)
    Options.Glow(button, can)
  end

  page:Loader(page.RefreshUpdate)
  return button
end

-- One lever's row: its value (typed as players read it), its default beside it (or why what was typed can't be its
-- value), Reset while it isn't the default; its line, default and bounds in the tip
local function AddLeverRow(page, anchor, lever)
  local name, errorText = lever.name, nil
  local defaultText = Levers.Text(name, lever.default)
  local tip = ("%s\n\nDefault: %s. From %s to %s."):format(
    lever.line,
    defaultText,
    Levers.Text(name, lever.min),
    Levers.Text(name, lever.max)
  )
  return page:EditRow(
    anchor,
    lever.title,
    function() return Levers.Text(name, Levers.Get(name)) end,
    function(text)
      local value, why = Levers.Parse(name, text)
      if value then
        local ok, whyNot = Levers.Set(name, value)
        why = not ok and whyNot or nil
      end

      errorText = why
    end,
    function(status)
      if errorText then
        Options.SetCheckStatus(status, false, errorText)
      else
        status:SetText(Options.Code("dim") .. "Default " .. defaultText .. "|r")
      end
    end,
    tip,
    nil,
    "global.levers." .. name,
    {
      button = {
        text = RESET_BUTTON,
        width = RESET_WIDTH,
        tip = "Back to the default, " .. defaultText .. ".",
        onClick = function()
          errorText = nil
          Levers.Set(name, lever.default)
        end,
        shown = function() return Levers.Get(name) ~= lever.default end,
      },
    }
  )
end

---The Levers page, under the Suite's (S.CreateOptions)
function S.CreateLeversPage()
  local page = Options.NewPage(S, { title = PAGE_TITLE, parent = S.page, noEnable = true })
  S.leversPage = page
  local anchor =
    page:Text(page.title, "The numbers RoboTools' default logic decides with, for your whole account.", nil, -8)
  anchor = AddUpdateSection(page, anchor)
  page.onChange = page.RefreshUpdate
  for _, section in ipairs(Levers.SECTIONS) do
    anchor = page:Header(anchor, section.title)
    for _, lever in ipairs(Levers.LIST) do
      if lever.section == section.key then
        anchor = AddLeverRow(page, anchor, lever)
      end
    end
  end

  page:Register()
end
