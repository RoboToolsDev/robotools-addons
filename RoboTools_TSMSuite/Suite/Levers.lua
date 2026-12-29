--[[
  The Levers page: every number of the default logic that's our choice. A change waits for Update TSM, so the Suggest
  and TSM's custom sources switch together.
]]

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

-- What RT Setup gave S.SetLeverWriter. The Suite never calls a module, so the module hands its write in
local updater

--[[
  Take the write behind Update TSM from RT Setup, once as its files load.
  plan(): what Update TSM would do, or nil
  check(): true, or false + why. It's asked before the ask, and changes nothing
  write(): runs inside the reload, and keeps what stopped it for a line after the reload
  waitingNote(): the ask's line about the group moves it cancels, "" for none
]]
---@param M RoboTools.Module
---@param offer { plan: function, check: function, write: function, waitingNote: function }
function S.SetLeverWriter(M, offer)
  updater = { module = M, plan = offer.plan, check = offer.check, write = offer.write, waitingNote = offer.waitingNote }
end

local function WritePlural(count, singular, plural)
  return count == 1 and singular or plural
end

--- Write the ask from the plan: the levers that change in TSM, what goes, what stays, and the reload
local function GetAskText(plan)
  local lines = {}
  for _, waitingLever in ipairs(plan.waiting) do
    local lever = Levers.GetLever(waitingLever.name)
    lines[#lines + 1] = ("%s: %s to %s"):format(
      lever.title,
      Levers.GetValueText(waitingLever.name, waitingLever.inTSM),
      Levers.GetValueText(waitingLever.name, waitingLever.wanted)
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
        WritePlural(#plan.removed, "source", "sources"),
        table.concat(plan.removed, ", ")
      )
  end

  if #plan.kept > 0 then
    text = text
      .. ("\n\nYour own %s %s yours: TSM reads it there, not the levers."):format(
        table.concat(plan.kept, ", "),
        WritePlural(#plan.kept, "stays", "stay")
      )
  end

  local note = updater.waitingNote
    and Core.RunSafely(updater.module, "counting waiting group moves", updater.waitingNote)
  return text .. (note or "") .. "\n\nYour UI will reload."
end

-- Ask for the reload first and write inside it. The write redraws footers, and a reload after that can be blocked
UI.CreateConfirm(UPDATE_POPUP, "%s", function()
  if updater then
    UI.Reload(nil, updater.write)
  end
end, { accept = UPDATE_BUTTON, module = S, context = "updating TSM with your levers" })

--- Add Update TSM: a line on where TSM stands with the levers, and the button, lit while there's something to write
local function AddUpdateSection(page, anchor)
  anchor = page:AddHeader(anchor, "Your Levers in TSM")
  local stateNote = page:AddNote(anchor)
  local button = Options.CreateSmallButton(page.panel, UPDATE_BUTTON, UPDATE_WIDTH)
  button:SetPoint("TOPLEFT", stateNote, "BOTTOMLEFT", 0, -10)
  Options.AddTip(button, nil, "Writes RoboTools' custom sources in TSM again with your levers, then reloads.", S)
  button:SetScript(
    "OnClick",
    Core.Guard(S, "asking before updating TSM", function()
      local plan = updater and updater.plan()
      if not plan or not plan.outOfDate then
        return page:Reload()
      end

      -- A write that would be refused says why now, before the ask
      local ok, reason = updater.check()
      if not ok then
        return S:Print(reason)
      end

      UI.ShowConfirm(UPDATE_POPUP, GetAskText(plan))
    end)
  )
  page.updateButton, page.updateNote = button, stateNote

  --- Show where TSM stands. It's the page's onChange too, so a lever that's typed or reset moves it at once
  function page.RefreshUpdate()
    local waitingLevers, from, text, state = Prices.GetWaitingLevers(), Prices.GetLeversFrom(), nil, nil
    if not updater then
      text, state = "TSM can't be updated from here right now.", "bad"
    elseif #waitingLevers > 0 then
      text, state =
        ("%d changed %s %s for Update TSM. Until then TSM and the Suggest keep the old %s."):format(
          #waitingLevers,
          WritePlural(#waitingLevers, "lever", "levers"),
          WritePlural(#waitingLevers, "waits", "wait"),
          WritePlural(#waitingLevers, "value", "values")
        ),
        "warn"
    elseif from == "unmatched" then
      text, state =
        "RoboTools' custom sources in TSM aren't the ones it wrote (an edit in TSM or an imported "
          .. "setup). Update TSM writes them from these levers.",
        "warn"
    elseif from == "wanted" then
      text = "Your TSM has none of RoboTools' custom sources, so the Suggest uses these levers as you change them."
    elseif Prices.HaveFormulasChanged() then
      text, state =
        "This version of RoboTools changed its default logic. Update TSM writes its custom sources in "
          .. "TSM again from these levers.",
        "warn"
    else
      text = "TSM and the Suggest use these levers."
    end

    stateNote:Set(text, state)
    local can = updater ~= nil and Prices.IsOutOfDate()
    button:SetEnabled(can)
    Options.SetGlow(button, can)
  end

  page:AddLoader(page.RefreshUpdate)
  return button
end

--- Add a lever's row: its value, the default or why the typed one won't do, and Reset while it isn't the default
local function AddLeverRow(page, anchor, lever)
  local name, errorText = lever.name, nil
  local defaultText = Levers.GetValueText(name, lever.default)
  local tip = ("%s\n\nDefault: %s. From %s to %s."):format(
    lever.line,
    defaultText,
    Levers.GetValueText(name, lever.min),
    Levers.GetValueText(name, lever.max)
  )
  return page:AddEditRow(
    anchor,
    lever.title,
    function() return Levers.GetValueText(name, Levers.Get(name)) end,
    function(text)
      local value, reason = Levers.Parse(name, text)
      if value then
        local ok, refusal = Levers.Set(name, value)
        reason = not ok and refusal or nil
      end

      errorText = reason
    end,
    function(status)
      if errorText then
        Options.SetCheckStatus(status, false, errorText)
      else
        status:SetText(Options.GetCode("dim") .. "Default " .. defaultText .. "|r")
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

--- Make the Levers page, under the Suite's
function S.CreateLeversPage()
  local page = Options.NewPage(S, { title = PAGE_TITLE, parent = S.page, noEnable = true })
  S.leversPage = page
  local anchor =
    page:AddText(page.title, "The numbers RoboTools' default logic decides with, for your whole account.", nil, -8)
  anchor = AddUpdateSection(page, anchor)
  page.onChange = page.RefreshUpdate
  for _, section in ipairs(Levers.SECTIONS) do
    anchor = page:AddHeader(anchor, section.title)
    for _, lever in ipairs(Levers.LIST) do
      if lever.section == section.key then
        anchor = AddLeverRow(page, anchor, lever)
      end
    end
  end

  page:Register()
end
