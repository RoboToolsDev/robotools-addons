-- RT Setup: its parts of the Suite's page (it has no page of its own), all in the "TSM Sync and Backups" group:
-- RoboTools Preferred TSM Settings (the two choices, Add to my profile and Start fresh, what Apply changes by the one
-- picked, then Apply); TSM profile (the one every character uses) with
-- Export and Import (each in its own window); Saved backups (a dropdown of your backups, "Backup 01 - <when>" with
-- the one in use marked, Restore / Rename / Delete beside it, Back up at the bottom). Apply and Restore ask first,
-- then reload the UI. Also here: the Getting started step for TSM's App Helper. The setup panel's "Use RoboTools'
-- TSM settings" row is Panel.lua's.
-- Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTSetup, ns.Suite
local Options, Theme, UI = Core.Options, Core.Theme, Core.UI

-- Color codes for the page's text (close each with "|r"): gold = the word to notice, dim = less important,
-- warn = check this, error = a problem
local GOLD, DIM, WARN, ERROR_RED = Options.Code("key"), Options.Code("dim"), Options.Code("warn"), Options.Code("bad")
local GOOD = Options.Code("good") -- (green: nothing left to do)
local MAX_NAMES = 3 -- replaced names shown inline before "+N more"
local BACKUP_LIST_WIDTH = 330 -- the backups dropdown (at the section's left edge, its names fill it)
local BACKUP_BUTTON_WIDTH = 70 -- Restore / Rename / Delete beside it
local PROFILE_LIST_WIDTH = 250 -- the account's TSM profile dropdown
local PROFILE_OFF = "Off (each character keeps its own)"

-- "1 group" / "3 groups" (many = the plural when it isn't just the word + s)
local function Plural(count, one, many)
  return ("%d %s"):format(count, count == 1 and one or (many or one .. "s"))
end

-- The first MAX_NAMES names, then "+N more"
local function Names(names)
  local shown = {}
  for index = 1, math.min(#names, MAX_NAMES) do shown[index] = names[index] end
  local text = table.concat(shown, ", ")
  if #names > MAX_NAMES then text = text .. (" +%d more"):format(#names - MAX_NAMES) end
  return text
end

-- The preview when it has no counts to give (nil when it has): nothing to change, or a brand-new TSM, which has
-- nothing of the player's to replace (just what it does)
local function PlainPreview(changes, isPreferred, isAdd)
  if changes.total == 0 then
    -- (Start fresh's settings sit in a profile of their own: with the account on another one, Apply is grey
    -- because that profile is already full, not because nothing's wrong, so say where to switch to it)
    if isPreferred and not isAdd and (M.AccountProfile() or M.Profile()) ~= M.PREFERRED_PROFILE then
      return GOOD .. ("Already applied: the \"%s\" profile has them. To use it, pick it under TSM profile below.|r")
        :format(M.PREFERRED_PROFILE)
    end
    return GOOD .. "Already applied. Nothing to change.|r"
  end
  if isPreferred and M.IsCleanTSM() then
    if isAdd then
      return ("This adds RoboTools' recommended custom sources, groups and operations to your TSM profile \"%s\".")
        :format(tostring(M.Profile()))
    end
    return "This sets up TSM with RoboTools' recommended custom sources, groups, operations and settings."
  end
end

-- The preview's last lines, after the counts: what stays and where it goes (the profile move, Add's "nothing of
-- yours goes or moves"), and on the welcome page's box (short) where to restore
local function AddClosingLines(lines, isPreferred, isAdd, short)
  if isAdd then
    -- (Add deletes and moves nothing of the player's: said on both pages, so the default choice reads as safe)
    lines[#lines + 1] = DIM .. "Your groups, items, operations and settings stay. No character changes profile." ..
      (short and " Restore anytime in RoboTools settings." or "") .. "|r"
  elseif short then
    if M.AccountProfile() ~= M.PREFERRED_PROFILE then
      lines[#lines + 1] = ("- Every character moves to the \"%s\" profile"):format(M.PREFERRED_PROFILE)
    end
    lines[#lines + 1] = DIM .. "Restore anytime in RoboTools settings.|r"
  elseif isPreferred then
    -- (its groups and operations go into a TSM profile of their own; the player's stays as it is)
    lines[#lines + 1] = DIM .. ("The groups and operations go into a TSM profile of their own, \"%s\", and " ..
      "every character moves to it. Your old profile keeps its groups. Your other sources stay."):format(
      M.PREFERRED_PROFILE) .. "|r"
  else
    lines[#lines + 1] = DIM .. "Your other sources, groups and operations stay.|r"
  end
end

-- What applying a setup changes, as a short list: the Preferred settings (no snapshot given) or an imported
-- one. short (the welcome page's box): each line names what it changes, the ones every profile shares say so,
-- the profile move is one line (left out when every character is on that profile already), and the restore line
-- comes last. mode = M.MODE_ADD for the Preferred settings' Add to my profile (what it adds, and that nothing of
-- the player's goes or moves), else Start fresh.
function M.PreviewText(snapshot, short, mode)
  local setup = M.UpgradeSnapshot(snapshot or ns.RTSetupData)
  if not setup then return ERROR_RED .. "This setup can't be read by this version.|r" end
  local ok, why = M.Check()
  if not ok then return ERROR_RED .. why .. "|r" end
  local isPreferred = snapshot == nil
  local isAdd = isPreferred and mode == M.MODE_ADD
  mode = isAdd and M.MODE_ADD or nil
  local changes = M.Preview(setup, M.TargetProfile(snapshot, mode), mode)
  local plainAnswer = PlainPreview(changes, isPreferred, isAdd)
  if plainAnswer then return plainAnswer end
  local lines = { GOLD .. (isAdd and ("Will add to your TSM profile \"%s\":"):format(tostring(M.Profile()))
    or "Will change:") .. "|r" }
  -- "- 3 groups (detail)", left out when the count is 0
  local function AddLine(count, what, detail)
    if count == 0 then return end
    lines[#lines + 1] = "- " .. Plural(count, what) .. (detail and (DIM .. " (" .. detail .. ")|r") or "")
  end
  -- "2 replace yours: a, b" for a list of replaced names (nil when there are none)
  local function ReplacedDetail(replaced)
    if #replaced == 0 then return nil end
    return ("%d replace%s yours: %s"):format(#replaced, #replaced == 1 and "s" or "", Names(replaced))
  end
  local sources, groups, items, operations = changes.sources, changes.groups, changes.items, changes.operations
  -- (short: custom sources and TSM settings are one set for every profile, so their lines say so)
  local shared = short and " for every profile" or ""
  local function SharedLine(count, one, detail)
    if count == 0 then return end
    lines[#lines + 1] = "- " .. Plural(count, one) .. shared .. (detail and (DIM .. " (" .. detail .. ")|r") or "")
  end
  SharedLine(sources.new + #sources.replaced, "custom source", ReplacedDetail(sources.replaced))
  if isAdd then
    -- (RoboTools' own groups: the ones made, those made beside a group of the player's with the same name, the
    -- player's empty ones taken for a job, and the kept items that move into them)
    local shape = changes.shape
    local renamed = {}
    for _, path in ipairs(shape.renamed) do renamed[#renamed + 1] = Core.FileSystem.Name(path) end
    AddLine(groups.new + shape.made, "new group",
      #renamed > 0 and ("%d beside yours as \"%s\": %s"):format(#renamed, UI.RT_TAG, Names(renamed)) or nil)
    AddLine(shape.taken, "group", "yours, empty with our name: used for ours")
    AddLine(groups.changed, "group", "Base Group gets our Auctioning: yours is TSM's stock one")
    if changes.doNotSell > 0 then
      lines[#lines + 1] = "- " .. Plural(changes.doNotSell, "group") .. " of yours stay Do Not Sell" .. DIM ..
        " (they have no operations, so Base Group's new one won't reach them)|r"
    end
    AddLine(items.new + shape.items, "item", "into RoboTools' groups")
  else
    AddLine(groups.new, "new group")
    AddLine(groups.changed, "group", "operations replaced")
    AddLine(items.new + items.moved, "grouped item", items.moved > 0 and (items.moved .. " move") or nil)
  end
  -- (operations are one set for every profile too when TSM stores them globally)
  local OperationsLine = short and M.IsSharedPart("operations") and SharedLine or AddLine
  OperationsLine(operations.new + #operations.replaced, "operation", ReplacedDetail(operations.replaced))
  if isAdd then
    -- (no settings line: Add writes no TSM setting and no gathering order; a source's format only comes with a new
    -- source, counted there)
  elseif short then
    -- (named: the shared settings, then the gathering order on a line of its own, since TSM keeps it per profile)
    local settingNames = M.SettingNames(changes)
    SharedLine(#settingNames, "setting", #settingNames > 0 and Names(settingNames) or nil)
    AddLine(changes.gathering and 1 or 0, "setting", "gathering order")
  else
    -- (the gathering order and the source formats each count as one setting)
    AddLine(#changes.settings.changed + (changes.gathering and 1 or 0) + (changes.formats > 0 and 1 or 0), "setting")
  end
  AddClosingLines(lines, isPreferred, isAdd, short)
  return table.concat(lines, "\n")
end

-- A newer version of the Preferred settings is out than the one applied: the line that says so (the Suite page's
-- version line, and the welcome page's TSM box, which is ticked for that reason: Panel.lua). "" when it isn't.
function M.NewerNote()
  local applied = M.db.global.applied
  if not (applied and M.NewerThanApplied()) then return "" end
  return GOLD .. ("Newer than the version you applied (%s).|r"):format(tostring(applied.date))
end
local NewerNote = M.NewerNote

-- Version line for the Preferred settings, plus notes when applied before or TSM differs
function M.InfoText()
  local preferred = ns.RTSetupData
  if type(preferred) ~= "table" then return "" end
  local text = ("Version %s (TSM %s)"):format(tostring(preferred.date), tostring(preferred.tsmVersion))
  local applied = M.db.global.applied
  if applied then
    if M.NewerThanApplied() then
      text = text .. "\n" .. NewerNote()
    else
      text = text .. GOOD .. " - applied|r"
    end
  end
  local installedDBVersion = M.DBVersion()
  if installedDBVersion and preferred.tsmDBVersion and installedDBVersion ~= preferred.tsmDBVersion then
    text = text .. "\n" .. WARN .. "Made with another TSM version: anything that doesn't fit is skipped.|r"
  end
  return text
end

-- The line under the backups dropdown, only for a backup made with another TSM version ("" otherwise: the
-- dropdown's name already says which backup and when)
local function OtherVersionLine(save)
  if not (save.tsmVersion and save.tsmVersion ~= M.TSMVersion()) then return "" end
  return WARN .. ("Other TSM version (%s): parts that don't fit are skipped.|r"):format(tostring(save.tsmVersion))
end

local OVERWRITE = "Your matching TSM custom sources, groups, operations and settings will be overwritten. Your " ..
  "current setup is backed up first.\n\nYour UI will reload."

-- What the Preferred settings' Apply asks: it says what will happen before anything does
-- (the profile gets the groups your bags show, and the items RoboTools keeps move into theirs)
local PREFERRED_ASK = ("This makes a TSM profile named \"%s\" with RoboTools' recommended pricing and posting " ..
  "rules and the " ..
  "groups your bags show, moves the items RoboTools keeps into Equipment, Quest and Keys, and switches every " ..
  "character to it.\n\nThe profile you're on now keeps its groups and operations: pick it again under TSM profile " ..
  "on this page to go back.\n\nCustom sources and TSM settings with the same names are replaced (every profile " ..
  "shares them), after a backup.\n\nYour UI will reload."):format(M.PREFERRED_PROFILE)

-- What Add to my profile's Apply asks (its title names the profile this character is on). Nothing of the player's
-- is deleted or moved; what it does take over is named (the three flag sources, a stock Base Group Auctioning).
local ADD_ASK = "This adds RoboTools' recommended pricing and posting rules and the groups your bags show to the " ..
  "TSM profile you're on. Your groups, items, operations, custom sources and TSM settings stay as they " ..
  "are; a group of yours with the same name as one of ours gets ours beside it, as \"<Name> " .. Core.Config.RT_TAG ..
  "\".\n\nOnly RoboTools' three flag sources are replaced (every profile shares them), and your Base Group gets " ..
  "our Auctioning if it uses TSM's stock one. No character changes profile. Your setup is backed up first.\n\n" ..
  "Your UI will reload."

-- The two choices, Add first (the recommended one): their names on this page's buttons and the setup panel's picks
-- (Panel.lua), and each one's ask
M.CHOICE_LABELS = { [M.MODE_ADD] = "Add to my profile", [M.MODE_FRESH] = "Start fresh" }
M.CHOICE_ORDER = { M.MODE_ADD, M.MODE_FRESH }
local CHOICE_POPUPS = { [M.MODE_ADD] = "ROBOTOOLS_RTSETUP_ADD", [M.MODE_FRESH] = "ROBOTOOLS_RTSETUP_APPLY" }

-- Add's ask names the player's groups it keeps Do Not Sell (Compare.lua's AddedFields): "" when there are none
local function DoNotSellNote()
  local setup = M.UpgradeSnapshot(ns.RTSetupData)
  local count = setup and M.Check() and M.Preview(setup, M.TargetProfile(nil, M.MODE_ADD), M.MODE_ADD).doNotSell or 0
  if count == 0 then return "" end
  return ("\n\n%s of yours %s no operations, so %s set to stay Do Not Sell when Base Group gets ours."):format(
    Plural(count, "group"), count == 1 and "has" or "have", count == 1 and "it is" or "they are")
end

-- Opens the ask for the Preferred settings' Apply by the choice (mode): Add names the profile it goes into
local function AskApply(mode)
  if mode == M.MODE_ADD then
    UI.ShowConfirm(CHOICE_POPUPS[mode], tostring(M.Profile()), DoNotSellNote() .. M.WaitingNote())
  else
    UI.ShowConfirm(CHOICE_POPUPS[M.MODE_FRESH], M.WaitingNote())
  end
end

-- Applies (backup first, M.Apply) and reloads when it worked, else says why. Runs inside a click (a confirm's
-- Accept): the reload is asked for right after the apply, and this file hides nothing first (see
-- UI.Reload). The apply itself cancels any waiting group changes, and that redraws their footers in other windows.
local function ApplyAndReload(apply)
  local ok, why = apply()
  if ok then
    Core.Sync.MarkSyncing() -- (this write is the sync: the next login takes TSM's groups as they are)
    UI.Reload()
  else
    M:Print(why)
  end
end

local GONE = "That backup isn't there anymore." -- (deleted, or pushed out by newer ones, while a popup asked)

local function CreatePopups()
  local Confirm = UI.Confirm
  -- Runs apply(popup, data); reloads when it worked, else says why. The reload comes straight away with
  -- nothing hidden first: this runs inside the confirm popup's Accept (see UI.Reload).
  local function ApplyThen(apply)
    return function(popup, data)
      ApplyAndReload(function() return apply(popup, data) end)
    end
  end
  -- (the %s is M.WaitingNote(): the group changes Apply cancels, or nothing)
  Confirm("ROBOTOOLS_RTSETUP_APPLY", "Apply " .. M.PREFERRED .. "?\n\n" .. PREFERRED_ASK .. "%s",
    ApplyThen(function() return M.Apply(nil, M.MODE_FRESH) end),
    { module = M, context = "applying the " .. M.PREFERRED })
  -- (the first %s is the profile it goes into, the second the waiting note)
  Confirm("ROBOTOOLS_RTSETUP_ADD", "Add " .. M.PREFERRED .. " to your TSM profile \"%s\"?\n\n" .. ADD_ASK .. "%s",
    ApplyThen(function() return M.Apply(nil, M.MODE_ADD) end),
    { module = M, context = "adding the " .. M.PREFERRED .. " to your TSM profile" })
  Confirm("ROBOTOOLS_RTSETUP_APPLY_IMPORT", "Apply \"%s\"?\n\n" .. OVERWRITE .. "%s",
    ApplyThen(function()
      if not M.imported then return false, "Nothing imported." end
      return M.Apply(M.imported)
    end), { module = M, context = "applying an imported TSM setup", window = function() return M.importWin end })
  -- (the second %s is RestoreNote(save): what this backup puts back, then the waiting note)
  Confirm("ROBOTOOLS_RTSETUP_RESTORE", "Restore \"%s\"?\n\n%s\n\nYour UI will reload.",
    ApplyThen(function(_, save)
      local index = M.SaveIndex(save)
      if not index then return false, GONE end
      return M.Restore(index)
    end), { module = M, context = "restoring a TSM backup" })
  -- (each popup holds the backup itself, not its spot in the list: the list can shift while the popup is up)
  Confirm("ROBOTOOLS_RTSETUP_DELETE", "Delete backup \"%s\"?", function(_, save)
    local index = M.SaveIndex(save)
    if index then M.Delete(index) else M:Print(GONE) end
    if M.page then M.page:Reload() end
  end, { accept = DELETE or "Delete", module = M, context = "deleting a TSM backup" })
  Confirm("ROBOTOOLS_RTSETUP_RENAME", "Rename backup \"%s\":", function(popup, save)
    local index = M.SaveIndex(save)
    local box = popup and popup.editBox
    if index then M.Rename(index, box and box:GetText() or "") else M:Print(GONE) end
    if M.page then M.page:Reload() end
  end, { editBox = true, module = M, context = "renaming a TSM backup" })
end

-- The import popup (its own window, not on the settings page): paste a string, Import reads it and shows
-- which setup it is and what applying it changes, then Apply (asks first, then reloads). Changing the pasted
-- text puts it back to Import.
local IMPORT_WIDTH, IMPORT_HEIGHT = 560, 440
local IMPORT_BOTTOM = 150 -- room under the paste box for the summary and the buttons
local IMPORT_MIN_HEIGHT = 320 -- the shortest its grip makes it: the paste box keeps a few lines
local IMPORT_EDGE = 12 -- the window's edge to the summary and the buttons (a text window's own margin)
local IMPORT_BUTTON_WIDTH = 100
function M.OpenImportWindow()
  if not M.importWin then
    local win = UI.TextWindow("RoboTools_RTSetupImportWindow", { width = IMPORT_WIDTH, height = IMPORT_HEIGHT,
      strata = "DIALOG", title = "Import a setup",
      hint = "Paste a setup string, then Import. Nothing changes until you apply it.",
      bottom = IMPORT_BOTTOM, minHeight = IMPORT_MIN_HEIGHT, module = M })
    M.importWin = win
    local pasteBox = win.box
    -- The summary under the paste box: the error, or which setup it is and what applying it changes
    win.status = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
    win.status:SetPoint("TOPLEFT", win, "BOTTOMLEFT", IMPORT_EDGE, IMPORT_BOTTOM - 8)
    win.status:SetPoint("RIGHT", win, "RIGHT", -(IMPORT_BUTTON_WIDTH + 30), 0) -- (stops short of the buttons)
    win.status:SetJustifyH("LEFT")
    win.status:SetJustifyV("TOP")
    win.import = UI.Button(win, IMPORT_BUTTON_WIDTH)
    win.import:SetText("Import")
    win.import:SetPoint("BOTTOMRIGHT", -IMPORT_EDGE, IMPORT_EDGE)
    win.apply = UI.Button(win, IMPORT_BUTTON_WIDTH)
    win.apply:SetText("Apply")
    win.apply:SetPoint("BOTTOM", win.import, "TOP", 0, 6)
    win.apply:Hide()
    local function BackToImport()
      win.status:SetText("")
      win.apply:Hide()
    end
    win.import:SetScript("OnClick", Core.Guard(M, "importing a setup", function()
      BackToImport()
      local ok, why = M.Import(pasteBox:GetText())
      if not ok then
        win.status:SetText(Theme.Code("negative") .. tostring(why) .. "|r")
        return
      end
      local imported = M.imported
      win.status:SetText(("Imported: %s\"%s\"|r %s%s, TSM %s|r\n"):format(GOLD, tostring(imported.label), DIM,
        tostring(imported.date), tostring(imported.tsmVersion)) .. M.PreviewText(imported))
      win.apply:Show()
      win.apply:SetEnabled(M.HasChanges(imported)) -- ("Nothing to change" always means greyed out)
    end))
    win.apply:SetScript("OnClick", Core.Guard(M, "asking before applying an imported setup", function()
      if M.imported then
        UI.ShowConfirm("ROBOTOOLS_RTSETUP_APPLY_IMPORT", tostring(M.imported.label), M.WaitingNote())
      end
    end))
    pasteBox:HookScript("OnTextChanged", function(_, typedByPlayer) if typedByPlayer then BackToImport() end end)
  end
  local win = M.importWin
  win.box:SetText("")
  win.status:SetText("")
  win.apply:Hide()
  win:Show()
  win.box:SetFocus()
  return win
end

-- RT Setup lives on the Suite's page (no page of its own), in its "TSM Sync and Backups" group: the Preferred
-- settings, then "TSM profile" and "Saved backups". M.page is the Suite's page.

-- RoboTools Preferred TSM Settings: both choices as buttons on the face (a dropdown hid the recommended
-- one), Add first and wider, Start fresh beside it; each opens its own ask. What Add changes is on the face; Start
-- fresh's preview is its button's tip. The one last applied (else Add) glows while it has something to do; when it
-- has nothing, the other one glows if it does.
local ADD_WIDTH, FRESH_WIDTH = 200, 140
local function AddPreferredSection(page, anchor)
  CreatePopups()
  M.page = page
  local info = page:Text(anchor, "", nil, -8)
  page:TipOver(info, M.PREFERRED, ("The custom sources, groups, operations and settings RoboTools recommends, in " ..
    "one click. Add to my profile puts them in the TSM profile you're on, beside your own, and changes nothing of " ..
    "yours. Start fresh puts them in a TSM profile of their own, \"%s\", and moves every character to it; the " ..
    "profile you're on keeps its groups. Your setup is backed up first."):format(M.PREFERRED_PROFILE))
  local preview = page:Text(info, "", nil, -8)
  local addButton = Options.SmallButton(page.panel, M.CHOICE_LABELS[M.MODE_ADD], ADD_WIDTH)
  addButton:SetPoint("TOPLEFT", preview, "BOTTOMLEFT", 0, -8)
  addButton:SetScript("OnClick", Core.Guard(M, "asking before adding the Preferred settings to your profile",
    function() AskApply(M.MODE_ADD) end))
  local freshButton = Options.SmallButton(page.panel, M.CHOICE_LABELS[M.MODE_FRESH], FRESH_WIDTH)
  freshButton:SetPoint("LEFT", addButton, "RIGHT", 8, 0)
  freshButton:SetScript("OnClick", Core.Guard(M, "asking before starting fresh with the Preferred settings",
    function() AskApply(M.MODE_FRESH) end))
  UI.AddTip(freshButton, { kind = "preview", module = M, context = "previewing Start fresh",
    title = ("Start fresh in a new profile, \"%s\""):format(M.PREFERRED_PROFILE),
    text = function() return M.PreviewText(nil, false, M.MODE_FRESH) end })
  page.addButton, page.freshButton, page.info, page.preview = addButton, freshButton, info, preview
  page:Loader(function()
    info:SetText(M.InfoText())
    local can = { [M.MODE_ADD] = M.HasChanges(nil, M.MODE_ADD), [M.MODE_FRESH] = M.HasChanges(nil, M.MODE_FRESH) }
    -- (a greyed button shows no tip, so Start fresh's one line, "Already applied" and where to switch, goes on the
    -- face while it has nothing to do)
    local text = M.PreviewText(nil, false, M.MODE_ADD)
    if not can[M.MODE_FRESH] then
      text = text .. "\n" .. M.CHOICE_LABELS[M.MODE_FRESH] .. ": " .. M.PreviewText(nil, false, M.MODE_FRESH)
    end
    preview:SetText(text)
    addButton:SetEnabled(can[M.MODE_ADD])
    freshButton:SetEnabled(can[M.MODE_FRESH])
    -- (a glow says "do this first", like a setup step still to do: on one button at most)
    local first = M.Choice()
    local glowing = can[first] and first or (can[M.MODE_ADD] and M.MODE_ADD) or (can[M.MODE_FRESH] and M.MODE_FRESH)
    Options.Glow(addButton, glowing == M.MODE_ADD)
    Options.Glow(freshButton, glowing == M.MODE_FRESH)
  end)
  return addButton
end

-- The Suite page's "TSM profile" section: the profile every character on the account uses (Apply sets it; picking
-- one here switches you now). Returns its label, which Export and Import sit under.
local function AddProfileSection(page, anchor)
  anchor = page:Header(anchor, "TSM profile")
  local profileLabel = Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "text")
  profileLabel:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -16)
  profileLabel:SetText("Every character uses")
  page:TipOver(profileLabel, nil, "Select the TSM profile all characters should use.")
  -- (the dropdown hands back "" for Off: a dropdown entry's value can't be nil)
  local profileDropdown, refreshProfile = Options.Dropdown(page.panel, PROFILE_LIST_WIDTH, PROFILE_OFF,
    function()
      local entries = { { text = PROFILE_OFF, value = "" } }
      for _, name in ipairs(M.TSMProfiles()) do entries[#entries + 1] = { text = name, value = name } end
      return entries
    end,
    function(profile) return profile == (M.AccountProfile() or "") end,
    Core.Guard(M, "picking the account's TSM profile", function(profile)
      M.SetAccountProfile(profile)
      if profile == "" then
        M:Print("Each character keeps its own TSM profile.")
      else
        -- (one line: this character's own switch is said by this one, not by a second)
        M:Print(("Every character on this account now uses TSM profile \"%s\"."):format(profile))
        M.KeepAccountProfile(true)
      end
      page:Reload()
    end))
  profileDropdown:SetPoint("LEFT", profileLabel, "RIGHT", 8, 0)
  page.profileLabel, page.profilePick = profileLabel, profileDropdown
  page:Loader(refreshProfile)
  return profileLabel
end

-- What a setup string and a backup hold, in a tip's few words
local SETUP_PARTS = "your TSM custom sources, groups, operations and settings."

-- Export and Import, under the TSM profile, each in a window of its own (nothing about them stays on the page).
-- Returns the Export button, which the backups sit under.
local function AddShareButtons(page, profileLabel)
  local exportButton = Options.SmallButton(page.panel, "Export my setup", 160)
  -- (-16: room for the profile dropdown beside the label, which is taller than it)
  exportButton:SetPoint("TOPLEFT", profileLabel, "BOTTOMLEFT", 0, -16)
  Options.AddTip(exportButton, nil, "Create an export string for sharing.\nShared: " .. SETUP_PARTS, M)
  exportButton:SetScript("OnClick", Core.Guard(M, "exporting your TSM setup", function()
    local text, why = M.Export()
    if not text then
      M:Print(why)
      return
    end
    UI.OpenCopyWindow(("Your TSM setup (%s)"):format(M.Profile() or "TSM"), text)
  end))
  local importButton = Options.SmallButton(page.panel, "Import a setup", 160)
  importButton:SetPoint("LEFT", exportButton, "RIGHT", 8, 0)
  importButton:SetScript("OnClick", Core.Guard(M, "opening the import box", function() M.OpenImportWindow() end))
  Options.AddTip(importButton, nil, "Paste an export string from another user.", M)
  page.exportButton, page.importButton = exportButton, importButton
  return exportButton
end

local function Saves() return M.db.global.saves end

-- What Restore's ask says a backup puts back: the TSM setup and the RoboTools settings, or only the TSM setup for
-- one made before backups held settings; then the group changes it cancels, if any
local RESTORE_BOTH = "Your TSM setup and RoboTools settings go back to this backup. Your current setup is backed "
  .. "up first."
local RESTORE_TSM_ONLY = "Your TSM setup goes back to this backup. It was made before backups held RoboTools "
  .. "settings, so those stay as they are. Your current setup is backed up first."
-- (a backup made on another TSM profile, like the one before a Start fresh, goes back into the one in use: said)
local RESTORE_OTHER_PROFILE = "\n\nMade on TSM profile \"%s\": its groups go back into \"%s\", the profile you're " ..
  "on now. To restore them there, switch to it under TSM profile first."
local function RestoreNote(save)
  local otherProfile = M.BackupFromOtherProfile(save)
  local otherLine = otherProfile and RESTORE_OTHER_PROFILE:format(otherProfile, tostring(M.Profile())) or ""
  return (M.HoldsSettings(save) and RESTORE_BOTH or RESTORE_TSM_ONLY) .. otherLine .. M.WaitingNote()
end

-- Restore / Rename / Delete: each asks first (its popup), then acts on the picked backup. note(save) = the ask's
-- second line (default: the waiting note)
local BACKUP_ACTIONS = {
  { key = "restore", label = "Restore", popup = "ROBOTOOLS_RTSETUP_RESTORE", note = RestoreNote },
  { key = "rename", label = "Rename", popup = "ROBOTOOLS_RTSETUP_RENAME" },
  { key = "delete", label = "Delete", popup = "ROBOTOOLS_RTSETUP_DELETE" },
}

-- The "Saved backups" section: its note (TSM updated since the last backup, or none yet), the dropdown (newest
-- first, the one in use marked) with Restore / Rename / Delete beside it, a line for a backup made with another
-- TSM version, and "Back up my setup now" at the bottom. page.backupIndex = which of the saves is picked,
-- page.activeBackup = which one TSM matches now (worked out at each redraw).
local function AddBackupList(page, anchor)
  -- (-24: room for the Export button above)
  local header = page:Header(anchor, "Saved backups", -24)
  page.backupLabel = header
  page.savesNote = page:Text(header, "", nil, -8)
  page.backupIndex = 1 -- (a new backup lands at 1)
  local backupDropdown, refreshBackupDropdown = Options.Dropdown(page.panel, BACKUP_LIST_WIDTH, "",
    function()
      local entries = {}
      for index, save in ipairs(Saves()) do entries[index] = { text = M.BackupName(save, index), value = index } end
      return Options.MarkActive(entries, function(index) return index == page.activeBackup end)
    end,
    function(index) return index == page.backupIndex end,
    function(index) page.PickBackup(index) end)
  backupDropdown:SetPoint("TOPLEFT", page.savesNote, "BOTTOMLEFT", 0, -8)
  local actionButtons, leftNeighbor = {}, backupDropdown -- (each button sits right of the one before it)
  for _, action in ipairs(BACKUP_ACTIONS) do
    local button = Options.SmallButton(page.panel, action.label, BACKUP_BUTTON_WIDTH)
    button:SetPoint("LEFT", leftNeighbor, "RIGHT", leftNeighbor == backupDropdown and 8 or 4, 0)
    button:SetScript("OnClick", Core.Guard(M, "asking about a TSM backup", function()
      local save = Saves()[page.backupIndex]
      if save then
        local note = action.note and action.note(save) or M.WaitingNote()
        UI.ShowConfirm(action.popup, M.BackupName(save, page.backupIndex), note, save)
      end
    end))
    actionButtons[action.key], leftNeighbor = button, button
  end
  local versionLine = Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "text")
  versionLine:SetPoint("TOPLEFT", backupDropdown, "BOTTOMLEFT", 0, -6)
  versionLine:SetWidth(600)
  versionLine:SetJustifyH("LEFT")
  local backupButton = Options.SmallButton(page.panel, "Back up my setup now", 200)
  Options.AddTip(backupButton, nil, "Creates a saved backup of: " .. SETUP_PARTS, M)
  backupButton:SetScript("OnClick", Core.Guard(M, "backing up your TSM setup", function()
    local ok, why = M.Check()
    if not ok then
      M:Print(why)
      return
    end
    M.Save()
    page.backupIndex = 1 -- (the one just made)
    page:Reload()
  end))
  page.backupPick, page.backupButtons, page.backupLine = backupDropdown, actionButtons, versionLine
  page.refreshBackupPick, page.backupButton = refreshBackupDropdown, backupButton
end

-- Redraws the picked backup: the dropdown, the three buttons and the other-version line, or none of them when there
-- is no backup. Back up sits under the last thing shown.
local function RefreshPickedBackup(page)
  local saves = Saves()
  page.backupIndex = math.max(1, math.min(page.backupIndex, #saves))
  local save = saves[page.backupIndex]
  local hasBackup = save ~= nil
  page.backupPick:SetShown(hasBackup)
  for _, button in pairs(page.backupButtons) do button:SetShown(hasBackup) end
  local versionLine = save and OtherVersionLine(save) or ""
  page.backupLine:SetShown(versionLine ~= "")
  page.backupLine:SetText(versionLine)
  page.refreshBackupPick()
  local above = versionLine ~= "" and page.backupLine or (hasBackup and page.backupPick or page.savesNote)
  page.backupButton:ClearAllPoints()
  page.backupButton:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -10)
end

-- After the Preferred settings, in the same group: TSM profile (one for every character) with Export and Import,
-- then Saved backups. Returns where the section ends (under Back up).
local function AddShareAndBackupSections(page, anchor)
  local profileLabel = AddProfileSection(page, anchor)
  local exportButton = AddShareButtons(page, profileLabel)
  AddBackupList(page, exportButton)
  page.backupsEnd = page:Marker(page.backupButton)
  function page.PickBackup(index)
    page.backupIndex = index
    RefreshPickedBackup(page)
  end
  function page.PickedBackup() return page.backupIndex end
  page:Loader(function()
    local lines = {}
    local versionAtLastBackup = M.TSMChangedSince()
    if versionAtLastBackup then
      lines[#lines + 1] = WARN .. ("TSM updated since your last backup (was %s). Check your setup.|r")
        :format(versionAtLastBackup)
    end
    if #Saves() == 0 then lines[#lines + 1] = "No backups yet." end
    page.savesNote:SetText(table.concat(lines, "\n"))
    page.activeBackup = M.ActiveSaveIndex()
    RefreshPickedBackup(page)
  end)
  return page.backupsEnd
end

S.AddPageSection("start", M, AddPreferredSection)

-- Getting started step on the Suite page: done once TSM's App Helper is loaded. The button shows where to get it,
-- in a window you can copy from.
S.AddSetupStep(M, "Get the TSM Desktop App (App Helper)", M.HasAppHelper, function()
  UI.OpenCopyWindow("TSM Desktop App", M.APP_HELPER_TEXT .. "\n\nhttps://tradeskillmaster.com")
end, 1)
S.AddPageSection("main", M, AddShareAndBackupSections)
