-- The settings pages: their dropdown, and a row with a label in front of it

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local Page, RunSafely = Options.Page, Options.RunSafely

--- Make a dropdown. With isSelected it shows the choice (Set active profile), without it only acts (Copy From)
---@param parent Frame
---@param width number
---@param placeholder string
---@param getList fun(): (string|{ text: string, value: any })[]
---@param isSelected (fun(value: any): boolean)|nil
---@param onPick fun(value: any)
---@return Frame dropdown, fun() refresh
function Options.CreateDropdown(parent, width, placeholder, getList, isSelected, onPick)
  local function GetItems()
    local items = {}
    for index, item in ipairs(getList()) do
      -- Two entries can share a name (backups), so the value tells them apart
      if type(item) == "table" then
        items[index] = { key = item.value, label = item.text }
      else
        items[index] = { key = item, label = item }
      end
    end

    return items
  end

  local getSelected
  if isSelected then
    getSelected = function()
      for _, item in ipairs(GetItems()) do
        if isSelected(item.key) then
          return item.key
        end
      end
    end
  end

  local dropdown = UI.CreateDropdown(parent, {
    width = width,
    items = GetItems,
    get = getSelected,
    set = onPick,
    placeholder = placeholder,
    context = "picking from a settings list",
  })
  return dropdown, function() dropdown:Refresh() end
end

--- Add a row with a label and a dropdown. Returns the label, to anchor the next row to
---@param anchor RoboTools.Anchor
---@param label string
---@param getList fun(): (string|{ text: string, value: any })[]
---@param getter fun(): any
---@param setter fun(value: any)
---@param tip string|nil
---@return RoboTools.Anchor
function Page:AddDropdownRow(anchor, label, getList, getter, setter, tip)
  local panel, page = self.panel, self
  local text = Core.Theme.StyleText(panel:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -12)
  text:SetWidth(Options.LABEL_WIDTH)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  local dropdown, refresh
  dropdown, refresh = Options.CreateDropdown(panel, Options.CONTROL_WIDTH, "", getList, function(value)
    return value == getter()
  end, function(value)
    RunSafely(page, "saving " .. label, setter, value)
    refresh()
  end)

  UI.SetDevName(dropdown, label)
  dropdown:SetPoint("LEFT", text, "RIGHT", 8, 0)
  if tip then
    page:AddTextTip(text, nil, tip, dropdown) -- at the row's end
    Options.AddTip(dropdown, nil, tip, page.M)
  end

  text.dropdown = dropdown
  return self:AddRow(text, { Load = refresh })
end
