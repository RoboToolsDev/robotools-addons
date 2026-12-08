-- The Suite, part of Suite.lua: the resync popup (ADR 0018 and 0020). When TSM and RoboTools don't show
-- the same groups, in the same order, the player is asked ONCE: "Resync and reload" or "Not now". Nothing is written
-- to TSM without the click, nothing is ever deleted, and what is renamed is backed up first (the waiting changes'
-- own backup). One popup, one short line (Robot's card, UAT 1zb r5; ADR 0018 and 0020 amended 2026-12-08): out of
-- sync, and how many groups Resync renames in TSM, centered over the RoboTools windows that are open. What differs,
-- which side changed it and what the authority table (Core/Sync.lua) dropped are in its dev tooltip.
--
-- Check points (Core.Sync.Check): login (the first sync), the bags opening and the settings window opening (a change
-- since). After the first sync it only asks when something changed; a change made in an RT module waits in the bar,
-- whose Resync and reload is that change's ask, and that reload numbers what it made (no ask after it). Numbering
-- the player's own groups is part of the same popup; a No saved before (an older build's numbering popup) still
-- leaves their groups as they are.

local _, ns = ...
local Core = ns.Core
local UI = Core.UI
local TSM = Core.TSM
local S = ns.Suite

local ASK = "ROBOTOOLS_SYNC_ASK"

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
  if reloading or UI.ConfirmShown(ASK) then return true end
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

-- The plan the popup offers: the player's own groups stay as they are only if they said No to that before
local function CurrentPlan()
  return Core.Order.Plan({ skipOwn = Core.Sync.NumberingChoice(ProfileName()) == "declined" })
end

local asked = { changes = {}, plan = { renames = {}, own = {} } } -- what the popup that's up is about

UI.Confirm(ASK, "%s", function()
  local plan = CurrentPlan()
  if #plan.own > 0 then Core.Sync.SetNumberingChoice(ProfileName(), "accepted") end
  if IsManaged() and #plan.renames > 0 then
    local _, why = Core.Order.Apply(plan)
    if why then S:Print(("Couldn't queue every rename: %s"):format(why)) end
  end
  ReloadKeeping()
end, { accept = "Resync and reload", cancel = "Not now", module = S, context = "resyncing TSM and RoboTools",
  title = "RT Bags and TSM are out of sync", atTop = true, dim = false,
  -- (over whichever of our windows are open: RT Bags, the Group Picker, the settings window)
  window = {
    function() return ns.RTBags and ns.RTBags.bags and ns.RTBags.bags.win end,
    function() return ns.RTGroupPicker and ns.RTGroupPicker.panel end,
    function() return UI.settingsWindow end,
  },
  devFields = function()
    local summary, renamed = Core.Sync.Summary(asked.changes), {}
    for _, rename in ipairs(asked.plan.renames) do
      renamed[#renamed + 1] = ("%s -> %s"):format(rename.from, rename.to)
    end
    return {
      { "Changes", summary ~= "" and summary or "none" },
      { "Renames in TSM", #renamed > 0 and table.concat(renamed, "\n") or "none" },
    }
  end })

-- The popup's text: out of sync, and one short line when Resync writes to TSM, so the player knows what changes
---@param plan table from Order.Plan
---@return string
function S.SyncText(plan)
  local count = #plan.renames
  if count == 0 then return "Resync and reload makes them match." end
  return ("Resync renames %d %s in TSM."):format(count, count == 1 and "group" or "groups")
end

local function AskResync(changes, plan)
  asked.changes, asked.plan = changes, plan
  UI.ShowConfirm(ASK, S.SyncText(plan))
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
  local plan = CurrentPlan()
  if not Core.Sync.Snapshot(profile) and (#plan.renames == 0 or choice ~= nil) then
    -- (the first time this profile is seen and nothing is out of order: what TSM has is the baseline)
    Core.Sync.Save(profile)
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
  if not (picker and picker.isReloading) then return end
  -- (our own reload numbers the groups it made or moved, so no ask follows it: the player's own top-level groups only
  -- when they said yes to numbering them)
  if IsManaged() then
    local plan = Core.Order.Plan({ skipOwn = Core.Sync.NumberingChoice(ProfileName()) ~= "accepted" })
    if #plan.renames > 0 then Core.Order.Apply(plan) end
  end
  if TSM.WaitingCount() > 0 then Core.Sync.MarkSyncing(ProfileName()) end
end)
