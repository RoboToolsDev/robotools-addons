--[[
  RT Bags: your bags and bank in boxes by what to do with each item, with every slot in Full Inventory below them.
  Only a view: just the tidy moves real items (Tidy.lua). This file has the settings and makes no frames.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

--[[
  Saved settings, account-wide
  global.shown: { [group key] = true or false }, the eyes the player flipped. A group key is its TSM path, lowercase and
    without its order numbers
  global.knownGroups: { [group key] = true }, the groups the bags have seen, so one made later starts shown
  global.hidden: { [section key, or "all" for Full Inventory] = true }, the built-in sections that are off. They
    still claim their items
  global.boxOrder: { box key, ... }, or nil for the default. "*groups*" stands for the player's own groups
  global.layoutBefore: the layout from before schema 3. Nothing reads it
  global.autoSort: "open" (when the bags open) or "button". Read it with M.GetSortMode
  global.tidy: false when the real bags aren't tidied
  global.point, global.bankPoint: { point, x, y, the screen's point }, where a window was dragged
  global.collapsed, global.bankCollapsed: { [box or section key] = true for folded, false for open }
  global.foldNew: true when the kept boxes start folded (BoxOrder.lua's FOLDED_AT_START). false for bags from before
    schema 7
  global.sizes: { [window frame name] = { width, height } }
  global.newItemGlow, global.unusableMark, global.dimShownAbove, global.setMark: false when that highlight is off
  global.refusingBags: { [bag item ID] = true }, bags that refused an item from the tidy (Tidy.lua)
  global.keptBagAddons: { [addon name] = true }, other bag addons the player chose to keep
]]

-- What migration 2 worked with (frozen: a migration never changes)
local OLD_FLAGS_CONTAINER = { key = "actions", label = "AH / Disenchant / Vendor", parts = { "vendor", "ah", "de" } }
local OLD_FLAGS_ORDER = { "ah", "de", "vendor" } -- how 1.4.0 drew them
local OLD_FOLDED, OLD_BANK_FOLDED = { gear = true, dns = true, quest = true, keys = true }, { quest = true }

-- What migration 6 renames (frozen): the windows' old frame names
local OLD_SIZE_KEYS = { RoboToolsTSMBags = "RoboTools_RTBagsWindow", RoboToolsTSMBank = "RoboTools_RTBagsBankWindow" }

-- It counts only while its own bags are on, and its bag setting is the switch, so it's never turned off from here
local ELVUI = "ElvUI"

--- Migration 2: what a new install starts folded is saved as open for whoever had the bags before (frozen)
local function SaveOldFoldsOpen(global)
  for setting, startsFolded in pairs({ collapsed = OLD_FOLDED, bankCollapsed = OLD_BANK_FOLDED }) do
    if type(global[setting]) ~= "table" then
      global[setting] = {}
    end

    for unitKey in pairs(startsFolded) do
      if global[setting][unitKey] == nil then
        global[setting][unitKey] = false
      end
    end
  end
end

local M = Core:NewModule("RTBags", {
  title = "RT Bags",
  order = 1, -- first in every module list
  description = "RT Bags allows you to see your bags and bank in sections by what to do with each item.",
  schema = 9,
  migrations = {
    -- The player's own sections and containers. Whoever had the bags before keeps the flag boxes' old order and folds
    [2] = function(saved)
      local hadBagsBefore = saved.global ~= nil
      saved.global = saved.global or {}
      local global = saved.global
      if type(global.customSections) ~= "table" then
        global.customSections = {}
      end

      if type(global.containers) ~= "table" then
        global.containers = { Core.Copy(OLD_FLAGS_CONTAINER) }
        if hadBagsBefore then
          global.containers[1].parts = Core.Copy(OLD_FLAGS_ORDER)
        end
      end

      if hadBagsBefore then
        SaveOldFoldsOpen(global)
      end
    end,
    -- The sections follow TSM's groups and their eyes. A group that had a section keeps its eye on
    [3] = function(saved, startedAt)
      saved.global = saved.global or {}
      local global = saved.global
      local shownGroups = type(global.shown) == "table" and global.shown or {}
      for _, customSection in ipairs(type(global.customSections) == "table" and global.customSections or {}) do
        if type(customSection) == "table" and type(customSection.group) == "string" then
          shownGroups[customSection.group:lower()] = true
        end
      end

      global.shown = shownGroups
      if (startedAt or 0) > 0 then
        global.layoutBefore = {
          customSections = global.customSections,
          containers = global.containers,
          order = global.order,
          labels = global.labels,
          nextId = global.nextId,
        }
      else
        if type(global.hidden) ~= "table" then
          global.hidden = {}
        end

        global.hidden.other = true
      end

      global.customSections, global.containers, global.order, global.labels, global.nextId = nil, nil, nil, nil, nil
    end,
    -- On a new install, turns "other" (now No Suggestion) on, which 3 left off. 5 turns it off again
    [4] = function(saved, startedAt)
      if (startedAt or 0) > 0 then
        return
      end

      local global = saved.global
      if type(global) == "table" and type(global.hidden) == "table" then
        global.hidden.other = nil
      end
    end,
    -- On a new install, turns "other" off, and that's how it starts today
    [5] = function(saved, startedAt)
      if (startedAt or 0) > 0 then
        return
      end

      saved.global = saved.global or {}
      if type(saved.global.hidden) ~= "table" then
        saved.global.hidden = {}
      end

      saved.global.hidden.other = true
    end,
    -- The window frames were renamed, and global.sizes goes by their names
    [6] = function(saved)
      local sizes = type(saved.global) == "table" and saved.global.sizes
      if type(sizes) ~= "table" then
        return
      end

      for oldName, newName in pairs(OLD_SIZE_KEYS) do
        if sizes[oldName] ~= nil then
          if sizes[newName] == nil then
            sizes[newName] = sizes[oldName]
          end

          sizes[oldName] = nil
        end
      end
    end,
    -- A new install starts with its kept boxes folded. Everyone else keeps theirs as it is
    [7] = function(saved, startedAt)
      if (startedAt or 0) == 0 then
        return
      end
      saved.global = saved.global or {}
      saved.global.foldNew = false
    end,
    -- Junk starts off, once for everyone
    [8] = function(saved)
      saved.global = saved.global or {}
      if type(saved.global.hidden) ~= "table" then
        saved.global.hidden = {}
      end
      saved.global.hidden.junk = true
    end,
    -- Two keys nothing sets any more. Never reuse them
    [9] = function(saved)
      local global = saved.global
      if type(global) ~= "table" then
        return
      end

      global.names = nil
      if type(global.sizes) == "table" then
        global.sizes.RoboToolsBagsGroupPopup = nil
      end
    end,
  },
  profiles = false,
  defaults = {
    global = {
      autoSort = "open",
      collapsed = {},
      bankCollapsed = {},
      sizes = {},
      keptBagAddons = {},
      foldNew = true,
    },
    profile = {},
  },
  -- What Reset RoboTools Settings leaves alone
  keepGlobal = { "layoutBefore", "refusingBags", "keptBagAddons" },
  -- The page's Reset button says this when it asks
  resetNote = "Which groups show in your bags, the order of RoboTools' own boxes, and the bags' place and size go "
    .. "back too. Your TSM groups keep their order.",
})
ns.RTBags = M

--- Name a bag slot as text, "0:5" for bag 0, slot 5. Every list of squares holds these
function M.GetSlotKey(bag, slot)
  return bag .. ":" .. slot
end

--- Split a slot key into its bag and slot. A bag can be negative (the old bank, the keyring)
function M.SplitSlotKey(slotKey)
  local bag, slot = slotKey:match("^(-?%d+):(%d+)$")
  return tonumber(bag), tonumber(slot)
end

M.SORT_MODES = { "open", "button" }
M.SORT_LABELS = { open = "When the bags open", button = "Only with the Sort button" }

--- Get the auto-sort setting, "open" when what's saved is unknown
function M.GetSortMode()
  if M.SORT_LABELS[M.db.global.autoSort] then
    return M.db.global.autoSort
  end

  return "open"
end

-- RT Bags stays out of the way while one of these is on
M.OTHER_BAG_ADDONS = {
  "Baganator",
  "Bagnon",
  "AdiBags",
  "ArkInventory",
  "BetterBags",
  "Combuctor",
  "Inventorian",
  "LiteBag",
  "Sorted",
  "OneBag3",
  "ElvUI",
}

--- Check whether ElvUI's own bags are on. Yes when its settings can't be read
local function IsElvUIBagsOn()
  local engine = type(ElvUI) == "table" and ElvUI[1]
  local saved = type(engine) == "table" and type(engine.private) == "table" and engine.private.bags
  if type(saved) ~= "table" or saved.enable == nil then
    return true
  end

  return saved.enable and true or false
end

--- Get the name of another bag addon that's on
function M.GetOtherBagAddon()
  for _, name in ipairs(M.OTHER_BAG_ADDONS) do
    if Core.IsAddOnLoaded(name) and (name ~= ELVUI or IsElvUIBagsOn()) then
      return name
    end
  end
end

--- Check whether RT Bags can turn that addon off
function M.CanTurnOff(name)
  return name ~= nil and name ~= ELVUI
end

--- Tell a player whose bags didn't change which addon has them, and what to do
function M.GetOtherBagAddonNote()
  local otherAddon = M.otherAddon or M.GetOtherBagAddon()
  if not otherAddon then
    return nil
  end

  if not M.CanTurnOff(otherAddon) then
    return ("%s's bags are on. To use RT Bags, turn off %s's bags in its settings (/ec > Bags)."):format(
      otherAddon,
      otherAddon
    )
  end

  return ("%s is on. To use RT Bags, turn %s off."):format(otherAddon, otherAddon)
end

M.spec.statusNote = M.GetOtherBagAddonNote -- shown in the Suite page's module list

--- Check whether to ask about turning that addon off: RT Bags can, and the player didn't choose to keep it
---@param name string|nil
---@return boolean
function M.ShouldAskToTurnOff(name)
  return M.CanTurnOff(name) and not M.db.global.keptBagAddons[name]
end

--- Turn that addon off for every character, from the next reload on
function M.TurnOffOtherBagAddon(name)
  if not M.CanTurnOff(name) then
    return false
  end

  local disable = (C_AddOns and C_AddOns.DisableAddOn) or DisableAddOn
  if not disable then
    return false
  end

  disable(name) -- no character given means all of them
  return true
end

--- Start up

--- Make the page, take over the bags, and redraw them whenever something they show changes
function M:OnEnable()
  M.CreateOptions()
  M.EnableBags()

  -- Another account renamed or moved groups: they keep their eyes and folds. This runs before anything redraws
  Core.SharedGroups.OnGroupsMoved(function(moves)
    M.CarryEyes(moves)
    M.CarryFolds(moves)
  end)

  -- An item moved to another group: sort again, so no empty square is left where it was
  TSM.OnItemGroupChanged(Core.Guard(M, "showing an item in its new group", function()
    M.RefreshAll(true)
  end))

  -- Something in the file system changed, like a group's Do Not Sell
  Core.FileSystem.OnChanged(function() M.RefreshAll(true) end)

  -- An item was marked Equipment or taken off that list
  Core.EquipmentList.OnChanged(function() M.RefreshAll(true) end)

  -- Another of the player's accounts sent a change
  Core.AccountSync.OnSettingsArrived(function() M.RefreshAll(true) end)

  -- New prices, so an open window shows what RT Mail lists
  Core.Suggest.OnRefreshed(function() M.RefreshAll(false) end)
end
