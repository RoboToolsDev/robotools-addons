-- RT Item Flags: names, cells, running, saving and undo

local _, ns = ...
local TSM, Prices, Backups = ns.Core.TSM, ns.Core.Prices, ns.Core.Backups
local M, Lang = ns.RTItemFlags, ns.Core.Logic.Lang
local UVAR_PREFIX = Lang.UVAR_PREFIX
local SOURCES = Backups.SOURCES -- the shelf for Undo last save's backups
local COPY_PREFIX = "my" -- a copy is named my<name>
local COPY_SUFFIXES = "abcdefghijklmnopqrstuvwxyz" -- tried one by one when that's taken (TSM names are letters only)
local MAX_UNDO = 10 -- backups kept for Undo last save. Past that the oldest is dropped
local NOTHING_TO_UNDO = "There's nothing to undo."

--- Names

-- A set, read once a session
local builtIns

--- Get TSM's built-in source names. No other price provider's: a source here is written into TSM
function M.BuiltIns()
  if not builtIns then
    builtIns = {}
    for _, source in ipairs(Prices.SourceList(true)) do
      builtIns[source.key:lower()] = true
    end
  end

  return builtIns
end

--[[
  Find what a name in a cell means: a source, a draft, a TSM built-in, or the uvar it's short for ("profit" is
  "uvarprofit"). Returns nil when it's none of those.
]]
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

--- Get a uvar's name without its prefix, or nil when that means something else (or the name isn't a uvar's)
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

--- Check a new source's name: returns the TSM name, or nil and why not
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

--- The notebook: a cell of Python per source, and Run

--- List the uvars a source reads, and the ones those read, each before what uses it: { { name, tree }, ... }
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

--- Get a source as a cell: this session's edits, a draft's text, or TSM's text as Python with its uvars on top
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

--- Keep a cell's text for this session, when it differs from the source's own
function M.SetCell(name, text)
  M.cells[name] = nil
  if text ~= M.Cell(name) then
    M.cells[name] = text
  end
end

--- Go back to what TSM has (to an empty cell for a new source, to what it was copied from for a copy)
function M.Revert(name)
  M.cells[name] = nil
end

--[[
  Run a cell: compile it, check it with TSM with everything unsaved put in, and work out its values for a test item.
  Returns nil, why and the line, or { result, text, format, value, lines, uvars, valid, why, canSave, whyNot }:
  text: the TSM text it saves. valid, why: what TSM says.
  uvars: { { name, written, tree, text, status = "new", "changed" or "same", old, usedBy, value, format, line }, ... }
  whyNot: why it can't be saved, for a default or a change to a default's variable.
]]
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

    -- TSM already has an unchanged one
    if status ~= "same" then
      run.pending[uvar.name] = text
    end
  end

  run.pending[name] = run.text

  -- The source itself is gold unless TSM says otherwise
  run.format = M.FormatOf(name)
  run.formats[name] = run.format

  -- TSM checks the formula with every unsaved value in place, since a new uvar isn't in TSM yet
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

--- Start a new source, a draft until it's saved. Returns its TSM name, or nil and why
function M.NewSource(name)
  local tsmName, why = M.CheckNewName(name)
  if not tsmName then
    return nil, why
  end

  M.drafts[tsmName] = true
  return tsmName
end

--- Copy a source's cell into a draft, my<name> (or my<name>a, b... when taken). Returns its name, or nil and why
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

--[[
  Writing into TSM: Save, Delete and Undo last save.
  Each is checked whole before its popup asks, and again before it writes. What that check refuses changes nothing.
  Save and Delete keep a backup of what they replace on this module's shelf of Core.Backups.
  The UI reloads after, because TSM reads its sources when it loads.
]]

--- Make a backup, not on the shelf yet, of what each source in opts.names holds now: its text and format, or gone
local function CaptureSources(_, opts)
  local sources, formats = M.Sources(), TSM.CustomSources()
  local kept = {}
  for _, name in ipairs(opts.names or {}) do
    kept[name] = sources[name] and { text = sources[name], format = formats[name] or "gold" } or { gone = true }
  end

  return { label = opts.label, date = date and date("!%Y-%m-%d %H:%M:%S UTC") or "?", sources = kept }
end

--[[
  Undo last save's backups, newest first, in the backups' own saved table.
  Not ready while this module runs on defaults (its settings are from a newer version or failed to upgrade), or while
  its older list still waits to move in.
]]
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

--- Move the undo list that schema 3 set aside onto the shelf, at login
function M:OnSettingsLoaded()
  if M.newerSettings or M.brokenSettings then
    return
  end
  Backups.AdoptWaiting(SOURCES, M.db.global)
end

--- Check whether these sources can be written into TSM, backup and all: true, or false and why. Changes nothing
local function CanWrite(names)
  local ready, why = Backups.Ready(SOURCES)
  if not ready then
    return false, ("Can't keep a backup: %s."):format(tostring(why))
  end
  return TSM.CanWriteCustomSources(names)
end

--- List a backup's source names, from A to Z
local function NamesOf(backup)
  local names = {}
  for name in pairs(backup.sources) do names[#names + 1] = name end
  table.sort(names)
  return names
end

--[[
  Plan what saving a run writes: { { name, text, format, old (nil when new), usedBy }, ... }, the source first if it
  changed, then each new or changed variable. Also returns their names.
  Returns nil and why when nothing changed or any of it can't be saved, with TSM and the backup checked too.
]]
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

--- Write a plan in plain words for the popup, a line each: "uvarmin: 30 -> 50, also changes testsrc"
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

--[[
  Save a run into TSM after backing up what it replaces: true, or false and why. The caller reloads.
  The plan was checked whole, so TSM shouldn't refuse. If it does after another went in, that stops as an error, which
  keeps the backup, since part of the save is in.
]]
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

--[[
  Check whether a source can be deleted: true, or false and why.
  A new one always can, a default never, and one that others read can't, since they'd stop working in TSM.
  A saved one needs TSM and the backup ready.
]]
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

--- Check whether a source is in TSM or the default logic, not only a draft. A draft can go without a reload
function M.IsSaved(name)
  return M.Sources()[name] ~= nil
end

--[[
  Delete a source: true, or false and why. A new one is just dropped.
  A saved one is taken out of TSM after a backup, and the caller reloads. Its cell goes only once that worked.
]]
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

--- Get the newest backup, or nil
function M.LastBackup()
  return Backups.Get(SOURCES, 1)
end

--- Check whether the newest backup can go back into TSM now: true, or false and why. Changes nothing
function M.CanUndo()
  local backup = M.LastBackup()
  if not backup then
    return false, NOTHING_TO_UNDO
  end
  return CanWrite(NamesOf(backup))
end

--- Write what undoing the newest backup puts back, a line per source, or nil when there's none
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

--[[
  Put the newest backup back into TSM and take it off the shelf: true, or false and why. The caller reloads.
  It's checked whole first, so nothing is refused part-way. If TSM still refuses one, the backup stays, and another
  Undo last save finishes it.
]]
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

--- Say in chat, once, what was done before the reload that wrote into TSM
function M.SayReport()
  local report = M.db.global.report
  if type(report) ~= "string" then
    return
  end

  M.db.global.report = nil
  M:Print(report)
end
