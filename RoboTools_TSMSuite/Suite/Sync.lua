-- The Suite, part of Suite.lua: the resync popup (ADR 0018 and 0020). When TSM and RoboTools don't show
-- the same groups, in the same order, the player is asked ONCE: "Resync and reload" or "Not now". Nothing is written
-- to TSM without the click, nothing is ever deleted, and what is renamed is backed up first (the waiting changes'
-- own backup). One popup (Robot's card, UAT 1zb r5; ADR 0018 and 0020 amended 2026-12-08), and its text is a count
-- list (Robot after UAT 1zb r8, ADR 0018 amended): "RT and TSM are out of sync!", then one line per kind of change
-- ("2 group changes", "1 item change"), "Sync Now" / "Not now", centered over the RoboTools windows that are open.
-- What differs, which side changed it and what the authority table (Core/Sync.lua) dropped are in its dev tooltip.
--
-- Check points (Core.Sync.Check): login (the first sync), the bags opening and the settings window opening (a change
-- since). After the first sync it only asks when something changed; a change made in an RT module waits in the bar,
-- whose Resync and reload is that change's ask, and that reload numbers what it made (no ask after it). Numbering
-- the player's own groups is part of the same popup; a No saved before (an older build's numbering popup) still
-- leaves their groups as they are. The shape (ADR 0022) rides in the same popup: a profile missing any of its groups
-- is offered them once, and an item put in a blank shape group in TSM is taken back out.
--
-- Cancel and Undo (ADR 0023, Robot's cards after UAT 1zb r10): the popup's no cancels what waits in RoboTools and puts
-- TSM back to the last sync (Core.Sync.Undo), backup first, then reloads, so the two sides are never left apart. Only
-- a popup with nothing to undo (just the shape's offer, or a last sync from before ADR 0023) keeps "Not now" (ADR 0018
-- amended 2026-12-08): remembered on this TSM profile (Core.Sync.SetDeclined), quiet while the same difference
-- stands, the RT Group Picker's footer offering the resync instead. The popup dims the open RT windows until a click
-- (Esc doesn't answer it).

local _, ns = ...
local Core = ns.Core
local UI = Core.UI
local TSM = Core.TSM
local S = ns.Suite

local ASK = "ROBOTOOLS_SYNC_ASK"
local TITLE = "RT and TSM are out of sync!"
local SYNC_NOW = "Sync Now"
local CANCEL_UNDO, NOT_NOW = "Cancel and Undo", "Not now"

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
local asked = { changes = {}, plan = { renames = {}, own = {} }, shape = { add = 0, strays = 0 }, key = "", text = "",
  undo = false }

-- Sync Now: what the popup's yes does (force = nil: the shape only while it's still on offer, as its line says), and
-- the RT Group Picker's footer after a "Not now" (force = true: the shape too, even turned down before; the footer's
-- line says so, and the player asked for the sides to match).
-- The reload is asked for FIRST, inside the click, and the changes are queued right after (UI.Reload's prepare): the
-- game reloads once this click's code is done, so they're written in that reload. Queueing them first redrew the
-- Group Picker (the footer hid itself when the "Not now" cleared), and the game blocked the reload (UAT 1zb r8 step
-- 17, client-quirks.md); the plain /reload after it then cancelled the two changes the blocked click had queued
-- (step 16d).
---@param force boolean|nil
local function Resync(force)
  local picker = ns.RTGroupPicker
  if picker then picker.isReloading = true end -- (a reload that keeps what's waiting, RT Group Picker's flag)
  reloading = true
  UI.Reload(nil, function()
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
    Core.Sync.MarkSyncing(profile)
  end)
end

-- Cancel and Undo (ADR 0023): backup first (nothing changes without it), then, inside the click, the reload; what waits
-- in RoboTools is cancelled and TSM put back to the last sync in that reload (TSM keeps its groups in memory). A shape
-- offer in the same popup is turned down with it.
local function Undo()
  local made, why = TSM.BackUp()
  if not made then
    S:Print(("Nothing was undone: %s"):format(why or "the backup failed."))
    return
  end
  local declineShape = asked.shape.add > 0
  reloading = true
  UI.Reload(nil, function()
    local profile = ProfileName()
    TSM.CancelWaiting()
    if declineShape then Core.DNSGroup.Decline() end
    local done, whyNot = Core.Sync.Undo(profile)
    if not done then S:Print(("Couldn't put TSM back: %s"):format(tostring(whyNot))) end
    Core.Sync.MarkSyncing(profile, true)
  end)
end

UI.Confirm(ASK, "%s", function() Resync() end, { accept = SYNC_NOW, cancel = NOT_NOW, module = S,
  context = "resyncing TSM and RoboTools", clickOnly = true,
  -- (ADR 0023: Cancel and Undo when there's something to undo; else "Not now", remembered on this TSM profile, the
  -- Group Picker's footer offering the resync until the sides match; the shape keeps the player's TSM as it is)
  onCancel = function()
    if asked.undo then return Undo() end
    if asked.shape.add > 0 then Core.DNSGroup.Decline() end
    Core.Sync.SetDeclined(ProfileName(), asked.key, asked.text)
  end,
  title = TITLE, atTop = true,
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

-- What a sync changes, counted by kind (Robot after UAT 1zb r8: "<Count> <what is syncing> changes", one line per
-- kind): groups (added, deleted, renamed, renumbered or moved on either side, and the shape's missing groups; a group
-- is counted once, by its name without its number), groups whose TSM operations came or went, and items taken out of
-- RoboTools' empty groups. Kinds with nothing are left out.
---@param changes table[] from Core.Sync.Diff
---@param plan table from Order.Plan
---@param shape table|nil from ShapeAsk
---@return { kind: string, count: integer }[]
function S.SyncCounts(changes, plan, shape)
  shape = shape or { add = 0, strays = 0 }
  local seen, groups, operations = {}, 0, 0
  local function AddGroup(path)
    if type(path) ~= "string" or path == "" then return end
    local leaf = Core.Order.PlainPath(path):match("([^`]+)$") or path
    leaf = leaf:lower()
    if not seen[leaf] then seen[leaf], groups = true, groups + 1 end
  end
  for _, change in ipairs(changes or {}) do
    if change.what == "operations" then operations = operations + 1 else AddGroup(change.from or change.to) end
  end
  -- (new groups are numbered as they're made: a shape offer doesn't count the renames too)
  if shape.add == 0 then
    for _, rename in ipairs(plan and plan.renames or {}) do AddGroup(rename.from) end
  end
  if shape.add > 0 then
    local missing = Core.DNSGroup.Missing()
    for _, role in ipairs(missing) do AddGroup(Core.DNSGroup.NameFor(role)) end
    for _ = #missing + 1, shape.add do groups = groups + 1 end -- (counted, whatever their names)
  end
  local counts = {}
  if groups > 0 then counts[#counts + 1] = { kind = "group", count = groups } end
  if operations > 0 then counts[#counts + 1] = { kind = "operation", count = operations } end
  if shape.strays > 0 then counts[#counts + 1] = { kind = "item", count = shape.strays } end
  return counts
end

-- The popup's text under its title: one line per kind ("2 group changes"), or one plain line when nothing is counted
---@param changes table[] from Core.Sync.Diff
---@param plan table from Order.Plan
---@param shape table|nil from ShapeAsk
---@return string
function S.SyncText(changes, plan, shape)
  local lines = {}
  for _, entry in ipairs(S.SyncCounts(changes, plan, shape)) do
    lines[#lines + 1] = ("%d %s %s"):format(entry.count, entry.kind, entry.count == 1 and "change" or "changes")
  end
  if #lines == 0 then return SYNC_NOW .. " makes them match." end
  return table.concat(lines, "\n")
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
  local key, text = AskKey(changes, plan), S.SyncText(changes, plan, shape)
  local declined = Core.Sync.Declined(profile)
  if declined and declined.key == key then return end
  if declined then Core.Sync.SetDeclined(profile, nil) end
  asked.changes, asked.plan, asked.shape, asked.key, asked.text = changes, plan, shape, key, text
  -- (nothing to undo: only the shape's offer, or a last sync from before ADR 0023)
  local offerOnly = #changes == 0 and #plan.renames == 0 and shape.strays == 0
  asked.undo = Core.Sync.CanUndo(profile) and not offerOnly
  UI.SetConfirmLabels(ASK, SYNC_NOW, asked.undo and CANCEL_UNDO or NOT_NOW)
  UI.ShowConfirm(ASK, text)
end

-- Nothing (else) is out of sync any more: a "Not now" goes (shape groups turned down and still missing stay on the
-- footer's offer, OfferLine)
local function ClearDeclined(profile)
  Core.Sync.SetDeclined(profile, nil)
end

-- The RT Group Picker footer's text after a "Not now", worked out now so it counts what its Sync Now changes: the
-- popup's title and count list; nil while nothing turned down is still out of sync
local function OfferLine()
  local DNSGroup = Core.DNSGroup
  local profile = ProfileName()
  local shapeOff = DNSGroup.IsDeclined() and #DNSGroup.Missing() > 0
  if not (Core.Sync.Declined(profile) or shapeOff) then return nil end
  return TITLE .. "\n" .. S.SyncText(Core.Sync.Diff(profile), CurrentPlan(), ShapeAsk(true))
end
Core.Sync.OfferResync(function() Resync(true) end, OfferLine)

-- A check point: asks the player when TSM and RoboTools differ. Quiet when they don't, while something else has the
-- floor, when the player said "Not now" to this same difference, and when this profile's groups aren't ours to order.
---@param reason string where it was called from ("login", "bags")
function S.CheckSync(reason)
  if Busy() then return end
  local profile = ProfileName()
  if profile == "" or not TSM.RawGroupPaths(profile) then return end
  local justSynced, undone = Core.Sync.TakeSyncing(profile)
  local shape = ShapeAsk()
  if undone then S:Print("RoboTools and TSM are back to how they were at the last sync.") end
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
    -- (the sides match: this is the newest state Cancel and Undo goes back to, ADR 0023)
    if TSM.WaitingCount() == 0 then Core.Sync.Save(profile) end
    ClearDeclined(profile)
  end
end

Core.Sync.OnCheck(S.CheckSync)
-- (the settings window opening is a check point too: a change made in TSM's settings shows up here)
Core.Options.OnWindowOpened(function() Core.Sync.Check("settings") end)

-- Live while RT Bags is open (and the Group Picker with it; Robot after UAT 1zb r10): a change made in TSM with the
-- bags already open is a check point at once, not at the next opening. Once a second the Suite reads TSM's
-- fingerprint (Core.Sync.Fingerprint); a change there checks. RoboTools' own changes don't trip it: they wait for
-- Resync and reload, and TSM's data only changes at that reload.
local WATCH_EVERY = 1
local watch = { elapsed = 0 }
local watcher = CreateFrame("Frame")
watcher:SetScript("OnUpdate", Core.Guard(S, "watching TSM for changes while the bags are open", function(_, elapsed)
  watch.elapsed = watch.elapsed + (elapsed or 0)
  if watch.elapsed < WATCH_EVERY then return end
  watch.elapsed = 0
  local bags = UI.DockWindow("bags")
  if not (bags and bags:IsShown()) then
    watch.last = nil
    return
  end
  local now = Core.Sync.Fingerprint()
  if watch.last and now and now ~= watch.last then Core.Sync.Check("tsm") end
  watch.last = now
end))
S.syncWatcher = watcher -- (tests tick it)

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
