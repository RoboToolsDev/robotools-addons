-- RoboToolsCore, back end: the sync between TSM and RoboTools. It works like a file system: TSM's groups are the
-- disk and RoboTools' windows are views of them. An edit made in TSM is saved: the views redraw, nothing is asked.
-- Only RoboTools' own edits wait (Core/Engine/TSM/Moves.lua), until the player clicks Sync (written, backup first, one
-- reload) or Cancel (thrown away). Three jobs, kept in one place:
--
-- 1. Who wins. Which source is the authority for each kind of thing is DATA, not a code path: TSM is the truth
--    today, and RoboTools' own saves may become it later. `Sync.Winner(kind, sides)` reads the table, and every kind
--    says TSM. Nothing asks it yet (an edit made in TSM simply wins); it is here so nothing ever asks "is it TSM?".
-- 2. What TSM changed. A snapshot of each TSM profile's groups (saved, Core.UseSyncStore) is compared with TSM's
--    groups now (`Sync.Diff`), so a group renamed in TSM keeps its identity (the same number, else the same items)
--    and its attributes move with it, and an item put in, moved or taken out in TSM is read too (the group's items
--    changed), so the views redraw. The snapshot is for that only, never for undoing.
-- 3. The one Sync. The Suite offers what Sync and Cancel do and the footer's line (Suite/Sync.lua); the RT Group
--    Picker's footer and RT Bags' bottom row show them through here.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Order = Core.Order

local Sync = {}
Core.Sync = Sync

-- The kinds of thing that have an authority
Sync.KINDS = { "groupNames", "membership", "itemFlags", "prices" }
Sync.TSM_SOURCE, Sync.ROBOTOOLS_SOURCE = "tsm", "robotools"

local getStore -- fn() -> the saved table, or nil
local sources = {} -- name -> { priority, kinds = { [kind] = true } }

-- The Suite offers where the snapshots are saved (called once when the Suite loads; Core.UseMovesStore's pattern)
---@param get fun(): table|nil
function Core.UseSyncStore(get)
  getStore = get
end

-- What is saved, each entry under its profile's name (TSM.ProfileName): { [profile] = its snapshot,
-- ["syncing:<profile>"] = true while one of our own reloads is under way } (and an older build's
-- ["declined:<profile>"], which Sync.Save clears; its ["numbering:<profile>"] went at Suite schema 8), or nil until
-- the Suite's settings load
local function Store()
  return getStore and getStore()
end
Sync.parts = { Store = Store } -- (what Core/Engine/ProfileMatch.lua keeps, to undo a run that broke)
local ProfileName = TSM.ProfileName

-- A source of data (a stream) says what it can be the authority for. kinds = a list of Sync.KINDS (every kind when
-- left out); the higher priority wins a conflict. Registering a name again replaces it.
---@param name string
---@param definition { priority: number, kinds: string[]|nil }
function Sync.RegisterSource(name, definition)
  local kinds = {}
  for _, kind in ipairs(definition.kinds or Sync.KINDS) do kinds[kind] = true end
  sources[name] = { priority = tonumber(definition.priority) or 0, kinds = kinds }
end

Sync.RegisterSource(Sync.TSM_SOURCE, { priority = 100 }) -- (the truth for now)
Sync.RegisterSource(Sync.ROBOTOOLS_SOURCE, { priority = 10 }) -- (RoboTools' own saves, the player's picks)

-- Which of these sources decides a conflict over this kind of thing: the one with the highest priority that can be
-- the authority for it (the first listed when they tie). nil when none of them can.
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

-- ============================================================================
-- The snapshot
-- ============================================================================

-- A number for an item, to add up into a group's item signature and the fingerprint. Not the item's key: the first
-- digits of whatever TSM saved are enough to tell two sets of items apart, and saved signatures depend on it.
local function ItemNumber(itemString)
  return tonumber(tostring(itemString):match("%d+")) or #tostring(itemString)
end

-- Runs fn(itemString, path) for every item TSM has in a group. A RoboTools item move that waits for Sync is written
-- into the same table at once (Core/Engine/TSM/Moves.lua), so an item with one is read as the group TSM last had it in
-- (its `from`): our own edits never read as TSM's. waitingIn = the profile whose waiting moves count (this one when
-- left out). false when TSM's items aren't there.
local function EachItemInTSM(profile, fn, waitingIn)
  local items = TSM.ProfileTable("groupItems", profile)
  if type(items) ~= "table" then return false end
  local waiting = TSM.WaitingMovesIn(waitingIn or ProfileName(profile))
  for itemString, path in pairs(items) do
    local move = waiting[itemString]
    if move then path = move.from end
    if path then fn(itemString, path) end
  end
  for itemString, move in pairs(waiting) do -- (taken out of its group here: gone from TSM's table meanwhile)
    if move.from and items[itemString] == nil then fn(itemString, move.from) end
  end
  return true
end

-- What TSM's groups are now: every group's path (as TSM has it, numbers and all), which have operations of their own,
-- which list no operation at all (`none`: those are Do Not Sell), and each group's own items as a short `signature`
-- (count and sum: the same items give the same one; a rename with no number is matched by it, and a different one
-- says the group's items changed in TSM). nil + why when TSM's data isn't there. A profile renamed in TSM is read with
-- the moves still saved under its old name (waitingIn, Core/Engine/ProfileMatch.lua).
---@param profile string|nil
---@param waitingIn string|nil the profile whose waiting item moves are taken back (this one when left out)
---@return table|nil snapshot { paths, own, none = { [path] = true }, signature = { [path] = string } }
---@return string|nil why
function Sync.Capture(profile, waitingIn)
  local paths, why = TSM.RawGroupPaths(profile)
  if not paths then return nil, why end
  local snapshot = { paths = {}, own = {}, none = {}, signature = {} }
  for _, path in ipairs(paths) do
    snapshot.paths[path] = true
    if TSM.GroupHasOwnOperations(path, profile) == true then snapshot.own[path] = true end
    if TSM.GroupHasOperations(path, profile) == false then snapshot.none[path] = true end
  end
  local counts, sums = {}, {}
  EachItemInTSM(profile, function(itemString, path)
    if snapshot.paths[path] then
      counts[path] = (counts[path] or 0) + 1
      sums[path] = ((sums[path] or 0) + ItemNumber(itemString) % 99991) % 2147483647
    end
  end, waitingIn)
  for path, count in pairs(counts) do snapshot.signature[path] = count .. ":" .. sums[path] end
  return snapshot
end

-- A short fingerprint of TSM's groups, which of them list no operation (Do Not Sell) and which group each item is in,
-- cheap enough to read every second: it changes when the player changes any of those in TSM (the Suite's watcher
-- while an RT window is open, Suite/Sync.lua), and not when an item is moved in a RoboTools window (EachItemInTSM).
-- nil when TSM's data isn't there.
---@param profile string|nil
---@return string|nil
function Sync.Fingerprint(profile)
  local paths = TSM.RawGroupPaths(profile)
  if not paths then return nil end
  local pathHash, count, sum, none = {}, 0, 0, 0
  for index, path in ipairs(paths) do
    pathHash[path] = index + 1
    if TSM.GroupHasOperations(path, profile) == false then none = (none + (index + 1) * 31) % 2147483647 end
  end
  local read = EachItemInTSM(profile, function(itemString, path)
    count = count + 1
    sum = (sum + (ItemNumber(itemString) % 99991) * (pathHash[path] or 1)) % 2147483647
  end)
  if not read then return nil end
  return table.concat(paths, "/") .. "|" .. count .. "|" .. sum .. "|" .. none
end

-- The snapshot saved for a TSM profile, or nil when the sync hasn't seen it yet
---@param profile string|nil
---@return table|nil
function Sync.Snapshot(profile)
  local store = Store()
  return store and store[ProfileName(profile)] or nil
end

-- Saves what TSM's groups are now as the snapshot (every check point does, after it read what changed; and the
-- first time a profile is seen). It replaces whatever an older build kept under the profile's name (one kept a
-- whole copy of TSM's groups there). true, or false + why.
---@param profile string|nil
---@return boolean saved, string|nil why
function Sync.Save(profile)
  local store = Store()
  if not store then return false, "The Suite's settings aren't loaded." end
  local snapshot, why = Sync.Capture(profile)
  if not snapshot then return false, why end
  local key = ProfileName(profile)
  store[key] = snapshot
  store["declined:" .. key] = nil -- (an older build's "Not now": gone with the popup)
  Core.ProfileMatch.BaseIsOld(key)
  return true
end

-- Makes a kept snapshot (Sync.Capture's) this profile's: a Restore wrote the groups it was taken of
---@param profile string
---@param snapshot table
function Sync.PutSnapshot(profile, snapshot)
  local store = Store()
  if not store then return end
  store[profile] = Core.Copy(snapshot)
  Core.ProfileMatch.BaseIsOld(profile)
end

-- The TSM profiles there is a snapshot of
---@return string[]
function Sync.SnapshotProfiles()
  local names = {}
  for key, saved in pairs(Store() or {}) do
    if type(saved) == "table" then names[#names + 1] = key end -- (the marks beside them are true)
  end
  return names
end

-- What is saved here for a TSM profile renamed in TSM (Core/Engine/ProfileMatch.lua) is under its new name now, over
-- anything left there: its snapshot and its syncing mark
---@param from string
---@param to string
function Sync.MoveProfile(from, to)
  local store = Store()
  if not store then return end
  for _, prefix in ipairs({ "", "syncing:", "declined:" }) do
    store[prefix .. to], store[prefix .. from] = store[prefix .. from], nil
  end
end

-- Drops the snapshot and the mark a deleted TSM profile left under a name another one has now
---@param profile string
function Sync.ForgetProfile(profile)
  local store = Store()
  if not store then return end
  for _, prefix in ipairs({ "", "syncing:", "declined:" }) do store[prefix .. profile] = nil end
end

-- A Sync (or RT Setup's Apply or restore, the same write) is reloading: at the next login TSM has what we wrote, so
-- that is the new snapshot and nothing reads as a TSM change. MarkSyncing before the reload, TakeSyncing at login
-- (true once).
local markedNow = {} -- [TSM profile] = true: marked this session, so TSM has yet to load that write

---@param profile string|nil
function Sync.MarkSyncing(profile)
  local store = Store()
  if not store then return end
  local key = ProfileName(profile)
  store["syncing:" .. key], markedNow[key] = true, true
  Core.ProfileMatch.BaseIsOld(key)
end

-- Whether that mark is up (it stays)
---@param profile string
---@return boolean isUp
---@return boolean isDone the write was an earlier session's: TSM has it now, and the profile wasn't in use since
function Sync.IsSyncing(profile)
  local store = Store()
  local isUp = store ~= nil and store["syncing:" .. profile] == true
  return isUp, isUp and not markedNow[profile]
end

---@param profile string|nil
---@return boolean synced
function Sync.TakeSyncing(profile)
  local store = Store()
  local key = "syncing:" .. ProfileName(profile)
  if not (store and store[key]) then return false end
  store[key] = nil
  return true
end

-- Sync asked for the reload under way, so whatever closes on its way (the bags, the reload's exit hook) keeps what
-- waits. This session only: the game reloads at once, or it refused (the bags opening again clear it). Apart from
-- MarkSyncing, which is saved for the next login and set by RT Setup's writes too.
local reloading = false

---@param on boolean
function Sync.SetReloading(on)
  reloading = on == true
end

---@return boolean
function Sync.IsReloading()
  return reloading
end

-- What waits reaches TSM only through a module's exit hook (as the UI reloads or the game closes): that module says
-- so here, with a function that answers whether it is on now, and Sync from chat asks before it reloads (with no
-- writer on, nothing would write it). One at a time; nil = none.
local exitWriter -- fn() -> boolean

---@param isOn (fun(): boolean)|nil
function Sync.SetExitWriter(isOn)
  exitWriter = isOn
end

---@return boolean
function Sync.HasExitWriter()
  return exitWriter ~= nil and exitWriter() == true
end

-- ============================================================================
-- Sync and Cancel: the Suite offers them, the footers show them
-- ============================================================================

local offer = {} -- { sync = fn, cancel = fn, footer = fn() -> { title, lines }|nil }
local footerListeners = Core.Listeners.New("Sync", "showing what waits for Sync")
-- What the footers show: worked out once per redraw, on the first read after it (Sync.FooterState), so every footer
-- shows the same answer from one ask. dirty = a redraw since the last ask; busy = inside Sync, Cancel or a check
-- point, whose own waiting changes only mark it dirty: they redraw once, at the end.
local footer = { dirty = true, state = nil, busy = 0 }

-- The footers look again: the next read works the state out anew
local function Redraw()
  footer.dirty = true
  if footer.busy == 0 then footerListeners.Tell() end
end

-- fn, with the footers redrawn once when it's done, however many waiting changes it made
local function OneRedraw(fn, ...)
  footer.busy = footer.busy + 1
  local ok, why = pcall(fn, ...)
  footer.busy = footer.busy - 1
  Redraw()
  if not ok then error(why, 0) end
end

-- Every waiting change; every Cancel once its groups' jobs are back (the cancel listeners run after the waiting
-- change, and the file system's, which puts the jobs back, signed up before this one); and every change the file
-- system tells, which comes after a renamed or moved group's job went with it (the waiting change is told before, while
-- the job still sits under the old path and the group would read as missing)
TSM.OnWaitingChanged(Redraw)
TSM.OnWaitingCancelled(Redraw)
Core.FileSystem.OnChanged(Redraw)

-- The modules offer a check point (the bags opening, login...) and the Suite answers it. Sync.Check(reason) runs
-- every listener, each guarded, then the footers redraw once (whatever the listeners did: a check that found TSM not
-- loaded yet still clears a state worked out before it).
local checkListeners = Core.Listeners.New("Sync", "checking whether TSM and RoboTools agree")
---@param fn fun(reason: string)
function Sync.OnCheck(fn)
  checkListeners.Add(fn)
end

---@param reason string
function Sync.Check(reason)
  OneRedraw(checkListeners.Tell, reason)
end

-- The Suite says what Sync and Cancel do and what the footer says (Suite/Sync.lua, once)
---@param definition { sync: fun(), cancel: fun(), footer: fun(): table|nil }
function Sync.Offer(definition)
  offer = definition or {}
  Redraw()
end

-- Writes RoboTools' waiting edits (and a shape repair) to TSM, backup first, and reloads: the footer's Sync. The
-- reload is asked for first, inside the click (the Suite's UI.Reload(nil, prepare)); the footers redraw after it.
function Sync.Sync()
  if offer.sync then OneRedraw(Core.SafeCall, "Sync", "syncing TSM and RoboTools", offer.sync) end
end

-- Throws RoboTools' waiting edits away; TSM is untouched, no reload: the footer's Cancel
function Sync.Cancel()
  if offer.cancel then OneRedraw(Core.SafeCall, "Sync", "cancelling RoboTools' waiting changes", offer.cancel) end
end

-- Whether a RoboTools edit waits (the footer's Cancel shows only then)
---@return boolean
function Sync.HasWaiting()
  return TSM.WaitingCount() > 0
end

-- What the footer says, asked of the Suite now: { title, lines, canCancel }, or nil while nothing waits and nothing
-- needs repairing. While something waits and the Suite can't say, the plain count stands in.
local function AskFooter()
  local said = offer.footer and Core.SafeCall("Sync", "saying what Sync writes", offer.footer)
  local waiting = TSM.WaitingCount()
  if type(said) ~= "table" then
    if waiting == 0 then return nil end
    said = { title = ("%d TSM group %s waiting"):format(waiting, waiting == 1 and "change" or "changes"), lines = {} }
  end
  return { title = tostring(said.title or ""), lines = type(said.lines) == "table" and said.lines or {},
    canCancel = waiting > 0 }
end

-- What the footers show (the RT Group Picker's foot, or RT Bags' bottom row while the Picker is shut): the state
-- the last redraw worked out, worked out now if it hasn't been. { title, lines = { "2 group changes", ... },
-- canCancel }, or nil = in sync, no footer.
---@return table|nil
function Sync.FooterState()
  if footer.dirty then
    footer.state, footer.dirty = AskFooter(), false
  end
  return footer.state
end

-- The footer's text asked fresh, title and lines joined by line breaks (`/rts sync` after its own check point reads
-- the kept state instead; this is for the tests and the dev copy's session log), or nil when in sync
---@return string|nil
function Sync.FooterLine()
  local state = AskFooter()
  if not state then return nil end
  local text = { state.title }
  for _, line in ipairs(state.lines) do text[#text + 1] = line end
  return table.concat(text, "\n")
end

-- Runs fn whenever the footers redraw: a RoboTools edit made or cancelled, a check point, Sync or Cancel. fn reads
-- Sync.FooterState().
---@param fn fun()
function Sync.OnFooterChanged(fn)
  footerListeners.Add(fn)
end

-- The footers look again (a check point read TSM: a shape repair may be due, or done)
function Sync.FooterChanged()
  Redraw()
end

-- ============================================================================
-- What TSM changed
-- ============================================================================

local SEPARATOR = TSM.GROUP_SEPARATOR
local PARENT_AND_LAST = "^(.*)" .. SEPARATOR .. "([^" .. SEPARATOR .. "]*)$"

-- A path's parent and its last level, split
local function Split(path)
  local parent, last = path:match(PARENT_AND_LAST)
  if parent then return parent, last end
  return "", path
end

-- A path without its numbers (a rename that only changes a number is the same plain path)
local function PlainOf(path)
  return Order.PlainPath(path):lower()
end

-- The path a group of today had in the snapshot `old` (its old one when TSM renamed it or a group above it; renamed =
-- the { from, to } pairs Sync.Diff matched), or nil for a group that wasn't there before
local function PathBefore(old, renamed, path)
  if old.paths[path] then return path end
  for _, rename in ipairs(renamed) do
    local back = TSM.MovePath(path, rename.to, rename.from)
    if back and back ~= path and old.paths[back] then return back end
  end
end

-- The groups whose own operations came or went since the snapshot `old`, or that went from listing some operation
-- to none or back (a snapshot an older build saved doesn't say: not compared), sorted: only groups that were there
-- before
local function OperationChanges(old, now, renamed)
  local oldOwn = type(old.own) == "table" and old.own or {}
  local oldNone = type(old.none) == "table" and old.none or nil
  local operated = {}
  for path in pairs(now.paths) do
    local was = PathBefore(old, renamed, path)
    if was and ((now.own[path] == true) ~= (oldOwn[was] == true)
        or (oldNone ~= nil and (now.none[path] == true) ~= (oldNone[was] == true))) then
      operated[#operated + 1] = path
    end
  end
  table.sort(operated)
  return operated
end

-- The groups whose own items changed in TSM since the snapshot `old` (one came, left or was swapped: its signature
-- differs), sorted: only groups that were there before. An item moved between two groups lists both. {} for a
-- snapshot an older build saved without signatures.
local function ItemChanges(old, now, renamed)
  local changed = {}
  if type(old.signature) ~= "table" then return changed end
  for path in pairs(now.paths) do
    local was = PathBefore(old, renamed, path)
    if was and old.signature[was] ~= now.signature[path] then changed[#changed + 1] = path end
  end
  table.sort(changed)
  return changed
end

-- The changes made in TSM since the last snapshot, as { side = "tsm", what, from, to, gained }: what "added",
-- "deleted", "renumbered" (the number changed, the name didn't), "renamed" (the same group by its number, else by its
-- items; the groups in it come along and aren't listed), "operations" (own operations came or went, or the group
-- went from some operation to none or back: it flips Do Not Sell; gained = own ones came), "items" (the group
-- `from`, under its name now, has other items of its own than it had:
-- nothing to carry, the views redraw). {} when the profile has no snapshot yet (the caller saves one).
---@param profile string|nil
---@return table[] changes
---@return string|nil why
function Sync.Diff(profile)
  local old = Sync.Snapshot(profile)
  local now, why = Sync.Capture(profile)
  if not now then return {}, why end
  if not old or type(old.paths) ~= "table" then return {} end
  local oldSignatures = type(old.signature) == "table" and old.signature or {}
  local removed, added = {}, {}
  for path in pairs(old.paths) do if not now.paths[path] then removed[#removed + 1] = path end end
  for path in pairs(now.paths) do if not old.paths[path] then added[#added + 1] = path end end
  -- (parents first, so a renamed group's own groups are matched through it)
  table.sort(removed, TSM.ByDepth)
  table.sort(added)
  local changes, taken, renamed = {}, {}, {}
  local function Through(path)
    for _, rename in ipairs(renamed) do
      local moved = TSM.MovePath(path, rename.from, rename.to)
      if moved and moved ~= path then return moved end
    end
    return path
  end
  -- The first added group nothing has matched yet that passes `test`
  local function Match(test)
    for _, to in ipairs(added) do
      if not taken[to] and test(to) then return to end
    end
  end
  for _, from in ipairs(removed) do
    local carried = Through(from)
    if carried ~= from and now.paths[carried] and not taken[carried] then
      taken[carried] = true -- (inside a group renamed or moved in TSM: it came along)
    else
      local parent, last = Split(from)
      local number = Order.NumberOf(last)
      local what = "renumbered"
      local to = Match(function(candidate) return PlainOf(candidate) == PlainOf(from) end)
      if not to and number then
        what = "renamed"
        to = Match(function(candidate)
          local candidateParent, candidateLast = Split(candidate)
          return Through(parent) == candidateParent and Order.NumberOf(candidateLast) == number
        end)
      end
      if not to and oldSignatures[from] then
        what = "renamed"
        to = Match(function(candidate) return now.signature[candidate] == oldSignatures[from] end)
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
    if not taken[to] then changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "added", to = to } end
  end
  for _, path in ipairs(OperationChanges(old, now, renamed)) do
    changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "operations", from = path, gained = now.own[path] == true }
  end
  for _, path in ipairs(ItemChanges(old, now, renamed)) do
    changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "items", from = path }
  end
  return changes
end
