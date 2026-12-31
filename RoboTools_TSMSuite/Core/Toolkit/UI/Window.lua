--[[
  The one call that makes a standalone window, so all of ours are set up the same way, in the same order.
  Side panels (UI.CreateSidePanel) and popups (UI.CreateConfirm, UI.CreateTextPopup) are made their own way on purpose.
]]

local _, ns = ...
local Core = ns.Core
local UI = Core.UI

local BOXES = { window = UI.AddWindowBox, popup = UI.AddPopupBox } -- the looks a window can wear

--- Let a left drag move the window, then run options.onMoved
local function AddDrag(window, options)
  window:SetMovable(true)
  window:RegisterForDrag("LeftButton")
  window:SetScript("OnDragStart", window.StartMoving)
  if not options.onMoved then
    window:SetScript("OnDragStop", window.StopMovingOrSizing)
    return
  end

  window:SetScript(
    "OnDragStop",
    Core.Guard(options.module, options.movedContext or "saving where a window sits", function(dragged)
      dragged:StopMovingOrSizing()
      options.onMoved(dragged)
    end)
  )
end

--- Add the corner grip: from UI.AddSavedSizeGrip's options, or by a function that makes its own. false adds none
local function AddGrip(window, name, grip)
  if type(grip) == "table" then
    return UI.AddSavedSizeGrip(window, name, grip)
  end

  if type(grip) == "function" then
    return grip(window)
  end
end

--[[
  Make a standalone window. window.grip is its corner grip
  options.width, options.height: the size it's made at. For a saved one, set the size from window.grip:GetSavedSize()
    yourself
  options.point: where it opens, "CENTER" unless given, or false when the window places itself
  options.strata, options.toplevel: its layer, "MEDIUM" unless given, and true to come forward when clicked
  options.shown: true to leave the new window shown
  options.box: "window" unless given, "popup", or false when the window puts its box on itself
  options.onMoved(window), options.movedContext: runs after a drag, and what it does in plain words
  options.onCreate(window): runs before anything is set up
  options.behind(window): makes what sits behind the chrome
  options.chrome: UI.AddWindowChrome's options, or false for none
  options.build(window): makes the window's own content
  options.grip: UI.AddSavedSizeGrip's options, callback(window) that returns the window's own grip, or false for none.
    The size is saved under the window's name, so a rename loses it
  options.module: the window's module, or nil for the core's own
]]
---@param name string the window's global name
---@param options table
---@return Frame window
function UI.CreateWindow(name, options)
  local window = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  if options.onCreate then
    options.onCreate(window)
  end

  window:SetSize(options.width, options.height)
  if options.point ~= false then
    window:SetPoint(options.point or "CENTER")
  end

  window:SetFrameStrata(options.strata or "MEDIUM")
  if options.toplevel then
    window:SetToplevel(true)
  end

  window:SetClampedToScreen(true)
  UI.AddWindowMouse(window, options.module)
  AddDrag(window, options)

  if not options.shown then
    window:Hide()
  end

  local boxName = options.box
  if boxName == nil then
    boxName = "window"
  end

  local addBox = BOXES[boxName]
  if addBox then
    addBox(window)
  end

  UI.CloseOnEscape(name)

  if options.behind then
    options.behind(window)
  end

  if options.chrome then
    UI.AddWindowChrome(window, options.chrome)
  end

  if options.build then
    options.build(window)
  end

  window.grip = AddGrip(window, name, options.grip)
  return window
end
