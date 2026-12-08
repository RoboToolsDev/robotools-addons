-- RT Bags (RoboTools: TSM Enhancement Suite module; key and folder RTBags): your bags (and your bank, in the same
-- window design) with quick-access sections on top (your DNS groups, Equipment, the AH / Disenchant / Vendor
-- flags, ...) and an "All items" grid below that always shows every slot in its real bag spot, so nothing
-- shifts when you sell or loot. Items shown in an open section above are dimmed in All items; fold a section
-- (click its header) and its items show normally down there again.
-- It's only a view: items never move in your real bags, so sorting is instant. Blizzard's own item buttons
-- (ContainerFrameItemButtonTemplate) do the clicking, so using, selling, mail attach, splitting and dragging
-- work like the default bags (an item shown twice has two buttons for the same slot; both work).
-- The one thing that does move real items is the Sort button's tidy (Tidy.lua): stacks combine, special bags
-- fill first, then one bag at a time.
-- Files: RTBags.lua (settings, sections, order), Tidy.lua (the Sort button's tidy of the real bags), Window.lua
-- (the window, taking over B), Options.lua (its page).

local _, ns = ...
local Core = ns.Core
local TSM, Item = Core.TSM, Core.Item

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.RTBags (account-wide; the key was TSMBags until the RT rename, the root
-- migration 2 in Suite.lua moves it)
--   schema = 6 (1: first saved settings; 2: your own sections and containers; 3: the sections follow TSM's
--     group tree and each group's eye, so the saved sections, containers, order and names are gone; 4: a new
--     install starts with Other on; 5: ...off again; 6: global.sizes keys follow the windows' new frame names;
--     7: a new install starts folded except Suggest; 8: Junk starts off, for everyone once: ADR 0022)
--   global.shown = { [TSM group path, lowercase] = true / false }: the eyes the player flipped (the eye on
--     each group in a group tree: on = that group is a section in your bags). Missing = that group's default:
--     on for a group inside DNS, off for any other.
--   global.hidden = { [built-in section key] = true }: built-in sections that are turned off (missing =
--     none). A turned-off section matches nothing and isn't shown. Equipment's and DNS's are their groups'
--     eyes; the others have a row with an eye under the groups in the sidebar (M.SECTION_LIST).
--   global.names = { [built-in section key, or "actions" for the Suggest box] = name }: the player's names
--     for those rows (missing = its own name)
--   global.layoutBefore = { customSections, containers, order, labels, nextId }: the layout from before
--     schema 3, kept as it was. Nothing reads it.
--   global.autoSort = "open" (sort when the bags open) / "button" (only the Sort button); read it with
--     M.SortMode()
--   global.tidy = false when "Sorting also tidies your real bags" is off (missing = on; Tidy.lua)
--   global.point = { point, x, y }: where the window was dragged (nil = the default spot)
--   global.collapsed = { [unit key] = true / false }: sections folded (true) or opened (false) by clicking
--     their header (bags); global.bankCollapsed the same for the bank. A new player starts with FOLDED.
--   global.bankPoint = { point, x, y }: where the bank window was dragged
--   global.newItemGlow = false when "Highlight newly looted items" is off (missing = on)
--   global.refusingBags = { [bag item ID] = true }: bags (a Box of Souls, a quiver...) that read as normal bags
--     but refused an item the tidy put in them; the tidy never puts anything in them again (missing = none;
--     Tidy.lua). /robotools dev bags reset empties it.
--   global.foldNew = true on a new install: a box nothing is saved for starts folded, except Suggest (false for anyone
--     who had the bags before; a box the player folded or opened is saved, so it wins). Sections.lua.
--   global.keptBagAddons = { [addon name] = true }: another bag addon the player chose to keep (Keep it, at login
--     or in the setup); RT Bags never asks about it again (its page's Turn off button still can). Options.lua.
-- ============================================================================

-- What migration 2 worked with (frozen: migrations never change). The flag container was saved then.
local OLD_FLAGS_CONTAINER = { key = "actions", label = "AH / Disenchant / Vendor", parts = { "vendor", "ah", "de" } }
local OLD_FLAGS_ORDER = { "ah", "de", "vendor" } -- how 1.4.0 drew them (kept for players who had it)
local OLD_FOLDED, OLD_BANK_FOLDED = { gear = true, dns = true, quest = true, keys = true }, { quest = true }

-- What a new player starts with folded: the sections you look in now and then, so the window opens on what
-- you act on (your DNS groups, the flag sections and All items). Saved as true = folded, false = opened by
-- the player.
local FOLDED = {} -- (nothing starts folded: Quest and Keys are parts of DNS's box now, ADR 0017)
local BANK_FOLDED = {}

-- What migration 6 renames (frozen: migrations never change): the windows' old frame names, which keyed global.sizes
local OLD_SIZE_KEYS = { RoboToolsTSMBags = "RoboTools_RTBagsWindow", RoboToolsTSMBank = "RoboTools_RTBagsBankWindow" }

local M = Core:NewModule("RTBags", {
  title = "RT Bags",
  description = "Your bags with TSM-sorted sections on top and every slot in place below.",
  schema = 8,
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
    -- 4: a new install starts with Other on after all (Robot's call, 2026-12-03). Anyone whose settings were
    -- already here keeps Other as they had it.
    [4] = function(saved, startedAt)
      if (startedAt or 0) > 0 then return end
      local global = saved.global
      if type(global) == "table" and type(global.hidden) == "table" then global.hidden.other = nil end
    end,
    -- 5: Robot changed his mind (2026-12-03): a new install starts with Other off again (Full Inventory already
    -- shows those items). Other now sits inside Suggest; anyone whose settings were already here keeps it as is.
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
    -- 7: a new install starts with every box folded except Suggest (Robot, UAT 1zb r3). Anyone whose settings were
    -- already here keeps their bags as they are (foldNew off).
    [7] = function(saved, startedAt)
      if (startedAt or 0) == 0 then return end
      saved.global = saved.global or {}
      saved.global.foldNew = false
    end,
    -- 8: Junk starts off (Robot 2026-12-08, ADR 0022), for a new install and once for everyone who had it on. It can
    -- be turned back on on the RT Bags page or with Junk's eye in the Group Picker.
    [8] = function(saved)
      saved.global = saved.global or {}
      if type(saved.global.hidden) ~= "table" then saved.global.hidden = {} end
      saved.global.hidden.junk = true
    end,
  },
  profiles = false,
  -- (global.sizes[window name] = { width, height }: a window's size once it's resized with its corner grip)
  defaults = { global = { autoSort = "open", collapsed = FOLDED, bankCollapsed = BANK_FOLDED, sizes = {},
    keptBagAddons = {}, foldNew = true },
    profile = {} },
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
  local isAddOnLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  if not isAddOnLoaded then return nil end
  for _, name in ipairs(M.OTHER_BAG_ADDONS) do
    if isAddOnLoaded(name) and (name ~= ELVUI or ElvUIBagsOn()) then return name end
  end
end

-- Whether that addon can be turned off from here (not ElvUI: its bag setting is the switch)
function M.CanTurnOff(name)
  return name ~= nil and name ~= ELVUI
end

-- What to tell a player whose bags didn't change: which addon has them, and what to do. nil when none does.
function M.OtherBagAddonNote()
  local other = M.otherAddon or M.OtherBagAddon()
  if not other then return nil end
  if not M.CanTurnOff(other) then
    return ("%s's bags are on, so RT Bags stays out of the way. Turn off ElvUI's bags in its settings " ..
      "(/ec > Bags) to use it."):format(other)
  end
  return ("%s is on, so RT Bags stays out of the way. Turn %s off to use it."):format(other, other)
end

M.spec.statusNote = M.OtherBagAddonNote -- (the Suite page's module list adds it to this module's tooltip)

-- Whether RT Bags asks to turn that addon off (at login or in the setup): one it can turn off, not kept before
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

ns.Suite.AddCommand("bags", M, "RT Bags: open or close your bags", function() M.Toggle() end)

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
end
