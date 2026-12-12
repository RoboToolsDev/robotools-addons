-- RoboToolsCore, back end: Do Not Sell, the part of the file system (Core/FileSystem.lua) that answers "is this kept"
-- for a group and for an item. Split out of FileSystem.lua to keep it short.
--
-- One source. A group is Do Not Sell when TSM lists no operation of any kind for it, in the TSM profile in use.
-- Nothing of ours is saved for it, so nothing can be left behind under a path that is gone, and nothing makes a group
-- Do Not Sell for what it is called. Base Group and an item in no group never are.
-- A click is an edit. "Do Not Sell" (or its removal) in a RoboTools window is a waiting edit like a move or a rename
-- (Core/TSM/Moves.lua): the windows show it at once, Sync writes it (on: the operations come off the group and the
-- groups in it, kept to give back; off: they come back, for the whole branch), Cancel drops it and leaves nothing.
-- The one reading, FileSystem.IsDNSGroup, is what TSM will say once the waiting edits are written: the nearest edit
-- on the group or above it answers, else TSM's operations do.
-- An item: Blizzard first. One soulbound with no vendor price is always Do Not Sell (DefaultDNS); any other only
-- when its group is.
-- Nothing in here prints: a call that can't do it returns why (the module that asked says it in chat).

local _, ns = ...
local Core = ns.Core
local TSM, Item, FileSystem = Core.TSM, Core.Item, Core.FileSystem
local Store, Changed = FileSystem.parts.Store, FileSystem.parts.Changed
local NOT_LOADED, GONE = Core.Config.WHY_NOT_LOADED, Core.Config.WHY_GROUP_GONE

local answers = {} -- group path -> { isDNS, from, offFrom }, kept until anything changes
local answersProfile -- the TSM profile they were read in (another profile's groups answer for themselves)

-- Forgets what was kept of the groups' Do Not Sell (TSM's operations or the waiting edits may have changed)
function FileSystem.ClearInferred()
  answers = {}
end
TSM.OnWaitingChanged(function() answers = {} end)

-- ============================================================================
-- A group's Do Not Sell
-- ============================================================================

-- What TSM's operations say for a group as shown: Do Not Sell when it will list none once the waiting group changes
-- are written (TSM.WillHaveOperations: a group dragged into a Do Not Sell group takes that group's, none; one waiting
-- to be made takes what the group above it lists), and the group that makes it so: itself, or for one TSM doesn't
-- have yet the nearest group above that TSM has.
local function TSMSays(path)
  if TSM.WillHaveOperations(path) ~= false then return false end
  local from = path
  while from ~= "" and not TSM.SavedGroupPath(from) do from = FileSystem.Parent(from) end
  if from == "" then return false end -- (no group of TSM's in it or above it: nothing to read)
  return true, from
end

-- The reading: walking up from the group, the first waiting edit answers. Off: not Do Not Sell, for everything it
-- covers. On: Do Not Sell, for the edited group whatever it has, and for a group under it unless that group (or one
-- between) sets operations of its own that are the player's: Sync leaves those, so TSM answers. No edit: TSM answers.
-- withoutOwn = leave out the group's own edit (what it would read without it).
local function Read(path, withoutOwn)
  local walk, shielded = path, false
  while walk ~= "" do
    local edit
    if not (withoutOwn and walk == path) then edit = TSM.DNSEdit(walk) end
    if edit == false then return false, nil, walk end
    if edit == true then
      if walk == path or not shielded then return true, walk end
      break
    end
    local saved = TSM.SavedGroupPath(walk)
    if saved and TSM.GroupHasOwnOperations(saved) == true and not TSM.IsGivenOperations(saved) then shielded = true end
    walk = FileSystem.Parent(walk)
  end
  return TSMSays(path)
end

-- Whether a group is Do Not Sell, as every RoboTools window shows it: what TSM will say once the waiting edits are
-- written. Returns isDNS, from = the group that makes it Do Not Sell (the one a waiting "on" edit was made on, else
-- the group itself: TSM lists no operation for it), offFrom = the group whose waiting "off" edit answered.
---@param path string|nil
---@return boolean isDNS, string|nil from, string|nil offFrom
function FileSystem.IsDNSGroup(path)
  if type(path) ~= "string" or path == "" then return false, nil, nil end
  local profile = TSM.Profile()
  if profile ~= answersProfile then answers, answersProfile = {}, profile end
  local answer = answers[path]
  if not answer then
    answer = { Read(path) }
    answers[path] = answer
  end
  return answer[1] == true, answer[2], answer[3]
end

-- Whether Do Not Sell could be turned on or off for a group, with nothing changed (a menu grays the entry and shows
-- why). On: always, for a group that is there. Off needs an operation to give: the group lists one, RoboTools keeps
-- some for it, or a group above it (Base Group included) lists one; a TSM with none to give can't be turned off from
-- here. Returns true, or false + why not.
---@param path string
---@param on boolean
---@return boolean can, string|nil why
function FileSystem.CanSetDNS(path, on)
  if not Store() then return false, NOT_LOADED end
  if not FileSystem.Exists(path) then return false, GONE end
  if on then return true end
  local saved = TSM.SavedGroupPath(path)
  local above = saved and TSM.ParentGroup(saved)
  if not saved then
    -- (a group TSM doesn't have yet: the nearest group above it that TSM has gives)
    local walk = FileSystem.Parent(path)
    while walk ~= "" and not TSM.SavedGroupPath(walk) do walk = FileSystem.Parent(walk) end
    above = TSM.SavedGroupPath(walk) or ""
  end
  if TSM.CanGiveOperations(saved, above) then return true end
  return false, ("%s can't be taken off Do Not Sell here: %s"):format(TSM.FormatGroup(path), TSM.WHY_NOTHING_TO_GIVE)
end

-- Turns Do Not Sell on or off for a group: an edit that waits for Sync (backup first), shown at once. Asking for what
-- the group already reads without an edit of its own takes that edit back, so nothing waits; asking twice is the same
-- as asking once. Returns true, or false + why not (FileSystem.CanSetDNS's, or no backup).
---@param path string
---@param on boolean
---@return boolean done, string|nil why
function FileSystem.SetDNS(path, on)
  on = on == true
  local can, why = FileSystem.CanSetDNS(path, on)
  if not can then return false, why end
  if Read(path, true) == on then
    TSM.DropDNSEdit(path)
  else
    local set, whyNot = TSM.SetDNSEdit(path, on)
    if not set then return false, whyNot end
  end
  -- (Core/FileSystem/DNSUpgrade.lua, loaded next: Do Not Sell removed here is the player's answer to a setting an
  -- earlier build saved for this group, so the upgrade stops holding it)
  if not on and FileSystem.AnswerDNSUpgrade then FileSystem.AnswerDNSUpgrade(path) end
  Changed()
  return true
end

-- ============================================================================
-- An item's Do Not Sell
-- ============================================================================

-- An item's default Do Not Sell, Blizzard's answer before any group: true when the game leaves it no way out, it
-- can't be sold (no vendor price) and can't be moved (soulbound: bound when picked up or a quest item, or isBound =
-- this bag slot's copy is bound). Anything Blizzard lets you vendor, mail or post is false. An item the game hasn't
-- loaded yet is false until it has.
---@param itemString string|nil
---@param isBound boolean|nil
---@return boolean
function FileSystem.DefaultDNS(itemString, isBound)
  if type(itemString) ~= "string" then return false end
  local info = Item.Info(itemString)
  if not info or info.sellPrice ~= 0 then return false end
  return isBound == true or Item.BindsOnPickup(info.bindType)
end

-- Whether an item is Do Not Sell and why: its Blizzard default first, else its group's (FileSystem.IsDNSGroup).
-- Returns isDNS, from = FileSystem.DNS_BLIZZARD, the group path that makes it DNS, or nil.
---@param itemString string|nil
---@param isBound boolean|nil
---@return boolean isDNS, string|nil from
function FileSystem.DNSFrom(itemString, isBound)
  if FileSystem.DefaultDNS(itemString, isBound) then return true, FileSystem.DNS_BLIZZARD end
  local isDNS, from = FileSystem.IsDNSGroup(FileSystem.FolderOf(itemString))
  return isDNS, from
end

-- Whether an item is Do Not Sell (FileSystem.DNSFrom without the why)
---@param itemString string|nil
---@param isBound boolean|nil
---@return boolean
function FileSystem.IsDNS(itemString, isBound)
  return (FileSystem.DNSFrom(itemString, isBound))
end

-- ============================================================================
-- Stand-ins, until RT Group Picker asks the calls above
-- ============================================================================

-- Do Not Sell used to be a saved group attribute, and RT Group Picker still asks for it that way. These keep its
-- calls answering on top of the edits, and go once it asks FileSystem.IsDNSGroup / CanSetDNS / SetDNS itself:
--   FileSystem.DNSSetting(path)                 = FileSystem.IsDNSGroup (the same three answers)
--   FileSystem.SetFolderAttr(path, "dns", v)    = FileSystem.SetDNS; v = nil meant "what the group above reads"
--   FileSystem.FolderAttr(path, "dns")          = the group's own waiting edit (TSM.DNSEdit), nil when none
--   FileSystem.InheritedAttr(path, "dns")       = FileSystem.IsDNSGroup's first two answers
-- (the last three are a line each in Core/FileSystem.lua, where those calls live)
FileSystem.DNSSetting = FileSystem.IsDNSGroup
