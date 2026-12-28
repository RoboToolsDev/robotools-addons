-- Flag Editor: names, cells, running, saving and undo (RTItemFlags.lua is the module; this is part of it).

local _, ns = ...
local TSM, Prices, Backups = ns.Core.TSM, ns.Core.Prices, ns.Core.Backups
local M, Lang = ns.RTItemFlags, ns.Core.Logic.Lang
local UVAR_PREFIX = Lang.UVAR_PREFIX
local SOURCES = Backups.SOURCES -- the shelf this module offers (Undo last save's backups)
local COPY_PREFIX = "my" -- a copy of a default is named my<name> (letters only, like every TSM name)
local COPY_SUFFIXES = "abcdefghijklmnopqrstuvwxyz" -- tried one by one when my<name> is taken
local MAX_UNDO = 10 -- backups kept for "Undo last save" (the oldest goes first)
local NOTHING_TO_UNDO = "There's nothing to undo."

--- Names

local builtIns -- TSM's built-in price source names, as a set (read once a session; TSM's only: a source here is
--- written into TSM, so another price provider's columns are no names here)
function M.BuiltIns()
  if not builtIns then
    builtIns = {}
    for _, source in ipairs(Prices.SourceList(true)) do
      builtIns[source.key:lower()] = true
    end
  end

  return builtIns
end

-- What a plain name in a cell means: an existing (or new, unsaved) source, a TSM built-in, or the uvar of that
-- name ("saleratemin" -> "uvarsaleratemin"). nil when it's none of those.
function M.Resolve(name)
  local sources = M.Sources()
  if sources[name] or M.drafts[name] or M.BuiltIns()[name] then
    return name
  end

  local uvar = UVAR_PREFIX .. name
  if sources[uvar] then
    return uvar
  end
end

--- How a name reads in a cell: uvars without their prefix, unless that would mean something else
function M.Rename(name)
  if not Lang.IsUvar(name) or #name <= #UVAR_PREFIX then
    return nil
  end

  local short = name:sub(#UVAR_PREFIX + 1)
  if M.Sources()[short] or M.BuiltIns()[short] or Lang.FUNCTIONS[short] then
    return nil
  end

  return short
end

--- Whether a new source can have this name: the TSM name, or nil + why
function M.CheckNewName(name)
  local typed = Lang.Trim(name or "")
  if typed == "" then
    return nil, "type a name"
  end

  local tsmName, why = Lang.TSMName(typed)
  if not tsmName then
    return nil, why
  end

  if M.Sources()[tsmName] or M.drafts[tsmName] then
    return nil, ("%s already exists"):format(tsmName)
  end

  if M.BuiltIns()[tsmName] or Lang.FUNCTIONS[tsmName] then
    return nil, ("%s is TSM's own name"):format(tsmName)
  end

  return tsmName
end

--- The notebook: a cell per source (Python), Run

--- The uvars a source reads, all the way down, each before anything that uses it: { { name, tree }, ... }
function M.UvarsOf(name)
  local sources, order, seen = M.Sources(), {}, {}
  local function Visit(current)
    if seen[current] then
      return
    end

    seen[current] = true
    local text = sources[current]
    local entry = text and M.Tree(text)
    if not (entry and entry.tree) then
      return
    end

    for dependency in pairs(Lang.Names(entry.tree)) do
      if Lang.IsUvar(dependency) and sources[dependency] then
        Visit(dependency)
      end
    end

    if current ~= name then
      order[#order + 1] = { name = current, tree = entry.tree }
    end
  end

  Visit(name)
  return order
end

--- The source as a cell: this session's edits, or built from TSM's string (its uvars on top)
function M.Cell(name)
  if M.cells[name] then
    return M.cells[name]
  end

  if M.drafts[name] then
    return type(M.drafts[name]) == "string" and M.drafts[name] or ""
  end

  local text = M.Sources()[name]
  local entry = text and M.Tree(text)
  if not (entry and entry.tree) then
    return "# TSM's text (it doesn't read cleanly):\n# " .. tostring(text) .. "\n"
  end

  return Lang.Python.CellText(entry.tree, M.UvarsOf(name), M.Rename)
end

--- Keeps the cell's text for this session (only when it differs from the source's own)
function M.SetCell(name, text)
  M.cells[name] = nil
  if text ~= M.Cell(name) then
    M.cells[name] = text
  end
end

--- Back to what TSM has (a new source goes back to empty, a copy to what it was copied from)
function M.Revert(name)
  M.cells[name] = nil
end

-- Runs a cell: compiles it, checks it with TSM (everything unsaved folded in), and with a test item works
-- out the values. Returns { result, text (the TSM string it saves), format, uvars = { { name, written, tree, text,
-- status = "new" / "changed" / "same", old, usedBy, value, format, line }, ... }, valid, why (TSM's), canSave,
-- whyNot (why it can't be saved: a default, or a change to a default's variable), value, lines } or nil + why +
-- line.
function M.Run(name, cell, itemString)
  local compiled, err, line = Lang.Python.Compile(cell, M.Resolve)
  if not compiled then
    return nil, err, line
  end

  local sources = M.Sources()
  local run = { result = compiled.result, text = Lang.ToTSM(compiled.result), uvars = {}, pending = {}, formats = {} }
  for _, uvar in ipairs(compiled.uvars) do
    local text = Lang.ToTSM(uvar.tree)
    local old = sources[uvar.name]
    local users = {}
    for _, other in ipairs(M.UsedBy(uvar.name)) do
      if other ~= name then
        users[#users + 1] = other
      end
    end

    local status = not old and "new" or (old ~= text and "changed" or "same")
    local format = M.FormatOf(uvar.name, uvar.tree)
    run.uvars[#run.uvars + 1] = {
      name = uvar.name,
      written = uvar.written,
      tree = uvar.tree,
      text = text,
      old = old,
      usedBy = users,
      status = status,
      line = uvar.line,
      format = format,
    }
    run.formats[uvar.name] = format
    if status ~= "same" then
      run.pending[uvar.name] = text
    end -- unchanged ones TSM already has
  end

  run.pending[name] = run.text
  run.format = M.FormatOf(name) -- the source itself: Gold unless TSM says otherwise
  run.formats[name] = run.format
  -- TSM checks the formula with every unsaved value in place (a new uvar isn't in TSM yet)
  local substitute = M.Subst(run.pending)
  local expanded = Lang.ToTSM(compiled.result, function(other)
    if other ~= name then
      return substitute and substitute(other)
    end
  end)

  local valid, why = Prices.IsValid(expanded, true)
  run.valid, run.why = valid and true or false, why
  for _, uvar in ipairs(run.uvars) do
    local uvarValid, uvarWhy = Prices.IsValid(Lang.ToTSM(uvar.tree, substitute), true)
    if not uvarValid then
      run.valid, run.why = false, ("%s: %s"):format(uvar.name, tostring(uvarWhy))
      break
    end
  end

  -- Defaults never change: not the flag itself, and not a variable one of them reads
  if M.IsDefault(name) then
    run.whyNot = ("%s is a default and can't change. Copy it to your own and change that."):format(name)
  else
    for _, uvar in ipairs(run.uvars) do
      if uvar.status == "changed" and M.IsDefault(uvar.name) then
        run.whyNot = ("%s is part of a default flag and can't change. Give your version of it its own name."):format(
          uvar.name
        )
        break
      end
    end
  end

  run.canSave = run.valid and run.whyNot == nil
  if itemString then
    run.value = Prices.Provided(expanded, itemString)
    for _, uvar in ipairs(run.uvars) do
      uvar.value = Prices.Provided(Lang.ToTSM(uvar.tree, substitute), itemString)
    end

    run.lines = M.View(compiled.result, itemString, run.pending, M.Rename, run.formats)
  else
    run.lines = M.View(compiled.result, nil, nil, M.Rename)
  end

  return run
end

--- Starts a new source (a draft: nothing is written until it's saved). The TSM name, or nil + why.
function M.NewSource(name)
  local tsmName, why = M.CheckNewName(name)
  if not tsmName then
    return nil, why
  end

  M.drafts[tsmName] = true
  return tsmName
end

-- Copies a source into a draft of your own, with the same cell: my<name>, or my<name>a, b, ... when that's taken.
-- The new source's name, or nil + why. (Nothing is written until it's saved.)
function M.Copy(name)
  if not (M.Sources()[name] or M.drafts[name]) then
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

  M.drafts[copyName] = M.Cell(name)
  return copyName
end

-- ============================================================================
-- Writing into TSM: Save, Delete, Undo last save. Each one is checked whole before its ask (the window's popup,
-- saying what changes) and again before it writes; Save and Delete keep a backup of what they replace on this
-- module's shelf of Core.Backups, write, and the window reloads (TSM reads its sources when it loads). A refused
-- write leaves the shelf and TSM exactly as they were.
-- ============================================================================

-- A backup of what each named source holds now (text and format, or gone), not on the shelf yet: opts = { label,
-- names }
local function CaptureSources(_, opts)
  local sources, formats = M.Sources(), TSM.CustomSources()
  local kept = {}
  for _, name in ipairs(opts.names or {}) do
    kept[name] = sources[name] and { text = sources[name], format = formats[name] or "gold" } or { gone = true }
  end

  return { label = opts.label, date = date and date("!%Y-%m-%d %H:%M:%S UTC") or "?", sources = kept }
end

-- Undo last save's backups: newest first, 10 kept, in the backups' own saved table (Core.Backups). Not ready while
-- this module runs on defaults (its saved settings are from a newer version or failed to upgrade), nor while its older
-- list still waits to move in.
Backups.AddShelf(SOURCES, {
  owner = M,
  ready = function()
    if M.newerSettings or M.brokenSettings then
      return false, "RT Item Flags' saved settings couldn't be read"
    end

    if not M.db then
      return false, ns.Core.Config.WHY_NOT_LOADED
    end

    if Backups.Waiting(M.db.global) then
      return false, "your older backups couldn't move to their own table yet"
    end

    return true
  end,
  max = MAX_UNDO,
  capture = CaptureSources,
})

--- At login: the undo list RT Item Flags' upgrade (schema 3) set aside moves onto the shelf, as it was
function M:OnSettingsLoaded()
  if M.newerSettings or M.brokenSettings then
    return
  end
  Backups.AdoptWaiting(SOURCES, M.db.global)
end

--- Whether a write into TSM of these sources can go through, backup and all: true, or false + why. Changes nothing.
local function CanWrite(names)
  local ready, why = Backups.Ready(SOURCES)
  if not ready then
    return false, ("Can't keep a backup: %s."):format(tostring(why))
  end
  return TSM.CanWriteCustomSources(names)
end

--- A backup's source names, in order
local function NamesOf(backup)
  local names = {}
  for name in pairs(backup.sources) do names[#names + 1] = name end
  table.sort(names)
  return names
end

-- What saving a run writes: { { name, text, format, old (nil = new) }, ... } the source first, then each
-- variable that's new or changed. nil + why when it can't be saved (checked whole: TSM and the backup included).
function M.SavePlan(name, run)
  if type(run) ~= "table" then
    return nil, "Run it first."
  end

  if not run.canSave then
    return nil, run.whyNot or ("TSM won't take it: " .. tostring(run.why))
  end

  local sources = M.Sources()
  local writes = {}
  if sources[name] ~= run.text then
    writes[1] = { name = name, text = run.text, format = run.format, old = sources[name], usedBy = M.UsedBy(name) }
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
  local ok, why = CanWrite(names)
  if not ok then
    return nil, why
  end

  return writes, names
end

-- The plan in plain words, one line each, for the popup that asks: "mysrc (new)", "uvarmin: 30 -> 50, also
-- changes testsrc"
function M.PlanText(writes)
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

-- Saves a run into TSM (after backing up what it replaces). true, or false + why. The caller reloads. The plan was
-- checked whole, so the writes can't be refused; one refused after another went in anyway stops as an error, which
-- keeps the backup (part of the save is in).
function M.Save(name, run)
  local writes, names = M.SavePlan(name, run)
  if not writes then
    return false, names
  end

  local ok, why = Backups.Before(
    SOURCES,
    nil,
    { label = "save " .. name, names = names, context = "saving a source to TSM" },
    function()
      for index, write in ipairs(writes) do
        local written, whyNot = TSM.SetCustomSource(write.name, write.text, write.format)
        if not written then
          if index == 1 then
            return false, whyNot
          end

          error(("TSM refused %s after %s went in: %s"):format(write.name, writes[1].name, tostring(whyNot)))
        end
      end

      return true
    end
  )
  if not ok then
    return false, why
  end

  M.drafts[name], M.cells[name] = nil, nil
  M.db.global.report = ("Saved %s to TSM. Undo last save in the Flag Editor puts it back."):format(
    table.concat(names, ", ")
  )
  return true
end

-- Whether a source can be deleted: true, or false + why. A new one (not saved) always can; a default never; a
-- source other sources read can't (they'd stop working in TSM); a saved one needs TSM and the backup ready
function M.CanDelete(name)
  if M.drafts[name] and not M.Sources()[name] then
    return true
  end

  if not M.Sources()[name] then
    return false, ("%s isn't a source."):format(tostring(name))
  end

  if M.IsDefault(name) then
    return false, ("%s is a default and can't be deleted."):format(name)
  end

  local users = M.UsedBy(name)
  if #users > 0 then
    return false, ("%s is read by %s. Change those first."):format(name, table.concat(users, ", "))
  end

  return CanWrite({ name })
end

--- Whether deleting it needs TSM (and a reload): false for a new one that was never saved
function M.IsSaved(name)
  return M.Sources()[name] ~= nil
end

-- Deletes a source: a new one is just dropped; a saved one is taken out of TSM after a backup (the caller
-- reloads). true, or false + why. The session's cell goes only once the delete went in.
function M.Delete(name)
  local ok, why = M.CanDelete(name)
  if not ok then
    return false, why
  end

  if M.IsSaved(name) then
    local removed, whyNot = Backups.Before(
      SOURCES,
      nil,
      { label = "delete " .. name, names = { name }, context = "deleting a source from TSM" },
      function() return TSM.RemoveCustomSource(name) end
    )
    if not removed then
      return false, whyNot
    end

    M.db.global.report = ("Deleted %s from TSM. Undo last save in the Flag Editor puts it back."):format(name)
  end

  M.drafts[name], M.cells[name] = nil, nil
  return true
end

--- The newest backup, or nil
function M.LastBackup()
  return Backups.Get(SOURCES, 1)
end

--- Whether Undo last save can put the newest backup back now: true, or false + why. Changes nothing.
function M.CanUndo()
  local backup = M.LastBackup()
  if not backup then
    return false, NOTHING_TO_UNDO
  end
  return CanWrite(NamesOf(backup))
end

--- What undoing the newest backup puts back, in plain words (one line per source), or nil when there's none
function M.UndoText()
  local backup = M.LastBackup()
  if not backup then
    return nil
  end

  local lines = {}
  for _, name in ipairs(NamesOf(backup)) do
    local kept = backup.sources[name]
    lines[#lines + 1] = kept.gone and (name .. ": removed (it didn't exist before)")
      or (name .. ": back to " .. kept.text)
  end

  return ('Undo "%s" (%s):\n%s'):format(backup.label, backup.date, table.concat(lines, "\n"))
end

-- Puts the newest backup back into TSM and takes it off the shelf (the one before it is next). true, or false +
-- why. The caller reloads. Checked whole first, so nothing is refused part-way; if TSM still refuses one, the
-- backup stays, and Undo last save again finishes it.
function M.Undo()
  local ok, why = M.CanUndo()
  if not ok then
    return false, why
  end

  local backup = M.LastBackup()
  for _, name in ipairs(NamesOf(backup)) do
    local kept, written, whyNot = backup.sources[name], nil, nil
    if kept.gone then
      written, whyNot = TSM.RemoveCustomSource(name)
    else
      written, whyNot = TSM.SetCustomSource(name, kept.text, kept.format)
    end

    if not written then
      return false, whyNot
    end
  end

  Backups.Delete(SOURCES, Backups.Index(SOURCES, backup))
  M.db.global.report = ('Undid "%s" in TSM.'):format(backup.label)
  return true
end

--- After the reload that wrote into TSM: one chat line saying what was done
function M.SayReport()
  local report = M.db.global.report
  if type(report) ~= "string" then
    return
  end

  M.db.global.report = nil
  M:Print(report)
end
