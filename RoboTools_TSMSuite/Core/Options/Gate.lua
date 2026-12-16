-- RoboToolsCore, front end: options pages, part of Options.lua: a page's reload, relayout and loader rows. (The
-- old first-run setup's every-page gate lived here, hence the file's name.)

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local Page, Safe = Options.Page, Options.Safe

-- Every page that's open shows what it should now (after a change another page shows too)
local function ReloadOpenPages()
  for _, page in ipairs(Options.pages) do
    if page.outer:IsShown() then page:Reload() end
  end
end
Options.ReloadOpenPages = ReloadOpenPages

-- Fills every row with its saved value, then (next frame, once it's laid out) sizes the scroll area and the
-- section boxes to what's showing, so a long page never cuts off and a box follows what's in it
function Page:Reload()
  for _, row in ipairs(self.rows) do Safe(self, "showing its options", row.Load) end
  Safe(self, "showing the setup's steps", Options.RefreshGuide, self) -- (Options/Guided.lua: after the rows, which
  -- show and hide headers)
  self:Relayout()
end

-- Re-fits the page and its boxes next frame: for a page that moves its own things around (adds a row, ...)
function Page:Relayout()
  if C_Timer then C_Timer.After(0, function() Safe(self, "laying out its options", self.FitHeight, self) end) end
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
