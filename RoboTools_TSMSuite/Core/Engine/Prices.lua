--[[
  The default logic's values for an item (ahnet, the nets, the post prices, the flags), worked out by the Suite itself
  from TSM's price sources. TSM keeps only a short list of these names, so everything in the Suite that shows or uses
  one asks here. The Suggest goes by these values, and a flag always reads as the Suite's. For any other name
  Prices.GetValue (a tooltip line) gives TSM's own while TSM has it.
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
local WRITES_KEPT = 10 -- enough for every backup a player keeps to be read back
--[[
  Every read of a formula asks for the levers, so they're worked out at most once this often, or when TSM's sources, the
  saved levers or the last write is another table. A change inside one of those shows only after that: call
  Prices.Clear to have it at once
]]
local LEVERS_REUSE_SECONDS = 1
-- One tooltip asks for several names of the same item on every redraw, so the last item's read is kept this long
local READ_REUSE_SECONDS = 1

local getStore -- callback() -> the table above, or nil

--- Take the function that hands out what this file saves
---@param callback fun(): table|nil
function Prices.UseStore(callback)
  getStore = callback
end

--- Get what this file saved, or nil when there's nowhere to save yet
local function GetSaved()
  local saved = getStore and getStore()
  return type(saved) == "table" and saved or nil
end

--- The levers in use

--- Get TSM's custom sources (name -> text), or nil when TSM's saved data can't be read
local function GetTSMTexts()
  local texts = TSM.GetGlobal("customSources")
  return type(texts) == "table" and texts or nil
end

--- Read an old knob's text, rounded as TSM does. nil when it isn't just a number, or it's below 0
local function ReadKnobValue(text)
  local tree = type(text) == "string" and Lang.Parse(text)
  local rawValue = tree and Eval.CalculateConstant(tree)
  return rawValue and Eval.RoundResult(rawValue)
end

--- Read the old TSM knobs (each lever's `old`) in a set of custom sources. notRead = the ones a lever can't take
---@param texts table<string, string> custom source name -> text
---@return { values: table<string, number>, notRead: string[], hasKnobs: boolean }
function Prices.ReadOldLevers(texts)
  local foundLevers = { values = {}, notRead = {}, hasKnobs = false }
  for _, lever in ipairs(Levers.LIST) do
    local text = lever.old and texts[lever.old]
    if text ~= nil then
      foundLevers.hasKnobs = true
      local value = ReadKnobValue(text)
      if value and Levers.Check(lever.name, value) then
        foundLevers.values[lever.name] = value
      else
        foundLevers.notRead[#foundLevers.notRead + 1] = lever.old
      end
    end
  end

  table.sort(foundLevers.notRead)
  return foundLevers
end

--- Check whether TSM still holds a write of ours: every name of it that TSM still has, at least one, has the same text
local function IsWriteStillThere(savedWrite, texts)
  if type(savedWrite) ~= "table" or type(savedWrite.sources) ~= "table" or type(savedWrite.levers) ~= "table" then
    return false
  end

  local hasAny = false
  for name, text in pairs(savedWrite.sources) do
    if texts[name] ~= nil then
      if texts[name] ~= text then
        return false
      end

      hasAny = true
    end
  end

  return hasAny
end

--- Get the writes before the last one, newest first
local function GetEarlierWrites(saved)
  if saved and type(saved.tsmWrittenBefore) == "table" then
    return saved.tsmWrittenBefore
  end
  return {}
end

--- List every write remembered, newest first
local function ListWrites(saved)
  local writes = { saved and saved.tsmWritten }
  for _, earlierWrite in ipairs(GetEarlierWrites(saved)) do
    writes[#writes + 1] = earlierWrite
  end
  return writes
end

--- Find the newest write of ours TSM still holds
local function FindHeldWrite(texts, saved)
  for _, savedWrite in ipairs(ListWrites(saved)) do
    if IsWriteStillThere(savedWrite, texts) then
      return savedWrite
    end
  end
end

--- Get the lever values a write was made from, the default for one it doesn't have or that no longer fits
local function GetWrittenValues(savedWrite)
  local values = {}
  for _, lever in ipairs(Levers.LIST) do
    local value = savedWrite.levers[lever.name]
    values[lever.name] = Levers.Check(lever.name, value) and value or lever.default
  end

  return values
end

--- Check whether TSM has any name of the short list
local function HasShortListName(texts)
  for _, name in ipairs(Formulas.SHORT_LIST) do
    if texts[name] ~= nil then
      return true
    end
  end

  return false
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
local function CalculateLevers(texts, saved)
  if not texts then
    return Levers.GetValues(), "wanted"
  end

  local heldWrite = FindHeldWrite(texts, saved)
  if heldWrite then
    return GetWrittenValues(heldWrite), "written", heldWrite
  end

  local oldLevers = Prices.ReadOldLevers(texts)
  if oldLevers.hasKnobs then
    local values = Levers.GetShippedValues()
    for name, value in pairs(oldLevers.values) do values[name] = value end
    return values, "old"
  end

  if HasShortListName(texts) then
    return Levers.GetValues(), "unmatched"
  end

  return Levers.GetValues(), "wanted"
end

--[[
  The last lever values worked out, and what they came from
  heldWrite = the write TSM still holds. haveFormulasChanged = HaveFormulasChanged's answer for it, once asked
]]
local leversMemo = {
  values = nil,
  from = nil,
  heldWrite = nil,
  haveFormulasChanged = nil,
  time = 0,
  texts = nil,
  wantedLevers = nil,
  lastWrite = nil,
}

--- Check whether the kept lever values are recent and made from these same tables
local function IsMemoFresh(texts, wantedLevers, lastWrite, now)
  return leversMemo.values ~= nil
    and leversMemo.texts == texts
    and leversMemo.wantedLevers == wantedLevers
    and leversMemo.lastWrite == lastWrite
    and now - leversMemo.time < LEVERS_REUSE_SECONDS
end

--- Get the kept lever values, worked out again first when they're stale
local function GetLeversMemo()
  local texts, saved, now = GetTSMTexts(), GetSaved(), Core.GetNow()
  local wantedLevers, lastWrite = saved and saved.levers, saved and saved.tsmWritten
  local memo = leversMemo
  if not IsMemoFresh(texts, wantedLevers, lastWrite, now) then
    memo.values, memo.from, memo.heldWrite = CalculateLevers(texts, saved)
    memo.haveFormulasChanged = nil
    memo.time, memo.texts, memo.wantedLevers, memo.lastWrite = now, texts, wantedLevers, lastWrite
  end

  return memo
end

--- Get the lever values in use. Read the table, never change it
---@return table<string, number> lever name -> value
function Prices.GetLevers()
  return GetLeversMemo().values
end

--- Get where the lever values in use come from: "written", "old", "unmatched" or "wanted" (CalculateLevers)
---@return string
function Prices.GetLeversFrom()
  return GetLeversMemo().from
end

--- Check whether a text TSM still holds from a write would be written another way now, with the same levers
local function HasOutdatedText(heldWrite, heldTexts, levers)
  local newTexts = Core.Logic.Generate.WriteShortList(levers)
  for name, text in pairs(heldWrite.sources) do
    if heldTexts[name] == text and newTexts[name] ~= nil and newTexts[name] ~= text then
      return true
    end
  end

  return false
end

--- Check whether this RoboTools writes a formula differently than the write TSM holds now, with that write's levers
---@return boolean
function Prices.HaveFormulasChanged()
  local memo = GetLeversMemo()
  if memo.haveFormulasChanged == nil then
    memo.haveFormulasChanged = false
    local heldWrite, heldTexts = memo.heldWrite, GetTSMTexts()
    if memo.from == "written" and heldWrite and heldTexts then
      memo.haveFormulasChanged = HasOutdatedText(heldWrite, heldTexts, memo.values)
    end
  end

  return memo.haveFormulasChanged
end

--- Check whether Update TSM has something to do
---@return boolean
function Prices.IsOutOfDate()
  return Prices.GetLeversFrom() == "unmatched" or #Prices.GetWaitingLevers() > 0 or Prices.HaveFormulasChanged()
end

--- List the levers TSM's strings were made with another value of, a moved default too. Empty when TSM has none of ours
---@return { name: string, wanted: number, inTSM: number }[]
function Prices.GetWaitingLevers()
  local tsmValues, waitingLevers = Prices.GetLevers(), {}
  for _, lever in ipairs(Levers.LIST) do
    local wantedValue = Levers.Get(lever.name)
    if wantedValue ~= tsmValues[lever.name] then
      waitingLevers[#waitingLevers + 1] = { name = lever.name, wanted = wantedValue, inTSM = tsmValues[lever.name] }
    end
  end

  return waitingLevers
end

--- What was written into TSM

--- Remember what was just written into TSM. Call it after the write and before the reload
---@param sources table<string, string> name -> the text written
---@param levers table<string, number> every lever's value the texts were made from
function Prices.NoteWritten(sources, levers)
  local saved = GetSaved()
  if not saved then
    return
  end

  local texts, writtenTexts = GetTSMTexts() or {}, {}
  for name, text in pairs(sources) do
    if texts[name] == text then
      writtenTexts[name] = text
    end
  end

  if type(saved.tsmWritten) == "table" then
    local earlierWrites = GetEarlierWrites(saved)
    table.insert(earlierWrites, 1, saved.tsmWritten)
    while #earlierWrites > WRITES_KEPT do table.remove(earlierWrites) end
    saved.tsmWrittenBefore = earlierWrites
  end

  saved.tsmWritten = { at = time and time() or 0, levers = Core.Copy(levers), sources = writtenTexts }
  Prices.Clear()
end

--- Check whether a text is one RoboTools wrote into TSM under that name, which makes it ours to replace
---@param name string
---@param text string
---@return boolean
function Prices.DidWriteText(name, text)
  local saved = GetSaved()
  if not saved then
    return false
  end

  for _, savedWrite in ipairs(ListWrites(saved)) do
    if type(savedWrite) == "table" and type(savedWrite.sources) == "table" and savedWrite.sources[name] == text then
      return true
    end
  end

  return false
end

--- The old knobs

--- Put the old knobs' numbers into the levers nobody has changed, and note in imported the ones that were
local function SetImportedLevers(values, wantedLevers, imported)
  for name, value in pairs(values) do
    if
      wantedLevers[name] == nil
      and value ~= Levers.FindLever(name).default
      and not Core.AccountSync.Settings.WasChanged("global.levers.*", name)
      and Levers.Set(name, value)
    then
      imported[name] = value
    end
  end
end

--[[
  Read the player's old TSM knobs into the levers, once per account, so their numbers aren't lost when the old sources
  go. Only once TSM's saved data can be read. The answer is the record, even with no knobs in TSM, or nil
  when it was done before or can't be done yet
]]
---@return table|nil
function Prices.ImportOldLevers()
  local saved, texts = GetSaved(), GetTSMTexts()
  if not saved or not texts or saved.leverImport ~= nil then
    return nil
  end

  local oldLevers = Prices.ReadOldLevers(texts)
  local record = { at = time and time() or 0, imported = {} }
  local wantedLevers = type(saved.levers) == "table" and saved.levers or {}
  --[[
    RunUnstamped: the player changed nothing here, so a linked account's own change stays the later one. A lever that
    was changed or put back on any linked account isn't read again
  ]]
  Core.AccountSync.RunUnstamped(function()
    SetImportedLevers(oldLevers.values, wantedLevers, record.imported)
  end)

  record.notRead = oldLevers.notRead
  saved.leverImport = record
  Prices.Clear()
  return record
end

--- List what was read, each as the old knob's name and its number
local function ListImportedKnobs(record)
  local knobTexts = {}
  for _, lever in ipairs(Levers.LIST) do
    local value = type(record.imported) == "table" and record.imported[lever.name]
    if value then
      knobTexts[#knobTexts + 1] = ("%s %s"):format(lever.old, Eval.WriteNumber(value, lever.kind == "money"))
    end
  end

  return knobTexts
end

--- Get the one chat line about that read, for the next login. Only the first ask gets it
---@return string|nil
function Prices.TakeImportLine()
  local saved = GetSaved()
  local record = saved and saved.leverImport
  if type(record) ~= "table" or record.said then
    return nil
  end

  record.said = true
  local importedKnobs, sentences = ListImportedKnobs(record), {}
  if #importedKnobs > 0 then
    local knobList = table.concat(importedKnobs, ", ")
    sentences[#sentences + 1] = ("Your TSM numbers are RoboTools levers now: %s."):format(knobList)
  end

  local notRead = type(record.notRead) == "table" and record.notRead or {}
  if #notRead > 0 then
    sentences[#sentences + 1] = ("%s in TSM %s a plain number, so the default is used."):format(
      table.concat(notRead, ", "),
      #notRead == 1 and "isn't" or "aren't"
    )
  end

  if #sentences == 0 then
    return nil
  end

  return table.concat(sentences, " ")
end

--- Reading an item's values

-- The formulas with the levers typed in, kept for these lever values: one parse per formula, not one per item
local boundFormulas = { key = nil, trees = nil }

--- Get the parsed formulas kept for these lever values, an empty table after a lever changed
local function GetFormulaTrees(levers)
  local leverTexts = {}
  for index, lever in ipairs(Levers.LIST) do
    leverTexts[index] = tostring(levers[lever.name])
  end

  local key = table.concat(leverTexts, ",")
  if boundFormulas.key ~= key then
    boundFormulas.key, boundFormulas.trees = key, {}
  end

  return boundFormulas.trees
end

local lastRead = { itemString = nil, trees = nil, time = 0, read = nil }

--[[
  Get a read function for one item: read(name) -> a formula's value as TSM reads it (whole copper, 0 or below = nil), or
  what the price provider has for any other name. It works each name out once, so ask for one per item. isFresh = ask
  TSM now, where new prices should show
]]
---@param itemString string
---@param isFresh boolean|nil
---@return fun(name: string): number|nil read
function Prices.CreateReader(itemString, isFresh)
  local levers = Prices.GetLevers()
  local sourceTrees, now = GetFormulaTrees(levers), Core.GetNow()
  if
    not isFresh
    and lastRead.itemString == itemString
    and lastRead.trees == sourceTrees
    and now - lastRead.time < READ_REUSE_SECONDS
  then
    return lastRead.read
  end

  local read = Eval.CreateReader(Formulas.SOURCES, Sources.CreateReader(itemString), levers, sourceTrees)
  lastRead.itemString, lastRead.trees, lastRead.time, lastRead.read = itemString, sourceTrees, now, read
  return read
end

--- Forget what was kept, so the next read asks TSM again. Core.Suggest.Clear calls it
function Prices.Clear()
  lastRead.itemString, lastRead.read = nil, nil
  leversMemo.values = nil
end

--- Write a source name as TSM matches it: trimmed and lowercase
local function NormalizeSource(source)
  return type(source) == "string" and strtrim(source):lower() or ""
end

--- Check whether a name is one of the default logic's, which the Suite has a value for whether TSM does or not
---@param source string|nil
---@return boolean
function Prices.IsFormula(source)
  return Formulas.SOURCES[NormalizeSource(source)] ~= nil
end

--- Get the Suite's value of one of the default logic's names. A flag's name, new or old, reads as that flag: 1 or nil
---@param source string|nil
---@param itemString string|nil
---@return number|nil
function Prices.GetFormulaValue(source, itemString)
  if not itemString then
    return nil
  end

  local name = NormalizeSource(source)
  local flagKey = Core.Flags.GetSourceKey(name)
  if flagKey then
    name = Core.Flags.GetSource(flagKey)
  end

  if not Formulas.SOURCES[name] then
    return nil
  end

  return Prices.CreateReader(itemString)(name)
end

--[[
  Get what a source gives for an item, by its name or as a whole price string. A flag is always the Suite's, whatever
  TSM has under that name. Another name of the default logic is TSM's while TSM has it, else the Suite's. The rest is
  the price provider's. A whole price string that names a source TSM no longer has gets nothing
  hasSource: the caller's own check of whether TSM has a source, for one that keeps the answers (RT Tooltip)
]]
---@param source string
---@param itemString string|nil
---@param hasSource (fun(source: string): boolean)|nil
---@return number|nil
function Prices.GetValue(source, itemString, hasSource)
  if not itemString then
    return nil
  end

  local name = NormalizeSource(source)
  if Core.Flags.GetSourceKey(name) then
    return Prices.GetFormulaValue(name, itemString)
  end

  if Formulas.SOURCES[name] and not (hasSource or Sources.IsValid)(name) then
    return Prices.GetFormulaValue(name, itemString)
  end

  return Sources.CalculateValue(source, itemString)
end

--- Get only what the price provider gives for a price string, never the Suite's own value of a name
---@param text string
---@param itemString string
---@return number|nil
function Prices.GetProvidedValue(text, itemString)
  return Sources.CalculateValue(text, itemString)
end

--- Check whether the provider can work a price string out. isForTSM = it'll be written into TSM, so only what TSM takes
---@param text string
---@param isForTSM boolean|nil
---@return boolean valid, string|nil reason
function Prices.IsValid(text, isForTSM)
  return Sources.IsValid(text, isForTSM)
end

--- List the providers' own sources, to pick from. isForTSM = only the ones TSM itself takes
---@param isForTSM boolean|nil
---@return { key: string, label: string|nil }[]
function Prices.GetSourceList(isForTSM)
  return Sources.GetColumns(isForTSM)
end

-- The formulas as TSM text, kept for the lever values they were made with
local formulaTexts = { trees = nil, byName = nil } -- trees = GetFormulaTrees's table, a new one when a lever changes

--- Get the formulas as TSM text, levers as numbers. They still name each other, also names TSM lacks. Never change it
---@return table<string, string> name -> TSM text
function Prices.GetFormulaTexts()
  local levers = Prices.GetLevers()
  local sourceTrees = GetFormulaTrees(levers)
  if formulaTexts.trees ~= sourceTrees then
    local byName = {}
    for name, text in pairs(Formulas.SOURCES) do
      byName[name] = Lang.WriteTSM(Eval.BindLevers(assert(Lang.Parse(text)), levers))
    end

    formulaTexts.trees, formulaTexts.byName = sourceTrees, byName
  end

  return formulaTexts.byName
end

--- Get how each name of the default logic reads: "gold", "number" or "pct", TSM's own words for a source's format
---@return table<string, string>
function Prices.GetFormats()
  return Formulas.FORMATS
end
