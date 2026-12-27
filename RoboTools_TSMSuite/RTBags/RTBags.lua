-- RT Bags (RoboTools: TSM Enhancement Suite module; key and folder RTBags): your bags, and your bank in the same
-- window design. On top, a box per thing to look at: each TSM group whose eye is on, Equipment, Quest, Keys, Suggest
-- (what the flags say to vendor, disenchant or auction), Other and Junk. Below them Full Inventory: every slot in
-- its real bag spot, so nothing shifts when you sell or loot. Items shown in an open box above are dimmed in Full
-- Inventory; fold a box (click its header) and its items show normally down there again.
-- It's only a view: items never move in your real bags, so sorting is instant. Blizzard's own item buttons
-- (ContainerFrameItemButtonTemplate) do the clicking, so using, selling, mail attach, splitting and dragging
-- work like the default bags (an item shown twice has two buttons for the same slot; both work).
-- The one thing that does move real items is the Sort button's tidy (Tidy.lua): stacks combine, special bags
-- fill first, then one bag at a time.
-- Files, in load order. Logic: RTBags.lua (this one: saved settings, other bag addons, start-up), BoxOrder.lua (the
-- order of the boxes), Sections.lua (the sections, the boxes, each group's eye), Items.lua (the scan, which section
-- an item goes in, the order of the squares), SlotInfo.lua (facts about a slot, gold, bank tabs), Tidy.lua (the Sort
-- button's tidy of the real bags). UI: Window.lua, Layout.lua, Frame.lua and Takeover.lua (the two windows, taking
-- over B), Options.lua (its page).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.RTBags (account-wide; the key was TSMBags before the modules were
-- renamed, the root migration 2 in Suite.lua moves it)
--   schema = 9 (1: first saved settings; 2: your own sections and containers; 3: the sections follow TSM's
--     group tree and each group's eye, so the saved sections, containers, order and names are gone; 4: a new
--     install starts with Other on; 5: ...off again; 6: global.sizes keys follow the windows' new frame names;
--     7: a new install starts folded except Suggest; 8: Junk starts off, for everyone once; 9: two saved keys
--     nothing could set any more go: global.names (a player's own name for a built-in section: a renamed section
--     reads its own name again) and global.sizes.RoboToolsBagsGroupPopup (the size of 1.x's "Add a section for a
--     TSM group" popup). Never reuse those keys)
--   global.shown = { [a TSM group's path without its order numbers, lowercase] = true / false }: the eyes the
--     player flipped (the eye on each group in a group tree: on = that group is a section in your bags). Missing =
--     that group's default: on for a kept group (Do Not Sell), off for any other.
--   global.knownGroups = { [the same key] = true }: the groups the bags have seen, so one made later starts shown
--   global.hidden = { [built-in section key, or "all" for Full Inventory] = true }: the built-in boxes that are
--     turned off (missing = none). A section turned off still claims its items, so they land in no other section:
--     they show in Full Inventory only (Junk's not even there). Each has a checkbox on the RT Bags page, and where a
--     TSM group has that job the group's eye is the same setting. "other" (No Suggestion) has its own row under
--     Suggest in the page's Item Groups (it has no group of its own); a new install has it off (migration 5).
--   global.boxOrder = { box key, ... }: the boxes' order as the page last saved it (missing = the default;
--     BoxOrder.lua). A first setup's picked order is saved here too, with "*groups*" standing for the player's own
--     groups (between the fourth and the fifth default box)
--   global.layoutBefore = { customSections, containers, order, labels, nextId }: the layout from before
--     schema 3, kept as it was. Nothing reads it.
--   global.autoSort = "open" (sort when the bags open) / "button" (only the Sort button); read it with
--     M.SortMode()
--   global.tidy = false when "Also tidy your real WoW bags" is off (missing = on; Tidy.lua)
--   global.point = { point, x, y }: where the window was dragged (nil = the default spot)
--   global.collapsed = { [unit or section key] = true / false }: boxes, and sections inside a box (a subgroup's
--     "group:<plain path>", a Suggest part's), folded (true) or opened (false) by clicking their header (bags), or
--     their caret in a group tree (one fold everywhere: BoxOrder.lua's M.FOLDS); global.bankCollapsed the same for the
--     bank, which no tree follows. Nothing saved for a box: global.foldNew decides (a section starts open).
--   global.bankPoint = { point, x, y }: where the bank window was dragged
--   global.sizes = { [window frame name] = { width, height } }: a window's size once its corner grip was dragged
--   global.newItemGlow = false when "Highlight newly looted items" is off (missing = on)
--   global.unusableMark / dimShownAbove / setMark = false when "Highlight items you can't use" / "Dim items whose
--     group is open" / "Mark Equipment items" is off (missing = on; read with M.UnusableMarkOn and the like)
--   global.refusingBags = { [bag item ID] = true }: bags (a Box of Souls, a quiver...) that read as normal bags
--     but refused an item the tidy put in them; the tidy never puts anything in them again (missing = none;
--     Tidy.lua). /rts debug bags reset empties it.
--   global.foldNew = true on a new install: a box nothing is saved for starts folded when it's one of the kept ones
--     (Equipment, Quest, Keys; Sections.lua's FOLDED_AT_START), open otherwise (false for anyone who had the bags
--     before schema 7: every unsaved box open; a box the player folded or opened is saved, so it wins).
--   global.keptBagAddons = { [addon name] = true }: another bag addon the player chose to keep (Keep it, in the
--     setup, or at login in builds before the login popup was dropped); RT Bags never asks about it again and says
--     nothing at login (its page's Turn off button still can). Options.lua, Takeover.lua.
-- ============================================================================

-- What migration 2 worked with (frozen: migrations never change). The flag container was saved then.
local OLD_FLAGS_CONTAINER = { key = "actions", label = "AH / Disenchant / Vendor", parts = { "vendor", "ah", "de" } }
local OLD_FLAGS_ORDER = { "ah", "de", "vendor" } -- how 1.4.0 drew them (kept for players who had it)
local OLD_FOLDED, OLD_BANK_FOLDED = { gear = true, dns = true, quest = true, keys = true }, { quest = true }

-- What migration 6 renames (frozen: migrations never change): the windows' old frame names, which keyed global.sizes
local OLD_SIZE_KEYS = { RoboToolsTSMBags = "RoboTools_RTBagsWindow", RoboToolsTSMBank = "RoboTools_RTBagsBankWindow" }

local M = Core:NewModule("RTBags", {
  title = "RT Bags",
  order = 1, -- (every module list: RT Bags, RT Group Picker, RT Tooltip, RT Mail, RT Mat Link)
  description = "RT Bags allows you to see your bags and bank in sections by what to do with each item.",
  schema = 9,
  migrations = {
    -- 2: sections and containers the player makes. The flag container was built in before; now it's saved,
    -- under the same key, so the saved order and folds still fit.
    -- A player who had Bags before keeps what they saw: the flag sections in their old order, and nothing
    -- newly folded (a new install has no global table yet here, and starts on the defaults below).
    [2] = function(saved)
      local hadBagsBefore = saved.global ~= nil
      saved.global = saved.global or {}
      local global = saved.global
      if type(global.customSections) ~= "table" then global.customSections = {} end
      if type(global.containers) ~= "table" then
        global.containers = { Core.Copy(OLD_FLAGS_CONTAINER) }
        if hadBagsBefore then global.containers[1].parts = Core.Copy(OLD_FLAGS_ORDER) end
      end
      if hadBagsBefore then
        -- (what a new install starts folded is saved as "opened" for them, so nothing folds on its own)
        for setting, startsFolded in pairs({ collapsed = OLD_FOLDED, bankCollapsed = OLD_BANK_FOLDED }) do
          if type(global[setting]) ~= "table" then global[setting] = {} end
          for unitKey in pairs(startsFolded) do
            if global[setting][unitKey] == nil then global[setting][unitKey] = false end
          end
        end
      end
    end,
    -- 3: the sections follow TSM's group tree and the eye on each group (RT Group Picker's sidebar), so there's
    -- no list to build any more. A group that had a section keeps its eye on; the saved sections, containers,
    -- order and names are put aside in layoutBefore. A new install (startedAt 0) starts without Other.
    [3] = function(saved, startedAt)
      saved.global = saved.global or {}
      local global = saved.global
      local shown = type(global.shown) == "table" and global.shown or {}
      for _, custom in ipairs(type(global.customSections) == "table" and global.customSections or {}) do
        if type(custom) == "table" and type(custom.group) == "string" then shown[custom.group:lower()] = true end
      end
      global.shown = shown
      if (startedAt or 0) > 0 then
        global.layoutBefore = { customSections = global.customSections, containers = global.containers,
          order = global.order, labels = global.labels, nextId = global.nextId }
      else
        if type(global.hidden) ~= "table" then global.hidden = {} end
        global.hidden.other = true
      end
      global.customSections, global.containers, global.order, global.labels, global.nextId = nil, nil, nil, nil, nil
    end,
    -- 4: a new install starts with Other on after all. Anyone whose settings were already here keeps Other as
    -- they had it.
    [4] = function(saved, startedAt)
      if (startedAt or 0) > 0 then return end
      local global = saved.global
      if type(global) == "table" and type(global.hidden) == "table" then global.hidden.other = nil end
    end,
    -- 5: ...and off again: a new install starts with Other off (Full Inventory already shows those items). Anyone
    -- whose settings were already here keeps it as is.
    [5] = function(saved, startedAt)
      if (startedAt or 0) > 0 then return end
      saved.global = saved.global or {}
      if type(saved.global.hidden) ~= "table" then saved.global.hidden = {} end
      saved.global.hidden.other = true
    end,
    -- 6: the RT rename renamed the windows' frames, and global.sizes is keyed by frame name: move each saved size over
    -- (a size already saved under the new name wins; the old key is cleared either way).
    [6] = function(saved)
      local sizes = type(saved.global) == "table" and saved.global.sizes
      if type(sizes) ~= "table" then return end
      for oldName, newName in pairs(OLD_SIZE_KEYS) do
        if sizes[oldName] ~= nil then
          if sizes[newName] == nil then sizes[newName] = sizes[oldName] end
          sizes[oldName] = nil
        end
      end
    end,
    -- 7: a new install starts with every box folded except Suggest, the one you act on. Anyone whose settings were
    -- already here keeps their bags as they are (foldNew off).
    [7] = function(saved, startedAt)
      if (startedAt or 0) == 0 then return end
      saved.global = saved.global or {}
      saved.global.foldNew = false
    end,
    -- 8: Junk starts off, for a new install and once for everyone who had it on. It can be turned back on on the
    -- RT Bags page or with Junk's eye in the Group Picker.
    [8] = function(saved)
      saved.global = saved.global or {}
      if type(saved.global.hidden) ~= "table" then saved.global.hidden = {} end
      saved.global.hidden.junk = true
    end,
    -- 9: saved keys with no way left to set them. A built-in section's own name (no window has had a name box since
    -- 1.x) and the size of 1.x's "Add a section for a TSM group" popup (frozen here: the popup's frame name). Only
    -- this table is touched. A new install has no global table yet.
    [9] = function(saved)
      local global = saved.global
      if type(global) ~= "table" then return end
      global.names = nil
      if type(global.sizes) == "table" then global.sizes.RoboToolsBagsGroupPopup = nil end
    end,
  },
  profiles = false,
  -- (collapsed / bankCollapsed start empty: global.foldNew says what a box nothing is saved for starts as)
  defaults = { global = { autoSort = "open", collapsed = {}, bankCollapsed = {}, sizes = {},
    keptBagAddons = {}, foldNew = true },
    profile = {} },
  -- What Reset RoboTools Settings leaves alone (Core/Engine/Reset.lua): the old layout, the bags that refused the tidy,
  -- and the other bag addons the player chose to keep (no new question after it). The groups the bags have seen
  -- (knownGroups) go with the eyes (shown): a Reset starts both over as a new install does.
  keepGlobal = { "layoutBefore", "refusingBags", "keptBagAddons" },
  -- What the player's linked accounts share (Core/Engine/AccountSync.lua). Not what the bags found out by themselves:
  -- the groups they have seen (knownGroups) and the bags that refused the tidy
  crosses = { "global.autoSort", "global.foldNew", "global.shown.*", "global.hidden.*", "global.collapsed.*",
    "global.bankCollapsed.*", "global.point", "global.bankPoint", "global.sizes.*", "global.keptBagAddons.*",
    "global.boxOrder", "global.tidy", "global.newItemGlow", "global.unusableMark", "global.dimShownAbove",
    "global.setMark" },
  -- (its page's Reset button says this in its ask: the boxes' switches and order are ours, the groups are TSM's)
  resetNote = "Which groups show in your bags, the order of RoboTools' own boxes, and the bags' place and size go " ..
    "back too. Your TSM groups keep their order.",
})
ns.RTBags = M

-- A slot key names one bag slot as text, "bag:slot" ("0:5"): what every list of squares in this module holds
function M.SlotKey(bag, slot)
  return bag .. ":" .. slot
end

-- A slot key's bag and slot, as numbers (a bag ID can be negative: the old bank, the keyring)
function M.BagAndSlot(slotKey)
  local bag, slot = slotKey:match("^(-?%d+):(%d+)$")
  return tonumber(bag), tonumber(slot)
end

M.SORT_MODES = { "open", "button" }
M.SORT_LABELS = { open = "When the bags open", button = "Only with the Sort button" }

-- The auto-sort setting ("open" for anything else, like the "live" mode earlier dev builds had)
function M.SortMode()
  return M.SORT_LABELS[M.db.global.autoSort] and M.db.global.autoSort or "open"
end

-- Other bag addons: RT Bags stays out of the way while one of these is on
M.OTHER_BAG_ADDONS = { "Baganator", "Bagnon", "AdiBags", "ArkInventory", "BetterBags", "Combuctor", "Inventorian",
  "LiteBag", "Sorted", "OneBag3", "ElvUI" }
-- A whole UI that only has bags as one part: it counts only while its bags are on, and it's never offered to be
-- turned off (its own bag setting is)
local ELVUI = "ElvUI"

-- Whether ElvUI's own bags are on (its settings: ElvUI[1].private.bags.enable; on when they can't be read)
local function ElvUIBagsOn()
  local engine = type(ElvUI) == "table" and ElvUI[1]
  local saved = type(engine) == "table" and type(engine.private) == "table" and engine.private.bags
  if type(saved) ~= "table" or saved.enable == nil then return true end
  return saved.enable and true or false
end

-- The name of another bag addon that's on, or nil
function M.OtherBagAddon()
  for _, name in ipairs(M.OTHER_BAG_ADDONS) do
    if Core.IsAddOnLoaded(name) and (name ~= ELVUI or ElvUIBagsOn()) then return name end
  end
end

-- Whether that addon can be turned off from here (not ElvUI: its bag setting is the switch)
function M.CanTurnOff(name)
  return name ~= nil and name ~= ELVUI
end

-- What to tell a player whose bags didn't change: which addon has them, and what to do. nil when none does.
-- (what's on, then what to do)
function M.OtherBagAddonNote()
  local other = M.otherAddon or M.OtherBagAddon()
  if not other then return nil end
  if not M.CanTurnOff(other) then
    return ("%s's bags are on. To use RT Bags, turn off %s's bags in its settings (/ec > Bags)."):format(other, other)
  end
  return ("%s is on. To use RT Bags, turn %s off."):format(other, other)
end

M.spec.statusNote = M.OtherBagAddonNote -- (the Suite page's module list adds it to this module's tooltip)

-- Whether RT Bags asks to turn that addon off (in the setup) and names it at login: one it can turn off, not kept
-- before
---@param name string|nil
---@return boolean
function M.ShouldAskToTurnOff(name)
  return M.CanTurnOff(name) and not M.db.global.keptBagAddons[name]
end

-- Turns that addon off for every character on the account (the game's own switch, as in the AddOns list with
-- "All characters" picked). It takes effect after the reload the caller does. Returns whether it could.
function M.TurnOffOtherBagAddon(name)
  if not M.CanTurnOff(name) then return false end
  local disable = (C_AddOns and C_AddOns.DisableAddOn) or DisableAddOn
  if not disable then return false end
  disable(name) -- (no character given: every character)
  return true
end

-- ============================================================================
-- Start up
-- ============================================================================

function M:OnEnable()
  M.CreateOptions()
  M.EnableBags()
  -- An item's group changed inside the Suite (an RT Group Picker move, waiting for a reload): it shows in its new
  -- section right away. The sections are packed again, so no empty square is left where it was (the player
  -- moved it on purpose; nothing in the real bags moves).
  TSM.OnItemGroupChanged(Core.Guard(M, "showing an item in its new group", function() M.RefreshAll(true) end))
  -- A group's Do Not Sell turned on or off (or anything else in the file system changed): its items move to or
  -- from the DNS box right away
  Core.FileSystem.OnChanged(function() M.RefreshAll(true) end)
  -- ...and the same when an item is marked Equipment or taken off that list
  Core.EquipmentList.OnChanged(function() M.RefreshAll(true) end)
  -- New prices for every window (the mailbox opening, Send: Core.Suggest.Refresh): an open window shows what RT Mail
  -- lists
  Core.Suggest.OnRefreshed(function() M.RefreshAll(false) end)
end
