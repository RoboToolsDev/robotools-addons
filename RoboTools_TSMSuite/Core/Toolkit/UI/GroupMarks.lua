-- RoboToolsCore, front end: the marks a group shows beside its name, in a group tree's rows and on RT Bags' boxes:
-- its group type icon (and that icon's hover), and the "(RT)" tag on RoboTools' own default groups (and its hover).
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

-- A group type's icon (GroupTypeInfo's key) on a texture, gray like RT Bags' marks; hidden for none. RT Bags puts
-- it on a box's heading too.
---@param texture Texture
---@param groupType string|nil
---@return boolean shown
function UI.SetGroupTypeIcon(texture, groupType)
  local info = groupType and Core.FileSystem.GroupTypeInfo(groupType)
  texture:SetShown(info ~= nil)
  if not info then return false end
  local atlas = info.atlas and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(info.atlas)
  if atlas and texture.SetAtlas then
    texture:SetAtlas(info.atlas)
  else
    texture:SetTexture(info.icon)
    texture:SetTexCoord(0, 1, 0, 1)
  end
  texture:SetDesaturated(true)
  texture:SetAlpha(Core.Config.GROUP_TYPE_ALPHA)
  return true
end

-- A group type icon's hover: its type's name on top, and "Do Not Sell" under it when the group is (its own setting,
-- one from above, or having no operation), nothing else. The X is Do Not Sell already, so it says it once.
---@param frame Frame the icon's frame
---@param module RoboTools.Module|nil
function UI.AddGroupTypeTip(frame, module)
  UI.AddTip(frame, {
    title = function(self)
      local info = self.groupType and Core.FileSystem.GroupTypeInfo(self.groupType)
      return info and info.name
    end,
    text = function(self)
      if self.isDNS and self.groupType ~= "dns" and Core.FileSystem.GroupTypeInfo(self.groupType) then
        return Core.Config.DNS_TIP
      end
    end,
    module = module, context = "showing a group type's name",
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
    if onDrop then onDrop(parent) end
  end)
  UI.AddTip(tag, { title = UI.RT_TAG_TIP, module = module, context = "explaining the (RT) tag" })
  UI.AddDevInfo(tag, "RT tag", module, nil, UI.RT_TAG_TIP)
  UI.PassMouseThrough(tag) -- (last, like a row's type icon)
  return tag
end
