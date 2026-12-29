-- RoboToolsCore, front end: the one call that makes a standalone window (UI widgets, part of UI.lua). Every window
-- of ours is set up the same way, in the same order, so a new one is this call plus its own content: the frame
-- (named, so Esc and the saved size find it), its size and spot, strata, kept on the screen, the mouse on its
-- background (UI.AddWindowMouse), moved by a left drag, its box, one Esc entry (UI.CloseOnEscape), the chrome
-- (UI.WindowChrome), the window's own content, then the corner grip (UI.SavedSizeGrip, or the window's own).
-- Side panels (UI.SidePanel) and popups (UI.Confirm, UI.TextPopup) are made their own way on purpose: a side panel
-- follows the window it docks on, a popup is a message, not a window.

local _, ns = ...
local Core = ns.Core
local UI = Core.UI

local BOXES = { window = UI.WindowBox, popup = UI.PopupBox } -- the named looks a window can wear

--- The drag that moves the window: the game's own, then opts.onMoved(win) (RT Bags keeps its spot)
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

-- The corner grip: a table = UI.SavedSizeGrip's opts (size kept under the window's name), a function = the window's
-- own grip (it makes it and hands it back), false = none (a window listed in test_layout's NO_GRIP)
local function AddGrip(win, name, grip)
  if type(grip) == "table" then
    return UI.SavedSizeGrip(win, name, grip)
  end

  if type(grip) == "function" then
    return grip(win)
  end
end

-- A standalone window. opts = {
--   width, height = its size as it is made (a saved size is the grip's: opts.grip),
--   point = where it opens (default "CENTER"; false = the window places itself, like RT Bags at each open),
--   strata (default "MEDIUM"), toplevel = true to come forward when clicked,
--   module = M (nil = the core's own), shown = true to leave the new frame shown (the text window),
--   box = "window" (default) / "popup" / false (the window puts its box on as it opens, RT Bags),
--   onMoved = fn(win) after a drag ends, movedContext = what it does, in plain words,
--   onCreate = fn(win) first of all (a module keeps the frame: M.win), behind = fn(win) made before the chrome so it
--   sits behind it (boxes under the strip, a dev tag),
--   chrome = UI.WindowChrome's opts, or false (the window places it in its own content),
--   build = fn(win) the window's own content,
--   grip = UI.SavedSizeGrip's opts / fn(win) returning the window's own grip / false }.
-- Returns the window; win.grip is its grip.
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
