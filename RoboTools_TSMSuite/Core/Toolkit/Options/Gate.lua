-- The settings pages: a page's reload, layout and scrolling. The old first-run setup's gate gave the file its name

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local Page, RunSafely = Options.Page, Options.RunSafely

--- Reload every page that's open, after a change more than one of them can show
local function ReloadOpenPages()
  for _, page in ipairs(Options.pages) do
    if page.outer:IsShown() then
      page:Reload()
    end
  end
end

Options.ReloadOpenPages = ReloadOpenPages
Core.AccountSync.OnSettingsArrived(ReloadOpenPages) -- settings that came in from another account of the player's

--- Show every row's saved value, then fit the page to them on the next frame, once it's laid out
function Page:Reload()
  for _, row in ipairs(self.rows) do
    RunSafely(self, "showing its options", row.Load)
  end

  -- After the rows, which show and hide headers
  RunSafely(self, "showing the setup's steps", Options.RefreshGuide, self)
  self:LayoutAgain()
end

--- Fit the page and its boxes again on the next frame, for a page that moved something
function Page:LayoutAgain()
  if C_Timer then
    C_Timer.After(0, function()
      RunSafely(self, "laying out its options", self.FitHeight, self)
    end)
  end
end

--- Get how tall a frame can be before the page scrolls, or nil until laid out. Ask from page.beforeFit
---@param frame Frame
---@return number|nil
function Page:GetRoomBelow(frame)
  local panelTop, frameTop, viewHeight = self.panel:GetTop(), frame:GetTop(), self.scroll:GetHeight()
  if type(panelTop) ~= "number" or type(frameTop) ~= "number" or type(viewHeight) ~= "number" or viewHeight <= 0 then
    return nil
  end
  return viewHeight - (panelTop - frameTop) - Options.PAGE_BOTTOM_MARGIN
end

--- Scroll until this part is in view, unless all of it already is. Both numbers count down from the panel's top
---@param top number
---@param bottom number
function Page:ScrollToShow(top, bottom)
  local scroll = self.scroll
  local viewHeight = scroll and scroll:GetHeight()
  if type(viewHeight) ~= "number" or viewHeight <= 0 then
    return
  end

  local scrollOffset = tonumber(scroll:GetVerticalScroll()) or 0
  if top >= scrollOffset and bottom <= scrollOffset + viewHeight then
    return
  end

  local maxOffset = math.max(0, (tonumber(scroll.contentHeight) or 0) - viewHeight)
  local target = math.max(0, math.min(top - Options.SECTION.between, maxOffset))
  if target == scrollOffset then
    return
  end

  -- The list first, then its bar's thumb
  scroll:SetVerticalScroll(target)
  if scroll.ScrollBar then
    scroll.ScrollBar:SetValue(target)
  end
end

--- Scroll to a row just added, on the next frame. Call it after Page:LayoutAgain, so the page is laid out by then
---@param row Frame
function Page:ScrollToRow(row)
  C_Timer.After(0, function()
    RunSafely(self, "scrolling to a new row", function()
      local panelTop, top, bottom = self.panel:GetTop(), row:GetTop(), row:GetBottom()
      if type(panelTop) == "number" and type(top) == "number" and type(bottom) == "number" then
        self:ScrollToShow(panelTop - top, panelTop - bottom)
      end
    end)
  end)
end

--- Add a row to the page. Returns anchor, so calls chain
---@param anchor RoboTools.Anchor
---@param row { Load: fun() }
---@return RoboTools.Anchor anchor
function Page:AddRow(anchor, row)
  self.rows[#self.rows + 1] = row
  return anchor
end

--- Add a row that only refreshes something when the page loads
---@param load fun()
function Page:AddLoader(load)
  self.rows[#self.rows + 1] = { Load = load }
end
