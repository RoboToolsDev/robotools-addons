-- The settings pages: putting them in the settings window

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local Page = Options.Page

-- The pages in the settings window's list, in order
Options.windowPages = {}

-- Pages with a parent wait here until every module has made its own, then go in together, sorted
Options.pendingChildren = {}
Options.areChildrenRegistered = false

--- Add the page to the settings window. One with a parent waits for Options.RegisterChildren, if that hasn't run yet
function Page:Register()
  if self.options.parent and not Options.areChildrenRegistered then
    Options.pendingChildren[#Options.pendingChildren + 1] = self
    return
  end
  self:RegisterNow()
end

--- Add the waiting pages: the ones isListedFirst() picks, then the rest in the modules' order, under restHeading
---@param isListedFirst (fun(page: RoboTools.Page): boolean)|nil
---@param restHeading string|nil
function Options.RegisterChildren(isListedFirst, restHeading)
  local function IsFirstPage(page)
    return isListedFirst and isListedFirst(page) or false
  end

  local pages = Options.pendingChildren
  table.sort(pages, function(a, b)
    local aGoesFirst, bGoesFirst = IsFirstPage(a), IsFirstPage(b)
    if aGoesFirst ~= bGoesFirst then
      return aGoesFirst
    end
    return Core.CompareModules(a.M, b.M, a.outer.name, b.outer.name)
  end)

  Options.areChildrenRegistered = true
  for _, page in ipairs(pages) do
    if restHeading and not IsFirstPage(page) then
      page.listHeading, restHeading = restHeading, nil -- only the first of the rest carries it
    end

    page:RegisterNow()
  end

  Options.pendingChildren = {}
end

--- List or unlist a page that is never Registered, like Debug. The window's list catches up the next time it opens
---@param page RoboTools.Page
---@param isListed boolean
function Options.SetPageListed(page, isListed)
  for index, otherPage in ipairs(Options.windowPages) do
    if otherPage == page then
      if not isListed then
        table.remove(Options.windowPages, index)
      end

      return
    end
  end

  if isListed then
    Options.windowPages[#Options.windowPages + 1] = page
  end
end

--- Add the page to the settings window's list now. One with no parent also gets the game's Options > AddOns entry
function Page:RegisterNow()
  Options.windowPages[#Options.windowPages + 1] = self
  if not self.options.parent then
    Options.RegisterLink(self.outer.name)
  end
end

--- Open the settings window on this page
function Page:Open()
  Options.OpenWindow(self)
end
