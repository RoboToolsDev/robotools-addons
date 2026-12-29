--- The realm, faction and character names, built the way TSM builds them, so ours and TSM's line up

local _, ns = ...
local Core = ns.Core

--- Check whether this is the WoW Forever client
---@return boolean
function Core.IsForever()
  return WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
end

local cachedRealm -- the ruleset can't change mid-session

--[[
  Get the realm's name as TSM does (4.15.9, SessionInfo.lua): on WoW Forever always the ruleset's, never GetRealmName().
  Ask from PLAYER_LOGIN on, when the game rules are ready
]]
---@return string realm "?" until the game knows it
function Core.GetRealmName()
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

    -- Not ready yet, so it isn't kept
    if not name or name == "" then
      return "?"
    end

    cachedRealm = name
  end

  return cachedRealm
end

--- Get TSM's name for a realm and faction, "Horde - Roleplay PvP". Settings per realm + faction are saved under it
---@return string
function Core.GetRealmFaction()
  return (UnitFactionGroup("player") or "?") .. " - " .. Core.GetRealmName()
end

--- Get the character's full name. On WoW Forever it can have a surname
---@return string
function Core.GetPlayerFullName()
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

--- Get the character's name as TSM writes it: the full name on WoW Forever, where names are unique, else Name-Realm
---@return string
function Core.GetCharacterKey()
  if Core.IsForever() then
    return Core.GetPlayerFullName()
  end
  return (gsub(Core.GetPlayerFullName() .. "-" .. (GetRealmName() or ""), "%s+", ""))
end
