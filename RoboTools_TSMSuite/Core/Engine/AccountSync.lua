--[[
  Account Sync: a player's linked WoW accounts agree on what happens to an item. This file knows which settings cross
  between them, and stamps a change with the server's time and this account, so the newest change wins everywhere.
  Settings.lua decides what wins, Sharing.lua tells the others, Members.lua, Link.lua and Meet.lua keep who is linked.

  A module names what crosses in its spec (Core:NewModule). A key it doesn't name stays on its own account:
    crosses = { { "global.levers.*", check = callback }, { "profiles.*.targets", check = callback, counts = callback,
    saves = callback } }
  The path goes down from db.saved. A * (one at most) makes every key there a setting of its own. What the path ends at
  is one setting, whole: a list in order is never mixed from two accounts' edits
  check(value, key): true when a value from another account can be this setting's. A line without it takes none
  counts(value): the part of a value that counts, nil for none (RT Mail's empty last line comes and goes by itself)
  saves(value): what is saved for such a part, nil to delete the setting

  Saved where the Suite says (UseStore), once linked
  id: this account's ID in the link
  stamps: { [module name] = { [path] = { [the key its * stands for, "" with no *] = { at, account, gone } } } }. at is
    the server's time and account an account's ID, or at is below 0 and account "" when it was given up (Settings.lua).
    gone = true when the setting was deleted
  key, keyAt, members, removed: the linked accounts (Members.lua)
  lastCharacter: { [account's ID] = the character we last met it on }
  isNew: it joined and hasn't had the others' settings yet. 1, or one more than the account that let it in was
  leaving: true when the player unlinked it and no other account could be told yet
  ended: alone in here once the link ended by itself, why (AccountSync.ENDED), until it's linked again
]]

local _, ns = ...
local Core = ns.Core

local AccountSync = {}
Core.AccountSync = AccountSync

local LOOK_SECONDS = 1 -- between two looks for a changed setting
local OWNER = Core.Messages.OWNER -- what an error here is logged under
local NOTICING = "noticing the settings you changed"
local ANY_KEY, NO_KEY = "*", "" -- a path's "every key here", and the key of a setting whose path has none
AccountSync.ANY_KEY = ANY_KEY

local getStore -- callback() -> the saved table above, or nil while there is none
local setStore -- callback(table or nil): puts another one in its place

--- Take where the link and its stamps are saved from the Suite, once as it loads
---@param getter fun(): table|nil
---@param setter fun(saved: table|nil)
function AccountSync.UseStore(getter, setter)
  getStore, setStore = getter, setter
end

--- Get the saved link, also one with no other account in it
---@return table|nil
function AccountSync.GetSavedLink()
  local saved = getStore and getStore()
  return type(saved) == "table" and saved.id ~= nil and saved or nil
end

--- Put a link in place of the saved one, nil for none
---@param saved table|nil
function AccountSync.SaveLink(saved)
  setStore(saved)
end

--- Get why the link ended by itself (AccountSync.ENDED), until this account is linked again
---@return string|nil
function AccountSync.GetEndedReason()
  local saved = getStore and getStore()
  return type(saved) == "table" and saved.ended or nil
end

--- Get the saved link while it has another account in it and this one isn't leaving
local function GetLink()
  local saved = AccountSync.GetSavedLink()
  if not saved or saved.leaving or type(saved.members) ~= "table" then
    return nil
  end

  for id in pairs(saved.members) do
    if id ~= saved.id then
      return saved
    end
  end
end

---@return boolean
function AccountSync.IsLinked()
  return GetLink() ~= nil
end

--- The settings that cross

-- module -> its crosses lines, read once. hasKey = there is a * in the path
local crossLinesByModule = {}

--- Get a module's lines of crosses, read once
---@param M RoboTools.Module
---@return table[]
function AccountSync.GetCrossLines(M)
  if crossLinesByModule[M] then
    return crossLinesByModule[M]
  end

  local crossLines = {}
  for index, line in ipairs(M.spec.crosses or {}) do
    local path, parts, hasKey = line[1], {}, false
    for part in path:gmatch("[^.]+") do
      parts[#parts + 1] = part
      hasKey = hasKey or part == ANY_KEY
    end

    crossLines[index] =
      { path = path, parts = parts, hasKey = hasKey, check = line.check, counts = line.counts, saves = line.saves }
  end

  crossLinesByModule[M] = crossLines
  return crossLines
end

--- Get what a line of crosses holds now, by the key its * stands for. Tables in it can be the module's own
---@param M RoboTools.Module
---@param crossLine table one of GetCrossLines's
---@return table<string, any>
function AccountSync.GetValues(M, crossLine)
  local values = {}

  --- Follow the path down from here, and note each value it ends at
  local function Walk(saved, depth, key)
    if saved == nil then
      return
    end

    local part = crossLine.parts[depth]
    if part == nil then
      if crossLine.counts then
        saved = crossLine.counts(saved)
      end

      values[key] = saved
      return
    end

    if type(saved) ~= "table" then
      return
    end

    if part ~= ANY_KEY then
      return Walk(saved[part], depth + 1, key)
    end

    for name, value in pairs(saved) do
      if type(name) == "string" then
        Walk(value, depth + 1, name)
      end
    end
  end

  Walk(M.db.saved, 1, NO_KEY)
  return values
end

--- Noticing a change

-- [module name][path] = what GetValues gave at the last look, copied. nil while the settings aren't watched
local lastLook
local skippedLines = {} -- [crossLine] = true: comparing it failed, so it isn't watched again this session

--- Get target[key], made when it isn't a table yet
local function EnsureTable(target, key)
  if type(target[key]) ~= "table" then
    target[key] = {}
  end
  return target[key]
end

--- Check whether the settings are watched now. Take nothing from another account while they aren't
---@return boolean
function AccountSync.IsWatching()
  return lastLook ~= nil
end

--- Get a line of crosses as it was at the last look, nil when it isn't watched
---@param M RoboTools.Module
---@param crossLine table
---@return table<string, any>|nil
function AccountSync.GetSeen(M, crossLine)
  return lastLook and not skippedLines[crossLine] and lastLook[M.name] and lastLook[M.name][crossLine.path] or nil
end

--- Get the saved stamps of a line of crosses, and make them when there are none yet
---@param link table
---@param M RoboTools.Module
---@param crossLine table
---@return table
function AccountSync.EnsureStamps(link, M, crossLine)
  return EnsureTable(EnsureTable(EnsureTable(link, "stamps"), M.name), crossLine.path)
end

--- Stamp a setting as changed now, by this account
local function StampSetting(link, M, crossLine, key, isGone)
  local stamps = AccountSync.EnsureStamps(link, M, crossLine)
  local lastChangedAt = type(stamps[key]) == "table" and tonumber(stamps[key].at) or 0
  -- Always later than the stamp it had, so two changes in one second keep their order, also with one that just came in
  stamps[key] = { at = math.max(GetServerTime(), lastChangedAt + 1), account = link.id, gone = isGone or nil }
end

--- Stamp what changed in a line of crosses since the last look, and add it to changes
local function NoteLineChanges(link, M, crossLine, changes)
  local lastValues = EnsureTable(EnsureTable(lastLook, M.name), crossLine.path)
  local values = AccountSync.GetValues(M, crossLine)
  local function NoteChanged(key, value)
    lastValues[key] = type(value) == "table" and Core.Copy(value) or value
    if link then
      StampSetting(link, M, crossLine, key, value == nil)
    end

    changes[#changes + 1] = { M = M, crossLine = crossLine, key = key }
  end

  for key, value in pairs(values) do
    if not Core.IsSame(value, lastValues[key]) then
      NoteChanged(key, value)
    end
  end

  for key in pairs(lastValues) do
    if values[key] == nil then
      NoteChanged(key, nil)
    end
  end

  return true -- LookAtLine takes anything else for a failure
end

--- Note a line's changes, unless comparing it has failed before
local function LookAtLine(link, M, crossLine, changes)
  if skippedLines[crossLine] then
    return
  end

  -- One that fails (a damaged saved file) is left alone from then on, so no stamp the player didn't make
  if not Core.RunSafely(OWNER, NOTICING, NoteLineChanges, link, M, crossLine, changes) then
    skippedLines[crossLine] = true
    AccountSync.Settings.ForgetEntries()
  end
end

--- Stamp what changed in every setting that crosses, and list it. Without a link it's only remembered
local function StampChanges(link)
  local changes = {}
  for _, M in ipairs(Core.GetModulesOnOwnSettings()) do
    for _, crossLine in ipairs(AccountSync.GetCrossLines(M)) do
      LookAtLine(link, M, crossLine, changes)
    end
  end

  if #changes > 0 then
    AccountSync.Settings.ForgetEntries()
  end

  return changes
end

--- Stamp what the player changed since the last look, and tell the other accounts
function AccountSync.NoteChanges()
  if not lastLook then
    return
  end

  local link = GetLink()
  -- Unlinked meanwhile
  if not link then
    return AccountSync.StopWatching()
  end

  local changes = StampChanges(link)
  if #changes == 0 then
    return
  end

  AccountSync.Sharing.Push(link, changes)
end

local isLookPlanned = false -- never two looks, also when the watch ended and started again meanwhile

--- Look for changed settings once a second while they're watched
local function KeepLooking()
  if isLookPlanned then
    return
  end

  isLookPlanned = true
  C_Timer.After(
    LOOK_SECONDS,
    Core.Guard(OWNER, NOTICING, function()
      isLookPlanned = false
      -- Caught here, so an error never ends the watch
      Core.RunSafely(OWNER, NOTICING, AccountSync.NoteChanges)
      Core.RunSafely(OWNER, "taking the settings from your other account", AccountSync.Sharing.SaveWaitingGives)
      if lastLook then
        KeepLooking()
      end
    end)
  )
end

--- Watch the settings from how they are now. Call it once login is through, and when this account gets linked
function AccountSync.Watch()
  local link = GetLink()
  if lastLook or not link then
    return
  end

  -- Only remembered: what an upgrade or the login changed is no change of the player's
  lastLook = {}
  StampChanges(nil)
  if link.isNew and not link.stamps then
    AccountSync.Settings.GiveUpAll(link)
  end

  AccountSync.Sharing.OnStarted()
  KeepLooking()
  -- What changed in the last second has no stamp yet
  Core.RegisterEvent(AccountSync, "PLAYER_LOGOUT", function()
    AccountSync.NoteChanges()
    AccountSync.Sharing.SaveWaitingGives(true)
  end, "noting the settings you changed last")
end

--- End the watch. What changes until the next Watch is nobody's change
function AccountSync.StopWatching()
  lastLook = nil
  AccountSync.Settings.ForgetEntries()
end

--[[
  Run write(), which changes settings that cross without the player asking for it, so they get no stamp. Every such
  write after login has to go through here, or it counts as the player's change and can win on every linked account
]]
---@param write fun()
function AccountSync.RunUnstamped(write)
  -- What the player changed just before this still gets one
  AccountSync.NoteChanges()
  write()
  if lastLook and #StampChanges(nil) > 0 then
    AccountSync.Sharing.PassOn()
  end
end
