-- RoboToolsCore, back end: the default logic's values for an item, worked out by the Suite itself from TSM's own price
-- sources (the formulas: Logic/Formulas.lua; TSM's rules: Logic/Eval.lua; the prices: Core.Sources, TSM its one
-- provider today). TSM keeps
-- only the short list of custom sources RT Setup writes, so every other name of the default logic (ahnet's helpers,
-- the nets, the three flags) has its value here. The Suggest, RT Tooltip's lines, the file system's one read and the
-- Flag Editor ask here, so they all get the value the Suggest goes by.

local _, ns = ...
local Core = ns.Core
local TSM, Sources = Core.TSM, Core.Sources
local Levers, Lang, Eval, Formulas = Core.Levers, Core.Logic.Lang, Core.Logic.Eval, Core.Logic.Formulas

local Prices = {}
Core.Prices = Prices

-- Where the Suite keeps what this file saves (its account-wide settings table): `tsmWritten` = { at, levers = all of
-- them, sources = { [name] = text } }, the short list as RoboTools last wrote it into TSM and the levers it was made
-- from; `tsmWrittenBefore` = the writes before it, newest first, the same shape, at most WRITES_KEPT (a restored
-- backup puts one of those back into TSM); `leverImport` = { at, imported = { [lever] = value }, notRead = { old knob
-- names }, said }, once the old TSM knobs were read into the levers (nil until then)
local store -- fn() -> that table, or nil
local WRITES_KEPT = 10 -- earlier writes remembered: enough for every backup a player keeps to be read back

---@param get fun(): table|nil
function Prices.UseStore(get)
  store = get
end

local function Saved()
  local saved = store and store()
  return type(saved) == "table" and saved or nil
end

--- TSM's custom sources (name -> text), or nil when TSM's saved data can't be read
local function TSMTexts()
  local texts = TSM.Global("customSources")
  return type(texts) == "table" and texts or nil
end

-- The value TSM reads from an old knob's text (a named custom source: whole copper, 0 or below is nothing), or nil
-- when it isn't a number alone (a formula, or text TSM can't read)
local function KnobValue(text)
  local tree = type(text) == "string" and Lang.Parse(text)
  local raw = tree and Eval.Constant(tree)
  return raw and Eval.Result(raw)
end

-- The old TSM knobs (the `uvar` sources the levers' `old` names) found in a set of custom sources: `values` = lever ->
-- the whole number TSM reads, for every knob the lever can take as it is; `notRead` = the knobs TSM has that aren't
-- such a number (a formula, or out of the lever's bounds), by their TSM name, sorted; `any` = TSM has at least one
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

-- Whether TSM still holds the short list as RoboTools last wrote it: every name of that write TSM has reads the same
-- text, and TSM has at least one of them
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

-- The levers the Suite works its values out with: the values TSM's strings were made from, so the Suggest and
-- TSM's Auctioning can't drift apart (a lever change waits for one write into TSM). Read
-- from what TSM holds now, so a Restore, an imported setup or a hand edit in TSM can't leave the Suite on old values:
--   * the short list as RoboTools wrote it, the last write or an earlier one (a restored backup): that write's levers;
--   * else the old sources with their `uvar` knobs (an account that never took the short list): the numbers the old
--     strings had typed in (Levers.Shipped) with each knob TSM reads as a number;
--   * else short-list names RoboTools never wrote as they are (a hand edit, an imported setup): the levers as the
--     player set them, the best guess, and the next Update TSM writes them;
--   * else (none of ours in TSM): the levers as the player set them.
-- Also says which: "written", "old", "unmatched" or "wanted" (TSM can't be read counts as "wanted"), and for
-- "written" the write TSM still holds.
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

-- (worked out again at most once a second, or at once when TSM's sources, the wanted levers or the last write is
-- another table, or after Prices.Clear: every price read asks)
local LEVERS_REUSE_SECONDS = 1
-- (`write` = the write TSM still holds, for "written"; `changed` = Prices.FormulasChanged's answer for it, worked
-- out only when asked)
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

---@return table<string, number> lever name -> value (read it, don't change it)
function Prices.Levers()
  return Memo().values
end

-- Where the levers the Suite works with come from: "written" (the short list RoboTools wrote into TSM), "old" (the
-- old sources, with TSM's knobs), "unmatched" (short-list names RoboTools never wrote as they are: the levers as the
-- player set them, a guess until Update TSM) or "wanted" (none of ours in TSM: the levers as set, in use at once)
---@return string
function Prices.LeversFrom()
  return Memo().from
end

-- Whether a formula of the default logic changed since RoboTools wrote TSM (a newer RoboTools): TSM still
-- holds a short-list name as that write left it, and the formulas now give another text for it with the very levers
-- of that write. A name of that write TSM no longer has doesn't count, and a TSM that holds no write of ours as it
-- was written never does (a name the player made their own reads "unmatched", above). The Suite reads such a name
-- from TSM while TSM has it (Prices.Value), so the two agree until the next write.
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

-- Whether Update TSM has something to do: a lever waits (Prices.Waiting), TSM holds short-list names RoboTools
-- never wrote as they are ("unmatched"), or a formula changed since the write TSM holds (Prices.FormulasChanged)
---@return boolean
function Prices.OutOfDate()
  return Prices.LeversFrom() == "unmatched" or #Prices.Waiting() > 0 or Prices.FormulasChanged()
end

-- The out-of-date check (the levers page and its Update TSM): every lever the player set to a value TSM's strings
-- weren't made with, in the levers' order, as { name, wanted, inTSM }. Empty when TSM holds none of ours: the wanted
-- levers are in use at once there, and there is nothing to update.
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

-- Notes what RoboTools just wrote into TSM: the short-list names TSM now holds as `sources` gives them, and every
-- lever they were made from. Who asks: RT Setup's write, after it wrote and before its reload.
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

-- Whether a text is one RoboTools wrote into TSM under that name, last or in an earlier write it remembers (RT
-- Setup's rule of what is ours)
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

-- Reads the old TSM knobs a player tuned (a `uvar` source holding a plain number) into the levers, once per account
-- (before the source goes), so the Suite and the next write into TSM keep the player's numbers. A
-- lever the player already set keeps theirs; a knob that isn't a number the lever can take is named, not read. Done
-- only once TSM's saved data could be read. Who asks: the Suite at login, and RT Setup's Apply before it writes. The
-- record when this call read TSM, else nil (done before, or TSM can't be read)
---@return table|nil
function Prices.ImportOldLevers()
  local saved, texts = Saved(), TSMTexts()
  if not saved or not texts or saved.leverImport ~= nil then
    return nil
  end

  local old, record = Prices.OldLevers(texts), { at = time and time() or 0, imported = {} }
  local wanted = type(saved.levers) == "table" and saved.levers or {}
  -- (nobody changed a setting here: a linked account's own change stays the later one, and a lever that was changed or
  -- put back on any linked account, by a Reset say, isn't read again)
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

-- What the knob import read, for one chat line at the next login, said once: nil when there is nothing to say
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

-- The formulas' trees with the levers typed in, kept for the lever values they were made with (one parse per
-- formula, not one per item)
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

-- The last item's read, reused for a moment: a tooltip asks for several of the default logic's names (and the
-- Suggest) for one item on every redraw, and TSM's prices don't move within a second
local REUSE_SECONDS = 1
local last = { itemString = nil, trees = nil, time = 0, read = nil }

-- A read of the default logic's values for one item: read(name) -> a formula's value as TSM reads a named custom
-- source (whole copper, 0 or below = nil), or any other name as its provider holds it (Sources.Reader). Each name is
-- worked out once per read function: ask for one per item and read every name you need from it. fresh = ask TSM
-- now, never the moment-old read (one item being looked at, where new prices should show).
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

--- Forgets the moment-old read, so the next one asks TSM again (Core.Suggest.Clear: prices or settings changed)
function Prices.Clear()
  last.itemString, last.read = nil, nil
  leversMemo.values = nil
end

--- A source name as TSM matches it: trimmed, lowercase
local function Plain(source)
  return type(source) == "string" and strtrim(source):lower() or ""
end

-- Whether a name is one of the default logic's (Formulas.SOURCES): the Suite has its value whether TSM has it or not
---@param source string|nil
---@return boolean
function Prices.IsFormula(source)
  return Formulas.SOURCES[Plain(source)] ~= nil
end

-- The Suite's value for one of the default logic's names (nil for any other name, or when it has no value). A
-- RoboTools flag's name, new or old (Core.Flags), reads as that flag: 1 when it's on, else nil.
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

-- What a source gives for an item, for anything that reads one by name (a tooltip line, the file system's read, the
-- Flag Editor): a RoboTools flag is always the Suite's (the Suggest goes by it, whatever TSM still has under that
-- name); another name of the default logic is TSM's while TSM has it (an account that hasn't taken the short list
-- yet), else the Suite's; anything else (TSM's own sources, the player's, a whole price string) is the price
-- provider's (Core.Sources: TSM today). A whole price string that names a source TSM no longer has gets nothing.
-- `tsmHas` = the caller's own check of whether TSM has a source (RT Tooltip keeps its answers); left out, the
-- provider is asked.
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

-- What the price provider (TSM today) gives for a price string, a source's name or a whole formula, never the Suite's
-- own value of a name: for a reader that shows the provider's answer as it is (the Flag Editor's run, RT Tooltip's
-- trend reference)
---@param text string
---@param itemString string
---@return number|nil
function Prices.Provided(text, itemString)
  return Sources.Value(text, itemString)
end

-- Whether the price provider can work a price string out: true, or false + why. forTSM = a string that will be
-- written into TSM (the Flag Editor's sources): only what TSM itself takes, never another provider's column
---@param text string
---@param forTSM boolean|nil
---@return boolean valid, string|nil why
function Prices.IsValid(text, forTSM)
  return Sources.IsValid(text, forTSM)
end

-- The price providers' own sources, to pick from: { { key, label }, ... }. forTSM = only the ones TSM itself takes
---@param forTSM boolean|nil
---@return { key: string, label: string|nil }[]
function Prices.SourceList(forTSM)
  return Sources.List(forTSM)
end

-- The default logic's formulas as TSM text with the levers in use typed in as numbers (the helpers stay named): for
-- a reader that shows or hands TSM the formulas themselves (the Flag Editor). Kept for the lever values they were
-- made with; read the table, don't change it.
local texts = { trees = nil, byName = nil } -- (made again whenever the lever values change: TreesFor's table does)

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

-- The default logic's names with how each reads ("gold", "number" or "pct", as TSM names a custom source's format),
-- for a list of sources to pick from: the Suite has a value for each, whether TSM has it or not
---@return table<string, string>
function Prices.Formats()
  return Formulas.FORMATS
end
