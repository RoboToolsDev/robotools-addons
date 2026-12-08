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
-- leaves their groups as they are. The shape (ADR 0022) rides in the same popup: a profile missing any of its groups
-- is offered them once, and an item put in a blank shape group in TSM is taken back out.
--
-- Asked once per difference (ADR 0018 amended 2026-12-08, Robot's card after UAT 1zb r7): the popup dims the open RT
-- windows until a click. "Not now" is remembered on this TSM profile (Core.Sync.SetDeclined): the popup stays quiet
-- while the same difference stands, and the RT Group Picker's footer offers "Resync and reload" instead. A new
-- difference asks once more.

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
-- is up (the player is busy there)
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

-- What the shape asks for on this profile: { add = groups it's missing (0 once turned down, unless force: the resync
-- itself builds them), strays = items sitting in a blank shape group }
---@param force boolean|nil
local function ShapeAsk(force)
  local DNSGroup = Core.DNSGroup
  local add = force and #DNSGroup.Missing() or DNSGroup.ShapeOffer()
  return { add = add, strays = IsManaged() and #DNSGroup.Strays() or 0 }
end

-- what the popup that's up is about
local asked = { changes = {}, plan = { renames = {}, own = {} }, shape = { add = 0, strays = 0 }, key = "", text = "" }

-- Resync and reload: what the popup's yes does (force = nil: the shape only while it's still on offer, as its line
-- says), and the RT Group Picker's footer after a "Not now" (force = true: the shape too, even turned down before; the
-- footer's line says so, and the player asked for the sides to match).
---@param force boolean|nil
local function Resync(force)
  local profile = ProfileName()
  local plan = CurrentPlan()
  if #plan.own > 0 then Core.Sync.SetNumberingChoice(profile, "accepted") end
  local shape = ShapeAsk(force)
  if force then Core.DNSGroup.Decline(false) end
  Core.Sync.SetDeclined(profile, nil)
  if shape.add > 0 or shape.strays > 0 then
    -- (the shape's groups, their numbers, the kept items moved in and the strays taken out, in one go)
    local _, why = Core.DNSGroup.Build()
    if why then S:Print(("Couldn't queue every change: %s"):format(why)) end
  elseif IsManaged() and #plan.renames > 0 then
    local _, why = Core.Order.Apply(plan)
    if why then S:Print(("Couldn't queue every rename: %s"):format(why)) end
  end
  ReloadKeeping()
end

UI.Confirm(ASK, "%s", function() Resync() end, { accept = "Resync and reload", cancel = "Not now", module = S,
  context = "resyncing TSM and RoboTools",
  -- (asked once per difference, ADR 0018 amended: "Not now" is remembered on this TSM profile and the Group Picker's
  -- footer offers the resync until the sides match; the shape keeps the player's TSM as it is, its groups gray rows)
  onCancel = function()
    if asked.shape.add > 0 then Core.DNSGroup.Decline() end
    Core.Sync.SetDeclined(ProfileName(), asked.key, asked.text)
  end,
  title = "RT Bags and TSM are out of sync", atTop = true,
  -- (over whichever of our windows are open, RT Bags, the Group Picker, the settings window, and every one of them
  -- dimmed until a click)
  window = {
    function() return ns.RTBags and ns.RTBags.bags and ns.RTBags.bags.win end,
    function() return ns.RTGroupPicker and ns.RTGroupPicker.panel and ns.RTGroupPicker.panel.win end,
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
      { "Shape groups to add", asked.shape.add > 0 and table.concat(Core.DNSGroup.Missing(), ", ") or "none" },
      { "Items in a blank shape group", tostring(asked.shape.strays) },
    }
  end })

local function Count(count, one, many)
  return ("%d %s"):format(count, count == 1 and one or many)
end

-- The popup's text: out of sync, and one short line when Resync writes to TSM, so the player knows what changes (new
-- groups are numbered as they're made, so a shape offer doesn't count renames too)
---@param plan table from Order.Plan
---@param shape table|nil from ShapeAsk
---@return string
function S.SyncText(plan, shape)
  shape = shape or { add = 0, strays = 0 }
  local parts = {}
  if shape.add > 0 then parts[#parts + 1] = "adds " .. Count(shape.add, "group", "groups") end
  if #plan.renames > 0 and shape.add == 0 then
    parts[#parts + 1] = "renames " .. Count(#plan.renames, "group", "groups")
  end
  if shape.strays > 0 then
    parts[#parts + 1] = "takes " .. Count(shape.strays, "item", "items") .. " out of RoboTools' empty groups"
  end
  if #parts == 0 then return "Resync and reload makes them match." end
  return ("Resync %s in TSM."):format(table.concat(parts, " and "))
end

-- What differs, as one line that is the same while the difference is (so a "Not now" holds until something new
-- differs). The shape counts whether or not it was turned down: turning it down doesn't make the sides match.
local function AskKey(changes, plan)
  local parts = {}
  for _, change in ipairs(changes) do
    parts[#parts + 1] = table.concat({ change.side or "", change.what or "", change.from or "", change.to or "" }, ">")
  end
  for _, rename in ipairs(plan.renames) do parts[#parts + 1] = "rename>" .. rename.from .. ">" .. rename.to end
  local shape = ShapeAsk(true)
  if shape.add > 0 then parts[#parts + 1] = "add>" .. table.concat(Core.DNSGroup.Missing(), ",") end
  if shape.strays > 0 then parts[#parts + 1] = "strays>" .. shape.strays end
  table.sort(parts)
  return table.concat(parts, "|")
end

-- Asks, unless the player said "Not now" to this same difference (the footer has it); a new difference asks once more
local function AskResync(profile, changes, plan)
  local shape = ShapeAsk()
  local key, text = AskKey(changes, plan), S.SyncText(plan, shape)
  local declined = Core.Sync.Declined(profile)
  if declined and declined.key == key then return end
  if declined then Core.Sync.SetDeclined(profile, nil) end
  asked.changes, asked.plan, asked.shape, asked.key, asked.text = changes, plan, shape, key, text
  UI.ShowConfirm(ASK, text)
end

-- Nothing (else) is out of sync any more: a "Not now" goes (shape groups turned down and still missing stay on the
-- footer's offer, OfferLine)
local function ClearDeclined(profile)
  Core.Sync.SetDeclined(profile, nil)
end

-- The RT Group Picker footer's line after a "Not now", worked out now so it says what its Resync writes: nil while
-- nothing turned down is still out of sync
local function OfferLine()
  local DNSGroup = Core.DNSGroup
  local shapeOff = DNSGroup.IsDeclined() and #DNSGroup.Missing() > 0
  if not (Core.Sync.Declined(ProfileName()) or shapeOff) then return nil end
  return S.SyncText(CurrentPlan(), ShapeAsk(true))
end
Core.Sync.OfferResync(function() Resync(true) end, OfferLine)

-- A check point: asks the player when TSM and RoboTools differ. Quiet when they don't, while something else has the
-- floor, when the player said "Not now" to this same difference, and when this profile's groups aren't ours to order.
---@param reason string where it was called from ("login", "bags")
function S.CheckSync(reason)
  if Busy() then return end
  local profile = ProfileName()
  if profile == "" or not TSM.RawGroupPaths(profile) then return end
  local justSynced, shape = Core.Sync.TakeSyncing(profile), ShapeAsk()
  if (shape.add > 0 or shape.strays > 0) and not justSynced then
    -- (the shape is due on this profile, or an item sits where none goes: asked even the first time)
    AskResync(profile, Core.Sync.Diff(profile), CurrentPlan())
    return
  end
  if justSynced or not IsManaged() then
    -- (a resync just reloaded, or RoboTools doesn't order this profile's groups: what TSM has is the baseline, and
    -- nothing is asked)
    Core.Sync.Save(profile)
    ClearDeclined(profile)
    return
  end
  local choice = Core.Sync.NumberingChoice(profile)
  local plan = CurrentPlan()
  if not Core.Sync.Snapshot(profile) and (#plan.renames == 0 or choice ~= nil) then
    -- (the first time this profile is seen and nothing is out of order: what TSM has is the baseline)
    Core.Sync.Save(profile)
    ClearDeclined(profile)
    return
  end
  local changes = Core.Sync.Diff(profile)
  if #changes > 0 or #plan.renames > 0 then
    AskResync(profile, changes, plan)
  else
    ClearDeclined(profile)
  end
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
