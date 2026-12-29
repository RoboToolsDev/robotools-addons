-- RoboToolsCore, front end: the marks a group shows beside its name, in a group tree's rows and on RT Bags' boxes:
-- its Type mark, Sell or Do Not Sell (and that mark's hover), and the "(RT)" tag on RoboTools' own default groups
-- (and its hover).
-- Which groups are RoboTools' own is the back end's answer (Core.DNSGroup.IsDefault).

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI

UI.RT_TAG = Core.Config.RT_TAG -- the tag on a default RT group, everywhere one shows
UI.RT_TAG_TIP = "Default RT Item Group" -- its hover, and the name's hover on such a group
local RT_TAG_WIDTH, RT_TAG_HEIGHT = 28, 14 -- room for "(RT)" in the small bold font
local RT_TAG_END = " " .. UI.RT_TAG -- the end of a default group's name made beside a player's group ("Other (RT)")

-- A default RT group's name as it shows beside its "(RT)" tag: without a trailing " (RT)" (ours made beside a group
-- of the player's with the same name, Core.DNSGroup), so the tag never shows twice. Any other name as it is.
---@param name string
---@return string
function UI.TaggedName(name)
  if type(name) == "string" and #name > #RT_TAG_END and name:sub(-#RT_TAG_END) == RT_TAG_END then
    return name:sub(1, -#RT_TAG_END - 1)
  end
  return name
end

-- The Type mark on a group tree's row: Sell (the gold coin) or Do Not Sell (the X), gray like RT Bags' marks
-- (kitchen T62, N37: display only). Whether a group is Do Not Sell is the back end's answer
-- (FileSystem.IsDNSGroup, on the tree's node): its own setting, one from above, or no operation.
local SELL_MARKS = {
  sell = { name = "Sell", icon = Core.Config.SUGGEST_ICON },
  dns = { name = Core.Config.DNS_TIP, icon = Core.Config.GROUP_TYPES.dns.icon },
}

-- Puts the Type mark on a texture: sells = true (Sell), false (Do Not Sell) or nil (none: hidden).
---@param texture Texture
---@param sells boolean|nil
---@return boolean shown
function UI.SetSellMark(texture, sells)
  local mark = sells == true and SELL_MARKS.sell or sells == false and SELL_MARKS.dns or nil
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

-- The Type mark's hover: "Sell" or "Do Not Sell", nothing else. Reads frame.sells (UI.SetSellMark's).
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

-- The "(RT)" tag: a small dim bold "(RT)" in a frame of its own for its hover ("Default RT Item Group"). Clicks, drops
-- and the hover go on to parent (a group's row, a box's heading), so the tag never gets in their way. The caller
-- places it and shows it only on a default RT group (Core.DNSGroup.IsDefault). Made in combat, it takes the mouse
-- once combat ends (UI.PassMouseThrough).
---@param parent Frame
---@param module RoboTools.Module|nil
---@return Frame tag its text is tag.text
function UI.RTTag(parent, module)
  local tag = CreateFrame("Frame", nil, parent)
  tag:SetSize(RT_TAG_WIDTH, RT_TAG_HEIGHT)
  tag.text = Theme.Text(tag:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "rtTag")
  tag.text:SetPoint("RIGHT", tag, "RIGHT", 0, 0)
  tag.text:SetText(UI.RT_TAG)
  tag:SetScript("OnReceiveDrag", function()
    local onDrop = parent:GetScript("OnReceiveDrag")
    if onDrop then
      onDrop(parent)
    end
  end)

  UI.AddTip(tag, { title = UI.RT_TAG_TIP, data = true, module = module, context = "explaining the (RT) tag" })
  UI.AddDevInfo(tag, "RT tag", module, nil, UI.RT_TAG_TIP)
  UI.PassMouseThrough(tag) -- (last, like a row's type icon)
  return tag
end
