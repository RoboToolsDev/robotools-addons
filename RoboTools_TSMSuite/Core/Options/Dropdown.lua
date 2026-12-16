-- RoboToolsCore, front end: options pages, part of Options.lua: the settings pages' dropdown, an adapter over the
-- core's UI.Dropdown (split off Options/Rows.lua).

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options

-- Dropdown of names (profiles, formats, backups...): the core's UI.Dropdown behind the page API. With isSelected
-- it's a pick-one list that shows the choice (Set active profile); without, a pick-to-act menu (Copy From,
-- Delete). A long list scrolls.
-- getList() gives the entries each time the list opens: plain names, or { text = shown, value = handed to
-- isSelected / onPick } when two entries can share a name (backups). Values are compared with ==.
-- Returns the frame and a function that refreshes it (after the list or the choice changed).
-- drafted = true: a pick-one list that is a setting (not a view's pick, like the backup shown): while a draft is open
-- (Options/Draft.lua) a pick goes into it and nothing is saved.
---@param parent Frame
---@param width number
---@param placeholder string
---@param getList fun(): (string|{ text: string, value: any })[]
---@param isSelected (fun(value: any): boolean)|nil
---@param onPick fun(value: any)
---@param drafted boolean|nil
---@return Frame dropdown, fun() refresh
function Options.Dropdown(parent, width, placeholder, getList, isSelected, onPick, drafted)
  local function Items()
    local items = {}
    for index, item in ipairs(getList()) do
      if type(item) == "table" then
        items[index] = { key = item.value, label = item.text }
      else
        items[index] = { key = item, label = item }
      end
    end
    return items
  end
  local get, set = nil, onPick
  if isSelected then
    get = function()
      for _, item in ipairs(Items()) do
        if isSelected(item.key) then return item.key end
      end
    end
    if drafted then
      local row, savedGet = {}, get
      get = function() return Options.DraftValue(row, savedGet) end
      set = function(value)
        if Options.DraftsRow(row) then
          Options.SetDraftValue(row, value, savedGet, onPick, nil, placeholder)
        else
          onPick(value)
        end
      end
    end
  end
  local dropdown = UI.Dropdown(parent, { width = width, items = Items, get = get, set = set,
    placeholder = placeholder, context = "picking from a settings list" })
  return dropdown, function() dropdown:Refresh() end
end
