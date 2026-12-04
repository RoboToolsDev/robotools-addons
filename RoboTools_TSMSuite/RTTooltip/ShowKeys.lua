-- RT Tooltip: the "Show" section of its options page: when the block shows, and which key prices the whole
-- stack. Each is a dropdown of the same choices (M.SHOW); Custom means a key the player binds in the game's
-- Keybindings, so under the dropdowns sit that key (or "No key bound yet") and a button that opens Keybindings.
-- Every pick saves right away, through the editor's working copy (Options.lua).

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Options, Theme = Core.Options, Core.Theme

local KEY_LINE_GAP = 12 -- the dropdowns to the key line's button
local STACK_LABEL_GAP = 14 -- the Show dropdown to the Stack total label
local KEY_LINE_SEPARATOR = "     "

-- Builds the section's controls under `anchor` (the "Show" header). draftOf() gives the editor's working copy
-- (nil until the page opens), changed() saves it. Returns refresh(): redraws both dropdowns and the key line
-- from the working copy.
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@param draftOf fun(): table|nil
---@param changed fun()
---@return fun() refresh
function M.CreateShowSection(page, anchor, draftOf, changed)
  local panel = page.panel
  local keyButton = Options.SmallButton(panel, "Open Keybindings", 150)
  local keyLine = Theme.Text(panel:CreateFontString(nil, "ARTWORK"), "text")
  keyLine:SetPoint("LEFT", keyButton, "RIGHT", 10, 0)
  local function RefreshKeyLine()
    local draft, parts = draftOf(), {}
    for _, entry in ipairs({ { "show", "Show", M.SHOW_ACTION }, { "stackKey", "Stack total", M.STACK_ACTION } }) do
      if (draft and draft[entry[1]] or M.db.global[entry[1]]) == "custom" then
        parts[#parts + 1] = entry[2] .. ": " .. (Core.Keybinds.KeyText(entry[3]) or "No key bound yet")
      end
    end
    keyLine:SetText(table.concat(parts, KEY_LINE_SEPARATOR))
    keyLine:SetShown(#parts > 0)
    keyButton:SetShown(#parts > 0)
  end
  keyButton:SetScript("OnClick", Core.Guard(M, "opening Keybindings", function()
    if Core.Keybinds.Open() then
      Options.CloseWindow() -- (the game's window opens in front of ours, but ours would cover it in places)
      M:Print(("In Keybindings, find \"%s\" and bind \"RT Tooltip: show prices\" and \"RT Tooltip: stack total\".")
        :format(Core.Config.TITLE))
    else
      M:Print("Keybindings can't open right now (in combat?). Open it again from the game menu in a moment.")
    end
  end))
  Options.AddTip(keyButton, "Custom key", "Opens the game's Keybindings, where you bind the key. Pick one " ..
    "nothing else uses.", M)
  M.keyButton, M.keyLine = keyButton, keyLine

  -- One dropdown of the key choices for a saved setting (field = "show" or "stackKey")
  local function KeyChoiceDropdown(field, context)
    local dropdown, refresh
    local function Pick(key)
      Core.SafeCall(M, context, function()
        local draft = draftOf()
        if M.SHOW[key] and draft then draft[field] = key end
        refresh()
        RefreshKeyLine()
        changed()
      end)
    end
    dropdown, refresh = Options.Dropdown(panel, 260, "",
      function()
        local entries = {}
        for _, key in ipairs(M.SHOW_ORDER) do entries[#entries + 1] = { text = M.SHOW[key], value = key } end
        return entries
      end,
      function(key)
        local draft = draftOf()
        return (draft and draft[field] or M.db.global[field]) == key
      end,
      Pick)
    return dropdown, refresh, Pick
  end

  local showDropdown, refreshShow, PickShow = KeyChoiceDropdown("show", "picking when the tooltip shows")
  showDropdown:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
  M.showDropdown, M.PickShow = showDropdown, PickShow
  local stackLabel = Theme.Text(panel:CreateFontString(nil, "ARTWORK"), "text")
  stackLabel:SetPoint("TOPLEFT", showDropdown, "BOTTOMLEFT", 0, -STACK_LABEL_GAP)
  stackLabel:SetText("Stack total key")
  page:TipOver(stackLabel, "Stack total key", "Gold lines price the whole stack (their label ends in \" x20\") " ..
    "while this key is held. Shift unless you change it. Always: every stack shows its total, and a single " ..
    "item's price is never shown.")
  local stackDropdown, refreshStack, PickStack = KeyChoiceDropdown("stackKey", "picking the stack total key")
  stackDropdown:SetPoint("TOPLEFT", stackLabel, "BOTTOMLEFT", 0, -4)
  M.stackDropdown, M.PickStack = stackDropdown, PickStack
  keyButton:SetPoint("TOPLEFT", stackDropdown, "BOTTOMLEFT", 0, -KEY_LINE_GAP)
  -- (a key bound or cleared in Keybindings while the page is open)
  M:RegisterEvent("UPDATE_BINDINGS", function() if draftOf() then RefreshKeyLine() end end, "showing the bound keys")

  return function()
    refreshShow()
    refreshStack()
    RefreshKeyLine()
  end
end
