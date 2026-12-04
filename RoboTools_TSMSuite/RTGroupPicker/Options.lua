-- RT Group Picker: options page (a child of the Suite's page). It explains how it works and sets the hover key (the
-- core's key choice row). Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTGroupPicker, ns.Suite
local Options = Core.Options

function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:Text(page.title, "Put items in TSM groups straight from your bags.", nil, -8)
  anchor = page:Header(anchor, "How to use it")
  local GOLD = Options.Code("key") -- (a color code: the key words in the lines below show in gold)
  local function HowToUse()
    return "- " .. GOLD .. "Drag|r an item from your bags onto a group in the panel.\n" ..
      "- Or " .. GOLD .. M.CLICK_KEYS_TEXT .. "|r an item: pick a group. Ungroup takes it out.\n" ..
      "- " .. GOLD .. M.REMOVE_KEYS_TEXT .. "|r an item: takes it out of its group (back to its item group if " ..
      "you added them, else ungrouped). It waits for the reload like any move.\n" ..
      "- " .. GOLD .. M.FocusKeysText() .. "|r over a bag or bank item: its TSM group."
  end
  local howToUse = page:Text(anchor, HowToUse())
  -- The hover key: saves right away, and the line above says the key it is now
  local hoverKey = Options.KeyChoiceRow(page, howToUse, { label = "Hover key", offers = M.FOCUS_OFFERS,
    action = M.FOCUS_ACTION, usedAs = M.FOCUS_LABEL, context = "picking the hover key", gap = 10,
    tip = "The keys you hold over a bag or bank item to see only its TSM group. Shift is left out: it's the " ..
      "stack total key and the compare tooltips' key.",
    get = M.FocusChoice,
    set = function(choice) M.db.global.focusKey = choice end,
    onRefresh = function() howToUse:SetText(HowToUse()) end })
  M.hoverKeyRow = hoverKey
  page:Add(hoverKey, { Load = hoverKey.Refresh })
  anchor = page:Text(hoverKey, "Reload before renaming or deleting groups in /tsm.", "header", -10)
  page:Register()
end
