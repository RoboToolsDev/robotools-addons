--[[
  Keeps RoboTools and TSM in step. TSM's groups are the truth and RoboTools' windows show them. An edit made in TSM just
  counts: a snapshot of the groups is compared with TSM's now (Sync.Diff), so a renamed group keeps its job and
  settings. Only RoboTools' own edits wait, for the player's Sync (written with a backup, one reload) or Cancel.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Order = Core.Order

local Sync = {}
Core.Sync = Sync

-- The kinds of thing two sources can disagree on
Sync.KINDS = { "groupNames", "membership", "itemFlags", "prices" }
Sync.TSM_SOURCE, Sync.ROBOTOOLS_SOURCE = "tsm", "robotools"

local getStore -- fn() -> the saved table, or nil
local sources = {} -- name -> { priority, kinds = { [kind] = true } }

--- Set where the snapshots are saved
---@param get fun(): table|nil
function Core.UseSyncStore(get)
  getStore = get
end

--[[
  Get what is saved, or nil until the Suite's settings load:
  [TSM profile] = its snapshot (Sync.Capture)
  ["syncing:" .. profile] = true while one of our own reloads is under way
  ["declined:" .. profile] = an older build's, cleared by Sync.Save
]]
local function Store()
  return getStore and getStore()
end

Sync.parts = { Store = Store } -- for ProfileData.Keep, which can put the whole table back after a run that broke
local ProfileName = TSM.ProfileName

--- Sign up a source and the kinds it can decide, left out = all of them. The higher priority wins
---@param name string
---@param definition { priority: number, kinds: string[]|nil }
function Sync.RegisterSource(name, definition)
  local kinds = {}
  for _, kind in ipairs(definition.kinds or Sync.KINDS) do
    kinds[kind] = true
  end
  sources[name] = { priority = tonumber(definition.priority) or 0, kinds = kinds }
end

Sync.RegisterSource(Sync.TSM_SOURCE, { priority = 100 }) -- TSM is the truth for now
Sync.RegisterSource(Sync.ROBOTOOLS_SOURCE, { priority = 10 }) -- RoboTools' own saves

--- Get which of these sources decides this kind of thing: the highest priority, the first when they tie
---@param kind string one of Sync.KINDS
---@param sides string[] the sources that changed it
---@return string|nil winner
function Sync.Winner(kind, sides)
  local winner, best
  for _, name in ipairs(sides) do
    local source = sources[name]
    if source and source.kinds[kind] and (best == nil or source.priority > best) then
      winner, best = name, source.priority
    end
  end

  return winner
end

--- The snapshot

--- Get a number for an item, to add up into a signature. Saved signatures depend on it, so it can never change
local function ItemNumber(itemString)
  return tonumber(tostring(itemString):match("%d+")) or #tostring(itemString)
end

--[[
  Run fn(itemString, path) for every item in a group in TSM. A move that waits for Sync is already in TSM's table, so an
  item with one counts in the group it came from, or our own edits would read as TSM's. waitingIn = the profile whose
  waiting moves count, when it isn't this one
]]
local function EachItemInTSM(profile, fn, waitingIn)
  local items = TSM.ProfileTable("groupItems", profile)
  if type(items) ~= "table" then
    return false
  end

  local waiting = TSM.WaitingMovesIn(waitingIn or ProfileName(profile))
  for itemString, path in pairs(items) do
    local move = waiting[itemString]
    if move then
      path = move.from
    end

    if path then
      fn(itemString, path)
    end
  end

  -- One that was taken out of its group here isn't in TSM's table anymore
  for itemString, move in pairs(waiting) do
    if move.from and items[itemString] == nil then
      fn(itemString, move.from)
    end
  end

  return true
end

--[[
  Read what TSM's groups are now, or nil and why
  paths: { [path] = true }, as TSM has them, numbers and all
  own: the groups with operations of their own. none: the ones that list no operation at all, which means Do Not Sell
  signature: each group's own items as "count:sum", the same for the same items
  waitingIn = the profile whose waiting moves count: a profile renamed in TSM still has them under its old name
]]
---@param profile string|nil
---@param waitingIn string|nil the profile whose waiting item moves are taken back (this one when left out)
---@return table|nil snapshot { paths, own, none = { [path] = true }, signature = { [path] = string } }
---@return string|nil why
function Sync.Capture(profile, waitingIn)
  local paths, why = TSM.RawGroupPaths(profile)
  if not paths then
    return nil, why
  end

  local snapshot = { paths = {}, own = {}, none = {}, signature = {} }
  for _, path in ipairs(paths) do
    snapshot.paths[path] = true
    if TSM.GroupHasOwnOperations(path, profile) == true then
      snapshot.own[path] = true
    end

    if TSM.GroupHasOperations(path, profile) == false then
      snapshot.none[path] = true
    end
  end

  local counts, sums = {}, {}
  EachItemInTSM(profile, function(itemString, path)
    if snapshot.paths[path] then
      counts[path] = (counts[path] or 0) + 1
      sums[path] = ((sums[path] or 0) + ItemNumber(itemString) % 99991) % 2147483647
    end
  end, waitingIn)

  for path, count in pairs(counts) do
    snapshot.signature[path] = count .. ":" .. sums[path]
  end

  return snapshot
end

--[[
  Get a short text that changes with TSM's groups, which of them are Do Not Sell, and which group an item is in. Not
  with other operation changes, nor with our own waiting moves. The watcher asks every second, so keep it cheap
]]
---@param profile string|nil
---@return string|nil
function Sync.Fingerprint(profile)
  local paths = TSM.RawGroupPaths(profile)
  if not paths then
    return nil
  end

  local pathHash, count, sum, none = {}, 0, 0, 0
  for index, path in ipairs(paths) do
    pathHash[path] = index + 1
    if TSM.GroupHasOperations(path, profile) == false then
      none = (none + (index + 1) * 31) % 2147483647
    end
  end

  local read = EachItemInTSM(profile, function(itemString, path)
    count = count + 1
    sum = (sum + (ItemNumber(itemString) % 99991) * (pathHash[path] or 1)) % 2147483647
  end)

  if not read then
    return nil
  end

  return table.concat(paths, "/") .. "|" .. count .. "|" .. sum .. "|" .. none
end

--- Get the snapshot saved for a TSM profile
---@param profile string|nil
---@return table|nil
function Sync.Snapshot(profile)
  local store = Store()
  return store and store[ProfileName(profile)] or nil
end

--- Save what TSM's groups are now as the snapshot. Call Sync.Diff before: this throws the old one away
---@param profile string|nil
---@return boolean saved, string|nil why
function Sync.Save(profile)
  local store = Store()
  if not store then
    return false, "The Suite's settings aren't loaded."
  end

  local snapshot, why = Sync.Capture(profile)
  if not snapshot then
    return false, why
  end

  local key = ProfileName(profile)
  store[key] = snapshot
  store["declined:" .. key] = nil -- an older build's
  Core.ProfileMatch.BaseIsOld(key)
  return true
end

--- Save a kept snapshot as this profile's, after a restore wrote the groups it was taken of
---@param profile string
---@param snapshot table
function Sync.PutSnapshot(profile, snapshot)
  local store = Store()
  if not store then
    return
  end

  store[profile] = Core.Copy(snapshot)
  Core.ProfileMatch.BaseIsOld(profile)
end

--- List the TSM profiles there is a snapshot of
---@return string[]
function Sync.SnapshotProfiles()
  local names = {}
  for key, saved in pairs(Store() or {}) do
    -- The marks beside the snapshots are just true
    if type(saved) == "table" then
      names[#names + 1] = key
    end
  end

  return names
end

--- Move what is saved for a TSM profile to its new name, after the player renamed it in TSM
---@param from string
---@param to string
function Sync.MoveProfile(from, to)
  local store = Store()
  if not store then
    return
  end

  for _, prefix in ipairs({ "", "syncing:", "declined:" }) do
    store[prefix .. to], store[prefix .. from] = store[prefix .. from], nil
  end
end

--- Forget what a deleted TSM profile left under a name another one has now
---@param profile string
function Sync.ForgetProfile(profile)
  local store = Store()
  if not store then
    return
  end

  for _, prefix in ipairs({ "", "syncing:", "declined:" }) do
    store[prefix .. profile] = nil
  end
end

-- A write of ours is reloading: TSM has it at the next login, and nothing of it counts as a change made in TSM
local markedNow = {} -- [TSM profile] = true: marked this session, so TSM hasn't loaded that write yet

--- Mark a profile right before a reload that writes to TSM: Sync, or RT Setup's Apply or restore
---@param profile string|nil
function Sync.MarkSyncing(profile)
  local store = Store()
  if not store then
    return
  end

  local key = ProfileName(profile)
  store["syncing:" .. key], markedNow[key] = true, true
  Core.ProfileMatch.BaseIsOld(key)
end

--- Check whether that mark is up, without taking it
---@param profile string
---@return boolean isUp
---@return boolean isDone the write was an earlier session's: TSM has it now, and the profile wasn't in use since
function Sync.IsSyncing(profile)
  local store = Store()
  local isUp = store ~= nil and store["syncing:" .. profile] == true
  return isUp, isUp and not markedNow[profile]
end

--- Take the mark at login: true once
---@param profile string|nil
---@return boolean synced
function Sync.TakeSyncing(profile)
  local store = Store()
  local key = "syncing:" .. ProfileName(profile)
  if not (store and store[key]) then
    return false
  end

  store[key] = nil
  return true
end

-- Sync asked for this reload, so what closes on the way (the bags, the exit hook) keeps what waits. Never saved
local reloading = false

---@param on boolean
function Sync.SetReloading(on)
  reloading = on == true
end

---@return boolean
function Sync.IsReloading()
  return reloading
end

-- What waits reaches TSM only through a module's exit hook, so Sync from chat asks whether one is on before it reloads
local exitWriter -- fn() -> boolean

--- Set the module that writes on exit, one at a time. nil = none
---@param isOn (fun(): boolean)|nil
function Sync.SetExitWriter(isOn)
  exitWriter = isOn
end

---@return boolean
function Sync.HasExitWriter()
  return exitWriter ~= nil and exitWriter() == true
end

--- Sync and Cancel: the Suite offers them, the footers show them

local offer = {} -- { sync = fn, cancel = fn, footer = fn() -> { title, lines } or nil }
local footerListeners = Core.Listeners.New("Sync", "showing what waits for Sync")
-- What every footer shows. dirty = work it out at the next read. busy = inside Sync, Cancel or a check: redraw after it
local footer = { dirty = true, state = nil, busy = 0 }

--- Have every footer look again
local function Redraw()
  footer.dirty = true
  if footer.busy == 0 then
    footerListeners.Tell()
  end
end

--- Run fn and redraw the footers once when it's done, however many waiting changes it made
local function OneRedraw(fn, ...)
  footer.busy = footer.busy + 1
  local ok, why = pcall(fn, ...)
  footer.busy = footer.busy - 1
  Redraw()
  if not ok then
    error(why, 0)
  end
end

--[[
  The file system tells after a renamed group's job went with it: before that the group would still read as missing. It
  also signed up for a Cancel before this file did (it loads first), so the jobs are back when this redraws
]]
TSM.OnWaitingChanged(Redraw)
TSM.OnWaitingCancelled(Redraw)
Core.FileSystem.OnChanged(Redraw)

-- A check point: the bags opened, a login
local checkListeners = Core.Listeners.New("Sync", "checking whether TSM and RoboTools agree")

--- Run fn(reason) at every check point
---@param fn fun(reason: string)
function Sync.OnCheck(fn)
  checkListeners.Add(fn)
end

--- Run every check. The footers redraw after it, whatever the checks did
---@param reason string
function Sync.Check(reason)
  OneRedraw(checkListeners.Tell, reason)
end

--- Set what Sync and Cancel do and what the footer says. The Suite calls it once
---@param definition { sync: fun(), cancel: fun(), footer: fun(): table|nil }
function Sync.Offer(definition)
  offer = definition or {}
  Redraw()
end

--- Write what waits to TSM, backup first, and reload. Call it first thing in a click or a chat command (UI.Reload)
function Sync.Sync()
  if offer.sync then
    OneRedraw(Core.SafeCall, "Sync", "syncing TSM and RoboTools", offer.sync)
  end
end

--- Throw our waiting edits away. TSM isn't touched, nothing reloads, and a repair of our groups still waits
function Sync.Cancel()
  if offer.cancel then
    OneRedraw(Core.SafeCall, "Sync", "cancelling RoboTools' waiting changes", offer.cancel)
  end
end

--- Check whether a RoboTools edit waits
---@return boolean
function Sync.HasWaiting()
  return TSM.WaitingCount() > 0
end

--- Ask the Suite what the footer says, or count what waits when it can't say. nil = nothing waits and nothing to repair
local function AskFooter()
  local said = offer.footer and Core.SafeCall("Sync", "saying what Sync writes", offer.footer)
  local waiting = TSM.WaitingCount()
  if type(said) ~= "table" then
    if waiting == 0 then
      return nil
    end

    said = { title = ("%d TSM group %s waiting"):format(waiting, waiting == 1 and "change" or "changes"), lines = {} }
  end

  return {
    title = tostring(said.title or ""),
    lines = type(said.lines) == "table" and said.lines or {},
    canCancel = waiting > 0,
  }
end

--- Get what the footers show: { title, lines = { "2 group changes" }, canCancel }, or nil = in sync, no footer
---@return table|nil
function Sync.FooterState()
  if footer.dirty then
    footer.state, footer.dirty = AskFooter(), false
  end
  return footer.state
end

--- Get the footer's text asked fresh, for the tests and the dev copy's session log
---@return string|nil
function Sync.FooterLine()
  local state = AskFooter()
  if not state then
    return nil
  end

  local text = { state.title }
  for _, line in ipairs(state.lines) do text[#text + 1] = line end
  return table.concat(text, "\n")
end

--- Run fn() whenever the footers redraw. It reads Sync.FooterState
---@param fn fun()
function Sync.OnFooterChanged(fn)
  footerListeners.Add(fn)
end

--- Tell the footers to look again, after a check read TSM
function Sync.FooterChanged()
  Redraw()
end

--- What TSM changed

local SEPARATOR = TSM.GROUP_SEPARATOR
local PARENT_AND_LAST = "^(.*)" .. SEPARATOR .. "([^" .. SEPARATOR .. "]*)$"

--- Split a path into its parent and its last level
local function Split(path)
  local parent, last = path:match(PARENT_AND_LAST)
  if parent then
    return parent, last
  end
  return "", path
end

--- Get a path without its numbers, so a new number alone is still the same path
local function PlainOf(path)
  return Order.PlainPath(path):lower()
end

--- Get the path a group had in the old snapshot, or nil when it wasn't there. renamed = the { from, to } matched so far
local function PathBefore(old, renamed, path)
  if old.paths[path] then
    return path
  end

  for _, rename in ipairs(renamed) do
    local back = TSM.MovePath(path, rename.to, rename.from)
    if back and back ~= path and old.paths[back] then
      return back
    end
  end
end

--- List the groups whose own operations came or went, or that went from some operation to none or back
local function OperationChanges(old, now, renamed)
  local oldOwn = type(old.own) == "table" and old.own or {}
  local oldNone = type(old.none) == "table" and old.none or nil -- nil = an older build's snapshot: not compared
  local operated = {}
  for path in pairs(now.paths) do
    local was = PathBefore(old, renamed, path)
    if
      was
      and (
        (now.own[path] == true) ~= (oldOwn[was] == true)
        or (oldNone ~= nil and (now.none[path] == true) ~= (oldNone[was] == true))
      )
    then
      operated[#operated + 1] = path
    end
  end

  table.sort(operated)
  return operated
end

--- List the groups whose own items changed, or none when an older build saved the snapshot without signatures
local function ItemChanges(old, now, renamed)
  local changed = {}
  if type(old.signature) ~= "table" then
    return changed
  end

  for path in pairs(now.paths) do
    local was = PathBefore(old, renamed, path)
    if was and old.signature[was] ~= now.signature[path] then
      changed[#changed + 1] = path
    end
  end

  table.sort(changed)
  return changed
end

--[[
  List what changed in TSM since the last snapshot, as { side = "tsm", what, from, to, gained }
  "added", "deleted"
  "renumbered": only the number changed
  "renamed": the same group by its number, else by its items. The groups in it come along and aren't listed
  "operations": own operations came (gained = true) or went, or it went from some operation to none or back, which turns
    Do Not Sell on or off
  "items": the group `from`, by its name now, has other items. Nothing to carry, the windows just redraw
]]
---@param profile string|nil
---@return table[] changes
---@return string|nil why
function Sync.Diff(profile)
  local old = Sync.Snapshot(profile)
  local now, why = Sync.Capture(profile)
  if not now then
    return {}, why
  end

  -- No snapshot yet, or one that can't be read
  if not old or type(old.paths) ~= "table" then
    return {}
  end

  local oldSignatures = type(old.signature) == "table" and old.signature or {}
  local removed, added = {}, {}
  for path in pairs(old.paths) do
    if not now.paths[path] then
      removed[#removed + 1] = path
    end
  end

  for path in pairs(now.paths) do
    if not old.paths[path] then
      added[#added + 1] = path
    end
  end

  -- Parents first, so a renamed group's own groups are matched through it
  table.sort(removed, TSM.ByDepth)
  table.sort(added)
  local changes, taken, renamed = {}, {}, {}
  local function Through(path)
    for _, rename in ipairs(renamed) do
      local moved = TSM.MovePath(path, rename.from, rename.to)
      if moved and moved ~= path then
        return moved
      end
    end

    return path
  end

  --- Get the first new group that nothing matched yet and that passes the test
  local function Match(test)
    for _, to in ipairs(added) do
      if not taken[to] and test(to) then
        return to
      end
    end
  end

  for _, from in ipairs(removed) do
    local carried = Through(from)
    if carried ~= from and now.paths[carried] and not taken[carried] then
      -- Inside a group that was renamed or moved in TSM: it came along
      taken[carried] = true
    else
      local parent, last = Split(from)
      local number = Order.NumberOf(last)
      local what = "renumbered"
      local to = Match(function(candidate)
        return PlainOf(candidate) == PlainOf(from)
      end)

      if not to and number then
        what = "renamed"
        to = Match(function(candidate)
          local candidateParent, candidateLast = Split(candidate)
          return Through(parent) == candidateParent and Order.NumberOf(candidateLast) == number
        end)
      end

      if not to and oldSignatures[from] then
        what = "renamed"
        to = Match(function(candidate)
          return now.signature[candidate] == oldSignatures[from]
        end)
      end

      if to then
        taken[to] = true
        renamed[#renamed + 1] = { from = from, to = to }
        changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = what, from = from, to = to }
      else
        changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "deleted", from = from }
      end
    end
  end

  for _, to in ipairs(added) do
    if not taken[to] then
      changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "added", to = to }
    end
  end

  for _, path in ipairs(OperationChanges(old, now, renamed)) do
    changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "operations", from = path, gained = now.own[path] == true }
  end

  for _, path in ipairs(ItemChanges(old, now, renamed)) do
    changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "items", from = path }
  end

  return changes
end
