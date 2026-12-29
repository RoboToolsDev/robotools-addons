-- RoboToolsCore, front end: options pages, part of Options.lua: the settings pages' dropdown, an adapter over the
-- core's UI.Dropdown (split off Options/Rows.lua), and the row that puts a label in front of it.

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local Page, Safe = Options.Page, Options.Safe

-- Dropdown of names (profiles, formats, backups...): the core's UI.Dropdown behind the page API. With isSelected
-- it's a pick-one list that shows the choice (Set active profile); without, a pick-to-act menu (Copy From,
-- Delete). A long list scrolls.
-- getList() gives the entries each time the list opens: plain names, or { text = shown, value = handed to
-- isSelected / onPick } when two entries can share a name (backups). Values are compared with ==.
-- Returns the frame and a function that refreshes it (after the list or the choice changed).
---@param parent Frame
---@param width number
---@param placeholder string
---@param getList fun(): (string|{ text: string, value: any })[]
---@param isSelected (fun(value: any): boolean)|nil
---@param onPick fun(value: any)
---@return Frame dropdown, fun() refresh
function Options.Dropdown(parent, width, placeholder, getList, isSelected, onPick)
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

  local get
  if isSelected then
    get = function()
      for _, item in ipairs(Items()) do
        if isSelected(item.key) then
          return item.key
        end
      end
    end
  end

  local dropdown = UI.Dropdown(parent, {
    width = width,
    items = Items,
    get = get,
    set = onPick,
    placeholder = placeholder,
    context = "picking from a settings list",
  })
  return dropdown, function() dropdown:Refresh() end
end

-- Label + dropdown, on the columns every row shares; a pick saves right away. getList() gives the entries
-- (Options.Dropdown's), get() is the choice shown, set(value) saves a pick. tip = hover help on both.
-- Returns the label, for anchoring; the dropdown is label.dropdown.
---@param anchor RoboTools.Anchor
---@param label string
---@param getList fun(): (string|{ text: string, value: any })[]
---@param get fun(): any
---@param set fun(value: any)
---@param tip string|nil
---@return RoboTools.Anchor
function Page:DropdownRow(anchor, label, getList, get, set, tip)
  local panel, page = self.panel, self
  local text = Core.Theme.Text(panel:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -12)
  text:SetWidth(Options.LABEL_WIDTH)
  text:SetJustifyH("LEFT")
  text:SetText(label)
  local dropdown, refresh
  dropdown, refresh = Options.Dropdown(panel, Options.CONTROL_WIDTH, "", getList, function(value)
    return value == get()
  end, function(value)
    Safe(page, "saving " .. label, set, value)
    refresh()
  end)

  UI.SetDevName(dropdown, label)
  dropdown:SetPoint("LEFT", text, "RIGHT", 8, 0)
  if tip then
    page:TipOver(text, nil, tip, dropdown) -- (at the row's end)
    Options.AddTip(dropdown, nil, tip, page.M)
  end

  text.dropdown = dropdown
  return self:Add(text, { Load = refresh })
end
