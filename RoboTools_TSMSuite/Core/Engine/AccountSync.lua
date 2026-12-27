-- RoboToolsCore, back end: Account Sync, a player's linked WoW accounts agreeing on what happens to an item. This file
-- knows which settings cross between them, and notices when the player changes one: it stamps the change with the
-- server's time and this account, so the newest change can win on every account.
--
-- Which settings cross: a module names them in its spec (Core:NewModule). A key it doesn't name stays on its own
-- account, so a new key never crosses by accident. What crosses decides where an item goes (mail lines, Equipment
-- marks, levers), and RT Tooltip's own settings; the rest of how RoboTools looks and feels stays: other characters,
-- other bags, another size of game window.
--   crosses = { "assign.*", "global.levers.*", { "profiles.*.targets", counts = fn } }
-- A line is a path from the module's saved table down (db.saved). A * (one at most) makes every key there a setting of
-- its own. What sits at the end of the path is one setting, whole: a list whose order matters is never mixed from two
-- accounts' edits. counts(value) gives the part of it that counts, or nil for none of it (RT Mail's empty last line
-- comes and goes by itself).
--
-- How a change is noticed: modules write their settings as they always did, and once a second the settings are compared
-- with a copy from the last look. Only while this account is linked: with no link there is no copy, no look and
-- nothing saved. The copy is made after login, so what an upgrade or a login changed is never stamped; a write
-- RoboTools makes by itself later goes through AccountSync.ByItself. Turning a setting off, a Reset and deleting a
-- profile are the player's own changes and are stamped.
--
-- Saved where the Suite says (UseStore), only once linked: { id = this account's ID in the link,
--   stamps = { [module name] = { [line of crosses] = { [the key its * stands for, "" with no *] =
--     { at = the server's time, account = an account's ID } } } } }. A stamp on a setting that isn't there = deleted.

local _, ns = ...
local Core = ns.Core

local AccountSync = {}
Core.AccountSync = AccountSync

local LOOK_SECONDS = 1 -- between two looks for a changed setting
local OWNER = "Account Sync" -- (what an error here is logged under)
local ANY_KEY, NO_KEY = "*", "" -- a path's "every key here"; the key of a setting whose path has none

local getStore -- fn() -> the saved table above, or nil while this account isn't linked

-- The Suite says where the link and its stamps are saved (called once, as it loads)
---@param get fun(): table|nil
function AccountSync.UseStore(get)
  getStore = get
end

-- The saved link, or nil while this account isn't linked to another
local function Link()
  local saved = getStore and getStore()
  return type(saved) == "table" and saved.id ~= nil and saved or nil
end

---@return boolean
function AccountSync.IsLinked()
  return Link() ~= nil
end

-- ============================================================================
-- The settings that cross
-- ============================================================================

local settingsOf = {} -- module -> its crosses lines, read once: { { path, parts = { path's parts }, counts }, ... }

local function SettingsOf(M)
  if settingsOf[M] then return settingsOf[M] end
  local settings = {}
  for index, line in ipairs(M.spec.crosses or {}) do
    local path, counts = line, nil
    if type(line) == "table" then path, counts = line[1], line.counts end
    local parts = {}
    for part in path:gmatch("[^.]+") do parts[#parts + 1] = part end
    settings[index] = { path = path, parts = parts, counts = counts }
  end
  settingsOf[M] = settings
  return settings
end

-- What one line of crosses holds now: { [the key its * stands for, or NO_KEY] = value }, the module's own tables
local function ValuesOf(M, setting)
  local values = {}
  local function Walk(saved, depth, key)
    local part = setting.parts[depth]
    if saved == nil then return end
    if part == nil then
      if setting.counts then saved = setting.counts(saved) end
      values[key] = saved
    elseif type(saved) ~= "table" then
      return
    elseif part == ANY_KEY then
      for name, value in pairs(saved) do
        if type(name) == "string" then Walk(value, depth + 1, name) end
      end
    else
      Walk(saved[part], depth + 1, key)
    end
  end
  Walk(M.db.saved, 1, NO_KEY)
  return values
end

-- ============================================================================
-- Noticing a change
-- ============================================================================

-- The settings as they were at the last look: [module name][line of crosses] = what ValuesOf gave, copied.
-- nil = not watching.
local lastLook
local skipped = {} -- [setting] = true: comparing it failed, so it isn't watched again this session

-- target[key], made when it isn't there yet
local function Under(target, key)
  if type(target[key]) ~= "table" then target[key] = {} end
  return target[key]
end

-- Marks a setting as changed now, by this account. Always later than the stamp it had, so two changes in one second
-- keep their order, and so does a change made here right after a newer one came in.
local function Stamp(link, M, setting, key)
  local stamps = Under(Under(Under(link, "stamps"), M.name), setting.path)
  local before = type(stamps[key]) == "table" and tonumber(stamps[key].at) or 0
  stamps[key] = { at = math.max(GetServerTime(), before + 1), account = link.id }
end

-- Compares one line of crosses with the last look and remembers it as it is now. Returns true: it got through.
local function LookAt(link, M, setting)
  local before, now = Under(Under(lastLook, M.name), setting.path), ValuesOf(M, setting)
  local function Changed(key, value)
    before[key] = type(value) == "table" and Core.Copy(value) or value
    if link then Stamp(link, M, setting, key) end
  end
  for key, value in pairs(now) do
    if not Core.Same(value, before[key]) then Changed(key, value) end
  end
  for key in pairs(before) do
    if now[key] == nil then Changed(key, nil) end
  end
  return true
end

-- Looks at every setting that crosses. link = stamp what changed; nil = only remember it. One that fails (a damaged
-- saved file) is logged once and left alone from then on: the others are still watched, and it never gets a stamp the
-- player didn't make.
local function Look(link)
  for _, M in ipairs(Core.ModulesOnOwnSettings()) do
    for _, setting in ipairs(SettingsOf(M)) do
      if not skipped[setting]
        and not Core.SafeCall(OWNER, "noticing the settings you changed", LookAt, link, M, setting) then
        skipped[setting] = true
      end
    end
  end
end

-- Stamps what the player changed since the last look. The watch asks once a second, and as the game logs out or
-- reloads (a change in the last second would go unstamped).
function AccountSync.NoteChanges()
  if not lastLook then return end
  local link = Link()
  if link then Look(link) else lastLook = nil end -- (unlinked meanwhile: the watch ends)
end

local lookWaits = false -- a look is on its way (never two, also when the watch ended and started again meanwhile)

local function KeepLooking()
  if lookWaits then return end
  lookWaits = true
  C_Timer.After(LOOK_SECONDS, Core.Guard(OWNER, "noticing the settings you changed", function()
    lookWaits = false
    AccountSync.NoteChanges()
    if lastLook then KeepLooking() end
  end))
end

-- Starts watching the settings, from how they are now, while this account is linked (the Suite calls it once login is
-- through). Does nothing when it isn't linked, or watches already.
function AccountSync.Watch()
  if lastLook or not Link() then return end
  lastLook = {}
  Look(nil)
  KeepLooking()
  Core.RegisterEvent(AccountSync, "PLAYER_LOGOUT", AccountSync.NoteChanges, "noting the settings you changed last")
end

-- Runs write(), which changes settings that cross without the player asking for it: what it changes gets no stamp.
-- What the player changed just before it still does.
---@param write fun()
function AccountSync.ByItself(write)
  AccountSync.NoteChanges()
  write()
  if lastLook then Look(nil) end
end
