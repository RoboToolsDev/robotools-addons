--- RT Mat Link: Shift-clicks in TSM's Crafting window, on a recipe or a queue line

local _, ns = ...
local Core, M, S = ns.Core, ns.RTMatLink, ns.Suite
local UI = Core.UI

-- A see-through button over a queue line, since a click on the line itself would start the craft
local catcher

-- Only TSM's window counts: the game's own profession window keeps its own Shift-click
local isTSMCraftingShown = false

-- /rts debug matlink says in chat what a Shift-click sees
local isProbing = false
local lastProbeReport

local function PrintProbe(text)
  if isProbing then
    M:Print("[probe] " .. text:gsub("|", "||"))
  end
end

--- Find the spell ID in a recipe's chat link, nil for any other link
local function FindLinkSpellID(link)
  if type(link) ~= "string" then
    return
  end
  return tonumber(link:match("|Henchant:(%d+)") or link:match("|Hspell:(%d+)"))
end

--- Swap a recipe Shift-clicked in TSM's Crafting window for its link and mats
local function OnLinkInserted(link)
  local spellID = FindLinkSpellID(link)
  PrintProbe(
    ("linked %s (recipe %s, Shift %s, TSM Crafting window %s)"):format(
      tostring(link),
      tostring(spellID),
      tostring(IsShiftKeyDown()),
      tostring(isTSMCraftingShown)
    )
  )

  if spellID and IsShiftKeyDown() and isTSMCraftingShown and M.IsLinkMatsOn() then
    M.LinkRecipe(spellID, link)
  end
end

--- Say what's under the mouse, once each time it changes
local function PrintRowUnderMouse(craft, seenRows)
  local report
  if craft then
    report = "queue line: " .. craft.recipe
  else
    report = table.concat(seenRows or {}, " || ")
  end

  if report ~= lastProbeReport and report ~= "" then
    PrintProbe("under the mouse: " .. report)
  end

  lastProbeReport = report
end

--- Keep the button on the queue line under the mouse while Shift is held
local function PlaceCatcher(button)
  if not IsShiftKeyDown() then
    button:Hide()
    lastProbeReport = nil
    return
  end

  if button:IsShown() and button:IsMouseOver() then
    return
  end

  -- Out of the way first, so the frame under the mouse is TSM's again
  button:Hide()
  local row, craft, seenRows = M.FindQueueRow(isProbing)
  if isProbing then
    PrintRowUnderMouse(craft, seenRows)
  end

  if row then
    button.recipe = craft.recipe
    button:CoverFrame(row)
  end
end

local function OnCatcherClick(button, mouseButton)
  PrintProbe(("queue line click: %s (%s)"):format(tostring(button.recipe), tostring(mouseButton)))
  if mouseButton == "LeftButton" and button.recipe then
    M.LinkQueuedCraft(button.recipe)
  end
end

--- Watch for Shift only while TSM's Crafting window is open
local function OnCraftingWindow(isShown)
  isTSMCraftingShown = isShown and true or false
  catcher:Watch(isTSMCraftingShown)
  if not isShown then
    M.ResetPending()
  end
end

--- Start watching for Shift-clicks
function M.EnableClicks()
  catcher = UI.CreateClickCatcher(M, "putting a queued craft's mats in the chat box", OnCatcherClick, PlaceCatcher)
  M.catcher = catcher
  M.WatchCraftingWindow(OnCraftingWindow)

  local onLink = Core.Guard(M, "putting a recipe's mats in the chat box", OnLinkInserted)
  if ChatEdit_InsertLink then
    hooksecurefunc("ChatEdit_InsertLink", onLink)
  elseif ChatFrameUtil and ChatFrameUtil.InsertLink then
    hooksecurefunc(ChatFrameUtil, "InsertLink", onLink)
  end
end

S.AddDebugCommand("matlink", M, "RT Mat Link: say what a Shift-click on a craft line sees (again: stop)", function()
  isProbing = not isProbing
  lastProbeReport = nil
  M:Print(
    isProbing and "Probe on: Shift-click a queue line or a recipe line. /rts debug matlink again stops it."
      or "Probe off."
  )
end)
