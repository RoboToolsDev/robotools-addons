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

local function PickPlural(count, singular, plural)
  return count == 1 and singular or plural
end

--- Write how the ask starts: the levers that change in TSM, or why its custom sources are written again
local function BuildChangeText(plan)
  local lines = {}
  for _, waitingLever in ipairs(plan.waiting) do
    local lever = Levers.FindLever(waitingLever.name)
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

    return text
  end

  if plan.formulasChanged then
    return text
      .. ". This version of RoboTools changed its default logic, and TSM still has its custom sources "
      .. "from before."
  end
  return text .. ". The ones in TSM now aren't any RoboTools wrote (an edit in TSM or an imported setup)."
end

--- Write which old sources the update takes out, and which of the player's own stay. "" for neither
local function BuildSourcesText(plan)
  local text = ""
  if #plan.removed > 0 then
    text = ("\n\nIt takes out %d old RoboTools custom %s nothing uses: %s."):format(
      #plan.removed,
      PickPlural(#plan.removed, "source", "sources"),
      table.concat(plan.removed, ", ")
    )
  end

  if #plan.kept > 0 then
    text = text
      .. ("\n\nYour own %s %s yours: TSM reads it there, not the levers."):format(
        table.concat(plan.kept, ", "),
        PickPlural(#plan.kept, "stays", "stay")
      )
  end

  return text
end

--- Write the whole ask from the plan, the reload included
local function BuildAskText(plan)
  local text = BuildChangeText(plan) .. BuildSourcesText(plan)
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

--- Ask before the update, or say why it can't run
local function OnUpdateClicked(page)
  local plan = updater and updater.plan()
  if not plan or not plan.outOfDate then
    return page:Reload()
  end

  -- A write that would be refused says why now, before the ask
  local ok, reason = updater.check()
  if not ok then
    return S:Print(reason)
  end

  UI.ShowConfirm(UPDATE_POPUP, BuildAskText(plan))
end

--- Get the line on where TSM stands with the levers, and its color's name (nil for a plain line)
local function GetStateLine()
  local waitingLevers, leversFrom = Prices.GetWaitingLevers(), Prices.GetLeversFrom()
  if not updater then
    return "TSM can't be updated from here right now.", "bad"
  end

  if #waitingLevers > 0 then
    return ("%d changed %s %s for Update TSM. Until then TSM and the Suggest keep the old %s."):format(
      #waitingLevers,
      PickPlural(#waitingLevers, "lever", "levers"),
      PickPlural(#waitingLevers, "waits", "wait"),
      PickPlural(#waitingLevers, "value", "values")
    ),
      "warn"
  end

  if leversFrom == "unmatched" then
    return "RoboTools' custom sources in TSM aren't the ones it wrote (an edit in TSM or an imported "
      .. "setup). Update TSM writes them from these levers.",
      "warn"
  end

  if leversFrom == "wanted" then
    return "Your TSM has none of RoboTools' custom sources, so the Suggest uses these levers as you change them."
  end

  if Prices.HaveFormulasChanged() then
    return "This version of RoboTools changed its default logic. Update TSM writes its custom sources in "
      .. "TSM again from these levers.",
      "warn"
  end

  return "TSM and the Suggest use these levers."
end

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
      OnUpdateClicked(page)
    end)
  )
  page.updateButton, page.updateNote = button, stateNote

  --- Show where TSM stands. It's the page's onChange too, so a lever that's typed or reset moves it at once
  function page.RefreshUpdate()
    stateNote:Set(GetStateLine())
    local canUpdate = updater ~= nil and Prices.IsOutOfDate()
    button:SetEnabled(canUpdate)
    Options.SetGlow(button, canUpdate)
  end

  page:AddLoader(page.RefreshUpdate)
  return button
end

local function BuildLeverTip(lever)
  return ("%s\n\nDefault: %s. From %s to %s."):format(
    lever.line,
    Levers.GetValueText(lever.name, lever.default),
    Levers.GetValueText(lever.name, lever.min),
    Levers.GetValueText(lever.name, lever.max)
  )
end

--- Save a typed value on its lever. Returns why it was refused, or nil
local function SaveTypedLever(name, text)
  local value, reason = Levers.Parse(name, text)
  if not value then
    return reason
  end

  local ok, refusal = Levers.Set(name, value)
  if ok then
    return nil
  end
  return refusal
end

--- Add a lever's row: its value, the default or why the typed one won't do, and Reset while it isn't the default
local function AddLeverRow(page, anchor, lever)
  local name, refusal = lever.name, nil
  local defaultText = Levers.GetValueText(name, lever.default)
  local tip = BuildLeverTip(lever)

  local function GetText()
    return Levers.GetValueText(name, Levers.Get(name))
  end

  local function SetText(text) refusal = SaveTypedLever(name, text) end

  local function ShowStatus(status)
    if refusal then
      Options.SetCheckStatus(status, false, refusal)
    else
      status:SetText(Options.GetCode("dim") .. "Default " .. defaultText .. "|r")
    end
  end

  local resetButton = {
    text = RESET_BUTTON,
    width = RESET_WIDTH,
    tip = "Back to the default, " .. defaultText .. ".",
    onClick = function()
      refusal = nil
      Levers.Set(name, lever.default)
    end,
    shown = function() return Levers.Get(name) ~= lever.default end,
  }

  return page:AddEditRow(
    anchor,
    lever.title,
    GetText,
    SetText,
    ShowStatus,
    tip,
    nil,
    "global.levers." .. name,
    { button = resetButton }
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
