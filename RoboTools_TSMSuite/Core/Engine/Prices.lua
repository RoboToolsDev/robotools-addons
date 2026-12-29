--[[
  The default logic's values for an item (ahnet, the nets, the post prices, the flags), worked out by the Suite itself
  from TSM's price sources. TSM keeps only a short list of these names, so everything in the Suite that shows or uses
  one asks here. The Suggest goes by these values, and a flag always reads as the Suite's. For any other name
  Prices.Value (a tooltip line) gives TSM's own while TSM has it.
]]

local _, ns = ...
local Core = ns.Core
local TSM, Sources = Core.TSM, Core.Sources
local Levers, Lang, Eval, Formulas = Core.Levers, Core.Logic.Lang, Core.Logic.Eval, Core.Logic.Formulas

local Prices = {}
Core.Prices = Prices

--[[
  What this file saves in the Suite's account-wide settings:
  tsmWritten = { at, levers = all of them, sources = { [name] = text } }: the short list as last written into TSM
  tsmWrittenBefore = the writes before it, newest first. A restored backup puts one of those back into TSM
  leverImport = { at, imported = { [lever] = value }, notRead = { old knob names }, said }: once the old knobs were read
]]
local store -- fn() -> that table, or nil
local WRITES_KEPT = 10 -- enough for every backup a player keeps to be read back

---@param get fun(): table|nil
function Prices.UseStore(get)
  store = get
end

local function Saved()
  local saved = store and store()
  return type(saved) == "table" and saved or nil
end

--- Get TSM's custom sources (name -> text), or nil when TSM's saved data can't be read
local function TSMTexts()
  local texts = TSM.Global("customSources")
  return type(texts) == "table" and texts or nil
end

--- Read an old knob's text, rounded as TSM does. nil when it isn't just a number, or it's below 0
local function KnobValue(text)
  local tree = type(text) == "string" and Lang.Parse(text)
  local raw = tree and Eval.Constant(tree)
  return raw and Eval.Result(raw)
end

--- Find the old TSM knobs (each lever's `old`) in a set of custom sources. notRead = the ones a lever can't take
---@param texts table<string, string> custom source name -> text
---@return { values: table<string, number>, notRead: string[], any: boolean }
function Prices.OldLevers(texts)
  local found = { values = {}, notRead = {}, any = false }
  for _, lever in ipairs(Levers.LIST) do
    local text = lever.old and texts[lever.old]
    if text ~= nil then
      found.any = true
      local value = KnobValue(text)
      if value and Levers.Check(lever.name, value) then
        found.values[lever.name] = value
      else
        found.notRead[#found.notRead + 1] = lever.old
      end
    end
  end

  table.sort(found.notRead)
  return found
end

--- Check whether TSM still holds a write of ours: every name of it that TSM still has, at least one, has the same text
local function WrittenStillThere(written, texts)
  if type(written) ~= "table" or type(written.sources) ~= "table" or type(written.levers) ~= "table" then
    return false
  end

  local any = false
  for name, text in pairs(written.sources) do
    if texts[name] ~= nil then
      if texts[name] ~= text then
        return false
      end

      any = true
    end
  end

  return any
end

--[[
  Work out which lever values the Suite uses: the ones TSM's own strings were made from, so the Suggest and TSM's
  posting can't drift apart. Read from what TSM holds now, so a restore, an import or a hand edit there can't leave old
  values in use
  "written": TSM holds the short list as we wrote it, last or earlier (a restored backup). That write's levers
  "old": TSM has an old knob (a lever's `old`). What the old sources had typed in, and each knob the lever can take
  "unmatched": TSM has short-list names we never wrote like that (a hand edit, an import). The player's, as a guess
  "wanted": TSM has none of ours, or can't be read. The player's
]]
local function WorkOutLevers(texts, saved)
  if not texts then
    return Levers.Values(), "wanted"
  end

  local writes = { saved and saved.tsmWritten }
  for _, earlier in ipairs(saved and type(saved.tsmWrittenBefore) == "table" and saved.tsmWrittenBefore or {}) do
    writes[#writes + 1] = earlier
  end

  for _, written in ipairs(writes) do
    if WrittenStillThere(written, texts) then
      local values = {}
      for _, lever in ipairs(Levers.LIST) do
        local value = written.levers[lever.name]
        values[lever.name] = Levers.Check(lever.name, value) and value or lever.default
      end

      return values, "written", written
    end
  end

  local old = Prices.OldLevers(texts)
  if old.any then
    local values = Levers.Shipped()
    for name, value in pairs(old.values) do values[name] = value end
    return values, "old"
  end

  for _, name in ipairs(Formulas.SHORT_LIST) do
    if texts[name] ~= nil then
      return Levers.Values(), "unmatched"
    end
  end

  return Levers.Values(), "wanted"
end

--[[
  Every read of a formula asks for the levers, so they're worked out at most once a second, or when TSM's sources, the
  saved levers or the last write is another table. A change inside one of those shows only after that second: call
  Prices.Clear to have it at once
]]
local LEVERS_REUSE_SECONDS = 1
-- write = the write TSM still holds. changed = the answer of FormulasChanged for it, worked out when asked
local leversMemo =
  { values = nil, from = nil, write = nil, changed = nil, time = 0, texts = nil, wanted = nil, written = nil }

local function Memo()
  local texts, saved, now = TSMTexts(), Saved(), Core.Now()
  local wanted, written = saved and saved.levers, saved and saved.tsmWritten
  local memo = leversMemo
  if
    not (
      memo.values
      and memo.texts == texts
      and memo.wanted == wanted
      and memo.written == written
      and now - memo.time < LEVERS_REUSE_SECONDS
    )
  then
    memo.values, memo.from, memo.write = WorkOutLevers(texts, saved)
    memo.changed = nil
    memo.time, memo.texts, memo.wanted, memo.written = now, texts, wanted, written
  end

  return memo
end

--- Get the lever values in use. Read the table, never change it
---@return table<string, number> lever name -> value (read it, don't change it)
function Prices.Levers()
  return Memo().values
end

--- Get where the lever values in use come from: "written", "old", "unmatched" or "wanted" (WorkOutLevers)
---@return string
function Prices.LeversFrom()
  return Memo().from
end

--- Check whether this RoboTools writes a formula differently than the write TSM holds now, with that write's levers
---@return boolean
function Prices.FormulasChanged()
  local memo = Memo()
  if memo.changed == nil then
    memo.changed = false
    local write, held = memo.write, TSMTexts()
    if memo.from == "written" and write and held then
      local now = Core.Logic.Generate.ShortList(memo.values)
      for name, text in pairs(write.sources) do
        if held[name] == text and now[name] ~= nil and now[name] ~= text then
          memo.changed = true
          break
        end
      end
    end
  end

  return memo.changed
end

--- Check whether Update TSM has something to do
---@return boolean
function Prices.OutOfDate()
  return Prices.LeversFrom() == "unmatched" or #Prices.Waiting() > 0 or Prices.FormulasChanged()
end

--- List the levers TSM's strings were made with another value of, a moved default too. Empty when TSM has none of ours
---@return { name: string, wanted: number, inTSM: number }[]
function Prices.Waiting()
  local inTSM, waiting = Prices.Levers(), {}
  for _, lever in ipairs(Levers.LIST) do
    local wanted = Levers.Get(lever.name)
    if wanted ~= inTSM[lever.name] then
      waiting[#waiting + 1] = { name = lever.name, wanted = wanted, inTSM = inTSM[lever.name] }
    end
  end

  return waiting
end

--- Remember what was just written into TSM. Call it after the write and before the reload
---@param sources table<string, string> name -> the text written
---@param levers table<string, number> every lever's value the texts were made from
function Prices.NoteWritten(sources, levers)
  local saved = Saved()
  if not saved then
    return
  end

  local texts, written = TSMTexts() or {}, {}
  for name, text in pairs(sources) do
    if texts[name] == text then
      written[name] = text
    end
  end

  if type(saved.tsmWritten) == "table" then
    local before = type(saved.tsmWrittenBefore) == "table" and saved.tsmWrittenBefore or {}
    table.insert(before, 1, saved.tsmWritten)
    while #before > WRITES_KEPT do table.remove(before) end
    saved.tsmWrittenBefore = before
  end

  saved.tsmWritten = { at = time and time() or 0, levers = Core.Copy(levers), sources = written }
  Prices.Clear()
end

--- Check whether a text is one RoboTools wrote into TSM under that name, which makes it ours to replace
---@param name string
---@param text string
---@return boolean
function Prices.WroteText(name, text)
  local saved = Saved()
  if not saved then
    return false
  end

  local writes = { saved.tsmWritten }
  for _, earlier in ipairs(type(saved.tsmWrittenBefore) == "table" and saved.tsmWrittenBefore or {}) do
    writes[#writes + 1] = earlier
  end

  for _, written in ipairs(writes) do
    if type(written) == "table" and type(written.sources) == "table" and written.sources[name] == text then
      return true
    end
  end

  return false
end

--[[
  Read the player's old TSM knobs into the levers, once per account, so their numbers aren't lost when the old sources
  go. Only once TSM's saved data can be read. The answer is the record, even with no knobs in TSM, or nil
  when it was done before or can't be done yet
]]
---@return table|nil
function Prices.ImportOldLevers()
  local saved, texts = Saved(), TSMTexts()
  if not saved or not texts or saved.leverImport ~= nil then
    return nil
  end

  local old, record = Prices.OldLevers(texts), { at = time and time() or 0, imported = {} }
  local wanted = type(saved.levers) == "table" and saved.levers or {}
  --[[
    ByItself: the player changed nothing here, so a linked account's own change stays the later one. A lever that was
    changed or put back on any linked account isn't read again
  ]]
  local AccountSync = Core.AccountSync
  AccountSync.ByItself(function()
    for name, value in pairs(old.values) do
      if
        wanted[name] == nil
        and value ~= Levers.Info(name).default
        and not AccountSync.Settings.WasChanged("global.levers.*", name)
        and Levers.Set(name, value)
      then
        record.imported[name] = value
      end
    end
  end)

  record.notRead = old.notRead
  saved.leverImport = record
  Prices.Clear()
  return record
end

--- Get the one chat line about that read, for the next login. Only the first ask gets it
---@return string|nil
function Prices.TakeImportLine()
  local saved = Saved()
  local record = saved and saved.leverImport
  if type(record) ~= "table" or record.said then
    return nil
  end

  record.said = true
  local read = {}
  for _, lever in ipairs(Levers.LIST) do
    local value = type(record.imported) == "table" and record.imported[lever.name]
    if value then
      read[#read + 1] = ("%s %s"):format(lever.old, Eval.NumberText(value, lever.kind == "money"))
    end
  end

  local parts = {}
  if #read > 0 then
    parts[#parts + 1] = ("Your TSM numbers are RoboTools levers now: %s."):format(table.concat(read, ", "))
  end

  local notRead = type(record.notRead) == "table" and record.notRead or {}
  if #notRead > 0 then
    parts[#parts + 1] = ("%s in TSM %s a plain number, so the default is used."):format(
      table.concat(notRead, ", "),
      #notRead == 1 and "isn't" or "aren't"
    )
  end

  if #parts == 0 then
    return nil
  end

  return table.concat(parts, " ")
end

-- The formulas with the levers typed in, kept for these lever values: one parse per formula, not one per item
local bound = { key = nil, trees = nil }

local function TreesFor(levers)
  local parts = {}
  for index, lever in ipairs(Levers.LIST) do
    parts[index] = tostring(levers[lever.name])
  end

  local key = table.concat(parts, ",")
  if bound.key ~= key then
    bound.key, bound.trees = key, {}
  end

  return bound.trees
end

-- One tooltip asks for several names of the same item on every redraw, so the last item's read is kept for a second
local REUSE_SECONDS = 1
local last = { itemString = nil, trees = nil, time = 0, read = nil }

--[[
  Get a read function for one item: read(name) -> a formula's value as TSM reads it (whole copper, 0 or below = nil), or
  what the price provider has for any other name. It works each name out once, so ask for one per item. fresh = ask TSM
  now, where new prices should show
]]
---@param itemString string
---@param fresh boolean|nil
---@return fun(name: string): number|nil read
function Prices.Reader(itemString, fresh)
  local levers = Prices.Levers()
  local trees, now = TreesFor(levers), Core.Now()
  if not fresh and last.itemString == itemString and last.trees == trees and now - last.time < REUSE_SECONDS then
    return last.read
  end

  local read = Eval.Reader(Formulas.SOURCES, Sources.Reader(itemString), levers, trees)
  last.itemString, last.trees, last.time, last.read = itemString, trees, now, read
  return read
end

--- Forget what was kept, so the next read asks TSM again. Core.Suggest.Clear calls it
function Prices.Clear()
  last.itemString, last.read = nil, nil
  leversMemo.values = nil
end

--- Write a source name as TSM matches it: trimmed and lowercase
local function Plain(source)
  return type(source) == "string" and strtrim(source):lower() or ""
end

--- Check whether a name is one of the default logic's, which the Suite has a value for whether TSM does or not
---@param source string|nil
---@return boolean
function Prices.IsFormula(source)
  return Formulas.SOURCES[Plain(source)] ~= nil
end

--- Get the Suite's value of one of the default logic's names. A flag's name, new or old, reads as that flag: 1 or nil
---@param source string|nil
---@param itemString string|nil
---@return number|nil
function Prices.Formula(source, itemString)
  if not itemString then
    return nil
  end

  local name = Plain(source)
  local flagKey = Core.Flags.KeyOf(name)
  if flagKey then
    name = Core.Flags.Source(flagKey)
  end

  if not Formulas.SOURCES[name] then
    return nil
  end

  return Prices.Reader(itemString)(name)
end

--[[
  Get what a source gives for an item, by its name or as a whole price string. A flag is always the Suite's, whatever
  TSM has under that name. Another name of the default logic is TSM's while TSM has it, else the Suite's. The rest is
  the price provider's. A whole price string that names a source TSM no longer has gets nothing
  tsmHas: the caller's own check of whether TSM has a source, for one that keeps the answers (RT Tooltip)
]]
---@param source string
---@param itemString string|nil
---@param tsmHas (fun(source: string): boolean)|nil
---@return number|nil
function Prices.Value(source, itemString, tsmHas)
  if not itemString then
    return nil
  end

  local name = Plain(source)
  if Core.Flags.KeyOf(name) then
    return Prices.Formula(name, itemString)
  end

  if Formulas.SOURCES[name] and not (tsmHas or Sources.IsValid)(name) then
    return Prices.Formula(name, itemString)
  end

  return Sources.Value(source, itemString)
end

--- Get only what the price provider gives for a price string, never the Suite's own value of a name
---@param text string
---@param itemString string
---@return number|nil
function Prices.Provided(text, itemString)
  return Sources.Value(text, itemString)
end

--- Check whether the provider can work a price string out. forTSM = it'll be written into TSM, so only what TSM takes
---@param text string
---@param forTSM boolean|nil
---@return boolean valid, string|nil why
function Prices.IsValid(text, forTSM)
  return Sources.IsValid(text, forTSM)
end

--- List the providers' own sources, to pick from. forTSM = only the ones TSM itself takes
---@param forTSM boolean|nil
---@return { key: string, label: string|nil }[]
function Prices.SourceList(forTSM)
  return Sources.List(forTSM)
end

-- The formulas as TSM text, kept for the lever values they were made with
local texts = { trees = nil, byName = nil } -- TreesFor's table, a new one when a lever changes

--- Get the formulas as TSM text, levers as numbers. They still name each other, also names TSM lacks. Never change it
---@return table<string, string> name -> TSM text
function Prices.FormulaTexts()
  local levers = Prices.Levers()
  local trees = TreesFor(levers)
  if texts.trees ~= trees then
    local byName = {}
    for name, text in pairs(Formulas.SOURCES) do
      byName[name] = Lang.ToTSM(Eval.Bind(assert(Lang.Parse(text)), levers))
    end

    texts.trees, texts.byName = trees, byName
  end

  return texts.byName
end

--- Get how each name of the default logic reads: "gold", "number" or "pct", TSM's own words for a source's format
---@return table<string, string>
function Prices.Formats()
  return Formulas.FORMATS
end
