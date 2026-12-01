-- Quick Setup: its parts of the Suite's page (it has no page of its own). RoboTools Preferred TSM Settings
-- (what Apply changes, then Apply) under Getting started; then Share (export / import a setup) and Backups
-- (Restore / Rename / Delete). Apply and Restore ask first, then reload the UI. Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.QuickSetup, ns.Suite
local Options = Core.Options

local GOLD, DIM, WARN, ERR = "|cffffd100", "|cff999999", "|cffffb020", "|cffff6060"
local MAX_NAMES = 3 -- replaced names shown inline before "+N more"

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

local function Count(t)
  local n = 0
  for _ in pairs(t or {}) do n = n + 1 end
  return n
end

-- What applying a setup changes, as a short list: the Preferred settings (no snap given) or an imported one
function M.PreviewText(snap)
  local data = M.UpgradeSnapshot(snap or ns.QuickSetupData)
  if not data then return ERR .. "This setup can't be read by this version.|r" end
  local ok, why = M.Check()
  if not ok then return ERR .. why .. "|r" end
  local p = M.Preview(data)
  if p.total == 0 then return "Already applied. Nothing to change." end
  local f = data.fields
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
  local function Popup(name, text, accept, fn)
    StaticPopupDialogs[name] = {
      text = text, button1 = accept or ACCEPT, button2 = CANCEL, timeout = 0, whileDead = true, hideOnEscape = true,
      OnAccept = fn,
    }
  end
  local function ApplyThen(what, apply)
    return function(...)
      local args = { ... }
      Core.SafeCall(M, what, function()
        local ok, why = apply(unpack(args))
        if ok then ReloadUI() else M:Print(why) end
      end)
    end
  end
  Popup("ROBOTOOLS_QS_APPLY", "Apply RoboTools Preferred TSM Settings?\n\n" .. OVERWRITE, nil,
    ApplyThen("applying the RoboTools Preferred TSM Settings", function() return M.Apply() end))
  Popup("ROBOTOOLS_QS_APPLY_IMPORT", "Apply \"%s\"?\n\n" .. OVERWRITE, nil,
    ApplyThen("applying an imported TSM setup", function()
      if not M.imported then return false, "Nothing imported." end
      return M.Apply(M.imported)
    end))
  Popup("ROBOTOOLS_QS_RESTORE", "Restore \"%s\"?\n\nYour TSM setup will be overwritten with this backup. Your current "
    .. "setup is backed up first.\n\nYour UI will reload.", nil,
    ApplyThen("restoring a TSM backup", function(_, index) return M.Restore(index) end))
  Popup("ROBOTOOLS_QS_DELETE", "Delete backup \"%s\"?", DELETE or "Delete", function(_, index)
    Core.SafeCall(M, "deleting a TSM backup", function()
      M.Delete(index)
      if M.page then M.page:Reload() end
    end)
  end)
  Popup("ROBOTOOLS_QS_RENAME", "Rename backup \"%s\":", nil, function(self, index)
    Core.SafeCall(M, "renaming a TSM backup", function()
      local box = self and (self.editBox or self.EditBox)
      M.Rename(index, box and box:GetText() or "")
      if M.page then M.page:Reload() end
    end)
  end)
  StaticPopupDialogs.ROBOTOOLS_QS_RENAME.hasEditBox = true
end

-- The paste box for importing: a themed window with a multi-line box, Import and a status line
local importWin
function M.ShowImportWindow()
  local UI, Theme = Core.UI, Core.Theme
  if not importWin then
    importWin = CreateFrame("Frame", "RoboToolsQuickSetupImport", UIParent, UI.BACKDROP_TEMPLATE)
    local w = importWin
    w:SetSize(560, 340)
    w:SetPoint("CENTER")
    w:SetFrameStrata("DIALOG")
    w:EnableMouse(true)
    w:SetMovable(true)
    w:RegisterForDrag("LeftButton")
    w:SetScript("OnDragStart", w.StartMoving)
    w:SetScript("OnDragStop", w.StopMovingOrSizing)
    UI.Box(w, 0.97, "bg", "border", 6)
    if UISpecialFrames then table.insert(UISpecialFrames, "RoboToolsQuickSetupImport") end -- Esc closes it
    w.title = Theme.Text(w:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
    w.title:SetPoint("TOPLEFT", 12, -10)
    w.title:SetText("Import a setup")
    local close = CreateFrame("Button", nil, w, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 0, 0)
    local hint = Theme.Text(w:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
    hint:SetPoint("TOPLEFT", w.title, "BOTTOMLEFT", 0, -6)
    hint:SetText("Paste a Quick Setup string, then Import. Nothing changes until you apply it.")
    local scroll = CreateFrame("ScrollFrame", nil, w, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 12, -48)
    scroll:SetPoint("BOTTOMRIGHT", -32, 48)
    local box = CreateFrame("EditBox", nil, scroll)
    box:SetMultiLine(true)
    box:SetAutoFocus(false)
    box:SetMaxLetters(0)
    box:SetFontObject("ChatFontNormal")
    box:SetWidth(500)
    box:SetScript("OnEscapePressed", function() w:Hide() end)
    scroll:SetScrollChild(box)
    w.box = box
    w.status = w:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    w.status:SetPoint("BOTTOMLEFT", 12, 16)
    w.status:SetPoint("RIGHT", w, "RIGHT", -130, 0)
    w.status:SetJustifyH("LEFT")
    w.import = UI.Button(w, 100, 24)
    w.import:SetText("Import")
    w.import:SetPoint("BOTTOMRIGHT", -12, 12)
    w.import:SetScript("OnClick", Core.Guard(M, "importing a setup", function()
      local ok, why = M.Import(box:GetText())
      if ok then
        w:Hide()
        if M.page then M.page:Reload() end
      else
        w.status:SetText(ERR .. tostring(why) .. "|r")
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
  local rows, prev = {}, backupBtn
  for i = 1, M.MAX_SAVES do
    local row = CreateFrame("Frame", nil, page.panel)
    row:SetSize(600, 34)
    row:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, i == 1 and -12 or -4)
    row.text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    row.text:SetPoint("TOPLEFT", 0, -2)
    row.text:SetWidth(360)
    row.text:SetJustifyH("LEFT")
    row.restore = Options.SmallButton(row, "Restore", 70)
    row.restore:SetPoint("TOPLEFT", row, "TOPLEFT", 370, 2)
    row.rename = Options.SmallButton(row, "Rename", 70)
    row.rename:SetPoint("LEFT", row.restore, "RIGHT", 4, 0)
    row.delete = Options.SmallButton(row, "Delete", 70)
    row.delete:SetPoint("LEFT", row.rename, "RIGHT", 4, 0)
    local function Show(popup)
      return function()
        local save = M.db.global.saves[i]
        if save then StaticPopup_Show(popup, tostring(save.label), nil, i) end
      end
    end
    row.restore:SetScript("OnClick", Show("ROBOTOOLS_QS_RESTORE"))
    row.rename:SetScript("OnClick", Show("ROBOTOOLS_QS_RENAME"))
    row.delete:SetScript("OnClick", Show("ROBOTOOLS_QS_DELETE"))
    rows[i], prev = row, row
  end
  page.saveRows = rows
  local backupsEnd = CreateFrame("Frame", nil, page.panel)
  backupsEnd:SetSize(1, 1)
  page:Loader(function()
    local saves = M.db.global.saves
    local lines = {}
    local was = M.TSMChangedSince()
    if was then lines[#lines + 1] = WARN .. ("TSM updated since your last backup (was %s). Check your setup.|r"):format(was) end
    if #saves == 0 then lines[#lines + 1] = "No backups yet." end
    backupsNote:SetText(table.concat(lines, "\n"))
    local last = backupBtn
    for i, row in ipairs(rows) do
      local save = saves[i]
      row:SetShown(save ~= nil)
      if save then
        row.text:SetText(BackupLine(save))
        last = row
      end
    end
    backupsEnd:ClearAllPoints()
    backupsEnd:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, 0)
  end)
  return backupsEnd
end

S.AddPageSection("start", M, BuildPreferred)
S.AddPageSection("main", M, BuildShareAndBackups)
