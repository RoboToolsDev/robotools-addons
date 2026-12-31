-- The marks beside a group's name, in group trees and on RT Bags' boxes: Sell or Do Not Sell, and the "(RT)" tag

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI

UI.RT_TAG = Core.Config.RT_TAG -- marks a default RT group
UI.RT_TAG_TIP = "Default RT Item Group" -- its hover, and the group name's
local RT_TAG_WIDTH, RT_TAG_HEIGHT = 28, 14 -- fits "(RT)" in the small bold font
local RT_TAG_END = " " .. UI.RT_TAG -- ends a default group's name when the player had one already, like "Other (RT)"
-- The Type marks, shown gray
local SELL_MARKS = {
  sell = { name = "Sell", icon = Core.Config.SUGGEST_ICON },
  dns = { name = Core.Config.DNS_TIP, icon = Core.Config.GROUP_TYPES.dns.icon },
}

--- Cut the " (RT)" off a default group's name, since the tag beside it says it
---@param name string
---@return string
function UI.GetNameWithoutTag(name)
  if type(name) == "string" and #name > #RT_TAG_END and name:sub(-#RT_TAG_END) == RT_TAG_END then
    return name:sub(1, -#RT_TAG_END - 1)
  end

  return name
end

--- Put the Type mark on a texture: true for Sell, false for Do Not Sell, nil for none
---@param texture Texture
---@param sells boolean|nil
---@return boolean shown
function UI.SetSellMark(texture, sells)
  local mark = nil
  if sells == true then
    mark = SELL_MARKS.sell
  elseif sells == false then
    mark = SELL_MARKS.dns
  end

  texture:SetShown(mark ~= nil)
  if not mark then
    return false
  end

  texture:SetTexture(mark.icon)
  texture:SetTexCoord(0, 1, 0, 1)
  texture:SetDesaturated(true)
  texture:SetAlpha(Core.Config.GROUP_TYPE_ALPHA)
  return true
end

--- Add the Type mark's hover, which reads frame.sells
---@param frame Frame the mark's frame
---@param module RoboTools.Module|nil
function UI.AddSellTip(frame, module)
  UI.AddTip(frame, {
    title = function(self)
      if self.sells == true then
        return SELL_MARKS.sell.name
      end

      if self.sells == false then
        return SELL_MARKS.dns.name
      end
    end,
    data = true,
    module = module,
    context = "showing whether a group sells",
  })
end

--- Make the "(RT)" tag, for the caller to place and show on a default RT group. The mouse goes through it to parent
---@param parent Frame
---@param module RoboTools.Module|nil
---@return Frame tag its text is tag.text
function UI.CreateRTTag(parent, module)
  local tag = CreateFrame("Frame", nil, parent)
  tag:SetSize(RT_TAG_WIDTH, RT_TAG_HEIGHT)
  tag.text = Theme.StyleText(tag:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "rtTag")
  tag.text:SetPoint("RIGHT", tag, "RIGHT", 0, 0)
  tag.text:SetText(UI.RT_TAG)
  -- A drop goes on to parent too
  tag:SetScript("OnReceiveDrag", function()
    local onDrop = parent:GetScript("OnReceiveDrag")
    if onDrop then
      onDrop(parent)
    end
  end)

  UI.AddTip(tag, { title = UI.RT_TAG_TIP, data = true, module = module, context = "explaining the (RT) tag" })
  UI.AddDevInfo(tag, "RT tag", module, nil, UI.RT_TAG_TIP)
  UI.PassMouseThrough(tag) -- last, once its scripts are set
  return tag
end
