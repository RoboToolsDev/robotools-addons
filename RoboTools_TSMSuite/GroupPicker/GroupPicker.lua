-- Group Picker (RoboTools TSM Suite module): Alt+right-click an item and pick its TSM group from a menu of
-- your group tree. While Alt is held over a bag or bank item, its tooltip shows only the group (focus mode).
--
-- How the move works: TSM_API can read groups but not change them, so the move is written where TSM keeps
-- them, TradeSkillMasterDB["p@<profile>@userData@items"] (item string -> group path). TSM holds that same
-- table (LibTSMTypes Group.Load), so TSM saves our change, but its in-memory copy only re-reads it on load:
-- TSM sees the move after one /reload. Until then a small Reload button counts the waiting moves; after the
-- reload one chat line confirms what TSM picked up. Options page: GroupPicker/Options.lua.

local _, ns = ...
local Core = ns.Core
local TSM, UI, Theme = Core.TSM, Core.UI, Core.Theme

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.GroupPicker (account-wide: TSM groups are per TSM
-- profile, not per realm, so no profiles here)
--   schema = 1 (1: first saved settings)
--   global.pending = { [item string as written to TSM] = { to = group path or false (ungrouped),
--     from = group path or false, link = the item's link } }: moves TSM hasn't loaded yet. Checked and
--     cleared at the next login.
--   global.buttonPos = { point, x, y }: where the Reload button was dragged to (nil = top of the screen)
-- ============================================================================

local M = Core:NewModule("GroupPicker", {
  title = "Group Picker",
  description = "Alt+right-click an item to put it in a TSM group, straight from your bags.",
  schema = 1,
  migrations = {},
  profiles = false,
  defaults = { global = { pending = {} }, profile = {} },
})
ns.GroupPicker = M

local SEP = "`" -- TSM's group path separator
local MODE_KEY = "g@ @userData@ungroupedItemMode"
M.VERIFY_DELAY = 4 -- seconds after login before checking what TSM picked up (after Mail Fix's 3s setup)

-- ============================================================================
-- TSM's group data (read through TSM_API where it can, the items table directly for the write)
-- ============================================================================

-- TSM's items table for the active profile, or nil + why not (said in plain words)
function M.ItemsTable()
  if type(TradeSkillMasterDB) ~= "table" or not (TSM_API and TSM_API.GetActiveProfile) then
    return nil, "TradeSkillMaster isn't loaded."
  end
  local ok, profile = pcall(TSM_API.GetActiveProfile)
  if not ok or type(profile) ~= "string" then
    return nil, "TSM didn't say which profile is active."
  end
  local items = TradeSkillMasterDB["p@" .. profile .. "@userData@items"]
  if type(items) ~= "table" then
    return nil, "TSM's saved groups aren't where this version expects them (built for TSM 4.15). Nothing was changed."
  end
  return items
end

-- "i:9292" from "i:9292::1:12750" (pets: "p:123")
function M.BaseString(itemString)
  return type(itemString) == "string" and itemString:match("^([ip]:%d+)") or nil
end

-- The key an item is grouped under in TSM's table: its own string, or its base item's (TSM groups every
-- variant of a base item that's grouped). nil when it isn't grouped.
function M.StoredKey(itemString, items)
  if items[itemString] then return itemString end
  local base = M.BaseString(itemString)
  if base and items[base] then return base end
end

-- The key a new (ungrouped) item gets, the way TSM's Groups page adds items: its "Ungrouped item mode"
-- (TSM > Groups > Items). "specific" keeps the variant; "base" and "level" use the base item (on
-- Forever an item's level string is its base string).
function M.NewKey(itemString)
  local mode = type(TradeSkillMasterDB) == "table" and TradeSkillMasterDB[MODE_KEY] or "specific"
  if mode == "base" or mode == "level" then return M.BaseString(itemString) or itemString end
  return itemString
end

-- The item's group right now, including moves TSM hasn't loaded yet (they're in the same table)
function M.CurrentGroup(itemString)
  local items = M.ItemsTable()
  if not items then return TSM.GroupPath(itemString) end
  local key = M.StoredKey(itemString, items)
  return key and items[key] or nil
end

-- Every group path TSM has, as a set
local function GroupSet()
  local set = {}
  for _, path in ipairs(TSM.GroupPaths()) do
    if type(path) == "string" then set[path] = true end
  end
  return set
end

-- "Sell > Mats" from "Sell`Mats"
function M.FormatPath(path)
  if not path then return "Not in a group" end
  return table.concat(TSM.GroupLevels(path), " > ")
end

-- Number of moves waiting for a reload
function M.PendingCount()
  local n = 0
  for _ in pairs(M.db.global.pending) do n = n + 1 end
  return n
end

-- ============================================================================
-- The move
-- ============================================================================

local warned = false

-- One chat line per session at most when the move can't be done
local function Warn(msg)
  if warned then return end
  warned = true
  M:Print(msg)
end

-- Puts the item (TSM item string) in `path`, or takes it out of its group when path is nil. Returns true
-- when it was written. link is kept for the after-reload message.
function M.Assign(itemString, path, link)
  local items, why = M.ItemsTable()
  if not items then
    Warn(why)
    return false
  end
  if path and not GroupSet()[path] then
    Warn(("TSM has no group %s any more. Nothing was changed."):format(M.FormatPath(path)))
    return false
  end
  local key = M.StoredKey(itemString, items)
  local old = key and items[key] or nil
  if not key then
    if not path then return false end -- not grouped, nothing to take out
    key = M.NewKey(itemString)
  end
  if old == path then return false end
  items[key] = path
  -- Remember where it was before this session's first move, so moving it back cancels the move
  local pending = M.db.global.pending
  local first = pending[key] and pending[key].from
  if first == nil then first = old or false end
  if first == (path or false) then
    pending[key] = nil
  else
    pending[key] = { to = path or false, from = first, link = link }
  end
  M.UpdateButton()
  return true
end

-- ============================================================================
-- After the reload: one line saying what TSM picked up
-- ============================================================================

function M.Verify()
  local pending = M.db.global.pending
  if not next(pending) then return end
  local kept, dropped = 0, {}
  for key, move in pairs(pending) do
    local now = TSM.GroupPath(key)
    if (now or false) == move.to then
      kept = kept + 1
    else
      dropped[#dropped + 1] = move.link or key
    end
  end
  M.db.global.pending = {}
  M.UpdateButton()
  if kept > 0 then
    M:Print(("TSM picked up %d group %s."):format(kept, kept == 1 and "move" or "moves"))
  end
  if #dropped > 0 then
    table.sort(dropped)
    M:Print(("TSM didn't keep %d (its group was renamed or deleted before the reload): %s"):format(
      #dropped, table.concat(dropped, ", ")))
  end
end

-- ============================================================================
-- Reload button: shows while moves are waiting, click = /reload, drag to move it
-- ============================================================================

local button

function M.UpdateButton()
  if not button then return end
  local n = M.PendingCount()
  button:SetText(("Reload (%d TSM %s)"):format(n, n == 1 and "move" or "moves"))
  button:SetShown(n > 0)
end

local function PlaceButton()
  local pos = M.db.global.buttonPos
  button:ClearAllPoints()
  if type(pos) == "table" and type(pos[1]) == "string" then
    button:SetPoint(pos[1], UIParent, pos[1], tonumber(pos[2]) or 0, tonumber(pos[3]) or 0)
  else
    button:SetPoint("TOP", UIParent, "TOP", 0, -110)
  end
end

local function CreateButton()
  button = UI.Button(UIParent, 170, 24)
  M.button = button
  button:SetFrameStrata("HIGH")
  button:SetMovable(true)
  button:SetClampedToScreen(true)
  button:RegisterForDrag("LeftButton")
  button:SetScript("OnDragStart", button.StartMoving)
  button:SetScript("OnDragStop", Core.Guard(M, "moving the Reload button", function(self)
    self:StopMovingOrSizing()
    local point, _, _, x, y = self:GetPoint(1)
    M.db.global.buttonPos = { point, x, y }
  end))
  button:SetScript("OnClick", Core.Guard(M, "reloading for TSM", function() ReloadUI() end))
  button:HookScript("OnEnter", function(self)
    local n = M.PendingCount()
    Core.Tooltip.Show(self, function(tt)
      tt:AddLine("Group Picker")
      tt:AddLine(("%d group %s waiting. TSM picks them up after a reload; until then it still uses the "
        .. "old groups (mailing, posting)."):format(n, n == 1 and "move" or "moves"), 1, 1, 1, true)
      tt:AddLine("Reload before renaming or deleting groups in /tsm.", 1, 1, 1, true)
      tt:AddLine("Click to reload. Drag to move.", 0.6, 0.6, 0.6, true)
    end, { module = M })
  end)
  button:HookScript("OnLeave", function() Core.Tooltip.Hide() end)
  PlaceButton()
  M.UpdateButton()
end

-- ============================================================================
-- The menu (the client's MenuUtil): your TSM group tree, the item's group checked, and Ungroup
-- ============================================================================

-- { name, path, children = { ... } } nodes for every group, a-z at every level
function M.GroupTree()
  local root, byPath = { children = {} }, {}
  local paths = {}
  for path in pairs(GroupSet()) do paths[#paths + 1] = path end
  table.sort(paths, function(a, b) return a:lower() < b:lower() end)
  local function Node(path)
    if byPath[path] then return byPath[path] end
    local levels = TSM.GroupLevels(path)
    local node = { name = levels[#levels] or path, path = path, children = {} }
    byPath[path] = node
    local parentPath = #levels > 1 and table.concat(levels, SEP, 1, #levels - 1) or nil
    local parent = parentPath and Node(parentPath) or root
    parent.children[#parent.children + 1] = node
    return node
  end
  for _, path in ipairs(paths) do Node(path) end
  local function Sort(node)
    table.sort(node.children, function(a, b) return a.name:lower() < b.name:lower() end)
    for _, child in ipairs(node.children) do Sort(child) end
  end
  Sort(root)
  return root.children
end

local MENU_HEIGHT = 500 -- long lists scroll past this

local function Hex(role)
  local r, g, b = Theme.Color(role)
  return ("ff%02x%02x%02x"):format(math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

-- true when path is node's own group or one of its subgroups
local function Contains(node, path)
  return path ~= nil and (path == node.path or path:sub(1, #node.path + 1) == node.path .. SEP)
end

-- Builds the menu into a MenuUtil root description (also what the tests read)
function M.BuildMenu(root, itemString, link)
  local current = M.CurrentGroup(itemString)
  local close = MenuResponse and MenuResponse.Close
  local function Pick(path)
    Core.SafeCall(M, "moving an item to a TSM group", M.Assign, itemString, path, link)
    return close
  end
  local function IsCurrent(path) return current == path end

  root:CreateTitle(link or itemString)
  if root.SetScrollMode then root:SetScrollMode(MENU_HEIGHT) end
  local function Add(parent, node)
    local label = node.name
    if Contains(node, current) then label = "|c" .. Hex("accent") .. label .. "|r" end
    if #node.children == 0 then
      parent:CreateRadio(label, IsCurrent, Pick, node.path)
      return
    end
    -- A group with subgroups: a submenu whose first entry is the group itself
    local sub = parent:CreateButton(label)
    if sub.SetScrollMode then sub:SetScrollMode(MENU_HEIGHT) end
    sub:CreateRadio(node.name .. " |c" .. Hex("textDim") .. "(this group)|r", IsCurrent, Pick, node.path)
    sub:CreateDivider()
    for _, child in ipairs(node.children) do Add(sub, child) end
  end
  local tree = M.GroupTree()
  if #tree == 0 then
    root:CreateButton("|c" .. Hex("textDim") .. "No TSM groups yet|r", function() return close end)
  end
  for _, node in ipairs(tree) do Add(root, node) end
  if current then
    root:CreateDivider()
    root:CreateButton("Ungroup", function()
      Pick(nil)
      return close
    end)
  end
end

local function MouseFocus()
  if GetMouseFoci then
    local foci = GetMouseFoci()
    return foci and foci[1]
  end
  return GetMouseFocus and GetMouseFocus()
end

function M.OpenMenu(link)
  if not (MenuUtil and MenuUtil.CreateContextMenu) then
    Warn("this game client has no menu for it (MenuUtil is missing).")
    return
  end
  local itemString = TSM.ItemString(link)
  if not itemString then return end
  local items, why = M.ItemsTable()
  if not items then
    Warn(why)
    return
  end
  M.HideFocus()
  M.menuOpen = true
  local menu = MenuUtil.CreateContextMenu(MouseFocus() or UIParent, function(_, root)
    Core.SafeCall(M, "building the group menu", M.BuildMenu, root, itemString, link)
  end)
  if menu and menu.SetClosedCallback then
    menu:SetClosedCallback(function() M.menuOpen = false end)
  else
    M.menuOpen = false
  end
end

-- Alt + right button only; plain clicks and other modifiers are left alone
local function OnModifiedClick(link)
  if type(link) ~= "string" or not link:match("item:%d+") then return end
  if not (IsAltKeyDown and IsAltKeyDown()) then return end
  if (IsShiftKeyDown and IsShiftKeyDown()) or (IsControlKeyDown and IsControlKeyDown()) then return end
  if not (GetMouseButtonClicked and GetMouseButtonClicked() == "RightButton") then return end
  M.OpenMenu(link)
end
M.OnModifiedClick = OnModifiedClick

-- ============================================================================
-- Focus mode: Alt held over a bag or bank item = a small tooltip with only its TSM group. GameTooltip
-- stays up underneath at alpha 0 (so its owner and hide logic keep working) and comes back when Alt is
-- let go. Our tooltip is a plain frame, not a GameTooltip, so other addons' tooltip hooks can't add lines.
-- ============================================================================

local focus -- our frame
local focusLink

local function ItemID(link)
  return type(link) == "string" and link:match("item:(%d+)") or nil
end

-- The bag and slot a button stands for: Blizzard's bag buttons have GetBagID; Baganator's and older ones
-- sit in a frame whose ID is the bag
local function ButtonBagSlot(owner)
  if type(owner) ~= "table" or not owner.GetID then return end
  local bag
  if owner.GetBagID then bag = owner:GetBagID() end
  if bag == nil and owner.GetParent then
    local parent = owner:GetParent()
    bag = type(parent) == "table" and parent.GetID and parent:GetID() or nil
  end
  local slot = owner:GetID()
  if type(bag) == "number" and type(slot) == "number" then return bag, slot end
end

-- Whether the tooltip shows an item in your bags or bank, and how we could tell (for /robotools groupdebug).
-- Clients differ in what they hand tooltips, so three ways: the item's GUID, the tooltip's getter, or the
-- button under it being a bag / bank slot that holds this very item.
local function BagItemCheck(tooltip, data, link)
  if type(data) == "table" and data.guid and C_Item and C_Item.GetItemLocation then
    local loc = C_Item.GetItemLocation(data.guid)
    if loc and loc.IsBagAndSlot and loc:IsBagAndSlot() then return true, "item GUID is in a bag slot" end
  end
  local info = tooltip.processingInfo
  if type(info) ~= "table" and tooltip.GetPrimaryTooltipInfo then info = tooltip:GetPrimaryTooltipInfo() end
  if type(info) == "table" and info.getterName == "GetBagItem" then return true, "tooltip getter is GetBagItem" end
  local owner = tooltip.GetOwner and tooltip:GetOwner()
  local ok, bag, slot = pcall(ButtonBagSlot, owner)
  if ok and bag and C_Container and C_Container.GetContainerItemLink then
    local held = C_Container.GetContainerItemLink(bag, slot)
    if held and ItemID(held) == ItemID(link) then
      return true, ("the button is bag %d slot %d"):format(bag, slot)
    end
    return false, ("the button is bag %d slot %d, which holds %s"):format(bag, slot, tostring(held))
  end
  return false, ("not a bag item (getter %s, no GUID match, owner isn't a bag slot)"):format(
    type(info) == "table" and tostring(info.getterName) or "unknown")
end
M.BagItemCheck = BagItemCheck

local function CreateFocus()
  focus = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  focus:SetFrameStrata("TOOLTIP")
  focus:SetSize(220, 70)
  focus:Hide()
  focus.icon = focus:CreateTexture(nil, "ARTWORK")
  focus.icon:SetSize(16, 16)
  focus.icon:SetPoint("TOPLEFT", 10, -10)
  focus.name = Theme.Text(focus:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  focus.name:SetPoint("LEFT", focus.icon, "RIGHT", 6, 0)
  focus.name:SetJustifyH("LEFT")
  focus.group = Theme.Text(focus:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  focus.group:SetPoint("TOPLEFT", focus.icon, "BOTTOMLEFT", 0, -8)
  focus.group:SetJustifyH("LEFT")
  focus.note = Theme.Text(focus:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  focus.note:SetPoint("TOPLEFT", focus.group, "BOTTOMLEFT", 0, -4)
  focus.note:SetJustifyH("LEFT")
  focus.hint = Theme.Text(focus:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  focus.hint:SetJustifyH("LEFT")
  UI.Box(focus, 0.95, "bg", "border", 6)
  focus:SetScript("OnUpdate", Core.Guard(M, "keeping the group box up", function() M.FocusOnUpdate() end))
  M.focus = focus
end

local focusSig -- what the box shows now, so the client's tooltip refreshes (~5 a second) don't redo it

-- Fills and shows our tooltip for the item GameTooltip is showing
local function ShowFocus(link)
  local itemString = TSM.ItemString(link)
  if not itemString then return end
  if not focus then CreateFocus() end
  local current = M.CurrentGroup(itemString)
  local items = M.ItemsTable()
  local key = items and M.StoredKey(itemString, items)
  local move = key and M.db.global.pending[key]
    or (not key and M.db.global.pending[M.NewKey(itemString)]) or nil
  GameTooltip:SetAlpha(0)
  local sig = table.concat({ link, tostring(current), tostring(move and move.from) }, "\001")
  if focus:IsShown() and focusSig == sig then return end -- same item, same group: nothing to redraw
  if not focus:IsShown() then Theme.Refresh() end -- picks up a TSM theme switch, once per hover
  focusLink, focusSig = link, sig
  focus.icon:SetTexture(Core.Item.Icon(itemString))
  focus.name:SetText(link) -- a link shows as the item's name in its quality color
  focus.group:SetText("TSM group: " .. M.FormatPath(current))
  if move then
    focus.note:SetText(("Was %s. TSM picks this up after a reload."):format(M.FormatPath(move.from or nil)))
  else
    focus.note:SetText("")
  end
  focus.hint:ClearAllPoints()
  focus.hint:SetPoint("TOPLEFT", move and focus.note or focus.group, "BOTTOMLEFT", 0, -6)
  focus.hint:SetText("Right-click to change its group")
  local function Width(fs) return tonumber(fs:GetStringWidth()) or 0 end
  local w = math.max(Width(focus.name), Width(focus.group), Width(focus.note), Width(focus.hint))
  focus:SetSize(math.max(180, w + 42), move and 84 or 66)
  focus:ClearAllPoints()
  focus:SetPoint("TOPLEFT", GameTooltip, "TOPLEFT", 0, 0)
  focus:Show()
  GameTooltip:SetAlpha(0)
end

function M.HideFocus()
  focusLink, focusSig = nil, nil
  if focus then focus:Hide() end
  if GameTooltip and GameTooltip.SetAlpha then GameTooltip:SetAlpha(1) end
end

M.IsFocusShown = function() return focus ~= nil and focus:IsShown() end

local debug = false -- /robotools groupdebug: one chat line per Alt-hover saying what was decided

local function Debug(msg)
  if debug then M:Print("debug: " .. msg) end
end

-- TooltipDataProcessor post-call for item tooltips: take over while Alt is held on a bag / bank item
local function OnItemTooltip(tooltip, data)
  if tooltip ~= GameTooltip then return end
  local alt = IsAltKeyDown and IsAltKeyDown()
  if not alt or M.menuOpen then
    if focusLink then M.HideFocus() end
    return
  end
  local link
  if TooltipUtil and TooltipUtil.GetDisplayedItem then link = select(2, TooltipUtil.GetDisplayedItem(tooltip)) end
  if not link and tooltip.GetItem then link = select(2, tooltip:GetItem()) end
  if type(link) ~= "string" then
    Debug("Alt held, but the tooltip has no item link")
    return
  end
  local isBag, why = BagItemCheck(tooltip, data, link)
  Debug(("%s: %s -> %s"):format(link, why, isBag and "showing the group" or "normal tooltip"))
  if not isBag then
    if focusLink then M.HideFocus() end
    return
  end
  ShowFocus(link)
end
M.OnItemTooltip = OnItemTooltip

-- While our box is up: keep the normal tooltip invisible (in case anything sets its alpha back), and
-- drop out as soon as it hides or Alt is let go (in case the key event was missed)
local function FocusOnUpdate()
  if not GameTooltip:IsShown() then
    M.HideFocus()
  elseif not (IsAltKeyDown and IsAltKeyDown()) then
    M.HideFocus()
    if GameTooltip.RefreshData then GameTooltip:RefreshData() end
  elseif GameTooltip.GetAlpha and (tonumber(GameTooltip:GetAlpha()) or 0) > 0 then
    GameTooltip:SetAlpha(0)
  end
end
M.FocusOnUpdate = FocusOnUpdate

function M.ToggleDebug()
  debug = not debug
  M:Print(debug and "debug on: Alt-hover items to see what Group Picker decides. /robotools groupdebug again to stop."
    or "debug off.")
end

local function OnModifierChanged(_, key)
  if type(key) ~= "string" or not key:find("ALT") then return end
  if not (GameTooltip and GameTooltip:IsShown()) then return end
  if not (IsAltKeyDown and IsAltKeyDown()) then M.HideFocus() end
  -- Re-run the tooltip: with Alt down we take over, without it the normal tooltip comes back
  if GameTooltip.RefreshData then GameTooltip:RefreshData() end
end

-- ============================================================================
-- Start up
-- ============================================================================

-- Added at load time, so a turned-off module's command can still say it's off
ns.Suite.AddCommand("groupdebug", M, "Group Picker: say in chat why Alt-hover shows the group box or not (again = off)",
  function() M.ToggleDebug() end)

function M:OnEnable()
  M.CreateOptions()
  CreateButton()
  if hooksecurefunc then
    hooksecurefunc("HandleModifiedItemClick", Core.Guard(M, "opening the group menu", OnModifiedClick))
  end
  local onTooltip = Core.Guard(M, "showing an item's TSM group", OnItemTooltip)
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onTooltip)
  end
  if GameTooltip and GameTooltip.HookScript then
    GameTooltip:HookScript("OnHide", Core.Guard(M, "hiding an item's TSM group", function() M.HideFocus() end))
    -- The client redraws an item tooltip several times a second, which can make it visible again. Hooked
    -- into the tooltip's own OnShow / OnUpdate, it's hidden again in the same frame, before it's drawn.
    local keepHidden = Core.Guard(M, "keeping the normal tooltip hidden", function()
      if focusLink and (tonumber(GameTooltip:GetAlpha()) or 0) > 0 then GameTooltip:SetAlpha(0) end
    end)
    GameTooltip:HookScript("OnShow", keepHidden)
    GameTooltip:HookScript("OnUpdate", keepHidden)
  end
  M:RegisterEvent("MODIFIER_STATE_CHANGED", OnModifierChanged, "switching the item tooltip for Alt")
  if next(M.db.global.pending) then
    -- TSM loads its groups during login; give it a moment, then say what it picked up
    C_Timer.After(M.VERIFY_DELAY, Core.Guard(M, "checking the group moves TSM picked up", M.Verify))
  end
end
