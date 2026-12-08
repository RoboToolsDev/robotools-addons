-- RT Mat Link: Shift-click on a craft line puts its mats in the chat box (you press Enter).
-- A recipe line (TSM's Crafting window or the game's profession window) links the recipe into chat as always;
-- right after, this swaps that link for the recipe's mats (one craft). A queue line in TSM's Crafting window would
-- start the craft, so while Shift is held a see-through button sits on the queue line under the mouse and takes the
-- click instead (the queued amount). What goes in the chat box comes from RTMatLink.lua.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTMatLink, ns.Suite
local UI = Core.UI

local catcher -- the see-through button over the queue line under the mouse (UI.ClickCatcher)
local tsmCraftingShown = false
local probing = false -- /rts debug matlink: say in chat what a Shift-click sees
local lastSeen -- the probe's last report from the queue list, so it speaks only when that changes

local function Probe(text)
  if probing then M:Print("[probe] " .. text:gsub("|", "||")) end
end

-- TSM's Crafting window or the game's own profession window is open
local function ProfessionWindowOpen()
  local function Shown(frame) return type(frame) == "table" and frame.IsShown and frame:IsShown() end
  return tsmCraftingShown or Shown(ProfessionsFrame) or Shown(TradeSkillFrame) or false
end

-- The spell ID in a recipe's chat link, or nil when the link isn't a recipe's
local function RecipeLinkSpellID(link)
  if type(link) ~= "string" then return end
  return tonumber(link:match("|Henchant:(%d+)") or link:match("|Hspell:(%d+)"))
end

-- Something was linked into chat. A recipe, Shift-clicked in a profession window: its mats take the link's place.
local function OnLinkInserted(link)
  local spellID = RecipeLinkSpellID(link)
  Probe(("linked %s (recipe %s, Shift %s, profession window %s)"):format(tostring(link), tostring(spellID),
    tostring(IsShiftKeyDown()), tostring(ProfessionWindowOpen())))
  if spellID and IsShiftKeyDown() and ProfessionWindowOpen() and M.LinkMatsOn() then M.LinkRecipe(spellID) end
end

-- Every frame while TSM's Crafting window shows: while Shift is held, the catcher sits on the queue line under
-- the mouse
local function PlaceCatcher(button)
  if not IsShiftKeyDown() then
    button:Hide()
    lastSeen = nil
    return
  end
  if button:IsShown() and button:IsMouseOver() then return end
  button:Hide() -- off its line: let the frame under the mouse be TSM's again
  local row, craft, seen = M.QueueRowAt(probing)
  if probing then
    local report = craft and ("queue line: " .. craft.recipe) or table.concat(seen or {}, " || ")
    if report ~= lastSeen and report ~= "" then Probe("under the mouse: " .. report) end
    lastSeen = report
  end
  if row then
    button.recipe = craft.recipe
    button:Cover(row)
  end
end

local function OnCatcherClick(button, mouseButton)
  Probe(("queue line click: %s (%s)"):format(tostring(button.recipe), tostring(mouseButton)))
  if mouseButton == "LeftButton" and button.recipe then M.LinkQueued(button.recipe) end
end

local function OnCraftingWindow(shown)
  tsmCraftingShown = shown and true or false
  catcher:Watch(tsmCraftingShown)
  if not shown then M.ResetPending() end
end

-- From M:OnEnable (RTMatLink.lua)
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
  M:Print(probing and "Probe on: Shift-click a queue line or a recipe line. /rts debug matlink again stops it."
    or "Probe off.")
end)
