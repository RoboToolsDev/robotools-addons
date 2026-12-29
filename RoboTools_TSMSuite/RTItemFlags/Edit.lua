--- RT Item Flags: names, cells, running, saving and undo

local _, ns = ...
local TSM, Prices, Backups = ns.Core.TSM, ns.Core.Prices, ns.Core.Backups
local M, Lang = ns.RTItemFlags, ns.Core.Logic.Lang
local UVAR_PREFIX = Lang.UVAR_PREFIX
local SOURCES = Backups.SOURCES
local COPY_PREFIX = "my" -- a copy is named my<name>
local COPY_SUFFIXES = "abcdefghijklmnopqrstuvwxyz" -- tried one by one when that's taken (TSM names are letters only)
local MAX_UNDO = 10 -- backups kept for Undo last save
local NOTHING_TO_UNDO = "There's nothing to undo."

--- Names

-- Read once a session
local builtIns

--- Get TSM's built-in source names. No other price provider's: a source here is written into TSM
function M.GetBuiltIns()
  if not builtIns then
    builtIns = {}
    for _, source in ipairs(Prices.GetSourceList(true)) do
      builtIns[source.key:lower()] = true
    end
  end

  return builtIns
end

--- Find what a name in a cell means: a source, a draft, a TSM built-in, or the uvar it's short for
function M.Resolve(name)
  local sources = M.GetSources()
  if sources[name] or M.drafts[name] or M.GetBuiltIns()[name] then
    return name
  end

  local uvar = UVAR_PREFIX .. name
  if sources[uvar] then
    return uvar
  end
end

--- Get a uvar's name without its prefix, or nil when that means something else
function M.Rename(name)
  if not Lang.IsUvar(name) or #name <= #UVAR_PREFIX then
    return nil
  end

  local shortName = name:sub(#UVAR_PREFIX + 1)
  if M.GetSources()[shortName] or M.GetBuiltIns()[shortName] or Lang.FUNCTIONS[shortName] then
    return nil
  end

  return shortName
end

--- Check a new source's name: returns the TSM name, or nil and why not
function M.CheckNewName(name)
  local typedName = Lang.Trim(name or "")
  if typedName == "" then
    return nil, "type a name"
  end

  local tsmName, reason = Lang.ConvertToTSMName(typedName)
  if not tsmName then
    return nil, reason
  end

  if M.GetSources()[tsmName] or M.drafts[tsmName] then
    return nil, ("%s already exists"):format(tsmName)
  end

  if M.GetBuiltIns()[tsmName] or Lang.FUNCTIONS[tsmName] then
    return nil, ("%s is TSM's own name"):format(tsmName)
  end

  return tsmName
end

--- The notebook: a cell of Python per source, and Run

--- List the uvars a source reads, each before what uses it
function M.GetUvars(name)
  local sources, order, seenNames = M.GetSources(), {}, {}
  local function VisitSource(currentName)
    if seenNames[currentName] then
      return
    end

    seenNames[currentName] = true
    local text = sources[currentName]
    local entry = text and M.ParseTree(text)
    if not (entry and entry.tree) then
      return
    end

    for dependency in pairs(Lang.CollectNames(entry.tree)) do
      if Lang.IsUvar(dependency) and sources[dependency] then
        VisitSource(dependency)
      end
    end

    if currentName ~= name then
      order[#order + 1] = { name = currentName, tree = entry.tree }
    end
  end

  VisitSource(name)
  return order
end

--- Get a source as a cell of Python
function M.GetCell(name)
  if M.cells[name] then
    return M.cells[name]
  end

  if M.drafts[name] then
    return type(M.drafts[name]) == "string" and M.drafts[name] or ""
  end

  local text = M.GetSources()[name]
  local entry = text and M.ParseTree(text)
  if not (entry and entry.tree) then
    return "# TSM's text (it doesn't read cleanly):\n# " .. tostring(text) .. "\n"
  end

  return Lang.Python.WriteCellText(entry.tree, M.GetUvars(name), M.Rename)
end

--- Keep a cell's text for this session
function M.SetCell(name, text)
  M.cells[name] = nil
  if text ~= M.GetCell(name) then
    M.cells[name] = text
  end
end

--- Drop a cell's edits
function M.RevertCell(name)
  M.cells[name] = nil
end

--- Run a cell: compile it, check it with TSM and work out its values for a test item
function M.Run(name, cell, itemString)
  local compiled, err, line = Lang.Python.Compile(cell, M.Resolve)
  if not compiled then
    return nil, err, line
  end

  local sources = M.GetSources()
  local run =
    { result = compiled.result, text = Lang.WriteTSM(compiled.result), uvars = {}, pending = {}, formats = {} }
  for _, uvar in ipairs(compiled.uvars) do
    local text = Lang.WriteTSM(uvar.tree)
    local oldText = sources[uvar.name]
    local users = {}
    for _, otherName in ipairs(M.GetSourceReaders(uvar.name)) do
      if otherName ~= name then
        users[#users + 1] = otherName
      end
    end

    local status = not oldText and "new" or (oldText ~= text and "changed" or "same")
    local format = M.GetFormat(uvar.name, uvar.tree)
    run.uvars[#run.uvars + 1] = {
      name = uvar.name,
      written = uvar.written,
      tree = uvar.tree,
      text = text,
      old = oldText,
      usedBy = users,
      status = status,
      line = uvar.line,
      format = format,
    }
    run.formats[uvar.name] = format

    if status ~= "same" then
      run.pending[uvar.name] = text
    end
  end

  run.pending[name] = run.text

  run.format = M.GetFormat(name)
  run.formats[name] = run.format

  -- With every unsaved value in place, since a new uvar isn't in TSM yet
  local substitute = M.CreateSubstitute(run.pending)
  local expanded = Lang.WriteTSM(compiled.result, function(otherName)
    if otherName ~= name then
      return substitute and substitute(otherName)
    end
  end)

  local valid, reason = Prices.IsValid(expanded, true)
  run.valid, run.reason = valid and true or false, reason
  for _, uvar in ipairs(run.uvars) do
    local uvarValid, uvarReason = Prices.IsValid(Lang.WriteTSM(uvar.tree, substitute), true)
    if not uvarValid then
      run.valid, run.reason = false, ("%s: %s"):format(uvar.name, tostring(uvarReason))
      break
    end
  end

  -- Defaults never change, and neither does a variable one of them reads
  if M.IsDefault(name) then
    run.refusal = ("%s is a default and can't change. Copy it to your own and change that."):format(name)
  else
    for _, uvar in ipairs(run.uvars) do
      if uvar.status == "changed" and M.IsDefault(uvar.name) then
        run.refusal = ("%s is part of a default flag and can't change. Give your version of it its own name."):format(
          uvar.name
        )
        break
      end
    end
  end

  run.canSave = run.valid and run.refusal == nil
  if itemString then
    run.value = Prices.GetProvidedValue(expanded, itemString)
    for _, uvar in ipairs(run.uvars) do
      uvar.value = Prices.GetProvidedValue(Lang.WriteTSM(uvar.tree, substitute), itemString)
    end

    run.lines = M.BuildView(compiled.result, itemString, run.pending, M.Rename, run.formats)
  else
    run.lines = M.BuildView(compiled.result, nil, nil, M.Rename)
  end

  return run
end

--- Start a new source, a draft until it's saved
function M.NewSource(name)
  local tsmName, reason = M.CheckNewName(name)
  if not tsmName then
    return nil, reason
  end

  M.drafts[tsmName] = true
  return tsmName
end

--- Copy a source's cell into a draft, my<name>
function M.Copy(name)
  if not (M.GetSources()[name] or M.drafts[name]) then
    return nil, ("%s isn't a source"):format(name)
  end

  local copyName = M.CheckNewName(COPY_PREFIX .. name)
  local suffix = 0
  while not copyName and suffix < #COPY_SUFFIXES do
    suffix = suffix + 1
    copyName = M.CheckNewName(COPY_PREFIX .. name .. COPY_SUFFIXES:sub(suffix, suffix))
  end

  if not copyName then
    return nil, "couldn't find a free name for the copy"
  end

  M.drafts[copyName] = M.GetCell(name)
  return copyName
end

--- Writing into TSM. The UI reloads after, since TSM reads its sources only when it loads

--- Make a backup of what these sources hold now
local function CaptureSources(_, options)
  local sources, formats = M.GetSources(), TSM.GetCustomSources()
  local keptSources = {}
  for _, name in ipairs(options.names or {}) do
    keptSources[name] = sources[name] and { text = sources[name], format = formats[name] or "gold" } or { gone = true }
  end

  return { label = options.label, date = date and date("!%Y-%m-%d %H:%M:%S UTC") or "?", sources = keptSources }
end

-- Undo last save's backups. Not ready while this module runs on defaults, or its older list still waits to move in
Backups.AddShelf(SOURCES, {
  owner = M,
  ready = function()
    if M.newerSettings or M.brokenSettings then
      return false, "RT Item Flags' saved settings couldn't be read"
    end

    if not M.db then
      return false, ns.Core.Config.WHY_NOT_LOADED
    end

    if Backups.IsWaiting(M.db.global) then
      return false, "your older backups couldn't move to their own table yet"
    end

    return true
  end,
  max = MAX_UNDO,
  capture = CaptureSources,
})

--- Move the undo list that schema 3 set aside onto the shelf
function M:OnSettingsLoaded()
  if M.newerSettings or M.brokenSettings then
    return
  end
  Backups.AdoptWaiting(SOURCES, M.db.global)
end

--- Check whether these sources can be written into TSM, backup and all
local function CanWrite(names)
  local ready, reason = Backups.IsReady(SOURCES)
  if not ready then
    return false, ("Can't keep a backup: %s."):format(tostring(reason))
  end
  return TSM.CanWriteCustomSources(names)
end

local function GetBackupSourceNames(backup)
  local names = {}
  for name in pairs(backup.sources) do names[#names + 1] = name end
  table.sort(names)
  return names
end

--- Plan what saving a run writes, or say why it can't be saved
function M.SavePlan(name, run)
  if type(run) ~= "table" then
    return nil, "Run it first."
  end

  if not run.canSave then
    return nil, run.refusal or ("TSM won't take it: " .. tostring(run.reason))
  end

  local sources = M.GetSources()
  local writes = {}
  if sources[name] ~= run.text then
    writes[1] =
      { name = name, text = run.text, format = run.format, old = sources[name], usedBy = M.GetSourceReaders(name) }
  end

  for _, uvar in ipairs(run.uvars) do
    if uvar.status ~= "same" then
      writes[#writes + 1] =
        { name = uvar.name, text = uvar.text, format = uvar.format, old = uvar.old, usedBy = uvar.usedBy }
    end
  end

  if #writes == 0 then
    return nil, "Nothing to save: TSM has this already."
  end

  local names = {}
  for _, write in ipairs(writes) do names[#names + 1] = write.name end
  local ok, reason = CanWrite(names)
  if not ok then
    return nil, reason
  end

  return writes, names
end

--- Write a plan in plain words for the popup
function M.GetPlanText(writes)
  local lines = {}
  for _, write in ipairs(writes) do
    local line = write.old and ("%s: %s -> %s"):format(write.name, write.old, write.text)
      or ("%s (new): %s"):format(write.name, write.text)
    if write.usedBy and #write.usedBy > 0 then
      line = line .. ", also changes " .. table.concat(write.usedBy, ", ")
    end

    lines[#lines + 1] = line
  end

  return table.concat(lines, "\n")
end

--- Save a run into TSM after a backup. The caller reloads
function M.Save(name, run)
  local writes, names = M.SavePlan(name, run)
  if not writes then
    return false, names
  end

  local ok, reason = Backups.RunWithBackup(
    SOURCES,
    nil,
    { label = "save " .. name, names = names, context = "saving a source to TSM" },
    function()
      for index, write in ipairs(writes) do
        local isWritten, refusal = TSM.SetCustomSource(write.name, write.text, write.format)
        if not isWritten then
          if index == 1 then
            return false, refusal
          end

          -- Part of the save is in, so this stops as an error, which keeps the backup
          error(("TSM refused %s after %s went in: %s"):format(write.name, writes[1].name, tostring(refusal)))
        end
      end

      return true
    end
  )
  if not ok then
    return false, reason
  end

  M.drafts[name], M.cells[name] = nil, nil
  M.db.global.report = ("Saved %s to TSM. Undo last save in the Flag Editor puts it back."):format(
    table.concat(names, ", ")
  )
  return true
end

--- Say which sources would stop working in TSM without this one, or nil for none. The ones in leftOut don't count
local function GetReadersWarning(name, leftOut)
  local users = {}
  for _, user in ipairs(M.GetSourceReaders(name)) do
    if not leftOut[user] then
      users[#users + 1] = user
    end
  end

  if #users > 0 then
    return ("%s is read by %s. Change those first."):format(name, table.concat(users, ", "))
  end
end

--- Check whether a source can be deleted. One that others read can't, since they'd stop working in TSM
function M.CanDelete(name)
  if M.drafts[name] and not M.GetSources()[name] then
    return true
  end

  if not M.GetSources()[name] then
    return false, ("%s isn't a source."):format(tostring(name))
  end

  if M.IsDefault(name) then
    return false, ("%s is a default and can't be deleted."):format(name)
  end

  local readBy = GetReadersWarning(name, {})
  if readBy then
    return false, readBy
  end

  return CanWrite({ name })
end

--- Check whether a source is in TSM or the default logic, not only a draft
function M.IsSaved(name)
  return M.GetSources()[name] ~= nil
end

--- Delete a saved source after a backup, and the caller reloads. A new one is only dropped, with no reload
function M.Delete(name)
  local ok, reason = M.CanDelete(name)
  if not ok then
    return false, reason
  end

  if M.IsSaved(name) then
    local isRemoved, refusal = Backups.RunWithBackup(
      SOURCES,
      nil,
      { label = "delete " .. name, names = { name }, context = "deleting a source from TSM" },
      function() return TSM.RemoveCustomSource(name) end
    )
    if not isRemoved then
      return false, refusal
    end

    M.db.global.report = ("Deleted %s from TSM. Undo last save in the Flag Editor puts it back."):format(name)
  end

  M.drafts[name], M.cells[name] = nil, nil
  return true
end

function M.GetLastBackup()
  return Backups.Get(SOURCES, 1)
end

--- Check whether the newest backup can go back into TSM now
function M.CanUndo()
  local backup = M.GetLastBackup()
  if not backup then
    return false, NOTHING_TO_UNDO
  end

  local names = GetBackupSourceNames(backup)
  for _, name in ipairs(names) do
    -- The backup's own sources change along with it
    local readBy = backup.sources[name].gone and GetReadersWarning(name, backup.sources)
    if readBy then
      return false, readBy
    end
  end

  return CanWrite(names)
end

--- Write what undoing the newest backup puts back
function M.GetUndoText()
  local backup = M.GetLastBackup()
  if not backup then
    return nil
  end

  local lines = {}
  for _, name in ipairs(GetBackupSourceNames(backup)) do
    local keptSource = backup.sources[name]
    lines[#lines + 1] = keptSource.gone and (name .. ": removed (it didn't exist before)")
      or (name .. ": back to " .. keptSource.text)
  end

  return ('Undo "%s" (%s):\n%s'):format(backup.label, backup.date, table.concat(lines, "\n"))
end

--- Put the newest backup back into TSM. The caller reloads
function M.Undo()
  local ok, reason = M.CanUndo()
  if not ok then
    return false, reason
  end

  local backup = M.GetLastBackup()
  for _, name in ipairs(GetBackupSourceNames(backup)) do
    local keptSource, isWritten, refusal = backup.sources[name], nil, nil
    if keptSource.gone then
      isWritten, refusal = TSM.RemoveCustomSource(name)
    else
      isWritten, refusal = TSM.SetCustomSource(name, keptSource.text, keptSource.format)
    end

    -- The backup stays, so another undo finishes it
    if not isWritten then
      return false, refusal
    end
  end

  Backups.Delete(SOURCES, Backups.FindIndex(SOURCES, backup))
  M.db.global.report = ('Undid "%s" in TSM.'):format(backup.label)
  return true
end

--- Say in chat, once, what was done before the reload
function M.SayReport()
  local report = M.db.global.report
  if type(report) ~= "string" then
    return
  end

  M.db.global.report = nil
  M:Print(report)
end
