-- RT Bags: the two windows (bags and bank), and taking over from the game's own

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local UI = Core.UI
local RefreshButton, BUTTON_AREAS = M.windowParts.RefreshButton, M.windowParts.buttonAreas
local GetOwnMoneyText = M.GetOwnMoneyText
local GetSlotKey, GetButtonKey = M.GetSlotKey, M.GetButtonKey

-- The login line while another bag addon has the bags
local OTHER_ADDON_LINE = "RT Bags is off because %s is on. Type /rts bags to use RT Bags instead."
local BLIZZARD_BAG_FRAMES = 6 -- ContainerFrame1 to ContainerFrame6

--- The two windows

--- End the visit to the banker once our bank window closes, like Blizzard's does
local function EndBankVisit()
  if not M.isAtBank then
    return
  end

  M.isAtBank = false
  if C_Bank and C_Bank.CloseBankFrame then
    C_Bank.CloseBankFrame()
  elseif CloseBankFrame then
    CloseBankFrame()
  end
end

M.bags = M.NewView({
  key = "bags",
  title = "RT Bags",
  frameName = "RoboTools_RTBagsWindow",
  pointKey = "point",
  defaultPoint = { "RIGHT", -34, -83 },
})
M.bank = M.NewView({
  key = "bank",
  title = "RT Bank",
  frameName = "RoboTools_RTBagsBankWindow",
  bank = true,
  pointKey = "bankPoint",
  defaultPoint = { "TOPLEFT", 28, -158 },
  onClose = EndBankVisit,
})
M.buttons, M.headers, M.unitBoxes = M.bags.buttons, M.bags.headers, M.bags.unitBoxes

--- The bags window, by name

function M.Open()
  M.bags:Open()
end

function M.Close()
  M.bags:Close()
end

function M.IsOpen()
  return M.bags:IsOpen()
end

function M.Refresh(shouldSort, shouldFit)
  M.bags:Refresh(shouldSort, shouldFit)
end

function M.SetSearch(text)
  if M.bags.window then
    M.bags:SetSearch(text)
  end
end

--- Refresh every open window
function M.RefreshAll(shouldSort)
  for _, view in pairs(M.views) do
    if view:IsOpen() then
      view:Refresh(shouldSort)
    end
  end
end

--- Taking over from the game's own bags and bank

-- Never shown, so Blizzard's bag and bank windows inside it can't show either
local hiddenParent

--- Get the hidden frame Blizzard's windows are put in, made the first time
local function GetHiddenParent()
  if not hiddenParent then
    hiddenParent = CreateFrame("Frame")
    hiddenParent:Hide()
  end
  return hiddenParent
end

--- Put the game's own bag windows where they can't show
local function HideDefaultBags()
  for index = 1, BLIZZARD_BAG_FRAMES do
    local bagFrame = _G["ContainerFrame" .. index]
    if bagFrame and bagFrame.SetParent then
      bagFrame:SetParent(GetHiddenParent())
    end
  end

  if ContainerFrameCombinedBags and ContainerFrameCombinedBags.SetParent then
    ContainerFrameCombinedBags:SetParent(GetHiddenParent())
  end
end

local isBankHidden = false

-- True from the first bank visit until Blizzard's bank window is put away: its bag calls would close our bags
local isBankSettling = false

--- Put Blizzard's bank window away for good, its scripts off so it never opens over ours
local function HideDefaultBank()
  if isBankHidden or not BankFrame then
    return
  end

  isBankHidden = true
  for _, script in ipairs({ "OnHide", "OnEvent", "OnShow" }) do
    BankFrame:SetScript(script, nil)
  end

  BankFrame:Hide()
  BankFrame:SetParent(GetHiddenParent())
end

-- The key press being handled: { at, wasOpen, wasToggled }
local press

--- Open, shut or toggle our bags, once per key press
local function RequestBags(request)
  -- The banker just opened them
  if isBankSettling then
    return
  end

  -- Blizzard's bag functions call each other in one press, in any order, so go by how ours were when it began
  local now = Core.GetNow()
  if not press or press.at ~= now then
    press = { at = now, wasOpen = M.bags:IsOpen() }
  end

  local shouldOpen
  if request == "toggle" then
    press.wasToggled = true
    shouldOpen = not press.wasOpen
  elseif press.wasToggled then
    return
  else
    shouldOpen = request == "open"
  end

  if shouldOpen then
    M.Open()
  else
    M.Close()
  end
end

local function ToggleOnce()
  RequestBags("toggle")
end

--- Check whether this comes from inside OpenAllBags or CloseAllBags, which have hooks of their own
local function IsFromAllBags()
  local stack = debugstack and debugstack() or ""
  return stack:find("OpenAllBags", 1, true) or stack:find("CloseAllBags", 1, true)
end

--- Run a function on every shown button of a bag slot: it can have one in a section and one in Full Inventory
local function ForEachButton(bag, slot, callback)
  for _, view in pairs(M.views) do
    for _, area in ipairs(BUTTON_AREAS) do
      local button = view.buttons[GetButtonKey(area, GetSlotKey(bag, slot))]
      if button and button:IsShown() then
        callback(button)
      end
    end
  end
end

-- Added at load, so a turned-off module's command can still say it's off
ns.Suite.AddDebugCommand("bags", M, "bag report (reset: forget bags that refused an item)", function(argument)
  if strtrim(argument or ""):lower() == "reset" then
    M.ForgetRefusingBags()
    M:Print("Sort will use every bag again.")
    return
  end

  UI.OpenCopyWindow("RT Bags: bag report", M.BuildBagReport())
end)

--- Start up, in the parts M.EnableBags runs top to bottom

--- Update everything that shows which sections are on
local function OnSectionsChanged()
  M.RefreshAll(true)
  UI.TellGroupToggleChanged()
end

--- Update the bags window and every group tree after a fold
local function OnFoldsChanged()
  M.bags:Refresh(false)
  UI.TellFoldsChanged()
end

--- Offer the other windows what the bags have, through the core
local function OfferSections()
  -- Set only now, so they do nothing while another bag addon has the bags
  M.OnSectionsChanged = OnSectionsChanged
  M.OnFoldsChanged = OnFoldsChanged

  -- A group folds here and in the group trees at once
  UI.SetFolds(M.FOLDS)
  -- The eye that shows a group as a section here
  UI.SetGroupToggle(M.GROUP_TOGGLE)
  -- The boxes that are no group, as rows among the groups
  UI.SetViewRows(M.VIEW_ROWS)
end

--- Make B, the bag buttons and whatever else opens or shuts the game's bags do it to ours
local function TakeOverBagKeys()
  HideDefaultBags()
  -- See-through, not hidden: the first visit to a banker still has to set it up
  if BankFrame and BankFrame.SetAlpha then
    BankFrame:SetAlpha(0)
  end

  ToggleAllBags = Core.Guard(M, "opening your bags", ToggleOnce)
  local function HookBagFunction(name, callback)
    if type(_G[name]) ~= "function" or not hooksecurefunc then
      return
    end
    hooksecurefunc(name, Core.Guard(M, "opening your bags", callback))
  end

  HookBagFunction("ToggleBackpack", function()
    if not IsFromAllBags() then
      ToggleOnce()
    end
  end)

  HookBagFunction("ToggleBag", function()
    if not IsFromAllBags() then
      ToggleOnce()
    end
  end)

  HookBagFunction("OpenAllBags", function() RequestBags("open") end)
  -- Esc runs this too, so one Esc closes the bags
  HookBagFunction("CloseAllBags", function() RequestBags("shut") end)

  HookBagFunction("OpenBackpack", function()
    if not IsFromAllBags() then
      RequestBags("open")
    end
  end)
end

--- Make the buttons for every bag slot. It can't in combat, so this runs again when combat ends
local function CreateBagButtons()
  M.bags:CreateAllButtons()
end

--- Make the buttons a fight held up, and replace the ones a window opened in it had to make
local function CreateHeldUpButtons()
  for _, view in pairs(M.views) do view:ReplaceFightButtons() end
  CreateBagButtons()
  if M.bank:IsOpen() then
    M.bank:CreateAllButtons()
  end
end

--- Open our bank and bags together at the banker, and shut them together
local function ListenForBank()
  M:RegisterEvent("BANKFRAME_OPENED", function()
    M.isAtBank = true
    if C_Timer then
      -- Blizzard's window needs a frame to set itself up. RunSafely, so isBankSettling ends even if this fails
      isBankSettling = not isBankHidden
      C_Timer.After(0, function()
        Core.RunSafely(M, "putting away Blizzard's bank window", HideDefaultBank)
        isBankSettling = false
      end)
    end

    M.bank:CreateAllButtons()
    M.bank:Open()
    M.bags:Open()
  end, "opening your bank")

  M:RegisterEvent("BANKFRAME_CLOSED", function()
    M.isAtBank = false
    M.bank:Close()
    M.bags:Close()
  end, "closing your bank")

  local function OnBankChanged()
    if M.IsTidying("bank") then
      M.bank.isDirty = true -- it redraws once, when its Sort is done
    elseif M.bank:IsOpen() then
      M.bank:Refresh(false)
    end
  end

  M:RegisterEvent("BANK_TABS_CHANGED", OnBankChanged, "updating your bank tabs")
  M:RegisterEvent("PLAYERBANKSLOTS_CHANGED", OnBankChanged, "updating your bank")
  M:RegisterEvent("BAG_CONTAINER_UPDATE", function()
    OnBankChanged()
    M.bags:RefreshBagRow()
  end, "updating your windows after a bag went in or out")
end

--- Fill a window's shown buttons again
local function RefreshViewButtons(view)
  for _, button in pairs(view.buttons) do
    if button:IsShown() then
      RefreshButton(button)
    end
  end
end

--- Fill every open window's shown buttons again
local function RefreshShownButtons()
  for _, view in pairs(M.views) do
    if view:IsOpen() then
      RefreshViewButtons(view)
    end
  end
end

--- Keep the windows in step with the bags, and the tidy going
local function ListenForBags()
  Core.Bags.OnChanged(Core.Guard(M, "updating your bags", function()
    CreateBagButtons() -- a new bag's slots, before they're shown
    -- A dirty window redraws when it opens, or when its Sort is done
    for _, view in pairs(M.views) do
      if M.IsTidying(view.key) then
        view.isDirty = true
      elseif view:IsOpen() then
        view:Refresh(false) -- never sorts while open, so nothing shifts
      else
        view.isDirty = true
      end
    end

    M.OnBagsChanged()
    M.ContinueTidy()
  end))

  M:RegisterEvent("ITEM_LOCK_CHANGED", function(_, bag, slot)
    if bag and slot then
      ForEachButton(bag, slot, RefreshButton)
    else
      M.bags:RefreshBagRow() -- a bag picked up from the bag row turns grey
    end

    M.ContinueTidy() -- a Sort's moves are done once their items unlock
  end, "updating a bag slot")

  M:RegisterEvent("UI_ERROR_MESSAGE", function()
    M.OnGameError()
  end, "sorting your bags after the game refused a move")

  for _, event in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do
    M:RegisterEvent(event, function()
      M.OnGameBlocked()
    end, "stopping a sort the game blocked")
  end

  M:RegisterEvent("BAG_UPDATE_COOLDOWN", RefreshShownButtons, "updating item cooldowns")
end

--- Keep the windows in step with the character: equipment sets, Enchanting, level and gold
local function ListenForCharacter()
  M:RegisterEvent("EQUIPMENT_SETS_CHANGED", function()
    for _, view in pairs(M.views) do
      if view:IsOpen() then
        view:Refresh(true)
      else
        view.isDirty = true
      end
    end
  end, "updating your equipment sets")

  M:RegisterEvent("SPELLS_CHANGED", function()
    -- Soulbound items to disenchant move between Disenchant and Vendor
    if M.CanDisenchant() ~= M.couldDisenchant then
      M.RefreshAll(false)
    end
  end, "checking whether you can disenchant")

  M:RegisterEvent("PLAYER_LEVEL_UP", function()
    M.ForgetUnusable() -- items that needed a higher level may be usable now
    M.RefreshAll(false)
  end, "checking which gear you can use")

  M:RegisterEvent("PLAYER_MONEY", function()
    for _, view in pairs(M.views) do
      if view:IsOpen() then
        view.window.money:SetText(GetOwnMoneyText())
        view:RefreshTopRow()
      end
    end
  end, "updating your gold")
end

--- Say at login that another bag addon has the bags. One line, never a popup, unless the player chose to keep it
local function AddOtherAddonLine(otherAddon)
  ns.Suite.AddLoginLine(M, "naming the other bag add-on", function()
    -- ElvUI's bags have a setting of their own
    if not M.CanTurnOff(otherAddon) then
      return M.GetOtherBagAddonNote()
    end

    if M.ShouldAskToTurnOff(otherAddon) then
      return OTHER_ADDON_LINE:format(otherAddon)
    end
  end, true)
end

--- Take over the bags and the bank, unless another bag addon has them
function M.EnableBags()
  M.otherAddon = M.GetOtherBagAddon()
  if M.otherAddon then
    AddOtherAddonLine(M.otherAddon)
    return
  end

  OfferSections()
  TakeOverBagKeys()
  M:RegisterEvent("PLAYER_ENTERING_WORLD", CreateBagButtons, "getting your bag slots ready")
  M:RegisterEvent("PLAYER_REGEN_ENABLED", CreateHeldUpButtons, "getting your bag slots ready after combat")
  ListenForBank()
  ListenForBags()
  ListenForCharacter()
end
