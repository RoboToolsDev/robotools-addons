-- RT Tooltip: the button on its page that turns TSM's own Crafting and Disenchant blocks off, so RoboTools' two can
-- show in their place, and back on. It asks first and says what changes; what it does (after a backup) is
-- Blocks.lua's. A line under the button says so while TSM's are on, or why the last try didn't go through. The tour
-- shows the line and not the button: a choice there can write TSM's settings itself, when it finishes.

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Options, UI = Core.Options, Core.UI

local BUTTON_WIDTH, ROW_GAP = 220, 8
local OFF_BUTTON, ON_BUTTON = "Turn Off TSM's Blocks", "Turn TSM's Blocks Back On"
local OFF_POPUP, ON_POPUP = "ROBOTOOLS_RTTOOLTIP_TSM_BLOCKS_OFF", "ROBOTOOLS_RTTOOLTIP_TSM_BLOCKS_ON"
local OFF_ASK = "Turn off TSM's Crafting and Disenchant blocks?\n\n%s" ..
  "\n\nTSM's Mill, Prospect, Transform and Vendor Trade values share that switch, so they hide too." ..
  "\n\nYour setup is backed up first. You can turn them back on here."
local ON_ASK = "Turn TSM's Crafting and Disenchant blocks back on?\n\n%s RoboTools' own hide so " ..
  "nothing shows twice.\n\nYour setup is backed up first."
local IN_THEIR_PLACE = "RoboTools shows its own in their place."
local NOT_ON_YOUR_LINES = "RoboTools' own aren't all on your lines yet. Add these under Add sources: %s."
local AS_YOU_HAD_THEM, AS_TSM_SHIPS = "They go back to how you had them.", "They go back to TSM's own defaults."
local TOUR_LINE = "TSM is showing its own Crafting or Disenchant block. If setup doesn't turn them off, you can " ..
  "here once it's done."
local TSM_ON_LINE = "TSM is showing its own Crafting or Disenchant block, so RoboTools' version of it is hidden."

local whyNot -- why the click just now changed nothing: said once, gone the next time the page draws
local blockRow -- the button's row on the page

-- The popup's yes: does it, and the page shows what is so now
local function Switch(on)
  local ok, why = M.SetTSMBlocks(on)
  whyNot = not ok and why or nil
  M.optionsPage:Reload()
end

UI.Confirm(OFF_POPUP, OFF_ASK, function() Switch(false) end,
  { accept = "Turn Off", module = M, context = "turning TSM's tooltip blocks off" })
UI.Confirm(ON_POPUP, ON_ASK, function() Switch(true) end,
  { accept = "Turn On", module = M, context = "turning TSM's tooltip blocks back on" })

-- The question for what the button does now
local function Ask()
  if M.TSMBlocksOn() then
    local missing = M.MissingBlocks()
    UI.ShowConfirm(OFF_POPUP, #missing > 0 and NOT_ON_YOUR_LINES:format(table.concat(missing, ", ")) or IN_THEIR_PLACE)
  else
    UI.ShowConfirm(ON_POPUP, M.db.global.tsmBlocks and AS_YOU_HAD_THEM or AS_TSM_SHIPS)
  end
end

-- Adds the button and its line under anchor. Returns the line, for the page to put what comes next under it.
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@return Frame note
function M.CreateTSMBlocksRow(page, anchor)
  blockRow = CreateFrame("Frame", nil, page.panel)
  blockRow:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -ROW_GAP)
  blockRow:SetSize(BUTTON_WIDTH, Options.BUTTON_HEIGHT)
  local button = Options.SmallButton(blockRow, OFF_BUTTON, BUTTON_WIDTH)
  button:SetPoint("LEFT")
  local note = page:Note(blockRow, "")
  button:SetScript("OnClick", Core.Guard(M, "asking about TSM's tooltip blocks", function()
    local ok, why = M.CanChangeTSMBlocks()
    whyNot = not ok and why or nil
    if ok then Ask() else page:Reload() end
  end))
  M.tsmBlocksButton, M.tsmBlocksNote = button, note
  page:Loader(function()
    local isTour, isShowing, why = Options.Guide() ~= nil, M.TSMShowsAnyBlock(), whyNot
    whyNot = nil
    button:SetText(M.TSMBlocksOn() and OFF_BUTTON or ON_BUTTON)
    blockRow:SetShown(not isTour)
    blockRow:SetHeight(isTour and 1 or Options.BUTTON_HEIGHT)
    if why then
      note:Set(why, "bad")
    else
      note:Set(isShowing and (isTour and TOUR_LINE or TSM_ON_LINE) or "", "warn")
    end
  end)
  return note
end
