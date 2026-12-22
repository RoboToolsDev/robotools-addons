-- RT Bags: the windows, part 5 (Window.lua is the first): the two windows (bags and bank) and taking over the
-- game's own bags and bank.

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local UI = Core.UI
local RefreshButton, BUTTON_AREAS = M.windowParts.RefreshButton, M.windowParts.buttonAreas
local Money = M.Money
local SlotKey, ButtonKey = M.SlotKey, M.ButtonKey

-- The login line while another bag addon has the bags (%s = its name); /rts bags opens the page with its Turn off
-- button
local OTHER_ADDON_LINE = "RT Bags is off because %s is on. Type /rts bags to use RT Bags instead."

-- ============================================================================
-- The two windows
-- ============================================================================

-- Closing the bank window ends the visit to the banker (like Blizzard's bank), unless the visit already ended
local function EndBankVisit()
  if not M.atBank then return end
  M.atBank = false
  if C_Bank and C_Bank.CloseBankFrame then
    C_Bank.CloseBankFrame()
  elseif CloseBankFrame then
    CloseBankFrame()
  end
end

M.bags = M.NewView({
  key = "bags", title = "RT Bags", frameName = "RoboTools_RTBagsWindow",
  pointKey = "point", defaultPoint = { "RIGHT", -34, -83 },
})
M.bank = M.NewView({
  key = "bank", title = "RT Bank", frameName = "RoboTools_RTBagsBankWindow", bank = true,
  pointKey = "bankPoint", defaultPoint = { "TOPLEFT", 28, -158 }, onClose = EndBankVisit,
})
M.buttons, M.headers, M.unitBoxes = M.bags.buttons, M.bags.headers, M.bags.unitBoxes

-- The bags window, by name (the rest of the module, the options page and the tests use these)
function M.Open() M.bags:Open() end
function M.Close() M.bags:Close() end
function M.IsOpen() return M.bags:IsOpen() end
function M.Refresh(sort, fit) M.bags:Refresh(sort, fit) end
function M.SetSearch(text) if M.bags.win then M.bags:SetSearch(text) end end

-- Every open window (after a setting changed)
function M.RefreshAll(sort)
  for _, view in pairs(M.views) do
    if view:IsOpen() then view:Refresh(sort) end
  end
end

-- ============================================================================
-- Taking over the bags (B, the bag buttons, vendor / mailbox / bank opening them) and the bank
-- ============================================================================

-- A frame that's never shown: Blizzard's own bag and bank windows are parented to it, so they can't show
local hiddenParent

local function HiddenParent()
  if not hiddenParent then
    hiddenParent = CreateFrame("Frame")
    hiddenParent:Hide()
  end
  return hiddenParent
end

local BLIZZARD_BAG_FRAMES = 6 -- the game's own bag windows are ContainerFrame1 .. ContainerFrame6

local function HideDefaultBags()
  for index = 1, BLIZZARD_BAG_FRAMES do
    local bagFrame = _G["ContainerFrame" .. index]
    if bagFrame and bagFrame.SetParent then bagFrame:SetParent(HiddenParent()) end
  end
  if ContainerFrameCombinedBags and ContainerFrameCombinedBags.SetParent then
    ContainerFrameCombinedBags:SetParent(HiddenParent())
  end
end

-- Blizzard's bank window: see-through until the first visit has set it up, then put away for good (its
-- own scripts off, so it never opens over ours)
local bankHidden = false
-- The first visit to a banker: Blizzard's bank window is still alive, from the banker opening until it's put
-- away a frame later, and it runs the game's own bag functions as it shows and hides. While this is set,
-- none of those can close the bags the banker just opened (see RequestBags).
local bankSettling = false
local function HideDefaultBank()
  if bankHidden or not BankFrame then return end
  bankHidden = true
  for _, script in ipairs({ "OnHide", "OnEvent", "OnShow" }) do BankFrame:SetScript(script, nil) end
  BankFrame:Hide()
  BankFrame:SetParent(HiddenParent())
end

-- One key press (one frame) decides once. Several of Blizzard's bag functions call each other on a single
-- press, in an order we don't control (and Blizzard's idea of whether its own bags are open can be stale),
-- so every call in a press works from whether our bags were open when the press began: any toggle in it
-- means "the opposite of that", and an open / shut (vendor, mailbox, Esc) only counts when nothing toggled.
-- request = "toggle" / "open" / "shut".
local press -- { at = GetTime(), wasOpen, toggled }
local function RequestBags(request)
  if bankSettling then return end -- (the banker just opened them: Blizzard's bank window doesn't get a say)
  local now = Core.Now()
  if not press or press.at ~= now then press = { at = now, wasOpen = M.bags:IsOpen() } end
  local shouldOpen
  if request == "toggle" then
    press.toggled = true
    shouldOpen = not press.wasOpen
  elseif press.toggled then
    return
  else
    shouldOpen = request == "open"
  end
  if shouldOpen then M.Open() else M.Close() end
end
local function ToggleOnce() RequestBags("toggle") end

-- Opening / closing from inside Open/CloseAllBags is handled by those hooks
local function FromAllBags()
  local stack = debugstack and debugstack() or ""
  return stack:find("OpenAllBags", 1, true) or stack:find("CloseAllBags", 1, true)
end

-- Runs fn(button) on every shown button for a bag slot (it can have one in the sections and one in Full Inventory,
-- in either window)
local function EachButton(bag, slot, fn)
  for _, view in pairs(M.views) do
    for _, area in ipairs(BUTTON_AREAS) do
      local button = view.buttons[ButtonKey(area, SlotKey(bag, slot))]
      if button and button:IsShown() then fn(button) end
    end
  end
end

-- Added at load time, so a turned-off module's command can still say it's off
ns.Suite.AddDebugCommand("bags", M,
  "bag report (reset: forget bags that refused an item)", function(rest)
    if strtrim(rest or ""):lower() == "reset" then
      M.ForgetRefusingBags()
      M:Print("Sort will use every bag again.")
      return
    end
    UI.OpenCopyWindow("RT Bags: bag report", M.BagReport())
  end)

-- ============================================================================
-- Start up: M.EnableBags, in the parts it runs top to bottom
-- ============================================================================

-- The sections changed (a group tree's eye, a checkbox on the settings page): the open windows catch up, and so
-- does everything that shows the setting (the page's checkboxes, every tree's eyes)
local function SectionsChanged()
  M.RefreshAll(true)
  UI.GroupToggleChanged()
end

-- A group tree folded or opened a group: the bags window shows it (a subgroup folded while it's open keeps its spot
-- until the next sort or reopen), and so does every other tree
local function FoldsChanged()
  M.bags:Refresh(false)
  UI.FoldsChanged()
end

-- What other windows get from the bags, through the core
local function OfferSections()
  M.SectionsChanged = SectionsChanged -- (only from here on: while another bag addon has the bags, it does nothing)
  M.FoldsChanged = FoldsChanged
  -- Group trees that ask for it fold the same groups the bags window does, both ways
  UI.SetFolds(M.FOLDS)
  -- Group trees that ask for it (RT Group Picker's) get the eye that shows a group as a section here
  UI.SetGroupToggle(M.GROUP_TOGGLE)
  -- And the boxes that are no group (Suggest, Other, Junk, Full Inventory) as views among the groups, in our order
  UI.SetViewRows(M.VIEW_ROWS)
end

-- B, the bag buttons and everything else that opens or shuts the game's bags open or shut ours
local function TakeOverBagKeys()
  HideDefaultBags()
  if BankFrame and BankFrame.SetAlpha then BankFrame:SetAlpha(0) end
  ToggleAllBags = Core.Guard(M, "opening your bags", ToggleOnce)
  local function Hook(name, fn)
    if type(_G[name]) ~= "function" or not hooksecurefunc then return end
    hooksecurefunc(name, Core.Guard(M, "opening your bags", fn))
  end
  Hook("ToggleBackpack", function() if not FromAllBags() then ToggleOnce() end end)
  Hook("ToggleBag", function() if not FromAllBags() then ToggleOnce() end end)
  Hook("OpenAllBags", function() RequestBags("open") end)
  Hook("CloseAllBags", function() RequestBags("shut") end) -- (Esc runs this too, so one Esc closes the bags)
  Hook("OpenBackpack", function() if not FromAllBags() then RequestBags("open") end end)
end

-- Every bag slot's buttons, made out of combat (View:CreateAllButtons): at login, whenever the bags change
-- (a new bag), and when combat ends if it couldn't then
local function CreateBagButtons() M.bags:CreateAllButtons() end

-- The banker: our bank window and the bags open together, and close together
local function ListenForBank()
  M:RegisterEvent("BANKFRAME_OPENED", function()
    M.atBank = true
    if C_Timer then
      -- (the first visit only; over as soon as Blizzard's window is put away, even if that goes wrong)
      bankSettling = not bankHidden
      C_Timer.After(0, function()
        Core.SafeCall(M, "putting away Blizzard's bank window", HideDefaultBank)
        bankSettling = false
      end)
    end
    M.bank:CreateAllButtons()
    M.bank:Open()
    M.bags:Open()
  end, "opening your bank")
  M:RegisterEvent("BANKFRAME_CLOSED", function()
    M.atBank = false
    M.bank:Close()
    M.bags:Close()
  end, "closing your bank")
  local function BankChanged()
    if M.IsTidying("bank") then
      M.bank.dirty = true -- (it redraws once, when its Sort is done)
    elseif M.bank:IsOpen() then
      M.bank:Refresh(false)
    end
  end
  M:RegisterEvent("BANK_TABS_CHANGED", BankChanged, "updating your bank tabs")
  M:RegisterEvent("PLAYERBANKSLOTS_CHANGED", BankChanged, "updating your bank")
  M:RegisterEvent("BAG_CONTAINER_UPDATE", function()
    BankChanged()
    M.bags:RefreshBagRow()
  end, "updating your windows after a bag went in or out")
end

-- The bags themselves: what's in them changed (the core's one Bags.OnChanged, so every window reads one walk), an
-- item locked or unlocked, the game refused a move, a cooldown began
local function ListenForBags()
  Core.Bags.OnChanged(Core.Guard(M, "updating your bags", function()
    CreateBagButtons() -- (a new bag's slots get theirs before they're ever shown; does nothing in combat)
    -- (view.dirty = it has to redraw when it next can: when it opens, or when its Sort is done)
    for _, view in pairs(M.views) do
      if M.IsTidying(view.key) then
        view.dirty = true -- (a window waits for its Sort to finish: it redraws once, at the end)
      elseif view:IsOpen() then
        view:Refresh(false) -- (never sorts while open: nothing shifts)
      else
        view.dirty = true
      end
    end
    M.BagsChanged()
    M.TidyCheck()
  end))
  M:RegisterEvent("ITEM_LOCK_CHANGED", function(_, bag, slot)
    if bag and slot then
      EachButton(bag, slot, RefreshButton)
    else
      M.bags:RefreshBagRow() -- (something you wear: a bag picked up from the bag row turns grey)
    end
    M.TidyCheck() -- (a Sort's moves are done the moment their items unlock)
  end, "updating a bag slot")
  M:RegisterEvent("UI_ERROR_MESSAGE", function() M.OnGameError() end, "sorting your bags after the game refused a move")
  for _, event in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do
    M:RegisterEvent(event, function() M.OnGameBlocked() end, "stopping a sort the game blocked")
  end
  M:RegisterEvent("BAG_UPDATE_COOLDOWN", function()
    for _, view in pairs(M.views) do
      if view:IsOpen() then
        for _, button in pairs(view.buttons) do
          if button:IsShown() then RefreshButton(button) end
        end
      end
    end
  end, "updating item cooldowns")
end

-- The character: what changes on it and shows in the bags (equipment sets, Enchanting, level, gold)
local function ListenForCharacter()
  M:RegisterEvent("EQUIPMENT_SETS_CHANGED", function()
    for _, view in pairs(M.views) do
      if view:IsOpen() then view:Refresh(true) else view.dirty = true end
    end
  end, "updating your equipment sets")
  M:RegisterEvent("SPELLS_CHANGED", function()
    -- learned (or dropped) Enchanting: soulbound DE items move between Disenchant and Vendor
    if M.CanDisenchant() ~= M.couldDisenchant then M.RefreshAll(false) end
  end, "checking whether you can disenchant")
  M:RegisterEvent("PLAYER_LEVEL_UP", function()
    M.ForgetUnusable() -- items that needed a higher level may be usable now
    M.RefreshAll(false)
  end, "checking which gear you can use")
  M:RegisterEvent("PLAYER_MONEY", function()
    for _, view in pairs(M.views) do
      if view:IsOpen() then
        view.win.money:SetText(Money())
        view:RefreshTopRow()
      end
    end
  end, "updating your gold")
end

function M.EnableBags()
  M.otherAddon = M.OtherBagAddon()
  if M.otherAddon then -- another bag addon owns the bags and the bank: one login line says so (never a popup), so B
    -- opening the other one makes sense, until the player picks: turns it off on the page, or unticks RT Bags. One
    -- they chose to keep in the setup gets no line. (A repeat, skipWhenQuiet: the Suite says it with the other
    -- login lines, and leaves it out while the setup is pending, when the setup panel names it.)
    local other = M.otherAddon
    ns.Suite.AddLoginLine(M, "naming the other bag add-on", function()
      if not M.CanTurnOff(other) then return M.OtherBagAddonNote() end -- (ElvUI's bags: its own setting is the switch)
      if M.ShouldAskToTurnOff(other) then return OTHER_ADDON_LINE:format(other) end
    end, true)
    return
  end
  OfferSections()
  TakeOverBagKeys()
  M:RegisterEvent("PLAYER_ENTERING_WORLD", CreateBagButtons, "getting your bag slots ready")
  M:RegisterEvent("PLAYER_REGEN_ENABLED", CreateBagButtons, "getting your bag slots ready after combat")
  ListenForBank()
  ListenForBags()
  ListenForCharacter()
end
