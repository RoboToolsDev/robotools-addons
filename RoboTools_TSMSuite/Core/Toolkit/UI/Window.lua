--[[
  The one call that makes a standalone window, so all of ours are set up the same way, in the same order.
  Side panels (UI.SidePanel) and popups (UI.Confirm, UI.TextPopup) are made their own way on purpose.
]]

local _, ns = ...
local Core = ns.Core
local UI = Core.UI

local BOXES = { window = UI.WindowBox, popup = UI.PopupBox } -- the looks a window can wear

--- Let a left drag move the window, then run opts.onMoved
local function AddDrag(win, opts)
  win:SetMovable(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  if not opts.onMoved then
    win:SetScript("OnDragStop", win.StopMovingOrSizing)
    return
  end

  win:SetScript(
    "OnDragStop",
    Core.Guard(opts.module, opts.movedContext or "saving where a window sits", function(dragged)
      dragged:StopMovingOrSizing()
      opts.onMoved(dragged)
    end)
  )
end

--- Add the corner grip: from UI.SavedSizeGrip's opts, or by a function that makes the window's own. false adds none
local function AddGrip(win, name, grip)
  if type(grip) == "table" then
    return UI.SavedSizeGrip(win, name, grip)
  end

  if type(grip) == "function" then
    return grip(win)
  end
end

--[[
  Make a standalone window. win.grip is its corner grip
  opts.width, opts.height: the size it's made at. For a saved one, set the size from win.grip:SavedSize() yourself
  opts.point: where it opens, "CENTER" unless given, or false when the window places itself
  opts.strata, opts.toplevel: its layer, "MEDIUM" unless given, and true to come forward when clicked
  opts.shown: true to leave the new window shown
  opts.box: "window" unless given, "popup", or false when the window puts its box on itself
  opts.onMoved(win), opts.movedContext: runs after a drag, and what it does in plain words
  opts.onCreate(win): runs before anything is set up
  opts.behind(win): makes what sits behind the chrome
  opts.chrome: UI.WindowChrome's opts, or false for none
  opts.build(win): makes the window's own content
  opts.grip: UI.SavedSizeGrip's opts, fn(win) that returns the window's own grip, or false for none.
    The size is saved under the window's name, so a rename loses it
  opts.module: the window's module, or nil for the core's own
]]
---@param name string the window's global name
---@param opts table
---@return Frame win
function UI.Window(name, opts)
  local win = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  if opts.onCreate then
    opts.onCreate(win)
  end

  win:SetSize(opts.width, opts.height)
  if opts.point ~= false then
    win:SetPoint(opts.point or "CENTER")
  end

  win:SetFrameStrata(opts.strata or "MEDIUM")
  if opts.toplevel then
    win:SetToplevel(true)
  end

  win:SetClampedToScreen(true)
  UI.AddWindowMouse(win, opts.module)
  AddDrag(win, opts)
  if not opts.shown then
    win:Hide()
  end

  local box = BOXES[opts.box == nil and "window" or opts.box]
  if box then
    box(win)
  end

  UI.CloseOnEscape(name)
  if opts.behind then
    opts.behind(win)
  end

  if opts.chrome then
    UI.WindowChrome(win, opts.chrome)
  end

  if opts.build then
    opts.build(win)
  end

  win.grip = AddGrip(win, name, opts.grip)
  return win
end
