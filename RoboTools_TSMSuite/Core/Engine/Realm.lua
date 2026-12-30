--- The realm, faction and character names, built the way TSM builds them, so ours and TSM's line up

local _, ns = ...
local Core = ns.Core

--- Check whether this is the WoW Forever client
---@return boolean
function Core.IsForever()
  return WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
end

local cachedRealm -- the ruleset can't change mid-session

--- Get TSM's name for the WoW Forever ruleset you're on
local function GetRulesetName()
  local isRP = C_GameRules.IsGameRuleActive(Enum.GameRule.RPRuleset)
  local isPvP = C_GameRules.IsGameRuleActive(Enum.GameRule.PvPRuleset)

  if C_GameRules.IsGameRuleActive(Enum.GameRule.HardcoreRuleset) then
    return "Hardcore"
  elseif isRP and isPvP then
    return "Roleplay PvP"
  elseif isRP then
    return "Roleplay"
  elseif isPvP then
    return "PvP"
  end
  return "Normal"
end

--[[
  Get the realm's name as TSM does (4.15.9, SessionInfo.lua): on WoW Forever always the ruleset's, never GetRealmName().
  Ask from PLAYER_LOGIN on, when the game rules are ready
]]
---@return string realm "?" until the game knows it
function Core.GetRealmName()
  if not cachedRealm then
    local name
    if Core.IsForever() then
      name = GetRulesetName()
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
    local separators = Constants and Constants.CharacterNameSeparatorConsts
    local separator = separators and separators.CHARACTERNAME_SURNAME_SEPARATOR or " "
    return name .. separator .. surname
  end

  return name or "?"
end

--- Get the character's name as TSM writes it: the full name on WoW Forever, where names are unique, else Name-Realm
---@return string
function Core.GetOwnCharacterName()
  if Core.IsForever() then
    return Core.GetPlayerFullName()
  end
  return (gsub(Core.GetPlayerFullName() .. "-" .. (GetRealmName() or ""), "%s+", ""))
end
