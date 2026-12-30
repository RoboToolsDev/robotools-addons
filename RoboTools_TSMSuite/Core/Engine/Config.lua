--[[
  Shared values: anything two or more modules use with the same meaning, once. Colors, fonts and sizes are in Theme.lua,
  TSM's saved-data keys in TSM.lua.
]]

local _, ns = ...
local Core = ns.Core

local Config = {}
Core.Config = Config

local QUESTION_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

-- The addon's name as players see it, the same as the TOC's Title
Config.TITLE = "RoboTools: TSM Enhancement Suite"

-- The three flags (Vendor, Disenchant, AH) are rows of the flag registry (Flags.lua)

--[[
  What the three flags are worked out from: our own formulas for the net from the AH, from disenchanting and from
  vendoring and for the bar the AH has to clear over the vendor price, and TSM's own vendor price
]]
Config.NET_SOURCES = {
  ahNet = "ahnet",
  deNet = "denet",
  vendorNet = "vendornet",
  vendorFloor = "vendorfloor",
  vendorSell = "vendorsell",
}

-- What the Suggest is called where its words follow ("Suggest: ..."), and the words when no flag says yes
Config.SUGGEST_NAME = "Suggest"
Config.NO_SUGGESTION = "No Suggestion"

--[[
  Do Not Sell: the keep that beats every other flag. By the game's own limits (no vendor price and soulbound) or by the
  item's group (Core.FileSystem.CheckDNS), never a TSM source. "DNS" is only its label: no group is special for
  that name
]]
Config.DNS_FLAG = "rtdns"
Config.DNS_NAME = "DNS"
Config.DNS_TIP = "Do Not Sell"

-- The label of an item that is kept as Equipment
Config.EQUIPMENT_NAME = "Equipment"

-- What a kept item is (Core.Suggest's keptAs) -> the name of the group it goes in. The Suggest itself only says DNS
Config.DNS_SUBTYPES = { equipment = Config.EQUIPMENT_NAME, key = "Keys", quest = "Quest" }

-- The tag of a default RT group, and the end of its name in TSM when the player already has a group with the plain name
Config.RT_TAG = "(RT)"

-- Each kept kind's icon
Config.KIND_ICONS = {
  equipment = "Interface\\Icons\\INV_Shield_04",
  quest = "Interface\\Icons\\INV_Misc_Note_01",
  key = "Interface\\Icons\\INV_Misc_Key_03",
}

Config.SUGGEST_ICON = "Interface\\Icons\\INV_Misc_Coin_01" -- Suggest's and its parts' gold coin

--[[
  Every group's type: its name and icon. A gold coin is Suggest and its parts, a ? one RoboTools has no job for, an X a
  group set to Do Not Sell. atlas is used when the game has it, else icon. Suggest's parts aren't here but in
  Core.Flags, so read a type through FileSystem.GetGroupTypeInfo
]]
Config.GROUP_TYPES = {
  equipment = { name = Config.EQUIPMENT_NAME, icon = Config.KIND_ICONS.equipment },
  quest = { name = "Quest", icon = Config.KIND_ICONS.quest },
  key = { name = "Keys", icon = Config.KIND_ICONS.key },
  suggest = { name = "Suggest", icon = Config.SUGGEST_ICON },
  nosuggestion = { name = Config.NO_SUGGESTION, icon = QUESTION_ICON },
  junk = { name = "Junk", atlas = "bags-junkcoin", icon = "Interface\\Icons\\INV_Misc_Bone_01" },
  inventory = { name = "Full Inventory", icon = "Interface\\Icons\\INV_Misc_Bag_08" },
  other = { name = "Other", icon = QUESTION_ICON },
  own = { name = "No group type", icon = QUESTION_ICON },
  dns = { name = "Do Not Sell", icon = "Interface\\RaidFrame\\ReadyCheck-NotReady" },
}

-- The Type marks are gray and a little see-through, like RT Bags' marks
Config.GROUP_TYPE_ALPHA = 0.65

-- The two settings buttons (UI.CreateSettingsButton). label = the word beside the gear, title = the tooltip's title
Config.SETTINGS_BUTTONS = {
  roboTools = { label = "RT", title = "RoboTools settings" },
  tsm = { label = "TSM", title = "TSM settings" },
}

-- A side panel's background opacity until the player changes it
Config.PANEL_OPACITY = 1
--[[
  The Background Opacity slider: its floor and step, and the curve from its number to the fill's alpha
  (UI.CalculateOpacityAlpha). The eye reads a dark see-through fill as much fainter than its alpha, so 50% draws at
  0.71. A change here needs a Suite migration, so saved numbers keep their look
]]
Config.OPACITY_MIN = 0.2
Config.OPACITY_STEP = 0.05
Config.OPACITY_CURVE = 0.5

-- Chat colors, each closed with "|r": the name in front of a line, an error, a command to type, less important details
Config.CHAT = {
  name = "|cff33ff99",
  error = "|cffff5555",
  command = "|cffffd100",
  dim = "|cff888888",
}

-- RT Tooltip's default line colors, r, g, b from 0 to 1. They're defaults of saved settings, not part of a theme
Config.LINE_COLORS = {
  vendorBuy = { 0.957, 0.871, 0 }, -- yellow
  vendorSell = { 0.31, 0.969, 0.129 }, -- green
}

-- Where bug reports go
Config.BUG_URL = "github.com/RoboToolsDev/robotools-addons/issues"

-- Why a change to the groups couldn't be made, for files outside the TSM folder too. TSM's own reasons are TSM.WHY_...
Config.WHY_NOT_LOADED = "The Suite's settings aren't loaded. Nothing was changed."
Config.WHY_GROUP_GONE = "That group isn't there any more."
Config.WHY_PARENT_GONE = "The group it was going into isn't there any more."

-- What the footer's Cancel says on hover, wherever the footer shows
Config.CANCEL_TIP = "Cancels pending changes."
-- ...what every resize grip and split handle says
Config.RESIZE_TIP = "Drag to resize. Right-click: reset to default."
-- ...and what the footer's Sync says
Config.SYNC_TIP = "Sync changes with TSM. UI will reload."

-- What RT Setup's built-in setup is called everywhere
Config.PREFERRED_SETUP = "RoboTools Preferred TSM Settings"
-- ...and the TSM profile it goes into. The player's own profile is never written
Config.PREFERRED_PROFILE = "RoboTools"
