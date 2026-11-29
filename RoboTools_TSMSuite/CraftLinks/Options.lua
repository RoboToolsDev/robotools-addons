-- Craft Links: options page (a child of the Suite's page).

local _, ns = ...
local Core, M, S = ns.Core, ns.CraftLinks, ns.Suite
local Options = Core.Options

local function CreateOptions()
  local page = Options.NewPage(M, { parent = S.page, noSave = true })
  M.optionsPage = page

  local anchor = page:Text(page.title, "Opens on the right of TSM's Crafting window and lists every queued craft.")
  anchor = page:Header(anchor, "How to use it")
  anchor = page:Text(anchor, "Left-click a craft: its mats for the queued amount go into your chat box as item links " ..
    "with counts.\nShift-Left-click: the mats for a single craft.\nNothing is sent for you: check the chat box and " ..
    "press Enter. Long lists are split into parts; click again for each part.\nHover a craft to preview the message " ..
    "and the chat it goes to.")

  anchor = page:Header(anchor, "Window")
  anchor = page:CheckRow(anchor, "Start collapsed (same as the < / > button on the window)",
    function() return M.db.global.collapsed end,
    function(v) M.db.global.collapsed = v end,
    M.Layout)
  anchor = page:Note(anchor, "The background follows Side panel background on the RoboTools TSM Suite page. " ..
    "/robotools collapse also toggles it while the Crafting window is open.")

  page:Register()
end

function M:OnEnable()
  CreateOptions()
  M.EnableWindow()
end
