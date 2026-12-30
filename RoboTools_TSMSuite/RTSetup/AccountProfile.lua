-- RT Setup: the one TSM profile for the whole account, and following profiles that are renamed in TSM

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local TSM = Core.TSM
-- A profile can be renamed or deleted in TSM at any time
local TSMHasProfile = TSM.HasProfile

--- One TSM profile for the whole account: TSM keeps groups per profile, so another profile shows other groups

-- Every TSM profile's name, for the page's dropdown
M.GetTSMProfiles = TSM.GetProfiles

--- Get the TSM profile every character uses, or nil when each keeps its own
function M.GetAccountProfile()
  local name = M.db.global.accountProfile
  return type(name) == "string" and name ~= "" and name or nil
end

--- Get how many times the account profile was picked
local function GetProfilePick()
  return tonumber(M.db.global.profilePick) or 1
end

--- Get the pick each character was last moved for, by character key. Made the first time
local function GetPicksApplied()
  local global = M.db.global
  if type(global.pickApplied) ~= "table" then
    global.pickApplied = {}
  end
  return global.pickApplied
end

--- Set the account profile, and every character moves to it once. nil lets each keep its own
function M.SetAccountProfile(name)
  -- false, never nil: nil means it was never set, and login would fill it in
  local profile = type(name) == "string" and name ~= "" and name or false
  M.db.global.accountProfile = profile
  if profile then
    M.db.global.profilePick = GetProfilePick() + 1
  end
end

--- Follow a rename in TSM wherever that profile is named. It's no new pick, so no character moves again
---@param from string
---@param to string
---@param isUnsure boolean|nil
function M.FollowRename(from, to, isUnsure)
  local global = M.db.global
  local lastApply = global.applied
  if global.accountProfile == from then
    global.accountProfile = to
  end

  -- One that may be the player's copy (isUnsure) isn't ours to write
  if type(lastApply) == "table" and lastApply.profile == from then
    lastApply.profile, lastApply.isOurs = to, lastApply.isOurs and not isUnsure
  end

  for _, save in ipairs(M.GetSaves()) do
    if save.profile == from then
      save.profile = to
    end
  end

  M.OnAccountProfileRenamed()
end

--- Show the new name on the page. Options.lua sets this
function M.OnAccountProfileRenamed() end

--- Fill in the account profile, for a setup applied before there was one: the newest automatic backup's profile
function M.AdoptAccountProfile()
  local lastApply = M.db.global.applied
  if M.db.global.accountProfile ~= nil or not lastApply then
    return
  end

  -- 2.2's Add moved nobody. Its backup names the player's own profile, and every character would move onto that
  if type(lastApply) == "table" and lastApply.mode == M.MODE_ADD then
    return
  end

  for _, save in ipairs(M.GetSaves()) do -- newest first
    if save.auto and type(save.profile) == "string" then
      if TSMHasProfile(save.profile) then
        M.db.global.accountProfile = save.profile
      end

      return
    end
  end
end

--- Switch TSM to the account's profile, or say in chat why it can't. Returns "switched", "missing" or "failed"
local function SwitchProfile(accountProfile, currentProfile)
  if not TSMHasProfile(accountProfile) then
    M:Print(
      (
        'TSM profile "%s" is gone, so this character stays on "%s". Pick one in '
        .. '"Every character uses" (/rts opt).'
      ):format(accountProfile, currentProfile)
    )
    return "missing"
  end

  local ok, reason = TSM.SetProfile(accountProfile)
  if not ok then
    M:Print(('Couldn\'t switch TSM to profile "%s": %s'):format(accountProfile, tostring(reason)))
    return "failed"
  end

  return "switched"
end

--- Put this character on the account's TSM profile. isQuiet leaves a switch for the caller to say
---@param isQuiet boolean|nil
---@return string "off", "failed", "same", "kept", "missing" or "switched"
function M.KeepAccountProfile(isQuiet)
  local accountProfile = M.GetAccountProfile()
  if not accountProfile then
    return "off"
  end

  local currentProfile = M.GetProfile()
  -- TSM isn't loaded
  if not currentProfile then
    return "failed"
  end

  local character, pick, picksApplied = Core.GetOwnCharacterName(), GetProfilePick(), GetPicksApplied()
  if currentProfile == accountProfile then
    picksApplied[character] = pick
    return "same"
  end

  -- Moved for this pick already, so it stays on whatever the player picked in TSM since
  if (tonumber(picksApplied[character]) or 0) >= pick then
    return "kept"
  end

  local result = SwitchProfile(accountProfile, currentProfile)
  if result ~= "switched" then
    return result
  end

  picksApplied[character] = pick
  if not isQuiet then
    M:Print(M.BuildSwitchedLine())
  end

  return result
end

--- Build the line for a character that moved to the account's TSM profile
---@return string
function M.BuildSwitchedLine()
  return ('Switched TSM to profile "%s", same as your other characters.'):format(tostring(M.GetAccountProfile()))
end
