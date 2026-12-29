-- RoboToolsCore: the realm, faction and character names (split off Core.lua by job). The client's names, the way
-- TSM builds them, so ours and TSM's line up.

local _, ns = ...
local Core = ns.Core

-- Whether this is the WoW Forever client
---@return boolean
function Core.IsForever()
  return WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
end

-- Same as TSM v4.15.9 (LibTSMWoW/Source/Util/SessionInfo.lua): on Forever the
-- "realm" is always the ruleset name and GetRealmName() is never used.
-- Cached: the ruleset can't change mid-session. First call is at PLAYER_LOGIN,
-- when the game rules are ready.
local cachedRealm
---@return string realm "?" until the game knows it
function Core.RealmName()
  if not cachedRealm then
    local name
    if Core.IsForever() then
      local isRP = C_GameRules.IsGameRuleActive(Enum.GameRule.RPRuleset)
      local isPvP = C_GameRules.IsGameRuleActive(Enum.GameRule.PvPRuleset)
      if C_GameRules.IsGameRuleActive(Enum.GameRule.HardcoreRuleset) then
        name = "Hardcore"
      elseif isRP and isPvP then
        name = "Roleplay PvP"
      elseif isRP then
        name = "Roleplay"
      elseif isPvP then
        name = "PvP"
      else
        name = "Normal"
      end
    else
      name = GetRealmName()
    end

    if not name or name == "" then
      return "?"
    end -- not ready yet, don't cache

    cachedRealm = name
  end

  return cachedRealm
end

-- TSM's factionrealm format: "Horde - Roleplay PvP". Also the key a module's settings per realm + faction are saved
-- under.
---@return string
function Core.RealmFaction()
  return (UnitFactionGroup("player") or "?") .. " - " .. Core.RealmName()
end

-- Full character name. Forever characters can have a surname ("Firstname Surname").
---@return string
function Core.PlayerFullName()
  local name, surname = UnitName("player")
  if surname and surname ~= "" then
    local separator = Constants
        and Constants.CharacterNameSeparatorConsts
        and Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR
      or " "
    return name .. separator .. surname
  end

  return name or "?"
end

-- Matches TSM's disambiguated name: just the full name on Forever (names are unique), Name-Realm elsewhere.
---@return string
function Core.CharacterKey()
  if Core.IsForever() then
    return Core.PlayerFullName()
  end
  return (gsub(Core.PlayerFullName() .. "-" .. (GetRealmName() or ""), "%s+", ""))
end
