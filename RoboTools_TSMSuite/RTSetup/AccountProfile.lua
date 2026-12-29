-- RT Setup: the account's one TSM profile, and what names a TSM profile here through a rename in TSM, split off
-- Saves.lua by job (RTSetup.lua is the module; this is part of it).

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local TSM = Core.TSM

-- ============================================================================
-- One TSM profile for the whole account. TSM keeps groups and operations per profile and lets each
-- character pick its own, so a character on another profile sees other groups (an RT Group Picker move on a main
-- didn't show on a bank alt). Price sources aren't affected: AuctionDB follows the realm you're on.
-- ============================================================================

-- Every TSM profile's name, for the page's dropdown
M.TSMProfiles = TSM.Profiles

--- The TSM profile every character on the account uses, or nil when each keeps its own
function M.AccountProfile()
  local name = M.db.global.accountProfile
  return type(name) == "string" and name ~= "" and name or nil
end

--- Which pick of the account profile this is (see global.profilePick)
local function ProfilePick()
  return tonumber(M.db.global.profilePick) or 1
end

--- character key -> the pick it was last put on the account profile for
local function PicksApplied()
  local global = M.db.global
  if type(global.pickApplied) ~= "table" then
    global.pickApplied = {}
  end
  return global.pickApplied
end

-- Sets it (nil or "" = each character keeps its own, remembered as picked so login never fills it in). A
-- profile is a new pick: every character moves to it once, the next time it logs in.
function M.SetAccountProfile(name)
  local profile = type(name) == "string" and name ~= "" and name or false
  M.db.global.accountProfile = profile
  if profile then
    M.db.global.profilePick = ProfilePick() + 1
  end
end

-- The TSM profile was renamed in TSM: the account's profile, the record of what was applied and the backups made on it
-- name it by its new name.
-- Not a new pick, so no character is moved again. One that may be the player's copy (isUnsure) isn't ours to write.
---@param from string
---@param to string
---@param isUnsure boolean|nil
function M.FollowRename(from, to, isUnsure)
  local global = M.db.global
  local applied = global.applied
  if global.accountProfile == from then
    global.accountProfile = to
  end

  if type(applied) == "table" and applied.profile == from then
    applied.profile, applied.isOurs = to, applied.isOurs and not isUnsure
  end

  for _, save in ipairs(M.Saves()) do
    if save.profile == from then
      save.profile = to
    end
  end

  M.AccountProfileRenamed()
end

-- (Options.lua sets this: the page shows the new name)
function M.AccountProfileRenamed() end

-- Whether TSM still has a profile by that name (one can be renamed or deleted in TSM at any time): the core's
local TSMHasProfile = TSM.HasProfile

-- A setup applied before the account profile existed: take the profile of the newest automatic backup (made
-- by that Apply, in the profile it went into) when TSM still has it. Only when it was never set at all.
-- Never after an Add to my profile (2.2's, which moved nobody; every Apply sets the account profile itself now):
-- its backup holds the player's own profile, and taking that would move every character onto it.
function M.AdoptAccountProfile()
  local applied = M.db.global.applied
  if M.db.global.accountProfile ~= nil or not applied then
    return
  end

  if type(applied) == "table" and applied.mode == M.MODE_ADD then
    return
  end

  for _, save in ipairs(M.Saves()) do -- (newest first)
    if save.auto and type(save.profile) == "string" then
      if TSMHasProfile(save.profile) then
        M.db.global.accountProfile = save.profile
      end

      return
    end
  end
end

-- Puts this character on the account's TSM profile when it's on another one, saying so in one line. Once per
-- pick: a character already moved over for this pick stays on whatever profile the player picked in TSM since.
-- Returns what happened: "off" / "same" / "kept" (the player's own pick in TSM) / "switched" / "missing" (the
-- profile was renamed or deleted) / "failed". quiet = the caller says it in its own line (a switch that worked
-- isn't announced here; one that didn't still is).
---@param quiet boolean|nil
function M.KeepAccountProfile(quiet)
  local accountProfile = M.AccountProfile()
  if not accountProfile then
    return "off"
  end

  local current = M.Profile()
  if not current then
    return "failed"
  end -- (TSM isn't loaded)

  local character, pick, picksApplied = Core.CharacterKey(), ProfilePick(), PicksApplied()
  if current == accountProfile then
    picksApplied[character] = pick
    return "same"
  end

  if (tonumber(picksApplied[character]) or 0) >= pick then
    return "kept"
  end

  if not TSMHasProfile(accountProfile) then
    M:Print(
      (
        'TSM profile "%s" is gone, so this character stays on "%s". Pick one in '
        .. '"Every character uses" (/rts opt).'
      ):format(accountProfile, current)
    )
    return "missing"
  end

  local ok, why = TSM.SetProfile(accountProfile)
  if not ok then
    M:Print(('Couldn\'t switch TSM to profile "%s": %s'):format(accountProfile, tostring(why)))
    return "failed"
  end

  picksApplied[character] = pick
  if not quiet then
    M:Print(M.SwitchedLine())
  end

  return "switched"
end

-- The line for a character moved over to the account's TSM profile
---@return string
function M.SwitchedLine()
  return ('Switched TSM to profile "%s", same as your other characters.'):format(tostring(M.AccountProfile()))
end
