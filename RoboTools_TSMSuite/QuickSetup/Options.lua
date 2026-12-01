-- Quick Setup: its parts of the Suite's page (it has no page of its own). RoboTools Preferred TSM Settings
-- (what Apply changes, then Apply) under Getting started; then Share (export / import a setup) and Backups
-- (a dropdown of them, with Restore / Rename / Delete). Apply and Restore ask first, then reload the UI. Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.QuickSetup, ns.Suite
local Options = Core.Options

local GOLD, DIM, WARN, ERR = Options.Code("key"), Options.Code("dim"), Options.Code("warn"), Options.Code("bad")
local MAX_NAMES = 3 -- replaced names shown inline before "+N more"
local BACKUP_LIST_WIDTH = 340 -- the backups dropdown
local BACKUP_BUTTON_WIDTH = 70 -- Restore / Rename / Delete beside it

local function Plural(n, one, many)
  return ("%d %s"):format(n, n == 1 and one or (many or one .. "s"))
end

local function Names(list)
  local shown = {}
  for i = 1, math.min(#list, MAX_NAMES) do shown[i] = list[i] end
  local text = table.concat(shown, ", ")
  if #list > MAX_NAMES then text = text .. (" +%d more"):format(#list - MAX_NAMES) end
  return text
end

-- What applying a setup changes, as a short list: the Preferred settings (no snap given) or an imported one
function M.PreviewText(snap)
  local data = M.UpgradeSnapshot(snap or ns.QuickSetupData)
  if not data then return ERR .. "This setup can't be read by this version.|r" end
  local ok, why = M.Check()
  if not ok then return ERR .. why .. "|r" end
  local p = M.Preview(data)
  if p.total == 0 then return "Already applied. Nothing to change." end
  local lines = { GOLD .. "Will change:|r" }
  local function Line(n, what, detail)
    if n > 0 then lines[#lines + 1] = "- " .. Plural(n, what) .. (detail and (DIM .. " (" .. detail .. ")|r") or "") end
  end
  local function Replaced(new, replaced)
    if #replaced == 0 then return nil end
    return ("%d replace%s yours: %s"):format(#replaced, #replaced == 1 and "s" or "", Names(replaced))
  end
  Line(p.sources.new + #p.sources.replaced, "custom source", Replaced(p.sources.new, p.sources.replaced))
  Line(p.groups.new, "new group")
  Line(p.items.new + p.items.moved, "grouped item", p.items.moved > 0 and (p.items.moved .. " move") or nil)
  Line(p.operations.new + #p.operations.replaced, "operation", Replaced(p.operations.new, p.operations.replaced))
  Line(#p.settings.changed + (p.gathering and 1 or 0) + (p.formats > 0 and 1 or 0), "setting")
  lines[#lines + 1] = DIM .. "Your other sources, groups and operations stay.|r"
  return table.concat(lines, "\n")
end

-- Version line for the Preferred settings, plus notes when applied before or TSM differs
function M.InfoText()
  local data = ns.QuickSetupData
  if type(data) ~= "table" then return "" end
  local text = ("Version %s (TSM %s)"):format(tostring(data.date), tostring(data.tsmVersion))
  local applied = M.db.global.applied
  if applied then
    if applied.date ~= data.date then
      text = text .. "\n" .. GOLD .. ("Newer than the version you applied (%s).|r"):format(tostring(applied.date))
    else
      text = text .. DIM .. " - applied|r"
    end
  end
  local mine = M.DBVersion()
  if mine and data.tsmDBVersion and mine ~= data.tsmDBVersion then
    text = text .. "\n" .. WARN .. "Made with another TSM version: anything that doesn't fit is skipped.|r"
  end
  return text
end

local function BackupLine(save)
  local text = ("%s  %s%s, TSM %s|r"):format(tostring(save.label), DIM, tostring(save.date), tostring(save.tsmVersion))
  if save.tsmVersion and save.tsmVersion ~= M.TSMVersion() then
    text = text .. "\n" .. WARN .. "Other TSM version: parts that don't fit are skipped.|r"
  end
  return text
end

local OVERWRITE = "Your matching TSM custom sources, groups, operations and settings will be overwritten. Your " ..
  "current setup is backed up first.\n\nYour UI will reload."

local function Popups()
  local Confirm = Core.UI.Confirm
  -- Runs apply(popup, data); reloads when it worked, else says why
  local function ApplyThen(apply)
    return function(popup, data)
      local ok, why = apply(popup, data)
      if ok then Core.UI.Reload() else M:Print(why) end
    end
  end
  Confirm("ROBOTOOLS_QS_APPLY", "Apply RoboTools Preferred TSM Settings?\n\n" .. OVERWRITE,
    ApplyThen(function() return M.Apply() end),
    { module = M, context = "applying the RoboTools Preferred TSM Settings" })
  Confirm("ROBOTOOLS_QS_APPLY_IMPORT", "Apply \"%s\"?\n\n" .. OVERWRITE,
    ApplyThen(function()
      if not M.imported then return false, "Nothing imported." end
      return M.Apply(M.imported)
    end), { module = M, context = "applying an imported TSM setup" })
  Confirm("ROBOTOOLS_QS_RESTORE", "Restore \"%s\"?\n\nYour TSM setup will be overwritten with this backup. Your "
    .. "current setup is backed up first.\n\nYour UI will reload.",
    ApplyThen(function(_, index) return M.Restore(index) end), { module = M, context = "restoring a TSM backup" })
  Confirm("ROBOTOOLS_QS_DELETE", "Delete backup \"%s\"?", function(_, index)
    M.Delete(index)
    if M.page then M.page:Reload() end
  end, { accept = DELETE or "Delete", module = M, context = "deleting a TSM backup" })
  Confirm("ROBOTOOLS_QS_RENAME", "Rename backup \"%s\":", function(popup, index)
    local box = popup and (popup.editBox or popup.EditBox)
    M.Rename(index, box and box:GetText() or "")
    if M.page then M.page:Reload() end
  end, { editBox = true, module = M, context = "renaming a TSM backup" })
end

-- The paste box for importing: the core's text window, with Import and a status line under the box
local importWin
function M.ShowImportWindow()
  local UI, Theme = Core.UI, Core.Theme
  if not importWin then
    importWin = UI.TextWindow("RoboToolsQuickSetupImport", { width = 560, height = 340, strata = "DIALOG",
      title = "Import a setup", hint = "Paste a Quick Setup string, then Import. Nothing changes until you apply it.",
      bottom = 48, module = M })
    local w, box = importWin, importWin.box
    w.status = Theme.Text(w:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
    w.status:SetPoint("BOTTOMLEFT", 12, 16)
    w.status:SetPoint("RIGHT", w, "RIGHT", -130, 0)
    w.status:SetJustifyH("LEFT")
    w.import = UI.Button(w, 100)
    w.import:SetText("Import")
    w.import:SetPoint("BOTTOMRIGHT", -12, 12)
    w.import:SetScript("OnClick", Core.Guard(M, "importing a setup", function()
      local ok, why = M.Import(box:GetText())
      if ok then
        w:Hide()
        if M.page then M.page:Reload() end
      else
        w.status:SetText(Theme.Code("negative") .. tostring(why) .. "|r")
      end
    end))
    M.importWin = w
  end
  importWin.box:SetText("")
  importWin.status:SetText("")
  importWin:Show()
  importWin.box:SetFocus()
  return importWin
end

-- Quick Setup lives on the Suite's page (no page of its own): the Preferred settings under Getting started,
-- then Share and Backups. M.page is the Suite's page.

-- Getting started: RoboTools Preferred TSM Settings (what Apply changes, then Apply)
local function BuildPreferred(page, anchor)
  Popups()
  M.page = page
  local info = page:Text(anchor, "", nil, -8)
  page:TipOver(info, "RoboTools Preferred TSM Settings", "Custom sources, groups, operations and settings from " ..
    "the guide, in one click. Your matching TSM setup is backed up first, then replaced.")
  local preview = page:Text(info, "", nil, -6)
  local applyBtn = Options.SmallButton(page.panel, "Apply RoboTools Preferred TSM Settings", 290)
  applyBtn:SetPoint("TOPLEFT", preview, "BOTTOMLEFT", 0, -8)
  applyBtn:SetScript("OnClick", function() StaticPopup_Show("ROBOTOOLS_QS_APPLY") end)
  page.applyBtn, page.info, page.preview = applyBtn, info, preview
  page:Loader(function()
    info:SetText(M.InfoText())
    preview:SetText(M.PreviewText())
    local data = M.UpgradeSnapshot(ns.QuickSetupData)
    applyBtn:SetEnabled(data ~= nil and M.Check() and M.Preview(data).total > 0)
  end)
  return applyBtn
end

-- After Getting started: Share (export / import a setup), Backups
local function BuildShareAndBackups(page, anchor)
  -- Share
  anchor = page:Header(anchor, "Share")
  local exportBtn = Options.SmallButton(page.panel, "Export my setup", 160)
  exportBtn:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
  Options.AddTip(exportBtn, "Export my setup", "Your TSM setup as a string to copy and send to a friend.")
  exportBtn:SetScript("OnClick", Core.Guard(M, "exporting your TSM setup", function()
    local text, why = M.Export()
    if not text then
      M:Print(why)
      return
    end
    Core.UI.ShowCopyWindow(("Your TSM setup (%s)"):format(M.Profile() or "TSM"), text)
  end))
  local importBtn = Options.SmallButton(page.panel, "Import a setup", 160)
  importBtn:SetPoint("LEFT", exportBtn, "RIGHT", 8, 0)
  importBtn:SetScript("OnClick", Core.Guard(M, "opening the import box", function() M.ShowImportWindow() end))
  Options.AddTip(importBtn, "Import a setup", "Paste a setup string from a friend. You see what it changes before applying.")
  page.exportBtn, page.importBtn = exportBtn, importBtn
  local imported = page:Text(exportBtn, "", nil, -10)
  page.imported = imported
  local applyImport = Options.SmallButton(page.panel, "Apply imported setup", 200)
  applyImport:SetPoint("TOPLEFT", imported, "BOTTOMLEFT", 0, -10)
  applyImport:SetScript("OnClick", function()
    if M.imported then StaticPopup_Show("ROBOTOOLS_QS_APPLY_IMPORT", tostring(M.imported.label)) end
  end)
  page.applyImport = applyImport
  -- (the rest of the page sits under whatever of this is shown)
  local shareEnd = CreateFrame("Frame", nil, page.panel)
  shareEnd:SetSize(1, 1)
  page:Loader(function()
    local snap = M.imported
    applyImport:SetShown(snap ~= nil)
    shareEnd:ClearAllPoints()
    if not snap then
      imported:SetText("")
      shareEnd:SetPoint("TOPLEFT", exportBtn, "BOTTOMLEFT", 0, 0)
      return
    end
    shareEnd:SetPoint("TOPLEFT", applyImport, "BOTTOMLEFT", 0, 0)
    imported:SetText(("Imported: %s\"%s\"|r %s%s, TSM %s|r\n"):format(GOLD, tostring(snap.label), DIM,
      tostring(snap.date), tostring(snap.tsmVersion)) .. M.PreviewText(snap))
    applyImport:SetEnabled(M.Check() and M.Preview(snap).total > 0)
  end)

  -- Backups
  anchor = page:Header(shareEnd, "Backups")
  local backupsNote = page:Text(anchor, "", nil, -6)
  page.savesNote = backupsNote
  local backupBtn = Options.SmallButton(page.panel, "Back up my setup now", 200)
  backupBtn:SetPoint("TOPLEFT", backupsNote, "BOTTOMLEFT", 0, -8)
  Options.AddTip(backupBtn, "Back up my setup now", ("Apply and Restore also back up your current setup first. " ..
    "Keeps the last %d."):format(M.MAX_SAVES))
  backupBtn:SetScript("OnClick", Core.Guard(M, "backing up your TSM setup", function()
    local ok, why = M.Check()
    if not ok then
      M:Print(why)
      return
    end
    M.Save()
    page:Reload()
  end))
  page.saveSetupBtn = backupBtn
  -- The backups: pick one in the dropdown (newest first), then Restore / Rename / Delete act on it. Its
  -- full line (name, date, TSM version) shows underneath.
  local picked = 1 -- index into the saves; a new backup lands at 1
  local function Saves() return M.db.global.saves end
  local pickDD, pickUpdate, ddX = Options.ProfileDropdown(page.panel, BACKUP_LIST_WIDTH, "",
    function()
      local list = {}
      for i, save in ipairs(Saves()) do
        list[i] = { text = ("%s  (%s)"):format(tostring(save.label), tostring(save.date)), value = i }
      end
      return list
    end,
    function(i) return i == picked end,
    function(i) page.PickBackup(i) end)
  pickDD:SetPoint("TOPLEFT", backupBtn, "BOTTOMLEFT", ddX, -10)
  local buttons, prev = {}, pickDD
  for _, act in ipairs({ { "restore", "Restore", "ROBOTOOLS_QS_RESTORE" }, { "rename", "Rename", "ROBOTOOLS_QS_RENAME" },
    { "delete", "Delete", "ROBOTOOLS_QS_DELETE" } }) do
    local b = Options.SmallButton(page.panel, act[2], BACKUP_BUTTON_WIDTH)
    b:SetPoint("LEFT", prev, "RIGHT", prev == pickDD and 8 or 4, 0)
    b:SetScript("OnClick", function()
      local save = Saves()[picked]
      if save then StaticPopup_Show(act[3], tostring(save.label), nil, picked) end
    end)
    buttons[act[1]], prev = b, b
  end
  local pickedLine = page.panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  pickedLine:SetPoint("TOPLEFT", backupBtn, "BOTTOMLEFT", 0, -42)
  pickedLine:SetWidth(600)
  pickedLine:SetJustifyH("LEFT")
  page.backupPick, page.backupButtons, page.backupLine = pickDD, buttons, pickedLine
  local backupsEnd = CreateFrame("Frame", nil, page.panel)
  backupsEnd:SetSize(1, 1)
  local function ShowPicked()
    local saves = Saves()
    picked = math.max(1, math.min(picked, #saves))
    local save = saves[picked]
    pickDD:SetShown(save ~= nil)
    for _, b in pairs(buttons) do b:SetShown(save ~= nil) end
    pickedLine:SetShown(save ~= nil)
    pickedLine:SetText(save and BackupLine(save) or "")
    pickUpdate()
    backupsEnd:ClearAllPoints()
    backupsEnd:SetPoint("TOPLEFT", save and pickedLine or backupBtn, "BOTTOMLEFT", 0, 0)
  end
  function page.PickBackup(i)
    picked = i
    ShowPicked()
  end
  function page.PickedBackup() return picked end
  backupBtn:HookScript("OnClick", function() page.PickBackup(1) end) -- (the one just made)
  page:Loader(function()
    local lines = {}
    local was = M.TSMChangedSince()
    if was then lines[#lines + 1] = WARN .. ("TSM updated since your last backup (was %s). Check your setup.|r"):format(was) end
    if #Saves() == 0 then lines[#lines + 1] = "No backups yet." end
    backupsNote:SetText(table.concat(lines, "\n"))
    ShowPicked()
  end)
  return backupsEnd
end

S.AddPageSection("start", M, BuildPreferred)
S.AddPageSection("main", M, BuildShareAndBackups)
