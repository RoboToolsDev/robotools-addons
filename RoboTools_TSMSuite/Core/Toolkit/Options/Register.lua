-- RoboToolsCore, front end: options pages, part of Options.lua: putting the pages in the settings window.

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local Page = Options.Page

-- The pages the settings window lists as tabs, in order: the Suite's first, then Levers, then the modules in the
-- Suite's order (Core.CompareModules) (a page listed only for a while, like Debug, goes last)
Options.windowPages = {}

-- Child pages wait until every module has made its page, then go in together in order (Options.RegisterChildren)
Options.pendingChildren = {}
Options.childrenRegistered = false

-- Adds the page to the settings window (Core/Toolkit/OptionsWindow.lua): the parentless page (the Suite's) right away;
-- a child under opts.parent once Options.RegisterChildren runs (or right away, if that already happened)
function Page:Register()
  if self.opts.parent and not Options.childrenRegistered then
    Options.pendingChildren[#Options.pendingChildren + 1] = self
    return
  end
  self:RegisterNow()
end

-- The child pages, in order: first(page) pages first (the Suite's Levers), then the rest in the modules' order
-- (Core.CompareModules: each module's spec.order, then a-z by name)
-- restHeading = a label the settings window's page list shows above the first of the rest ("Module Options")
---@param first (fun(page: RoboTools.Page): boolean)|nil
---@param restHeading string|nil
function Options.RegisterChildren(first, restHeading)
  local pages = Options.pendingChildren
  table.sort(pages, function(a, b)
    local aGoesFirst, bGoesFirst = first and first(a) or false, first and first(b) or false
    if aGoesFirst ~= bGoesFirst then
      return aGoesFirst
    end
    return Core.CompareModules(a.M, b.M, a.outer.name, b.outer.name)
  end)

  Options.childrenRegistered = true
  for _, page in ipairs(pages) do
    if restHeading and not (first and first(page)) then
      page.listHeading, restHeading = restHeading, nil -- (only the first of the rest carries it)
    end

    page:RegisterNow()
  end

  Options.pendingChildren = {}
end

-- Lists a page in the settings window's tabs (at the end) or takes it off the list. For a page that only shows for a
-- while (the Debug page): made once, never Registered. The window rebuilds its list the next time it opens.
---@param page RoboTools.Page
---@param on boolean
function Options.SetPageListed(page, on)
  for index, other in ipairs(Options.windowPages) do
    if other == page then
      if not on then
        table.remove(Options.windowPages, index)
      end

      return
    end
  end

  if on then
    Options.windowPages[#Options.windowPages + 1] = page
  end
end

-- Puts the page in the settings window's tabs now. The first (parentless) page also adds the game's one
-- Options > AddOns entry, which is only a button that opens the window (Core/Toolkit/OptionsWindow.lua).
function Page:RegisterNow()
  Options.windowPages[#Options.windowPages + 1] = self
  if not self.opts.parent then
    Options.RegisterLink(self.outer.name)
  end
end

--- Opens the settings window on this page
function Page:Open()
  Options.OpenWindow(self)
end
