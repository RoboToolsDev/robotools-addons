-- Price Tooltip: options page (a child of the Suite's page).

local _, ns = ...
local Core, M, S = ns.Core, ns.PriceTooltip, ns.Suite
local Options = Core.Options

local FORMAT_NAMES = { gold = "gold", percent = "%", number = "count", flag = "flag" }

-- One text line per tooltip line, in order (grey when off)
local function LinesText()
  local out = {}
  for i, line in ipairs(M.Lines()) do
    local text = ("%d. %s  |cff888888(%s, %s)|r"):format(i, line.label, line.source, FORMAT_NAMES[line.format] or "?")
    out[#out + 1] = line.on and text or ("|cff666666" .. text .. " - off|r")
  end
  if #out == 0 then return "No lines yet." end
  return table.concat(out, "\n")
end

local function CreateOptions()
  local page = Options.NewPage(M, { parent = S.page, noSave = true })
  M.optionsPage = page
  local panel = page.panel

  local anchor = page:Text(page.title, "Adds your TSM custom sources to item tooltips, in your order, with " ..
    "readable labels. Account-wide: every character and realm shows the same lines.")
  anchor = page:Note(anchor, "Turn off the custom source lines in TSM's own tooltip settings " ..
    "(/tsm > Settings > Tooltip Settings > Custom Sources) so they don't show twice.")

  anchor = page:Header(anchor, "Show")
  local showDD, showUpdate, ddX = Options.ProfileDropdown(panel, 260, "",
    function()
      local list = {}
      for _, key in ipairs(M.SHOW_ORDER) do list[#list + 1] = M.SHOW[key] end
      return list
    end,
    function(name) return M.SHOW[M.db.global.show] == name end,
    function(name)
      Core.SafeCall(M, "saving when the tooltip shows", function()
        for key, text in pairs(M.SHOW) do
          if text == name then M.db.global.show = key end
        end
        showUpdate()
      end)
    end)
  showDD:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", ddX, -8)
  M.showDropdown = showDD
  page:Loader(showUpdate)
  local spacer = CreateFrame("Frame", nil, panel)
  spacer:SetSize(1, 1)
  spacer:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -40)
  anchor = spacer

  anchor = page:Header(anchor, "Lines")
  local list = page:Text(anchor, "")
  page:Loader(function() list:SetText(LinesText()) end)
  M.linesText = list
  anchor = page:Note(list, "Lines whose value is 0 or missing are hidden, and so are sources you don't have in TSM. " ..
    "Flags (like Suggest: Post Auction) only show when they're on.")

  local resetBtn = Options.SmallButton(panel, "Reset lines to defaults", 200)
  resetBtn:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  resetBtn:SetScript("OnClick", Core.Guard(M, "resetting the tooltip lines", function()
    M.ResetLines()
    page:Reload()
  end))
  M.resetButton = resetBtn

  page:Register()
end

function M:OnEnable()
  CreateOptions()
  M.EnableHook()
end
