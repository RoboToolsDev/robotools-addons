-- RoboToolsCore, front end: options pages, part of Options.lua: a page's reload, relayout and loader rows. (The
-- old first-run setup's every-page gate lived here, hence the file's name.)

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local Page, Safe = Options.Page, Options.Safe

--- Every page that's open shows what it should now (after a change another page shows too)
local function ReloadOpenPages()
  for _, page in ipairs(Options.pages) do
    if page.outer:IsShown() then
      page:Reload()
    end
  end
end

Options.ReloadOpenPages = ReloadOpenPages
Core.AccountSync.OnArrived(ReloadOpenPages) -- (settings from another account of the player's)

-- Fills every row with its saved value, then (next frame, once it's laid out) sizes the scroll area and the
-- section boxes to what's showing, so a long page never cuts off and a box follows what's in it
function Page:Reload()
  for _, row in ipairs(self.rows) do
    Safe(self, "showing its options", row.Load)
  end

  Safe(self, "showing the setup's steps", Options.RefreshGuide, self) -- (Options/Guided.lua: after the rows, which
  -- show and hide headers)
  self:Relayout()
end

--- Re-fits the page and its boxes next frame: for a page that moves its own things around (adds a row, ...)
function Page:Relayout()
  if C_Timer then
    C_Timer.After(0, function()
      Safe(self, "laying out its options", self.FitHeight, self)
    end)
  end
end

-- How tall `frame`, on this page's scrolling panel, can be with the page still not scrolling: from its top down
-- to the bottom of the page's view, less the room the page keeps under its lowest thing. nil until both are
-- laid out. A part that sizes itself by it sets `page.beforeFit`, which
-- FitHeight runs before it measures, so it re-sizes whenever the page re-fits.
---@param frame Frame
---@return number|nil
function Page:RoomBelow(frame)
  local panelTop, frameTop, viewHeight = self.panel:GetTop(), frame:GetTop(), self.scroll:GetHeight()
  if type(panelTop) ~= "number" or type(frameTop) ~= "number" or type(viewHeight) ~= "number" or viewHeight <= 0 then
    return nil
  end
  return viewHeight - (panelTop - frameTop) - Options.PAGE_BOTTOM_MARGIN
end

-- Scrolls the page so the part from `top` to `bottom` (how far each is under the panel's top) is in view, unless it is
-- already in view whole
---@param top number
---@param bottom number
function Page:ScrollToShow(top, bottom)
  local scroll = self.scroll
  local viewHeight = scroll and scroll:GetHeight()
  if type(viewHeight) ~= "number" or viewHeight <= 0 then
    return
  end

  local scrolled = tonumber(scroll:GetVerticalScroll()) or 0
  if top >= scrolled and bottom <= scrolled + viewHeight then
    return
  end

  local range = math.max(0, (tonumber(scroll.contentHeight) or 0) - viewHeight)
  local target = math.max(0, math.min(top - Options.SECTION.between, range))
  if target == scrolled then
    return
  end

  -- (the list first, then its bar's thumb)
  scroll:SetVerticalScroll(target)
  if scroll.ScrollBar then
    scroll.ScrollBar:SetValue(target)
  end
end

-- The same for a row just added to the page, once the page is laid out again (next frame, after Page:Relayout's)
---@param row Frame
function Page:ScrollToRow(row)
  C_Timer.After(0, function()
    Safe(self, "scrolling to a new row", function()
      local panelTop, top, bottom = self.panel:GetTop(), row:GetTop(), row:GetBottom()
      if type(panelTop) == "number" and type(top) == "number" and type(bottom) == "number" then
        self:ScrollToShow(panelTop - top, panelTop - bottom)
      end
    end)
  end)
end

-- Adds a row (anything with Load()); returns anchor so calls chain
---@param anchor RoboTools.Anchor
---@param row { Load: fun() }
---@return RoboTools.Anchor anchor
function Page:Add(anchor, row)
  self.rows[#self.rows + 1] = row
  return anchor
end

-- A row that only refreshes something when the page loads
---@param load fun()
function Page:Loader(load)
  self.rows[#self.rows + 1] = { Load = load }
end
