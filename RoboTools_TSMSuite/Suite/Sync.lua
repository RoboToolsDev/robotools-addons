-- The Suite, part of Suite.lua: the resync popup (ADR 0018 and 0020). When TSM and RoboTools don't show
-- the same groups, in the same order, the player is asked ONCE: "Resync and reload" or "Not now". Nothing is written
-- to TSM without the click, nothing is ever deleted, and what is renamed is backed up first (the waiting changes'
-- own backup). The popup says what differs and which side changed it; when both sides changed the same thing the
-- authority table (Core/Sync.lua) says who wins and the popup says which change it dropped.
--
-- Check points (Core.Sync.Check): login (the first sync), the bags opening and the settings window opening (a change
-- since). After the first sync it only asks when something changed; a change made in an RT module waits in the bar,
-- whose Resync and reload is that change's ask. The first time RoboTools' own groups exist but carry no
-- numbers, a separate popup offers the numbering (ADR 0020); a No about the player's own groups is saved per TSM
-- profile and their groups stay as they are.

local _, ns = ...
local Core = ns.Core
local UI = Core.UI
local TSM = Core.TSM
local S = ns.Suite

local ASK = "ROBOTOOLS_SYNC_ASK"
local NUMBER = "ROBOTOOLS_SYNC_NUMBER"
local NUMBER_OWN = "ROBOTOOLS_SYNC_NUMBER_OWN"
local MAX_NAMES = 6 -- the player's own groups named in the popup before "and N more"

local reloading = false -- a resync said yes and the reload is under way: nothing more is asked

local function ProfileName()
  return TSM.Profile() or ""
end

-- Whether RoboTools manages the order on this profile: its own groups (Equipment...) were built, so the numbering is
-- ours to offer. A player who never built them keeps TSM exactly as it is.
local function IsManaged()
  return Core.DNSGroup.PathOf("equipment") ~= nil
end

-- Nothing is asked while one of these popups is up, the first-run setup is going, in combat, or while the auction house
-- is up (the first-post offer has the floor there)
local function Busy()
  if reloading or UI.ConfirmShown(ASK) or UI.ConfirmShown(NUMBER) or UI.ConfirmShown(NUMBER_OWN) then return true end
  if not S.IsSetupOver() then return true end
  if InCombatLockdown and InCombatLockdown() then return true end
  local auction = _G.AuctionHouseFrame
  return auction ~= nil and auction.IsShown ~= nil and auction:IsShown() == true
end

-- The reload that keeps what was queued (RT Group Picker's flag: any other reload cancels the waiting changes)
local function ReloadKeeping()
  local picker = ns.RTGroupPicker
  if picker then picker.isReloading = true end
  reloading = true
  Core.Sync.MarkSyncing(ProfileName())
  UI.Reload()
end

local function Names(paths)
  local names = {}
  for index = 1, math.min(#paths, MAX_NAMES) do names[index] = TSM.FormatGroup(paths[index]) end
  local text = table.concat(names, ", ")
  if #paths > MAX_NAMES then text = text .. (" and %d more"):format(#paths - MAX_NAMES) end
  return text
end

-- Queues the numbering (a backup first, then waiting renames) and reloads. skipOwn = the player's own groups stay as
-- they are.
local function NumberAndReload(skipOwn)
  local plan = Core.Order.Plan({ skipOwn = skipOwn })
  if #plan.renames == 0 then return false end
  local queued, why = Core.Order.Apply(plan)
  if why then
    S:Print(("Couldn't number all your groups (%d of %d were queued): %s"):format(queued, #plan.renames, why))
  end
  if queued == 0 then return false end
  ReloadKeeping()
  return true
end

UI.Confirm(ASK, "%s", function()
  local profile = ProfileName()
  local plan = Core.Order.Plan({ skipOwn = Core.Sync.NumberingChoice(profile) == "declined" })
  if IsManaged() and #plan.renames > 0 then
    local _, why = Core.Order.Apply(plan)
    if why then S:Print(("Couldn't queue every rename: %s"):format(why)) end
  end
  ReloadKeeping()
end, { accept = "Resync and reload", cancel = "Not now", module = S, context = "resyncing TSM and RoboTools",
  title = "TSM and RoboTools differ.", atTop = true, dim = false })

UI.Confirm(NUMBER, "%s", function()
  Core.Sync.SetNumberingChoice(ProfileName(), "accepted")
  NumberAndReload(false)
end, { accept = "Number them and reload", cancel = "Not now", module = S, context = "numbering your TSM groups",
  title = "Keep the same order everywhere?", atTop = true, dim = false })

UI.Confirm(NUMBER_OWN, "%s", function()
  Core.Sync.SetNumberingChoice(ProfileName(), "accepted")
  NumberAndReload(false)
end, { accept = "Yes, number them", cancel = "No, only RoboTools' groups", module = S,
  context = "numbering your TSM groups", title = "Number your groups too?", atTop = true, dim = false,
  onCancel = function()
    Core.Sync.SetNumberingChoice(ProfileName(), "declined")
    NumberAndReload(true)
  end })

local NUMBERING_WHY = "RoboTools can keep the same order in TSM, the Group Picker and your bags. It does that by " ..
  "putting a number in front of a group's name in TSM, like 010 - Equipment. Here you only see the plain name."

local function AskNumbering(plan)
  if #plan.own > 0 then
    UI.ShowConfirm(NUMBER_OWN, ("%s\n\nThis renames %d of your own groups in TSM: %s. Their operations and " ..
      "items stay with them, nothing is deleted or merged, and a backup is taken first.\n\nNo leaves your " ..
      "groups as they are, after RoboTools' own."):format(NUMBERING_WHY, #plan.own, Names(plan.own)))
  else
    UI.ShowConfirm(NUMBER, ("%s\n\nThis renames %d of RoboTools' groups in TSM. Their operations and items stay " ..
      "with them, nothing is deleted, and a backup is taken first."):format(NUMBERING_WHY, #plan.renames))
  end
end

local function AskResync(changes, plan)
  local text = Core.Sync.Summary(changes)
  if #plan.renames > 0 then
    local line = ("%d of RoboTools' groups get a number in front of their name in TSM (you only see the plain " ..
      "name)."):format(#plan.renames)
    text = text == "" and line or (text .. "\n\n" .. line)
  end
  UI.ShowConfirm(ASK, text .. "\n\nResync and reload makes TSM and RoboTools show the same groups in the same " ..
    "order. A backup is taken first for anything that is written, and nothing is deleted.")
end

-- A check point: asks the player when TSM and RoboTools differ. Quiet when they don't, while something else has the
-- floor, and when this profile's groups aren't ours to order.
---@param reason string where it was called from ("login", "bags")
function S.CheckSync(reason)
  if Busy() then return end
  local profile = ProfileName()
  if profile == "" or not TSM.RawGroupPaths(profile) then return end
  if Core.Sync.TakeSyncing(profile) or not IsManaged() then
    -- (a resync just reloaded, or RoboTools doesn't order this profile's groups: what TSM has is the baseline, and
    -- nothing is asked)
    Core.Sync.Save(profile)
    return
  end
  local choice = Core.Sync.NumberingChoice(profile)
  local plan = Core.Order.Plan({ skipOwn = choice == "declined" })
  if not Core.Sync.Snapshot(profile) and (#plan.renames == 0 or choice ~= nil) then
    -- (the first time this profile is seen and nothing is out of order: what TSM has is the baseline)
    Core.Sync.Save(profile)
    return
  end
  if #plan.renames > 0 and choice == nil then
    AskNumbering(plan)
    return
  end
  local changes = Core.Sync.Diff(profile)
  if #changes > 0 or #plan.renames > 0 then AskResync(changes, plan) end
end

Core.Sync.OnCheck(S.CheckSync)
-- (the settings window opening is a check point too: a change made in TSM's settings shows up here)
Core.Options.OnWindowOpened(function() Core.Sync.Check("settings") end)

-- A reload that keeps waiting group changes (the bar's Resync and reload, the first-post build) writes them to TSM: the
-- next login takes TSM's groups as the new baseline instead of reading that as a change made in TSM
UI.OnReload(function()
  local picker = ns.RTGroupPicker
  if picker and picker.isReloading and TSM.WaitingCount() > 0 then Core.Sync.MarkSyncing(ProfileName()) end
end)
