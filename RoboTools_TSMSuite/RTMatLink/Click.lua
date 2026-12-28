--[[
  RT Mat Link's Shift-clicks in TSM's Crafting window.
  A recipe line: TSM links the recipe as always, then this swaps that link for the recipe's link and its mats.
  A queue line: a click there would start the craft, so while Shift is held a see-through button takes it instead.
]]

local _, ns = ...
local Core, M, S = ns.Core, ns.RTMatLink, ns.Suite
local UI = Core.UI

-- The see-through button over a queue line
local catcher

-- Only TSM's window counts: the game's own profession window keeps its own Shift-click
local tsmCraftingShown = false

-- /rts debug matlink says in chat what a Shift-click sees, and repeats a queue line only when it changes
local probing = false
local lastSeen

local function Probe(text)
  if probing then
    M:Print("[probe] " .. text:gsub("|", "||"))
  end
end

--- Read the spell ID from a recipe's chat link, or nil from any other link
local function RecipeLinkSpellID(link)
  if type(link) ~= "string" then
    return
  end
  return tonumber(link:match("|Henchant:(%d+)") or link:match("|Hspell:(%d+)"))
end

--- Swap a recipe Shift-clicked in TSM's Crafting window for its link and mats
local function OnLinkInserted(link)
  local spellID = RecipeLinkSpellID(link)
  Probe(
    ("linked %s (recipe %s, Shift %s, TSM Crafting window %s)"):format(
      tostring(link),
      tostring(spellID),
      tostring(IsShiftKeyDown()),
      tostring(tsmCraftingShown)
    )
  )

  if spellID and IsShiftKeyDown() and tsmCraftingShown and M.LinkMatsOn() then
    M.LinkRecipe(spellID, link)
  end
end

--- Keep the button on the queue line under the mouse while Shift is held (every frame that TSM's window is open)
local function PlaceCatcher(button)
  if not IsShiftKeyDown() then
    button:Hide()
    lastSeen = nil
    return
  end

  if button:IsShown() and button:IsMouseOver() then
    return
  end

  -- Out of the way first, so the frame under the mouse is TSM's again
  button:Hide()
  local row, craft, seen = M.QueueRowAt(probing)
  if probing then
    local report = craft and ("queue line: " .. craft.recipe) or table.concat(seen or {}, " || ")
    if report ~= lastSeen and report ~= "" then
      Probe("under the mouse: " .. report)
    end

    lastSeen = report
  end

  if row then
    button.recipe = craft.recipe
    button:Cover(row)
  end
end

local function OnCatcherClick(button, mouseButton)
  Probe(("queue line click: %s (%s)"):format(tostring(button.recipe), tostring(mouseButton)))
  if mouseButton == "LeftButton" and button.recipe then
    M.LinkQueued(button.recipe)
  end
end

local function OnCraftingWindow(shown)
  tsmCraftingShown = shown and true or false
  catcher:Watch(tsmCraftingShown)
  if not shown then
    M.ResetPending()
  end
end

--- Start watching for Shift-clicks (M:OnEnable calls this)
function M.EnableClicks()
  catcher = UI.ClickCatcher(M, "putting a queued craft's mats in the chat box", OnCatcherClick, PlaceCatcher)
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
  probing = not probing
  lastSeen = nil
  M:Print(
    probing and "Probe on: Shift-click a queue line or a recipe line. /rts debug matlink again stops it."
      or "Probe off."
  )
end)
